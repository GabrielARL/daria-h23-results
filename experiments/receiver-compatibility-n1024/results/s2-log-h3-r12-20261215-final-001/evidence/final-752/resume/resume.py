#!/usr/bin/env python3.11
"""Reviewed metadata-repair continuation002; preserve438, compute only final314."""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import tomllib

HERE = Path(__file__).resolve().parent
CONTROL = HERE / 'control'
PRIOR = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001')
OUTPUT = PRIOR / 'output'
OLD_SERVICE = 'daria-s2log-r12-h3-final752-20261215-001.service'
PRIOR_SCRIPT_SHA = '2f11c907a0305815c8e6b5e4e9e50dec2074c164ea0a771f236a30fb52cbc835'
PRIOR_CONFIG_SHA = 'ff7469328f5359e4aa75b5fc84fe1a27faf191fa5e51b6972e9a03d5926b952c'
RUN_SHA = '247616fd7e65f1c5a66d8bb0a388711ee0a3a8e054bef2c30de6edff994133eb'
SOURCE = '6840bb2a8076d50f799940da3f5107b42b555b0c'
AUTHORIZATION = 'H3-R12-FINAL752-RESUME-20261215-002'
FAILED = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-resume-20261215-001')
FAILED_SERVICE = 'daria-s2log-r12-h3-final752-resume-20261215-001.service'
REPAIR_PROOF = HERE / 'metadata-repair-proof.json'
FROZEN_WORKTREE = Path('/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213')
FAILED_PINS = {
    'resume.py': '4c0a8ed81019c91bc0ad66a91f9bee38c55906affb63c62dc80ee513ea18103a',
    'resume_final752.jl': '921590bc81575c823802cccc5bbfe8ef3b8451638aacbb1bce4d3041fd968513',
    'config.json': 'ecf2019de0d07546441ebbc47b08a744117c77538cb9de4be97cfebdedeb6bdb',
    'resume-authorization.toml': 'fca07a47159b7865535569da103983936f1af285075d42fdd4936df4dbaa5e2e',
    'control/baseline.json': '1fe6ffb0c153a8a9835211910a71083ac921d1074c5cb06bebc92e6795a1e32b',
    'control/launch.json': '5bdfd5fb62b67c331b69193f82a237027737661c9af5791f0afdf4c001f4e9b6',
    'control/guard-passed.json': 'fe7470b833d352d5bafb6992d773b31611945944d2b1ef3a412fce5d9e14abf6',
    'control/failure.json': '5e0ed857d40238ee547bd1a04fbea6f88baf21d5e1baf6231632f48db914418b',
    'control/failure.toml': 'bd0010a54f1f6f394bc8012331cd97ab016ede0f64370a72fd69c7de9be97f84',
    'control/worker.log': 'e2dca785ab0c354a4cec1f18a5ebb29df8c93dd9acf9d837370b38e3bc98bb30',
    'control/archived-output-STOP': 'e99b855e50ede492aebd5660a917e35c38bf73d8d1dbbc73bf7f02de678ecfce',
}
INITIAL, TOTAL, MAX_NEW, PREFIX = 438, 752, 314, 8272
ROUTE = Path('/tmp/jadejcade-r3-exclusive.lock')
RESERVE, HEADROOM, CASE_BYTES = 10 * 1024**3, 100 * 1024**2, 4_500_000
_prior = None


class IntegrityError(RuntimeError):
    pass


def require(ok, message):
    if not ok:
        raise IntegrityError(message)


def utc():
    return datetime.now(timezone.utc).isoformat()


def sha(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink(), f'Missing/unsafe file: {path}')
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text())


def read_toml(path):
    with Path(path).open('rb') as stream:
        return tomllib.load(stream)


def prior():
    global _prior
    require(sha(PRIOR / 'queue_final752.py') == PRIOR_SCRIPT_SHA, 'Original supervisor changed')
    if _prior is None:
        spec = importlib.util.spec_from_file_location('frozen_h3_final752', PRIOR / 'queue_final752.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        require(module.FIRST == 8273 and module.LAST == 9024 and module.TOTAL == TOTAL and module.PREFLIGHT == 2,
                'Original scientific interval changed')
        _prior = module
    return _prior


