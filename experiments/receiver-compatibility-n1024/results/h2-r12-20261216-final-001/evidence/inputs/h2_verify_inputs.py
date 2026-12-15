#!/usr/bin/env python3.11
"""Read-only independent H2 input validation: 715 recovered identities, 37 new.

No decoder is imported or executed. Exact SHA/received-addition comparisons have
zero tolerance; only independently recomputed power reductions use the original
H3 validator's 64-epsilon bound.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import tomllib

ORIGINAL_SHA = '654c8430c299aaf890e0fd5c892f920335bb1fb2fead479426f223fde03fd29c'
ORIGINAL_PLAN_SHA = 'eb5458101af8610884a861a1fedf21a506848c27c7dd515750b4a3c524589656'
ORIGINAL_VALIDATOR_SHA = 'f09433e9533498bae4b85ceae4210f83af37a9c40575a99b2efdf7c293765ed4'
H1_SHA = 'e72091bde10e7db415c95a3ae3073a7e21a803d250bc9fb018ea7fb7bc85a71b'
H2_SHA = '2c6f49b1604cfc715a4226e73074b1bded350e60d2d49a3329a3db5d86b60b91'
RECOVERED_SHA = '49b2774e8625008d73ac3d207ecc3c48494bdd9bf1e157c0cf0c1daa68f7384a'
AUDIT_SHA = '7d203ab23b4673ee4898c522eba1f3bb3da5e45cf71c92c3a15fd04affe6229d'
MANIFEST_SHA = '1639f0636f8a06d4ff7be49f7ec23140dd06d3d0438e1d3b998ea0595d538b06'
CANONICAL_CONFIG = '47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960'
RUNTIME_CONFIG = '0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2'
GRAPH = 'a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34'
CAPTURE = '115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa'
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')
MATCH = tuple(x + '_sha256' for x in FIVE) + ('snapshot', 'payload_seed', 'noise_seed', 'payload_bits', 'configuration')
DEPENDENCIES = ('original_h3_producer', 'original_h3_plan', 'h1_reference', 'h2_reference',
                'recovered_reference', 'recovery_manifest', 'recovery_audit', 'canary_report', 'validator',
                'original_h3_validator', 'recorded_runtime_config')


def need(ok, reason):
    if not ok:
        raise ValueError(reason)


def regular(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), 'Missing or symlinked evidence: ' + str(path))
    return path


def sha(path):
    with regular(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def pinned(path, expected):
    need(re.fullmatch('[a-f0-9]{64}', expected or '') and sha(path) == expected, 'External SHA differs: ' + str(path))
    return Path(path)


def load(path):
    path = regular(path)
    return json.loads(path.read_text()) if path.suffix == '.json' else tomllib.loads(path.read_text())


def population():
    return [f'p15-snr{s:02d}-red4-h2-f{f:02d}' for s in range(0, 31, 2) for f in range(1, 48)]


def overlaps():
    return [f'{p}-snr{s:02d}-red{c}-h2-f{f:02d}' for p, c in (('p05', 4), ('p15', 3))
            for s in (0, 30) for f in (1, 47)]


def origin(index):
    return 'recovered_preexisting_h2_identity' if index <= 715 else 'newly_registered_previously_unrun_h2_input'


def compare(actual, expected, *, recovered=False):
    need(all(k in actual and k in expected and actual[k] == expected[k] for k in MATCH),
         'Recorded H2 five-hash/snapshot/seed/configuration-name identity differs')
    if recovered:
        need(expected.get('source_configuration_sha256') == RUNTIME_CONFIG, 'Recovered runtime configuration differs')
        need(all(re.fullmatch('[a-f0-9]{64}', expected.get(k, '')) for k in ('original_receipt_sha256', 'original_marker_sha256')),
             'Recovered original receipt/marker bindings absent')
    else:
        need(actual.get('configuration_sha256') == expected.get('configuration_sha256'), 'Canonical configuration bytes differ')


def check_scope(plan):
    expected = dict(schema_version=1, N=1024, rate='1/2', hydrophone=2, case_start=8273, case_end=9024,
                    recovered_case_end=8987, recovered_cases=715, new_cases=37, production_receiver_solves=0,
                    reserve_bytes=10 * 1024**3, input_budget_bytes=512 * 1024**2)
    need(all(plan.get(k) == v for k, v in expected.items()), 'H2 input plan scope differs')
    need(plan['remaining_receiver_budget_bytes'] >= 0 and plan['margin_bytes'] >= 256 * 1024**2, 'Missing storage budget')


def check_config_migration(canonical, runtime):
    migrated = dict(canonical)
    migrated['modem'] = dict(canonical['modem'])
    for key in ('joint_steps', 'joint_step_size', 'joint_max_backtracks', 'joint_logit_clip', 'joint_parity_weight'):
        need(key in migrated['modem'], 'Unknown canonical configuration migration')
        migrated['modem'].pop(key)
    need('joint_ici_half_width' in migrated['modem'] and 'jade_ici_half_width' not in migrated['modem'], 'Unknown ICI configuration migration')
    migrated['modem']['jade_ici_half_width'] = migrated['modem'].pop('joint_ici_half_width')
    migrated['receiver_schema_version'] = 2
    need(migrated == runtime, 'Configuration changes exceed the existing schema migration')


def original_adapter(raw):
    result = raw
    changes = [(b'receiver=3,name="red_$capture"', b'receiver=2,name="red_$capture"'),
               (b'100000capture+3000+frame', b'100000capture+2000+frame')]
    for old, new in changes:
        need(result.count(old) == 1 and new not in result, 'H2 adapter is not exactly bounded')
        result = result.replace(old, new, 1)
    restored = result
    for old, new in reversed(changes):
        restored = restored.replace(new, old, 1)
    need(restored == raw, 'H2 adapter inverse differs')
    return hashlib.sha256(result).hexdigest()


def check_evidence(plan):
    check_scope(plan)
    for name in DEPENDENCIES:
        pinned(plan['paths'][name], plan['pins'][name])
    fixed = dict(original_h3_producer=ORIGINAL_SHA, original_h3_plan=ORIGINAL_PLAN_SHA, h1_reference=H1_SHA,
                 h2_reference=H2_SHA, recovered_reference=RECOVERED_SHA, recovery_audit=AUDIT_SHA,
                 recovery_manifest=MANIFEST_SHA, original_h3_validator=ORIGINAL_VALIDATOR_SHA, recorded_runtime_config=RUNTIME_CONFIG)
    need(all(plan['pins'][k] == v for k, v in fixed.items()), 'Independent H2 evidence registration differs')
    need(plan['pins']['validator'] == sha(Path(__file__)), 'Validator self pin differs')
    base = load(plan['paths']['original_h3_plan'])
    original_path = pinned(base['paths']['old_source_provenance'], base['pins']['old_source_provenance'])
    old = load(original_path)
    for row in old['source_files']:
        pinned(row['path'], row['sha256'])
    for path, digest in old['runtime']['numerical_libraries'].items():
        pinned(path, digest)
    for row in old['git_roots']:
        need(subprocess.check_output(['git', '-C', row['path'], 'rev-parse', 'HEAD'], text=True).strip() == row['head'], 'Frozen physical Git identity changed')
        need(not subprocess.check_output(['git', '-C', row['path'], 'status', '--porcelain', '--untracked-files=no'], text=True).strip(), 'Frozen physical source changed')
    for capture in (3, 4):
        pinned(Path(base['paths']['data']) / f'red_{capture}.mat', base['capture_sha256'][f'red_{capture}'])
    canonical_path = Path(base['paths']['configs']) / 'n1024-r05-p15.toml'
    pinned(canonical_path, CANONICAL_CONFIG)
    canonical, runtime = load(canonical_path), load(plan['paths']['recorded_runtime_config'])
    check_config_migration(canonical, runtime)
    for k, v in dict(nc=1024, np=512, ldpc_n=10200, ldpc_k=5100, frame_ofdm_symbols=5).items():
        need(canonical['modem'].get(k) == v, 'Physical modem geometry differs: ' + k)
    need(canonical['campaign']['payload_bits'] == 3554 and canonical['campaign']['seed'] == 4, 'Physical payload configuration differs')
    audit, manifest = load(plan['paths']['recovery_audit']), load(plan['paths']['recovery_manifest'])
    need(audit['status'] == 'passed' and audit['recovered_cases'] == 715 and audit['independent_overlap_cases_verified'] == 2272 and
         audit['original_receipts_and_markers_verified'] == 2987 and audit['recovered_reference_sha256'] == RECOVERED_SHA,
         'Recovery audit does not authenticate the original 715 identities')
    need(all(audit['exact_five_hash_overlap_counts'][k] == 2272 for k in audit['exact_five_hash_overlap_counts']) and
         len(audit['exact_five_hash_overlap_counts']) == 5, 'Recovery overlap comparison differs')
    need(manifest['files']['recovered-reference.toml']['sha256'] == RECOVERED_SHA, 'Recovery manifest/reference binding differs')
    canary = load(plan['paths']['canary_report'])
    expected = dict(status='passed', N=1024, rate='1/2', hydrophone=2, production_receiver_solves=0,
                    physical_arrays_persisted=0, decoder_called=False, canary_cases=6, old_canonical_cases_exact=4,
                    recovered_original_daria_cases_exact=2, all_five_physical_hashes_exact=True,
                    all_compared_fields_exact=True, bounded_hydrophone_replacements=2, inverse_adapter_restores_original_bytes=True,
                    original_producer_sha256=ORIGINAL_SHA, original_plan_sha256=ORIGINAL_PLAN_SHA,
                    old_h2_reference_sha256=H2_SHA, recovered_reference_sha256=RECOVERED_SHA)
    need(all(canary.get(k) == v for k, v in expected.items()), 'H2 input canary has not passed the exact required gate')
    return base, old


def validate(root, plan_path, plan_sha, completion_sha):
    plan_path = pinned(plan_path, plan_sha)
    plan = load(plan_path)
    base, old = check_evidence(plan)
    pinned(plan['paths']['validator'], sha(Path(__file__)))
    producer = pinned(Path(__file__).with_name('h2_produce_inputs.jl'), plan['producer_sha256'])
    root = Path(root)
    need(root.is_dir() and not root.is_symlink() and not (root / 'failure.toml').exists(), 'Fresh complete H2 bundle required')
    root = root.resolve()
    completion = load(pinned(root / 'completion.toml', completion_sha))
    need(completion['status'] == 'complete' and completion['production_receiver_solves'] == 0 and completion['existing_receiver_cases_rerun'] == 0,
         'Input reconstruction incomplete or receiver-derived')
    need(completion['plan_sha256'] == plan_sha, 'Completion/plan binding differs')
    for name, key in [('reference.toml', 'reference_sha256'), ('source-provenance.toml', 'provenance_sha256'),
                      ('overlap-audit.toml', 'overlap_audit_sha256'), ('recovered-match-audit.toml', 'recovered_match_audit_sha256'),
                      ('generation-registration.toml', 'generation_registration_sha256')]:
        pinned(root / name, completion[key])
    registration = load(root / 'generation-registration.toml')
    need(registration['status'] == 'registered_before_reconstruction' and registration['plan_sha256'] == plan_sha and
         registration['producer_sha256'] == plan['producer_sha256'] and registration['production_receiver_solves'] == 0 and
         registration['recovered_existing_cases'] == 715 and registration['newly_registered_cases'] == 37 and
         registration['all_cases_new'] is False, 'Before-generation registration differs')
    ref, provenance = load(root / 'reference.toml'), load(root / 'source-provenance.toml')
    ids = population()
    meta = ref['metadata']
    need(completion['metadata'] == meta and meta['case_ids'] == ids and
         set(completion['cases']) == set(ref['cases']) == set(ids), 'H2 bundle coverage differs')
    expected_meta = dict(N=1024, rate='1/2', hydrophone=2, case_start=8273, case_end=9024, case_count=752,
                         recovered_existing_cases=715, newly_registered_cases=37, all_cases_new=False,
                         code_n=10200, code_k=5100, payload_bits=3554, production_receiver_solves=0,
                         historical_equivalence_claimed_for_new37=False)
    need(all(meta.get(k) == v for k, v in expected_meta.items()), '715 recovered / 37 new distinction changed')
    need(provenance['plan_sha256'] == plan_sha and provenance['producer_sha256'] == sha(producer) and
         provenance['production_receiver_solves'] == 0 and provenance['all_cases_new'] is False and
         provenance['recovered_existing_cases'] == 715 and provenance['newly_registered_cases'] == 37 and
         provenance['bounded_text_replacements'] == 2 and provenance['inverse_restores_original_bytes'] is True,
         'Physical producer provenance scope differs')
    need(provenance['adapted_original_source_sha256'] == original_adapter(regular(plan['paths']['original_h3_producer']).read_bytes()),
         'Adapted physical source digest differs')
    need(provenance['canonical_configuration_sha256'] == CANONICAL_CONFIG and provenance['recorded_runtime_configuration_sha256'] == RUNTIME_CONFIG and
         provenance['configuration_bytes_claimed_identical'] is False, 'Distinct configuration byte identities were conflated')
    need(all(provenance[k] == old[k] for k in ('source_files', 'git_roots', 'runtime')), 'Original physical source/runtime closure differs')
    need(provenance['julia_version'] == '1.12.6' and provenance['endianness'] == 'little' and
         all(provenance[k] == 1 for k in ('julia_threads', 'blas_threads', 'fftw_threads')), 'Physical runtime/thread provenance differs')
    for name in DEPENDENCIES:
        need(provenance['dependencies'][name] == dict(path=plan['paths'][name], sha256=plan['pins'][name]), 'Physical dependency binding differs')
    oldh2, h1, recovered = (load(plan['paths'][n]) for n in ('h2_reference', 'h1_reference', 'recovered_reference'))
    need(len(oldh2['cases']) == 8272 and len(h1['cases']) == 9024 and set(recovered['cases']) == set(ids[:715]), 'Independent reference coverage differs')
    overlap = load(root / 'overlap-audit.toml')
    need(overlap['status'] == 'passed' and overlap['production_receiver_solves'] == 0 and overlap['hydrophone'] == 2 and
         overlap['h2_reference_sha256'] == H2_SHA and set(overlap['cases']) == set(overlaps()), 'H2 overlap gate differs')
    for case in overlaps():
        compare(overlap['cases'][case], oldh2['cases'][case])
    recovered_audit = load(root / 'recovered-match-audit.toml')
    need(recovered_audit['status'] == 'passed' and recovered_audit['recovered_cases_exact'] == 715 and
         recovered_audit['recovered_reference_sha256'] == RECOVERED_SHA and set(recovered_audit['cases']) == set(ids[:715]) and
         recovered_audit['production_receiver_solves'] == 0 and recovered_audit['configuration_bytes_claimed_identical'] is False and
         recovered_audit['canonical_configuration_sha256'] == CANONICAL_CONFIG and
         recovered_audit['recorded_runtime_configuration_sha256'] == RUNTIME_CONFIG, 'Complete recovered-identity gate differs')
    spec = importlib.util.spec_from_file_location('unchanged_independent_physical_invariants', plan['paths']['original_h3_validator'])
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    need({p.name for p in (root / 'cases').iterdir()} == {case + '.toml' for case in ids}, 'Extra/missing H2 receipt or partial file')
    reader, baseline = m.ObjectReader(root), {}
    for offset, case in enumerate(ids):
        index = offset + 1
        record = load(pinned(root / 'cases' / (case + '.toml'), completion['cases'][case]))
        snr, frame = 2 * (offset // 47), 1 + offset % 47
        expected = dict(case_id=case, population_case_index=8272 + index, N=1024, rate='1/2', hydrophone=2,
                        capture=4, pilot='p15', snr_db=snr, frame=frame, sample_rate_hz=9600.0, no_receiver_solve=True,
                        input_origin=origin(index), newly_registered_case=index > 715, recovered_preexisting_identity=index <= 715)
        need(all(record.get(k) == v for k, v in expected.items()), 'H2 case coordinates/provenance differ: ' + case)
        identity = record['canonical_identity']
        fixed = dict(configuration='n1024-r05-p15', configuration_sha256=CANONICAL_CONFIG, graph_sha256=GRAPH,
                     capture_sha256=CAPTURE, payload_bits=3554, payload_seed=400004 + frame, noise_seed=10402004 + frame)
        need(all(identity.get(k) == v for k, v in fixed.items()), 'H2 case seed/configuration/graph differs: ' + case)
        prior_zero = recovered['cases'][f'p15-snr00-red4-h2-f{frame:02d}']
        need(identity['snapshot'] == prior_zero['snapshot'], 'H2 snapshot changed across SNR or from recorded frame schedule')
        need(ref['cases'][case] == dict(identity, input_origin=origin(index), newly_registered_case=index > 715,
                                      recovered_preexisting_identity=index <= 715), 'H2 case/reference binding differs')
        if index <= 715:
            prior = recovered['cases'][case]
            compare(identity, prior, recovered=True)
            need(record['original_receipt_sha256'] == prior['original_receipt_sha256'] and record['original_marker_sha256'] == prior['original_marker_sha256'] and
                 record['recorded_runtime_configuration_sha256'] == RUNTIME_CONFIG, 'Original H2 evidence chain differs')
            need(recovered_audit['cases'][case] == dict(five_hashes_snapshot_seeds_configuration_name_exact=True,
                 original_receipt_sha256=prior['original_receipt_sha256'], original_marker_sha256=prior['original_marker_sha256'],
                 recorded_runtime_configuration_sha256=RUNTIME_CONFIG), 'Recovered comparison proof differs')
        else:
            need(not any(k in record for k in ('original_receipt_sha256', 'original_marker_sha256', 'recorded_runtime_configuration_sha256')),
                 'A newly registered case incorrectly claims a pre-existing receipt identity')
        h1row = h1['cases'][case.replace('-h2-', '-h1-')]
        need(all(identity[k] == h1row[k] for k in ('payload_sha256', 'transmitted_sha256', 'payload_seed', 'payload_bits', 'configuration_sha256')),
             'Independent H1 transmitter identity differs: ' + case)
        need(set(record['arrays']) == set(FIVE), 'Missing/extra H2 physical array')
        arrays = {}
        for name in FIVE:
            need(record['arrays'][name]['sha256'] == identity[name + '_sha256'], 'H2 array/identity digest differs')
            arrays[name] = reader.read(record['arrays'][name], payload=name == 'payload')
        need(len(arrays['transmitted']) == 2 * 9600, 'Transmitted N1024 geometry differs')
        m.check_construction(arrays, record, baseline, case)
    need(len(baseline) == 47, 'Missing shared-noise frame baseline')
    expected_files = {'completion.toml', 'reference.toml', 'source-provenance.toml', 'generation-registration.toml',
                      'overlap-audit.toml', 'recovered-match-audit.toml'}
    expected_files |= {'cases/' + case + '.toml' for case in ids}
    expected_files |= {'objects/' + digest + '.bin' for digest in reader.verified}
    actual_files = set()
    for path in root.rglob('*'):
        need(not path.is_symlink(), 'Symlink in completed H2 input bundle')
        if path.is_file():
            actual_files.add(path.relative_to(root).as_posix())
    need(actual_files == expected_files, 'Extra or missing H2 object, metadata, or incomplete temporary file')
    pinned(plan_path, plan_sha)
    pinned(root / 'completion.toml', completion_sha)
    return dict(status='passed', N=1024, rate='1/2', hydrophone=2, cases=752,
                recovered_preexisting_cases_exact=715, newly_registered_cases=37, all_cases_new=False,
                production_receiver_solves=0, existing_receiver_cases_rerun=0,
                all_case_metadata_and_object_hashes_verified=True, received_addition_exact=True,
                h1_transmitter_identities_verified=47, old_h2_overlap_cases_verified=8,
                recovered_h2_reference_sha256=RECOVERED_SHA, historical_equivalence_claimed_for_new37=False,
                canonical_configuration_sha256=CANONICAL_CONFIG, recorded_runtime_configuration_sha256=RUNTIME_CONFIG,
                configuration_bytes_claimed_identical=False, plan_sha256=plan_sha, completion_sha256=completion_sha,
                validator_sha256=sha(Path(__file__)), unique_objects_verified=len(reader.verified),
                floating_point_invariant_tolerance=m.EPSILON_ALLOWANCE, hash_identity_tolerance=0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, required=True)
    parser.add_argument('--plan', type=Path, required=True)
    parser.add_argument('--plan-sha256', required=True)
    parser.add_argument('--completion-sha256', required=True)
    args = parser.parse_args()
    print(json.dumps(validate(args.root, args.plan, args.plan_sha256, args.completion_sha256), sort_keys=True, indent=2))


if __name__ == '__main__':
    main()
