"""Completion and integrity gates for a non-overlapping offline handoff."""
from contextlib import contextmanager,ExitStack
from pathlib import Path
import hashlib,json,msvcrt,tomllib

def sha(path):
    with Path(path).open('rb') as stream:return hashlib.file_digest(stream,'sha256').hexdigest()

def completion_ready(status,completion,workers,run_sha):
    return bool(status.get('phase')=='target_reached' and status.get('completed_cases')==6000
        and status.get('status')!='failed' and completion.get('status')=='target_reached'
        and completion.get('completed_cases')==6000 and completion.get('state_readback_audits')==6000
        and completion.get('run_sha256')==run_sha and completion.get('full_population_complete') is False
        and len(workers)==8 and {w.get('lane') for w in workers}==set(range(1,9))
        and all(w.get('state')=='stopped' for w in workers))

@contextmanager
def lock_existing(paths):
    with ExitStack() as stack:
        for path in paths:
            stream=stack.enter_context(Path(path).open('r+b'))
            stream.seek(0)
            msvcrt.locking(stream.fileno(),msvcrt.LK_NBLCK,1)
        yield

def verify_predecessor(root,expected_sha):
    root=Path(root)
    assert sha(root/'run.toml')==expected_sha
    run=tomllib.loads((root/'run.toml').read_text())
    complete=json.loads((root/'completion.json').read_text())
    assert complete['run_sha256']==expected_sha and complete['state_readback_audits']==6000
    expected=set(run['case_ids']);assert len(expected)==6000
    for folder,suffix in (('cases','.toml'),('case_completion','.toml'),('states','.jls')):
        assert {p.stem for p in (root/folder).glob('*'+suffix)}==expected
        assert all(p.suffix==suffix for p in (root/folder).iterdir())
    totals={key:0 for key in ('payload_errors','payload_bits','strict_accepted','false_accept')}
    for case_id in run['case_ids']:
        receipt_path=root/'cases'/(case_id+'.toml')
        receipt=tomllib.loads(receipt_path.read_text())
        marker=tomllib.loads((root/'case_completion'/(case_id+'.toml')).read_text())
        assert receipt['case_id']==marker['case_id']==case_id
        assert receipt['run_sha256']==marker['run_sha256']==expected_sha
        assert receipt['status']=='complete' and receipt['numerical_status']=='passed' and receipt['iterations_run']==50
        assert sha(receipt_path)==marker['receipt_sha256']
        state=(root/receipt['state_path']).resolve()
        assert state.parent==(root/'states').resolve() and state.stem==case_id
        assert sha(state)==receipt['state_sha256']==marker['state_sha256']
        for key in totals:totals[key]+=receipt[key]
    assert complete['totals']==totals
    return {'status':'passed','completed_states_receipts_markers_verified':6000,'run_sha256':expected_sha,
        'completion_sha256':sha(root/'completion.json'),'totals':totals,'original_outputs_modified':False}
