"""One-shot offline tail handoff, preserving the completed prefix and preflight."""
from pathlib import Path
import datetime as dt,json,os,shutil,subprocess,sys,time,tomllib,traceback
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_status_journal as J
import h3_windows_status_io as IO
from iris_h3_handoff_gate import lock_existing

def utc():return dt.datetime.now(dt.timezone.utc).isoformat()
def read(path):return json.loads(IO.retry(lambda:IO.read_shared_bytes(path)))
def toml(path):return tomllib.loads(IO.retry(lambda:IO.read_shared_bytes(path)).decode())
def save(path,value):J.routed_write(path,json.dumps(value,indent=2,allow_nan=False)+'\n')

def no_failure():
    for root,names in [(Q.QUEUE,('failure.json','memory-stop.json')),
                       (Q.OUTPUT,('STOP','failure.toml','controller_failure.json'))]:
        for name in names:assert not (root/name).exists(),str(root/name)

def gate(pilot,run_sha):
    result=toml(Q.OUTPUT/'validation'/(pilot+'.toml'))
    assert result['status']=='passed' and result['run_sha256']==run_sha
    assert result['full_raw_exact'] and result['bp_scratch_exact'] and result['input_unchanged']
    return result

def case_artifacts(identifier,run_sha):
    receipt_path=Q.OUTPUT/'cases'/(identifier+'.toml');receipt=toml(receipt_path)
    marker_path=Q.OUTPUT/'case_completion'/(identifier+'.toml');marker=toml(marker_path)
    state=(Q.OUTPUT/receipt['state_path']).resolve()
    assert state.parent==(Q.OUTPUT/'states').resolve()
    assert receipt['case_id']==marker['case_id']==identifier
    assert receipt['run_sha256']==marker['run_sha256']==run_sha
    assert Q.sha(state)==receipt['state_sha256']==marker['state_sha256']
    assert Q.sha(receipt_path)==marker['receipt_sha256']
    assert receipt['numerical_status']=='passed' and receipt['state_lossless_readback_verified']
    assert receipt['state_persisted_before_payload_scoring']
    assert 1<=receipt['decoder_calls']<=4 and 0<=receipt['iterations_run']<=8*receipt['decoder_calls']
    assert receipt['feedback_updates']==receipt['decoder_calls']-1
    return ([{'path':str(p),'sha256':Q.sha(p)} for p in (receipt_path,marker_path,state)],state.stat().st_size,
            {k:receipt[k] for k in ('case_id','decoder_calls','iterations_run','feedback_updates',
                'strict_accepted','payload_errors','payload_bits')})

