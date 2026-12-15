#!/usr/bin/env python3.11
"""Register a reviewed per-H1 input experiment after the stronger Tx gate fails.

Never generate inputs, run a receiver, change expected hashes, erase the failed
guard, or turn its absent original terminal into a successful terminal.
"""
import argparse
import datetime
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import tomllib

CONFIG_SHA = '285daa4d3e805e153de22fd34c76c61f418735311154aaa0437a8f4496875877'
COMMIT = '1d5abcf759b5430f0bd65b0c09a4b2d918403ad5'
H2_REFERENCE_SHA = '0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea'
EXPECTED_ERROR = "ValueError('Hydrophone-independent transmitter hash differs')"
LOGICAL_FIELDS = ('payload_sha256', 'payload_seed', 'payload_bits', 'configuration', 'configuration_sha256', 'graph_sha256')
PILOTS = ('p025', 'p05', 'p15')
BITS = dict(zip(PILOTS, (5804, 5492, 4268)))


def require(value, reason):
    if not value:
        raise RuntimeError(reason)


def sha(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), 'Missing or symlinked evidence: ' + str(path))
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def json_read(path):
    return json.loads(Path(path).read_text())


def toml_read(path):
    return tomllib.loads(Path(path).read_text())


def write(path, value):
    with Path(path).open('x') as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write('\n')


