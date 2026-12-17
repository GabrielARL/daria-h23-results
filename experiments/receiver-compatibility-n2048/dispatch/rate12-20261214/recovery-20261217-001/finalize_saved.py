"""Audit Acer's completed H3 half-rate checkpoints without starting a receiver.

The archive action checks published metadata only. The Windows-only local action
also hashes the actual saved states, registered sources and input registry under
the existing exclusive locks. Only a NEW proof file is written. Existing failure,
status, summary, completion, input and receiver files are never changed.
"""
from contextlib import contextmanager
from datetime import datetime, timezone
import argparse
import ctypes
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import tarfile
import tomllib

REG_SHA = '75c008e772a1e054b1a60e9344c0ce326f669eb9ece4ee1dee00aba10524245d'
SOURCE = 'b813e6874c4ab8db6d73f051e0890eb18eee51e8'
ARCHIVE_SHA = 'b35b2643eb3312c5571bce37a9e223b0bdfeba70d9cad770cf9ac220f99657a5'
ARCHIVE_BYTES = 11937278
PAYLOAD = {'p025': 5804, 'p05': 5492, 'p15': 4268}
CONFIG = {'p025': '2e35fc85c42a862bb01a188399259636170da0c1a91306b4be9d74a8a45f8153',
          'p05': 'f1cda1796544e866a73bad486f31cd9e84fd2657ee48f857e6349a9ae5c6e948',
          'p15': 'ad765479f4e22ce43ddd718b79568266de938046a69ca7fd824c34323023157b'}
