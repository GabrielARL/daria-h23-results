"""Run the registered H3 N2048 receivers sequentially, with no automatic retry."""
from contextlib import contextmanager
from datetime import datetime,timezone
from pathlib import Path
import argparse,hashlib,json,os,shutil,subprocess,sys,time,tomllib
import h3_status_journal as J
import h3_windows_status_io as IO
from h3_half_resources import memory,sample
HERE=Path(__file__).resolve().parent

def require(ok,message):
    if not ok:raise ValueError(message)
def sha(path):
    with Path(path).open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def read_toml(path):return tomllib.loads(Path(path).read_text(encoding='utf-8'))
def utc():return datetime.now(timezone.utc).isoformat()
def write_once(path,value):
    path=Path(path);require(not path.exists(),'Refusing overwrite: '+str(path))
    IO.atomic_write(path,json.dumps(value,indent=2,allow_nan=False)+'\n')
def progress(root,**values):
    J.routed_write(Path(root)/'status.json',json.dumps(dict(updated_utc=utc(),**values),allow_nan=False)+'\n')

@contextmanager
def exclusive_lock(path):
    import msvcrt
    path=Path(path);path.parent.mkdir(parents=True,exist_ok=True)
    with path.open('a+b') as stream:
        stream.seek(0,os.SEEK_END)
        if stream.tell()==0:stream.write(b'\0');stream.flush()
        stream.seek(0);msvcrt.locking(stream.fileno(),msvcrt.LK_NBLCK,1)
        try:yield
        finally:stream.seek(0);msvcrt.locking(stream.fileno(),msvcrt.LK_UNLCK,1)

def validate_job(r):
    require((r['N'],r['rate'],r['hydrophone'],r['cases'])==(2048,'1/2',3,9024),'Foreign job geometry')
    require(r['workers']==r['threads']==1,'Use one numerical worker/thread')
    require(r['receiver_order']==['daria','iris'],'Receiver order changed')
    require(r['preflight_indices']==[1,706],'Real preflight cases changed')
    require(r['minimum_free_disk_bytes']>=10*1024**3,'Disk reserve weakened')
    root=Path(r['output_root']).resolve()
    outputs=[Path(r['outputs'][name]).resolve() for name in r['receiver_order']]
    require(len(set(outputs))==2 and all(p!=root and p.is_relative_to(root) for p in outputs),'Unsafe or overlapping output directories')
    require(Path(r['julia']).is_file() and Path(r['depot']).is_dir(),'Offline runtime missing')
    return r

def load_job(path,digest):
    require(sha(path)==digest,'Registration hash differs')
    r=validate_job(read_toml(path))
    for name,pin in r['sources'].items():
        require(sha(pin['path'])==sha(pin['snapshot'])==pin['sha256'],'Source changed: '+name)
    for name in ('completion','provenance','reference','verification'):
        suffix='.json' if name in ('provenance','verification') else '.toml'
        require(sha(Path(r['inputs']['root'])/(name+suffix))==r['inputs'][name+'_sha256'],'Input pin changed: '+name)
    m=read_toml(Path(r['inputs']['root'])/'completion.toml')['metadata']
    require((m['N'],m['rate'],m['hydrophone'],m['cases'],m['population_complete'])==(2048,'1/2',3,9024,True),'Incomplete or foreign inputs')
    return r

def latest_event(output):
    paths=sorted((output/'events').glob('*.toml'))
    return read_toml(paths[-1]) if paths else {}

def verify_receipts(output,reg,reg_sha,receiver,required_indices=None):
    run=read_toml(output/'run.toml');run_sha=sha(output/'run.toml')
    require(run['source_commit']==reg['source_commit'] and run['registration_sha256']==reg_sha and
            run['receiver']==receiver and run['N']==2048 and run['rate']=='1/2' and run['hydrophone']==3,'Run binding differs')
    receipts={};total_bytes=0
    for path in (output/'cases').glob('*'):
        require(path.suffix=='.toml','Incomplete receipt retained')
        r=read_toml(path);id=r['case_id']
        require(path.name==id+'.toml' and r['status']=='complete' and r['run_sha256']==run_sha and
            r['source_commit']==reg['source_commit'] and r['N']==2048 and r['hydrophone']==3,'Receipt binding differs')
        require(r['state_persisted_before_payload_scoring'] and r['state_lossless_readback_verified'] and
            r['numerical_status']=='passed','Scientific receipt gates missing')
        m=read_toml(output/'case_completion'/path.name)
        require(m['case_id']==id and m['run_sha256']==run_sha and m['receipt_sha256']==sha(path) and
            m['state_sha256']==r['state_sha256'],'Completion marker differs')
        require(r['state_path']=='states/'+id+'.jls.gz','Unsafe state path')
        state=output/r['state_path']
        require(sha(state)==r['state_sha256'] and state.stat().st_size==r['state_bytes'],'State pin differs')
        require(r['population_case_index'] not in receipts,'Duplicate population index')
        receipts[r['population_case_index']]=r;total_bytes+=r['state_bytes']
    require({p.name for p in (output/'states').iterdir()}=={r['case_id']+'.jls.gz' for r in receipts.values()},'Orphan state retained')
    require({p.name for p in (output/'case_completion').iterdir()}=={r['case_id']+'.toml' for r in receipts.values()},'Orphan marker retained')
    if required_indices is not None:require(set(receipts)==set(required_indices),'Case coverage differs')
    return dict(cases=len(receipts),state_bytes=total_bytes,maximum_state_bytes=max((r['state_bytes'] for r in receipts.values()),default=0),run_sha256=run_sha)

