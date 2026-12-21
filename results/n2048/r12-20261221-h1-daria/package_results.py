#!/usr/bin/env python3
"""Read-only source audit and compact N2048/H1 DARIA evidence packaging.

No decoder is invoked. Saved states and physical arrays are never archived.
Python 3.11+; only the standard library is used.
"""
import argparse
import collections
import csv
import hashlib
import io
import json
import math
from pathlib import Path, PurePosixPath
import tarfile
import tomllib
from datetime import datetime, timezone

RUN_SHA = 'b08997e14b5e58bda32bff07583bd3c1c668a81290489114fc7ba9e9ad4a0369'
SOURCE_COMMIT = '1d5abcf759b5430f0bd65b0c09a4b2d918403ad5'
CONFIG_SHA = 'adbfe26198823e12b699e99e2f7e110aca61c6f38a49e0e49f23a4b3da44dadc'
PINS = {
    'completion_sha256': 'b17b2c6d09332c2568110d7d0ea98beaf6ab3d16dc9d81b5458550cf5379bc8d',
    'provenance_sha256': 'd3de5eab06b9e032b2e7c7e3ab79c0deb23e46625368bc2b6a5cfc32e7f4629e',
    'reference_sha256': '4e5fcf15d79a3207195cfbafc6b1404cb8efe3b589b5ee0dee883738ddc708fe',
    'verification_sha256': '89952e3220531fd9065eb23328d1170bb76c2e325c831d90d50a5213caf1db3e',
}
PAYLOAD = {'p025': 5804, 'p05': 5492, 'p15': 4268}
ARRAYS = ('payload', 'transmitted', 'replayed', 'noise', 'received')


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read_json(path):
    return json.loads(Path(path).read_bytes())


def read_toml(path):
    return tomllib.loads(Path(path).read_text())


def population():
    return [(p, snr, capture, frame, f'{p}-snr{snr:02d}-red{capture}-h1-f{frame:02d}')
            for p in PAYLOAD for capture in range(1, 5)
            for snr in range(0, 31, 2) for frame in range(1, 48)]


def validate_case(rec, marker, receipt_bytes, reference, input_case, expected, index):
    p, snr, capture, frame, case_id = expected
    require(type(rec['case_index']) is int and rec['case_index'] == index, 'case index')
    require(marker['case_index'] == index and type(marker['case_index']) is int, 'marker index')
    require(rec['case_id'] == marker['case_id'] == case_id, 'case ID')
    require(marker['receipt_sha256'] == digest(receipt_bytes), 'receipt hash')
    require(rec['run_sha256'] == marker['run_sha256'] == RUN_SHA, 'run binding')
    require(rec['source_commit'] == SOURCE_COMMIT, 'scientific source')
    require(rec['N'] == 2048 and rec['rate'] == '1/2' and rec['receiver'] == 'daria', 'geometry')
    require(rec['status'] == 'complete' and rec['iterations_run'] == 50, 'status/schedule')
    require(rec['lossless_readback'] is True and rec['state_persisted_before_payload_scoring'] is True,
            'state persisted/read back before payload scoring')
    require(type(rec['payload_errors']) is int and 0 <= rec['payload_errors'] <= PAYLOAD[p], 'errors')
    require(type(rec['payload_bits']) is int and rec['payload_bits'] == PAYLOAD[p], 'denominator')
    require(rec['state_path'] == f'states/{case_id}.jls.xz', 'state path')
    require(type(rec['state_bytes']) is int and rec['state_bytes'] > 0, 'state bytes')
    require(rec['state_sha256'] == marker['state_sha256'] and len(rec['state_sha256']) == 64, 'state binding')
    for key in ('strict_accepted', 'false_accept', 'crc_valid', 'known_bits_valid', 'native_optimized_exact'):
        require(type(rec[key]) is bool, f'boolean {key}')
    require(rec['false_accept'] == (rec['strict_accepted'] and rec['payload_errors'] > 0), 'false acceptance')
    require(rec['strict_accepted'] == (rec['crc_valid'] and rec['known_bits_valid'] and rec['syndrome'] == 0),
            'strict acceptance definition')
    ident = rec['input_identity']
    require(all(ident.get(k) == v for k, v in reference.items()), 'reference identity')
    require((ident['pilot_id'], ident['snr_db'], ident['capture'], ident['frame'], ident['hydrophone']) ==
            (p, snr, capture, frame, 1), 'input schedule')
    require(ident['population_case_index'] == index and ident['case_id'] == case_id, 'input case ID')
    require(ident['prospective_new_inputs'] is True and ident['historical_reference_equivalence_claimed'] is False,
            'reviewed prospective input lineage')
    require(all(ident[k] == PINS[k] for k in ('completion_sha256', 'provenance_sha256', 'reference_sha256')),
            'external input pins')
    require(input_case['canonical_identity'] == reference, 'input manifest canonical identity')
    require(input_case['no_receiver_solve'] is True and input_case['N'] == 2048 and input_case['rate'] == '1/2',
            'input manifest geometry')
    require((input_case['pilot'], input_case['capture'], input_case['hydrophone'], input_case['frame'],
             input_case['snr_db'], input_case['population_case_index'], input_case['case_id']) ==
            (p, capture, 1, frame, snr, index, case_id), 'input manifest schedule')
    require(set(input_case['arrays']) == set(ARRAYS), 'five physical array identities')
    for name in ARRAYS:
        arr = input_case['arrays'][name]
        require(arr['sha256'] == ident[f'{name}_sha256'] and arr['path'] == f"objects/{arr['sha256']}.bin",
                f'{name} physical identity')
    for key in ('decode_seconds', 'solve_seconds', 'gc_seconds'):
        require(type(rec[key]) in (int, float) and math.isfinite(rec[key]) and rec[key] >= 0, f'{key} timing')
    return rec