GRAPH = '8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39'
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')
POPULATION = [(f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}', p, c, s, f)
              for p in PAYLOAD for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def signature(path):
    info = Path(path).stat()
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def sha_file(path):
    path = Path(path)
    regular(path)
    before = signature(path)
    with path.open('rb') as stream:
        result = hashlib.file_digest(stream, 'sha256').hexdigest()
    require(signature(path) == before, 'File changed while hashing: ' + str(path))
    return result


def regular(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink()
            and not getattr(path.stat(), 'st_file_attributes', 0) & 1024,
            'Missing, symlink or reparse-point file: ' + str(path))


def exact_directory(path, expected, label):
    path = Path(path)
    require(path.is_dir() and not path.is_symlink()
            and not getattr(path.stat(), 'st_file_attributes', 0) & 1024, 'Unsafe ' + label + ' directory')
    entries = list(path.iterdir())
    require({entry.name for entry in entries} == set(expected),
            'Evidence hold: missing, extra or partial ' + label + ' entries')
    for entry in entries:
        regular(entry)
    return entries


def parse(data):
    return tomllib.loads(data.decode('utf-8'))


def hash_value(value):
    return isinstance(value, str) and re.fullmatch('[a-f0-9]{64}', value) is not None


def archive_files(path):
    path = Path(path)
    require(path.stat().st_size == ARCHIVE_BYTES and sha_file(path) == ARCHIVE_SHA,
            'Published archive bytes differ')
    files = {}
    total = 0
    with tarfile.open(path, 'r:gz') as archive:
        for member in archive:
            relative = PurePosixPath(member.name)
            require(member.isfile() and not relative.is_absolute() and '..' not in relative.parts
                    and '\\' not in member.name and relative.parts[0] == 'results', 'Unsafe archive member')
            require(member.name not in files and member.size <= 2 * 1024**2, 'Duplicate/oversized metadata member')
            total += member.size
            require(total <= 512 * 1024**2, 'Metadata archive exceeds bounded scope')
            files[member.name] = archive.extractfile(member).read()
    return files


def registration(files):
    data = files['results/registration.toml']
    require(digest(data) == REG_SHA, 'Registration bytes differ')
    reg = parse(data)
    require((reg['N'], reg['rate'], reg['hydrophone'], reg['cases'], reg['source_commit']) ==
            (2048, '1/2', 3, 9024, SOURCE), 'Foreign registration')
    require(reg['receiver_order'] == ['daria', 'iris'] and reg['workers'] == reg['threads'] == 1,
            'Receiver order/concurrency differs')
    return reg


def validate_pair(raw, marker_bytes, run, run_sha, reg, receiver, expected, index):
    identifier, pilot, capture, snr, frame = expected
    row, marker = parse(raw), parse(marker_bytes)
    require((row['case_id'], row['population_case_index'], row['receiver'], row['N'],
             row['rate'], row['hydrophone'], row['status'], row['source_commit'], row['run_sha256']) ==
            (identifier, index, receiver, 2048, '1/2', 3, 'complete', SOURCE, run_sha), 'Receipt binding differs')
    require(type(row['population_case_index']) is int, 'Population index must be an integer')
    require(row['state_persisted_before_payload_scoring'] is True
            and row['state_lossless_readback_verified'] is True and row['numerical_status'] == 'passed',
            'Original scientific/readback gate missing')
    require(row['state_path'] == 'states/' + identifier + '.jls.gz'
            and hash_value(row['state_sha256']) and type(row['state_bytes']) is int and row['state_bytes'] > 0,
            'Unsafe/incomplete saved-state binding')
    require(marker['case_id'] == identifier and marker['run_sha256'] == run_sha
            and marker['receipt_sha256'] == digest(raw) and marker['state_sha256'] == row['state_sha256'],
            'Receipt/marker hash binding differs')
    require(type(row['payload_bits']) is int and row['payload_bits'] == PAYLOAD[pilot]
            and type(row['payload_errors']) is int and 0 <= row['payload_errors'] <= row['payload_bits'],
            'Invalid payload denominator/error count')
    require(all(type(row[k]) is bool for k in ('crc_valid', 'known_bits_valid', 'strict_accepted', 'false_accept'))
            and type(row['syndrome']) is int and row['syndrome'] >= 0, 'Invalid acceptance fields')
    strict = row['crc_valid'] and row['known_bits_valid'] and row['syndrome'] == 0
    require(row['strict_accepted'] == strict and row['false_accept'] == (strict and row['payload_errors'] > 0),
            'Acceptance/error reporting differs')
    identity = row['input_identity']
    require((identity['case_id'], identity['pilot_id'], identity['capture'], identity['snr_db'],
             identity['frame'], identity['hydrophone'], identity['payload_bits']) ==
            (identifier, pilot, capture, snr, frame, 3, PAYLOAD[pilot]), 'Input coordinates differ')
    require(identity['configuration'] == 'n2048-r05-' + pilot
            and identity['configuration_sha256'] == CONFIG[pilot] and identity['graph_sha256'] == GRAPH
            and identity['completion_sha256'] == reg['inputs']['completion_sha256'], 'Input configuration/graph pins differ')
    require(identity['payload_seed'] == 4 + 100000 * capture + frame
            and identity['noise_seed'] == 10000000 + 100000 * capture + 3000 + frame + 4,
            'Canonical H3 seeds differ')
    require(all(hash_value(identity[k + '_sha256']) for k in FIVE), 'Physical input hash missing')
    config = row['configuration']
    if receiver == 'daria':
        require(config['formula'] == '2log1p(E/2)' and config['iterations'] == 50
                and config['early_stop_on_accepted'] is False and config['weight_formula'] == '2/(2+E)',
                'DARIA objective/schedule differs')
    else:
        require((config['N'], config['rate'], config['code_n'], config['code_k'], config['baseline_likelihood']) ==
                (2048, '1/2', 12240, 6120, 'legacy') and config['native_strict_early_stopping'] is True,
                'IRIS geometry/likelihood differs')
        params = config['native_parameters']
        require(params['bp_iterations'] == 8 and params['feedback_updates'] == 3 and params['folds'] == 3,
                'IRIS native schedule differs')
    return row


def audit_metadata(files):
    reg = registration(files)
    results, rows = {}, {}
    expected_names = {identifier + '.toml' for identifier, *_ in POPULATION}
    for receiver in ('daria', 'iris'):
        prefix = 'results/' + receiver + '/'
        run_data = files[prefix + 'run.toml']
        run, run_sha = parse(run_data), digest(run_data)
        require((run['receiver'], run['source_commit'], run['registration_sha256'], run['N'],
                 run['rate'], run['hydrophone'], run['population_cases']) ==
                (receiver, SOURCE, REG_SHA, 2048, '1/2', 3, 9024), 'Run binding differs')
        require(run['input_pins'] == reg['inputs'], 'Run input registry differs')
        for directory in ('cases/', 'case_completion/'):
            require({name[len(prefix + directory):] for name in files if name.startswith(prefix + directory)} ==
                    expected_names, 'Missing, extra or partial receipt/marker')
        current = {}
        for index, expected in enumerate(POPULATION, 1):
            name = expected[0] + '.toml'
            current[expected[0]] = validate_pair(files[prefix + 'cases/' + name],
                files[prefix + 'case_completion/' + name], run, run_sha, reg, receiver, expected, index)
        rows[receiver] = current
        results[receiver] = dict(cases=len(current), payload_bits=sum(r['payload_bits'] for r in current.values()),
            payload_errors=sum(r['payload_errors'] for r in current.values()),
            strict_accepted=sum(r['strict_accepted'] for r in current.values()),
            state_bytes=sum(r['state_bytes'] for r in current.values()), run_sha256=run_sha)
    comparisons = 0
    for identifier, *_ in POPULATION:
        first = rows['daria'][identifier]['input_identity']
        second = rows['iris'][identifier]['input_identity']
        for key in [k + '_sha256' for k in FIVE] + ['payload_seed', 'noise_seed', 'snapshot', 'configuration']:
            require(first[key] == second[key], 'Receivers consumed different input identities: ' + identifier)
        comparisons += 1
    gates = {r: [p for p in PAYLOAD if 'results/' + r + '/validation/' + p + '.toml' in files]
             for r in ('daria', 'iris')}
    for receiver in gates:
        for pilot in gates[receiver]:
            validate_gate_report(parse(files['results/' + receiver + '/validation/' + pilot + '.toml']),
                                 receiver, pilot, results[receiver]['run_sha256'])
    proof = dict(status='complete_published_metadata_verified', N=2048, rate='1/2', hydrophone=3,
        registration_sha256=REG_SHA, source_commit=SOURCE, receivers=results,
        exact_shared_five_hash_cases=comparisons, full_states_locally_rehashed=False,
        original_lossless_readback_attested=True, native_gate_reports_present=gates,
        native_gate_reports_missing=[r + '/' + p for r in ('daria', 'iris') for p in PAYLOAD if p not in gates[r]],
        receiver_runs_started=0, input_objects_generated=0)
    return proof, reg, rows


def validate_gate_report(report, receiver, pilot, run_sha):
    require(report['status'] == 'passed' and report['receiver'] == receiver
            and report['run_sha256'] == run_sha, 'Native gate run/receiver/status differs')
    require(all(report[key] is True for key in ('full_raw_exact', 'bp_scratch_exact', 'input_unchanged')),
            'Native gate exactness/input protection missing')
    require(report['state_path'] == 'validation/' + pilot + '.jls.gz'
            and hash_value(report['state_sha256'])
            and report['case_id'] in {identifier for identifier, p, *_ in POPULATION if p == pilot},
            'Unsafe or foreign native gate state binding')


def native_gate_audit(output, receiver, run_sha):
    exact_directory(output / 'validation',
        [p + suffix for p in PAYLOAD for suffix in ('.toml', '.jls.gz')], receiver + ' native gate')
    records = {}
    for pilot in PAYLOAD:
        report_path = output / 'validation' / (pilot + '.toml')
        report = parse(report_path.read_bytes())
        validate_gate_report(report, receiver, pilot, run_sha)
        state = output / report['state_path']
        require(sha_file(state) == report['state_sha256'], 'Native gate state bytes differ: ' + str(state))
        records[pilot] = dict(report_sha256=sha_file(report_path), state_sha256=report['state_sha256'],
                              state_bytes=state.stat().st_size, native_raw_readback_repeated=False)
    return records


@contextmanager
def windows_lock(path):
    import msvcrt
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), 'Existing lock file unavailable: ' + str(path))
    with path.open('r+b') as stream:
        require(path.stat().st_size >= 1, 'Empty existing lock file')
        stream.seek(0)
        msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
        try:
            yield
        finally:
            stream.seek(0)
            msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)


