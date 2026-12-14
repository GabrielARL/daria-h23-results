"""Freeze the separate verified tail registration before any receiver solve."""
from pathlib import Path
import datetime as dt,json,os,shutil,subprocess,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_windows_status_io as IO
from iris_h3_handoff_gate import lock_existing

def main():
    tests=Q.ROOT/'outputs/iris-r12-h3-tail-source-tests-001'
    result=json.loads((tests/'result.json').read_text());assert result['status']=='passed' and result['receiver_cases']==0
    for name,digest in result['pins'].items():assert Q.sha(Q.RUNNER/name)==digest
    for name in ('input-validation.json','predecessor-verification.json'):
        assert json.loads((Q.DELIVERY/name).read_text())['status']=='passed'
    env=Q.BASE.environment();env.update(GIT_CONFIG_COUNT='3',GIT_CONFIG_KEY_2='safe.directory',GIT_CONFIG_VALUE_2=Q.REPO.as_posix())
    def git(*args):return subprocess.check_output(['git','-C',str(Q.REPO),*args],env=env,text=True).strip()
    source=git('rev-parse','HEAD');assert source!='3b0c57c5d1b6671cc5d222246b0d98d4ee988669'
    assert not git('status','--porcelain','--untracked-files=all'),'Source must be clean and committed'
    unchanged={}
    for old in Q.BASE.RUNNER.iterdir():
        if old.is_file() and old.suffix in ('.jl','.py','.toml','.sh') and old.name not in ('iris_input_bundle.jl','iris_input_bundle_test.jl'):
            assert Q.sha(old)==Q.sha(Q.RUNNER/old.name),old.name
            unchanged[old.name]=Q.sha(old)
    with lock_existing([Q.PREDECESSOR_QUEUE/'watcher.lock',Q.PREDECESSOR/'controller.lock',Q.RUNTIME/'tmp/jadejcade-r3-exclusive.lock']):
        assert not Q.QUEUE.exists() and not Q.OUTPUT.exists();Q.QUEUE.mkdir()
        manifest='schema_version = 1\nsource_commit = '+json.dumps(source)+'\n'
        for name in result['pins']:
            path=Q.RUNNER/name
            manifest+='\n[[files]]\npath = '+json.dumps(str(path))+'\nsha256 = '+json.dumps(Q.sha(path))+'\n'
        (Q.QUEUE/'startup-registration.toml').write_text(manifest,encoding='utf-8')
        (Q.QUEUE/'receiver-source-comparison.json').write_text(json.dumps({'status':'passed',
            'baseline_source':Q.BASE.SOURCE,'tail_source':source,'unchanged_files':unchanged,
            'scoped_changes':['iris_input_bundle.jl','iris_input_bundle_test.jl','iris_windows_startup.jl',
                'pinned tail request, three configs and delivery registration']},indent=2)+'\n')
        files={}
        def freeze(label,path):
            target=Q.QUEUE/'source_snapshot'/label;target.parent.mkdir(parents=True,exist_ok=True)
            with target.open('xb') as stream:stream.write(path.read_bytes());stream.flush();os.fsync(stream.fileno())
            files[label]={'path':str(path),'snapshot':str(target.relative_to(Q.QUEUE)),'sha256':Q.sha(path)}
            assert Q.sha(target)==files[label]['sha256']
        for name in ('iris_h3_tail_config.py','iris_h3_tail_controller.py','iris_h3_tail_handoff.py',
                'prepare_iris_h3_tail.py','verify_iris_h3_tail.py','iris_h3_queue_config.py',
                'h3_status_journal.py','h3_windows_status_io.py','h3_half_resources.py','iris_h3_handoff_gate.py'):
            freeze(name,Q.ROOT/'work'/name)
        for name in ('input-validation.json','extraction-verification.json','predecessor-verification.json','tail-input-registration.json'):
            freeze(name,Q.DELIVERY/name)
        for name in ('startup-registration.toml','receiver-source-comparison.json'):freeze(name,Q.QUEUE/name)
        for path in tests.rglob('*'):
            if path.is_file():freeze('tests/'+path.relative_to(tests).as_posix(),path)
        job={'schema_version':1,'job_id':Q.JOB,'source_commit':source,'case_start':Q.START,'case_end':Q.END,
            'case_count':Q.COUNT,'output':str(Q.OUTPUT),'input_bundle':str(Q.INPUTS),'reference_sha256':Q.REFERENCE_SHA,
            'predecessor':str(Q.PREDECESSOR),'predecessor_run_sha256':Q.PREDECESSOR_SHA,'predecessor_completed_cases':6000,
            'files':files,'workers':1,'numerical_threads':1,'offline':True,'automatic_failure_retry':False,
            'memory_stop_bytes':Q.MEMORY_STOP_BYTES,'minimum_disk_reserve_bytes':Q.MIN_FREE,
            'created_utc':dt.datetime.now(dt.timezone.utc).isoformat(),'final_752_status':'pending_independent_references',
            'launcher':[str(Q.PYTHON),'-B','-X','utf8',str(Q.ROOT/'work/iris_h3_tail_handoff.py')]}
        IO.atomic_write(Q.QUEUE/'job.json',json.dumps(job,indent=2)+'\n');Q.registration()
        pointer={'job_id':Q.JOB,'queue':str(Q.QUEUE),'output':str(Q.OUTPUT),'source_commit':source,
            'job_sha256':Q.sha(Q.QUEUE/'job.json'),'launcher':'work/iris_h3_tail_handoff.py',
            'completed_predecessor_preserved':str(Q.PREDECESSOR)}
        IO.atomic_write(Q.ROOT/'outputs/iris-active-assignment.json',json.dumps(pointer,indent=2)+'\n')
        print(json.dumps({'status':'registered','source_commit':source,'frozen_files':len(files),'unchanged_receiver_files':len(unchanged)}),flush=True)

if __name__=='__main__':main()