def command(reg,path,digest,receiver,phase,budget_path,budget_sha):
    return [reg['julia'],'--startup-file=no','--compiled-modules=no','--threads=1','--gcthreads=1',
        '--heap-size-hint=1000M','--project='+reg['project'],'--depwarn=error',str(HERE/'campaign_worker.jl'),
        str(path),digest,receiver,phase,str(budget_path or ''),budget_sha or '']

def run_worker(reg,path,digest,receiver,phase,budget_path,budget_sha,budget):
    output=Path(reg['outputs'][receiver]);output.mkdir(parents=True,exist_ok=True)
    require(not (output/'failure.toml').exists() and not (output/'controller_failure.json').exists(),'Prior failure retained; no automatic retry')
    require(not (output/'worker.lock').exists(),'Previous worker lock requires inspection')
    require(not (output/'STOP').exists(),'STOP is present; explicit resume required')
    execution=output/('controller-'+phase+'-'+str(time.time_ns()));execution.mkdir()
    env=dict(os.environ,JULIA_DEPOT_PATH=reg['depot'],JULIA_LOAD_PATH='@;@stdlib',
        JULIA_PKG_OFFLINE='true',JULIA_PKG_PRECOMPILE_AUTO='0',JULIA_NUM_THREADS='1',
        JULIA_NUM_GC_THREADS='1',OPENBLAS_NUM_THREADS='1',OMP_NUM_THREADS='1',MKL_NUM_THREADS='1',FFTW_NUM_THREADS='1',
        DARIA_PACKAGE_ROOT=reg['package'],DARIA_REPO_ROOT=reg['repo'],DARIA_PYTHON=reg['python'],
        GIT_CONFIG_COUNT='1',GIT_CONFIG_KEY_0='safe.directory',GIT_CONFIG_VALUE_0=Path(reg['repo']).as_posix())
    cmd=command(reg,path,digest,receiver,phase,budget_path,budget_sha)
    write_once(execution/'command.json',dict(command=cmd,cwd=str(HERE),offline=True,source_commit=reg['source_commit']))
    peak=0;started=time.monotonic();last_case=None;case_since=started;stop_reason=None
    limit=reg['preflight_memory_limit_bytes'] if phase=='preflight' else budget['memory_limit_bytes']
    with (execution/'stdout.log').open('xb') as stdout,(execution/'stderr.log').open('xb') as stderr:
        child=subprocess.Popen(cmd,cwd=HERE,env=env,stdout=stdout,stderr=stderr,creationflags=subprocess.CREATE_NO_WINDOW)
        write_once(execution/'launch.json',dict(pid=child.pid,started_utc=utc(),receiver=receiver,phase=phase,registration_sha256=digest))
        try:
            while child.poll() is None:
                try:metrics=sample(child)
                except OSError:
                    if child.poll() is not None:break
                    raise
                peak=max(peak,metrics['peak_working_set_bytes'])
                e=latest_event(output);current=e.get('case_id')
                if current!=last_case:last_case=current;case_since=time.monotonic()
                if metrics['working_set_bytes']>limit or memory()['available_physical_bytes']<1024**3:
                    stop_reason='memory_budget';stop=output/'STOP'
                    if not stop.exists():IO.atomic_write(stop,'Finish this case and stop: memory budget.\n')
                if current and time.monotonic()-case_since>reg['maximum_case_seconds']:
                    stop_reason='case_timeout';child.kill();child.wait();raise RuntimeError('Case time budget exceeded; evidence retained')
                if not current and time.monotonic()-started>reg['maximum_startup_seconds']:
                    stop_reason='startup_timeout';child.kill();child.wait();raise RuntimeError('Startup time budget exceeded; evidence retained')
                progress(output,state=e.get('state','loading'),receiver=receiver,phase=phase,**metrics,
                    peak_working_set_bytes_observed=peak,completed_cases=e.get('completed_cases',0),
                    current_case=current,stop_reason=stop_reason)
                time.sleep(3)
            rc=child.wait()
            try:peak=max(peak,sample(child)['peak_working_set_bytes'])
            except OSError:pass
            result=dict(exit_code=rc,receiver=receiver,phase=phase,peak_working_set_bytes=peak,
                        elapsed_seconds=time.monotonic()-started,stop_reason=stop_reason)
            write_once(execution/'result.json',result)
            require(rc==0,'Receiver failed; no retry; see '+str(execution/'stderr.log'))
            end=latest_event(output)
            expected='preflight_passed' if phase=='preflight' else 'complete'
            require(end.get('state')==expected,'Receiver stopped before '+expected)
            audit=verify_receipts(output,reg,digest,receiver,reg['preflight_indices'] if phase=='preflight' else range(1,9025))
            result['audit']=audit
            write_once(output/(phase+'-verification.json'),result)
            progress(output,state=expected,receiver=receiver,phase=phase,completed_cases=audit['cases'],peak_working_set_bytes=peak)
            return result
        except BaseException as exc:
            if child.poll() is None:
                if not (output/'STOP').exists():IO.atomic_write(output/'STOP','Controller stopped; preserve current state.\n')
                # Keep the parent/lock alive until the current case reaches a boundary.
                try:child.wait(timeout=reg['maximum_case_seconds'])
                except subprocess.TimeoutExpired:child.kill();child.wait()
            failure=output/'controller_failure.json'
            if not failure.exists():write_once(failure,dict(error=str(exc),receiver=receiver,phase=phase,utc=utc(),preserved_without_retry=True))
            progress(output,state='failed',receiver=receiver,phase=phase,error=str(exc))
            raise

