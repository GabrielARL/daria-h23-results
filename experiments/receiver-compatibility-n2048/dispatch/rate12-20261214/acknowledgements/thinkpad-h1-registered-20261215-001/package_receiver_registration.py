#!/usr/bin/env python3.11
"""Package registered H1 receiver metadata before any real-case preflight.

This is a read-only registration audit followed by a fresh metadata export.
It never runs a numerical worker, modifies a registration or publishes Git.
"""
import argparse
import gzip
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import re
import shutil
import tarfile
import tomllib

ROOT = Path(__file__).resolve().parent
CONTROLLER_SHA = '4b85795409df5e05d8efd05ef0efdcebf25f07e9f6ddc934320f07299ed96865'
RAW_SUFFIXES = {'.jls', '.bin', '.mat', '.xz', '.npy', '.npz', '.h5', '.hdf5', '.wav'}
IMPLEMENTATION = (
    'linux_controller.py', 'test_linux_controller.py', 'run_receiver.jl',
    'finalize_receiver_config.py', 'test_finalize_receiver_config.py',
    'finalize_receiver_config_v2.py', 'test_finalize_receiver_config_v2.py',
    'review_input_acceptance.py', 'test_review_input_acceptance.py',
    'run_prerequisites.py', 'package_receiver_registration.py', 'test_package_receiver_registration.py',
)
ROOT_METADATA = (
    'RECEIVER_OPERATIONS.md', 'source-adapter-proof.json', 'receiver-config.json',
    'receiver-config.template.json', 'source-publication.template.json',
    'prerequisite-recipe.json', 'receiver-source-closure.json',
    'input-failure.json', 'input-acceptance-reviewed.json', 'transmitter-crosscheck-reviewed.json',
    'cross-platform-source-audit-complete.json', 'audit_cross_platform_inputs.py',
    'independent_input_metadata_review.py', 'independent-input-metadata-review.json',
)
PREREQUISITE_FILES = (
    'registration.json', 'terminal.json', 'status.json', 'daria/receipt.toml', 'geometry-iris.toml',
    'daria-all-pilots.launch.json', 'daria-all-pilots.stdout.log', 'daria-all-pilots.stderr.log',
    'daria-all-pilots.rss.txt', 'daria-all-pilots.process.json',
    'geometry-iris-all-pilots.launch.json', 'geometry-iris-all-pilots.stdout.log',
    'geometry-iris-all-pilots.stderr.log', 'geometry-iris-all-pilots.rss.txt',
    'geometry-iris-all-pilots.process.json',
)


def need(value, reason):
    if not value:
        raise ValueError(reason)


def regular(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), 'Missing or unsafe evidence: ' + str(path))
    return path