class Handoff:
    def __init__(self):
        self.job=Q.registration()
        self.state={'job_id':Q.JOB,'source_commit':self.job['source_commit'],'watcher_pid':os.getpid(),
            'offline':True,'output':str(Q.OUTPUT),'case_start':Q.START,'case_end':Q.END,'created_utc':utc()}
    def update(self,phase,**fields):
        self.state.update(phase=phase,updated_utc=utc(),**fields);save(Q.QUEUE/'status.json',self.state)
    def preflight_unchanged(self):
        for record in read(Q.QUEUE/'preflight-verification.json')['artifacts']:
            assert Q.sha(record['path'])==record['sha256']
        return True
    def step(self,name,limit):
        Q.registration();no_failure()
        assert shutil.disk_usage(Q.QUEUE).free>Q.MIN_FREE
        folder=Q.QUEUE/'steps'/name;folder.mkdir(parents=True,exist_ok=False)
        command=Q.controller(limit)
        save(folder/'command.json',{'command':command,'cwd':str(Q.RUNNER),'offline':True,'utc':utc()})
        with (folder/'stdout.log').open('xb') as out,(folder/'stderr.log').open('xb') as err:
            child=subprocess.Popen(command,cwd=Q.RUNNER,env=Q.environment(),stdout=out,stderr=err,
                creationflags=subprocess.CREATE_NO_WINDOW)
            save(folder/'process.json',{'pid':child.pid,'utc':utc()})
            while child.poll() is None:
                live=J.latest(Q.OUTPUT/'status.json');progress=live.get('progress') or {}
                launch=read(Q.OUTPUT/'controller_launch.json') if (Q.OUTPUT/'controller_launch.json').exists() else {}
                count=progress.get('completed_cases',live.get('completed_cases',0))
                self.update(name,step_pid=child.pid,iris_worker_pid=launch.get('worker_pid'),
                    completed_cases=count,iris_controller_status=live)
                if name=='production' and count>=18 and not (Q.QUEUE/'launch-confirmed.json').exists():
                    no_failure();run_sha=Q.sha(Q.OUTPUT/'run.toml')
                    gates={p:gate(p,run_sha) for p in ('p05','p15')}
                    save(Q.QUEUE/'launch-confirmed.json',{'status':'production_confirmed','utc':utc(),
                        'job_id':Q.JOB,'source_commit':self.job['source_commit'],'run_sha256':run_sha,
                        'controller_pid':child.pid,'worker_pid':launch['worker_pid'],'completed_cases':count,
                        'preflight_state_hashes_preserved':self.preflight_unchanged(),'native_gates':gates})
                time.sleep(5)
            save(folder/'result.json',{'exit_code':child.returncode,'finished_utc':utc()})
            assert child.returncode==0,name+' failed; preserved without automatic retry'
    def verify_preflight(self):
        no_failure();status=J.latest(Q.OUTPUT/'status.json')
        assert status['state']=='paused' and status['completed_cases']==2 and status['authenticated_case_state_hashes']
        run=toml(Q.OUTPUT/'run.toml');run_sha=Q.sha(Q.OUTPUT/'run.toml')
        assert run['source_commit']==self.job['source_commit'] and run['baseline_likelihood']=='legacy'
        assert run['native_strict_early_stopping'] and len(run['case_ids'])==Q.COUNT
        assert run['case_ids'][0]=='p05-snr30-red4-h3-f32' and run['case_ids'][-1]=='p15-snr30-red3-h3-f47'
        artifacts=[];sizes=[];work=[]
        for identifier in run['case_ids'][:2]:
            a,s,w=case_artifacts(identifier,run_sha);artifacts+=a;sizes.append(s);work.append(w)
        free=shutil.disk_usage(Q.OUTPUT).free;required=int(max(sizes)*(Q.COUNT-2)*1.5)+Q.MIN_FREE
        assert free>required,'Measured checkpoint storage budget exceeds available disk'
        save(Q.QUEUE/'preflight-verification.json',{'status':'passed','cases':2,'run_sha256':run_sha,
            'native_equivalence':gate('p05',run_sha),'artifacts':artifacts,'compressed_state_bytes':sizes,
            'native_work':work,'free_disk_bytes':free,'required_disk_with_50_percent_margin':required,'utc':utc()})
    def execute(self):
        no_failure();assert not Q.OUTPUT.exists(),'Fresh output already exists; no silent retry'
        proof=read(Q.DELIVERY/'predecessor-verification.json')
        status=J.latest(Q.PREDECESSOR/'status.json')
        assert proof['status']=='passed' and proof['completed_states_receipts_markers_verified']==6000
        assert status['state']=='complete' and status['completed_cases']==6000 and status['worker_exit_code']==0
        for name in ('completion','summary'):assert Q.sha(Q.PREDECESSOR/(name+'.toml'))==proof[name+'_sha256']
        with lock_existing([Q.RUNTIME/'tmp/jadejcade-r3-exclusive.lock']):pass
        self.step('two-case-preflight',2);self.verify_preflight();self.update('preflight_passed',completed_cases=2)
        self.step('production',0);self.preflight_unchanged()
        final=J.latest(Q.OUTPUT/'status.json')
        if final.get('state')=='complete' and final.get('completed_cases')==Q.COUNT:
            assert final['authenticated_case_state_hashes'] and final['worker_exit_code']==0
            self.update('complete',completed_cases=Q.COUNT,combined_prefix_and_tail_cases=8272,
                full_population_complete=False,final_752_pending=True,iris_final_status=final)
        else:self.update('paused_requires_review',iris_final_status=final)

def main():
    lock=Q.QUEUE/'watcher.lock'
    if not lock.exists():lock.write_bytes(b'1')
    with lock_existing([lock]):
        assert not (Q.QUEUE/'status.json').exists(),'One-shot handoff already began'
        h=Handoff()
        try:
            with lock_existing([Q.PREDECESSOR_QUEUE/'watcher.lock',Q.PREDECESSOR/'controller.lock']):h.execute()
        except BaseException as error:
            save(Q.QUEUE/'failure.json',{'job_id':Q.JOB,'phase':h.state.get('phase'),'error':str(error),
                'traceback':traceback.format_exc(),'automatic_retry':False,'utc':utc()})
            h.update('failed',error=str(error));raise

if __name__=='__main__':main()