def run(args):
    reg=load_job(args.registration,args.sha)
    root=Path(reg['output_root']);root.mkdir(parents=True,exist_ok=True)
    require(shutil.disk_usage(root).free>reg['minimum_free_disk_bytes']+1024**3,'Disk reserve insufficient')
    budget=None
    if args.phase=='campaign':
        require(args.budget and args.budget_sha and sha(args.budget)==args.budget_sha,'Production budget pin missing')
        budget=read_toml(args.budget)
        require(budget['registration_sha256']==args.sha,'Budget belongs to another run')
        require(budget['required_free_bytes']<=shutil.disk_usage(root).free,'Measured full-run storage budget does not fit')
    with exclusive_lock(reg['numerical_lock']),exclusive_lock(root/'controller.lock'):
        for receiver in reg['receiver_order']:
            # IRIS starts only after DARIA completed and its state/receipt hashes passed.
            output=Path(reg['outputs'][receiver]);prior=output/(args.phase+'-verification.json')
            if prior.exists():
                audit=verify_receipts(output,reg,args.sha,receiver,reg['preflight_indices'] if args.phase=='preflight' else range(1,9025))
                previous=json.loads(prior.read_text())
                require(previous['exit_code']==0 and previous['audit']==audit,'Previous phase verification changed')
                terminal=read_toml(output/('preflight.toml' if args.phase=='preflight' else 'completion.toml'))
                require(terminal['status'] in ('passed','complete') and terminal['run_sha256']==audit['run_sha256'],'Previous phase marker differs')
                print(json.dumps(dict(receiver=receiver,phase=args.phase,already_verified=True,cases=audit['cases'])),flush=True)
                continue
            result=run_worker(reg,args.registration,args.sha,receiver,args.phase,args.budget,args.budget_sha,budget)
            print(json.dumps(dict(receiver=receiver,phase=args.phase,result=result)),flush=True)
        sequence=root/(args.phase+'-sequence-complete.json')
        if sequence.exists():
            prior=json.loads(sequence.read_text())
            require(prior['status']=='complete' and prior['registration_sha256']==args.sha and
                prior['phase']==args.phase and prior['receiver_order']==reg['receiver_order'],'Sequence completion differs')
        else:write_once(sequence,dict(status='complete',phase=args.phase,
            registration_sha256=args.sha,receiver_order=reg['receiver_order'],utc=utc()))

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--registration',type=Path,required=True)
    p.add_argument('--sha',required=True);p.add_argument('--phase',choices=('preflight','campaign'),required=True)
    p.add_argument('--budget',type=Path);p.add_argument('--budget-sha');run(p.parse_args())
if __name__=='__main__':main()
