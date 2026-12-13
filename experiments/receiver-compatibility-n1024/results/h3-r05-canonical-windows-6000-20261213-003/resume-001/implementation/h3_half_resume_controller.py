"""Resume the frozen H3 run with Windows-safe controller I/O only."""
from pathlib import Path
import argparse
import datetime as dt
import hashlib
import json
import msvcrt
import os
import shutil
import sys
import tomllib

sys.path.insert(0, str(Path(__file__).resolve().parent))
import h3_half_canonical_controller as original
import h3_windows_status_io as safe_io

ROOT = Path(__file__).resolve().parent.parent
RUN = original.OUT
RESUME = RUN / 'resume-001'
BASELINE = ROOT / 'outputs/h3-r05-partial-1098-20261213-001/payload'
RUN_SHA = '633a368d20d1dca8db54e9f6e611f205949339b46f9fc3ae9f5001e486ba30db'
FILES = ('h3_half_resume_controller.py', 'h3_windows_status_io.py', 'test_h3_windows_status_io.py')

def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()

def write_json(path, value):
    safe_io.atomic_write(path, json.dumps(value, indent=2, allow_nan=False) + '\n')

def audit_preserved():
    assert sha(RUN / 'run.toml') == RUN_SHA
    run = tomllib.loads((RUN / 'run.toml').read_text())
    baseline_manifest = json.loads((BASELINE / 'manifest.json').read_text())
    assert sha(BASELINE / 'state-manifest.json') == baseline_manifest['files']['state-manifest.json']['sha256']
    records = json.loads((BASELINE / 'state-manifest.json').read_text())
    assert len(records) == 1098
    ids = {x['case_id'] for x in records}
    assert len(ids) == 1098 and ids <= set(run['case_ids'])
    assert {p.stem for p in (RUN / 'case_completion').glob('*.toml')} == ids
    assert {p.stem for p in (RUN / 'cases').glob('*.toml')} == ids
    assert {p.stem for p in (RUN / 'states').glob('*.jls')} == ids
    by_lane = {str(i): 0 for i in range(1, 9)}
    for record in records:
        case_id = record['case_id']
        state = (RUN / record['state_path']).resolve()
        assert state.parent == (RUN / 'states').resolve() and not state.is_symlink()
        assert state.stat().st_size == record['bytes'] and sha(state) == record['sha256']
        receipt_path = RUN / 'cases' / (case_id + '.toml')
        marker_path = RUN / 'case_completion' / (case_id + '.toml')
        assert sha(receipt_path) == record['receipt_sha256']
        assert sha(marker_path) == record['completion_marker_sha256']
        receipt = tomllib.loads(receipt_path.read_text())
        marker = tomllib.loads(marker_path.read_text())
        assert receipt['run_sha256'] == marker['run_sha256'] == RUN_SHA
        assert receipt['state_sha256'] == marker['state_sha256'] == record['sha256']
        lane = run['case_ids'].index(case_id) % 8 + 1
        assert receipt['lane'] == lane
        by_lane[str(lane)] += 1
    for source in run['sources'].values():
        assert sha(source['path']) == source['sha256']
        assert sha(RUN / source['snapshot']) == source['sha256']
    original.validate_smoke(RUN, original.SMOKE)
    workers = [safe_io.read_status(p) for p in sorted((RUN / 'workers').glob('lane-*/status.toml'))]
    assert len(workers) == 8 and all(w['state'] == 'stopped' for w in workers)
    assert not list((RUN / 'workers').glob('lane-*/command.toml'))
    return {'status': 'passed', 'verified_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
        'preserved_completed_cases': 1098, 'remaining_cases': 4902, 'completed_by_lane': by_lane,
        'run_sha256': RUN_SHA, 'frozen_source_pairs_verified': len(run['sources']),
        'baseline_state_manifest_sha256': sha(BASELINE / 'state-manifest.json'),
        'state_receipt_marker_triples_sha256_verified': 1098,
        'preserved_case_ids': [x for x in run['case_ids'] if x in ids]}