def atomic_json(path, value, *, replace=False):
    return prior().atomic_json(path, value, replace=replace)


def old_config():
    return prior().load_config(PRIOR / 'config.json', PRIOR_CONFIG_SHA)



def repair_guard(config=None):
    """Verify approved permanent-metadata repair, never mutate the worktree."""
    digest = sha(REPAIR_PROOF)
    if config is not None:
        require(config.get('metadata_repair_proof_path') == str(REPAIR_PROOF) and
                config.get('metadata_repair_proof_sha256') == digest and
                config['source_pins'].get(str(REPAIR_PROOF)) == digest,
                'Missing or changed externally pinned metadata repair proof')
    proof = read_json(REPAIR_PROOF)
    expected = dict(schema_version=1, status='passed', source_commit=SOURCE,
                    original_worktree=str(FROZEN_WORKTREE), original_commit_verified=True,
                    tracked_files_verified=True, permanent_metadata=True, source_files_modified=False)
    require(all(proof.get(k) == v for k, v in expected.items()), 'Metadata repair proof is incomplete')
    def git(*args):
        return subprocess.run(['git', '-c', 'index.threads=1', '-C', str(FROZEN_WORKTREE), *args],
                              check=True, capture_output=True, text=True).stdout.strip()
    require(git('rev-parse', 'HEAD') == SOURCE, 'Repaired Git HEAD differs')
    for field in ('--absolute-git-dir', '--git-common-dir'):
        path = Path(git('rev-parse', field))
        if not path.is_absolute():
            path = FROZEN_WORKTREE / path
        resolved = path.resolve()
        require(resolved.is_dir() and not any(resolved == base or base in resolved.parents
                for base in (Path('/tmp'), Path('/var/tmp'), Path('/dev/shm'))),
                'Repaired Git metadata is still temporary or missing')
    require(not git('diff', '--name-only', 'HEAD', '--'), 'Repaired tracked source content changed')
    return digest


def failed_attempt_guard():
    """Authenticate failed001 and its archived STOP; no clearing or retrying it."""
    for relative, digest in FAILED_PINS.items():
        require(sha(FAILED / relative) == digest, f'Failed001 preserved evidence changed: {relative}')
    baseline = read_json(FAILED / 'control/baseline.json')
    launch, guard = (read_json(FAILED / 'control' / name) for name in ('launch.json', 'guard-passed.json'))
    failure, detail = read_json(FAILED / 'control/failure.json'), read_toml(FAILED / 'control/failure.toml')
    require(baseline.get('status') == 'verified_paused438' and baseline.get('initial_cases') == INITIAL and
            baseline.get('remaining_cases') == MAX_NEW and baseline.get('run_sha256') == RUN_SHA and
            baseline.get('audit', {}).get('count') == INITIAL and
            baseline.get('original_output_stop_sha256') == FAILED_PINS['control/archived-output-STOP'],
            'Failed001 is not the authenticated438 continuation')
    require(launch.get('config_sha256') == FAILED_PINS['config.json'] and
            launch.get('baseline_sha256') == FAILED_PINS['control/baseline.json'] and
            launch.get('initial_cases') == INITIAL and launch.get('max_new_cases') == MAX_NEW and
            launch.get('automatic_retry_authorized') is False and
            guard.get('status') == 'passed' and guard.get('route_owned_by_this_process') is True and
            guard.get('config_sha256') == FAILED_PINS['config.json'] and
            guard.get('launch_sha256') == FAILED_PINS['control/launch.json'] and
            guard.get('baseline_sha256') == FAILED_PINS['control/baseline.json'] and
            guard.get('archived_output_stop_sha256') == FAILED_PINS['control/archived-output-STOP'],
            'Failed001 launch/guard/archive causal chain differs')
    log = (FAILED / 'control/worker.log').read_text()
    require(failure.get('state') == 'held_failure' and failure.get('automatic_retry_authorized') is False and
            failure.get('error') == 'IntegrityError: Continuation worker exited1; no automatic retry' and
            detail.get('status') == 'failed' and detail.get('automatic_retry') is False and
            detail.get('initial_cases') == INITIAL and detail.get('max_new_cases') == MAX_NEW and
            detail.get('wrapper_sha256') == FAILED_PINS['resume_final752.jl'] and
            'rev-parse HEAD' in detail.get('error', '') and 'ProcessExited(128)' in detail.get('error', '') and
            'fatal: not a git repository: /tmp/' in log and 'source_guard()' in log and
            'run_final752.jl:135' in log and 'CASE_COMPLETE' not in log,
            'Failed001 was not the reviewed pre-solve Git startup failure')
    require(not (FAILED / 'control/terminal.json').exists() and
            not (FAILED / 'control/final-audit.json').exists(), 'Failed001 has a conflicting terminal result')
    return dict(failed_attempt_root=str(FAILED), files_sha256=dict(FAILED_PINS),
                reviewed_cause='missing_temporary_git_metadata_before_receiver_solve',
                new_receiver_solves=0)


