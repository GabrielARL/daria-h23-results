"""Publish a verified, explicitly attributed base + reference-repair snapshot."""
import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import sys
import subprocess
import time
import tomllib
sys.path.insert(0, str(Path(__file__).resolve().parent))
from github_owner_access import api, owner_environment

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'outputs/daria-s2log-h3-reference-repair-20261212-001'
REMOTE = 'repos/GabrielARL/daria-h23-results'
PREFIX = 'experiments/receiver-compatibility-n1024'

def sha(data):
    return hashlib.sha256(data).hexdigest()

def read_toml(path):
    return tomllib.loads(path.read_text())

def export(require_target=False):
    reg = read_toml(OUT / 'registration.toml')
    base = Path(reg['base_output'])
    validation = read_toml(OUT / 'validation.toml')
    assert validation['status'] == 'passed' and validation['anchor_full_scientific_state_equal']
    rows, attempts = [], []
    for directory, expected in ((base, 5284), (OUT, None)):
        run_data = (directory / 'run.toml').read_bytes()
        run = tomllib.loads(run_data.decode())
        run_hash = sha(run_data)
        if directory == base:
            assert run_hash == reg['base_run_sha256']
        else:
            assert run['registration_sha256'] == sha((OUT / 'registration.toml').read_bytes())
            assert validation['run_sha256'] == run_hash
        markers = sorted((directory / 'case_completion').glob('*.toml'))
        if expected is not None:
            assert len(markers) == expected
        seen = set()
        for marker_path in markers:
            marker = read_toml(marker_path)
            data = (directory / 'cases' / marker_path.name).read_bytes()
            receipt = tomllib.loads(data.decode())
            case = receipt['case_id']
            assert case == marker['case_id'] == marker_path.stem and case in run['case_ids']
            assert case not in seen
            seen.add(case)
            assert marker['receipt_sha256'] == sha(data)
            assert marker['run_sha256'] == receipt['run_sha256'] == run_hash
            assert marker['state_sha256'] == receipt['state_sha256']
            assert receipt['source_commit'] == reg['source_commit']
            assert receipt['attempt_id'] == run['attempt_id'] and receipt['status'] == 'complete'
            assert receipt['numerical_status'] == 'passed' and receipt['iterations_run'] == 50
            assert receipt['state_persisted_before_payload_scoring']
            assert 0 <= receipt['payload_errors'] <= receipt['payload_bits']
            assert receipt['input_identity']['hydrophone'] == 3
            row = {key: receipt[key] for key in (
                'case_id','attempt_id','run_sha256','source_commit','payload_bits','payload_errors',
                'crc_valid','strict_accepted','false_accept','numerical_status','iterations_run',
                'complete_decode_seconds','completed_utc','state_sha256','input_sha256','word_sha256')}
            row.update({key: receipt['input_identity'][key] for key in (
                'configuration','capture','hydrophone','snr_db','frame')})
            row['receipt_sha256'] = marker['receipt_sha256']
            rows.append(row)
        assert seen == set(run['case_ids'][:len(seen)])
        attempts.append({'attempt_id':run['attempt_id'], 'run_sha256':run_hash, 'cases':len(seen)})
    population = read_toml(base / 'run.toml')['case_ids']
    assert len(rows) == len({row['case_id'] for row in rows})
    assert {row['case_id'] for row in rows} == set(population[:len(rows)])
    assert 5284 < len(rows) <= 6000
    if require_target:
        done = read_toml(OUT / 'completion.toml')
        assert len(rows) == done['completed_cases'] == 6000
        assert done['run_sha256'] == attempts[1]['run_sha256']
        assert done['summary_sha256'] == sha((OUT / 'summary.toml').read_bytes())
        assert not (OUT / 'failure.toml').exists()
    for prefix in ('runner','corrected_reference','reference_audit','base_receipts'):
        assert sha(Path(reg[prefix + '_path']).read_bytes()) == reg[prefix + '_sha256']
    stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
    audit = json.loads(Path(reg['reference_audit_path']).read_text())
    snapshot = dict(schema_version=2, snapshot_id=stamp, hydrophone=3,
        completed_cases=len(rows), total_expected_cases=9024, requested_stop_cases=6000,
        status='partial', campaign_status='target_reached' if len(rows)==6000 else 'running',
        source_commit=reg['source_commit'], attempts=attempts, reference_repair=audit,
        validation=validation, parent_failure=read_toml(base / 'failure.toml'),
        payload_errors=sum(row['payload_errors'] for row in rows),
        payload_bits=sum(row['payload_bits'] for row in rows),
        crc_valid_cases=sum(row['crc_valid'] for row in rows),
        strict_accepted_cases=sum(row['strict_accepted'] for row in rows),
        false_accepts=sum(row['false_accept'] for row in rows),
        note='Fixed-order partial population, explicitly combining 5284 preserved cases with a separately registered reference-repair continuation. Not a full 9024-case curve. Receipt hashes verified; exporter does not rehash state bytes.',
        cases=rows)
    if (OUT / 'failure.toml').exists():
        snapshot['campaign_status'] = 'failed'
        snapshot['continuation_failure'] = read_toml(OUT / 'failure.toml')
    folder = ROOT / 'outputs/h3-publication'
    folder.mkdir(exist_ok=True)
    path = folder / ('repair-' + stamp + '.json')
    path.write_text(json.dumps(snapshot, separators=(',', ':')) + '\n')
    public_reg = {key:value for key,value in reg.items()
                  if not key.endswith('_path') and key not in ('base_output','source_repo','output')}
    evidence = {
        'README.md': (ROOT / 'work/h3_reference_repair_README.md').read_bytes(),
        'runner.jl': Path(reg['runner_path']).read_bytes(),
        'prepare_repair.py': Path(reg['prepare_script_path']).read_bytes(),
        'run.ps1': (ROOT / 'work/run_h3_reference_repair.ps1').read_bytes(),
        'publish_repair.py': Path(__file__).read_bytes(),
        'registration.json': (json.dumps(public_reg, indent=2) + '\n').encode(),
        'reference_repair.json': Path(reg['reference_audit_path']).read_bytes(),
        'reference_index.corrected.csv': Path(reg['corrected_reference_path']).read_bytes(),
        'regenerated_red4_p05.csv': Path(reg['full_fragment_path']).read_bytes(),
        'validation.toml': (OUT / 'validation.toml').read_bytes(),
    }
    return path, snapshot, evidence