def prepare():
    assert not RESUME.exists(), 'Resume registration already exists; use --launch after reviewing it'
    failure = json.loads((RUN / 'failure.json').read_text())
    assert 'Permission denied' in failure['error'] and 'lane-8' in failure['error'] and 'status.toml' in failure['error']
    assert (RUN / 'STOP').exists()
    proof = audit_preserved()
    RESUME.mkdir()
    sources = {}
    for name in FILES:
        source = ROOT / 'work' / name
        target = RESUME / 'source_snapshot' / name
        target.parent.mkdir(exist_ok=True)
        data = source.read_bytes()
        with target.open('xb') as stream:
            stream.write(data); stream.flush(); os.fsync(stream.fileno())
        assert sha(source) == sha(target)
        sources[name] = {'path': str(source), 'sha256': sha(source), 'snapshot': str(target)}
    prior = RESUME / 'prior-stop'
    prior.mkdir()
    for name in ('status.json', 'failure.json', 'STOP'):
        source = (RUN / name).resolve()
        target = (prior / name).resolve()
        assert source.parent == RUN.resolve() and target.parent == prior.resolve()
        if name == 'status.json':
            shutil.copy2(source, target)
            assert sha(source) == sha(target)
        else:
            before = sha(source)
            source.rename(target)
            assert sha(target) == before
    write_json(RESUME / 'preservation-proof.json', proof)
    registration = {'status': 'ready', 'resume_id': 'h3-r05-resume-001', 'run_sha256': RUN_SHA,
        'original_attempt_id': 'DARIA-S2LOG-H3-N1024-R05-CANONICAL-20261213-003',
        'preserved_cases': 1098, 'remaining_cases': 4902, 'workers': 8,
        'change': 'Controller-only shared-delete file handles and bounded retries for transient Windows file access failures.',
        'scientific_sources_unchanged': True, 'run_manifest_unchanged': True,
        'resume_behavior': 'Unchanged worker audits completed markers and skips their solves; exact 64-comparison gate repeats before dispatch.',
        'prior_failure': failure, 'sources': sources, 'preservation_proof_sha256': sha(RESUME / 'preservation-proof.json')}
    write_json(RESUME / 'registration.json', registration)
    (RESUME / 'README.md').write_text(
        '# H3 rate-1/2 resume 001\n\n'
        'The original run manifest, solver, Julia worker, configuration and all 1098 completed checkpoint/receipt/marker triples are unchanged. '
        'The prior STOP and failure records are archived in prior-stop; no failure evidence was discarded.\n\n'
        'The separate Python wrapper uses Windows read handles with FILE_SHARE_READ, FILE_SHARE_WRITE and FILE_SHARE_DELETE. '
        'Brief access, sharing or replacement-gap errors are retried for at most five seconds. Persistent access errors, malformed TOML '
        'and numerical worker failures still fail closed. Controller file replacement also retries transient lock failures. '
        'Recovered retries are logged in io-events.jsonl.\n\n'
        'The unchanged controller repeats all 64 parallel comparisons and sends the original 750-case assignment to each of eight workers. '
        'Each worker deserializes and audits its existing completed states before skipping them; only the 4902 missing cases are solved. '
        'The live total is counted from completion markers, so it does not reset to zero during startup.\n\n'
        'Launch from the workspace root: outputs/daria-windows/runtime/python/python.exe work/h3_half_resume_controller.py --launch\n',
        encoding='utf-8')
    print(json.dumps({'prepared': str(RESUME), 'preserved_cases': 1098, 'remaining_cases': 4902}), flush=True)

def launch():
    registration = json.loads((RESUME / 'registration.json').read_text())
    assert registration['run_sha256'] == RUN_SHA and sha(RUN / 'run.toml') == RUN_SHA
    for record in registration['sources'].values():
        assert sha(record['path']) == sha(record['snapshot']) == record['sha256']
    assert not (RUN / 'STOP').exists() and not (RUN / 'failure.json').exists()
    proof = audit_preserved()
    write_json(RESUME / 'launch-preservation-proof.json', proof)
    strict_read = original.read_toml
    def event(record):
        record['utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
        with (RESUME / 'io-events.jsonl').open('a', encoding='utf-8') as stream:
            stream.write(json.dumps(record) + '\n')
    def read_toml(path):
        path = Path(path)
        if path.name == 'status.toml' and path.parent.parent == RUN / 'workers':
            return safe_io.read_status(path, event=event)
        return strict_read(path)
    def atomic(path, data):
        safe_io.atomic_write(path, data, event=event)
    def json_write(path, obj):
        if Path(path) == RUN / 'status.json':
            obj['resume_id'] = registration['resume_id']
            obj['preserved_cases_at_resume'] = 1098
            obj['completed_cases'] = sum(1 for _ in (RUN / 'case_completion').glob('*.toml'))
            obj['new_cases_since_resume'] = obj['completed_cases'] - 1098
            obj['status_file_io'] = 'shared-delete read handles; bounded transient retries'
        atomic(path, json.dumps(obj, indent=2, allow_nan=False) + '\n')
    original.read_toml = read_toml
    original.atomic = atomic
    original.json_write = json_write
    print('RESUMING_VERIFIED_H3_HALF preserved=1098 remaining=4902 workers=8', flush=True)
    original.main()

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--prepare', action='store_true')
    parser.add_argument('--launch', action='store_true')
    args = parser.parse_args()
    assert args.prepare != args.launch, 'Select exactly one of --prepare or --launch'
    # Separate resume lock prevents duplicate wrappers; the frozen controller also holds its original lock.
    with (RUN / 'resume-controller.lock').open('a+b') as lock:
        lock.seek(0); lock.write(b'1'); lock.flush(); lock.seek(0)
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        if args.prepare:
            with (RUN / 'controller.lock').open('r+b') as controller_lock:
                msvcrt.locking(controller_lock.fileno(), msvcrt.LK_NBLCK, 1)
                prepare()
        else:
            launch()