def no_julia_processes():
    from ctypes import wintypes
    class Entry(ctypes.Structure):
        _fields_ = [('size', wintypes.DWORD), ('usage', wintypes.DWORD), ('pid', wintypes.DWORD),
                    ('heap', ctypes.c_size_t), ('module', wintypes.DWORD), ('threads', wintypes.DWORD),
                    ('parent', wintypes.DWORD), ('priority', wintypes.LONG), ('flags', wintypes.DWORD),
                    ('exe', wintypes.WCHAR * 260)]
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateToolhelp32Snapshot.argtypes = [wintypes.DWORD, wintypes.DWORD]
    kernel.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
    kernel.Process32FirstW.argtypes = kernel.Process32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(Entry)]
    kernel.Process32FirstW.restype = kernel.Process32NextW.restype = wintypes.BOOL
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = kernel.CreateToolhelp32Snapshot(2, 0)
    require(handle != ctypes.c_void_p(-1).value, 'Cannot enumerate current Windows processes')
    found = []
    try:
        entry = Entry(); entry.size = ctypes.sizeof(entry)
        ok = kernel.Process32FirstW(handle, ctypes.byref(entry))
        require(ok or ctypes.get_last_error() == 18, 'Process enumeration failed')
        while ok:
            if entry.exe.lower() in ('julia.exe', 'julia-debug.exe'):
                found.append(entry.pid)
            ok = kernel.Process32NextW(handle, ctypes.byref(entry))
        require(ctypes.get_last_error() == 18, 'Process enumeration ended unexpectedly')
    finally:
        kernel.CloseHandle(handle)
    require(not found, 'Julia process still present; do not finalize: ' + str(found))