def aggregate(records, pooled=False):
    cells = collections.defaultdict(lambda: dict(completed_cases=0, payload_errors=0, payload_bits=0,
                                                strict_successes=0, false_accepts=0))
    for rec in records:
        x = rec['input_identity']
        key = (x['pilot_id'], x['snr_db']) if pooled else (x['pilot_id'], x['capture'], x['snr_db'])
        group = cells[key]
        for k, v in [('completed_cases', 1), ('payload_errors', rec['payload_errors']),
                     ('payload_bits', rec['payload_bits']), ('strict_successes', int(rec['strict_accepted'])),
                     ('false_accepts', int(rec['false_accept']))]:
            group[k] += v
    return [dict(dict(zip(['pilot', 'snr_db'] if pooled else ['pilot', 'capture', 'snr_db'], key)), **value,
                 ber=value['payload_errors'] / value['payload_bits'],
                 complete_cell=value['completed_cases'] == (188 if pooled else 47))
            for key, value in sorted(cells.items())]


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True) + '\n').encode()


def csv_bytes(rows):
    out = io.StringIO(newline='')
    writer = csv.DictWriter(out, fieldnames=list(rows[0]))
    writer.writeheader()
    writer.writerows(rows)
    return out.getvalue().encode()


def add_bytes(tar, name, data):
    info = tarfile.TarInfo(name)
    info.size = len(data)
    info.mode = 0o644
    info.mtime = 0
    tar.addfile(info, io.BytesIO(data))