def verify_archived_stop(config=None):
    """The original STOP already moved in001;002 only authenticates that history."""
    baseline = read_json(FAILED / 'control/baseline.json')
    require(not (OUTPUT / 'STOP').exists() and not (OUTPUT / 'STOP').is_symlink(),
            'A new output STOP is present; no automatic reopening')
    digest = sha(FAILED / 'control/archived-output-STOP')
    require(digest == FAILED_PINS['control/archived-output-STOP'] == baseline['original_output_stop_sha256'],
            'Previously archived original STOP differs')
    require(not (CONTROL / 'archived-output-STOP').exists(),
            'Attempt002 must not recreate or replace the preserved001 STOP archive')
    return digest

def disk_budget(config=None, remaining=MAX_NEW):
    require(type(remaining) is int and 0 <= remaining <= MAX_NEW, 'Wrong remaining case budget')
    stat = os.statvfs(HERE)
    available = stat.f_bavail * stat.f_frsize
    required = RESERVE + HEADROOM + remaining * CASE_BYTES
    return dict(free_bytes=available, required_bytes=required, reserve_bytes=RESERVE,
                remaining_new_cases=remaining, disk_ready=available >= required)


def prior_idle():
    unit = subprocess.run(['systemctl', '--user', 'show', OLD_SERVICE, '-p', 'LoadState', '-p', 'ActiveState'],
                          check=False, capture_output=True, text=True)
    fields = dict(line.split('=', 1) for line in unit.stdout.splitlines() if '=' in line)
    require(fields.get('LoadState') in ('loaded', 'not-found') and fields.get('ActiveState') in ('inactive', 'failed'),
            'Original service has not stopped')
    require(prior().lock_available(OUTPUT / 'worker.lock'), 'Original worker lock is held')
    unit = subprocess.run(['systemctl', '--user', 'show', FAILED_SERVICE, '-p', 'LoadState', '-p', 'ActiveState'],
                          check=False, capture_output=True, text=True)
    fields = dict(line.split('=', 1) for line in unit.stdout.splitlines() if '=' in line)
    require(fields.get('LoadState') in ('loaded', 'not-found') and fields.get('ActiveState') in ('inactive', 'failed'),
            'Failed001 service has not stopped')
    for name in ('control/failure.json', 'control/failure.toml', 'output/failure.toml', 'output/completion.toml'):
        require(not (PRIOR / name).exists(), f'Failure or completion needs review: {name}')
    for proc in Path('/proc').iterdir():
        if not proc.name.isdecimal():
            continue
        try:
            command = (proc / 'cmdline').read_bytes().split(b'\0')
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
        require(not (command and b'julia' in command[0] and any((str(PRIOR).encode() in arg or str(FAILED).encode() in arg) for arg in command)),
                'A prior Julia worker remains alive')