def source_audit(reg):
    checked = 0
    for label, record in reg['sources'].items():
        require(sha_file(record['path']) == sha_file(record['snapshot']) == record['sha256'],
                'Registered source bytes differ: ' + label)
        checked += 1
    require(checked == 629, 'Registered source closure count differs')
    return checked


def registry_audit(reg):
    registry = Path(reg['inputs']['root'])
    pins = {}
    for name, suffix in (('completion', '.toml'), ('reference', '.toml'),
                         ('provenance', '.json'), ('verification', '.json')):
        path = registry / (name + suffix)
        regular(path)
        pins[name] = sha_file(path)
        require(pins[name] == reg['inputs'][name + '_sha256'], 'Canonical input registry changed: ' + name)
    return pins


def control_snapshot(root):
    """Hash existing controls/logs, including journal directories, never states.

    The original controller locks are excluded: acquiring them is expected. All
    other root files and non-scientific receiver files/directories are retained.
    Snapshot source bytes have their separate registered source audit.
    """
    records = {}; total = 0
    def visit(path):
        nonlocal total
        require(not path.is_symlink() and not getattr(path.stat(), 'st_file_attributes', 0) & 1024,
                'Unsafe preserved control evidence: ' + str(path))
        relative = path.relative_to(root).as_posix()
        if path.is_dir():
            entries = sorted(path.iterdir(), key=lambda p: p.name)
            records[relative + '/'] = dict(entries=[p.name for p in entries])
            for entry in entries:
                visit(entry)
        else:
            regular(path); total += path.stat().st_size
            require(total <= 1024**3 and len(records) < 100000, 'Preserved control evidence exceeds metadata scope')
            records[relative] = dict(sha256=sha_file(path), bytes=path.stat().st_size)
    for path in sorted(root.iterdir(), key=lambda p: p.name):
        if path.name in ('controller.lock', 'source_snapshot', 'source-snapshot', 'daria', 'iris'):
            continue
        visit(path)
    for receiver in ('daria', 'iris'):
        output = root / receiver
        for path in sorted(output.iterdir(), key=lambda p: p.name):
            if path.name not in ('cases', 'case_completion', 'states', 'validation'):
                visit(path)
    return records


def local_files(root):
    files = {}
    for name in ('registration.toml', 'registration-pin.json', 'budget.toml', 'budget-pin.json'):
        regular(root / name)
        files['results/' + name] = (root / name).read_bytes()
    for receiver in ('daria', 'iris'):
        output = root / receiver
        for directory in ('cases', 'case_completion', 'validation'):
            expected = ([p + suffix for p in PAYLOAD for suffix in ('.toml', '.jls.gz')]
                        if directory == 'validation' else [identifier + '.toml' for identifier, *_ in POPULATION])
            for path in exact_directory(output / directory, expected, receiver + '/' + directory):
                if directory == 'validation' and path.name.endswith('.jls.gz'):
                    continue
                files['results/' + receiver + '/' + directory + '/' + path.name] = path.read_bytes()
        regular(output / 'run.toml')
        files['results/' + receiver + '/run.toml'] = (output / 'run.toml').read_bytes()
    return files


