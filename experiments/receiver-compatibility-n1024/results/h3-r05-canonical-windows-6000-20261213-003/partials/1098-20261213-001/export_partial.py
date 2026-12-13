"""Verify and publish completed half-rate H3 receipts without changing the run."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed
import argparse
import base64
import csv
import datetime as dt
import hashlib
import io
import json
import sys
import tarfile
import tomllib

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'work'))
from github_owner_access import api, owner_environment

PLAN = ROOT / 'outputs/daria-s2log-h3-r05-canonical-20261212-002'
RUN = PLAN / 'execution-003'
OUT = ROOT / 'outputs/h3-r05-partial-1098-20261213-001'
PAYLOAD = OUT / 'payload'
REMOTE = 'repos/GabrielARL/daria-h23-results'
PREFIX = 'experiments/receiver-compatibility-n1024/results/h3-r05-canonical-windows-6000-20261213-003/partials/1098-20261213-001'
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')

def digest(data):
    return hashlib.sha256(data).hexdigest()

def file_sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()

def git_sha(data):
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()

def read(path):
    return tomllib.loads(path.read_text())

def encoded(value):
    return (json.dumps(value, indent=2, allow_nan=False) + '\n').encode()

def prepare():
    assert not PAYLOAD.exists(), 'Snapshot already prepared; verify the existing immutable payload'
    status = json.loads((RUN / 'status.json').read_text())
    failure = json.loads((RUN / 'failure.json').read_text())
    workers = [read(p) for p in sorted((RUN / 'workers').glob('lane-*/status.toml'))]
    assert len(workers) == 8 and all(x['state'] == 'stopped' for x in workers)
    assert status['status'] == failure['status'] == 'failed' and (RUN / 'STOP').exists()
    run_bytes = (RUN / 'run.toml').read_bytes()
    run, run_sha = tomllib.loads(run_bytes.decode()), digest(run_bytes)
    assert run_sha == status['run_sha256']
    assert run['target_cases'] == 6000 and run['canonical_total_cases'] == 9024
    assert run['code_rate'] == '1/2' and run['ofdm_n'] == 1024 and run['hydrophone'] == 3
    assert run['iterations'] == 50 and not run['early_stop_on_accepted']
    for record in run['sources'].values():
        assert file_sha(Path(record['path'])) == record['sha256'], record['path']
        assert file_sha(RUN / record['snapshot']) == record['sha256'], record['snapshot']
    request_path = PLAN / 'canonical-input-request.toml'
    assert file_sha(request_path) == run['canonical_request_sha256']
    request = read(request_path)
    input_root = Path(run['canonical_input_root'])
    assert file_sha(input_root / 'completion.toml') == run['canonical_input_completion_sha256']
    completion = read(input_root / 'completion.toml')
    assert request['case_ids'] == completion['case_ids'] == run['case_ids']
    smoke = read(RUN / 'smoke.toml')
    parallel = read(RUN / 'parallel-validation.toml')
    assert smoke['status'] == parallel['status'] == 'passed'
    assert smoke['case_count'] == 4 and parallel['full_state_trace_comparisons'] == 64 and parallel['all_exact']
    markers = {p.stem: p for p in (RUN / 'case_completion').glob('*.toml')}
    assert len(markers) == 1098
    assert set(markers) <= set(run['case_ids'])
    assert {p.stem for p in (RUN / 'cases').glob('*.toml')} == set(markers)
    assert {p.stem for p in (RUN / 'states').glob('*.jls')} == set(markers)
    ids = [x for x in run['case_ids'] if x in markers]
    rows, states, members = [], [], {}
    verified_objects = set()
    for case_id in ids:
        marker_data = markers[case_id].read_bytes()
        marker = tomllib.loads(marker_data.decode())
        receipt_data = (RUN / 'cases' / (case_id + '.toml')).read_bytes()
        receipt = tomllib.loads(receipt_data.decode())
        assert marker['case_id'] == receipt['case_id'] == case_id
        assert receipt['status'] == 'complete' and receipt['numerical_status'] == 'passed'
        assert receipt['attempt_id'] == run['attempt_id'] and receipt['source_commit'] == run['source_commit']
        assert receipt['run_sha256'] == marker['run_sha256'] == run_sha
        assert digest(receipt_data) == marker['receipt_sha256']
        assert receipt['state_sha256'] == marker['state_sha256']
        assert receipt['state_persisted_before_payload_scoring'] and receipt['iterations_run'] == 50
        assert receipt['code_rate'] == '1/2' and receipt['ofdm_n'] == 1024 and receipt['hydrophone'] == 3
        assert receipt['configuration']['iterations'] == 50 and not receipt['configuration']['early_stop_on_accepted']
        assert receipt['lane'] == run['case_ids'].index(case_id) % 8 + 1
        assert 0 <= receipt['payload_errors'] <= receipt['payload_bits']
        strict = receipt['crc_valid'] and receipt['syndrome'] == 0 and receipt['known_bits_valid']
        assert receipt['strict_accepted'] == strict
        assert receipt['false_accept'] == (strict and receipt['payload_errors'] > 0)
        state_path = RUN / receipt['state_path']
        assert state_path.resolve().parent == (RUN / 'states').resolve() and state_path.stem == case_id
        assert file_sha(state_path) == marker['state_sha256'], 'State bytes changed: ' + case_id
        identity, expected = receipt['input_identity'], request['cases'][case_id]
        assert identity['case_id'] == case_id and identity['hydrophone'] == 3 and identity['reference_match']
        assert identity['canonical_bundle_completion_sha256'] == run['canonical_input_completion_sha256']
        metadata_path = input_root / 'cases' / (case_id + '.toml')
        assert file_sha(metadata_path) == completion['cases'][case_id] == identity['canonical_case_metadata_sha256']
        meta = read(metadata_path)
        for field in FIVE:
            key = field + '_sha256'
            assert identity[key] == expected[key] == meta['arrays'][field]['sha256']
            object_path = input_root / 'objects' / (expected[key] + '.bin')
            if expected[key] not in verified_objects:
                assert file_sha(object_path) == expected[key]
                verified_objects.add(expected[key])
        for field in ('configuration_sha256', 'payload_bits', 'payload_seed', 'noise_seed', 'snapshot'):
            assert identity[field] == expected[field]
        assert identity['baseline_corrected_match'] == (identity['corrected_sha256'] == expected['corrected_sha256'])
        row = {key: receipt[key] for key in ('case_id', 'lane', 'payload_bits', 'payload_errors', 'crc_valid',
            'syndrome', 'known_bits_valid', 'strict_accepted', 'false_accept', 'iterations_run',
            'frontend_and_setup_seconds', 'solve_seconds', 'complete_decode_seconds', 'completed_utc',
            'state_sha256', 'input_sha256', 'word_sha256')}
        row.update({key: identity[key] for key in ('pilot_id', 'capture', 'snr_db', 'frame', 'baseline_corrected_match')})
        row.update({field + '_sha256': identity[field + '_sha256'] for field in FIVE})
        row['receipt_sha256'] = marker['receipt_sha256']
        rows.append(row)
        states.append({'case_id': case_id, 'state_path': state_path.relative_to(RUN).as_posix(),
            'bytes': state_path.stat().st_size, 'sha256': marker['state_sha256'],
            'receipt_sha256': marker['receipt_sha256'], 'completion_marker_sha256': digest(marker_data)})
        members['cases/' + case_id + '.toml'] = receipt_data
        members['case_completion/' + case_id + '.toml'] = marker_data
        if len(rows) % 200 == 0:
            print('VERIFIED_COMPLETED_CASES', len(rows), flush=True)
    # A stopped, stable capture is required; a partial worker population is not a contiguous prefix.
    assert set(markers) == {p.stem for p in (RUN / 'case_completion').glob('*.toml')}
    assert run_bytes == (RUN / 'run.toml').read_bytes()
    contiguous = next((i for i, x in enumerate(run['case_ids']) if x not in markers), len(run['case_ids']))
    by_lane = {str(i): sum(x['lane'] == i for x in rows) for i in range(1, 9)}
    summary = {'schema_version': 1, 'snapshot_status': 'partial', 'campaign_status': 'stopped_after_controller_error',
        'attempt_id': run['attempt_id'], 'source_commit': run['source_commit'], 'run_sha256': run_sha,
        'ofdm_n': 1024, 'code_rate': '1/2', 'hydrophone': 3, 'completed_cases': len(rows),
        'requested_cases': 6000, 'canonical_total_cases': 9024, 'full_population_complete': False,
        'contiguous_prefix_cases': contiguous, 'highest_completed_canonical_index': max(run['case_ids'].index(x) + 1 for x in ids),
        'completed_by_lane': by_lane, 'completed_case_ids': ids,
        'payload_errors': sum(x['payload_errors'] for x in rows), 'payload_bits': sum(x['payload_bits'] for x in rows),
        'crc_valid_cases': sum(x['crc_valid'] for x in rows), 'strict_accepted_cases': sum(x['strict_accepted'] for x in rows),
        'false_accepts': sum(x['false_accept'] for x in rows),
        'baseline_corrected_matches': sum(x['baseline_corrected_match'] for x in rows),
        'first_completed_utc': min(x['completed_utc'] for x in rows), 'last_completed_utc': max(x['completed_utc'] for x in rows),
        'failure': failure, 'last_controller_completed_count': status['completed_cases'],
        'scope_note': 'Completed cases across eight interleaved assignments; coverage has gaps. Not a full 6000-case or 9024-case curve.',
        'state_storage': 'Full serialized states remain on the Windows runner; this snapshot contains their verified SHA-256 manifest.',
        'created_utc': dt.datetime.now(dt.timezone.utc).isoformat()}
    summary['payload_ber_on_completed_subset'] = summary['payload_errors'] / summary['payload_bits']
    grouped = {}
    for row in rows:
        key = (row['pilot_id'], row['capture'], row['snr_db'])
        group = grouped.setdefault(key, {'pilot_id': key[0], 'capture': key[1], 'snr_db': key[2],
            'completed_cases': 0, 'payload_errors': 0, 'payload_bits': 0, 'strict_accepted_cases': 0, 'false_accepts': 0})
        group['completed_cases'] += 1
        for key in ('payload_errors', 'payload_bits'):
            group[key] += row[key]
        group['strict_accepted_cases'] += row['strict_accepted']
        group['false_accepts'] += row['false_accept']
    summary['groups'] = list(grouped.values())
    validation = {'status': 'passed', 'completed_receipt_and_marker_pairs': len(rows), 'state_files_sha256_verified': len(rows),
        'state_bytes_verified': sum(x['bytes'] for x in states), 'unique_canonical_input_objects_rehashed': len(verified_objects),
        'canonical_five_field_hashes_verified_per_case': True, 'frozen_source_pairs_verified': len(run['sources']),
        'serial_smoke_cases_passed': 4, 'parallel_exact_state_trace_comparisons_passed': 64,
        'new_deserialization_or_decoder_reexecution_performed': False,
        'note': 'This export rehashes every completed state, receipt, marker, canonical input object used, and source snapshot; it does not rerun Julia.'}
    buffer = io.StringIO(newline='')
    writer = csv.DictWriter(buffer, fieldnames=list(rows[0]))
    writer.writeheader(); writer.writerows(rows)
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode='w:gz') as tar:
        for name, data in sorted(members.items()):
            info = tarfile.TarInfo(name); info.size = len(data); info.mtime = 0
            tar.addfile(info, io.BytesIO(data))
    payload = {'summary.json': encoded(summary), 'validation.json': encoded(validation), 'cases.csv': buffer.getvalue().encode(),
        'state-manifest.json': encoded(states), 'receipts-and-markers.tar.gz': archive.getvalue(), 'run.toml': run_bytes,
        'controller-status-at-failure.json': (RUN / 'status.json').read_bytes(), 'failure.json': (RUN / 'failure.json').read_bytes(),
        'worker-status-after-stop.json': encoded(workers), 'export_partial.py': Path(__file__).read_bytes()}
    payload['README.md'] = (f'# H3 N=1024, rate 1/2 — partial results: {len(rows)}/6000\n\n'
        f'All {len(rows)} completed states, scored receipts, and completion markers were SHA-256 verified before publication. '
        'The archive contains every original receipt and completion marker; cases.csv exposes per-case results and input hashes. '
        'The full serialized state files remain on the Windows runner and are indexed by state-manifest.json.\n\n'
        f'Coverage is interleaved across eight worker assignments: the contiguous canonical prefix is {contiguous} cases. '
        'This is an incomplete subset of the requested 6000 of 9024 cases, not a complete performance curve.\n\n'
        'The controller stopped at 2026-12-13 11:10:14 Singapore time after a PermissionError reading lane-8/status.toml. '
        f'Its last progress sample counted {status["completed_cases"]}; the final completion markers prove {len(rows)} saved cases. '
        'All eight workers subsequently recorded a stopped state. The failure evidence is preserved. No resume or solver change is part of this publication.\n\n'
        'The input archive was previously verified for all 6000 requested cases. This export rechecked all five canonical input hashes '
        'for each completed case and rehashed their distinct input objects, every completed state, and the frozen source files. '
        'The four serial smoke cases and 64 exact parallel comparisons passed before production. '
        'Fixed 50 updates and Float64/ComplexF64 precision were retained; corrected-waveform comparison is reported separately. '
        'No new Julia deserialization or solve was performed for this export.\n\n'
        'The frozen run metadata and original controller status are included for provenance. '
        'Controller phase/campaign_launched fields describe the last phase reached; failure.json and worker statuses establish that execution has stopped.\n').encode()
    manifest = {'files': {name: {'bytes': len(data), 'sha256': digest(data)} for name, data in payload.items()},
        'archive_members': {name: {'bytes': len(data), 'sha256': digest(data)} for name, data in members.items()}}
    payload['manifest.json'] = encoded(manifest)
    payload['SHA256SUMS'] = ''.join(digest(data) + '  ' + name + '\n' for name, data in sorted(payload.items())).encode()
    PAYLOAD.mkdir(parents=True)
    for name, data in payload.items():
        (PAYLOAD / name).write_bytes(data)
    message = (f'Publish verified H3 rate-1/2 partial results: {len(rows)}/6000 cases\n\n'
        'N=1024, H3, canonical rate-1/2 inputs; fixed 50 s2-log updates. Publish every completed scored receipt and marker, '
        'per-case CSV, grouped totals, frozen run metadata, all-state checksum manifest, and preserved controller failure. '
        f'Rehash all {len(rows)} serialized states and their receipts, all distinct canonical input objects used by these cases, '
        'and the frozen source closure. The four serial smoke cases and 64 exact parallel comparisons passed before production.\n\n'
        f'The Windows controller stopped on PermissionError reading lane-8/status.toml at 2026-12-13T03:10:14Z. '
        f'Its last live count was {status["completed_cases"]}; workers finished in-flight cases during shutdown, yielding {len(rows)} '
        f'complete checkpoint/receipt/marker triples. All eight workers recorded stopped. Coverage spans interleaved assignments '
        f'with a contiguous prefix of {contiguous}; do not interpret this snapshot as a complete 6000- or 9024-case curve.\n\n'
        'The full state bytes remain locally preserved; this commit contains their verified hashes, not a complete execution bundle. '
        'Remaining work: handle transient Windows status-file read failures without modifying frozen scientific sources, '
        'audit and reuse completed checkpoints, then resume the uncompleted canonical cases. No numerical gates were weakened and '
        'no further canonical inputs are needed for the 6000-case target.\n')
    (OUT / 'commit-message.txt').write_text(message, encoding='utf-8')
    print(json.dumps({'prepared': str(PAYLOAD), 'completed_cases': len(rows), 'contiguous_prefix_cases': contiguous,
        'payload_files': len(payload), 'payload_bytes': sum(map(len, payload.values())), 'validation': validation}), flush=True)

def verify():
    manifest = json.loads((PAYLOAD / 'manifest.json').read_text())
    for name, record in manifest['files'].items():
        data = (PAYLOAD / name).read_bytes()
        assert len(data) == record['bytes'] and digest(data) == record['sha256']
    for line in (PAYLOAD / 'SHA256SUMS').read_text().splitlines():
        expected, name = line.split('  ', 1)
        assert file_sha(PAYLOAD / name) == expected
    with tarfile.open(PAYLOAD / 'receipts-and-markers.tar.gz', 'r:gz') as archive:
        entries = archive.getmembers()
        assert len(entries) == len(manifest['archive_members']) == 2196
        assert {x.name for x in entries} == set(manifest['archive_members'])
        for entry in entries:
            assert entry.isfile()
            data = archive.extractfile(entry).read()
            record = manifest['archive_members'][entry.name]
            assert len(data) == record['bytes'] and digest(data) == record['sha256']
    print('LOCAL_SNAPSHOT_AND_2196_ARCHIVE_MEMBERS_VERIFIED', flush=True)

def verify_remote(tree, wanted, env):
    for part in PREFIX.split('/'):
        listing = api(REMOTE + '/git/trees/' + tree, env)['tree']
        tree = next(x['sha'] for x in listing if x['path'] == part and x['type'] == 'tree')
    listing = api(REMOTE + '/git/trees/' + tree, env)
    assert not listing.get('truncated', False)
    actual = {PREFIX + '/' + x['path']: x['sha'] for x in listing['tree'] if x['type'] == 'blob'}
    assert actual == wanted

def publish():
    verify()
    env, _ = owner_environment()
    paths = sorted(PAYLOAD.iterdir())
    wanted = {PREFIX + '/' + p.name: git_sha(p.read_bytes()) for p in paths}
    message = (OUT / 'commit-message.txt').read_text(encoding='utf-8')
    receipt_path = OUT / 'publication.json'
    if receipt_path.exists():
        receipt = json.loads(receipt_path.read_text())
        commit = api(REMOTE + '/git/commits/' + receipt['commit'], env)
        verify_remote(commit['tree']['sha'], wanted, env)
        assert commit['message'].strip() == message.strip()
        print(json.dumps(receipt, indent=2)); return
    def upload(path):
        data = path.read_bytes()
        blob = api(REMOTE + '/git/blobs', env, 'POST', {'encoding': 'base64', 'content': base64.b64encode(data).decode()})
        assert blob['sha'] == wanted[PREFIX + '/' + path.name]
        print('VERIFIED_REMOTE_BLOB ' + path.name, flush=True)
        return {'path': PREFIX + '/' + path.name, 'mode': '100644', 'type': 'blob', 'sha': blob['sha']}
    with ThreadPoolExecutor(max_workers=3) as pool:
        entries = [f.result() for f in as_completed([pool.submit(upload, p) for p in paths])]
    for _ in range(4):
        head = api(REMOTE + '/git/ref/heads/main', env)['object']['sha']
        previous = api(REMOTE + '/git/commits/' + head, env)
        node = previous['tree']['sha']
        exists = True
        for part in PREFIX.split('/'):
            entry = next((x for x in api(REMOTE + '/git/trees/' + node, env)['tree'] if x['path'] == part), None)
            if entry is None:
                exists = False; break
            assert entry['type'] == 'tree'
            node = entry['sha']
        assert not exists, 'Refusing to overwrite an existing partial snapshot'
        tree = api(REMOTE + '/git/trees', env, 'POST', {'base_tree': previous['tree']['sha'], 'tree': entries})
        commit = api(REMOTE + '/git/commits', env, 'POST', {'message': message, 'tree': tree['sha'], 'parents': [head]})
        if api(REMOTE + '/git/ref/heads/main', env)['object']['sha'] != head:
            continue
        try:
            api(REMOTE + '/git/refs/heads/main', env, 'PATCH', {'sha': commit['sha'], 'force': False})
        except RuntimeError:
            if api(REMOTE + '/git/ref/heads/main', env)['object']['sha'] != commit['sha']:
                raise
        observed = api(REMOTE + '/git/commits/' + commit['sha'], env)
        assert observed['message'].strip() == message.strip()
        verify_remote(observed['tree']['sha'], wanted, env)
        receipt = {'status': 'published', 'branch': 'main', 'commit': commit['sha'], 'parent': head,
            'commit_url': 'https://github.com/GabrielARL/daria-h23-results/commit/' + commit['sha'],
            'snapshot_url': 'https://github.com/GabrielARL/daria-h23-results/tree/' + commit['sha'] + '/' + PREFIX,
            'completed_cases': 1098, 'files_verified': len(paths), 'remote_file_digests_verified': True,
            'campaign_status': 'stopped_after_controller_error'}
        receipt_path.write_bytes(encoded(receipt))
        print(json.dumps(receipt, indent=2), flush=True); return
    raise RuntimeError('Main advanced repeatedly; no forced update attempted')

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--publish', action='store_true')
    args = parser.parse_args()
    if not PAYLOAD.exists():
        prepare()
    verify()
    if args.publish:
        publish()