def checkpoint_audit(count, *, completed=False):
    """Hash every retained state and validate its receipt, identity and marker."""
    q, config = prior(), old_config()
    q.source_guard(config)
    require(type(count) is int and INITIAL <= count <= TOTAL, 'Invalid authenticated checkpoint count')
    require(count == TOTAL if completed else count == INITIAL, 'Wrong continuation boundary')
    ids, refs = q.selected_ids(), q.reference(config)['cases']
    run = read_toml(OUTPUT / 'run.toml')
    require(sha(OUTPUT / 'run.toml') == RUN_SHA, 'Original run registration changed')
    expected = dict(source_commit=SOURCE, hydrophone=3, rate='1/2', case_start=8273, case_end=9024,
                    total_cases=TOTAL, case_ids=ids, iterations=50, early_stop_on_accepted=False, population_complete=False)
    require(all(run.get(k) == v for k, v in expected.items()), 'Scientific run scope differs')
    for label, entry in run['sources'].items():
        require(sha(entry['path']) == entry['sha256'] == sha(q.safe_child(OUTPUT, entry['snapshot'])),
                f'Frozen source/snapshot changed: {label}')
    for directory, suffix in (('cases', '.toml'), ('case_completion', '.toml'), ('states', '.jls')):
        require(q.names(OUTPUT / directory) == {id + suffix for id in ids[:count]}, 'Foreign or incomplete checkpoint')
    inventory, state_bytes = {}, 0
    for index, id in enumerate(ids[:count], 8273):
        receipt_path, marker_path = OUTPUT / 'cases' / (id + '.toml'), OUTPUT / 'case_completion' / (id + '.toml')
        receipt, marker = read_toml(receipt_path), read_toml(marker_path)
        state = q.safe_child(OUTPUT, receipt['state_path'])
        require(state == OUTPUT / 'states' / (id + '.jls'), 'Saved state path changed')
        receipt_sha, marker_sha, state_sha = sha(receipt_path), sha(marker_path), sha(state)
        q.verify_readback(receipt, state_sha)
        require(receipt.get('status') == 'complete' and receipt.get('case_id') == marker.get('case_id') == id and
                receipt.get('population_case_index') == marker.get('population_case_index') == index and
                receipt.get('source_commit') == SOURCE and receipt.get('rate') == '1/2' and
                receipt.get('run_sha256') == marker.get('run_sha256') == RUN_SHA and
                receipt.get('iterations_run') == 50 and receipt.get('numerical_status') == 'passed' and
                receipt.get('known_bits_valid') is True and receipt.get('state_persisted_before_payload_scoring') is True and
                receipt.get('state_sha256') == marker.get('state_sha256') == state_sha and
                marker.get('receipt_sha256') == receipt_sha, 'Receipt, marker, state or numerical gate differs')
        actual, expected = receipt['input_identity'], refs[id]
        require(actual.get('canonical_five_hashes_agree') is True and actual.get('reference_match') is True and
                actual.get('prospective_new_inputs') is True and actual.get('historical_reference_equivalence_claimed') is False and
                actual.get('case_id') == id and actual.get('hydrophone') == 3 and
                all(actual.get(k) == expected[k] for k in q.FIVE + ('configuration', 'snapshot', 'payload_seed', 'noise_seed', 'payload_bits')),
                'Canonical physical input identity differs')
        for key, value in config['required_input_identity'].items():
            require(actual.get(key) == value, f'Input provenance differs: {key}')
        configuration = receipt['configuration']
        require(configuration.get('formula') == '2log1p(E/2)' and configuration.get('weight_formula') == '2/(2+E)' and
                configuration.get('iterations') == 50 and configuration.get('early_stop_on_accepted') is False,
                'Frozen loss or update schedule changed')
        inventory[id] = dict(receipt_sha256=receipt_sha, marker_sha256=marker_sha, state_sha256=state_sha)
        state_bytes += state.stat().st_size
    progress = read_toml(OUTPUT / 'progress.toml')
    expected = dict(completed_cases=count, total_cases=TOTAL, case_start=8273, case_end=9024,
                    hydrophone=3, rate='1/2', source_commit=SOURCE, population_complete=False, imported_cases=0,
                    status='complete' if completed else 'paused', new_cases_this_execution=MAX_NEW if completed else 436)
    require(all(progress.get(k) == v for k, v in expected.items()), 'Progress and authenticated inventory differ')
    result = dict(status='passed', count=count, run_sha256=RUN_SHA, progress_sha256=sha(OUTPUT / 'progress.toml'),
                  state_hashes_checked=True, canonical_five_hashes_checked=True, state_bytes_rehashed=state_bytes, cases=inventory)
    if completed:
        completion, summary = read_toml(OUTPUT / 'completion.toml'), read_toml(OUTPUT / 'summary.toml')
        require(all(d.get('status') == 'complete' and d.get('completed_cases') == d.get('total_cases') == TOTAL and
                    d.get('run_sha256') == RUN_SHA and d.get('source_commit') == SOURCE and
                    d.get('case_start') == 8273 and d.get('case_end') == 9024 and d.get('population_complete') is False
                    for d in (completion, summary)) and completion['summary_sha256'] == sha(OUTPUT / 'summary.toml') and
                summary['case_receipt_sha256'] == {k: v['receipt_sha256'] for k, v in inventory.items()}, 'Completion summary differs')
        result.update(completion_sha256=sha(OUTPUT / 'completion.toml'), summary_sha256=sha(OUTPUT / 'summary.toml'))
    return result


