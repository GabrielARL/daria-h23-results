"""Offline eight-worker controller; input, smoke and parallel gates precede production."""
from pathlib import Path
import datetime as dt,hashlib,json,msvcrt,os,shutil,subprocess,sys,time,tomllib
ROOT=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT/'work'))
from h3_half_resources import memory,pin,sample
from h3_half_checkpoint_gate import validate_smoke
PLAN=ROOT/'outputs/daria-s2log-h3-r05-canonical-20261212-002'
OUT=PLAN/'execution-003'
REPO=ROOT/'work/daria-h23-results'
RUNTIME=ROOT/'outputs/daria-windows/runtime'
WORKER=ROOT/'work/h3_half_canonical_worker.jl'
SMOKE=['p025-snr00-red1-h3-f01','p025-snr30-red1-h3-f01','p05-snr18-red4-h3-f21','p05-snr00-red4-h3-f20']
COMMIT='4306aedf00411711f4ca651c4e34071bb1176308'
def utc():return dt.datetime.now(dt.timezone.utc).isoformat()
def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def atomic(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    tmp=path.with_name(path.name+'.tmp-'+str(os.getpid()))
    with tmp.open('x',encoding='utf-8') as f:f.write(data);f.flush();os.fsync(f.fileno())
    os.replace(tmp,path)
def json_write(path,obj):atomic(path,json.dumps(obj,indent=2,allow_nan=False)+'\n')
def toml_write(path,obj):
    lines=[k+' = '+json.dumps(v) for k,v in obj.items()]
    atomic(path,'\n'.join(lines)+'\n')
def read_toml(path):
    try:return tomllib.loads(path.read_text())
    except FileNotFoundError:return {}
def validate_gate(gate,ids):
    if gate.get('status')!='passed' or gate.get('case_count')!=len(ids) or not gate.get('five_field_identity_verified'):raise ValueError('Canonical input gate failed')
    if gate.get('request_sha256')!='33bcad915294f508c183ccd8b55001b8ac0a06da74dbf578fde0a76a8a0ccf33':raise ValueError('Input request changed')
    if gate.get('bundle_completion_sha256')!='1753352b6f5b259d356c1bb80415d423ff66108515d3d9a0aeafdc1271721878':raise ValueError('Input bundle changed')
def assignments(ids):
    lanes=[ids[i::8] for i in range(8)]
    if len(ids)!=6000 or len(set(ids))!=6000 or any(len(x)!=750 for x in lanes):raise ValueError('Invalid case partition')
    return lanes
def environment():
    env=os.environ.copy()
    env.update({'DARIA_REPO_ROOT':str(REPO),'DARIA_PACKAGE_ROOT':str(ROOT/'outputs/daria-s2log-h3-scaffold-20261211-001/package'),
        'JULIA_DEPOT_PATH':str(RUNTIME/'depot'),'JULIA_LOAD_PATH':'@;@stdlib','JULIA_PKG_OFFLINE':'true',
        'JULIA_PKG_PRECOMPILE_AUTO':'0','JULIA_NUM_THREADS':'1','OPENBLAS_NUM_THREADS':'1','OMP_NUM_THREADS':'1',
        'MKL_NUM_THREADS':'1','FFTW_NUM_THREADS':'1','TEMP':str(RUNTIME/'tmp'),'TMP':str(RUNTIME/'tmp')})
    return env
def main():
    OUT.mkdir(exist_ok=True);lock=(OUT/'controller.lock').open('a+b')
    lock.seek(0);lock.write(b'1');lock.flush();lock.seek(0)
    try:msvcrt.locking(lock.fileno(),msvcrt.LK_NBLCK,1)
    except OSError:raise RuntimeError('Another half-rate controller holds the lock')
    req=read_toml(PLAN/'canonical-input-request.toml');ids=req['case_ids'];lanes=assignments(ids)
    gate=json.loads((PLAN/'input-validation.json').read_text());validate_gate(gate,ids)
    git=['git','-c',f'safe.directory={REPO.as_posix()}','-C',str(REPO)]
    assert subprocess.check_output(git+['rev-parse','HEAD'],text=True).strip()==COMMIT
    assert not subprocess.check_output(git+['status','--porcelain'],text=True).strip()
    assert os.cpu_count()>=8 and shutil.disk_usage(OUT).free>40*1024**3
    if (OUT/'STOP').exists() or (OUT/'failure.json').exists():raise RuntimeError('Preserved stop/failure requires explicit review')
    if (OUT/'completion.json').exists():print('CAMPAIGN_ALREADY_COMPLETE');return
    if (OUT/'smoke.toml').exists():
        checkpoint_gate=validate_smoke(OUT,SMOKE)
        if (OUT/'checkpoint-validation.json').exists():assert json.loads((OUT/'checkpoint-validation.json').read_text())==checkpoint_gate
        else:json_write(OUT/'checkpoint-validation.json',checkpoint_gate)
    processes={};logs=[];token_base=dt.datetime.now(dt.timezone.utc).strftime('%Y%m%dT%H%M%SZ')
    status={'attempt_id':'DARIA-S2LOG-H3-N1024-R05-CANONICAL-20261213-003','phase':'preflight','campaign_launched':False,
        'target_cases':6000,'completed_cases':0,'workers':8,'controller_pid':os.getpid(),'offline':True,
        'input_gate':'passed','started_utc':utc(),'worker_threads':1,'affinity':'one distinct logical CPU per worker'}
    previous={};previous_time=time.monotonic()
    def update(phase):
        nonlocal previous,previous_time
        now=time.monotonic();elapsed=now-previous_time;details=[];current={};active=0
        for lane,p in processes.items():
            st=read_toml(OUT/'workers'/f'lane-{lane}'/'status.toml')
            if st and st.get('pid')!=p.pid:st={}
            if p.poll() is not None and p.returncode!=0:raise RuntimeError(f'Worker {lane} exited {p.returncode}; inspect its stderr log')
            if st.get('state')=='failed':raise RuntimeError(f'Worker {lane}: '+st.get('error','failure'))
            resource=sample(p);current[lane]=resource['cpu_seconds']
            delta=max(0,current[lane]-previous.get(lane,current[lane]));resource['cpu_seconds_since_poll']=delta
            active+=delta>0.05
            details.append({'lane':lane,'logical_cpu':lane-1,**st,**resource})
        previous=current;previous_time=now
        mem=memory()
        if mem['available_physical_bytes']<1024**3:raise RuntimeError('Less than 1 GiB physical memory reserve; stopping workers safely')
        status.update({'phase':phase,'updated_utc':utc(),'worker_status':details,'memory':mem,
            'cpu_active_workers_since_poll':active,'poll_seconds':elapsed,
            'logical_cpu_equivalents':sum(x['cpu_seconds_since_poll'] for x in details)/elapsed if elapsed else 0,
            'completed_cases':sum(x.get('done',0) for x in details if x.get('kind')=='campaign')})
        json_write(OUT/'status.json',status)
        return details
    def start(lane):
        folder=OUT/'workers'/f'lane-{lane}';folder.mkdir(parents=True,exist_ok=True)
        assert not (folder/'command.toml').exists(),'Unclaimed command needs review'
        if (folder/'EXIT').exists():
            (folder/'EXIT').rename(folder/('EXIT-'+token_base))
        for name in ('stdout','stderr'):
            f=(folder/(token_base+'.'+name+'.log')).open('ab');logs.append(f)
        cmd=[str(RUNTIME/'julia-1.12.6/bin/julia.exe'),'--startup-file=no','--compiled-modules=no',
             '--heap-size-hint=768M','--gcthreads=1',f'--project={REPO / "experiments/receiver-compatibility-n1024"}',str(WORKER),str(lane)]
        p=subprocess.Popen(cmd,env=environment(),cwd=ROOT,stdout=logs[-2],stderr=logs[-1],creationflags=subprocess.CREATE_NO_WINDOW)
        processes[lane]=p;pin(p,lane)
        print('WORKER_STARTED',lane,p.pid,flush=True)
    def wait_ready(lanes,phase,timeout=1200):
        deadline=time.monotonic()+timeout
        while time.monotonic()<deadline:
            rows=update(phase)
            if all(any(r['lane']==lane and r.get('state')=='ready' for r in rows) for lane in lanes):return
            time.sleep(5)
        raise TimeoutError('Worker readiness deadline exceeded')
    def command(lane,kind,**kwargs):
        token=token_base+'-'+kind+'-'+str(lane)
        path=OUT/'workers'/f'lane-{lane}'/'command.toml'
        assert not path.exists()
        toml_write(path,{'kind':kind,'token':token,**kwargs});return token
    def wait_result(lane,token,phase,timeout=1800):
        deadline=time.monotonic()+timeout
        path=OUT/'workers'/f'lane-{lane}'/('result-'+token+'.toml')
        while time.monotonic()<deadline:
            update(phase)
            result=read_toml(path)
            if result:
                assert result['status']=='passed',result
                return result
            time.sleep(5)
        raise TimeoutError('Command result deadline exceeded')
    try:
        fresh=not (OUT/'run.toml').exists()
        if (OUT/'smoke.toml').exists():
            for lane in range(1,9):start(lane)
        else:
            start(1);wait_ready([1],'loading_serial_worker')
            if fresh:wait_result(1,command(1,'smoke'),'serial_smoke')
        smoke=read_toml(OUT/'smoke.toml');assert smoke.get('status')=='passed' and smoke.get('case_count')==4
        checkpoint_gate=validate_smoke(OUT,SMOKE)
        if not (OUT/'checkpoint-validation.json').exists():json_write(OUT/'checkpoint-validation.json',checkpoint_gate)
        status['serial_smoke']='passed';print('SERIAL_SMOKE_PASSED',flush=True)
        for lane in range(2,9):
            if lane not in processes:start(lane)
        wait_ready(list(range(1,9)),'loading_parallel_workers')
        barrier='parallel-go-'+token_base
        tokens={lane:command(lane,'benchmark',case_ids=SMOKE*2,barrier=barrier) for lane in processes}
        deadline=time.monotonic()+120
        while time.monotonic()<deadline:
            rows=update('arming_parallel_validation')
            if len(rows)==8 and all(r.get('state')=='armed' for r in rows):break
            time.sleep(1)
        else:raise TimeoutError('Parallel barrier failed')
        atomic(OUT/barrier,'go\n');started=time.monotonic()
        results={lane:wait_result(lane,token,'parallel_validation') for lane,token in tokens.items()}
        assert all(r['cases']==8 and len(r['measurements'])==8 and all(x['full_state_trace_equal'] for x in r['measurements']) for r in results.values())
        resources=[sample(p) for p in processes.values()]
        record={'status':'passed','workers':8,'cases_per_worker':8,'full_state_trace_comparisons':64,
            'all_exact':True,'canonical_inputs':True,'wall_seconds':time.monotonic()-started,
            'peak_worker_working_set_bytes':max(x['peak_working_set_bytes'] for x in resources),'available_memory_bytes':memory()['available_physical_bytes'],
            'finished_utc':utc()}
        if fresh:toml_write(OUT/'parallel-validation.toml',record)
        else:toml_write(OUT/('parallel-recheck-'+token_base+'.toml'),record)
        status['parallel_validation']='passed';print('EIGHT_WORKER_REPRODUCIBILITY_PASSED',flush=True)
        if fresh:wait_result(1,command(1,'register'),'registering_run')
        status['run_sha256']=sha(OUT/'run.toml')
        tokens={lane:command(lane,'campaign',case_ids=lanes[lane-1]) for lane in processes}
        status.update({'campaign_launched':True,'launched_utc':utc()})
        print('CANONICAL_H3_HALF_CAMPAIGN_LAUNCHED workers=8 target=6000',flush=True)
        while True:
            rows=update('campaign_running')
            if (OUT/'STOP').exists():status['phase']='paused';break
            if all((OUT/'workers'/f'lane-{lane}'/('result-'+token+'.toml')).exists() for lane,token in tokens.items()):
                results=[read_toml(OUT/'workers'/f'lane-{lane}'/('result-'+token+'.toml')) for lane,token in tokens.items()]
                assert all(r['status']=='passed' and r['cases']==r['checkpoints_audited']==750 for r in results)
                receipts=list((OUT/'cases').glob('*.toml'));assert len(receipts)==6000
                records=[read_toml(p) for p in receipts];assert {r['case_id'] for r in records}==set(ids)
                totals={key:sum(r[key] for r in records) for key in ('payload_errors','payload_bits','strict_accepted','false_accept')}
                complete={'status':'target_reached','completed_cases':6000,'canonical_total_cases':9024,'full_population_complete':False,
                    'state_readback_audits':6000,'totals':totals,'run_sha256':status['run_sha256'],'completed_utc':utc()}
                json_write(OUT/'completion.json',complete);status.update(complete);status['phase']='target_reached';break
            time.sleep(5)
        json_write(OUT/'status.json',status)
    except BaseException as exc:
        if not (OUT/'STOP').exists():atomic(OUT/'STOP','Controller stopped: '+type(exc).__name__+'\n')
        failure={'status':'failed','error':str(exc),'phase':status['phase'],'failed_utc':utc(),'preserved_without_retry':True}
        if not (OUT/'failure.json').exists():json_write(OUT/'failure.json',failure)
        status.update(failure);json_write(OUT/'status.json',status);raise
    finally:
        for lane in processes:
            path=OUT/'workers'/f'lane-{lane}'/'EXIT'
            if not path.exists():path.write_text('controller exit\n')
        deadline=time.monotonic()+30
        for p in processes.values():
            try:p.wait(timeout=max(0.1,deadline-time.monotonic()))
            except subprocess.TimeoutExpired:p.terminate();p.wait(timeout=10)
        for f in logs:f.close()
        lock.close()
if __name__=='__main__':main()
