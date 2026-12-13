"""Publish the authenticated 6000-case H3 target, preserving the 9024-case scope."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed
import argparse
import base64
import csv
import datetime as dt
import hashlib
import io
import json
import re
import sys
import tarfile
import time
import tomllib

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'work'))
from github_owner_access import api, owner_environment
from h3_windows_status_io import read_shared_bytes, retry
from h3_status_journal import latest as latest_status

PLAN = ROOT / 'outputs/daria-s2log-h3-r05-canonical-20261212-002'
RUN = PLAN / 'execution-003'
OUT = PAYLOAD = None
REMOTE = 'repos/GabrielARL/daria-h23-results'
PREFIX = None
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

def live_status():
    return latest_status(RUN / 'status.json')

def prepare():
    assert not PAYLOAD.exists(), 'Snapshot already prepared; verify the existing immutable payload'
    status = live_status()
    assert status['phase'] == 'target_reached' and status['campaign_launched'] and status['completed_cases'] == 6000
    assert not (RUN / 'STOP').exists() and not (RUN / 'failure.json').exists()
    assert status['resume_id'] == 'h3-r05-resume-002'
    complete_bytes = (RUN / 'completion.json').read_bytes()
    complete = json.loads(complete_bytes)
    assert complete['status'] == 'target_reached' and complete['completed_cases'] == complete['state_readback_audits'] == 6000
    assert complete['run_sha256'] == status['run_sha256'] and complete['full_population_complete'] is False
    stopped = [read(p) for p in sorted((RUN / 'workers').glob('lane-*/status.toml'))]
    assert len(stopped) == 8 and {r['lane'] for r in stopped} == set(range(1, 9)) and all(r['state'] == 'stopped' for r in stopped)
    capture_started = dt.datetime.now(dt.timezone.utc).isoformat()
    markers = {p.stem: p for p in (RUN / 'case_completion').glob('*.toml')}
    capture_finished = dt.datetime.now(dt.timezone.utc).isoformat()
    assert len(markers) == 6000
    print('CAPTURED_COMPLETED_CASES', len(markers), 'TARGET_COMPLETE_WORKERS_STOPPED', flush=True)
    resume = RUN / 'resume-002'
    registration = json.loads((resume / 'registration.json').read_text())
    resumed = json.loads((resume / 'resume-verification.json').read_text())
    assert resumed['status'] == 'passed' and resumed['fresh_exact_parallel_comparisons'] == 64
    assert resumed['preserved_cases'] == 4005 and resumed['original_1098_unchanged']
    assert resumed['all_preserved_receipt_and_marker_hashes_unchanged']
    assert resumed['native_saved_state_audits_completed_by_all_lanes']
    assert resumed['workers_with_new_production_results'] == 8
    preservation_path = resume / 'preservation-proof.json'
    assert file_sha(preservation_path) == registration['preservation_proof_sha256'] == resumed['preservation_proof_sha256']
    preserved = {r['case_id']: r for r in json.loads(preservation_path.read_text())['records']}
    assert len(preserved) == 4005 and set(preserved) <= set(markers)
    for record in registration['sources'].values():
        assert file_sha(Path(record['path'])) == file_sha(Path(record['snapshot'])) == record['sha256']
    baseline_root = ROOT / 'outputs/h3-r05-partial-1098-20261213-001/payload'
    baseline_manifest = json.loads((baseline_root / 'manifest.json').read_text())
    assert file_sha(baseline_root / 'state-manifest.json') == baseline_manifest['files']['state-manifest.json']['sha256']
    baseline = {r['case_id']: r for r in json.loads((baseline_root / 'state-manifest.json').read_text())}
    assert len(baseline) == 1098 and set(baseline) <= set(markers)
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
    assert len(markers) == 6000
    assert set(markers) == set(run['case_ids'])
    assert set(markers) <= {p.stem for p in (RUN / 'cases').glob('*.toml')}
    assert set(markers) <= {p.stem for p in (RUN / 'states').glob('*.jls')}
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
        if case_id in preserved:
            old = preserved[case_id]
            assert receipt['state_sha256'] == old['sha256'] and state_path.stat().st_size == old['bytes']
            assert digest(receipt_data) == old['receipt_sha256']
            assert digest(marker_data) == old['completion_marker_sha256']
        if case_id in baseline:
            old = baseline[case_id]
            assert receipt['state_sha256'] == old['sha256'] and state_path.stat().st_size == old['bytes']
            assert digest(receipt_data) == old['receipt_sha256']
            assert digest(marker_data) == old['completion_marker_sha256']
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
    # Completed artifacts are immutable. Newly completed cases stay outside this captured set.
    assert set(markers) <= {p.stem for p in (RUN / 'case_completion').glob('*.toml')}
    assert run_bytes == (RUN / 'run.toml').read_bytes()
    contiguous = next((i for i, x in enumerate(run['case_ids']) if x not in markers), len(run['case_ids']))
    by_lane = {str(i): sum(x['lane'] == i for x in rows) for i in range(1, 9)}
    finish_status = live_status()
    assert contiguous == 6000 and complete_bytes == (RUN / 'completion.json').read_bytes()
    totals = {key: sum(row[key] for row in rows) for key in ('payload_errors', 'payload_bits', 'false_accept')}
    totals['strict_accepted'] = sum(row['strict_accepted'] for row in rows)
    assert totals == complete['totals']
    terminal_results = {}
    for lane in range(1, 9):
        terminal = read(RUN / 'workers' / ('lane-' + str(lane)) / ('result-' + status['worker_status'][lane-1]['token'] + '.toml'))
        assert terminal['status'] == 'passed' and terminal['cases'] == terminal['checkpoints_audited'] == 750
        terminal_results[str(lane)] = terminal
    summary = {'schema_version': 2, 'snapshot_status': 'requested_target_complete', 'campaign_status_at_capture': status['phase'],
        'campaign_status_at_export_end': finish_status.get('status', finish_status['phase']),
        'snapshot_marker_inventory_started_utc': capture_started, 'snapshot_marker_inventory_finished_utc': capture_finished,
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
        'controller_count_at_capture': status['completed_cases'], 'controller_count_at_export_end': finish_status['completed_cases'],
        'resume_id': status['resume_id'], 'preserved_baseline_cases': 1098, 'new_cases_since_baseline': len(rows) - 1098,
        'preserved_cases_at_resume002': 4005, 'new_cases_since_resume002': len(rows) - 4005,
        'scope_note': 'All requested canonical cases 1-6000 are complete and audited. The full 9024-case H3 population is not complete.',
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
        'resume_parallel_exact_comparisons_passed': 64, 'resume_source_files_verified': len(registration['sources']),
        'preserved_baseline_state_receipt_marker_triples_unchanged': 1098,
        'resume002_state_receipt_marker_triples_unchanged': 4005,
        'terminal_worker_checkpoint_readback_audits': 6000,
        'completion_totals_match_all_receipts': True,
        'all_eight_prior_workers_stopped': True,
        'concurrent_production_paused_or_modified': False,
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
        'controller-status-at-capture.json': encoded(status), 'controller-status-at-export-end.json': encoded(finish_status),
        'resume-registration.json': (resume / 'registration.json').read_bytes(),
        'resume-verification.json': (resume / 'resume-verification.json').read_bytes(),
        'resume-preservation-proof.json': preservation_path.read_bytes(),
        'completion.json': complete_bytes,
        'terminal-worker-audits.json': encoded(terminal_results),
        'export_partial.py': Path(__file__).read_bytes()}
    payload['README.md'] = (f'# H3 N=1024, rate 1/2 — requested target complete: {len(rows)}/6000\n\n'
        f'All {len(rows)} completed states, scored receipts, and completion markers were SHA-256 verified before publication. '
        'The archive contains every original receipt and completion marker; cases.csv exposes per-case results and input hashes. '
        'The full serialized state files remain on the Windows runner and are indexed by state-manifest.json.\n\n'
        f'All eight worker assignments completed, covering the contiguous canonical prefix of {contiguous} cases. '
        'This completes the requested 6000-case target. The full 9024-case H3 population remains incomplete.\n\n'
        f'The immutable snapshot set was captured between {capture_started} and {capture_finished}. '
        'All eight workers finished their 750-case assignments and checkpoint readback audits, then stopped. '
        'The completion record and per-worker terminal audit results are included; their totals agree with every scored receipt. '
        'Exporting these results neither changes completed artifacts nor interferes with the separate queued IRIS handoff.\n\n'
        'The Windows status-file error was fixed in the separately registered resume-002 supervision adapter, using immutable status journals and a nonfatal locked status mirror. '
        'All 4005 pre-resume cases, including the original 1098 published cases, remain byte-for-byte unchanged, and a fresh 64-comparison '
        'parallel gate passed before resuming. This publication includes the resume registration and verification.\n\n'
        'The input archive was previously verified for all 6000 requested cases. This export rechecked all five canonical input hashes '
        'for each completed case and rehashed their distinct input objects, every completed state, and the frozen source files. '
        'The four serial smoke cases and 64 exact parallel comparisons passed before production. '
        'Fixed 50 updates and Float64/ComplexF64 precision were retained; corrected-waveform comparison is reported separately. '
        'No new Julia deserialization or solve was performed for this export.\n\n'
        'The frozen run metadata and controller status samples at capture and export end are included for provenance. '
        'All captured cases and terminal completion counts equal 6000.\n').encode()
    manifest = {'files': {name: {'bytes': len(data), 'sha256': digest(data)} for name, data in payload.items()},
        'archive_members': {name: {'bytes': len(data), 'sha256': digest(data)} for name, data in members.items()}}
    payload['manifest.json'] = encoded(manifest)
    payload['SHA256SUMS'] = ''.join(digest(data) + '  ' + name + '\n' for name, data in sorted(payload.items())).encode()
    PAYLOAD.mkdir(parents=True)
    for name, data in payload.items():
        (PAYLOAD / name).write_bytes(data)
    message = (f'Complete and publish H3 rate-1/2 requested target: {len(rows)}/6000 cases\n\n'
        'N=1024, H3, canonical rate-1/2 inputs; fixed 50 s2-log updates. Publish every completed scored receipt and marker, '
        'per-case CSV, grouped totals, frozen run metadata, all-state checksum manifest, and resume provenance. '
        f'Rehash all {len(rows)} serialized states and their receipts, all distinct canonical input objects used by these cases, '
        'and the frozen source closure. The four serial smoke cases and 64 exact parallel comparisons passed before production.\n\n'
        f'All {len(rows)} requested cases are complete; every worker passed its 750-checkpoint terminal readback audit and stopped. '
        'The controller-only Windows I/O fix is registered as resume-002; all 4005 pre-resume completed checkpoint/receipt/marker '
        'triples, including the original 1098 published cases, remain byte-for-byte unchanged, and 64 fresh exact parallel comparisons passed before resumption. '
        f'This snapshot adds {len(rows) - 1098} completed cases beyond that preserved baseline. The contiguous prefix is {contiguous}, '
        'and the completion totals match all scored receipts. The requested 6000-case run is complete; the full 9024-case H3 population is not.\n\n'
        'The full state bytes remain locally preserved; this commit contains their verified hashes, not a complete execution bundle. '
        'No completed artifact, numerical gate or frozen source was modified. The separate offline IRIS-R12-H3-001 handoff retains its '
        'own predecessor authentication, native Windows tests and two-case preflight gates; this results commit does not claim an IRIS launch.\n')
    (OUT / 'commit-message.txt').write_text(message, encoding='utf-8')
    print(json.dumps({'prepared': str(PAYLOAD), 'completed_cases': len(rows), 'contiguous_prefix_cases': contiguous,
        'payload_files': len(payload), 'payload_bytes': sum(map(len, payload.values())), 'validation': validation}), flush=True)

def verify():
    manifest = json.loads((PAYLOAD / 'manifest.json').read_text())
    summary = json.loads((PAYLOAD / 'summary.json').read_text())
    for name, record in manifest['files'].items():
        data = (PAYLOAD / name).read_bytes()
        assert len(data) == record['bytes'] and digest(data) == record['sha256']
    for line in (PAYLOAD / 'SHA256SUMS').read_text().splitlines():
        expected, name = line.split('  ', 1)
        assert file_sha(PAYLOAD / name) == expected
    with tarfile.open(PAYLOAD / 'receipts-and-markers.tar.gz', 'r:gz') as archive:
        entries = archive.getmembers()
        assert len(entries) == len(manifest['archive_members']) == 2 * summary['completed_cases']
        assert {x.name for x in entries} == set(manifest['archive_members'])
        for entry in entries:
            assert entry.isfile()
            data = archive.extractfile(entry).read()
            record = manifest['archive_members'][entry.name]
            assert len(data) == record['bytes'] and digest(data) == record['sha256']
    print('LOCAL_SNAPSHOT_AND_ARCHIVE_VERIFIED cases=' + str(summary['completed_cases']), flush=True)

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
    summary = json.loads((PAYLOAD / 'summary.json').read_text())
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
            'completed_cases': summary['completed_cases'], 'files_verified': len(paths), 'remote_file_digests_verified': True,
            'campaign_status_at_capture': summary['campaign_status_at_capture']}
        receipt_path.write_bytes(encoded(receipt))
        print(json.dumps(receipt, indent=2), flush=True); return
    raise RuntimeError('Main advanced repeatedly; no forced update attempted')

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--publish', action='store_true')
    parser.add_argument('--wait-for-completion', action='store_true')
    parser.add_argument('--snapshot-id', default=dt.datetime.now(dt.timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
    args = parser.parse_args()
    assert re.fullmatch(r'[A-Za-z0-9-]+', args.snapshot_id), 'Invalid snapshot identifier'
    OUT = ROOT / ('outputs/h3-r05-final-' + args.snapshot_id)
    PAYLOAD = OUT / 'payload'
    PREFIX = ('experiments/receiver-compatibility-n1024/results/'
        'h3-r05-canonical-windows-6000-20261213-003/completed/' + args.snapshot_id)
    if args.wait_for_completion and not PAYLOAD.exists():
        deadline = time.monotonic() + 1800
        while True:
            assert not (RUN / 'STOP').exists() and not (RUN / 'failure.json').exists(), 'Campaign stopped; preserve and review'
            status = live_status()
            stopped = [read(p) for p in sorted((RUN / 'workers').glob('lane-*/status.toml'))]
            if status.get('phase') == 'target_reached' and (RUN / 'completion.json').exists() and len(stopped) == 8 and all(r.get('state') == 'stopped' for r in stopped):
                break
            assert time.monotonic() < deadline, 'Completion waiting deadline; no campaign change made'
            print('WAITING_FOR_COMPLETION', status.get('phase'), status.get('completed_cases'), flush=True)
            time.sleep(15)
    if not PAYLOAD.exists():
        prepare()
    verify()
    if args.publish:
        publish()