def create_baseline():
    """Generate immutable audit evidence; never modify any scientific artifact."""
    CONTROL.mkdir(parents=True, exist_ok=True)
    with locks():
        prior_idle()
        failed = failed_attempt_guard()
        repair_sha = repair_guard()
        archive_sha = verify_archived_stop()
        require(not (CONTROL / 'baseline.json').exists(), 'A reviewed baseline already exists')
        audit = checkpoint_audit(INITIAL)
        original = read_json(FAILED / 'control/baseline.json')
        require(audit == original['audit'], 'Failed001 changed or added scientific checkpoints')
        baseline = dict(schema_version=1, status='verified_paused438', checked_utc=utc(),
                        prior_failed_attempt=failed, metadata_repair_proof_sha256=repair_sha,
                        original_baseline_sha256=FAILED_PINS['control/baseline.json'],
                        source_commit=SOURCE, run_sha256=RUN_SHA, initial_cases=INITIAL, remaining_cases=MAX_NEW,
                        preserved_prefix_cases=PREFIX, combined_h3_cases=PREFIX + INITIAL,
                        full_state_hashes_verified=True, audit=audit,
                        original_control_stop_sha256=sha(PRIOR / 'control/STOP'),
                        original_cancelled_sha256=sha(PRIOR / 'control/cancelled.json'),
                        original_output_stop_sha256=archive_sha,
                        original_config_sha256=sha(PRIOR / 'config.json'))
        atomic_json(CONTROL / 'baseline.json', baseline)
        return dict(status=baseline['status'], cases=INITIAL, remaining_cases=MAX_NEW,
                    state_bytes_rehashed=audit['state_bytes_rehashed'], baseline_sha256=sha(CONTROL / 'baseline.json'))