def sha(path):
    with regular(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read_json(path):
    return json.loads(regular(path).read_text())


def write_json(path, value):
    with Path(path).open('x') as stream:
        json.dump(value, stream, sort_keys=True, indent=2)
        stream.write('\n')


def module(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


def safe_source_path(path):
    path = Path(path)
    need(path.suffix.lower() not in RAW_SUFFIXES and 'objects' not in path.parts,
         'Physical array or numerical-state source is not publishable: ' + str(path))


def snapshot_inventory(control, run):
    records = run['files']
    need(len({r['path'] for r in records}) == len(records), 'Duplicate registered source paths')
    expected = set()
    for row in records:
        safe_source_path(row['path'])
        digest = row['sha256']
        need(re.fullmatch('[a-f0-9]{64}', digest), 'Malformed registered SHA-256')
        need(sha(row['path']) == digest, 'Registered original bytes changed')
        need(sha(control / 'source_snapshot' / digest) == digest, 'Registered snapshot bytes changed')
        expected.add(digest)
    actual = list((control / 'source_snapshot').iterdir())
    need(all(p.is_file() and not p.is_symlink() and re.fullmatch('[a-f0-9]{64}', p.name) for p in actual),
         'Unexpected source snapshot member')
    need({p.name for p in actual} == expected, 'Snapshot inventory is not exactly run.files')
    return sorted(expected)


def archive_snapshots(control, target, digests):
    with Path(target).open('xb') as raw:
        with gzip.GzipFile(filename='', mode='wb', fileobj=raw, compresslevel=6, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode='w|', format=tarfile.PAX_FORMAT) as archive:
                for digest in digests:
                    data = regular(control / 'source_snapshot' / digest).read_bytes()
                    need(hashlib.sha256(data).hexdigest() == digest, 'Snapshot changed during archiving')
                    member = tarfile.TarInfo('source_snapshot/' + digest)
                    member.size = len(data)
                    member.mode = 0o644
                    member.mtime = member.uid = member.gid = 0
                    member.uname = member.gname = ''
                    archive.addfile(member, io.BytesIO(data))
    seen = []
    with tarfile.open(target, 'r:gz') as archive:
        for member in archive:
            need(member.isfile() and re.fullmatch(r'source_snapshot/[a-f0-9]{64}', member.name),
                 'Unsafe source archive member')
            digest = member.name.rsplit('/', 1)[1]
            data = archive.extractfile(member).read()
            need(hashlib.sha256(data).hexdigest() == digest, 'Archived source hash differs')
            seen.append(digest)
    need(seen == digests, 'Archived source inventory differs')
    return dict(sha256=sha(target), bytes=target.stat().st_size, members=len(seen),
                independent_readback_passed=True, content='exact unique control/source_snapshot blobs from run.files')


def input_package_inventory(source):
    manifest = read_json(source / 'manifest.json')
    verified = read_json(source / 'package-verification.json')
    need(manifest['status'] == 'verified_reviewed_input_metadata_export' and manifest['input_cases'] == 9024 and
         manifest['production_receiver_solves'] == 0 and manifest['raw_arrays_included'] is False and
         manifest['original_failure_preserved'] is True and manifest['original_successful_guard_terminal_created'] is False,
         'Wrong reviewed input metadata package')
    need(verified['status'] == 'passed' and verified['manifest_sha256'] == sha(source / 'manifest.json') and
         verified['toml_receipt_archive_members'] == 9024 and verified['raw_arrays_or_captures_exported'] == 0,
         'Reviewed input package independent verification differs')
    names = set(manifest['files']) | {'manifest.json', 'package-verification.json'}
    actual = {str(p.relative_to(source)) for p in source.rglob('*') if p.is_file()}
    need(actual == names and len(names) == 39, 'Reviewed input metadata package inventory differs')
    for name, record in manifest['files'].items():
        need(not Path(name).is_absolute() and '..' not in Path(name).parts, 'Unsafe input metadata path')
        need(sha(source / name) == record['sha256'] and (source / name).stat().st_size == record['bytes'],
             'Reviewed input metadata package changed')
    return sorted(names), manifest, verified


def admit(root, config_sha):
    controller = root / 'linux_controller.py'
    need(sha(controller) == CONTROLLER_SHA, 'Frozen read-only controller changed')
    m = module(controller, 'unchanged_receiver_registration_audit')
    config = m.load_config(root / 'receiver-config.json', config_sha)
    files = m.check(config)
    run_path, run_sha, run = m.registration(config)
    control = Path(config['control_root'])
    rec = read_json(control / 'registration.json')
    need(rec['status'] == 'registered' and rec['campaign_launched'] is False and
         rec['production_preflight_passed'] is False and rec['files'] == len(files), 'Registration stage differs')
    need({r['path']: r['sha256'] for r in run['files']} == files, 'Run registration differs from exact source closure')
    need(not Path(config['output_root']).exists(), 'Real receiver output already exists; registration-only export refused')
    need(not (control / 'source-publication.json').exists(), 'Use this package before source-publication proof creation')
    prereq = read_json(root / 'prerequisites/terminal.json')
    need(prereq['status'] == 'passed' and prereq['production_receiver_solves'] == 0 and
         prereq['production_preflight_passed'] is False and prereq['receipts'] == config['prerequisite_receipts'],
         'Synthetic prerequisites are incomplete or foreign')
    for label in ('daria-all-pilots', 'geometry-iris-all-pilots'):
        process = read_json(root / 'prerequisites' / (label + '.process.json'))
        need(process['returncode'] == 0 and process['rss_limit_stop'] is False, 'Synthetic subprocess did not pass')
    reviewer = module(root / 'review_input_acceptance.py', 'unchanged_reviewed_input_proof_audit')
    proof_pins = reviewer.verify_reviewed(root, config['input_pins'])
    need(config['input_guard_proofs'] == proof_pins, 'Reviewed input proofs differ from final configuration')
    adapter = read_json(root / 'source-adapter-proof.json')
    need(adapter['status'] == 'passed' and adapter['bounded_text_replacements'] == 3 and
         adapter['inverse_transform_restores_original_bytes'] is True and
         adapter['scientific_math_and_scoring_operations_unchanged'] is True and
         adapter['nested_include_and_failure_restoration_test_passed'] is True and
         adapter['wrapper_sha256'] == config['wrapper_sha256'], 'Bounded adapter proof differs')
    digests = snapshot_inventory(control, run)
    return config, run_path, run_sha, run, digests


def package(root, output, config_sha, input_metadata):
    config, run_path, run_sha, run, digests = admit(root, config_sha)
    input_names, input_manifest, input_verification = input_package_inventory(input_metadata)
    need(input_manifest['input_pins'] == config['input_pins'] and
         input_manifest['reviewed_input_acceptance'] == config['input_guard_proofs'],
         'Nested reviewed input metadata is not the registered input experiment')
    review = read_json(root / 'independent-input-metadata-review.json')
    need(review['status'] == 'passed' and review['toml_receipts_checked'] == 9024 and
         review['receiver_solves'] == 0 and review['raw_arrays_read_or_exported'] == 0 and
         review['package_files'] == len(input_names) and review['package_manifest_sha256'] == sha(input_metadata / 'manifest.json') and
         review['complete_source_audit_sha256'] == sha(root / 'cross-platform-source-audit-complete.json') and
         review['review_script_sha256'] == sha(root / 'independent_input_metadata_review.py'),
         'Independent metadata review does not bind this package/source audit/script')
    need(not output.exists() and output.is_relative_to(root), 'Use a fresh registration package inside this run')
    need(shutil.disk_usage(root).free > 10 * 1024**3 + 256 * 1024**2, 'Registration export endangers disk reserve')
    output.mkdir()
    files = {}

    def copy(source, relative):
        source = regular(source)
        safe_source_path(source)
        target = output / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        digest = sha(source)
        need(sha(target) == digest, 'Metadata copy differs')
        files[relative] = dict(sha256=digest, bytes=target.stat().st_size, source=str(source))

    for name in input_names:
        copy(input_metadata / name, 'inputs/' + name)
    for name in IMPLEMENTATION + ROOT_METADATA:
        copy(root / name, name)
    for name in ('input-live-verified.json', 'prerequisites-live-verified.json', 'verify_live.py'):
        if (root / name).exists():
            copy(root / name, 'independent-evidence/' + name)
    for name in PREREQUISITE_FILES:
        copy(root / 'prerequisites' / name, 'prerequisites/' + name)
    for name in ('run.toml', 'registration.json'):
        copy(Path(config['control_root']) / name, 'control/' + name)
    archive = output / 'control/source-snapshot.tar.gz'
    files['control/source-snapshot.tar.gz'] = archive_snapshots(Path(config['control_root']), archive, digests)
    map_path = output / 'control/source-map.json'
    write_json(map_path, dict(run_sha256=run_sha, files=run['files'], unique_snapshot_blobs=len(digests),
                             raw_arrays_or_states_included=False))
    files['control/source-map.json'] = dict(sha256=sha(map_path), bytes=map_path.stat().st_size)
    readme = output / 'README.md'
    with readme.open('x') as stream:
        stream.write('# N=2048, rate-1/2, H1 DARIA registration\n\n'
                     'Status at this publication: registered; real-case preflight and production have not started. '
                     'The unchanged published synthetic DARIA and IRIS/geometry checks passed. '
                     'IRIS is queued, not automatically launched.\n\n'
                     'Current input-to-registration flow: the original pinned producer generated the H1 inputs, '
                     'and its independent verifier passed all 9,024 cases. The initial input service then failed only '
                     'the additional cross-host transmitted-hash equality gate; the original failure is preserved and '
                     'no arrays were rerun. `review_input_acceptance.py` produced the separately reviewed acceptance; '
                     '`finalize_receiver_config_v2.py --register` bound its proofs into the final configuration and registered '
                     'the receiver after the synthetic checks passed. The original `finalize_receiver_config.py` and '
                     '`RECEIVER_OPERATIONS.md` are preserved historical records of the earlier stronger cross-host gate, '
                     'not the current acceptance instructions.\n\n'
                     'All six logical fields agree for all 9,024 H1/H2 comparisons. '
                     f"Transmitted waveform SHA-256 matches: {input_manifest['cross_host_transmitted_hash_equal_cases']}/9,024; "
                     'the difference cause is unverified and cross-host waveform equivalence is not claimed. '
                     'Both H1 receivers must use the same exact pinned H1 arrays.\n\n'
                     'The Linux/H1 wrapper makes exactly three bounded source-text changes: disk-space admission, '
                     'H1 input-pin admission and two prospective-input metadata fields. It additionally scopes and restores '
                     'the frozen worker SOURCE_PATH so nested includes resolve correctly. The reversible adapter proof '
                     'and regression tests preserve the published scientific math and scoring operations.\n\n'
                     'This metadata package contains no physical input arrays, capture recordings, synthetic solver states, '
                     'or real-case receiver results. Synthetic receipt state hashes remain as evidence; the states stay local. '
                     'Content-addressed source snapshots may include immutable source build helpers.\n\n'
                     'The active source-publication proof is deliberately absent: it is created only after this registration '
                     'is pushed and the remote commit is verified. It binds the four published run/config/wrapper/controller paths. '
                     'Only then can the separately authorized two-case real-input preflight run, followed by explicit production. '
                     'This registration makes no BER, timing-performance or plot/result claim.\n')
    files['README.md'] = dict(sha256=sha(readme), bytes=readme.stat().st_size)
    manifest = dict(schema_version=1, status='registered_not_preflight_or_production_started', N=2048, rate='1/2',
                    hydrophone=1, receiver='daria', source_commit=config['source_commit'], run_sha256=run_sha,
                    config_sha256=config_sha, input_cases=9024, production_receiver_solves=0,
                    synthetic_prerequisites_passed=True, production_preflight_passed=False, campaign_launched=False,
                    iris_queued_only=True, original_extra_tx_gate_failure_preserved=True,
                    reviewed_input_package_manifest_sha256=sha(input_metadata / 'manifest.json'),
                    reviewed_input_package_verification_sha256=sha(input_metadata / 'package-verification.json'),
                    source_files=len(run['files']), unique_source_snapshot_blobs=len(digests),
                    raw_arrays_or_numerical_states_included=False, source_publication_proof_included=False,
                    files=files, total_export_bytes=sum(v['bytes'] for v in files.values()))
    write_json(output / 'manifest.json', manifest)
    expected = set(files) | {'manifest.json'}
    need({str(p.relative_to(output)) for p in output.rglob('*') if p.is_file()} == expected, 'Unexpected registration package member')
    for name, row in files.items():
        need(sha(output / name) == row['sha256'] and (output / name).stat().st_size == row['bytes'], 'Registration inventory/hash differs')
    write_json(output / 'package-verification.json', dict(status='passed', files_checked=len(files),
               manifest_sha256=sha(output / 'manifest.json'), exact_input_metadata_files=len(input_names),
               original_input_metadata_unchanged=True, snapshot_archive_readback_passed=True,
               snapshot_members=len(digests), source_paths_checked=len(run['files']), production_receiver_solves=0,
               receiver_results_included=False, raw_arrays_or_numerical_states_included=False))
    return dict(status='passed', output=str(output), files=len(files) + 2, bytes=manifest['total_export_bytes'],
                registered_source_paths=len(run['files']), unique_source_snapshot_blobs=len(digests),
                production_receiver_solves=0, manifest_sha256=sha(output / 'manifest.json'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--output', type=Path, default=ROOT / 'registration-publication-001')
    parser.add_argument('--input-metadata', type=Path, default=ROOT / 'input-metadata-publication-reviewed-001')
    parser.add_argument('--config-sha256', required=True)
    args = parser.parse_args()
    print(json.dumps(package(args.root.resolve(), args.output.resolve(), args.config_sha256,
                             args.input_metadata.resolve()), sort_keys=True))


if __name__ == '__main__':
    main()
