"""Verify preserved baseline bytes and one new production result per resumed lane."""
from pathlib import Path
import datetime as dt
import hashlib
import json
import sys
import tomllib
sys.path.insert(0, str(Path(__file__).resolve().parent))
from h3_windows_status_io import read_shared_bytes, retry, atomic_write

ROOT = Path(__file__).resolve().parent.parent
RUN = ROOT / 'outputs/daria-s2log-h3-r05-canonical-20261212-002/execution-003'
RESUME = RUN / 'resume-001'
BASE = ROOT / 'outputs/h3-r05-partial-1098-20261213-001/payload'

def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()

def read(path):
    return tomllib.loads(Path(path).read_text())

def status():
    data = json.loads(retry(lambda: read_shared_bytes(RUN / 'status.json')))
    assert data['resume_id'] == 'h3-r05-resume-001' and data['phase'] == 'campaign_running' and data['campaign_launched']
    assert not (RUN / 'STOP').exists() and not (RUN / 'failure.json').exists()
    assert (dt.datetime.now(dt.timezone.utc) - dt.datetime.fromisoformat(data['updated_utc'])).total_seconds() < 45
    return data

def verify():
    initial = status()
    baseline = json.loads((BASE / 'state-manifest.json').read_text())
    proof = json.loads((RESUME / 'preservation-proof.json').read_text())
    run = read(RUN / 'run.toml')
    assert sha(BASE / 'state-manifest.json') == proof['baseline_state_manifest_sha256']
    assert sha(RUN / 'run.toml') == initial['run_sha256'] == proof['run_sha256']
    old_ids = {x['case_id'] for x in baseline}
    assert len(old_ids) == 1098
    for record in baseline:
        case_id = record['case_id']
        assert sha(RUN / record['state_path']) == record['sha256']
        assert sha(RUN / 'cases' / (case_id + '.toml')) == record['receipt_sha256']
        assert sha(RUN / 'case_completion' / (case_id + '.toml')) == record['completion_marker_sha256']
    checked = []
    for lane in range(1, 9):
        assignment = run['case_ids'][lane - 1::8]
        count = proof['completed_by_lane'][str(lane)]
        assert old_ids.intersection(assignment) == set(assignment[:count])
        case_id = assignment[count]
        receipt_path = RUN / 'cases' / (case_id + '.toml')
        receipt = read(receipt_path)
        marker = read(RUN / 'case_completion' / (case_id + '.toml'))
        assert receipt['case_id'] == marker['case_id'] == case_id and receipt['lane'] == lane
        assert receipt['run_sha256'] == marker['run_sha256'] == proof['run_sha256']
        assert sha(receipt_path) == marker['receipt_sha256']
        assert sha(RUN / receipt['state_path']) == receipt['state_sha256'] == marker['state_sha256']
        assert receipt['numerical_status'] == 'passed' and receipt['iterations_run'] == 50
        assert receipt['state_persisted_before_payload_scoring']
        checked.append({'lane': lane, 'preserved_cases': count, 'first_new_case': case_id,
            'receipt_and_state_sha256_verified': True})
    current = status()
    rows = current['worker_status']
    assert len(rows) == 8 and {r['logical_cpu'] for r in rows} == set(range(8))
    assert len({r['pid'] for r in rows}) == 8 and current['cpu_active_workers_since_poll'] == 8
    assert all(r['kind'] == 'campaign' and r['done'] > proof['completed_by_lane'][str(r['lane'])] for r in rows)
    token = rows[0]['token'].split('-campaign-')[0]
    parallel_path = RUN / ('parallel-recheck-' + token + '.toml')
    parallel = read(parallel_path)
    assert parallel['status'] == 'passed' and parallel['all_exact'] and parallel['full_state_trace_comparisons'] == 64
    record = {'status': 'passed', 'verified_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
        'run_sha256': proof['run_sha256'], 'preserved_state_receipt_marker_triples_unchanged': 1098,
        'fresh_exact_parallel_comparisons': 64, 'parallel_recheck_path': str(parallel_path),
        'parallel_recheck_sha256': sha(parallel_path), 'workers_with_new_production_results': 8,
        'cpu_active_workers': current['cpu_active_workers_since_poll'], 'logical_cpu_equivalents': current['logical_cpu_equivalents'],
        'completed_cases': current['completed_cases'], 'new_cases_since_resume': current['new_cases_since_resume'],
        'verified_new_cases': checked, 'live_status': current}
    atomic_write(RESUME / 'resume-verification.json', json.dumps(record, indent=2) + '\n')
    print(json.dumps({k: v for k, v in record.items() if k not in ('live_status', 'verified_new_cases')}, indent=2))

if __name__ == '__main__':
    verify()