def source_guard(config):
    require(sha(config['_config_path']) == config['_config_sha256'], 'Resume configuration changed')
    require(sha(__file__) == config['script_sha256'] and sha(HERE / 'test_resume.py') == config['test_sha256'],
            'Reviewed resume controller/tests changed')
    for path, digest in config['source_pins'].items():
        require(sha(path) == digest, f'Pinned resume evidence changed: {path}')
    repair_guard(config)
    failed_attempt_guard()
    q, old = prior(), old_config()
    q.source_guard(old)
    baseline = read_json(CONTROL / 'baseline.json')
    require(baseline.get('status') == 'verified_paused438' and baseline.get('initial_cases') == INITIAL and
            baseline.get('remaining_cases') == MAX_NEW and baseline.get('run_sha256') == RUN_SHA and
            baseline.get('preserved_prefix_cases') == PREFIX and baseline.get('full_state_hashes_verified') is True and
            baseline.get('metadata_repair_proof_sha256') == sha(REPAIR_PROOF) and
            baseline.get('original_baseline_sha256') == FAILED_PINS['control/baseline.json'] and
            baseline.get('prior_failed_attempt', {}).get('files_sha256') == FAILED_PINS,
            'Authenticated paused baseline differs')
    authorization = read_toml(HERE / 'resume-authorization.toml')
    expected = dict(schema_version=1, authorization=AUTHORIZATION, source_commit=SOURCE, initial_cases=INITIAL,
                    max_new_cases=MAX_NEW, total_cases=TOTAL, output=str(OUTPUT), baseline_path=str(CONTROL / 'baseline.json'),
                    baseline_sha256=sha(CONTROL / 'baseline.json'), resume_wrapper_sha256=sha(HERE / 'resume_final752.jl'),
                    metadata_repair_proof_path=str(REPAIR_PROOF), metadata_repair_proof_sha256=sha(REPAIR_PROOF),
                    failed_attempt_root=str(FAILED), failed_baseline_sha256=FAILED_PINS['control/baseline.json'])
    require(all(authorization.get(k) == v for k, v in expected.items()), 'Explicit continuation authorization differs')
    for relative, key in (('control/STOP', 'original_control_stop_sha256'), ('control/cancelled.json', 'original_cancelled_sha256')):
        require(sha(PRIOR / relative) == baseline[key], 'Preserved original stop/cancellation changed')


def load_config(path, digest):
    path = Path(path).resolve()
    require(sha(path) == digest, 'Resume configuration digest differs')
    config = read_json(path)
    require(config.get('schema_version') == 1 and config.get('authorization') == AUTHORIZATION and
            config.get('source_commit') == SOURCE and config.get('initial_cases') == INITIAL and
            config.get('total_cases') == TOTAL and config.get('automatic_failure_retry') is False and
            config.get('max_new_cases') == MAX_NEW and config.get('output') == str(OUTPUT) and
            config.get('queue_root') == str(CONTROL), 'Unapproved continuation assignment')
    config['_config_path'], config['_config_sha256'] = str(path), digest
    required = {str(HERE / name) for name in ('resume_final752.jl', 'test_resume_wrapper_static.py',
                'resume-authorization.toml', 'metadata-repair-proof.json', 'control/baseline.json')}
    require(required.issubset(config['source_pins']), 'Missing frozen resume wrapper or authorization pins')
    source_guard(config)
    return config


def preserved_inventory(config, audit=None):
    baseline = read_json(CONTROL / 'baseline.json')
    inventory = baseline['audit']['cases']
    require(len(inventory) == INITIAL and set(inventory) == set(prior().selected_ids()[:INITIAL]), 'Baseline is not exactly first438')
    for id, entry in inventory.items():
        if audit is not None:
            require(audit['cases'].get(id) == entry, 'Completed checkpoint changed during continuation')
        else:
            for directory, suffix, key in (('cases', '.toml', 'receipt_sha256'), ('case_completion', '.toml', 'marker_sha256'),
                                            ('states', '.jls', 'state_sha256')):
                require(sha(OUTPUT / directory / (id + suffix)) == entry[key], 'Preserved checkpoint changed')
    return inventory


def preflight(config, *, route_owned=False):
    source_guard(config)
    prior_idle()
    gate = prior().h1_gate(route_owned=route_owned)
    if gate['state'] in ('waiting_route', 'waiting_h1'):
        return gate
    require(gate['state'] == 'eligible', f'Numerical route or predecessor not ready: {gate}')
    require(not (CONTROL / 'STOP').exists(), 'Continuation STOP is present')
    require(not any((CONTROL / name).exists() for name in ('failure.json', 'failure.toml', 'cancelled.json')),
            'Continuation failure/stop remains')
    budget = disk_budget(config)
    require(budget['disk_ready'], 'Insufficient space for314 full states and10GiB reserve')
    baseline = read_json(CONTROL / 'baseline.json')
    require(sha(OUTPUT / 'progress.toml') == baseline['audit']['progress_sha256'], 'Paused progress changed before continuation')
    verify_archived_stop(config)
    checked = checkpoint_audit(INITIAL)
    require(checked == baseline['audit'], 'Paused checkpoints differ from reviewed baseline')
    return dict(state='eligible', **budget, authenticated_cases=INITIAL, max_new_cases=MAX_NEW,
                baseline_sha256=sha(CONTROL / 'baseline.json'))


