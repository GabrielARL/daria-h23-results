"""Preserve the failed zero-case attempt and freeze an explicit new startup."""
from pathlib import Path
import datetime as dt,json,os,shutil,sys,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_recovery003 as R
import h3_windows_status_io as IO
from iris_h3_handoff_gate import lock_existing

def main():
    old=R.ORIGINAL_OUTPUT;oldq=R.ORIGINAL_QUEUE;Q=R.Q
    with lock_existing([oldq/'watcher.lock',old/'controller.lock',Q.RUNTIME/'tmp/jadejcade-r3-exclusive.lock',
                        Q.PREDECESSOR/'controller.lock',Q.PREDECESSOR/'resume-controller.lock']):
        assert not R.QUEUE.exists() and not R.OUTPUT.exists()
        diagnostic=Q.ROOT/'outputs/iris-startup-regression-004'
        test=json.loads((diagnostic/'result.json').read_text())
        assert test['exit_code']==0 and test['bootstrap_sha256']==R.sha(R.BOOTSTRAP) and test['receiver_cases']==0
        failure=tomllib.loads((old/'failure.toml').read_text())
        assert 'CompatibleIRISInputBundle' in failure['error'] and 'UndefVarError' in failure['error']
        for name in ('run.toml','progress.toml','completion.toml','worker.lock'):assert not (old/name).exists(),name
        for name in ('cases','case_completion','states','validation'):
            assert not (old/name).exists() or not list((old/name).iterdir())
        assert json.loads((old/'controller_failure.json').read_text())['worker_exit_code']==1
        complete=json.loads((Q.PREDECESSOR/'completion.json').read_text())
        assert complete['status']=='target_reached' and complete['completed_cases']==complete['state_readback_audits']==6000
        prior_proof=json.loads((oldq/'predecessor-verification.json').read_text())
        assert prior_proof['completion_sha256']==R.sha(Q.PREDECESSOR/'completion.json')
        old_job=json.loads((oldq/'job.json').read_text())
        for record in old_job['files'].values():
            assert R.sha(record['path'])==R.sha(oldq/record['snapshot'])==record['sha256']
        R.QUEUE.mkdir()
        for label,source_dir in [('passed-startup-regression',diagnostic),
                ('preserved-launcher-test-failure',Q.ROOT/'outputs/iris-r12-h3-queue-002/steps/julia-campaign-tests'),
                ('preserved-macro-test-failure',Q.ROOT/'outputs/iris-startup-regression-003')]:
            target_dir=R.QUEUE/label;target_dir.mkdir()
            for name in ('command.json','result.json','stdout.log','stderr.log'):
                if (source_dir/name).exists():shutil.copy2(source_dir/name,target_dir/name)
        inventory={str(p.relative_to(old)): {'bytes':p.stat().st_size,'sha256':R.sha(p)} for p in old.rglob('*') if p.is_file() and p.name!='controller.lock'}
        IO.atomic_write(R.QUEUE/'preserved-startup-failure.json',json.dumps({'output':str(old),'completed_cases':0,
            'registered_run':False,'numerical_case_execution_started':False,'failure':failure,'files':inventory,
            'excluded_volatile_lock_files':['controller.lock']},indent=2)+'\n')
        job=old_job.copy();job['files']=dict(old_job['files'])
        for record in job['files'].values():
            target=R.QUEUE/record['snapshot'];target.parent.mkdir(parents=True,exist_ok=True)
            shutil.copy2(oldq/record['snapshot'],target)
        names=('iris_h3_startup_v2.jl','iris_h3_recovery003.py','iris_h3_windows_controller_v4.py',
            'iris_h3_handoff_v4.py','prepare_iris_recovery003.py','h3_status_journal.py')
        for name in names:
            source=Q.ROOT/'work'/name;target=R.QUEUE/'source_snapshot'/('recovery-'+name)
            with target.open('xb') as out:out.write(source.read_bytes());out.flush();os.fsync(out.fileno())
            assert R.sha(source)==R.sha(target)
            job['files']['recovery-'+name]={'path':str(source),'snapshot':str(target.relative_to(R.QUEUE)),'sha256':R.sha(source)}
        manifest='schema_version = 1\nsource_commit = '+json.dumps(Q.SOURCE)+'\nrunner = '+json.dumps(str(Q.RUNNER))+'\n'
        for path in [Q.RUNNER/'iris_campaign.jl',Q.RUNNER/'iris_input_bundle.jl',R.BOOTSTRAP]:
            manifest+='\n[[files]]\npath = '+json.dumps(str(path))+'\nsha256 = '+json.dumps(R.sha(path))+'\n'
        (R.QUEUE/'startup-registration.toml').write_text(manifest,encoding='utf-8')
        for name in ('startup-registration.toml','preserved-startup-failure.json'):
            source=R.QUEUE/name;target=R.QUEUE/'source_snapshot'/name;shutil.copy2(source,target)
            job['files'][name]={'path':str(source),'snapshot':str(target.relative_to(R.QUEUE)),'sha256':R.sha(source)}
        job.update(created_utc=dt.datetime.now(dt.timezone.utc).isoformat(),output=str(R.OUTPUT),
            state='registered_recovery_after_zero_case_startup_failure',
            recovery={'authorization':'User explicitly requested: launch iris', 'prior_queue':str(oldq),
                'prior_output':str(old),'prior_completed_iris_cases':0,'original_failure_preserved':True,
                'change':'Top-level admission of the unchanged input-bundle module before the unchanged campaign entry point',
                'scientific_source_unchanged':True,'numerical_parameters_unchanged':True,'automatic_failure_retry':False},
            launcher=[str(Q.PYTHON),str(Q.ROOT/'work/iris_h3_handoff_v4.py')])
        job['commands']['preflight']=[str(Q.PYTHON),'-B',str(Q.ROOT/'work/iris_h3_windows_controller_v4.py'),
            *[str(R.OUTPUT) if x==str(old) else x for x in Q.controller_args(2)]]
        job['commands']['production']=[str(Q.PYTHON),'-B',str(Q.ROOT/'work/iris_h3_windows_controller_v4.py'),
            *[str(R.OUTPUT) if x==str(old) else x for x in Q.controller_args(0)]]
        job['commands']['julia_tests']=Q.julia_command('iris_campaign.jl','--self-test')
        job['commands']['julia_tests'][-2:]=[str(R.BOOTSTRAP),'--startup-self-test']
        IO.atomic_write(R.QUEUE/'job.json',json.dumps(job,indent=2)+'\n')
        R.check()
        print(json.dumps({'status':'prepared','job':Q.JOB,'output':str(R.OUTPUT),'source_commit':Q.SOURCE,
            'previous_iris_cases':0,'frozen_receiver_source_unchanged':True}),flush=True)

if __name__=='__main__':main()
