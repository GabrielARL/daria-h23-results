#!/usr/bin/env python3
"""Verify/package only the approved 2,272-case H3 half-rate input tail.

The reviewed verifier digest must be supplied explicitly. --check performs the
same scientific/source gates without creating an archive. No Julia, receiver,
Git mutation, upload, lock manipulation, or raw recording is involved here.
Existing archives, partials, or receipts are never overwritten or reused.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import tomllib

BASE = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs')
STEM = 'daria-h3-r05-canonical-tail-6001-8272-20261214-001'
BUNDLE = BASE / STEM
TOOLS = BASE / (STEM + '-tools')
CONTROL = BASE / (STEM + '-control')
REQUEST = Path('/home/gabiel/Documents/GitHub/daria-h23-results-iris-r12-publish-20261213/experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests/cases-6001-8272')
CONFIGS = Path('/home/gabiel/Documents/GitHub/daria-h23-results-s2log-h3-tail-publish/experiments/receiver-compatibility-n1024/requests/h3-r05-canonical-inputs-6000-20261213-001/configs')
ARCHIVE = BASE / (STEM + '.tar.gz')
PREFIX = 'h3-r05-canonical-tail-6001-8272-20261214-001'
REQUEST_SHA = 'cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f'
ORIGINAL_VERIFIER_SHA = '02a49a88500e6766cbc4e228ea993591ee2a93d1b6b063a632cd735d8aa72dc9'
VERIFIER_SHA = '76f77f60041acdb24e7446cec951e2f7a477aad6833f2e05110142c8bcc5b389'
RUNNER_SHA = '5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611'
SOURCE_ARCHIVE_SHA = '5e120630b4bb04b99869e7083c52428be14e262d34365d029a59b4c404758fc6'
SOURCE_COMMIT = 'e3a994d5dcfdb78ba5eba14876b0e65b17f80735'
CONFIG_SHA = {
    'n1024-r05-p025.toml': '9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42',
    'n1024-r05-p05.toml': '1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3',
    'n1024-r05-p15.toml': '47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960',
}
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')
HANDOFF_HELPERS = (
    'export_canonical_tail.jl', 'verify_canonical_tail.py',
    'verify_h3_half_canonical_inputs.py', 'test_verify_tail.py',
    'package_canonical_tail.py', 'test_package_tail.py', 'HANDOFF.md',
)
GIB = 1024 ** 3
RESERVE_BYTES = 10 * GIB
CHUNK = 1024 ** 2


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def canonical_json(value):
    return (json.dumps(value, sort_keys=True, indent=2, allow_nan=False) + '\n').encode()


def regular(path):
    path = Path(path)
    require(not path.is_symlink() and path.is_file(), f'Not a regular non-symlink file: {path}')


def safe_name(name):
    require(isinstance(name, str), 'Archive member name must be text')
    path = PurePosixPath(name)
    require(bool(name) and not path.is_absolute() and '..' not in path.parts and
            '\\' not in name and ':' not in name and str(path) == name,
            f'Unsafe archive member: {name}')


def safe_directory(path):
    require(Path(path).is_dir() and not Path(path).is_symlink(), f'Unsafe/missing directory: {path}')


def add_member(members, name, path, expected=None):
    safe_name(name)
    require(name not in members, f'Duplicate archive member: {name}')
    path = Path(path)
    regular(path)
    digest = sha(path)
    require(expected is None or digest == expected, f'File changed: {path}')
    require(path.suffix.lower() not in {'.mat', '.jls', '.wav', '.flac'},
            f'Raw/receiver artifact is not allowed: {path}')
    members[name] = {'path': path, 'bytes': path.stat().st_size, 'sha256': digest}


def verify_request():
    safe_directory(REQUEST)
    require({p.name for p in REQUEST.iterdir()} == {'canonical-input-request.toml', 'configs'},
            'Unexpected request-directory entries')
    regular(REQUEST / 'canonical-input-request.toml')
    require(sha(REQUEST / 'canonical-input-request.toml') == REQUEST_SHA, 'Wrong/changed request')
    safe_directory(REQUEST / 'configs')
    require({p.name for p in (REQUEST / 'configs').iterdir()} ==
            {'n1024-r05-p05.toml', 'n1024-r05-p15.toml'}, 'Wrong request config set')
    for name, digest in CONFIG_SHA.items():
        regular(CONFIGS / name)
        require(sha(CONFIGS / name) == digest, f'Wrong canonical config: {name}')
        if name != 'n1024-r05-p025.toml':
            regular(REQUEST / 'configs' / name)
            require(sha(REQUEST / 'configs' / name) == digest, f'Changed tail request config: {name}')
    request = tomllib.loads((REQUEST / 'canonical-input-request.toml').read_text())
    ids = request['case_ids']
    require((request.get('schema_version'), request.get('ofdm_n'),
             request.get('rate_numerator'), request.get('rate_denominator'),
             request.get('hydrophone')) == (1, 1024, 1, 2, 3), 'Wrong requested science')
    require(len(ids) == len(set(ids)) == len(request['cases']) == 2272 and
            set(ids) == set(request['cases']), 'Wrong requested case population')
    require(ids[0] == 'p05-snr30-red4-h3-f32' and ids[-1] == 'p15-snr30-red3-h3-f47',
            'Wrong requested case order')
    return request


def provenance_source_guard(provenance):
    """Rehash every declared immutable source/runtime input, never MAT captures."""
    entries = provenance.get('source_files')
    require(isinstance(entries, list) and entries, 'Missing source closure')
    seen = set()
    for entry in entries:
        path = Path(entry['path'])
        require(path.is_absolute() and str(path) not in seen, 'Duplicate/relative source path')
        seen.add(str(path))
        regular(path)
        require(re.fullmatch('[0-9a-f]{64}', entry['sha256']) is not None, 'Invalid source digest')
        require(sha(path) == entry['sha256'], f'Producer source/runtime changed: {path}')
    libraries = provenance.get('runtime', {}).get('numerical_libraries')
    require(isinstance(libraries, dict) and libraries, 'Missing numerical-library closure')
    for name, info in libraries.items():
        path = Path(name)
        expected = info['sha256'] if isinstance(info, dict) else info
        require(path.is_absolute(), 'Relative numerical-library provenance')
        regular(path)
        require(sha(path) == expected, f'Producer numerical library changed: {path}')
    roots = provenance.get('git_roots')
    require(isinstance(roots, list) and roots, 'Missing producer Git roots')
    for entry in roots:
        path = Path(entry['path'])
        require(path.is_absolute(), 'Relative producer Git root')
        def git(*args):
            return subprocess.run(['/usr/bin/git', '-c', 'index.threads=1', '-C', str(path), *args],
                                  check=True, capture_output=True, text=True).stdout.strip()
        require(git('rev-parse', 'HEAD') == entry['head'], 'Producer Git HEAD changed')
        require(not git('status', '--porcelain', '--untracked-files=no'), 'Producer tracked source changed')
        require(type(entry['allow_untracked']) is bool, 'Malformed untracked policy')
        if not entry['allow_untracked']:
            require(not git('status', '--porcelain', '--untracked-files=normal'),
                    'Producer execution source acquired untracked files')


def inspect_control(provenance_sha):
    safe_directory(CONTROL)
    require({p.name for p in CONTROL.iterdir()} == {'registration.toml', 'progress.toml'},
            'Incomplete, failed, paused or foreign producer control')
    for name in ('registration.toml', 'progress.toml'):
        regular(CONTROL / name)
    registration = tomllib.loads((CONTROL / 'registration.toml').read_text())
    require(registration.get('schema_version') == 1 and registration.get('request_sha256') == REQUEST_SHA
            and registration.get('source_commit') == SOURCE_COMMIT
            and registration.get('production_receiver_solves') == 0
            and registration.get('provenance_sha256') == provenance_sha
            and registration.get('exporter_sha256') == sha(TOOLS / 'export_canonical_tail.jl')
            and registration.get('output') == str(BUNDLE)
            and registration.get('request') == str(REQUEST / 'canonical-input-request.toml')
            and registration.get('configs') == str(CONFIGS), 'Producer registration differs')
    progress = tomllib.loads((CONTROL / 'progress.toml').read_text())
    require(progress.get('status') == 'complete' and progress.get('request_sha256') == REQUEST_SHA
            and progress.get('completed_cases') == progress.get('total_cases') == 2272
            and progress.get('production_receiver_solves') == 0, 'Producer control is not complete')


def verifier_gate(expected_sha):
    require(expected_sha == VERIFIER_SHA, 'Not the reviewed tail verifier digest')
    strong = TOOLS / 'verify_canonical_tail.py'
    regular(strong)
    require(sha(strong) == expected_sha, 'Reviewed tail verifier changed')
    original = TOOLS / 'verify_h3_half_canonical_inputs.py'
    regular(original)
    require(sha(original) == ORIGINAL_VERIFIER_SHA, 'Published original verifier changed')
    spec = importlib.util.spec_from_file_location('reviewed_canonical_tail_verifier', strong)
    verifier = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(verifier)
    result = verifier.verify(REQUEST / 'canonical-input-request.toml', BUNDLE)
    require(result['status'] == 'passed' and result['case_count'] == 2272 and
            result['unique_objects_checked'] == 5015, 'Original/final consumer gate failed')
    return result


def inspect_inputs(expected_verifier_sha):
    request = verify_request()
    safe_directory(BUNDLE)
    safe_directory(TOOLS)
    safe_directory(BUNDLE / 'cases')
    safe_directory(BUNDLE / 'objects')
    base_files = {'source-provenance.toml', 'completion.toml'}
    require({p.name for p in BUNDLE.iterdir()} == base_files | {'cases', 'objects'},
            'Unexpected/incomplete producer output entries')
    gate = verifier_gate(expected_verifier_sha)
    done = tomllib.loads((BUNDLE / 'completion.toml').read_text())
    require(done.get('production_receiver_solves') == 0 and done.get('request_sha256') == REQUEST_SHA,
            'Completion is unbound or includes receiver work')
    require((done.get('ofdm_n'), done.get('code_rate'), done.get('hydrophone')) == (1024, .5, 3),
            'Wrong completion science')
    provenance = tomllib.loads((BUNDLE / 'source-provenance.toml').read_text())
    require(provenance.get('schema_version') == 1 and provenance.get('request_sha256') == REQUEST_SHA
            and provenance.get('production_receiver_solves') == 0
            and provenance.get('source_commit') == SOURCE_COMMIT
            and provenance.get('canonical_runner_sha256') == RUNNER_SHA
            and provenance.get('source_archive_sha256') == SOURCE_ARCHIVE_SHA,
            'Wrong canonical producer provenance')
    require(provenance.get('julia_version') == '1.12.6' and provenance.get('endianness') == 'little'
            and provenance.get('julia_threads') == provenance.get('blas_threads') ==
            provenance.get('fftw_threads') == 1, 'Wrong producer runtime')
    provenance_source_guard(provenance)
    provenance_sha = sha(BUNDLE / 'source-provenance.toml')
    require(done.get('provenance_sha256') == provenance_sha, 'Unbound source provenance')
    inspect_control(provenance_sha)
    members, objects = {}, {}
    ids = request['case_ids']
    require({p.name for p in (BUNDLE / 'cases').iterdir()} == {i + '.toml' for i in ids},
            'Unexpected/missing case files')
    for identifier in ids:
        path = BUNDLE / 'cases' / (identifier + '.toml')
        add_member(members, 'inputs/cases/' + path.name, path, done['cases'][identifier])
        case = tomllib.loads(path.read_text())
        require(case.get('no_receiver_solve') is True and case.get('sample_rate_hz') == 9600.0,
                'Wrong case construction')
        require(set(case['arrays']) == set(FIVE), 'Unexpected case array set')
        for stage in FIVE:
            info = case['arrays'][stage]
            elements = info['elements']
            require(type(elements) is int and elements > 0 and info['shape'] == [elements],
                    'Malformed actual array dimensions')
            if stage == 'payload':
                require(elements == request['cases'][identifier]['payload_bits'], 'Wrong payload dimension')
            elif stage == 'transmitted':
                require(elements == 9600, 'Wrong transmitted dimension')
            # Replayed/noise/received lengths are validated from actual shape,
            # byte length and canonical hashes, never from a storage estimate.
            digest = info['sha256']
            require(re.fullmatch('[0-9a-f]{64}', digest) is not None and
                    info['path'] == 'objects/' + digest + '.bin', 'Noncanonical object path')
            item = {key: info[key] for key in
                    ('bytes', 'elements', 'dtype', 'endianness', 'storage_order', 'shape')}
            if digest in objects:
                require(objects[digest] == item, 'Digest has conflicting type/shape')
            else:
                objects[digest] = item
                add_member(members, 'inputs/' + info['path'], BUNDLE / info['path'], digest)
                require(members['inputs/' + info['path']]['bytes'] == info['bytes'], 'Object byte length differs')
    require(len(objects) == 5015, 'Wrong unique object count')
    require({p.name for p in (BUNDLE / 'objects').iterdir()} == {d + '.bin' for d in objects},
            'Unexpected/missing object files')
    for name in base_files:
        add_member(members, 'inputs/' + name, BUNDLE / name)
    add_member(members, 'helpers/canonical-input-request.toml', REQUEST / 'canonical-input-request.toml', REQUEST_SHA)
    for name, digest in CONFIG_SHA.items():
        add_member(members, 'helpers/configs/' + name, CONFIGS / name, digest)
    for name in HANDOFF_HELPERS:
        expected = expected_verifier_sha if name == 'verify_canonical_tail.py' else None
        if name == 'verify_h3_half_canonical_inputs.py':
            expected = ORIGINAL_VERIFIER_SHA
        add_member(members, 'helpers/' + name, TOOLS / name, expected)
    for name in ('registration.toml', 'progress.toml'):
        add_member(members, 'helpers/control/' + name, CONTROL / name)
    public = {name: {k: v for k, v in entry.items() if k != 'path'}
              for name, entry in sorted(members.items())}
    inventory = {
        'schema_version': 1, 'request_sha256': REQUEST_SHA, 'case_count': 2272,
        'canonical_case_start': 6001, 'canonical_case_end': 8272,
        'unique_objects': len(objects), 'object_bytes': sum(v['bytes'] for v in objects.values()),
        'production_receiver_solves': 0, 'corrected_samples_included': False,
        'raw_capture_data_included': False, 'consumer_python_minimum': '3.11',
        'consumer_working_directory': PREFIX,
        'windows_verification_command': ['py', '-3.11', 'helpers/verify_canonical_tail.py',
                                         'helpers/canonical-input-request.toml', 'inputs',
                                         '--output', 'input-validation.json'],
        'producer_only_helpers': ['package_canonical_tail.py', 'export_canonical_tail.jl'],
        'consumer_opens_producer_absolute_paths': False,
        'input_validation_is_not_receiver_smoke_or_campaign_launch': True,
        'reviewed_verifier_sha256': expected_verifier_sha, 'original_consumer_gate': gate,
        'members': public, 'objects': dict(sorted(objects.items())),
    }
    return members, inventory, provenance


def space_guard(path, additional_bytes, reserve=RESERVE_BYTES):
    require(type(additional_bytes) is int and additional_bytes >= 0 and
            type(reserve) is int and reserve >= 0, 'Malformed disk budget')
    free = shutil.disk_usage(path).free
    needed = reserve + additional_bytes
    require(free >= needed, f'Insufficient safe disk budget: free={free}, required={needed}')
    return {'free_bytes': free, 'reserve_bytes': reserve,
            'additional_archive_budget_bytes': additional_bytes, 'margin_bytes': free - needed}


class HashingReader:
    def __init__(self, stream):
        self.stream, self.hash, self.count = stream, hashlib.sha256(), 0

    def read(self, size=-1):
        block = self.stream.read(size)
        self.hash.update(block)
        self.count += len(block)
        return block


def write_tar_member(archive, name, entry):
    safe_name(name)
    info = tarfile.TarInfo(name)
    info.size = entry['bytes']
    info.mode = 0o444
    info.mtime = info.uid = info.gid = 0
    if 'data' in entry:
        stream = io.BytesIO(entry['data'])
    else:
        regular(entry['path'])
        stream = entry['path'].open('rb')
    with stream:
        reader = HashingReader(stream)
        archive.addfile(info, reader)
        require(reader.count == entry['bytes'] and reader.hash.hexdigest() == entry['sha256'],
                f'Archive input changed while reading: {name}')
        require(stream.read(1) == b'', f'Archive input grew while reading: {name}')


def verify_archive(path, expected):
    seen = set()
    # Consume the gzip footer/CRC and all appended members, not just tar padding.
    with Path(path).open('rb') as raw, gzip.GzipFile(fileobj=raw, mode='rb') as compressed:
        with tarfile.open(fileobj=compressed, mode='r|', ignore_zeros=True) as archive:
            for member in archive:
                safe_name(member.name)
                require(member.isfile() and member.name in expected and member.name not in seen,
                        f'Unexpected/duplicate/non-file archive member: {member.name}')
                info = expected[member.name]
                require(member.size == info['bytes'], f'Archive member length differs: {member.name}')
                stream = archive.extractfile(member)
                digest, count = hashlib.sha256(), 0
                while block := stream.read(CHUNK):
                    count += len(block)
                    digest.update(block)
                require(count == info['bytes'] and digest.hexdigest() == info['sha256'],
                        f'Archive member checksum differs: {member.name}')
                seen.add(member.name)
    require(seen == set(expected), 'Archive member set incomplete')
    return len(seen)


def fsync_directory(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def create_archive(members, inventory, destination, guard=space_guard, final_guard=lambda: None):
    """Read back every byte and recheck source pins before no-overwrite publish."""
    destination = Path(destination)
    partial = Path(str(destination) + '.partial')
    require(not destination.exists() and not destination.is_symlink() and
            not partial.exists() and not partial.is_symlink(), 'Archive or partial already exists')
    internal = canonical_json(inventory)
    all_members = {PREFIX + '/' + name: entry for name, entry in members.items()}
    manifest_name = PREFIX + '/PACKAGE-MANIFEST.json'
    require(manifest_name not in all_members, 'Reserved package manifest name')
    all_members[manifest_name] = {'bytes': len(internal),
                                 'sha256': hashlib.sha256(internal).hexdigest(), 'data': internal}
    payload_bytes = sum(entry['bytes'] for entry in all_members.values())
    upper = payload_bytes + len(all_members) * 2048 + payload_bytes // 100 + 2 * CHUNK
    budget = guard(destination.parent, upper)
    with partial.open('xb') as raw:
        with gzip.GzipFile(filename='', mode='wb', compresslevel=1, fileobj=raw, mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode='w|', format=tarfile.PAX_FORMAT) as archive:
                for name, entry in sorted(all_members.items()):
                    guard(destination.parent, max(0, upper - raw.tell()))
                    write_tar_member(archive, name, entry)
        raw.flush()
        os.fsync(raw.fileno())
    verified = verify_archive(partial, all_members)
    final_guard()
    final_budget = guard(destination.parent, 0)
    archive_sha = sha(partial)
    os.link(partial, destination)  # Atomic, fails if final name appeared meanwhile.
    partial.unlink()  # Only our successfully verified temporary hard link.
    fsync_directory(destination.parent)
    return {'archive': str(destination), 'archive_sha256': archive_sha,
            'archive_bytes': destination.stat().st_size, 'archive_members_verified': verified,
            'package_manifest_sha256': hashlib.sha256(internal).hexdigest(),
            'uncompressed_member_bytes': payload_bytes, 'initial_disk_budget': budget,
            'final_disk_budget': final_budget}


def write_receipt(path, value):
    path = Path(path)
    partial = Path(str(path) + '.partial')
    require(not path.exists() and not path.is_symlink() and
            not partial.exists() and not partial.is_symlink(), 'Prior receipt or partial exists')
    with partial.open('xb') as stream:
        stream.write(canonical_json(value))
        stream.flush()
        os.fsync(stream.fileno())
    os.link(partial, path)
    partial.unlink()
    fsync_directory(path.parent)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='read-only gates; do not package')
    parser.add_argument('--verifier-sha256', default=VERIFIER_SHA, help='explicitly reviewed tail verifier SHA-256')
    args = parser.parse_args()
    result_path = Path(str(ARCHIVE) + '.manifest.json')
    failure_path = Path(str(ARCHIVE) + '.failure.json')
    if not args.check:
        for path in (result_path, failure_path):
            require(not path.exists() and not path.is_symlink(), 'Prior packaging receipt exists')
    try:
        members, inventory, provenance = inspect_inputs(args.verifier_sha256)
        if args.check:
            print(json.dumps({k: v for k, v in inventory.items() if k not in ('members', 'objects')}, indent=2))
            return 0
        def final_guard():
            verify_request()
            provenance_source_guard(provenance)
            inspect_control(sha(BUNDLE / 'source-provenance.toml'))
            for name, entry in members.items():
                # The archive has already rehashed every member. Recheck helpers
                # and provenance/control at the publication boundary as well.
                if name.startswith('helpers/') or name in {
                        'inputs/source-provenance.toml', 'inputs/completion.toml'}:
                    regular(entry['path'])
                    require(sha(entry['path']) == entry['sha256'], f'Gate input changed: {name}')
        result = create_archive(members, inventory, ARCHIVE, final_guard=final_guard)
        result.update({'status': 'complete', 'schema_version': 1,
                       'packager_sha256': sha(Path(__file__)), 'inventory': inventory,
                       'receiver_smoke_passed': False, 'campaign_launched': False,
                       'uploaded': False, 'raw_capture_data_included': False})
        write_receipt(result_path, result)
        print(json.dumps({k: v for k, v in result.items() if k != 'inventory'}, indent=2))
        return 0
    except Exception as exc:
        if not args.check and not failure_path.exists() and not failure_path.is_symlink():
            write_receipt(failure_path, {'status': 'failed', 'error': str(exc),
                                       'packager_sha256': sha(Path(__file__)),
                                       'partial_preserved': True, 'receiver_solves': 0})
        print(f'Packaging failed: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
