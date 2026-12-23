#!/usr/bin/env python3.11
"""Drain the existing batch via an admission fence; authenticate a new queue cut."""
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import stat
import subprocess
import time

HERE = Path(__file__).resolve().parent
RUN = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/payload-pilot-fill-20261223-002')
QUEUE = Path('/home/gabiel/Documents/GitHub/daria-h23-results-pilotgrid-baselines-publish-20261223-001/experiments/payload-pilot-fill-3hosts-20261224-001')
UNIT = 'payload-pilot-fill-20261223-002.service'
EXPECTED_REGISTRATION = '3b78bca7c315aeeb1a41d01f0e9f112b95d379cf1c12e0a3b1137f932ad703e0'
EXPECTED_PLAN = '3d9109cd637263e56816dd310ab6d3a1c531f22a649496c0f9008156f56f2123'


def need(value, message):
    if not value:
        raise ValueError(message)


def raw(path):
    need(path.is_file() and not path.is_symlink(), 'Unsafe file: ' + str(path))
    before = path.stat(); data = path.read_bytes(); after = path.stat()
    need((before.st_ino, before.st_size, before.st_mtime_ns) ==
         (after.st_ino, after.st_size, after.st_mtime_ns), 'Changed while reading: ' + str(path))
    return data


def sha(data):
    return hashlib.sha256(data).hexdigest()


