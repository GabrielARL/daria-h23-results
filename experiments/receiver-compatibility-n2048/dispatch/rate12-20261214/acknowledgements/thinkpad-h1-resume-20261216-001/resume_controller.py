#!/usr/bin/python3.11
"""Explicit, single-use reviewed continuation of the authenticated H1 pause."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent
OLD = ROOT.parent / 'daria-s2log-n2048-r12-h1-20261215-001'
OLD_CONTROLLER_SHA = '4b85795409df5e05d8efd05ef0efdcebf25f07e9f6ddc934320f07299ed96865'
OLD_CONFIG_SHA = 'adbfe26198823e12b699e99e2f7e110aca61c6f38a49e0e49f23a4b3da44dadc'
RUN_SHA = 'b08997e14b5e58bda32bff07583bd3c1c668a81290489114fc7ba9e9ad4a0369'
H2 = ROOT.parent / 'n1024-r12-h2-receivers-20261215-002'
PUBLIC_PREFIX = 'experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/thinkpad-h1-resume-20261216-001'
STOP_PINS = {'control/STOP': '1c5e63df755575ad012d0ac4f2ec3cc9e9db398fa5253dcb0fc0ebfa8bef7eed',
             'output/STOP': '63488ba0239a734411c7d9aeb3030c4ffa1c4b6ee21f49724a8a297d3875b92c'}


def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def read(path):
    return json.loads(Path(path).read_text())


def controller():
    path = OLD / 'linux_controller.py'
    require(sha(path) == OLD_CONTROLLER_SHA, 'Original controller changed')
    spec = importlib.util.spec_from_file_location('original_h1_controller', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def effective(C, meta):
    expected = dict(schema_version=1, N=2048, rate='1/2', hydrophone=1, receiver='daria', control_root=str(ROOT / 'control'),
                    output_root=str(OLD / 'output'), only_effective_configuration_override='control_root', automatic_retry=False,
                    start_iris_automatically=False, numerical_lock='/tmp/jadejcade-r3-exclusive.lock',
                    minimum_free_disk_bytes=10*1024**3, threads=1, maximum_chunk_cases=47)
    require(all(meta.get(k) == v and type(meta.get(k)) is type(v) for k, v in expected.items()), 'Resume metadata scope/policy differs')
    original = C.load_config(OLD / 'receiver-config.json', OLD_CONFIG_SHA)
    config = dict(original, control_root=str(ROOT / 'control'))
    require({k for k in config if config[k] != original[k]} == {'control_root'}, 'Scientific configuration changed')
    require(meta['original_run_sha256'] == RUN_SHA and meta['preserved_cases'] == 804 and meta['next_case'] == 805, 'Continuation scope changed')
    return config


def classify(meta):
    for path, expected in meta['files'].items():
        require(sha(path) == expected, 'Pinned continuation/evidence changed: ' + path)
    proof = read(OLD / 'control/operator-pause-20261215-001.json')
    process = read(OLD / 'control/logs/production-0802-0848.process.json')
    failure = read(OLD / 'control/failure.json')
    require(proof['status'] == 'operator_paused_authenticated' and proof['completed_cases'] == 804 and proof['next_case'] == 805, 'Unclassified old pause')
    require(proof['worker_case_failures'] == proof['incomplete_attempts'] == 0 and proof['run_sha256'] == RUN_SHA, 'Old pause has incomplete/failing cases')
    require(process['returncode'] == 1 and process['rss_limit_stop'] is False and process['run_sha256'] == RUN_SHA, 'Old worker exit was not the reviewed stop')
    require(failure['automatic_retry'] is False and failure['error'] == 'Worker failed; preserved evidence requires review; no automatic retry', 'Old failure differs')
    require((OLD / 'control/logs/production-0802-0848.stderr.log').read_text().startswith('ERROR: LoadError: Operator stop requested\n'), 'Old error is not operator stop')
    terminal = read(H2 / 'control/terminal.json')
    require(terminal['state'] == 'complete' and terminal['completed_receiver_cases'] == 789 and terminal['daria_new_cases'] == 37 and terminal['iris_new_cases'] == 752, 'H2 prerequisite incomplete')


def check(C, meta):
    classify(meta)
    config = effective(C, meta)
    files = C.check(config)
    require(config['newly_registered_inputs'] is True and config['historical_reference_equivalence_claimed'] is False, 'Prospective input policy changed')
    for item in config['input_guard_proofs'].values():
        require(sha(item['path']) == item['sha256'], 'Reviewed input-acceptance proof changed')
    run_path, run_sha, _ = C.registration(config)
    require(run_sha == RUN_SHA, 'Scientific run identity changed')
    C.publication_gate(config, run_sha)
    pre = C.read_json(Path(config['control_root']) / 'preflight-passed.json')
    require(pre['status'] == 'passed' and pre['case_indices'] == [1, 2] and pre['run_sha256'] == RUN_SHA, 'Preserved preflight changed')
    return config, run_path, pre, len(files)


def unit_stopped(unit):
    data = subprocess.check_output(['systemctl', '--user', 'show', unit, '-p', 'MainPID', '-p', 'SubState', '-p', 'Restart'], text=True)
    values = dict(line.split('=', 1) for line in data.splitlines() if '=' in line)
    require(values.get('MainPID') == '0' and values.get('Restart') == 'no' and values.get('SubState') in ('failed', 'dead', 'exited'), 'Prior service can still run: ' + unit)


def publish_gate(C, meta, config_sha):
    ack = read(ROOT / 'publication-ack.json')
    require(ack['status'] == 'pushed' and ack['remote_verified'] is True and ack['config_sha256'] == config_sha and ack['original_run_sha256'] == RUN_SHA, 'Continuation publication not verified')
    require(ack['registration_sha256'] == sha(ROOT / 'registration.json'), 'Published continuation registration differs')
    registered = read(ROOT / 'registration.json')
    require(registered['status'] == 'registered' and registered['config_sha256'] == config_sha and registered['original_run_sha256'] == RUN_SHA and registered['numerical_execution'] is False, 'Continuation registration changed')
    repo = C.read_json(OLD / 'receiver-config.json')['publication_checkout']
    env = dict(os.environ, GIT_NO_LAZY_FETCH='1')
    subprocess.run(['git', '-C', repo, 'merge-base', '--is-ancestor', ack['commit'], 'refs/remotes/origin/main'], check=True, env=env)
    required = ['resume_controller.py', 'test_resume_controller.py', 'freeze_resume_config.py', 'config.json', 'registration.json', 'operator-stop-classification.json']
    for name in required:
        git_path = PUBLIC_PREFIX + '/' + name
        require(ack['files'][git_path] == sha(ROOT / name), 'Publication ACK has different ' + name)
        data = subprocess.check_output(['git', '-C', repo, 'show', ack['commit'] + ':' + git_path], env=env)
        require(hashlib.sha256(data).hexdigest() == sha(ROOT / name), 'Published continuation bytes differ: ' + name)


def archive_stops():
    destinations = []
    for relative, expected in STOP_PINS.items():
        source = OLD / relative
        target = ROOT / 'evidence' / ('archived-' + relative.replace('/', '-'))
        require(source.is_file() and sha(source) == expected and not target.exists(), 'Missing/changed/already archived STOP')
        destinations.append((source, target, expected))
    for source, target, expected in destinations:
        os.rename(source, target)
        require(sha(target) == expected and not source.exists(), 'STOP archival failed')


def run(C, meta, config_sha):
    config, run_path, pre, _ = check(C, meta)
    control = ROOT / 'control'
    with C.exclusive(OLD / 'control/controller.lock'), C.exclusive(control / 'controller.lock'), C.exclusive(C.LOCK) as fd:
        unit_stopped('daria-n2048-r12-h1-campaign-20261215-001.service')
        unit_stopped('daria-iris-n1024-r12-h2-remaining-20261215-002.service')
        publish_gate(C, meta, config_sha)
        require(not (control / 'launch.json').exists() and not (control / 'failure.json').exists(), 'Reviewed continuation is single-use; no automatic retry')
        require(not (ROOT / 'STOP').exists() and not (control / 'STOP').exists(), 'New continuation is stopped')
        rows = C.completed(config, RUN_SHA, fresh_state_hashes=True)
        require(set(rows) == set(range(1, 805)) and all(rows[i]['native_optimized_exact'] for i in (1, 2)), 'Authenticated prefix must be exactly 1–804')
        C.write_json(control / 'launch.json', dict(config_sha256=config_sha, original_run_sha256=RUN_SHA, preserved_cases=804, next_case=805, lock=C.lock_evidence(fd), created_utc=C.utc()), True)
        budget = max(pre['production_per_case_budget_bytes'], 2 * max(r['state_bytes'] for r in rows.values()) + 1024**2)
        try:
            archive_stops()
            while len(rows) < C.POPULATION:
                if any(path.exists() for path in (ROOT / 'STOP', control / 'STOP', OLD / 'control/STOP', OLD / 'output/STOP')):
                    C.write_json(control / 'status.json', dict(status='paused', completed_cases=len(rows), next_case=len(rows) + 1, updated_utc=C.utc()))
                    return C.summarize(config, RUN_SHA, rows)
                available = shutil.disk_usage(config['output_root']).free - C.RESERVE - config['case_reserve_bytes']
                capacity = available // budget
                if capacity < 1:
                    C.write_json(control / 'status.json', dict(status='storage_hold', completed_cases=len(rows), pending_cases=C.POPULATION-len(rows), automatic_retry=False, updated_utc=C.utc()))
                    return C.summarize(config, RUN_SHA, rows)
                indices = [i for i in range(805, C.POPULATION + 1) if i not in rows][:min(config['chunk_cases'], capacity)]
                label = f'resume-20261216-001-production-{indices[0]:04d}-{indices[-1]:04d}'
                C.run_worker(config, run_path, RUN_SHA, indices, 'campaign', label, fd)
                rows = C.completed(config, RUN_SHA)
                C.summarize(config, RUN_SHA, rows)
                budget = max(budget, 2 * max(r['state_bytes'] for r in rows.values()) + 1024**2)
            rows = C.completed(config, RUN_SHA, fresh_state_hashes=True)
            result = C.summarize(config, RUN_SHA, rows)
            C.write_json(control / 'terminal.json', dict(state='complete', completed_cases=9024, preserved_cases=804, newly_completed_cases=8220, original_run_sha256=RUN_SHA, all_saved_states_freshly_hashed=True, iris_queued_not_launched=True, completed_utc=C.utc()), True)
            C.write_json(control / 'status.json', dict(status='complete', completed_cases=9024, pending_cases=0, updated_utc=C.utc()))
            return result
        except BaseException as error:
            C.write_json(control / 'failure.json', dict(status='failed', error=str(error), automatic_retry=False, failed_utc=C.utc()), True)
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'register', 'start'))
    parser.add_argument('--config', type=Path, required=True)
    parser.add_argument('--config-sha256', required=True)
    args = parser.parse_args()
    require(args.config.resolve() == ROOT / 'config.json' and sha(args.config) == args.config_sha256, 'External resume config differs')
    meta, C = read(args.config), controller()
    if args.action == 'start':
        result = run(C, meta, args.config_sha256)
    else:
        config, _, _, files = check(C, meta)
        result = dict(status='passed', source_files_checked=files, numerical_execution=False, preserved_cases=804, next_case=805, original_run_sha256=RUN_SHA, config_sha256=args.config_sha256)
        if args.action == 'register':
            C.write_json(ROOT / 'registration.json', dict(result, status='registered', automatic_retry=False, iris_queued_only=True, registered_utc=C.utc()), True)
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
