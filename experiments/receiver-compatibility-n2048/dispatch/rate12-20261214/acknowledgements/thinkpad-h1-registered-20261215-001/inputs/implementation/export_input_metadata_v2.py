#!/usr/bin/env python3.11
"""Export the separately reviewed H1 input metadata and preserve the failed gate.

Reuse the original reviewed TOML-only case archiver and gzip readback helpers.
No array objects, capture recordings, numerical states or receiver results are
exported; the absent original successful input terminal is never synthesized.
"""
import argparse
import importlib.util
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
ORIGINAL_EXPORTER_SHA = '1b395df86e3733f5d72457a7b51eddfd81de3bcb38edaa52eb7285a78e3b22d1'


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def export(root, output):
    old = load(root / 'export_input_metadata.py', 'unchanged_metadata_archive_helpers')
    old.need(old.sha(root / 'export_input_metadata.py') == ORIGINAL_EXPORTER_SHA, 'Original reviewed archiver changed')
    reviewer = load(root / 'review_input_acceptance.py', 'reviewed_metadata_admission')
    pins = old.read_json(root / 'inputs/pins.json')
    proof_pins = reviewer.verify_reviewed(root, pins)
    reviewer.original_failure(root)
    reviewer.frozen_sources(root)
    pins_again, done, reference, verification = reviewer.finished_inputs(root)
    old.need(pins_again == pins, 'Input pins changed during metadata export admission')
    reviewed = old.read_json(root / 'input-acceptance-reviewed.json')
    cross = old.read_json(root / 'transmitter-crosscheck-reviewed.json')
    ids = old.population()
    inputs = root / 'inputs'
    old.need(not output.exists() and output.is_relative_to(root), 'Use a fresh metadata destination inside this run')
    old.need(shutil.disk_usage(root).free > 10 * 1024**3 + 256 * 1024**2, 'Metadata export endangers disk reserve')
    output.mkdir()
    files = {}

    def copy(source, relative):
        source = old.regular(source)
        old.need(source.suffix not in ('.bin', '.mat', '.so', '.jls', '.xz'), 'Raw array, state or library export forbidden')
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        old.need(old.sha(source) == old.sha(target), 'Copied metadata bytes differ')
        files[relative] = dict(sha256=old.sha(target), bytes=target.stat().st_size, source=str(source))

    for name in ('prepare_runtime.py', 'input_compat.py', 'input_guard.py', 'test_input_preparation.py',
                 'export_input_metadata.py', 'export_input_metadata_v2.py', 'test_export_input_metadata_v2.py', 'review_input_acceptance.py',
                 'test_review_input_acceptance.py', 'finalize_receiver_config_v2.py', 'test_finalize_receiver_config_v2.py'):
        copy(root / name, 'implementation/' + name)
    for name in ('input-config.json', 'runtime-preparation.json', 'input-runtime-libraries.json',
                 'receiver-source-closure.json', 'input-launch.json', 'input-failure.json',
                 'input-acceptance-reviewed.json', 'transmitter-crosscheck-reviewed.json', 'input-time.txt'):
        copy(root / name, name)
    for name in ('cross-platform-source-audit.json', 'audit_cross_platform_inputs.py',
                 'input-live-verified.json', 'verify_live.py', 'input-wrapper.log'):
        if (root / name).is_file():
            copy(root / name, 'historical-evidence/' + name)
    for name in ('provenance.json', 'verification.json', 'pins.json'):
        copy(inputs / name, name)
    frozen = root / 'frozen-source/experiments/receiver-compatibility-n2048'
    for name in ('inputs/export_inputs.jl', 'inputs/bundle.py', 'fixtures.jl'):
        copy(frozen / name, 'frozen-producer/' + name)
    for pilot in ('p025', 'p05', 'p15'):
        name = 'n2048-r05-' + pilot + '.toml'
        copy(frozen / 'configs' / name, 'frozen-producer/configs/' + name)
    files['completion.toml.gz'] = old.gzip_exact(inputs / 'completion.toml', output / 'completion.toml.gz')
    files['reference.toml.gz'] = old.gzip_exact(inputs / 'reference.toml', output / 'reference.toml.gz')
    files['case-metadata.tar.gz'] = old.archive_cases(inputs, output / 'case-metadata.tar.gz', done, reference, ids)
    manifest = dict(schema_version=2, status='verified_reviewed_input_metadata_export', N=2048, rate='1/2', hydrophone=1,
                    input_cases=9024, production_receiver_solves=0, source_commit=reviewer.COMMIT,
                    classification='New receiver-independent H1 physical inputs; exact per-H1 sharing between receivers',
                    original_input_guard_status='failed_additional_cross_host_transmitted_hash_equality_gate',
                    original_failure_preserved=True, original_failure_error=reviewer.EXPECTED_ERROR,
                    original_successful_guard_terminal_created=False, original_producer_and_independent_verifier_passed=True,
                    reviewed_input_acceptance=proof_pins, input_pins=pins, all_six_logical_fields_exact=True,
                    cross_host_transmitted_hash_equal_cases=cross['transmitted_hash_equal_cases'],
                    cross_host_transmitted_hash_different_cases=cross['transmitted_hash_different_cases'],
                    cross_host_waveform_equivalence_claimed=False, transmitted_difference_cause='not_established',
                    historical_reference_equivalence_claimed=False, receiver_results_included=False,
                    raw_arrays_included=False, raw_capture_recordings_included=False,
                    full_physical_input_bundle_local_only=str(inputs), files=files,
                    total_export_bytes=sum(value['bytes'] for value in files.values()))
    old.write_json(output / 'manifest.json', manifest)
    actual = {str(p.relative_to(output)) for p in output.rglob('*') if p.is_file()}
    old.need(actual == set(files) | {'manifest.json'}, 'Unexpected reviewed metadata package member')
    for name, record in files.items():
        old.need(old.sha(output / name) == record['sha256'], 'Metadata package inventory/hash differs')
    old.write_json(output / 'package-verification.json', dict(status='passed', schema_version=2, N=2048, rate='1/2',
        hydrophone=1, input_cases=9024, production_receiver_solves=0, manifest_sha256=old.sha(output / 'manifest.json'),
        files_checked=len(files), toml_receipt_archive_members=9024, all_metadata_hashes_verified=True,
        raw_arrays_or_captures_exported=0, original_failure_preserved=True, reviewed_acceptance_included=True,
        receiver_results_included=False))
    return dict(status='passed', files=len(files) + 2, metadata_cases=9024, receiver_solves=0, arrays_exported=0,
                original_failure_preserved=True, manifest_sha256=old.sha(output / 'manifest.json'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(export(args.root.resolve(), args.output.resolve()), sort_keys=True))


if __name__ == '__main__':
    main()