def finalize_local(registration_path, proof_path):
    require(os.name == 'nt', 'The local finalizer must run on Acer/Windows, not on a different host')
    registration_path, proof_path = Path(registration_path), Path(proof_path)
    require(sha_file(registration_path) == REG_SHA, 'Wrong Acer registration')
    reg = parse(registration_path.read_bytes()); root = registration_path.parent.resolve()
    require(root == Path(reg['output_root']).resolve(), 'Registration is outside its original output root')
    protected = [root, Path(reg['inputs']['root']), Path(reg['repo']), Path(reg['package']), Path(reg['depot'])]
    require(not proof_path.exists() and not any(proof_path.resolve().is_relative_to(p.resolve()) for p in protected),
            'Proof must be new and outside original results, inputs, frozen source and runtime')
    with windows_lock(reg['numerical_lock']), windows_lock(root / 'controller.lock'):
        no_julia_processes()
        preserved = control_snapshot(root)
        source_count = source_audit(reg)
        registry = Path(reg['inputs']['root'])
        registry_pins = registry_audit(reg)
        reference = parse((registry / 'reference.toml').read_bytes())['cases']
        completion = parse((registry / 'completion.toml').read_bytes())['metadata']
        require(completion['population_complete'] is True and completion['cases'] == 9024
                and completion['N'] == 2048 and completion['rate'] == '1/2' and completion['hydrophone'] == 3,
                'Input population differs')
        files = local_files(root)
        proof, _, rows = audit_metadata(files)
        gate_records = {}
        for receiver in ('daria', 'iris'):
            output = Path(reg['outputs'][receiver]).resolve()
            require(output == root / receiver, 'Receiver output path differs')
            gate_records[receiver] = native_gate_audit(output, receiver, proof['receivers'][receiver]['run_sha256'])
            exact_directory(output / 'states', [identifier + '.jls.gz' for identifier, *_ in POPULATION], receiver + ' state')
            accumulator = hashlib.sha256()
            for identifier, *_ in POPULATION:
                row = rows[receiver][identifier]
                require(sha_file(output / row['state_path']) == row['state_sha256']
                        and (output / row['state_path']).stat().st_size == row['state_bytes'], 'Saved state changed')
                expected = reference[identifier]
                for key in [k + '_sha256' for k in FIVE] + ['payload_seed', 'noise_seed', 'snapshot', 'configuration']:
                    require(row['input_identity'][key] == expected[key], 'Saved input identity differs from canonical reference')
                accumulator.update((identifier + '\0' + row['state_sha256'] + '\0' + str(row['state_bytes']) + '\n').encode())
            proof['receivers'][receiver]['fresh_state_hash_manifest_sha256'] = accumulator.hexdigest()
        require(local_files(root) == files, 'Receiver metadata changed during audit')
        require(source_audit(reg) == source_count, 'Source audit changed')
        require(registry_audit(reg) == registry_pins, 'Canonical registry changed during audit')
        require(control_snapshot(root) == preserved, 'Preserved control evidence changed during audit')
        for receiver in ('daria', 'iris'):
            require(native_gate_audit(root / receiver, receiver, proof['receivers'][receiver]['run_sha256'])
                    == gate_records[receiver], 'Native gate evidence changed during audit')
        no_julia_processes()
        proof.update(status='complete_saved_populations_verified_without_receiver_execution',
            full_states_locally_rehashed=True, state_files_freshly_verified=18048,
            source_records_freshly_verified=source_count, canonical_registry_pins_freshly_verified=True,
            canonical_reference_cases_freshly_compared_per_receiver=9024,
            physical_input_array_bytes_rehashed=False, native_state_deserialization_repeated=False,
            preserved_control_inventory=preserved, native_gate_states_freshly_verified=6,
            native_gate_evidence=gate_records, prior_startup_timeout_not_overwritten=True,
            existing_summaries_or_completion_markers_written=False,
            remaining_receiver_cases=0, original_output_root=str(root))
        write_proof(proof_path, proof)
    return proof


def write_proof(path, proof):
    path = Path(path)
    proof = dict(proof, checked_utc=datetime.now(timezone.utc).isoformat(),
                 helper_sha256=sha_file(__file__))
    with path.open('x', encoding='utf-8', newline='') as stream:
        json.dump(proof, stream, indent=2, sort_keys=True, allow_nan=False)
        stream.write('\n'); stream.flush(); os.fsync(stream.fileno())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    archive = sub.add_parser('audit-archive')
    archive.add_argument('--archive', type=Path, required=True)
    archive.add_argument('--proof', type=Path)
    local = sub.add_parser('finalize-local')
    local.add_argument('--registration', type=Path, required=True)
    local.add_argument('--proof', type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.action == 'audit-archive':
            proof, _, _ = audit_metadata(archive_files(args.archive))
            proof.update(archive_sha256=ARCHIVE_SHA, archive_bytes=ARCHIVE_BYTES)
            if args.proof:
                write_proof(args.proof, proof)
        else:
            proof = finalize_local(args.registration, args.proof)
    except (ValueError, KeyError, OSError) as exc:
        print(json.dumps(dict(status='evidence_hold', error=str(exc), receiver_runs_started=0,
                              existing_results_modified=False), indent=2, sort_keys=True))
        return 2
    print(json.dumps(proof, indent=2, sort_keys=True, allow_nan=False))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
