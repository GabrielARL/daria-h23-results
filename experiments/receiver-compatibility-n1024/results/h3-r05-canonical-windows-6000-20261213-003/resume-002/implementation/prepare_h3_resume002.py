"""Register a reviewed infrastructure repair; retain every prior failure."""
from pathlib import Path
import datetime as dt,json,os,shutil,subprocess,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_half_resume002_audit as A
import h3_half_resume_controller as OLD
import h3_windows_status_io as IO
import iris_h3_queue_config as Q
from iris_h3_handoff_gate import lock_existing

FILES=('h3_status_journal.py','test_h3_status_journal.py','h3_half_resume002_audit.py',
    'h3_half_resume002_controller.py','iris_h3_windows_controller_v2.py','iris_h3_handoff_v2.py','prepare_h3_resume002.py')

def main():
    with lock_existing([A.RUN/'resume-controller.lock',A.RUN/'controller.lock',Q.QUEUE/'watcher.lock']):
        A.no_old_workers()
        assert not Q.OUTPUT.exists() and not (Q.QUEUE/'failure.json').exists()
        assert not (A.RESUME/'registration.json').exists()
        proof=json.loads((A.RESUME/'preservation-proof.json').read_text())
        assert proof['preserved_cases']==4005 and proof['original_1098_unchanged']
        failure=json.loads((A.RUN/'failure.json').read_text())
        assert '[WinError 5]' in failure['error'] and 'status.json' in failure['error']
        assert (A.RUN/'STOP').exists()
        assert json.loads(IO.read_shared_bytes(Q.QUEUE/'status.json'))['phase']=='cancelled'
        sources={}
        for name in FILES:
            source=Q.ROOT/'work'/name;target=A.RESUME/'source_snapshot'/name
            target.parent.mkdir(exist_ok=True)
            with target.open('xb') as out:out.write(source.read_bytes());out.flush();os.fsync(out.fileno())
            assert OLD.sha(source)==OLD.sha(target)
            sources[name]={'path':str(source),'snapshot':str(target),'sha256':OLD.sha(source)}
        result=subprocess.run([sys.executable,str(Q.ROOT/'work/test_h3_status_journal.py'),'-v'],
            capture_output=True,text=True,creationflags=subprocess.CREATE_NO_WINDOW)
        (A.RESUME/'status-journal-tests.log').write_text(result.stdout+result.stderr)
        assert result.returncode==0
        prior=A.RESUME/'prior-stop';prior.mkdir()
        for name in ('status.json','failure.json','STOP'):
            source=(A.RUN/name).resolve();target=(prior/name).resolve()
            assert source.parent==A.RUN.resolve() and target.parent==prior.resolve()
            before=OLD.sha(source)
            if name=='status.json':shutil.copy2(source,target)
            else:source.rename(target)
            assert OLD.sha(target)==before
        repair=Q.QUEUE/'repair-002';repair.mkdir()
        for name in ('CANCEL','status.json','automation.json'):
            source=(Q.QUEUE/name).resolve();target=(repair/name).resolve()
            assert source.parent==Q.QUEUE.resolve() and target.parent==repair.resolve()
            before=OLD.sha(source);source.rename(target);assert OLD.sha(target)==before
        registration={'status':'ready','resume_id':'h3-r05-resume-002','utc':dt.datetime.now(dt.timezone.utc).isoformat(),
            'run_sha256':OLD.RUN_SHA,'preserved_cases':4005,'remaining_cases':1995,'workers':8,
            'scientific_sources_unchanged':True,'run_manifest_unchanged':True,
            'authorization':'User: fix those; explicit recovery of status-file infrastructure failure',
            'change':'Immutable fsynced status snapshots; a locked conventional status mirror is deferred. All checkpoint, command, failure, input and numerical gates remain strict.',
            'prior_failure':failure,'sources':sources,'preservation_proof_sha256':OLD.sha(A.RESUME/'preservation-proof.json'),
            'status_regression_tests':7,'iris_launch_still_requires_original_gates':True}
        IO.atomic_write(A.RESUME/'registration.json',json.dumps(registration,indent=2)+'\n')
        IO.atomic_write(repair/'registration.json',json.dumps(registration,indent=2)+'\n')
        print(json.dumps({'status':'ready','preserved_cases':4005,'remaining_cases':1995,'workers':8}),flush=True)

if __name__=='__main__':main()