def save(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('xb') as stream:
        stream.write((json.dumps(value, indent=2, sort_keys=True) + '\n').encode())


def service():
    result = subprocess.run(['systemctl', '--user', 'show', UNIT, '-p', 'ActiveState', '-p', 'SubState',
        '-p', 'MainPID', '-p', 'Restart', '-p', 'ExecMainStatus', '-p', 'Result'], capture_output=True, text=True)
    return dict(line.split('=', 1) for line in result.stdout.splitlines() if '=' in line)


def main():
    need(not (HERE / 'fence-start.json').exists(), 'This handoff attempt already exists; review, do not retry automatically')
    need(sha(raw(RUN / 'registration.toml')) == EXPECTED_REGISTRATION and
         sha(raw(RUN / 'case-plan.toml')) == EXPECTED_PLAN, 'Parent registration/plan differs')
    state = service(); pid = int(state.get('MainPID', '0'))
    need(state.get('ActiveState') == 'active' and state.get('Restart') == 'no' and pid > 1, 'Expected running non-restarting parent')
    command = Path('/proc', str(pid), 'cmdline').read_bytes()
    need(str(RUN / 'frozen/implementation/controller.py').encode() in command and b'campaign' in command,
         'Main PID does not identify this controller')
    attempts = RUN / 'attempts'; before = attempts.stat(); mode = stat.S_IMODE(before.st_mode)
    need(attempts.is_dir() and not attempts.is_symlink() and before.st_uid == os.geteuid() == 1000 and mode == 0o775,
         'Unexpected attempts directory ownership/mode')
    record = dict(schema_version=1, intent='User requested three-way redistribution; drain current bounded batch without interrupting a case',
        parent_registration_sha256=EXPECTED_REGISTRATION, parent_case_plan_sha256=EXPECTED_PLAN,
        unit=UNIT, controller_pid=pid, attempts_directory=str(attempts), original_mode=oct(mode),
        fenced_mode=oct(mode & ~0o222), observed_service=state, fence_started_unix=time.time(),
        original_frozen_sources_changed=False, current_attempts=sorted(p.name for p in attempts.iterdir()))
    save(HERE / 'fence-start.json', record)
    os.chmod(attempts, mode & ~0o222)
    restored = False
    try:
        need(not os.access(attempts, os.W_OK), 'Directory admission fence ineffective for this user')
        print('Admission fence applied: existing batch drains; no next attempt can be created.', flush=True)
        start = time.monotonic()
        while True:
            state = service()
            if state.get('ActiveState') not in ('active', 'activating', 'deactivating', 'reloading'):
                break
            need(time.monotonic() - start < 1200, 'Drain timeout; restore permissions and request review')
            time.sleep(2)
        os.chmod(attempts, mode); restored = True
        need(stat.S_IMODE(attempts.stat().st_mode) == mode and attempts.stat().st_ino == before.st_ino,
             'Original attempts mode/inode not restored')
        journal = subprocess.check_output(['journalctl', '--user', '-u', UNIT, '-n', '30', '--no-pager'], text=True)
        need('Permission denied' in journal and str(attempts) in journal, 'Expected intentional admission-fence terminal not observed')
        spec = importlib.util.spec_from_file_location('handoff_frozen_controller', RUN / 'frozen/implementation/controller.py')
        C = importlib.util.module_from_spec(spec);spec.loader.exec_module(C)
        registration = C.registration(RUN)
        need(registration['_sha256'] == EXPECTED_REGISTRATION, 'Parent registration changed')
        completed, incomplete = C.collect_completed(RUN, registration, strict=True)
        unfinished = C.validate_attempts(RUN, registration, completed=completed)
        C.check_gate(RUN, registration);C.check_preflight(RUN, registration, completed)
        worker_needle = str(RUN / 'frozen/implementation/baseline_worker.jl').encode()
        workers = []
        for proc in Path('/proc').iterdir():
            if proc.name.isdigit():
                try:
                    if worker_needle in (proc / 'cmdline').read_bytes(): workers.append(int(proc.name))
                except (FileNotFoundError, PermissionError, ProcessLookupError):
                    pass
        need(not workers and not incomplete and not unfinished, 'Handoff is not a clean inactive boundary')
        lock = Path(registration['lock_path']); ls = lock.stat()
        need((ls.st_dev, ls.st_ino) == (registration['lock_device'], registration['lock_inode']), 'Numerical-lock inode changed')
        fd = os.open(lock, os.O_RDWR | os.O_NOFOLLOW)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)
        plan = C.toml(RUN / 'case-plan.toml')['cases']; lookup = {c['case_id']: c for c in plan}
        need(len(plan) == len(lookup) == 23688 and set(completed) <= set(lookup), 'Checkpoint source population differs')
        proof = []
        for case in plan:
            case_id = case['case_id']
            if case_id not in completed: continue
            marker_path = RUN / 'cases' / case_id / 'complete.toml'
            marker = C.toml(marker_path)
            proof.append(dict(case_id=case_id, case=case, complete_sha256=C.sha(marker_path), artifacts=marker['artifacts'],
                receiver_scores=[{k: row[k] for k in ('receiver', 'payload_bits', 'payload_errors', 'exact_payload',
                    'strict_accepted', 'decoder_iterations', 'saved_state_readback_exact')} for row in completed[case_id]]))
        evidence = QUEUE / 'evidence';evidence.mkdir(parents=True, exist_ok=True)
        save(evidence / 'checkpoint_cases.json', dict(schema_version=1, cases=proof))
        for source, name in ((RUN / 'registration.toml', 'parent_registration.toml'), (RUN / 'case-plan.toml', 'parent_case_plan.toml')):
            with (evidence / name).open('xb') as stream: stream.write(raw(source))
        checkpoint = dict(schema_version=1, status='paused_clean_boundary',
            checkpoint_utc=C.utc(), parent_run_id=RUN.name, parent_local_root=str(RUN),
            parent_registration_sha256=EXPECTED_REGISTRATION, parent_case_plan_sha256=EXPECTED_PLAN,
            parent_input_cases=23688, parent_receiver_decodes=47376,
            complete_input_cases=len(completed), complete_receiver_decodes=2 * len(completed),
            remaining_input_cases=23688-len(completed), remaining_receiver_decodes=47376-2*len(completed),
            held_receiver_decodes=5687, held_conditional_jobs_admitted=False,
            unfinished_attempts=unfinished, incomplete_case_ids=incomplete, worker_processes_running=False,
            numerical_lock_released=True, numerical_lock_device=ls.st_dev, numerical_lock_inode=ls.st_ino,
            local_state_byte_hashes_verified=len(completed), original_attempts_closed=len(list(attempts.iterdir())),
            original_attempts_mode_restored=oct(mode), original_frozen_sources_changed=False,
            service_state=state, service_exit_interpretation='Intentional next-attempt admission fence, not a receiver/scientific failure',
            checkpoint_cases_sha256=sha(raw(evidence / 'checkpoint_cases.json')),
            redistribution_authorization='2026-12-24 user: redistribute unfinished work into three equal portions and queue to three machines',
            publication_authorization='QUEUE-PUB-05 approved: compact queue/source/configuration only; no raw recordings or saved receiver states',
            remote_launch_authorized=False, historical_sample_identity_verified=False,
            archived_grid_sample_identity_verified=False)
        save(evidence / 'checkpoint.json', checkpoint)
        save(HERE / 'drain-complete.json', dict(checkpoint, fence_start_sha256=sha(raw(HERE / 'fence-start.json')), journal=journal))
        print(json.dumps(checkpoint, indent=2), flush=True)
    finally:
        if not restored:
            os.chmod(attempts, mode)
            print('Original attempts-directory permissions restored after interrupted handoff; review before queue generation.', flush=True)


if __name__ == '__main__':
    main()
