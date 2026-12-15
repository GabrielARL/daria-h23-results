#!/usr/bin/env python3.11
"""Export the complete H3 N1024 r1/2 s2-log population without decoding.

This is an evidence exporter, not a receiver or input producer. It reads the
published Windows prefix at an exact Git commit, verifies local tail receipts
and actual serialized-state bytes, and recomputes every BER denominator.
"""
import argparse
import csv
import gzip
import hashlib
import io
import json
import math
import re
import shutil
import subprocess
import tarfile
import tomllib
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath

RUNS = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs')
REPO = Path('/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213')
PREFIX_COMMIT = 'b7588551f73219ac85679e9b059bb5e8c017e881'
PREFIX_PATH = 'experiments/receiver-compatibility-n1024/results/h3-r05-canonical-windows-6000-20261213-003/completed/20261213T141147Z/'
CORE_COMMIT = '6840bb2a8076d50f799940da3f5107b42b555b0c'
PREFIX_CORE_COMMIT = '4306aedf00411711f4ca651c4e34071bb1176308'
TAIL = RUNS / 'daria-s2log-r12-h3-takeover-20261214-001'
FINAL = RUNS / 'daria-s2log-r12-h3-final752-20261215-001'
RESUME = RUNS / 'daria-s2log-r12-h3-final752-resume-20261215-002'
H3_REF = RUNS / 'iris-bp-r12-20261213-001/references/h3.toml'
H3_REF_SHA = '70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d'
FIVE = ('payload_sha256', 'transmitted_sha256', 'replayed_sha256', 'noise_sha256', 'received_sha256')
GRAPH_SHA = 'a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34'
CONFIGS = {
    'p025': '9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42',
    'p05': '1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3',
    'p15': '47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960',
}
BITS = {'p025': 4834, 'p05': 4574, 'p15': 3554}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def hash_file(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def load_toml(path):
    return tomllib.loads(Path(path).read_text())


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')


def git_blob(name):
    return subprocess.check_output(['git', '-C', str(REPO), 'show', f'{PREFIX_COMMIT}:{PREFIX_PATH}{name}'])


def population():
    return [f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}'
            for p in BITS for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def axis(case):
    m = re.fullmatch(r'(p025|p05|p15)-snr(\d{2})-red([1-4])-h3-f(\d{2})', case)
    require(m is not None, f'invalid case ID {case}')
    p, s, c, f = m.groups()
    return p, int(c), int(s), int(f)


def tally(records):
    return {
        'cases': len(records),
        'payload_bits': sum(r['payload_bits'] for r in records),
        'payload_errors': sum(r['payload_errors'] for r in records),
        'exact_payloads': sum(r['payload_errors'] == 0 for r in records),
        'crc_valid_cases': sum(r['crc_valid'] for r in records),
        'strict_successes': sum(r['strict_accepted'] for r in records),
        'false_accepts': sum(r['false_accept'] for r in records),
    }


def verify_case(case, rec, marker, receipt_bytes, run_sha, reference, source_commit):
    p, c, s, f = axis(case)
    require(rec.get('case_id') == marker.get('case_id') == case, f'case identity: {case}')
    require(rec.get('status') == 'complete' and rec.get('numerical_status') == 'passed', f'case incomplete: {case}')
    require(rec.get('run_sha256') == marker.get('run_sha256') == run_sha, f'run binding: {case}')
    require(rec.get('source_commit') == source_commit, f'source commit: {case}')
    require(marker.get('receipt_sha256') == sha(receipt_bytes), f'receipt SHA: {case}')
    require(marker.get('state_sha256') == rec.get('state_sha256'), f'state binding: {case}')
    require(rec.get('state_persisted_before_payload_scoring') is True, f'scoring order: {case}')
    require(rec.get('iterations_run') == 50, f'iterations: {case}')
    require(rec.get('rate', rec.get('code_rate')) == '1/2', f'rate: {case}')
    require(rec.get('payload_bits') == BITS[p], f'payload denominator: {case}')
    require(type(rec.get('payload_errors')) is int and 0 <= rec['payload_errors'] <= BITS[p], f'payload errors: {case}')
    for field in ('crc_valid', 'known_bits_valid', 'strict_accepted', 'false_accept'):
        require(type(rec.get(field)) is bool, f'boolean {field}: {case}')
    require(rec['false_accept'] == (rec['strict_accepted'] and rec['payload_errors'] != 0), f'false accept: {case}')
    cfg = rec['configuration']
    require(cfg.get('formula') == '2log1p(E/2)' and cfg.get('weight_formula') == '2/(2+E)', f'loss: {case}')
    require(cfg.get('early_stop_on_accepted') is False and cfg.get('iterations') == 50, f'schedule: {case}')
    require(cfg.get('channel_kkt_tolerance') == cfg.get('nonincrease_tolerance') == 1e-10, f'tolerances: {case}')
    require(cfg.get('coordinate') == {'beta': 0.8, 'channel_anchor_weight': 4.0,
            'channel_smoothness_weight': 0.2, 'expected_variance_weight': 1.0, 'rho': 3.0}, f'coordinates: {case}')
    identity = rec['input_identity']
    require(identity.get('case_id') == case and identity.get('pilot_id') == p
            and identity.get('capture') == c and identity.get('snr_db') == s
            and identity.get('frame') == f and identity.get('hydrophone') == 3, f'axes: {case}')
    require(identity.get('reference_match') is True, f'reference match: {case}')
    require(identity.get('configuration_sha256') == CONFIGS[p] and identity.get('graph_sha256') == GRAPH_SHA, f'geometry: {case}')
    for key in FIVE + ('configuration_sha256', 'snapshot', 'payload_seed', 'noise_seed', 'payload_bits'):
        require(identity.get(key) == reference.get(key), f'canonical {key}: {case}')
    for key in ('complete_decode_seconds', 'solve_seconds', 'frontend_and_setup_seconds'):
        require(isinstance(rec.get(key), (int, float)) and math.isfinite(rec[key]) and rec[key] >= 0, f'timing {key}: {case}')
    return {
        'case_id': case, 'pilot_id': p, 'capture': c, 'snr_db': s, 'frame': f,
        **{k: rec[k] for k in ('payload_bits', 'payload_errors', 'crc_valid', 'syndrome', 'known_bits_valid',
                              'strict_accepted', 'false_accept', 'iterations_run', 'state_sha256',
                              'input_sha256', 'word_sha256', 'completed_utc', 'complete_decode_seconds',
                              'frontend_and_setup_seconds', 'solve_seconds')},
        **{k: identity[k] for k in FIVE},
        'configuration_sha256': identity['configuration_sha256'], 'graph_sha256': identity['graph_sha256'],
        'receipt_sha256': sha(receipt_bytes), 'run_sha256': run_sha, 'source_commit': source_commit,
    }


def copy_evidence(out, rel, source):
    target = out / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)


