"""Additively publish the verified second resume and queued watcher repair."""
from pathlib import Path
import json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import publish_h3_half_resume as P
import h3_half_resume002_audit as A
import iris_h3_queue_config as Q
import h3_status_journal as J

P.OUT=A.RESUME
P.STAGE=P.OUT/'publication'
P.PREFIX='experiments/receiver-compatibility-n1024/results/h3-r05-canonical-windows-6000-20261213-003/resume-002'

def prepare():
    proof=json.loads((P.OUT/'resume-verification.json').read_text())
    reg=json.loads((P.OUT/'registration.json').read_text())
    assert proof['status']=='passed' and proof['preserved_cases']==4005 and proof['original_1098_unchanged']
    assert proof['fresh_exact_parallel_comparisons']==64 and proof['cpu_active_workers']==proof['workers_with_new_production_results']==8
    files={name:(P.OUT/name).read_bytes() for name in ('README.md','registration.json','preservation-proof.json',
        'resume-verification.json','status-journal-tests.log','launch.json')}
    for name,record in reg['sources'].items():
        data=Path(record['path']).read_bytes()
        assert P.sha(data)==record['sha256']==P.sha(Path(record['snapshot']).read_bytes())
        files['implementation/'+name]=data
    for name in ('verify_h3_resume002.py','publish_h3_resume002.py','h3_status.py'):
        files['implementation/'+name]=(Q.ROOT/'work'/name).read_bytes()
    for name in ('failure.json','STOP','status.json'):
        files['prior-stop/'+name]=(P.OUT/'prior-stop'/name).read_bytes()
    files['parallel-recheck.toml']=Path(proof['parallel_recheck_path']).read_bytes()
    assert P.sha(files['parallel-recheck.toml'])==proof['parallel_recheck_sha256']
    files['iris-queue-repair.json']=(Q.QUEUE/'repair-002/registration.json').read_bytes()
    files['CURRENT_RUNNERS.md']=(Q.QUEUE/'CURRENT_RUNNERS.md').read_bytes()
    files['iris-watcher-status.json']=json.dumps(J.latest(Q.QUEUE/'status.json'),indent=2).encode()
    files['manifest.json']=json.dumps({'files':{k:{'bytes':len(v),'sha256':P.sha(v)} for k,v in files.items()}},indent=2).encode()
    message=('Prevent locked Windows status mirrors from stopping H3; resume with 4005 cases preserved\n\n'
        'S2 stopped when status.json replacement remained denied beyond its five-second retry window. '
        'A separate supervision adapter now fsyncs immutable, hashed progress snapshots before attempting a bounded conventional status mirror. '
        'A locked mirror is deferred; readers use the latest authenticated snapshot. Disk failures, malformed records, '
        'checkpoint writes, commands, worker failures and numerical gates remain strict. Preserve the previous failure, STOP and status.\n\n'
        'Authenticate all 4005 saved state/receipt/marker triples, including byte identity for the original 1098 published cases. '
        'Resume the unchanged frozen S2 solver, worker, source closure, run manifest and canonical input bundle on eight CPU-pinned Julia workers '
        'for the remaining 1995 cases. The original workers rehash and deserialize every saved checkpoint before skipping it.\n\n'
        'Validation: seven status-journal regressions, including real cross-process and exclusive Windows read locks; '
        'authenticated serial smoke; 64 fresh exact parallel comparisons; authenticated new production on every lane; '
        f'all eight workers CPU-active and {proof["completed_cases"]}/6000 complete at verification. '
        'All 4005 prior receipt/marker digests remain unchanged after production resumes.\n\n'
        'Restart the IRIS-R12-H3-001 offline watcher using registered v2 supervision wrappers. Apply the same progress repair to its future '
        'controller while leaving source 4605e5f, H3 range 1-6000, legacy likelihood, one-worker assignment, native budgets and all predecessor/test/preflight '
        'gates unchanged. IRIS has not launched; it must wait for authenticated S2 completion and worker/lock release.\n')
    P.STAGE.mkdir()
    for name,data in files.items():
        path=P.STAGE/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
    (P.OUT/'commit-message.txt').write_text(message,encoding='utf-8')

P.prepare=prepare
if __name__=='__main__':P.main()