def publish(path, snapshot, evidence):
    env, provider = owner_environment()
    snapshot_remote = PREFIX + '/results/s2-log-h3-snapshots/' + path.name
    snapshot_data = path.read_bytes()
    snapshot_blob = hashlib.sha1(b'blob ' + str(len(snapshot_data)).encode() + b'\0' + snapshot_data).hexdigest()
    try:
        existing = api(REMOTE + '/contents/' + snapshot_remote + '?ref=main', env)
    except RuntimeError:
        existing = None
    if existing is not None:
        assert existing['sha'] == snapshot_blob, 'Snapshot path contains different data.'
        commits = api(REMOTE + '/commits?path=' + snapshot_remote + '&per_page=1', env)
        receipt = dict(commit=commits[0]['sha'], url=commits[0]['html_url'], cases=snapshot['completed_cases'],
            branch='main', credential_provider=provider)
        (path.parent / (path.stem + '.published.json')).write_text(json.dumps(receipt, indent=2) + '\n')
        print(json.dumps(receipt), flush=True)
        return
    head = api(REMOTE + '/git/ref/heads/main', env)['object']['sha']
    tree_sha = api(REMOTE + '/git/commits/' + head, env)['tree']['sha']
    repair_prefix = PREFIX + '/repairs/h3-reference-20261212/'
    entries = [(repair_prefix + name, data) for name,data in evidence.items()]
    entries.append((snapshot_remote, snapshot_data))
    def upload(entry):
        name, data = entry
        blob = api(REMOTE + '/git/blobs', env, 'POST', {'content':base64.b64encode(data).decode(), 'encoding':'base64'})
        assert blob['sha'] == hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
        return {'path':name, 'mode':'100644', 'type':'blob', 'sha':blob['sha']}
    with ThreadPoolExecutor(max_workers=4) as pool:
        blobs = list(pool.map(upload, entries))
    tree = api(REMOTE + '/git/trees', env, 'POST', {'base_tree':tree_sha, 'tree':blobs})
    commit = api(REMOTE + '/git/commits', env, 'POST', {
        'message':f"Publish H3 reference-repair continuation: {snapshot['completed_cases']}/9024 cases\n\nPreserve 5284 original cases and failure evidence. Register corrected reference identities, verify a full-state anchor, and stop combined coverage at 6000.",
        'tree':tree['sha'], 'parents':[head]})
    if api(REMOTE + '/git/ref/heads/main', env)['object']['sha'] != head:
        raise RuntimeError('Main advanced; retry publication.')
    api(REMOTE + '/git/refs/heads/main', env, 'PATCH', {'sha':commit['sha'], 'force':False})
    verified = api(REMOTE + '/contents/' + entries[-1][0] + '?ref=main', env)
    assert verified['sha'] == blobs[-1]['sha']
    receipt = dict(commit=commit['sha'], url='https://github.com/GabrielARL/daria-h23-results/commit/' + commit['sha'],
        cases=snapshot['completed_cases'], branch='main', credential_provider=provider)
    (path.parent / (path.stem + '.published.json')).write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps(receipt), flush=True)

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--require-target', action='store_true')
    parser.add_argument('--publish', action='store_true')
    parser.add_argument('--retry-network', action='store_true')
    args = parser.parse_args()
    path, snapshot, evidence = export(args.require_target)
    print(json.dumps({'snapshot_ready':str(path), 'cases':snapshot['completed_cases']}), flush=True)
    if args.publish:
        while True:
            try:
                publish(path, snapshot, evidence)
                break
            except (RuntimeError, TimeoutError, subprocess.TimeoutExpired):
                if not args.retry_network:
                    raise
                print('Snapshot retained locally; publication retry in 60 seconds.', flush=True)
                time.sleep(60)