def deterministic_tar(path, files):
    with path.open('wb') as raw, gzip.GzipFile(filename='', mode='wb', fileobj=raw, mtime=0) as zipped:
        with tarfile.open(fileobj=zipped, mode='w') as archive:
            for name, data in sorted(files.items()):
                require(not PurePosixPath(name).is_absolute() and '..' not in PurePosixPath(name).parts, 'unsafe archive path')
                info = tarfile.TarInfo(name)
                info.size = len(data)
                info.mode = 0o644
                info.mtime = 0
                archive.addfile(info, io.BytesIO(data))


def write_csv(path, rows):
    with path.open('w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def export(out):
    require(not out.exists(), f'fresh destination required: {out}')
    ids = population()
    require(len(ids) == len(set(ids)) == 9024, 'population uniqueness')
    require(hash_file(H3_REF) == H3_REF_SHA, 'historical reference SHA')
    historic = load_toml(H3_REF)['cases']
    prospective = load_toml(FINAL / 'inputs/reference.toml')['cases']
    require(set(historic) == set(ids[:8272]), 'historical reference population')
    require(set(prospective) == set(ids[8272:]), 'prospective reference population')
    validation = json.loads((FINAL / 'input-validation.json').read_text())
    require(validation.get('status') == 'passed' and validation.get('cases') == 752
            and validation.get('historical_reference_equivalence_claimed') is False
            and validation.get('historical_h3_overlap_cases_verified') == 8, 'prospective input audit')
    for key, name in [('reference_sha256', 'reference.toml'), ('completion_sha256', 'completion.toml'),
                      ('request_sha256', 'canonical-input-request.toml'), ('provenance_sha256', 'source-provenance.toml')]:
        require(validation[key] == hash_file(FINAL / 'inputs' / name), f'input audit binding {key}')
    prefix_proof = json.loads((TAIL / 'predecessor-prefix-proof.json').read_text())
    require(prefix_proof['publication_commit'] == PREFIX_COMMIT and prefix_proof['publisher_saved_states_hashed'] == 6000,
            'published prefix proof')
    blobs = {name: git_blob(name) for name in (
        'cases.csv', 'completion.json', 'validation.json', 'summary.json', 'run.toml',
        'state-manifest.json', 'receipts-and-markers.tar.gz', 'manifest.json')}
    for name, digest in prefix_proof['file_sha256'].items():
        require(sha(blobs[name]) == digest, f'prefix publication SHA: {name}')
    pref_comp = json.loads(blobs['completion.json'])
    pref_validation = json.loads(blobs['validation.json'])
    pref_summary = json.loads(blobs['summary.json'])
    pref_run = tomllib.loads(blobs['run.toml'].decode())
    require(sha(blobs['run.toml']) == pref_comp['run_sha256'] == prefix_proof['run_sha256'], 'prefix run SHA')
    require(pref_comp['status'] == 'target_reached' and pref_comp['completed_cases'] == 6000
            and pref_comp['state_readback_audits'] == 6000 and pref_validation['status'] == 'passed'
            and pref_validation['state_files_sha256_verified'] == 6000, 'prefix completion audit')
    pref_manifest = json.loads(blobs['manifest.json'])
    # The published manifest pins every byte in the archive and terminal files.
    require(isinstance(pref_manifest['files'], dict) and isinstance(pref_manifest['archive_members'], dict), 'prefix manifest schema')
    for name, meta in pref_manifest['files'].items():
        if name in blobs:
            digest = meta if isinstance(meta, str) else meta['sha256']
            require(sha(blobs[name]) == digest, f'prefix manifest file {name}')
    state_manifest = {r['case_id']: r for r in json.loads(blobs['state-manifest.json'])}
    require(set(state_manifest) == set(ids[:6000]), 'prefix state inventory')
    pref_csv = {r['case_id']: r for r in csv.DictReader(io.StringIO(blobs['cases.csv'].decode()))}
    require(set(pref_csv) == set(ids[:6000]), 'prefix CSV inventory')
    receipts = {}
    with tarfile.open(fileobj=io.BytesIO(blobs['receipts-and-markers.tar.gz']), mode='r:gz') as archive:
        for member in archive:
            require(member.isfile() and member.name not in receipts, f'prefix archive entry {member.name}')
            require(member.name in pref_manifest['archive_members'], f'unmanifested prefix member {member.name}')
            data = archive.extractfile(member).read()
            meta = pref_manifest['archive_members'][member.name]
            digest = meta if isinstance(meta, str) else meta['sha256']
            require(sha(data) == digest, f'prefix archive member SHA {member.name}')
            receipts[member.name] = data
    require(set(receipts) == set(pref_manifest['archive_members']) and len(receipts) == 12000, 'prefix archive inventory')
    rows = []
    for index, case in enumerate(ids[:6000], 1):
        data = receipts[f'cases/{case}.toml']
        rec = tomllib.loads(data.decode())
        marker_data = receipts[f'case_completion/{case}.toml']
        marker = tomllib.loads(marker_data.decode())
        row = verify_case(case, rec, marker, data, pref_comp['run_sha256'], historic[case], PREFIX_CORE_COMMIT)
        require(state_manifest[case]['sha256'] == rec['state_sha256']
                and state_manifest[case]['receipt_sha256'] == sha(data)
                and state_manifest[case]['completion_marker_sha256'] == sha(marker_data), f'prefix state manifest {case}')
        require(pref_csv[case]['receipt_sha256'] == sha(data) and int(pref_csv[case]['payload_errors']) == rec['payload_errors']
                and int(pref_csv[case]['payload_bits']) == rec['payload_bits'], f'prefix CSV metrics {case}')
        row.update(population_case_index=index, segment='published_windows_1_6000',
                   prospective_inputs=False, historical_reference_equivalence_claimed=True,
                   state_rehashed_this_export=False, completion_marker_sha256=sha(marker_data))
        rows.append(row)
    totals = tally(rows)
    require(totals['payload_errors'] == pref_comp['totals']['payload_errors'] == pref_summary['payload_errors']
            and totals['payload_bits'] == pref_comp['totals']['payload_bits'] == pref_summary['payload_bits']
            and totals['strict_successes'] == pref_comp['totals']['strict_accepted'] == pref_summary['strict_accepted_cases']
            and totals['false_accepts'] == pref_comp['totals']['false_accept'] == pref_summary['false_accepts'], 'prefix recomputed totals')
    print('Published prefix: 6000 receipt/marker pairs, canonical identities and totals verified.', flush=True)
    source_files = {}
    source_maps = {}
    retained_local_source_blobs = {}
    source_blob_hashes_verified = set()
    kernel_comparisons = {}
    local_state_bytes = 0
    for label, root, start, end, refs, control in [
        ('local_6001_8272', TAIL, 6001, 8272, historic, TAIL / 'control'),
        ('prospective_8273_9024', FINAL, 8273, 9024, prospective, RESUME / 'control'),
    ]:
        output = root / 'output'
        require(not (output / 'failure.toml').exists() and not list((output / 'cases').glob('*.failed*')), f'failure artifacts {label}')
        run_bytes = (output / 'run.toml').read_bytes()
        run_sha = sha(run_bytes)
        run = tomllib.loads(run_bytes.decode())
        summary = load_toml(output / 'summary.toml')
        completion = load_toml(output / 'completion.toml')
        audit = json.loads((control / 'final-audit.json').read_text())
        terminal = json.loads((control / 'terminal.json').read_text())
        require(run['case_ids'] == ids[start - 1:end] and run['source_commit'] == CORE_COMMIT, f'run scope {label}')
        require(terminal['state'] == 'complete' and audit['status'] == 'passed' and audit['count'] == end - start + 1, f'terminal {label}')
        for name in ('completion', 'summary', 'run'):
            require(audit[f'{name}_sha256'] == hash_file(output / f'{name}.toml'), f'audit {name} {label}')
        require(summary['status'] == completion['status'] == 'complete'
                and summary['run_sha256'] == completion['run_sha256'] == run_sha
                and completion['summary_sha256'] == hash_file(output / 'summary.toml'), f'completion binding {label}')
        require(summary['completed_cases'] == completion['completed_cases'] == end - start + 1, f'count {label}')
        require(summary['population_complete'] is False and completion['population_complete'] is False, f'native scope {label}')
        require(set(summary['case_receipt_sha256']) == set(run['case_ids']), f'summary inventory {label}')
        require({p.stem for p in (output / 'cases').glob('*.toml')} == set(run['case_ids'])
                and {p.stem for p in (output / 'case_completion').glob('*.toml')} == set(run['case_ids']), f'disk inventory {label}')
        before = len(rows)
        for index, case in enumerate(run['case_ids'], start):
            data = (output / f'cases/{case}.toml').read_bytes()
            rec = tomllib.loads(data.decode())
            marker_data = (output / f'case_completion/{case}.toml').read_bytes()
            marker = tomllib.loads(marker_data.decode())
            row = verify_case(case, rec, marker, data, run_sha, refs[case], CORE_COMMIT)
            require(rec.get('population_case_index') == marker.get('population_case_index') == index, f'population index {case}')
            require(summary['case_receipt_sha256'][case] == sha(data), f'summary receipt SHA {case}')
            require(rec.get('saved_state_readback_verified') is True
                    and rec.get('state_readback_sha256') == rec['state_sha256'], f'readback proof {case}')
            require(rec['input_identity'].get('canonical_five_hashes_agree') is True, f'canonical proof {case}')
            state_path = output / rec['state_path']
            require(state_path.resolve().parent == (output / 'states').resolve(), f'state path {case}')
            require(hash_file(state_path) == rec['state_sha256'], f'actual state SHA {case}')
            local_state_bytes += state_path.stat().st_size
            prospective_case = start == 8273
            if prospective_case:
                require(rec['input_identity'].get('prospective_new_inputs') is True
                        and rec['input_identity'].get('historical_reference_equivalence_claimed') is False, f'prospective label {case}')
            row.update(population_case_index=index, segment=label, prospective_inputs=prospective_case,
                       historical_reference_equivalence_claimed=not prospective_case,
                       state_rehashed_this_export=True, completion_marker_sha256=sha(marker_data))
            rows.append(row)
            receipts[f'cases/{case}.toml'] = data
            receipts[f'case_completion/{case}.toml'] = marker_data
            if index % 250 == 0:
                print(f'Local states rehashed through population index {index}/9024.', flush=True)
        part_totals = tally(rows[before:])
        require(all(part_totals[k] == v for k, v in summary['totals'].items()), f'local recomputed totals {label}')
        source_maps[label] = run['sources']
        # Worktree commit IDs also bind wrappers, platform setup and controls.
        # Compare the scientific kernels themselves by their captured hashes.
        prefix_sources = {k.replace('\\', '/'): v for k, v in pref_run['sources'].items()}
        local_sources = {k.replace('\\', '/'): v for k, v in run['sources'].items()}
        kernel_keys = [k for k in prefix_sources if
                       k.startswith('experiments/receiver-compatibility-n1024/daria_speed_')
                       or k in ('runner/daria_adapter.jl', 'runner/log_error_backend.jl',
                                'runner/log_error_tuned_backend.jl', 'runner/speed_s6_owned.jl')
                       or (k.startswith(('effective-runtime/src/', 'effective-sonique/')) and k.endswith('.jl'))]
        require(len(kernel_keys) >= 40, f'scientific kernel inventory {label}')
        comparison = {}
        for key in kernel_keys:
            require(key in local_sources and prefix_sources[key]['sha256'] == local_sources[key]['sha256'],
                    f'prefix/local scientific kernel SHA differs {label}: {key}')
            comparison[key] = prefix_sources[key]['sha256']
        kernel_comparisons[label] = comparison
        for key, entry in run['sources'].items():
            data = (output / entry['snapshot']).read_bytes()
            require(sha(data) == entry['sha256'], f'source snapshot {entry["snapshot"]}')
            source_blob_hashes_verified.add(entry['sha256'])
            if Path(entry['path']).suffix.lower() == '.jls' or key.endswith('.jls'):
                retained_local_source_blobs[entry['sha256']] = {
                    'sha256': entry['sha256'], 'bytes': len(data), 'logical_source': key,
                    'retained_path': str(output / entry['snapshot']),
                    'reason': 'Full binary preflight solver state; retained locally, excluded from ordinary Git',
                }
            else:
                source_files[f'source_snapshot/{entry["sha256"]}'] = data
    require([r['case_id'] for r in rows] == ids, 'complete ordered population')
    require(len(receipts) == 18048, 'combined receipt/marker inventory')
    grouped = defaultdict(list)
    snrs = defaultdict(list)
    for row in rows:
        grouped[row['pilot_id'], row['capture'], row['snr_db']].append(row)
        snrs[row['pilot_id'], row['snr_db']].append(row)
    require(len(grouped) == 192 and all(len(v) == 47 for v in grouped.values()), '192 complete 47-frame cells')
    require(len(snrs) == 48 and all(len(v) == 188 for v in snrs.values()), '48 complete 188-frame SNR aggregates')
    cells = []
    curves = []
    for (p, c, s), group in grouped.items():
        require({r['frame'] for r in group} == set(range(1, 48)), f'cell frames {p}/{c}/{s}')
        t = tally(group)
        cells.append(dict(pilot_id=p, pilot_ratio={'p025': .025, 'p05': .05, 'p15': .15}[p], capture=c,
                          snr_db=s, **t, ber=t['payload_errors']/t['payload_bits'], complete=True,
                          prospective_input_cases=sum(r['prospective_inputs'] for r in group)))
    for (p, s), group in snrs.items():
        t = tally(group)
        curves.append(dict(pilot_id=p, pilot_ratio={'p025': .025, 'p05': .05, 'p15': .15}[p], snr_db=s,
                           **t, ber=t['payload_errors']/t['payload_bits'], complete=True,
                           prospective_input_cases=sum(r['prospective_inputs'] for r in group)))
    totals = tally(rows)
    require(totals['cases'] == 9024 and totals['payload_bits'] == 38989696, 'complete payload denominator')
    out.mkdir(parents=True)
    write_csv(out / 'frames.csv', rows)
    write_csv(out / 'cells.csv', cells)
    write_csv(out / 'ber_vs_snr.csv', curves)
    deterministic_tar(out / 'receipts-and-markers.tar.gz', receipts)
    deterministic_tar(out / 'frozen-source-snapshots.tar.gz', source_files)
    write_json(out / 'source-map.json', source_maps)
    write_json(out / 'retained-local-source-blobs.json', retained_local_source_blobs)
    write_json(out / 'scientific-kernel-compatibility.json', {
        'status': 'passed', 'comparison': 'Captured source SHA-256, with path separators normalized only',
        'prefix_source_commit': PREFIX_CORE_COMMIT, 'tail_source_commit': CORE_COMMIT,
        'scientific_kernel_hashes_equal': True, 'kernels_by_local_segment': kernel_comparisons,
        'cross_platform_bitwise_state_equality_claimed': False,
        'wrapper_and_runtime_identity_claimed': False,
    })
    for name in ('completion.json', 'validation.json', 'summary.json', 'run.toml', 'state-manifest.json', 'manifest.json'):
        target = out / 'evidence/published-prefix' / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(blobs[name])
    evidence = []
    for label, root, control in [('local-2272', TAIL, TAIL / 'control'), ('final-752', FINAL, RESUME / 'control')]:
        for name in ('run.toml', 'summary.toml', 'completion.toml', 'progress.toml'):
            evidence.append((f'evidence/{label}/output/{name}', root / 'output' / name))
        for name in ('terminal.json', 'final-audit.json', 'launch.json', 'baseline.json', 'guard-passed.json',
                     'preflight-passed.json', 'preflight.toml', 'preflight-guard-passed.json', 'production-guard-passed.json'):
            if (control / name).is_file():
                evidence.append((f'evidence/{label}/control/{name}', control / name))
    for name in ('predecessor-prefix-proof.json', 'h3_authorization.toml', 'config.json', 'run_h3_tail.jl',
                 'queue.py', 'test_queue.py', 'test_h3_tail_static.py', 'arming-verified.json'):
        evidence.append((f'evidence/local-2272/orchestration/{name}', TAIL / name))
    for name in ('input_plan.toml', 'produce_inputs.jl', 'test_input_producer.py', 'run_final752.jl',
                 'input_bundle_final752.jl', 'queue_final752.py', 'test_queue_final752.py', 'test_final752_static.py',
                 'verify_inputs.py', 'test_verify_inputs.py', 'input-validation.json', 'preservation-proof.json',
                 'runtime-pins.toml', 'config.json', 'run-intent.json', 'producer-launch.json'):
        evidence.append((f'evidence/final-752/orchestration/{name}', FINAL / name))
    for name in ('config.json', 'metadata-repair-proof.json', 'resume-authorization.toml', 'resume.py',
                 'resume_final752.jl', 'run-intent.json', 'test_resume.py', 'test_resume_wrapper_static.py', 'launch-verified.json'):
        evidence.append((f'evidence/final-752/resume/{name}', RESUME / name))
    for name in ('generation-registration.toml', 'canonical-input-request.toml', 'reference.toml',
                 'source-provenance.toml', 'overlap-audit.toml', 'completion.toml'):
        evidence.append((f'evidence/final-752/inputs/{name}', FINAL / 'inputs' / name))
    # Preserve the stopped pre-reboot execution and the failed metadata startup.
    for source in (FINAL / 'control').iterdir():
        if source.is_file() and source.suffix != '.jls' and source.name != 'queue.lock':
            evidence.append((f'evidence/final-752/original-control/{source.name}', source))
    failed = RUNS / 'daria-s2log-r12-h3-final752-resume-20261215-001'
    for source in failed.rglob('*'):
        if source.is_file() and source.name != 'queue.lock' and source.suffix not in ('.jls', '.pyc'):
            evidence.append((f'evidence/final-752/failed-resume-001/{source.relative_to(failed)}', source))
    for rel, source in evidence:
        require(source.is_file(), f'missing evidence {source}')
        copy_evidence(out, rel, source)
    input_meta = {f'cases/{p.name}': p.read_bytes() for p in (FINAL / 'inputs/cases').glob('*.toml')}
    require(len(input_meta) == 752, 'prospective input metadata inventory')
    deterministic_tar(out / 'prospective-input-metadata.tar.gz', input_meta)
    snapshot = {
        'schema_version': 1, 'status': 'complete', 'receiver': 'DARIA s2-log', 'N': 1024, 'rate': '1/2', 'hydrophone': 3,
        'population_total_cases': 9024, 'completed_cases': 9024, 'pending_cases': 0,
        'complete_cells': 192, 'frames_per_cell': 47, 'complete_snr_aggregates': 48, 'frames_per_snr_aggregate': 188,
        'formula': '2log1p(E/2)', 'weight_formula': '2/(2+E)', 'iterations': 50, 'early_stop_on_accepted': False,
        'totals': totals, 'ber': totals['payload_errors']/totals['payload_bits'],
        'segments': [
            {'case_start': 1, 'case_end': 6000, 'cases': 6000, 'source_commit': PREFIX_CORE_COMMIT,
             'publication_commit': PREFIX_COMMIT, 'publication_path': PREFIX_PATH, 'newly_registered_inputs': False,
             'state_hashes_rehashed_by_original_publisher': 6000, 'state_hashes_rehashed_this_export': 0},
            {'case_start': 6001, 'case_end': 8272, 'cases': 2272, 'source_commit': CORE_COMMIT, 'local_root': str(TAIL),
             'newly_registered_inputs': False, 'state_hashes_rehashed_this_export': 2272},
            {'case_start': 8273, 'case_end': 9024, 'cases': 752, 'source_commit': CORE_COMMIT, 'local_root': str(FINAL),
             'resume_root': str(RESUME), 'newly_registered_inputs': True,
             'historical_reference_equivalence_claimed': False, 'state_hashes_rehashed_this_export': 752},
        ],
        'newly_registered_input_cases': 752, 'historical_reference_cases': 8272,
        'input_equivalence_boundary': '752 prospective p15/Red4 inputs have new physical provenance, not recovered archived waveforms.',
        'state_bytes_rehashed_this_export': local_state_bytes, 'states_reexecuted': 0, 'payload_rescoring_performed': False,
        'speed_comparison_claimed': False, 'created_utc': datetime.now(timezone.utc).isoformat(),
    }
    write_json(out / 'snapshot.json', snapshot)
    write_json(out / 'validation.json', {
        'schema_version': 1, 'status': 'passed', 'completed_receipt_and_marker_pairs': 9024,
        'case_identity_and_five_canonical_hashes_checked': 9024,
        'saved_state_hashes_rehashed_locally': 3024, 'saved_state_bytes_rehashed_locally': local_state_bytes,
        'saved_state_hashes_from_published_prefix_audit': 6000, 'published_prefix_states_locally_available': False,
        'source_snapshot_blobs_rehashed': len(source_blob_hashes_verified),
        'source_snapshot_blobs_published': len(source_files), 'binary_preflight_states_excluded': len(retained_local_source_blobs),
        'summary_totals_independently_recomputed': True,
        'all_cases_included_in_ber': True, 'complete_cells': 192, 'complete_snr_aggregates': 48,
        'historical_input_reference_sha256': H3_REF_SHA, 'prospective_input_validation_sha256': hash_file(FINAL/'input-validation.json'),
        'prospective_input_cases': 752, 'historical_reference_equivalence_claimed_for_prospective_inputs': False,
        'new_receiver_execution_or_scoring': False,
    })
    return snapshot


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    result = export(args.output.resolve())
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
