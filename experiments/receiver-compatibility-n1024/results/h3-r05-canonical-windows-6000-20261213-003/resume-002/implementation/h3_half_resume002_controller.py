"""Second, explicit S2 resume: durable telemetry; frozen scientific execution."""
from pathlib import Path
import datetime as dt,json,msvcrt,os,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_half_resume_controller as OLD
import h3_half_resume002_audit as A
import h3_status_journal as J
import h3_windows_status_io as IO
RUN=A.RUN;RESUME=A.RESUME

def check_registration():
    registration=json.loads((RESUME/'registration.json').read_text())
    for r in registration['sources'].values():
        assert OLD.sha(r['path'])==OLD.sha(r['snapshot'])==r['sha256']
    assert OLD.sha(RESUME/'preservation-proof.json')==registration['preservation_proof_sha256']
    assert OLD.sha(RUN/'run.toml')==OLD.RUN_SHA
    return registration

def launch():
    registration=check_registration()
    assert not (RUN/'STOP').exists() and not (RUN/'failure.json').exists()
    assert not (RESUME/'launch.json').exists(),'Explicit review required before another receiver launch'
    A.no_old_workers()
    proof=json.loads((RESUME/'preservation-proof.json').read_text())
    ids={r['case_id'] for r in proof['records']}
    assert len(ids)==4005 and proof['original_1098_unchanged']
    assert {p.stem for p in (RUN/'case_completion').glob('*.toml')}==ids
    for r in proof['records']:
        assert OLD.sha(RUN/'cases'/(r['case_id']+'.toml'))==r['receipt_sha256']
        assert OLD.sha(RUN/'case_completion'/(r['case_id']+'.toml'))==r['completion_marker_sha256']
        assert (RUN/r['state_path']).stat().st_size==r['bytes']
    strict_read=OLD.original.read_toml
    def event(record):
        record['utc']=dt.datetime.now(dt.timezone.utc).isoformat()
        with (RESUME/'io-events.jsonl').open('a',encoding='utf-8') as stream:
            stream.write(json.dumps(record)+'\n')
    def read_toml(path):
        if Path(path).name=='status.toml' and Path(path).parent.parent==RUN/'workers':
            return IO.read_status(path,event=event)
        return strict_read(path)
    def atomic(path,data):return J.routed_write(path,data,event=event)
    def json_write(path,obj):
        if Path(path)==RUN/'status.json':
            obj.update(resume_id='h3-r05-resume-002',preserved_cases_at_resume=4005,
                completed_cases=sum(1 for _ in (RUN/'case_completion').glob('*.toml')),
                status_file_io='immutable fsynced status journal; nonfatal locked mirror; shared-delete reads')
            obj['new_cases_since_resume']=obj['completed_cases']-4005
        return atomic(path,json.dumps(obj,indent=2,allow_nan=False)+'\n')
    OLD.original.read_toml=read_toml
    OLD.original.atomic=atomic
    OLD.original.json_write=json_write
    IO.atomic_write(RESUME/'launch.json',json.dumps({'pid':os.getpid(),'utc':dt.datetime.now(dt.timezone.utc).isoformat(),
        'preserved_cases':4005,'remaining_cases':1995,'workers':8,'run_sha256':OLD.RUN_SHA})+'\n')
    print('RESUMING_VERIFIED_H3_HALF preserved=4005 remaining=1995 workers=8',flush=True)
    OLD.original.main()

if __name__=='__main__':
    with (RUN/'resume-controller.lock').open('r+b') as lock:
        msvcrt.locking(lock.fileno(),msvcrt.LK_NBLCK,1)
        launch()
