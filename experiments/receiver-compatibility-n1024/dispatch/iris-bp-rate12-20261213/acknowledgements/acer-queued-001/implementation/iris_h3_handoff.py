"""Offline, one-shot handoff from completed S2-log H3 to IRIS-R12-H3-001."""
from pathlib import Path
from contextlib import ExitStack
import datetime as dt,json,msvcrt,os,shutil,subprocess,sys,time,tomllib,traceback
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_queue_config as Q
import h3_windows_status_io as IO
from iris_h3_handoff_gate import completion_ready,lock_existing,sha,verify_predecessor

def utc():return dt.datetime.now(dt.timezone.utc).isoformat()
def read_json(path):
    try:return json.loads(IO.retry(lambda:IO.read_shared_bytes(path)))
    except FileNotFoundError:return {}
def save(path,value):IO.atomic_write(path,json.dumps(value,indent=2,allow_nan=False)+'\n')
def toml(path):return tomllib.loads(IO.retry(lambda:IO.read_shared_bytes(path)).decode())

class Handoff:
    def __init__(self):
        self.registration=read_json(Q.QUEUE/'job.json')
        assert self.registration['job_id']==Q.JOB and self.registration['source_commit']==Q.SOURCE
        self.state={'job_id':Q.JOB,'source_commit':Q.SOURCE,'watcher_pid':os.getpid(),'offline':True,
            'iris_launched':False,'created_utc':utc(),'predecessor':str(Q.PREDECESSOR),'output':str(Q.OUTPUT)}
        self.check_registration()
    def check_registration(self):
        for record in self.registration['files'].values():
            assert sha(record['path'])==sha(Q.QUEUE/record['snapshot'])==record['sha256'],record['path']
        assert sha(Q.REFERENCE)==Q.REFERENCE_SHA
        assert sha(Q.PREDECESSOR/'run.toml')==Q.PREDECESSOR_SHA
        assert shutil.disk_usage(Q.QUEUE).free>Q.MIN_FREE
    def update(self,phase,**fields):
        self.state.update(phase=phase,updated_utc=utc(),**fields)
        save(Q.QUEUE/'status.json',self.state)
    def step(self,name,command,*,production=False):
        self.check_registration()
        path=Q.QUEUE/'steps'/name
        path.mkdir(parents=True,exist_ok=False)
        save(path/'command.json',{'command':command,'cwd':str(Q.RUNNER),'started_utc':utc(),'offline':True})
        with (path/'stdout.log').open('xb') as out,(path/'stderr.log').open('xb') as err:
            child=subprocess.Popen(command,cwd=Q.RUNNER,env=Q.environment(),stdout=out,stderr=err,
                creationflags=subprocess.CREATE_NO_WINDOW)
            save(path/'process.json',{'pid':child.pid,'started_utc':utc()})
            self.update(name,step_pid=child.pid)
            while child.poll() is None:
                if production:
                    live=read_json(Q.OUTPUT/'status.json')
                    progress=live.get('progress') or {}
                    launched=read_json(Q.OUTPUT/'controller_launch.json')
                    completed=progress.get('completed_cases',0)
                    self.update('production',step_pid=child.pid,iris_launched=True,
                        iris_controller_status=live,iris_worker_pid=launched.get('worker_pid'),completed_cases=completed)
                    if completed>2 and launched.get('worker_pid') and not (Q.QUEUE/'launch-confirmed.json').exists():
                        save(Q.QUEUE/'launch-confirmed.json',{'status':'production_confirmed','utc':utc(),
                            'job_id':Q.JOB,'source_commit':Q.SOURCE,'controller_pid':child.pid,
                            'worker_pid':launched['worker_pid'],'completed_cases':completed,'output':str(Q.OUTPUT),
                            'preflight_state_hashes_preserved':self.preflight_hashes_unchanged()})
                time.sleep(5)
            result={'exit_code':child.returncode,'finished_utc':utc()}
            save(path/'result.json',result)
            if child.returncode:raise RuntimeError(name+' failed; no retry was attempted')
    def preflight_hashes_unchanged(self):
        for record in read_json(Q.QUEUE/'preflight-verification.json')['artifacts']:
            assert sha(record['path'])==record['sha256']
        return True
    def verify_preflight(self):
        assert not (Q.OUTPUT/'STOP').exists() and not (Q.OUTPUT/'failure.toml').exists()
        assert not (Q.OUTPUT/'controller_failure.json').exists()
        status=read_json(Q.OUTPUT/'status.json')
        assert status['state']=='paused' and status['completed_cases']==2 and status['authenticated_case_state_hashes']
        run=toml(Q.OUTPUT/'run.toml');run_hash=sha(Q.OUTPUT/'run.toml')
        assert run['source_commit']==Q.SOURCE and run['baseline_likelihood']=='legacy'
        assert run['native_strict_early_stopping'] and len(run['case_ids'])==6000
        gate=toml(Q.OUTPUT/'validation/p025.toml')
        assert gate['status']=='passed' and gate['full_raw_exact'] and gate['bp_scratch_exact'] and gate['input_unchanged']
        assert gate['run_sha256']==run_hash
        artifacts=[];sizes=[];native_work=[]
        for identifier in run['case_ids'][:2]:
            receipt_path=Q.OUTPUT/'cases'/(identifier+'.toml');receipt=toml(receipt_path)
            marker_path=Q.OUTPUT/'case_completion'/(identifier+'.toml');marker=toml(marker_path)
            state=(Q.OUTPUT/receipt['state_path']).resolve()
            assert state.parent==(Q.OUTPUT/'states').resolve()
            assert receipt['run_sha256']==marker['run_sha256']==run_hash
            assert sha(state)==receipt['state_sha256']==marker['state_sha256'] and sha(receipt_path)==marker['receipt_sha256']
            assert receipt['numerical_status']=='passed' and receipt['state_lossless_readback_verified']
            assert receipt['state_persisted_before_payload_scoring']
            assert 1<=receipt['decoder_calls']<=4 and 0<=receipt['iterations_run']<=8*receipt['decoder_calls']
            assert receipt['feedback_updates']==receipt['decoder_calls']-1
            native_work.append({key:receipt[key] for key in ('case_id','decoder_calls','iterations_run',
                'feedback_updates','selected_round','strict_accepted','payload_errors','payload_bits')})
            for path in (state,receipt_path,marker_path):artifacts.append({'path':str(path),'sha256':sha(path)})
            sizes.append(state.stat().st_size)
        free=shutil.disk_usage(Q.OUTPUT).free
        required=int(max(sizes)*5998*1.5)+Q.MIN_FREE
        assert free>required,'Measured checkpoint storage budget exceeds available disk'
        result={'status':'passed','cases':2,'run_sha256':run_hash,'native_equivalence':gate,
            'compressed_state_bytes':sizes,'free_disk_bytes':free,'required_disk_with_50_percent_margin':required,
            'artifacts':artifacts,'native_work':native_work,'verified_utc':utc()}
        save(Q.QUEUE/'preflight-verification.json',result)
        return result
    def execute(self):
        self.update('authenticating_predecessor')
        proof=verify_predecessor(Q.PREDECESSOR,Q.PREDECESSOR_SHA)
        save(Q.QUEUE/'predecessor-verification.json',dict(proof,verified_utc=utc(),worker_and_controller_locks_released=True))
        self.step('python-controller-tests',Q.python_tests())
        self.step('julia-campaign-tests',Q.julia_command('iris_campaign.jl','--self-test'))
        self.step('julia-canonical-bundle-tests',Q.julia_command('iris_input_bundle_test.jl'))
        save(Q.QUEUE/'host-ack.json',{'job_id':Q.JOB,'state':'tests_passed_preflight_pending','source_commit':Q.SOURCE,
            'output':str(Q.OUTPUT),'reference_sha256':Q.REFERENCE_SHA,'input_bundle':str(Q.INPUTS),
            'predecessor_completed_cases':6000,'predecessor_workers_stopped':True,'free_disk_bytes':shutil.disk_usage(Q.QUEUE).free,
            'workers':1,'julia_heap_hint':'1000M','memory_stop_threshold_bytes':Q.MEMORY_STOP_BYTES,
            'utc':utc(),'remote_publication_pending':True,'note':'Local authoritative ACK; internet is not required to execute.'})
        assert not Q.OUTPUT.exists(),'Fresh IRIS output already exists; refusing overlap or silent retry'
        self.step('two-case-preflight',Q.controller_command(2))
        self.verify_preflight()
        self.update('preflight_passed',completed_cases=2)
        self.step('production',Q.controller_command(0),production=True)
        self.preflight_hashes_unchanged()
        final=read_json(Q.OUTPUT/'status.json')
        if final.get('state')=='complete' and final.get('completed_cases')==6000:
            self.update('complete',completed_cases=6000,iris_launched=True,iris_final_status=final)
        else:
            self.update('paused_requires_review',iris_final_status=final,iris_launched=True)
    def run(self):
        assert not (Q.QUEUE/'failure.json').exists(),'Preserved queue failure requires review; no retry allowed'
        previous=read_json(Q.QUEUE/'status.json')
        assert previous.get('phase') in (None,'waiting_for_s2','blocked_by_s2_failure'), 'Execution already began; review before reuse'
        while True:
            if (Q.QUEUE/'CANCEL').exists():self.update('cancelled');return
            status=read_json(Q.PREDECESSOR/'status.json')
            completion=read_json(Q.PREDECESSOR/'completion.json') if (Q.PREDECESSOR/'completion.json').exists() else {}
            workers=[IO.read_status(p) for p in sorted((Q.PREDECESSOR/'workers').glob('lane-*/status.toml'))]
            blocked=(Q.PREDECESSOR/'STOP').exists() or (Q.PREDECESSOR/'failure.json').exists()
            if not blocked and completion_ready(status,completion,workers,Q.PREDECESSOR_SHA):
                stack=ExitStack()
                try:stack.enter_context(lock_existing([Q.PREDECESSOR/'controller.lock',Q.PREDECESSOR/'resume-controller.lock']))
                except OSError:stack.close()
                else:
                    with stack:
                        self.execute()
                    return
            self.update('blocked_by_s2_failure' if blocked else 'waiting_for_s2',
                predecessor_completed_cases=status.get('completed_cases',0),predecessor_phase=status.get('phase'),
                next_action='Wait for authenticated 6000-case completion and all previous workers/locks to stop')
            time.sleep(30)

def main():
    with (Q.QUEUE/'watcher.lock').open('a+b') as lock:
        lock.seek(0,2)
        if lock.tell()==0:lock.write(b'1');lock.flush()
        lock.seek(0)
        try:msvcrt.locking(lock.fileno(),msvcrt.LK_NBLCK,1)
        except OSError:print('IRIS_HANDOFF_ALREADY_OWNED',flush=True);return
        handoff=None
        try:
            handoff=Handoff()
            handoff.run()
        except BaseException as error:
            failure={'job_id':Q.JOB,'status':'failed','phase':None if handoff is None else handoff.state.get('phase'),'utc':utc(),
                'error':str(error),'traceback':traceback.format_exc(),'automatic_retry':False}
            save(Q.QUEUE/'failure.json',failure)
            if handoff is None:save(Q.QUEUE/'status.json',dict(failure,phase='failed'))
            else:handoff.update('failed',error=str(error))
            raise
if __name__=='__main__':main()