def wrapper_command(config):
    return ['bash', str(prior().RUNNER / 'run_julia.sh'), str(HERE / 'resume_final752.jl'), '--hydrophone', '3',
            '--rate', '1/2', '--output', str(OUTPUT), '--source-commit', SOURCE, '--case-start', '8273',
            '--case-end', '9024', '--max-new-cases', str(MAX_NEW)]


def execute_guard(config):
    prior().owns_route()
    launch = read_json(CONTROL / 'launch.json')
    require(launch.get('config_sha256') == config['_config_sha256'] and launch.get('command') == wrapper_command(config) and
            launch.get('initial_cases') == INITIAL and launch.get('max_new_cases') == MAX_NEW,
            'Durable launch assignment differs')
    gate = preflight(config, route_owned=True)
    require(gate['state'] == 'eligible', 'Locked continuation prerequisites are not eligible')
    archived = verify_archived_stop(config)
    atomic_json(CONTROL / 'guard-passed.json', dict(status='passed', checked_utc=utc(), config_sha256=config['_config_sha256'],
                launch_sha256=sha(CONTROL / 'launch.json'), baseline_sha256=gate['baseline_sha256'],
                archived_output_stop_sha256=archived, archived_stop_attempt='001',
                metadata_repair_proof_sha256=sha(REPAIR_PROOF), failed_attempt_preserved=True,
                route_owned_by_this_process=True))
    environment = dict(os.environ)
    environment.update(old_config()['environment'])
    environment.update(DARIA_H3_RESUME_AUTHORIZATION=str(HERE / 'resume-authorization.toml'),
                       DARIA_H3_RESUME_AUTHORIZATION_SHA256=sha(HERE / 'resume-authorization.toml'))
    os.execvpe(launch['command'][0], launch['command'], environment)


@contextmanager
def locks():
    with (CONTROL / 'queue.lock').open('a+') as new, (PRIOR / 'control/queue.lock').open('a+') as old, \
            (FAILED / 'control/queue.lock').open('a+') as failed:
        for stream in (new, old, failed):
            try:
                fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as error:
                raise IntegrityError('A continuation/original supervisor still owns its lock') from error
        yield


@contextmanager
def stop_guard():
    request = dict(stop=False, child_started=False)
    def stop(number, _frame):
        request['stop'] = True
        receiver_released = request['child_started'] and (CONTROL / 'guard-passed.json').is_file()
        targets = (CONTROL / 'STOP', OUTPUT / 'STOP') if receiver_released else (CONTROL / 'STOP',)
        for target in targets:
            with target.open('a') as stream:
                stream.write(f'Resume signal {number} at {utc()}\n')
                stream.flush()
                os.fsync(stream.fileno())
        atomic_json(CONTROL / 'cancelled.json', dict(state='cancel_requested', signal=number, updated_utc=utc()), replace=True)
    previous = {number: signal.signal(number, stop) for number in (signal.SIGTERM, signal.SIGINT)}
    try:
        yield request
    finally:
        for number, handler in previous.items():
            signal.signal(number, handler)