def population(h=1):
    return [f'{p}-snr{s:02d}-red{c}-h{h}-f{f:02d}' for p in PILOTS
            for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def original_failure(root):
    require(not (root / 'input-terminal.json').exists(), 'Original guard already has a terminal; this exception does not apply')
    failure = json_read(root / 'input-failure.json')
    require(failure == dict(status='failed', error=EXPECTED_ERROR, retry_automatic=False, preserved_outputs=True),
            'Only the exact additional cross-host Tx hash gate failure is reviewable here')
    require(re.search(r'^\s*Exit status:\s*0\s*$', (root / 'input-time.txt').read_text(), re.M),
            'Original producer/NumPy verifier subprocess did not exit successfully')
    return failure


def service_evidence(root, service):
    result = subprocess.check_output(['systemctl', '--user', 'show', service,
        '--property=ActiveState,SubState,Result,ExecMainStatus,MainPID,ExecStart'], text=True)
    value = dict(line.split('=', 1) for line in result.splitlines() if '=' in line)
    require(value['ActiveState'] in ('failed', 'inactive') and value['MainPID'] == '0', 'Original input service is still active')
    require(value['Result'] == 'exit-code' and value['ExecMainStatus'] == '1', 'Original input service did not retain the expected guard failure')
    require(str(root / 'input_guard.py') in value['ExecStart'] and str(root / 'input-config.json') in value['ExecStart'] and CONFIG_SHA in value['ExecStart'],
            'Service is not the originally registered producer guard')
    return dict(unit=service, **value)


def frozen_sources(root):
    require(sha(root / 'input-config.json') == CONFIG_SHA, 'Original producer configuration changed')
    config = json_read(root / 'input-config.json')
    require(config['source_commit'] == COMMIT and config['receiver_solves'] == 0, 'Foreign original producer')
    guard = root / 'input_guard.py'
    require(sha(guard) == config['source_pins'][str(guard)], 'Original guard source changed')
    spec = importlib.util.spec_from_file_location('unchanged_input_guard_for_audit', guard)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    m.source_guard(config)
    closure = json_read(root / 'receiver-source-closure.json')
    require(len(closure['files']) == 611, 'Registered scientific source inventory differs')
    return config


def finished_inputs(root):
    inputs = root / 'inputs'
    pins = json_read(inputs / 'pins.json')
    require(set(pins) == {'completion_sha256', 'provenance_sha256', 'reference_sha256', 'verification_sha256'}, 'Foreign input pin schema')
    for name in ('completion', 'provenance', 'reference', 'verification'):
        suffix = '.toml' if name in ('completion', 'reference') else '.json'
        require(sha(inputs / (name + suffix)) == pins[name + '_sha256'], 'Original input pin changed: ' + name)
    done = toml_read(inputs / 'completion.toml')
    reference = toml_read(inputs / 'reference.toml')
    verified = json_read(inputs / 'verification.json')
    meta = done['metadata']
    ids = population()
    require(done['status'] == 'complete' and done['production_receiver_solves'] == 0, 'Original input generator did not complete')
    require((meta['N'], meta['rate'], meta['hydrophone'], meta['code_n'], meta['code_k'], meta['frame_ofdm_symbols']) ==
            (2048, '1/2', 1, 12240, 6120, 3), 'Foreign input geometry')
    require(meta['population_complete'] is True and meta['case_indices'] == list(range(1, 9025)) and meta['case_ids'] == ids,
            'Incomplete original input population')
    require(set(done['cases']) == set(reference['cases']) == set(ids) and reference['metadata'] == meta,
            'Reference/completion coverage differs')
    require(meta['provenance_sha256'] == pins['provenance_sha256'] and done['reference_sha256'] == pins['reference_sha256'], 'Original provenance binding differs')
    require(verified['status'] == 'passed' and verified['cases'] == 9024 and verified['population_complete'] is True and
            (verified['N'], verified['rate'], verified['hydrophone'], verified['receiver_solves']) == (2048, '1/2', 1, 0),
            'Original independent physical-array verifier has not passed all 9024 cases')
    require(all(verified[k] == pins[k] for k in ('completion_sha256', 'provenance_sha256', 'reference_sha256')),
            'Independent verifier pins differ')
    for index, case in enumerate(ids, 1):
        path = inputs / 'cases' / (case + '.toml')
        require(sha(path) == done['cases'][case], 'Original case metadata changed: ' + case)
        row = toml_read(path)
        require(row['canonical_identity'] == reference['cases'][case] and row['case_id'] == case and
                row['population_case_index'] == index and row['no_receiver_solve'] is True and row['hydrophone'] == 1,
                'Original case identity differs: ' + case)
        require(row['arrays']['transmitted']['elements'] == 9600, 'Foreign transmitted waveform geometry: ' + case)
    return pins, done, reference, verified


def compare_logical(h1, h2):
    ids = population()
    require(set(h1) == set(ids) and set(h2) == set(population(2)), 'Cross-host logical population differs')
    comparisons = {}
    equal = 0
    for case in ids:
        a, b = h1[case], h2[case.replace('-h1-', '-h2-')]
        require(all(a.get(k) == b.get(k) for k in LOGICAL_FIELDS), 'Cross-host logical identity differs: ' + case)
        p = case.split('-')[0]
        capture = int(case.split('-')[2][3:])
        frame = int(case.rsplit('f', 1)[1])
        require(a['payload_bits'] == BITS[p] and a['payload_seed'] == 4 + 100000 * capture + frame,
                'Payload dimensions/seeds differ: ' + case)
        for value in (a['transmitted_sha256'], b['transmitted_sha256']):
            require(re.fullmatch('[a-f0-9]{64}', value), 'Invalid transmitted SHA-256')
        same = a['transmitted_sha256'] == b['transmitted_sha256']
        equal += same
        comparisons[case] = dict(logical_fields_exact=True, transmitted_sha256_equal=same,
            h1_transmitted_sha256=a['transmitted_sha256'], h2_transmitted_sha256=b['transmitted_sha256'])
    return dict(schema_version=1, status='logical_identity_passed_tx_differences_recorded', cases=9024,
                logical_fields_compared=list(LOGICAL_FIELDS), all_logical_fields_exact=True,
                transmitted_hash_equal_cases=equal, transmitted_hash_different_cases=9024 - equal,
                cross_host_transmitted_waveform_equivalence_claimed=False, difference_cause='not_established',
                h2_reference_sha256=H2_REFERENCE_SHA, comparisons=comparisons)


def review(root, service):
    original_failure(root)
    unit = service_evidence(root, service)
    frozen_sources(root)
    pins, done, reference, verified = finished_inputs(root)
    path = root / 'frozen-source/experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/h2/inputs-001/reference.toml.gz'
    h2_bytes = gzip.decompress(path.read_bytes())
    require(hashlib.sha256(h2_bytes).hexdigest() == H2_REFERENCE_SHA, 'Published H2 reference bytes differ')
    h2 = tomllib.loads(h2_bytes.decode())
    require((h2['metadata']['N'], h2['metadata']['rate'], h2['metadata']['hydrophone']) == (2048, '1/2', 2), 'Foreign logical reference')
    cross = compare_logical(reference['cases'], h2['cases'])
    require(cross['transmitted_hash_different_cases'] > 0, 'Additional Tx gate failure is inconsistent with the complete comparison')
    cross['h1_reference_sha256'] = pins['reference_sha256']
    proof = dict(schema_version=1, status='accepted_reviewed_new_h1_inputs', N=2048, rate='1/2', hydrophone=1,
                 cases=9024, receiver_solves=0, arrays_regenerated=0, original_array_verification_passed=True,
                 independent_verification_sha256=pins['verification_sha256'], pins=pins,
                 original_input_config_sha256=CONFIG_SHA, source_commit=COMMIT, scientific_source_files_verified=611,
                 source_closure_sha256=sha(root / 'receiver-source-closure.json'),
                 runtime_libraries_manifest_sha256=sha(root / 'input-runtime-libraries.json'),
                 original_failure_preserved=True, original_failure_sha256=sha(root / 'input-failure.json'),
                 original_failure_error=EXPECTED_ERROR, original_guard_terminal_created=False,
                 original_launch_sha256=sha(root / 'input-launch.json'), original_producer_time_sha256=sha(root / 'input-time.txt'),
                 original_producer_subprocess_exit_code=0, original_service=unit,
                 newly_registered_inputs=True, historical_reference_equivalence_claimed=False,
                 cross_host_waveform_equivalence_claimed=False, transmitter_difference_cause='not_established',
                 shared_input_policy='Both H1 receivers must consume these same exact registered H1 array bytes',
                 review_script_sha256=sha(__file__), reviewed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
    return proof, cross


def verify_reviewed(root, pins):
    proof_path = root / 'input-acceptance-reviewed.json'
    cross_path = root / 'transmitter-crosscheck-reviewed.json'
    proof, cross = json_read(proof_path), json_read(cross_path)
    require((proof['status'], proof['N'], proof['rate'], proof['hydrophone'], proof['cases'], proof['receiver_solves']) ==
            ('accepted_reviewed_new_h1_inputs', 2048, '1/2', 1, 9024, 0), 'Foreign reviewed input acceptance')
    require(proof['pins'] == pins and proof['original_input_config_sha256'] == CONFIG_SHA == sha(root / 'input-config.json'), 'Reviewed input pins/config differ')
    require(proof['transmitter_crosscheck_reviewed_sha256'] == sha(cross_path) and proof['review_script_sha256'] == sha(__file__), 'Reviewed cross-check/script binding differs')
    require(proof['original_failure_preserved'] is True and proof['original_failure_sha256'] == sha(root / 'input-failure.json') and
            json_read(root / 'input-failure.json')['error'] == EXPECTED_ERROR and not (root / 'input-terminal.json').exists(), 'Original failed gate was not preserved')
    require(proof['newly_registered_inputs'] is True and proof['historical_reference_equivalence_claimed'] is False and proof['arrays_regenerated'] == 0,
            'Reviewed experiment scope differs')
    require(cross['status'] == 'logical_identity_passed_tx_differences_recorded' and cross['cases'] == 9024 and
            cross['all_logical_fields_exact'] is True and cross['logical_fields_compared'] == list(LOGICAL_FIELDS) and
            cross['h1_reference_sha256'] == pins['reference_sha256'] and cross['h2_reference_sha256'] == H2_REFERENCE_SHA and
            len(cross['comparisons']) == 9024 and cross['transmitted_hash_equal_cases'] + cross['transmitted_hash_different_cases'] == 9024,
            'Reviewed logical cross-check differs')
    require(proof['source_closure_sha256'] == sha(root / 'receiver-source-closure.json') and
            proof['runtime_libraries_manifest_sha256'] == sha(root / 'input-runtime-libraries.json'), 'Reviewed source/runtime registration differs')
    return dict(input_acceptance_reviewed=dict(path=str(proof_path), sha256=sha(proof_path)),
                transmitter_crosscheck_reviewed=dict(path=str(cross_path), sha256=sha(cross_path)),
                preserved_original_failure=dict(path=str(root / 'input-failure.json'), sha256=sha(root / 'input-failure.json')))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--original-service', required=True)
    args = parser.parse_args()
    root = args.root.resolve()
    cross_path, proof_path = root / 'transmitter-crosscheck-reviewed.json', root / 'input-acceptance-reviewed.json'
    require(not cross_path.exists() and not proof_path.exists(), 'Preserve earlier review evidence; never overwrite')
    proof, cross = review(root, args.original_service)
    write(cross_path, cross)
    proof['transmitter_crosscheck_reviewed_sha256'] = sha(cross_path)
    write(proof_path, proof)
    print(json.dumps(dict(status=proof['status'], cases=9024, receiver_solves=0, arrays_regenerated=0,
                         transmitted_hash_different_cases=cross['transmitted_hash_different_cases'],
                         acceptance_sha256=sha(proof_path), crosscheck_sha256=sha(cross_path)), sort_keys=True))


if __name__ == '__main__':
    main()
