#!/usr/bin/env python3.11
"""Independently read the sealed input metadata; no generation or decoding."""
import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import tarfile
import tomllib

MANIFEST = '1cb560976200b4386c595c6d2c16806e2fb85b7b90e5211e078d643d653a7213'
ACCEPTANCE = '202695858c79a1a353e1483cc29fb205f43ff12f249354f58d37f389ebe6eec8'
CROSS = 'ab4a25642de7c40b9866c4bb8a176631dd63322f89d0caa522234e07dac7427b'
AUDIT = '1de43c0229e2aec61ab4de6135fc69eda46da4f4827d63f064b7bb7baf7af28c'
LOGICAL = ('payload_sha256', 'payload_seed', 'payload_bits', 'configuration', 'configuration_sha256', 'graph_sha256')
EXPECTED_ERROR = "ValueError('Hydrophone-independent transmitter hash differs')"


def need(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def data(path):
    need(path.is_file() and not path.is_symlink(), 'Missing/unsafe file: ' + str(path))
    return path.read_bytes()


def js(path):
    return json.loads(data(path))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    package = root / 'input-metadata-publication-reviewed-001'
    need(digest(data(package / 'manifest.json')) == MANIFEST, 'Sealed manifest changed')
    manifest = js(package / 'manifest.json')
    inventory = manifest['files']
    actual = {p.relative_to(package).as_posix() for p in package.rglob('*') if p.is_file()}
    need(actual == set(inventory) | {'manifest.json', 'package-verification.json'} and len(actual) == 39,
         'Package inventory differs')
    for name, record in inventory.items():
        rel = PurePosixPath(name)
        need(not rel.is_absolute() and '..' not in rel.parts, 'Unsafe inventory path')
        blob = data(package / name)
        need(len(blob) == record['bytes'] and digest(blob) == record['sha256'], 'Metadata SHA/length differs: ' + name)
        need(rel.suffix not in ('.bin', '.jls', '.mat', '.so', '.xz'), 'Forbidden binary member')
    need(sum(x['bytes'] for x in inventory.values()) == manifest['total_export_bytes'], 'Byte total differs')
    need(manifest['production_receiver_solves'] == 0 and manifest['raw_arrays_included'] is False and
         manifest['raw_capture_recordings_included'] is False and manifest['receiver_results_included'] is False,
         'Publication scope differs')
    need(manifest['cross_host_waveform_equivalence_claimed'] is False and
         manifest['historical_reference_equivalence_claimed'] is False and manifest['transmitted_difference_cause'] == 'not_established',
         'Unsupported equivalence/cause claim')
    pv = js(package / 'package-verification.json')
    need(pv['status'] == 'passed' and pv['manifest_sha256'] == MANIFEST and pv['files_checked'] == 37 and
         pv['toml_receipt_archive_members'] == 9024 and pv['raw_arrays_or_captures_exported'] == 0, 'Package verification differs')
    pins = js(package / 'pins.json')
    tables = {}
    for name in ('completion', 'reference'):
        raw = gzip.decompress(data(package / (name + '.toml.gz')))
        record = inventory[name + '.toml.gz']
        need(digest(raw) == pins[name + '_sha256'] == record['uncompressed_sha256'] and len(raw) == record['uncompressed_bytes'],
             'Gzip content/pin differs')
        tables[name] = tomllib.loads(raw.decode())
    for name in ('provenance', 'verification'):
        need(digest(data(package / (name + '.json'))) == pins[name + '_sha256'], 'Metadata pin differs')
    done, ref = tables['completion'], tables['reference']
    verified = js(package / 'verification.json')
    need(verified['status'] == 'passed' and verified['cases'] == 9024 and verified['receiver_solves'] == 0 and
         all(verified[k] == pins[k] for k in ('completion_sha256', 'reference_sha256', 'provenance_sha256')), 'Physical verifier binding differs')
    ids = [f'{p}-snr{s:02d}-red{c}-h1-f{f:02d}' for p in ('p025', 'p05', 'p15')
           for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]
    need(done['status'] == 'complete' and done['production_receiver_solves'] == 0 and
         done['metadata']['case_ids'] == ids and done['metadata'] == ref['metadata'] and
         set(done['cases']) == set(ref['cases']) == set(ids), 'Completion/reference population differs')
    proof, cross = js(package / 'input-acceptance-reviewed.json'), js(package / 'transmitter-crosscheck-reviewed.json')
    need(digest(data(package / 'input-acceptance-reviewed.json')) == ACCEPTANCE and
         digest(data(package / 'transmitter-crosscheck-reviewed.json')) == CROSS == proof['transmitter_crosscheck_reviewed_sha256'],
         'Reviewed proof bytes differ')
    need(proof['pins'] == pins == manifest['input_pins'] and proof['receiver_solves'] == proof['arrays_regenerated'] == 0 and
         proof['original_array_verification_passed'] is True and proof['newly_registered_inputs'] is True and
         proof['cross_host_waveform_equivalence_claimed'] is False and proof['historical_reference_equivalence_claimed'] is False and
         proof['transmitter_difference_cause'] == 'not_established' and proof['original_guard_terminal_created'] is False,
         'Reviewed acceptance scope differs')
    failure = js(package / 'input-failure.json')
    need(failure == dict(status='failed', error=EXPECTED_ERROR, retry_automatic=False, preserved_outputs=True) and
         digest(data(package / 'input-failure.json')) == proof['original_failure_sha256'] and
         not (package / 'input-terminal.json').exists() and not (root / 'input-terminal.json').exists(), 'Failed gate not preserved')
    need(re.search(r'^\s*Exit status:\s*0\s*$', data(package / 'input-time.txt').decode(), re.M) and
         proof['original_service']['ActiveState'] in ('failed', 'inactive') and proof['original_service']['MainPID'] == '0' and
         proof['original_service']['ExecMainStatus'] == '1', 'Original subprocess/service outcome differs')
    for filename, key in [('input-config.json', 'original_input_config_sha256'), ('input-launch.json', 'original_launch_sha256'),
                          ('input-time.txt', 'original_producer_time_sha256'), ('receiver-source-closure.json', 'source_closure_sha256'),
                          ('input-runtime-libraries.json', 'runtime_libraries_manifest_sha256')]:
        need(digest(data(package / filename)) == proof[key], 'Acceptance evidence binding differs: ' + filename)
    need(proof['review_script_sha256'] == digest(data(package / 'implementation/review_input_acceptance.py')), 'Reviewer source binding differs')
    h2path = root / 'frozen-source/experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/h2/inputs-001/reference.toml.gz'
    h2raw = gzip.decompress(data(h2path))
    need(digest(h2raw) == cross['h2_reference_sha256'] == '0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea', 'H2 reference differs')
    h2 = tomllib.loads(h2raw.decode())['cases']
    observed, txequal, payloadbits = [], 0, 0
    with tarfile.open(package / 'case-metadata.tar.gz', 'r:gz') as archive:
        for index, member in enumerate(archive, 1):
            need(index <= 9024 and member.isfile() and member.name == 'cases/' + ids[index - 1] + '.toml', 'Unsafe/unexpected archive member')
            raw = archive.extractfile(member).read()
            case = ids[index - 1]
            need(digest(raw) == done['cases'][case], 'Archived receipt SHA differs')
            row = tomllib.loads(raw.decode())
            a, b = row['canonical_identity'], h2[case.replace('-h1-', '-h2-')]
            need(row['case_id'] == case and row['population_case_index'] == index and row['N'] == 2048 and
                 row['rate'] == '1/2' and row['hydrophone'] == 1 and row['no_receiver_solve'] is True and a == ref['cases'][case], 'Archived receipt identity differs')
            need(all(a[k] == b[k] for k in LOGICAL), 'Logical cross-host identity differs')
            for name in ('payload', 'transmitted', 'replayed', 'noise', 'received'):
                obj = row['arrays'][name]
                need(obj['sha256'] == a[name + '_sha256'] and obj['path'] == 'objects/' + obj['sha256'] + '.bin', 'Array reference differs')
            need(row['arrays']['transmitted']['elements'] == 9600 and row['arrays']['transmitted']['dtype'] == 'ComplexF64', 'Transmitted geometry differs')
            same = a['transmitted_sha256'] == b['transmitted_sha256']
            need(cross['comparisons'][case] == dict(logical_fields_exact=True, transmitted_sha256_equal=same,
                 h1_transmitted_sha256=a['transmitted_sha256'], h2_transmitted_sha256=b['transmitted_sha256']), 'Recorded Tx comparison differs')
            txequal += same
            payloadbits += a['payload_bits']
            observed.append(case)
    need(observed == ids and len(cross['comparisons']) == 9024 and txequal == cross['transmitted_hash_equal_cases'] == 0 and
         cross['transmitted_hash_different_cases'] == 9024 and payloadbits == 46816512, 'Aggregate coverage/Tx counts differ')
    auditpath = root / 'cross-platform-source-audit-complete.json'
    need(digest(data(auditpath)) == AUDIT, 'Complete source audit differs')
    audit = js(auditpath)
    comp = audit['logical_receipt_comparison']
    need(comp['full_population_checked'] is True and comp['available_receipts_checked'] == 9024 and
         comp['exact_counts']['transmitted_sha256'] == 0 and all(v == 9024 for k, v in comp['exact_counts'].items() if k != 'transmitted_sha256'), 'Complete source-audit population differs')
    need(audit['receiver_solves_performed_by_audit'] == 0 and audit['conclusions']['difference_cause_proved'] is False and
         audit['conclusions']['transmitter_byte_equivalence_established'] is False, 'Source audit exceeds evidence')
    h1prov = js(package / 'provenance.json')
    env = dict(os.environ, GIT_NO_LAZY_FETCH='1')
    evidence = {}
    for name, record in audit['h2_public_evidence'].items():
        if not isinstance(record, dict):
            continue
        blob = subprocess.check_output(['git', '-C', str(root / 'frozen-source'), 'show', record['git_commit'] + ':' + record['git_path']], env=env)
        need(digest(blob) == record['sha256'] and len(blob) == record['bytes'], 'H2 Git evidence differs')
        evidence[name] = blob
    h2prov = json.loads(evidence['provenance'])
    sources = audit['source_comparison']
    need(sources['runtime_manifest_records_exact'] == len(sources['runtime_manifest_records']) == 196 and
         len({x['key'] for x in sources['runtime_manifest_records']}) == sources['runtime_unique_paths_exact'] == 195, 'Runtime source coverage differs')
    for record in sources['runtime_manifest_records'] + sources['all_shared_exact_sources']:
        k, value = record['key'], record['sha256']
        need(h1prov['sources'][k]['sha256'] == h2prov['sources'][k]['sha256'] == value and
             digest(data(Path(h1prov['sources'][k]['path']))) == value, 'Shared source hash differs')
    with tarfile.open(fileobj=io.BytesIO(evidence['source_receipt_archive']), mode='r:gz') as archive:
        for record in sources['shared_source_differences']:
            a = data(Path(h1prov['sources'][record['key']]['path']))
            member = archive.getmember(record['h2_source_archive_member'])
            need(member.isfile(), 'Unsafe source snapshot')
            b = archive.extractfile(member).read()
            need(digest(a) == record['h1_sha256'] and digest(b) == record['h2_sha256'] and
                 (a.replace(b'\r\n', b'\n') == b.replace(b'\r\n', b'\n')) == record['crlf_normalized_equal'], 'Recorded platform source difference differs')
    result = dict(status='passed', receiver_solves=0, raw_arrays_read_or_exported=0,
                  package_manifest_sha256=MANIFEST, package_files=39, package_bytes=sum((package / p).stat().st_size for p in actual),
                  toml_receipts_checked=9024, payload_bits=payloadbits, logical_fields_exact_per_case=6,
                  transmitted_hash_equal_cases=txequal, transmitted_hash_different_cases=9024-txequal,
                  preserved_failure_verified=True, prospective_H1_inputs=True, cross_host_waveform_equivalence_claimed=False,
                  complete_source_audit_sha256=AUDIT, runtime_source_manifest_records_verified=196,
                  complete_source_audit_is_separate_from_sealed_package=True,
                  review_script_sha256=digest(data(Path(__file__))))
    if args.output:
        with args.output.open('x') as stream:
            json.dump(result, stream, indent=2, sort_keys=True)
            stream.write('\n')
    print(json.dumps(result, sort_keys=True))


if __name__ == '__main__':
    main()