def run_once(config):
    CONTROL.mkdir(parents=True, exist_ok=True)
    with locks(), stop_guard() as request:
        if (CONTROL / 'launch.json').exists():
            require((CONTROL / 'terminal.json').exists(), 'Consumed continuation launch; no automatic retry')
            result = read_json(CONTROL / 'terminal.json')
            require(result['config_sha256'] == config['_config_sha256'], 'Foreign terminal receipt')
            return result
        try:
            gate = preflight(config)
            if gate['state'] != 'eligible':
                atomic_json(CONTROL / 'status.json', dict(updated_utc=utc(), **gate), replace=True)
                return gate
            launch = dict(schema_version=1, state='launching', created_utc=utc(), authorization=AUTHORIZATION,
                          config_sha256=config['_config_sha256'], source_commit=SOURCE, initial_cases=INITIAL,
                          max_new_cases=MAX_NEW, command=wrapper_command(config), automatic_retry_authorized=False,
                          baseline_sha256=gate['baseline_sha256'], metadata_repair_proof_sha256=sha(REPAIR_PROOF),
                          failed_attempt_baseline_sha256=FAILED_PINS['control/baseline.json'])
            atomic_json(CONTROL / 'launch.json', launch)
            command = ['/usr/bin/time', '-f', '%M', '-o', str(CONTROL / 'peak-rss-kib.txt'), '/usr/bin/flock', '-n',
                       '-E', '75', '--no-fork', str(ROUTE), sys.executable, '-B', str(Path(__file__).resolve()),
                       '--execute-guard', '--config', config['_config_path'], '--config-sha256', config['_config_sha256']]
            require(not request['stop'], 'Stopped before continuation child launch')
            request['child_started'] = True
            with (CONTROL / 'worker.log').open('xb', buffering=0) as log:
                result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, check=False)
            require(result.returncode == 0, f'Continuation worker exited{result.returncode}; no automatic retry')
            require(not request['stop'] and not (CONTROL / 'STOP').exists(), 'Explicit continuation stop remains')
            audit = checkpoint_audit(TOTAL, completed=True)
            preserved_inventory(config, audit)
            source_guard(config)
            atomic_json(CONTROL / 'final-audit.json', audit)
            terminal = dict(state='complete', updated_utc=utc(), config_sha256=config['_config_sha256'], source_commit=SOURCE,
                            hydrophone=3, rate='1/2', case_start=8273, case_end=9024, completed_cases=TOTAL,
                            preserved_cases_this_interval=INITIAL, new_cases_this_execution=MAX_NEW, worker_exit_code=0,
                            approved_git_metadata_repair=True, failed_attempt_preserved=True,
                            metadata_repair_proof_sha256=sha(REPAIR_PROOF),
                            old_h3_prefix_preserved=PREFIX, combined_h3_cases=9024, pending_cases=0,
                            aggregate_population_complete=True, native_population_complete=False, state_hashes_checked=True,
                            canonical_five_hashes_checked=True, prospective_inputs=True,
                            historical_reference_equivalence_claimed=False, automatic_retry_authorized=False,
                            run_sha256=RUN_SHA, final_audit_sha256=sha(CONTROL / 'final-audit.json'),
                            baseline_sha256=sha(CONTROL / 'baseline.json'), launch_sha256=sha(CONTROL / 'launch.json'))
            atomic_json(CONTROL / 'terminal.json', terminal)
            atomic_json(CONTROL / 'status.json', terminal, replace=True)
            return terminal
        except Exception as error:
            failure = dict(state='held_failure', updated_utc=utc(), error=f'{type(error).__name__}: {error}',
                           automatic_retry_authorized=False)
            if not (CONTROL / 'failure.json').exists():
                atomic_json(CONTROL / 'failure.json', failure)
            atomic_json(CONTROL / 'status.json', failure, replace=True)
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument('--check-only', action='store_true')
    action.add_argument('--run-once', action='store_true')
    action.add_argument('--execute-guard', action='store_true')
    action.add_argument('--wait-and-run', action='store_true')
    action.add_argument('--audit-initial', action='store_true')
    parser.add_argument('--config', type=Path)
    parser.add_argument('--config-sha256')
    args = parser.parse_args()
    try:
        if args.audit_initial:
            print(json.dumps(create_baseline(), sort_keys=True), flush=True)
            return 0
        require(args.config is not None and args.config_sha256 is not None, 'Pinned configuration is required')
        while True:
            config = load_config(args.config, args.config_sha256)
            if args.execute_guard:
                execute_guard(config)
                return 0
            result = preflight(config) if args.check_only else run_once(config)
            print(json.dumps(result, sort_keys=True), flush=True)
            if args.wait_and_run and result['state'] in ('waiting_route', 'waiting_h1'):
                time.sleep(20)
                continue
            return 0
    except Exception as error:
        print(f'H3 continuation: {type(error).__name__}: {error}', file=sys.stderr, flush=True)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())

