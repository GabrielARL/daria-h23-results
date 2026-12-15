#!/usr/bin/env python3.11
"""Run only H3's final 752 prospectively registered cases after verified predecessor completion."""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import tomllib
import uuid

HERE = Path(__file__).resolve().parent
CONTROL, OUTPUT = HERE / 'control', HERE / 'output'
SOURCE = '6840bb2a8076d50f799940da3f5107b42b555b0c'
RUNNER = Path('/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213/experiments/receiver-compatibility-n1024')
ROUTE = Path('/tmp/jadejcade-r3-exclusive.lock')
H1_ROOT = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h1-resume-20261214-002')
H1_OUTPUT = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h1-after-iris-20261213-001/tail-189-9024')
H1_SERVICE = 'daria-s2log-r12-h1-resume-20261214-002.service'
H1_RUN_SHA = '08bc1aa67dce9a29055a446bf1da819533b22e60e128cf2748e59ec6d6a7ffa7'
H1_CONFIG_SHA = '60197cc77868521d8b5d47ea5b042479ad49d478d1ebdbe51eb8cfaef610b063'
H1_PINS = {
    'config.json': H1_CONFIG_SHA,
    'control/launch.json': 'f9ce5ccc90b2b1a0fea7e12bc56bd9a836061fb923151c4bd914c7216db22486',
    'control/guard-passed.json': 'a20f577676213b3edd515434822522055e8f60529937d817787c5b3d681278f7',
    'launch-verified.json': '31655994dfe74763758d7fd39d44879915d1091f506752b5b101f64dd489937e',
    'preflight-review.json': '03e8d513bf30f9e5057d020e02d89ca6e263d26590ea1dbc55a909beafb79a3a',
}
OLD_H3_ROOT = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-takeover-20261214-001')
OLD_H3_SERVICE = 'daria-s2log-r12-h3-takeover-20261214-001.service'
FIRST, LAST, TOTAL, PREFLIGHT = 8273, 9024, 752, 2
RESERVE, HEADROOM, CASE_BYTES = 10 * 1024**3, 100 * 1024**2, 4_500_000
WAITING = {'waiting_h1', 'waiting_route', 'waiting_disk', 'waiting_queue_lock'}
FIVE = tuple(stage + '_sha256' for stage in ('payload', 'transmitted', 'replayed', 'noise', 'received'))


class IntegrityError(RuntimeError):
    pass


def require(condition, message):
    if not condition:
        raise IntegrityError(message)


def utc():
    return datetime.now(timezone.utc).isoformat()


def sha(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), f'Missing/unsafe file: {path}')
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def read_toml(path):
    with Path(path).open('rb') as stream:
        return tomllib.load(stream)