def build(run_root, resume_root, package_dir):
    run_root, resume_root, package_dir = map(Path, (run_root, resume_root, package_dir))
    require(not (package_dir / 'manifest.json').exists(), 'package already built; do not overwrite evidence')
    package_dir.mkdir(parents=True, exist_ok=True)
    members = {}
    signatures = {}
    def retain(name, path, expected_sha=None):
        path = Path(path)
        require(path.is_file() and not path.is_symlink(), f'missing/nonregular: {path}')
        data = path.read_bytes()
        if expected_sha:
            require(digest(data) == expected_sha, f'hash: {path}')
        require(name not in members or members[name] == data, f'duplicate conflict: {name}')
        members[name] = data
        st = path.stat()
        signatures[path] = (st.st_size, st.st_mtime_ns, st.st_ino)
        return data
    run_bytes = retain('control/run.toml', run_root / 'control/run.toml', RUN_SHA)
    require((resume_root / 'control/run.toml').read_bytes() == run_bytes, 'resume changed scientific run')
    run = tomllib.loads(run_bytes.decode())
    retain('control/receiver-config.json', run_root / 'receiver-config.json', CONFIG_SHA)
    require(run['config_sha256'] == CONFIG_SHA and run['source_commit'] == SOURCE_COMMIT, 'run/config pin')
    require(run['newly_registered_inputs'] is True and run['historical_reference_equivalence_claimed'] is False,
            'run lineage')
    source_inventory = []
    require(len(run['files']) == 622, 'source closure count')
    for item in run['files']:
        original = Path(item['path'])
        relative = original.relative_to(run_root).as_posix()
        require(file_sha(original) == item['sha256'], f'original source changed: {relative}')
        retain(f"source_snapshot/{item['sha256']}", resume_root / 'control/source_snapshot' / item['sha256'], item['sha256'])
        source_inventory.append(dict(original_relative_path=relative, sha256=item['sha256'], bytes=original.stat().st_size))
    members['source-inventory.json'] = json_bytes(source_inventory)
    for filename, pin in [('completion.toml', 'completion_sha256'), ('provenance.json', 'provenance_sha256'),
                          ('reference.toml', 'reference_sha256'), ('verification.json', 'verification_sha256')]:
        retain(f'inputs/{filename}', run_root / 'inputs' / filename, PINS[pin])
    reference = tomllib.loads(members['inputs/reference.toml'].decode())['cases']
    expected = population()
    ids = {r[-1] for r in expected}
    require(set(reference) == ids, 'reference population')
    out = run_root / 'output/daria'
    for folder, suffix in [('cases', '.toml'), ('completion', '.toml'), ('attempts', '.toml'), ('states', '.jls.xz')]:
        require({p.name for p in (out / folder).iterdir()} == {c + suffix for c in ids}, f'exact {folder} inventory')
    require(not list(out.glob('failure-*.toml')), 'active unreviewed failure')
    records, rows, total_state_bytes = [], [], 0
    started = datetime.now(timezone.utc).isoformat()
    for index, exp in enumerate(expected, 1):
        case_id = exp[-1]
        data = retain(f'daria/cases/{case_id}.toml', out / 'cases' / f'{case_id}.toml')
        rec = tomllib.loads(data.decode())
        mark = tomllib.loads(retain(f'daria/completion/{case_id}.toml', out / 'completion' / f'{case_id}.toml').decode())
        retain(f'daria/attempts/{case_id}.toml', out / 'attempts' / f'{case_id}.toml')
        inp = tomllib.loads(retain(f'inputs/cases/{case_id}.toml', run_root / 'inputs/cases' / f'{case_id}.toml').decode())
        validate_case(rec, mark, data, reference[case_id], inp, exp, index)
        state = out / rec['state_path']
        require(state.is_file() and not state.is_symlink() and state.stat().st_size == rec['state_bytes'], 'state presence/size')
        require(file_sha(state) == rec['state_sha256'], f'fresh retained state SHA: {case_id}')
        st = state.stat()
        signatures[state] = (st.st_size, st.st_mtime_ns, st.st_ino)
        total_state_bytes += rec['state_bytes']
        records.append(rec)
        x = rec['input_identity']
        rows.append(dict(case_index=index, case_id=case_id, pilot=x['pilot_id'], capture=x['capture'],
                         hydrophone=1, snr_db=x['snr_db'], frame=x['frame'], payload_errors=rec['payload_errors'],
                         payload_bits=rec['payload_bits'], ber=rec['payload_errors']/rec['payload_bits'],
                         iterations_run=rec['iterations_run'], strict_accepted=rec['strict_accepted'],
                         false_accept=rec['false_accept'], crc_valid=rec['crc_valid'], syndrome=rec['syndrome'],
                         decode_seconds=rec['decode_seconds'], solve_seconds=rec['solve_seconds'],
                         state_bytes=rec['state_bytes'], state_sha256=rec['state_sha256'],
                         receipt_sha256=digest(data), marker_sha256=digest(members[f'daria/completion/{case_id}.toml']),
                         run_sha256=RUN_SHA, source_commit=SOURCE_COMMIT,
                         **{name+'_sha256': x[name+'_sha256'] for name in ARRAYS}))
        if index % 1000 == 0:
            print(f'Fresh state hashes: {index}/9024', flush=True)
    for control in ('registration.json', 'preflight-passed.json', 'terminal.json', 'checkpoint-authentication.json', 'reviewed-failure-archive.json'):
        retain(f'continuation/{control}', resume_root / 'control' / control)
    terminal = json.loads(members['continuation/terminal.json'])
    require(terminal['state'] == 'complete' and terminal['completed_cases'] == 9024 and
            terminal['all_saved_state_hashes_checked'] is True and terminal['original_run_sha256'] == RUN_SHA,
            'terminal completion attestation')
    preflight = json.loads(members['continuation/preflight-passed.json'])
    require(preflight['status'] == 'passed' and preflight['case_indices'] == [1, 2] and
            preflight['native_optimized_full_state_exact'] is True and preflight['run_sha256'] == RUN_SHA,
            'physical preflight native gate')
    require(all(records[i-1]['native_optimized_exact'] is True for i in [1, 2]), 'native gate case attestations')
    for kind in ('daria', 'geometry_iris'):
        config = json.loads(members['control/receiver-config.json'])
        meta = config['prerequisite_receipts'][kind]
        retain(f'prerequisites/{kind}.toml', meta['path'], meta['sha256'])
    native = tomllib.loads(members['prerequisites/daria.toml'].decode())
    require(native['status'] == 'passed' and {c['pilot'] for c in native['checks']} == set(PAYLOAD), 'all-pilot synthetic gate')
    for check in native['checks']:
        require(check['input_unchanged'] is True and check['iterations'] == 50 and
                check['native_owned_full_state_exact'] is True and check['lossless_readback_exact'] is True,
                'synthetic native full-state gate')
        require(file_sha(run_root / 'prerequisites/daria' / (check['pilot']+'.jls')) == check['state_sha256'],
                'retained synthetic gate state hash')
    for name, meta in config['input_guard_proofs'].items():
        retain(f'input-admission/{name}.json', meta['path'], meta['sha256'])
    retain('continuation/archived-failure-8091.toml', resume_root / 'evidence/archived-failure-8091.toml',
           json.loads(members['continuation/reviewed-failure-archive.json'])['sha256'])
    for path in sorted((resume_root / 'control/logs').glob('*.process.json')):
        process = json.loads(retain(f'continuation/process/{path.name}', path))
        require(process['returncode'] == 0, 'failed continuation process')
    retain('original-summary.json', run_root / 'output/summary.json')
    retain('original-results.csv', run_root / 'output/results.csv')
    require(sum(r['payload_errors'] for r in records) == 6465420 and
            sum(r['payload_bits'] for r in records) == 46816512, 'independent total')
    for path, sig in signatures.items():
        st = path.stat()
        require((st.st_size, st.st_mtime_ns, st.st_ino) == sig, f'changed during audit: {path}')
    finished = datetime.now(timezone.utc).isoformat()
    cells, pooled = aggregate(records), aggregate(records, True)
    require(len(cells) == 192 and len(pooled) == 48 and all(c['complete_cell'] for c in cells+pooled), 'complete cells')
    audit = dict(status='passed', started_utc=started, finished_utc=finished, completed_cases=9024,
                 fresh_compressed_state_sha256_checked=9024, retained_state_bytes=total_state_bytes,
                 source_inventory_records=622, source_original_and_snapshot_hashes_checked=True,
                 input_metadata_identity_checked_cases=9024, raw_input_array_bytes_rehashed=False,
                 original_decoder_lossless_readback_attestations_checked=9024,
                 publication_did_not_deserialize_or_rescore_states=True, receiver_invoked=False,
                 raw_states_archived=False, physical_arrays_archived=False,
                 package_script_sha256=file_sha(Path(__file__)), run_sha256=RUN_SHA)
    summary = dict(status='complete', N=2048, rate='1/2', hydrophone=1, receiver='DARIA s2-log',
                   completed_cases=9024, population_total_cases=9024, pending_cases=0,
                   payload_errors=6465420, payload_bits=46816512, ber=6465420/46816512,
                   run_sha256=RUN_SHA, source_commit=SOURCE_COMMIT, config_sha256=CONFIG_SHA,
                   newly_registered_inputs=True, historical_reference_equivalence_claimed=False,
                   all_completed_decodes_in_denominator=True, strict_accepted_cases=sum(r['strict_accepted'] for r in records),
                   false_accepts=sum(r['false_accept'] for r in records), complete_capture_snr_cells=192,
                   complete_pooled_snr_cells=48, iris_result_included=False,
                   original_completed_utc=terminal['completed_utc'], published_state_backup=False)
    generated = {'cases.csv': csv_bytes(rows), 'results.csv': csv_bytes(cells), 'pooled-results.csv': csv_bytes(pooled),
                 'summary.json': json_bytes(summary), 'verification.json': json_bytes(audit)}
    members['archive-inventory.json'] = json_bytes({name: dict(sha256=digest(data), bytes=len(data))
                                                  for name, data in sorted(members.items())})
    archive = package_dir / 'evidence.tar.gz'
    with archive.open('xb') as stream:
        with tarfile.open(fileobj=stream, mode='w:gz', compresslevel=6) as tar:
            for name, data in sorted(members.items()):
                add_bytes(tar, name, data)
    for name, data in generated.items():
        with (package_dir/name).open('xb') as stream:
            stream.write(data)
    published = list(generated) + ['evidence.tar.gz', 'package_results.py', 'test_package_results.py', 'README.md']
    manifest = dict(schema_version=1, status='verified_complete_compact_evidence', publication_scope='N2048 rate1/2 H1 DARIA only',
                    files={name: dict(sha256=file_sha(package_dir/name), bytes=(package_dir/name).stat().st_size) for name in published},
                    raw_states_and_arrays_not_backed_up=True, state_backup_deletion_authorized=False,
                    run_sha256=RUN_SHA, source_commit=SOURCE_COMMIT)
    with (package_dir/'manifest.json').open('xb') as stream:
        stream.write(json_bytes(manifest))
    return verify(package_dir)


