"""Prepare delivery metadata only after generation, verification and packaging pass."""
from pathlib import Path
import hashlib
import json
import tomllib
import datetime
import package_canonical_tail as P

TOOLS = Path(__file__).resolve().parent
STEM = P.STEM
VALIDATION = TOOLS / (STEM + '-validation.json')
REGISTRATION = TOOLS / 'tail-input-registration.json'
RELEASE_TAG = P.PREFIX


def main():
    request = P.verify_request()
    done = tomllib.loads((P.BUNDLE / 'completion.toml').read_text())
    provenance = tomllib.loads((P.BUNDLE / 'source-provenance.toml').read_text())
    packaged = json.loads(Path(str(P.ARCHIVE) + '.manifest.json').read_text())
    P.require(packaged['status'] == 'complete' and packaged['inventory']['case_count'] == 2272
              and packaged['inventory']['canonical_case_start'] == 6001
              and packaged['inventory']['canonical_case_end'] == 8272,
              'Packaging not complete for this exact range')
    # Export the actual gate receipt retained by the packager. The packager
    # invoked the pinned offline verifier and subsequently rehashed every
    # archive member. This is receipt extraction, not a second verification.
    if not VALIDATION.exists():
        extracted = dict(packaged['inventory']['original_consumer_gate'])
        extracted['receipt_source'] = 'packager_invoked_offline_verifier_then_full_archive_readback'
        extracted['package_manifest_sha256'] = P.sha(Path(str(P.ARCHIVE) + '.manifest.json'))
        P.write_receipt(VALIDATION, extracted)
    validation = json.loads(VALIDATION.read_text())
    packaged_gate = packaged['inventory']['original_consumer_gate']
    P.require(validation['package_manifest_sha256']
                  == P.sha(Path(str(P.ARCHIVE) + '.manifest.json'))
              and all(validation.get(key) == value for key, value in packaged_gate.items()),
              'Validation receipt differs from the current package verifier receipt')
    P.require(validation['status'] == 'passed' and validation['case_count'] == 2272
              and validation['unique_objects_checked'] == 5015
              and validation['five_field_identity_verified'] is True
              and validation['approximate_equivalence_accepted'] is False
              and validation['request_sha256'] == P.REQUEST_SHA,
              'Missing exact offline verification')
    completion_sha = P.sha(P.BUNDLE / 'completion.toml')
    provenance_sha = P.sha(P.BUNDLE / 'source-provenance.toml')
    P.require(validation['bundle_completion_sha256'] == completion_sha
              and validation['source_provenance_sha256'] == provenance_sha
              and done['provenance_sha256'] == provenance_sha,
              'Unbound delivery completion/provenance')
    P.require(packaged_gate['bundle_completion_sha256'] == completion_sha
              and packaged_gate['source_provenance_sha256'] == provenance_sha
              and packaged_gate['request_sha256'] == P.REQUEST_SHA
              and packaged['inventory']['reviewed_verifier_sha256'] == P.VERIFIER_SHA
              and packaged['packager_sha256'] == P.sha(Path(P.__file__))
              and packaged['archive_bytes'] == P.ARCHIVE.stat().st_size
              and packaged['inventory']['members']['helpers/HANDOFF.md']['sha256']
                  == P.sha(TOOLS / 'HANDOFF.md'),
              'Current delivery metadata differs from the verified archive')
    P.require(P.sha(P.ARCHIVE) == packaged['archive_sha256'], 'Archive bytes changed')
    P.inspect_control(provenance_sha)
    P.provenance_source_guard(provenance)
    replay_lengths = []
    for identifier in request['case_ids']:
        meta = tomllib.loads((P.BUNDLE / 'cases' / (identifier + '.toml')).read_text())
        replay_lengths.append(meta['arrays']['replayed']['elements'])
    registration = {
        'schema_version': 1,
        'created_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'status': 'verified_input_delivery_receiver_registration_required',
        'receiver': 'IRIS-BP', 'N': 1024, 'rate': '1/2', 'hydrophone': 3,
        'case_start': 6001, 'case_end': 8272, 'case_count': 2272,
        'first_case_id': request['case_ids'][0], 'last_case_id': request['case_ids'][-1],
        'unique_objects': 5015, 'object_bytes': packaged['inventory']['object_bytes'],
        'actual_replayed_elements_min': min(replay_lengths),
        'actual_replayed_elements_max': max(replay_lengths),
        'request_sha256': P.REQUEST_SHA, 'completion_sha256': completion_sha,
        'provenance_sha256': provenance_sha,
        'independent_reference_export_sha256': '70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d',
        'independent_request_check_sha256': P.sha(TOOLS / 'independent-request-verification.json'),
        'canonical_source_commit': P.SOURCE_COMMIT,
        'canonical_runner_sha256': P.RUNNER_SHA,
        'exporter_sha256': P.sha(TOOLS / 'export_canonical_tail.jl'),
        'verifier_sha256': P.VERIFIER_SHA,
        'original_verifier_sha256': P.ORIGINAL_VERIFIER_SHA,
        'validation_sha256': P.sha(VALIDATION),
        'archive_name': P.ARCHIVE.name, 'archive_sha256': packaged['archive_sha256'],
        'archive_bytes': packaged['archive_bytes'], 'archive_prefix': P.PREFIX,
        'archive_manifest_sha256': P.sha(Path(str(P.ARCHIVE) + '.manifest.json')),
        'release_tag': RELEASE_TAG,
        'download_url': 'https://github.com/GabrielARL/daria-h23-results/releases/download/' + RELEASE_TAG + '/' + P.ARCHIVE.name,
        'production_receiver_solves': 0, 'receiver_smoke_passed': False,
        'receiver_tail_launched': False, 'original_6000_bundle_modified': False,
        'raw_capture_data_included': False, 'corrected_samples_included': False,
        'baseline_receiver_source_commit': '4605e5f283b317c1ab4cb9000f0466257a290995',
        'requires_separate_immutable_loader_registration': True,
        'consumer_request_location': 'helpers/canonical-input-request.toml',
        'consumer_config_directory': 'helpers/configs',
        'consumer_bundle_location': 'inputs',
        'final_752_status': 'missing_independent_reference_not_export_failure',
        'final_752_user_instruction': 'No archive known; keep 752 pending',
        'final_752_case_start': 8273, 'final_752_case_end': 9024,
        'final_752_request_sha256': 'c00a77523a072d7d253c548df023d554a4d0d89f6884c99350e7e42960d08a87',
        'final_752_audit_sha256': P.sha(TOOLS / 'final-752-reference-audit.json'),
        'receiver_parameters_unchanged': {
            'likelihood': 'legacy', 'maximum_bp_calls': 4,
            'iterations_per_call': 8, 'native_strict_early_stopping': True,
            'initial_workers': 1, 'numerical_threads': 1,
            'minimum_disk_reserve_bytes': 10 * 1024**3,
        },
    }
    P.write_receipt(REGISTRATION, registration)
    assets = [P.ARCHIVE, Path(str(P.ARCHIVE) + '.manifest.json'), VALIDATION,
              REGISTRATION, TOOLS / 'HANDOFF.md', TOOLS / 'final-752-reference-audit.json']
    checksums = ''.join(P.sha(p) + '  ' + p.name + '\n' for p in assets)
    with (TOOLS / 'SHA256SUMS.txt').open('x') as stream:
        stream.write(checksums)
    print(json.dumps(registration, indent=2))


if __name__ == '__main__':
    main()