def atomic_json(path, document, *, replace=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    require(replace or not path.exists(), f'Refusing to overwrite {path}')
    descriptor, temporary = tempfile.mkstemp(prefix='.' + path.name + '.', dir=path.parent)
    try:
        with os.fdopen(descriptor, 'w', encoding='utf-8') as stream:
            json.dump(document, stream, indent=2, sort_keys=True, allow_nan=False)
            stream.write('\n')
            stream.flush()
            os.fsync(stream.fileno())
        require(replace or not path.exists(), f'Concurrent artifact: {path}')
        os.replace(temporary, path)
        descriptor = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(descriptor)
        finally:
            os.close(descriptor)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def population(hydrophone=3):
    return [f'{p}-snr{s:02d}-red{r}-h{hydrophone}-f{f:02d}'
            for p in ('p025', 'p05', 'p15') for r in range(1, 5)
            for s in range(0, 31, 2) for f in range(1, 48)]


def selected_ids():
    return population()[FIRST - 1:LAST]


def safe_child(root, relative):
    root = Path(root).resolve()
    path = Path(relative)
    require(not path.is_absolute() and '..' not in path.parts, 'Unsafe relative artifact path')
    result = root / path
    require(result.resolve().is_relative_to(root) and not result.is_symlink(), 'Artifact escapes its execution root')
    return result


def source_guard(config):
    require(sha(__file__) == config['script_sha256'] and
            sha(HERE / 'test_queue_final752.py') == config['test_sha256'], 'Reviewed queue source/tests changed')
    require(sha(config['_config_path']) == config['_config_sha256'], 'Queue configuration changed')
    for path, digest in config['source_pins'].items():
        require(sha(path) == digest, f'Pinned H3 wrapper/support source changed: {path}')
    prefix_proof(config)
    input_registration(config)


def prefix_proof(config):
    path = Path(config['preservation_proof_path'])
    require(path.resolve() == (HERE / 'preservation-proof.json').resolve() and
            sha(path) == config['preservation_proof_sha256'],
            'Preserved 8272-case H3 prefix proof changed')
    proof = read_json(path)
    expected = dict(status='verified_8272_prefix_preserved', prefix_cases=8272,
                    new_case_start=FIRST, new_case_end=LAST, new_cases=TOTAL,
                    source_commit=SOURCE, local_2272_full_state_hashes_verified=True)
    require(all(proof.get(k) == v for k, v in expected.items()), 'Preserved H3 prefix scope/identity differs')
    required = {str(OLD_H3_ROOT / item) for item in (
        'control/terminal.json', 'control/final-audit.json', 'output/run.toml',
        'output/completion.toml', 'output/summary.toml', 'predecessor-prefix-proof.json')}
    bound = proof.get('bound_artifacts', {})
    require(isinstance(bound, dict) and required.issubset(bound), 'Missing predecessor artifact bindings')
    for artifact, digest in bound.items():
        require(Path(artifact).is_absolute() and sha(artifact) == digest,
                f'Preserved predecessor artifact changed: {artifact}')
    terminal = read_json(OLD_H3_ROOT / 'control/terminal.json')
    require(all(terminal.get(k) == v for k, v in dict(
        state='complete', source_commit=SOURCE, case_start=6001, case_end=8272,
        completed_cases=2272, combined_h3_cases=8272, state_hashes_checked=True,
        canonical_five_hashes_checked=True, worker_exit_code=0).items()),
        'Predecessor H3 completion is not authenticated')
    require(terminal.get('full_audit_sha256') == sha(OLD_H3_ROOT / 'control/final-audit.json') and
            terminal.get('run_sha256') == sha(OLD_H3_ROOT / 'output/run.toml'),
            'Predecessor H3 completion bindings differ')
    return proof


def input_registration(config):
    path = Path(config['runtime_pins_path'])
    require(path.resolve() == (HERE / 'runtime-pins.toml').resolve() and
            sha(path) == config['runtime_pins_sha256'], 'Runtime pins changed')
    pins = read_toml(path)
    require(pins.get('schema_version') == 1 and
            pins.get('authorization') == 'H3-R12-DARIA-FINAL752-20261215-001',
            'Explicit final752 authorization is required')
    require(pins.get('reference_sha256') == config['canonical_reference_sha256'] and
            pins.get('preservation_proof_sha256') == config['preservation_proof_sha256'],
            'Input/preservation runtime pins disagree with queue configuration')
    for name, key in (('produce_inputs.jl','producer_sha256'), ('input_plan.toml','plan_sha256'),
                      ('input-validation.json','input_validation_sha256')):
        require(sha(HERE / name) == pins[key], 'Pinned producer or independent validation changed')
    for name, key in (('completion.toml','completion_sha256'),
                      ('canonical-input-request.toml','request_sha256'),
                      ('source-provenance.toml','provenance_sha256'),
                      ('reference.toml','reference_sha256')):
        require(sha(HERE / 'inputs' / name) == pins[key], 'Prospective input manifest changed')
    validation = read_json(HERE / 'input-validation.json')
    expected = dict(schema_version=1, status='passed', N=1024, rate='1/2', hydrophone=3,
                    case_start=FIRST, case_end=LAST, cases=TOTAL, production_receiver_solves=0,
                    newly_registered=True, historical_reference_equivalence_claimed=False,
                    all_case_metadata_and_object_hashes_verified=True, received_addition_exact=True,
                    h1_payload_transmitted_hashes_verified=True, historical_h3_overlap_cases_verified=8,
                    hash_identity_tolerance=0)
    require(all(validation.get(k) == v for k, v in expected.items()),
            'Independent input verification has not passed its exact scope/construction gates')
    require(all(validation.get(key) == pins[key] for key in
                ('completion_sha256', 'provenance_sha256', 'request_sha256', 'reference_sha256')) and
            validation.get('validator_sha256') == sha(HERE / 'verify_inputs.py'),
            'Independent validation does not bind these exact input manifests and validator source')
    return pins


def predecessor_idle():
    unit = subprocess.run(['/usr/bin/systemctl','--user','show',OLD_H3_SERVICE,
                           '--property=LoadState,ActiveState,SubState,Result,ExecMainStatus'],
                          check=True,capture_output=True,text=True)
    values = dict(line.split('=',1) for line in unit.stdout.splitlines() if '=' in line)
    require(values.get('LoadState') in ('loaded','not-found') and
            values.get('ActiveState') in ('inactive', 'failed') and
            (values.get('LoadState') == 'not-found' or
             (values.get('Result') == 'success' and values.get('ExecMainStatus') == '0')),
            'Completed predecessor H3 service is still active or failed')
    require(lock_available(OLD_H3_ROOT / 'control/queue.lock') and
            lock_available(OLD_H3_ROOT / 'output/worker.lock'), 'Predecessor H3 lock remains held')
    for name in ('control/STOP','control/failure.json','output/STOP','output/failure.toml'):
        require(not (OLD_H3_ROOT / name).exists(), 'Preserved predecessor stop/failure blocks final752')
    for process in Path('/proc').iterdir():
        if not process.name.isdecimal() or int(process.name) == os.getpid():
            continue
        try:
            command = (process / 'cmdline').read_bytes()
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
        require(str(OLD_H3_ROOT).encode() not in command, 'A predecessor H3 worker remains alive')


def load_config(path, expected_sha):
    path = Path(path).resolve()
    require(sha(path) == expected_sha, 'Queue configuration changed')
    config = read_json(path)
    require(config.get('schema_version') == 1 and bool(config.get('queue_id')) and
            bool(config.get('authorization')), 'Missing explicit takeover authorization')
    require(config.get('source_commit') == SOURCE, 'Receiver source revision changed')
    require(Path(config['queue_root']).resolve() == CONTROL.resolve() and
            Path(config['output']).resolve() == OUTPUT.resolve(), 'Only the fresh local H3 roots are permitted')
    require(Path(config['runner_dir']).resolve() == RUNNER.resolve() and
            Path(config['wrapper_path']).resolve() == (HERE / 'run_final752.jl').resolve(), 'Frozen runner/wrapper assignment changed')
    require(isinstance(config.get('source_pins'), dict) and bool(config['source_pins']) and
            str(Path(config['wrapper_path'])) in config['source_pins'], 'Wrapper/support source pins are required')
    require(all(Path(p).is_absolute() for p in config['source_pins']), 'Source pins must use absolute paths')
    required_sources = {str(HERE / name) for name in (
        'run_final752.jl', 'input_bundle_final752.jl', 'test_final752_static.py',
        'runtime-pins.toml', 'produce_inputs.jl', 'input_plan.toml',
        'preservation-proof.json', 'input-validation.json', 'verify_inputs.py')}
    require(required_sources.issubset(config['source_pins']),
            'Frozen wrapper, loader, producer, validation and preservation pins are all required')
    require(Path(config['canonical_reference_path']).resolve() == (HERE / 'inputs/reference.toml').resolve() and
            len(config['canonical_reference_sha256']) == 64, 'Wrong prospective H3 reference')
    require(Path(config['preservation_proof_path']).is_absolute() and
            len(config['preservation_proof_sha256']) == 64, 'A pinned preservation proof is required')
    require(Path(config['runtime_pins_path']).is_absolute() and
            len(config['runtime_pins_sha256']) == 64, 'Pinned prospective input registration is required')
    environment = config.get('environment', {})
    require(environment.get('DARIA_PACKAGE_ROOT') == '/home/gabiel/Documents/GitHub/daria-h23-results-ofdm-runners/code' and
            environment.get('DARIA_JULIA_PROJECT') == str(RUNNER) and
            environment.get('JULIA_BIN') == '/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia',
            'Reviewed offline Julia runtime changed')
    require(all(environment.get(k) == '1' for k in ('JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'OMP_NUM_THREADS', 'FFTW_NUM_THREADS')),
            'One numerical thread is required')
    config['_config_path'], config['_config_sha256'] = str(path), expected_sha
    source_guard(config)
    return config


def lock_available(path):
    path = Path(path)
    if not path.exists():
        return True
    require(path.is_file() and not path.is_symlink(), f'Unsafe lock file: {path}')
    with path.open('rb') as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return False
        fcntl.flock(stream, fcntl.LOCK_UN)
    return True


def service_properties():
    completed = subprocess.run(['/usr/bin/systemctl', '--user', 'show', H1_SERVICE,
                                '-p', 'LoadState', '-p', 'ActiveState', '-p', 'SubState', '-p', 'Result',
                                '-p', 'ExecMainStatus', '-p', 'ControlGroup'], capture_output=True, text=True, check=False)
    values = dict(line.split('=', 1) for line in completed.stdout.splitlines() if '=' in line)
    require(values.get('LoadState') in ('loaded', 'not-found'), 'Cannot inspect registered H1 service')
    return values


def live_bound_pid(pid):
    if type(pid) is not int or pid <= 0:
        return False
    try:
        raw = Path(f'/proc/{pid}/cmdline').read_bytes().decode(errors='replace')
    except FileNotFoundError:
        return False
    return any(str(p) in raw for p in (H1_ROOT, H1_OUTPUT))


def h1_gate(*, route_owned=False):
    unit = service_properties()
    if unit.get('ActiveState') in ('active', 'activating', 'deactivating', 'reloading'):
        return dict(state='waiting_h1', reason='The registered local H1 service is still active')
    clean = unit.get('LoadState') == 'not-found' and unit.get('ActiveState') == 'inactive'
    clean = clean or (unit.get('LoadState') == 'loaded' and unit.get('ActiveState') == 'inactive' and
                      unit.get('Result') == 'success' and unit.get('ExecMainStatus') == '0')
    require(clean, 'H1 did not stop successfully; hold for review')
    for directory in (H1_ROOT / 'control', H1_OUTPUT):
        for name in ('STOP', 'failure.json', 'failure.toml', 'cancelled.json', 'worker.lock'):
            require(not (directory / name).exists(), f'Preserved H1 stop/failure blocks takeover: {directory / name}')
    require(lock_available(H1_ROOT / 'control/queue.lock'), 'H1 supervisor lock remains held')
    terminal_path = H1_ROOT / 'control/terminal.json'
    require(terminal_path.is_file(), 'H1 has no authenticated complete terminal receipt')
    for name, digest in H1_PINS.items():
        require(sha(H1_ROOT / name) == digest, f'Pinned H1 handoff proof changed: {name}')
    config = read_json(H1_ROOT / 'config.json')
    require(sha(H1_ROOT / 'resume.py') == config['script_sha256'] and
            sha(H1_ROOT / 'test_resume.py') == config['test_sha256'], 'H1 authenticated supervisor source changed')
    terminal, launch = read_json(terminal_path), read_json(H1_ROOT / 'control/launch.json')
    expected = dict(state='complete', combined_h1_cases=9024, authenticated_tail_cases=8836,
                    new_cases_this_execution=7238, old_tail_cases_preserved=1598, state_hashes_checked=True,
                    original_188_unchanged=True, full_h1_population_complete=True, stopped_by_user=False,
                    worker_exit_code=0, config_sha256=H1_CONFIG_SHA, run_sha256=H1_RUN_SHA)
    require(all(terminal.get(k) == v for k, v in expected.items()) and
            terminal.get('launch_id') == launch.get('launch_id'), 'H1 did not authenticate the full 9024-case completion')
    proof = read_json(H1_ROOT / 'launch-verified.json')
    guard = read_json(H1_ROOT / 'control/guard-passed.json')
    require(proof.get('service') == H1_SERVICE and proof.get('source_commit') == SOURCE and
            proof.get('config_sha256') == H1_CONFIG_SHA and proof.get('run_sha256') == H1_RUN_SHA and
            proof.get('launch_sha256') == guard.get('launch_sha256') == H1_PINS['control/launch.json'] and
            proof.get('guard_sha256') == H1_PINS['control/guard-passed.json'], 'H1 launch/guard bindings differ')
    require(not any(live_bound_pid(proof.get(k)) for k in ('controller_pid', 'worker_pid')), 'A bound H1 process remains alive')
    if unit.get('ControlGroup'):
        path = Path('/sys/fs/cgroup') / unit['ControlGroup'].lstrip('/') / 'cgroup.procs'
        require(not path.exists() or not path.read_text().strip(), 'H1 service cgroup is not empty')
    require(sha(H1_OUTPUT / 'run.toml') == H1_RUN_SHA and
            sha(H1_OUTPUT / 'completion.toml') == terminal.get('completion_sha256') and
            sha(H1_OUTPUT / 'summary.toml') == terminal.get('summary_sha256'), 'H1 final run/completion/summary differs')
    completion, summary = read_toml(H1_OUTPUT / 'completion.toml'), read_toml(H1_OUTPUT / 'summary.toml')
    require(completion.get('summary_sha256') == terminal['summary_sha256'] and
            all(d.get('status') == 'complete' and d.get('completed_cases') == d.get('total_cases') == 8836 and
                d.get('run_sha256') == H1_RUN_SHA and d.get('source_commit') == SOURCE for d in (completion, summary)),
            'H1 complete-case authentication chain differs')
    if not route_owned and not lock_available(ROUTE):
        return dict(state='waiting_route', reason='Another numerical worker owns the machine lock')
    return dict(state='eligible', h1_terminal_sha256=sha(terminal_path), h1_service_load_state=unit['LoadState'],
                h1_completed_cases=9024, h1_config_sha256=H1_CONFIG_SHA)


def disk_budget(config, remaining=TOTAL):
    root = Path(config['queue_root'])
    usage = os.statvfs(root if root.is_dir() else HERE)
    available = usage.f_bavail * usage.f_frsize
    required = RESERVE + HEADROOM + remaining * CASE_BYTES
    return dict(free_bytes=available, required_bytes=required, remaining_new_cases=remaining,
                reserve_bytes=RESERVE, state_budget_per_case_bytes=CASE_BYTES, disk_ready=available >= required)


def reference(config):
    path = Path(config['canonical_reference_path'])
    require(sha(path) == config['canonical_reference_sha256'], 'Independent canonical reference changed')
    document = read_toml(path)
    metadata = document['metadata']
    require(metadata.get('N') == 1024 and metadata.get('rate') == '1/2' and metadata.get('hydrophone') == 3 and
            metadata.get('case_start') == FIRST and metadata.get('case_end') == LAST and
            metadata.get('reference_case_count') == TOTAL and metadata.get('population_total_cases') == 9024 and
            metadata.get('newly_registered') is True and metadata.get('historical_reference') is False and
            set(document['cases']) == set(selected_ids()),
            'Prospective reference does not cover exactly the final752')
    return document


def fresh_output(config):
    output = Path(config['output'])
    require(not output.is_symlink() and (not output.exists() or (output.is_dir() and not any(output.iterdir()))),
            'Fresh H3 execution root is not empty; no imports or silent retry')


def preflight(config, *, route_owned=False):
    source_guard(config)
    root = Path(config['queue_root'])
    if (root / 'STOP').exists():
        return dict(state='held_stop', reason='Explicit queue STOP remains')
    gate = h1_gate(route_owned=route_owned)
    if gate['state'] != 'eligible':
        return gate
    predecessor_idle()
    budget = disk_budget(config)
    if not budget['disk_ready']:
        return dict(state='waiting_disk', **budget)
    reference(config)
    fresh_output(config)
    return dict(**gate, **budget)


def wrapper_command(config, limit):
    require(limit in (PREFLIGHT, TOTAL - PREFLIGHT), 'Unreviewed stage size')
    return ['bash', str(RUNNER / 'run_julia.sh'), config['wrapper_path'], '--hydrophone', '3', '--rate', '1/2',
            '--output', config['output'], '--source-commit', SOURCE, '--case-start', str(FIRST), '--case-end', str(LAST),
            '--max-new-cases', str(limit)]


def names(path):
    path = Path(path)
    require(path.is_dir() and not path.is_symlink(), f'Missing/unsafe checkpoint directory: {path}')
    result = set()
    for item in path.iterdir():
        require(item.is_file() and not item.is_symlink(), f'Unsafe checkpoint member: {item}')
        result.add(item.name)
    return result


def verify_readback(receipt, state_sha):
    require(receipt.get('saved_state_readback_verified') is True and
            receipt.get('state_readback_sha256') == receipt.get('state_sha256') == state_sha and
            receipt.get('input_identity', {}).get('state_roundtrip_verified_before_payload_scoring') is True,
            'Verified lossless saved-state readback before payload scoring is missing or differs')


def preflight_resources(config):
    root, output = Path(config['queue_root']), Path(config['output'])
    measurement = root / 'preflight-peak-rss-kib.txt'
    require(measurement.is_file() and not measurement.is_symlink(), 'Missing preflight peak-memory measurement')
    raw = measurement.read_text().strip()
    require(raw.isdecimal(), 'Invalid preflight peak-memory measurement')
    peak = int(raw) * 1024
    sizes = {case_id: (output / 'states' / (case_id + '.jls')).stat().st_size
             for case_id in selected_ids()[:PREFLIGHT]}
    require(0 < peak < 3500 * 1024**2, 'Preflight peak memory exceeds the service budget')
    require(all(0 < size <= CASE_BYTES for size in sizes.values()), 'Preflight retained state exceeds the per-case disk budget')
    budget = disk_budget(config, TOTAL - PREFLIGHT)
    require(budget['disk_ready'], 'Preflight leaves insufficient disk for production and the reserve')
    return dict(peak_rss_bytes=peak, measurement_sha256=sha(measurement),
                retained_state_bytes=sizes, production_disk_budget=budget)


def audit_output(config, count, *, completed):
    source_guard(config)
    output = Path(config['output'])
    for name in ('STOP', 'failure.toml', 'worker.lock'):
        require(not (output / name).exists(), f'Preserved worker stop/failure blocks promotion: {name}')
    refs = reference(config)['cases']
    ids = selected_ids()
    require(type(count) is int and 0 < count <= TOTAL, 'Wrong checkpoint count')
    selected = ids[:count]
    for folder, suffix in (('cases', '.toml'), ('case_completion', '.toml'), ('states', '.jls')):
        require(names(output / folder) == {i + suffix for i in selected}, 'Missing/foreign/orphan H3 checkpoint')
    run = read_toml(output / 'run.toml')
    require(run.get('source_commit') == SOURCE and run.get('hydrophone') == 3 and run.get('rate') == '1/2' and
            run.get('case_start') == FIRST and run.get('case_end') == LAST and run.get('total_cases') == TOTAL and
            run.get('case_ids') == ids and run.get('iterations') == 50 and run.get('early_stop_on_accepted') is False and
            run.get('population_complete') is False, 'H3 durable scientific registration differs')
    for label, entry in run['sources'].items():
        require(sha(entry['path']) == entry['sha256'] == sha(safe_child(output, entry['snapshot'])),
                f'H3 live/snapshot source changed: {label}')
    run_sha = sha(output / 'run.toml')
    inventory = {}
    for index, case_id in enumerate(selected, FIRST):
        receipt_path = output / 'cases' / (case_id + '.toml')
        marker_path = output / 'case_completion' / (case_id + '.toml')
        receipt, marker = read_toml(receipt_path), read_toml(marker_path)
        state = safe_child(output, receipt['state_path'])
        require(state == output / 'states' / (case_id + '.jls'), 'Wrong saved-state location')
        receipt_sha, marker_sha, state_sha = sha(receipt_path), sha(marker_path), sha(state)
        verify_readback(receipt, state_sha)
        require(receipt.get('status') == 'complete' and receipt.get('case_id') == marker.get('case_id') == case_id and
                receipt.get('population_case_index') == marker.get('population_case_index') == index and
                receipt.get('source_commit') == SOURCE and receipt.get('rate') == '1/2' and
                receipt.get('run_sha256') == marker.get('run_sha256') == run_sha and
                receipt.get('iterations_run') == 50 and receipt.get('numerical_status') == 'passed' and
                receipt.get('known_bits_valid') is True and receipt.get('state_persisted_before_payload_scoring') is True and
                marker.get('receipt_sha256') == receipt_sha and marker.get('state_sha256') == receipt.get('state_sha256') == state_sha,
                'H3 receipt/marker/state or numerical authentication differs')
        actual, expected = receipt['input_identity'], refs[case_id]
        require(actual.get('canonical_five_hashes_agree') is True and actual.get('reference_match') is True and
                actual.get('prospective_new_inputs') is True and
                actual.get('historical_reference_equivalence_claimed') is False and
                all(actual.get(k) == expected[k] for k in FIVE) and
                all(actual.get(k) == expected[k] for k in ('configuration', 'snapshot', 'payload_seed', 'noise_seed', 'payload_bits')) and
                actual.get('case_id') == case_id and actual.get('hydrophone') == 3,
                'H3 canonical physical five-hash/coordinate gate differs')
        for key, value in config.get('required_input_identity', {}).items():
            require(actual.get(key) == value, f'H3 canonical bundle identity differs: {key}')
        configuration = receipt['configuration']
        require(configuration.get('formula') == '2log1p(E/2)' and configuration.get('weight_formula') == '2/(2+E)' and
                configuration.get('iterations') == 50 and configuration.get('early_stop_on_accepted') is False,
                'S2-log cost or update budget changed')
        inventory[case_id] = dict(receipt_sha256=receipt_sha, marker_sha256=marker_sha, state_sha256=state_sha)
    progress = read_toml(output / 'progress.toml')
    require(progress.get('completed_cases') == count and progress.get('total_cases') == TOTAL and
            progress.get('case_start') == FIRST and progress.get('case_end') == LAST and
            progress.get('source_commit') == SOURCE and progress.get('hydrophone') == 3 and progress.get('rate') == '1/2' and
            progress.get('status') == ('complete' if completed else 'paused') and
            progress.get('new_cases_this_execution') == (TOTAL - PREFLIGHT if completed else PREFLIGHT),
            'H3 stage progress differs from its exact execution boundary')
    result = dict(status='passed', count=count, run_sha256=run_sha, progress_sha256=sha(output / 'progress.toml'),
                  state_hashes_checked=True, canonical_five_hashes_checked=True, cases=inventory)
    if completed:
        completion, summary = read_toml(output / 'completion.toml'), read_toml(output / 'summary.toml')
        require(all(d.get('status') == 'complete' and d.get('completed_cases') == d.get('total_cases') == TOTAL and
                    d.get('case_start') == FIRST and d.get('case_end') == LAST and d.get('hydrophone') == 3 and
                    d.get('source_commit') == SOURCE and d.get('rate') == '1/2' and d.get('run_sha256') == run_sha and
                    d.get('population_complete') is False for d in (completion, summary)) and
                completion.get('summary_sha256') == sha(output / 'summary.toml') and
                summary.get('case_receipt_sha256') == {k: v['receipt_sha256'] for k, v in inventory.items()},
                'H3 completion/summary inventory differs')
        result.update(completion_sha256=sha(output / 'completion.toml'), summary_sha256=sha(output / 'summary.toml'))
    else:
        require(not (output / 'completion.toml').exists(), 'Two-case preflight must not claim range completion')
    return result


def owns_route():
    require(ROUTE.is_file() and not ROUTE.is_symlink(), 'Missing/unsafe numerical route lock')
    inode, pid = str(ROUTE.stat().st_ino), str(os.getpid())
    require(any(len(p) >= 6 and p[1] == 'FLOCK' and p[3] == 'WRITE' and p[4] == pid and
                p[5].rsplit(':', 1)[-1] == inode for p in (s.split() for s in Path('/proc/locks').read_text().splitlines())),
            'This guard must own the numerical route lock')


def verify_launch(config, stage, launch):
    limit = PREFLIGHT if stage == 'preflight' else TOTAL - PREFLIGHT
    require(stage in ('preflight', 'production') and launch.get('stage') == stage and
            launch.get('config_sha256') == config['_config_sha256'] and launch.get('source_commit') == SOURCE and
            launch.get('command') == wrapper_command(config, limit) and launch.get('max_new_cases') == limit and
            launch.get('initial_cases') == (0 if stage == 'preflight' else PREFLIGHT), 'Stage launch identity changed')


def execute_guard(config, stage):
    source_guard(config)
    owns_route()
    root = Path(config['queue_root'])
    launch = read_json(root / (stage + '-launch.json'))
    verify_launch(config, stage, launch)
    gate = h1_gate(route_owned=True)
    predecessor_idle()
    require(gate['state'] == 'eligible' and gate['h1_terminal_sha256'] == launch['h1_terminal_sha256'],
            'H1 prerequisite changed at locked handoff')
    remaining = PREFLIGHT if stage == 'preflight' else TOTAL - PREFLIGHT
    require(disk_budget(config, TOTAL if stage == 'preflight' else remaining)['disk_ready'],
            'Insufficient disk for the complete registered execution')
    if stage == 'preflight':
        fresh_output(config)
    else:
        saved = read_json(root / 'preflight-passed.json')
        require(sha(root / 'preflight-passed.json') == launch.get('preflight_receipt_sha256') and
                audit_output(config, PREFLIGHT, completed=False) == saved['audit'], 'Frozen two-case preflight changed')
    require(not (root / 'STOP').exists(), 'Queue stopped before decoder launch')
    atomic_json(root / (stage + '-guard-passed.json'), dict(status='passed', checked_utc=utc(), stage=stage,
                config_sha256=config['_config_sha256'], launch_sha256=sha(root / (stage + '-launch.json')),
                h1_terminal_sha256=gate['h1_terminal_sha256'], route_owned_by_this_process=True))
    environment = dict(os.environ)
    environment.update(config['environment'])
    environment.update(JULIA_PKG_OFFLINE='true', JULIA_PKG_PRECOMPILE_AUTO='0', JULIA_NUM_THREADS='1',
                       OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1', FFTW_NUM_THREADS='1', MALLOC_ARENA_MAX='2')
    os.execvpe(launch['command'][0], launch['command'], environment)


@contextmanager
def queue_lock(root):
    with (Path(root) / 'queue.lock').open('a+') as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            yield False
            return
        try:
            yield True
        finally:
            fcntl.flock(stream, fcntl.LOCK_UN)


@contextmanager
def stop_guard(config):
    root = Path(config['queue_root'])
    requested = dict(stop=False, child_started=False)
    def stop(signum, _frame):
        requested['stop'] = True
        for path in (root / 'STOP', Path(config['output']) / 'STOP'):
            if path.parent.exists() and (path.parent == root or requested['child_started']):
                with path.open('a', encoding='utf-8') as stream:
                    stream.write(f'Queue signal {signum} at {utc()}\n')
                    stream.flush()
                    os.fsync(stream.fileno())
        atomic_json(root / 'cancelled.json', dict(state='cancel_requested', signal=signum, updated_utc=utc(),
                    automatic_retry_authorized=False), replace=True)
    previous = {sig: signal.signal(sig, stop) for sig in (signal.SIGTERM, signal.SIGINT)}
    try:
        yield requested
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)


def run_stage(config, stage, gate, requested, *, preflight_sha=None):
    root = Path(config['queue_root'])
    limit = PREFLIGHT if stage == 'preflight' else TOTAL - PREFLIGHT
    launch = dict(stage=stage, launch_id=str(uuid.uuid4()), created_utc=utc(), queue_id=config['queue_id'],
                  authorization=config['authorization'], config_sha256=config['_config_sha256'], source_commit=SOURCE,
                  max_new_cases=limit, initial_cases=0 if stage == 'preflight' else PREFLIGHT,
                  command=wrapper_command(config, limit), h1_terminal_sha256=gate['h1_terminal_sha256'],
                  preflight_receipt_sha256=preflight_sha, automatic_retry_authorized=False)
    require(not requested['stop'], 'Queue stopped before durable stage launch')
    atomic_json(root / (stage + '-launch.json'), launch)
    command = ['/usr/bin/time', '-f', '%M', '-o', str(root / (stage + '-peak-rss-kib.txt')),
               '/usr/bin/flock', '-n', '-E', '75', '--no-fork', str(ROUTE), sys.executable, '-B',
               str(Path(__file__).resolve()), '--execute-guard', '--stage', stage, '--config', config['_config_path'],
               '--config-sha256', config['_config_sha256']]
    requested['child_started'] = True
    with (root / (stage + '-worker.log')).open('xb', buffering=0) as log:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, check=False)
    require(result.returncode == 0, f'{stage} guard/Julia exited {result.returncode}; no automatic retry')
    require(not requested['stop'] and not (root / 'STOP').exists(), 'Explicit stop remains; hold without retry')
    return launch


def run_once(config):
    root = Path(config['queue_root'])
    root.mkdir(parents=True, exist_ok=True)
    with queue_lock(root) as acquired, stop_guard(config) as requested:
        if not acquired:
            return dict(state='waiting_queue_lock')
        if (root / 'launch.json').exists():
            if (root / 'terminal.json').exists():
                terminal = read_json(root / 'terminal.json')
                require(terminal.get('config_sha256') == config['_config_sha256'], 'Foreign consumed terminal')
                return terminal
            return dict(state='held_consumed_launch', reason='One-shot launch already consumed; no automatic retry')
        if (root / 'failure.json').exists() or (root / 'cancelled.json').exists():
            return dict(state='held_failure', reason='Preserved failure/stop needs review')
        try:
            gate = preflight(config)
            if gate['state'] != 'eligible':
                atomic_json(root / 'status.json', dict(updated_utc=utc(), **gate), replace=True)
                return gate
            launch = dict(schema_version=1, launch_id=str(uuid.uuid4()), state='launching', created_utc=utc(),
                          config_sha256=config['_config_sha256'], queue_id=config['queue_id'], authorization=config['authorization'],
                          source_commit=SOURCE, hydrophone=3, rate='1/2', case_start=FIRST, case_end=LAST, total_cases=TOTAL,
                          automatic_retry_authorized=False, **{k: v for k, v in gate.items() if k != 'state'})
            atomic_json(root / 'launch.json', launch)
            first = run_stage(config, 'preflight', gate, requested)
            first_audit = audit_output(config, PREFLIGHT, completed=False)
            resources = preflight_resources(config)
            atomic_json(root / 'preflight-passed.json', dict(status='passed', checked_utc=utc(), worker_exit_code=0,
                        config_sha256=config['_config_sha256'], launch_sha256=sha(root / 'launch.json'),
                        stage_launch_sha256=sha(root / 'preflight-launch.json'), resources=resources, audit=first_audit))
            preflight_sha = sha(root / 'preflight-passed.json')
            # Production is a distinct durable stage; a failure/lock race cannot
            # consume the validated preflight cases or trigger a retry.
            run_stage(config, 'production', gate, requested, preflight_sha=preflight_sha)
            full_audit = audit_output(config, TOTAL, completed=True)
            require(sha(root / 'preflight-passed.json') == preflight_sha and
                    all(full_audit['cases'].get(i) == proof for i, proof in first_audit['cases'].items()) and
                    full_audit['run_sha256'] == first_audit['run_sha256'], 'Two preflight states/receipts changed during production')
            final_h1 = h1_gate()
            require(final_h1['state'] == 'eligible' and final_h1['h1_terminal_sha256'] == gate['h1_terminal_sha256'],
                    'H1 prerequisite evidence changed during H3 execution')
            source_guard(config)
            atomic_json(root / 'final-audit.json', full_audit)
            terminal = dict(state='complete', updated_utc=utc(), worker_exit_code=0, source_commit=SOURCE,
                            config_sha256=config['_config_sha256'], hydrophone=3, rate='1/2', case_start=FIRST, case_end=LAST,
                            completed_cases=TOTAL, new_cases=TOTAL, imported_cases=0, reused_preflight_cases=PREFLIGHT,
                            production_new_cases=TOTAL - PREFLIGHT, population_complete=False,
                            preserved_prefix_cases=8272, combined_h3_cases=9024, pending_cases=0,
                            aggregate_population_complete=True, prospective_new_inputs=True,
                            historical_reference_equivalence_claimed=False, pending_reason='',
                            state_hashes_checked=True, canonical_five_hashes_checked=True,
                            lossless_state_readback_before_scoring_verified=True,
                            local_full_state_hash_scope='New final752 fully hashed; prefix8272 preserved without reruns',
                            preservation_proof_sha256=config['preservation_proof_sha256'],
                            full_audit_sha256=sha(root / 'final-audit.json'), preflight_receipt_sha256=preflight_sha,
                            run_sha256=full_audit['run_sha256'], h1_terminal_sha256=gate['h1_terminal_sha256'],
                            automatic_retry_authorized=False)
            atomic_json(root / 'terminal.json', terminal)
            atomic_json(root / 'status.json', terminal, replace=True)
            return terminal
        except Exception as error:
            failed = dict(state='held_failure', updated_utc=utc(), error=f'{type(error).__name__}: {error}',
                          automatic_retry_authorized=False)
            if not (root / 'failure.json').exists():
                atomic_json(root / 'failure.json', failed)
            atomic_json(root / 'status.json', failed, replace=True)
            raise


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    for mode in ('check-only', 'run-once', 'execute-guard', 'wait-and-run'):
        action.add_argument('--' + mode, action='store_true')
    parser.add_argument('--stage', choices=('preflight', 'production'))
    parser.add_argument('--config', required=True, type=Path)
    parser.add_argument('--config-sha256', required=True)
    args = parser.parse_args(argv)
    try:
        while True:
            config = load_config(args.config, args.config_sha256)
            if args.execute_guard:
                require(args.stage is not None, 'An explicit guard stage is required')
                execute_guard(config, args.stage)
                return 0
            result = preflight(config) if args.check_only else run_once(config)
            print(json.dumps({k: v for k, v in result.items() if not isinstance(v, (dict, list))}, sort_keys=True), flush=True)
            if args.wait_and_run and result['state'] in WAITING:
                time.sleep(20)
                continue
            return 0 if result['state'] == 'complete' or result['state'] in WAITING or result['state'] == 'eligible' else 1
    except Exception as error:
        print(f'H3 takeover queue: {type(error).__name__}: {error}', file=sys.stderr, flush=True)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())