def verify(package_dir):
    package_dir = Path(package_dir)
    manifest = read_json(package_dir/'manifest.json')
    for name, item in manifest['files'].items():
        require(Path(name).name == name, 'unsafe package member')
        require(file_sha(package_dir/name) == item['sha256'] and (package_dir/name).stat().st_size == item['bytes'], f'package hash {name}')
    members = {}
    with tarfile.open(package_dir/'evidence.tar.gz', 'r:gz') as tar:
        total = 0
        for member in tar:
            path = PurePosixPath(member.name)
            require(member.isfile() and not path.is_absolute() and '..' not in path.parts, 'unsafe archive member')
            require(member.name not in members and member.size <= 64*1024**2, 'duplicate/oversize archive member')
            require(not member.name.endswith(('.bin', '.jls', '.jls.xz')), 'raw arrays/states forbidden')
            total += member.size
            require(total < 1024**3, 'archive bound')
            members[member.name] = tar.extractfile(member).read()
    inventory = json.loads(members.pop('archive-inventory.json'))
    require(set(inventory) == set(members), 'archive inventory')
    for name, data in members.items():
        require(inventory[name] == dict(sha256=digest(data), bytes=len(data)), f'archive hash {name}')
    require(digest(members['control/run.toml']) == RUN_SHA, 'archive scientific run')
    require(digest(members['control/receiver-config.json']) == CONFIG_SHA, 'archive scientific config')
    reference = tomllib.loads(members['inputs/reference.toml'].decode())['cases']
    require(digest(members['inputs/reference.toml']) == PINS['reference_sha256'], 'archive reference')
    records = []
    for index, exp in enumerate(population(), 1):
        case = exp[-1]
        data = members[f'daria/cases/{case}.toml']
        records.append(validate_case(tomllib.loads(data.decode()), tomllib.loads(members[f'daria/completion/{case}.toml'].decode()),
                                     data, reference[case], tomllib.loads(members[f'inputs/cases/{case}.toml'].decode()), exp, index))
    require((package_dir/'results.csv').read_bytes() == csv_bytes(aggregate(records)), 'capture aggregation readback')
    require((package_dir/'pooled-results.csv').read_bytes() == csv_bytes(aggregate(records, True)), 'pooled aggregation readback')
    summary = read_json(package_dir/'summary.json')
    require(summary['completed_cases'] == len(records) == 9024 and
            summary['payload_errors'] == sum(r['payload_errors'] for r in records) == 6465420 and
            summary['payload_bits'] == sum(r['payload_bits'] for r in records) == 46816512, 'summary readback')
    return dict(status='passed', cases=len(records), archive_members=len(members)+1,
                payload_errors=summary['payload_errors'], payload_bits=summary['payload_bits'],
                archive_sha256=file_sha(package_dir/'evidence.tar.gz'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    b = sub.add_parser('build')
    b.add_argument('--run-root', required=True)
    b.add_argument('--resume-root', required=True)
    b.add_argument('--package-dir', type=Path, default=Path(__file__).parent)
    v = sub.add_parser('verify')
    v.add_argument('--package-dir', type=Path, default=Path(__file__).parent)
    args = parser.parse_args()
    result = build(args.run_root, args.resume_root, args.package_dir) if args.action == 'build' else verify(args.package_dir)
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
