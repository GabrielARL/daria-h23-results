#!/usr/bin/env python3.11
"""One-shot, separately authorized publication/preflight/launch handoff.

No solver or input implementation is changed. Any failure or transport error
stops this attempt; restarting it is not an automatic retry mechanism.
"""
import argparse
import datetime
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import time
import tomllib

ROOT = Path(__file__).resolve().parent
PREFIX = 'experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/'
REGISTER_PREFIX = PREFIX + 'thinkpad-h1-registered-20261215-001'
LAUNCH_PREFIX = PREFIX + 'thinkpad-h1-launched-20261215-001'
REMOTE = 'git@github.com:GabrielARL/daria-h23-results.git'
PREREQ_UNIT = 'daria-n2048-r12-h1-prerequisites-20261215-001.service'
PREFLIGHT_UNIT = 'daria-n2048-r12-h1-preflight-20261215-001.service'
CAMPAIGN_UNIT = 'daria-n2048-r12-h1-campaign-20261215-001.service'
CAPS = {'MemoryHigh': '2936012800', 'MemoryMax': '3670016000', 'MemorySwapMax': '0',
        'CPUQuotaPerSecUSec': '1s', 'Nice': '10'}
PROPERTY = ('LoadState', 'ActiveState', 'SubState', 'Result', 'ExecMainStatus', 'MainPID', 'ExecStart') + tuple(CAPS)


def need(ok, reason):
    if not ok:
        raise RuntimeError(reason)


def sha(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), 'Missing or unsafe pinned file: ' + str(path))
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    with Path(path).open('x') as stream:
        json.dump(value, stream, sort_keys=True, indent=2)
        stream.write('\n')


def utc():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def module(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


def command(argv, log=None):
    if log is None:
        return subprocess.check_output(argv, stderr=subprocess.STDOUT)
    with Path(log).open('xb') as stream:
        subprocess.run(argv, stdout=stream, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, check=True)
    return b''


def service(unit):
    data = command(['systemctl', '--user', 'show', unit, '--property=' + ','.join(PROPERTY)]).decode()
    return dict(line.split('=', 1) for line in data.splitlines() if '=' in line)


def caps_ok(value):
    need(all(value.get(k) == v for k, v in CAPS.items()), 'Service resource caps differ')


def service_success(value):
    return (value.get('LoadState') == 'loaded' and value.get('ActiveState') in ('inactive', 'active') and
            value.get('SubState') in ('dead', 'exited') and value.get('MainPID') == '0' and
            value.get('Result') == 'success' and value.get('ExecMainStatus') == '0')


def prerequisite_worker_gone(live):
    pid = int(live['service']['MainPID'])
    need(pid == 93865 and not Path(f'/proc/{pid}').exists(), 'Original prerequisite controller still exists')
    route = Path('/tmp/jadejcade-r3-exclusive.lock')
    st = route.stat()
    need((live['numerical_lock_device'], live['numerical_lock_inode']) == (st.st_dev, st.st_ino), 'Original global lock identity differs')
    for line in Path('/proc/locks').read_text().splitlines():
        fields = line.split()
        need(not (len(fields) >= 6 and fields[1] == 'FLOCK' and fields[5].split(':')[-1] == str(st.st_ino)),
             'A global numerical flock remains; no handoff admission')
    return dict(original_controller_pid=pid, original_controller_absent=True, global_numerical_flock_absent=True)


def audit_unloaded_prerequisites(root, recipe, value):
    need(value.get('LoadState') == 'not-found' and value.get('MainPID') == '0', 'Exception is only for the unloaded original prerequisite unit')
    terminal = read(root / 'prerequisites/terminal.json')
    need((terminal['status'], terminal['N'], terminal['rate'], terminal['hydrophone'], terminal['production_receiver_solves']) ==
         ('passed', 2048, '1/2', 1, 0) and terminal['synthetic_tests_only'] is True and
         terminal['production_preflight_passed'] is False and terminal['recipe_sha256'] == recipe['prerequisite_recipe_sha256'],
         'Unloaded prerequisite unit lacks its exact successful terminal')
    runner = module(root / 'run_prerequisites.py', 'unchanged_original_prerequisite_completion_audit')
    original, closure, controller = runner.load(root / 'prerequisite-recipe.json', recipe['prerequisite_recipe_sha256'])
    need(terminal['source_commit'] == original['source_commit'], 'Prerequisite source commit differs')
    controller.verify_prerequisites(dict(source_root=original['source_root'], prerequisite_receipts=terminal['receipts']))
    for name in ('daria', 'geometry_iris'):
        need(sha(terminal['receipts'][name]['path']) == terminal['receipts'][name]['sha256'], 'Original synthetic receipt SHA differs')
    evidence = {'prerequisites/terminal.json': sha(root / 'prerequisites/terminal.json')}
    for label in ('daria-all-pilots', 'geometry-iris-all-pilots'):
        process = read(root / 'prerequisites' / (label + '.process.json'))
        need(process['returncode'] == 0 and process['rss_limit_stop'] is False, 'Original scientific subprocess did not exit zero')
        rss_path = root / 'prerequisites' / (label + '.rss.txt')
        need(re.search(r'^\s*Exit status:\s*0\s*$', rss_path.read_text(), re.M), 'Original GNU time exit status is not zero')
        for suffix in ('.process.json', '.rss.txt'):
            name = 'prerequisites/' + label + suffix
            evidence[name] = sha(root / name)
    live = read(root / 'prerequisites-live-verified.json')
    need(live['status'] == 'passed' and live['numerical_lock'] == '/tmp/jadejcade-r3-exclusive.lock', 'Prior real live/FD proof missing')
    caps_ok(live['service'])
    parents = [p for p in live['processes'] if p['pid'] == 93865]
    need(len(parents) == 1 and parents[0]['numerical_lock_descriptors'] and
         str(root / 'run_prerequisites.py') in parents[0]['command'] and recipe['prerequisite_recipe_sha256'] in parents[0]['command'] and
         all(p['numerical_lock_descriptors'] for p in live['processes']), 'Prior actual controller/global FD admission differs')
    gone = prerequisite_worker_gone(live)
    return dict(status='passed_original_scientific_subprocesses', original_unit=PREREQ_UNIT,
                service_exit_status='unavailable_after_transient_unload', systemd_overall_exit_zero_claimed=False,
                original_scientific_subprocess_exit_codes=[0, 0], original_gnu_time_exit_statuses=[0, 0],
                all_frozen_sources_and_receipts_reverified=True, scientific_source_files=len(closure['files']),
                original_recipe_sha256=recipe['prerequisite_recipe_sha256'],
                prior_live_fd_caps_proof_sha256=sha(root / 'prerequisites-live-verified.json'),
                receipts=terminal['receipts'], evidence_sha256=evidence, process_cleanup=gone, audited_utc=utc())


def verify_package(path):
    manifest = read(path / 'manifest.json')
    proof = read(path / 'package-verification.json')
    need(proof['status'] == 'passed' and proof['manifest_sha256'] == sha(path / 'manifest.json'), 'Package seal differs')
    files = manifest['files']
    actual = {p.relative_to(path).as_posix() for p in path.rglob('*') if p.is_file()}
    need(actual == set(files) | {'manifest.json', 'package-verification.json'}, 'Unexpected publication package files')
    for name, row in files.items():
        need(not Path(name).is_absolute() and '..' not in Path(name).parts, 'Unsafe package path')
        need(sha(path / name) == row['sha256'] and (path / name).stat().st_size == row['bytes'], 'Package member changed')
    mapping = read(path / 'control/source-map.json')
    run = tomllib.loads((path / 'control/run.toml').read_text())
    need(mapping['files'] == run['files'] and mapping['run_sha256'] == sha(path / 'control/run.toml'), 'Package run/source map differs')
    expected = {r['sha256'] for r in run['files']}
    seen = set()
    with tarfile.open(path / 'control/source-snapshot.tar.gz', 'r:gz') as archive:
        for member in archive:
            parts = member.name.split('/')
            need(member.isfile() and len(parts) == 2 and parts[0] == 'source_snapshot' and parts[1] in expected and
                 parts[1] not in seen, 'Unexpected source archive member')
            need(hashlib.sha256(archive.extractfile(member).read()).hexdigest() == parts[1], 'Archived source digest differs')
            seen.add(parts[1])
    need(seen == expected, 'Source archive coverage differs')
    return {name: sha(path / name) for name in sorted(actual)}


def git(repo, *args):
    return command(['git', '-C', str(repo), *args])


def stage_and_publish(repo, source, prefix, inventory, message, evidence):
    need(prefix in (REGISTER_PREFIX, LAUNCH_PREFIX), 'Publication target is outside the exact allowlist')
    need(not git(repo, 'status', '--porcelain=v1', '--untracked-files=all').strip(), 'Publication checkout is not clean')
    need(git(repo, 'branch', '--show-current').decode().strip() == 'main', 'Publication branch is not main')
    need(git(repo, 'remote', 'get-url', 'origin').decode().strip() == REMOTE, 'Publication origin differs')
    git(repo, 'fetch', 'origin', 'main')
    git(repo, 'merge-base', '--is-ancestor', 'HEAD', 'origin/main')
    git(repo, 'merge', '--ff-only', 'origin/main')
    need(not git(repo, 'ls-tree', '-r', '--name-only', 'HEAD', '--', prefix).strip() and not (repo / prefix).exists(),
         'Preserved publication target already exists')
    git(repo, 'sparse-checkout', 'add', '--', prefix)
    (repo / prefix).parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(source, repo / prefix)
    git(repo, 'add', '-f', '--sparse', '--', prefix)
    expected = {prefix + '/' + name: digest for name, digest in inventory.items()}
    staged = set(git(repo, 'diff', '--cached', '--name-only', '-z').decode().strip('\0').split('\0'))
    need(staged == set(expected), 'Staging includes omitted or unrelated paths')
    for path, digest in expected.items():
        need(hashlib.sha256(git(repo, 'show', ':' + path)).hexdigest() == digest, 'Staged raw Git blob differs')
    git(repo, 'commit', '-m', message[0], '-m', message[1])
    commit = git(repo, 'rev-parse', 'HEAD').decode().strip()
    changed = set(git(repo, 'diff-tree', '--no-commit-id', '--name-only', '-r', '-z', commit).decode().strip('\0').split('\0'))
    need(changed == set(expected), 'Commit contains unrelated or omitted changes')
    for path, digest in expected.items():
        need(hashlib.sha256(git(repo, 'show', commit + ':' + path)).hexdigest() == digest, 'Committed raw Git blob differs')
    git(repo, 'push', 'origin', 'HEAD:main')
    remote_head = git(repo, 'ls-remote', 'origin', 'refs/heads/main').decode().split()[0]
    git(repo, 'fetch', 'origin', 'main')
    need(git(repo, 'rev-parse', 'origin/main').decode().strip() == remote_head, 'Remote main changed during verification; stop for review')
    git(repo, 'merge-base', '--is-ancestor', commit, 'origin/main')
    value = dict(status='pushed', remote_verified=True, commit=commit, remote_main=remote_head,
                 prefix=prefix, raw_git_blob_sha256_verified=expected, verified_utc=utc())
    write(evidence, value)
    return value


class OperatorStop(Exception):
    pass


class Handoff:
    def __init__(self, recipe_path, recipe_sha):
        need(sha(recipe_path) == recipe_sha, 'Externally pinned handoff recipe differs')
        self.recipe = read(recipe_path)
        self.root = Path(self.recipe['root'])
        need(self.root == ROOT and self.recipe['registration_prefix'] == REGISTER_PREFIX and
             self.recipe['launch_prefix'] == LAUNCH_PREFIX and self.recipe['iris_start_automatically'] is False,
             'Handoff scope differs')
        self.out = self.root / 'handoff'
        self.phase = 'admission'
        self.counter = 0
        self.pins()

    def pins(self):
        for name, digest in self.recipe['source_pins'].items():
            need(sha(self.root / name) == digest, 'Handoff/frozen source pin differs: ' + name)

    def stopped(self):
        if any((self.root / p).exists() for p in ('handoff/STOP', 'control/STOP', 'output/STOP')):
            raise OperatorStop('Operator stop retained; no further automatic phase')

    def phase_start(self, name):
        self.stopped()
        self.pins()
        self.phase = name
        self.counter += 1
        write(self.out / f'{self.counter:02d}-{name}.json', dict(phase=name, started_utc=utc(), source_pins=self.recipe['source_pins']))

    def wait_service(self, unit, expected_fragments):
        while True:
            self.stopped()
            value = service(unit)
            caps_ok(value)
            need(all(x in value.get('ExecStart', '') for x in expected_fragments), 'Service command is not the pinned phase')
            if service_success(value):
                write(self.out / (unit + '.success.json'), value)
                return value
            need(value.get('LoadState') == 'loaded' and value.get('ActiveState') in ('active', 'activating') and
                 value.get('Result') == 'success', 'Service failed/disappeared; preserve evidence and stop')
            time.sleep(5)

    def wait_prerequisites(self):
        fragments = [str(self.root / 'run_prerequisites.py'), self.recipe['prerequisite_recipe_sha256']]
        while True:
            self.stopped()
            value = service(PREREQ_UNIT)
            if value.get('LoadState') == 'not-found':
                audit = audit_unloaded_prerequisites(self.root, self.recipe, value)
                write(self.out / 'prerequisite-completion-audit.json', audit)
                return audit
            caps_ok(value)
            need(all(x in value.get('ExecStart', '') for x in fragments), 'Original prerequisite command differs')
            if service_success(value):
                write(self.out / (PREREQ_UNIT + '.success.json'), value)
                return value
            need(value.get('ActiveState') in ('active', 'activating') and value.get('Result') == 'success',
                 'Original prerequisite unit failed; no automatic retry')
            time.sleep(5)

    def start_service(self, unit, action, config_sha):
        self.stopped()
        need(service(unit).get('LoadState') == 'not-found', 'Phase service already exists; no automatic retry')
        args = ['systemd-run', '--user', '--unit=' + unit, '--property=Type=exec', '--property=RemainAfterExit=yes',
                '--property=MemoryHigh=2800M', '--property=MemoryMax=3500M', '--property=MemorySwapMax=0',
                '--property=CPUQuota=100%', '--property=Nice=10', '--property=Restart=no',
                '--property=StandardOutput=append:' + str(self.out / (action + '.service.log')),
                '--property=StandardError=append:' + str(self.out / (action + '.service.log')),
                '/usr/bin/python3.11', '-B', str(self.root / 'linux_controller.py'), action,
                '--config', str(self.root / 'receiver-config.json'), '--config-sha256', config_sha]
        command(args, self.out / (action + '.systemd-launch.log'))

    def run(self):
        need(not self.out.exists(), 'Prior handoff attempt is preserved; no automatic retries')
        self.out.mkdir()
        write(self.out / 'registration.json', dict(recipe=self.recipe, runner_sha256=sha(__file__),
                                                  started_utc=utc(), automatic_retry=False, iris_start_automatically=False))
        self.phase_start('wait-prerequisites')
        self.wait_prerequisites()
        terminal = read(self.root / 'prerequisites/terminal.json')
        need(terminal['status'] == 'passed' and terminal['recipe_sha256'] == self.recipe['prerequisite_recipe_sha256'] and
             terminal['production_receiver_solves'] == 0, 'Original synthetic terminal did not pass')
        self.phase_start('register-and-package')
        command(['/usr/bin/python3.11', '-B', str(self.root / 'finalize_receiver_config_v2.py'), '--register'], self.out / 'finalize.log')
        config_sha = sha(self.root / 'receiver-config.json')
        command(['/usr/bin/python3.11', '-B', str(self.root / 'package_receiver_registration.py'), '--config-sha256', config_sha],
                self.out / 'package.log')
        package = self.root / 'registration-publication-001'
        inventory = verify_package(package)
        write(self.out / 'package-independent-verification.json', dict(status='passed', files=len(inventory),
              file_sha256=inventory, production_receiver_solves=0))
        self.phase_start('publish-registration')
        repo = Path(self.recipe['publication_checkout'])
        published = stage_and_publish(repo, package, REGISTER_PREFIX, inventory,
            ('Register N2048 rate-1/2 H1 s2-log with reviewed new inputs',
             'Original producer and independent 9024-input verification passed. Preserve the failed additional cross-host Tx-hash gate and reviewed new-H1 acceptance; no arrays rerun or waveform-equivalence claim. Published scientific receiver is unchanged; all-pilot synthetic gates passed. Registered only, no real-case preflight/production results. H2/Acer ownership unchanged; IRIS stays queued.'),
            self.out / 'registration-publication.json')
        config = read(self.root / 'receiver-config.json')
        proof = dict(status='pushed', remote_verified=True, commit=published['commit'],
                     run_sha256=sha(self.root / 'control/run.toml'), config_sha256=config_sha)
        for key, name in [('run', 'control/run.toml'), ('config', 'receiver-config.json'),
                          ('wrapper', 'run_receiver.jl'), ('controller', 'linux_controller.py')]:
            proof[key + '_git_path'] = REGISTER_PREFIX + '/' + name
        write(self.root / 'control/source-publication.json', proof)
        controller = module(self.root / 'linux_controller.py', 'unchanged_handoff_controller_gates')
        loaded = controller.load_config(self.root / 'receiver-config.json', config_sha)
        controller.publication_gate(loaded, proof['run_sha256'])
        self.phase_start('preflight')
        self.start_service(PREFLIGHT_UNIT, 'preflight', config_sha)
        self.wait_service(PREFLIGHT_UNIT, ['linux_controller.py', 'preflight', config_sha])
        pre = read(self.root / 'control/preflight-passed.json')
        process = read(self.root / 'control/logs/preflight-001.process.json')
        need(pre['status'] == 'passed' and pre['run_sha256'] == proof['run_sha256'] and pre['config_sha256'] == config_sha and
             pre['case_indices'] == [1, 2] and pre['cases'] == 2 and pre['native_optimized_full_state_exact'] is True and
             pre['lossless_readback_before_scoring'] is True and process['returncode'] == 0 and not process['rss_limit_stop'] and
             0 < pre['peak_rss_bytes'] <= config['max_worker_rss_bytes'] and pre['reserve_bytes'] == 10 * 1024**3,
             'Measured native/full-state/readback/RSS preflight gate differs')
        rows = controller.completed(loaded, proof['run_sha256'], fresh_state_hashes=True)
        need(set(rows) == {1, 2} and all(r['native_optimized_exact'] is True for r in rows.values()), 'Preflight saved state audit differs')
        need(shutil.disk_usage(self.root).free > 10 * 1024**3 + config['case_reserve_bytes'] + pre['production_per_case_budget_bytes'],
             'No room for even one bounded production case above reserve')
        self.phase_start('launch-production')
        self.start_service(CAMPAIGN_UNIT, 'campaign', config_sha)
        live = self.out / 'production-live-verified.json'
        for _ in range(60):
            self.stopped()
            value = service(CAMPAIGN_UNIT)
            caps_ok(value)
            need(value.get('ActiveState') == 'active' and value.get('SubState') == 'running', 'Production did not remain live')
            # The existing read-only helper checks the campaign controller's real
            # MainPID, actual global flock FD throughout its Julia descendant tree.
            try:
                command(['/usr/bin/python3.11', '-B', str(self.root / 'verify_live.py'), CAMPAIGN_UNIT, str(live)],
                        self.out / 'production-live-helper.log')
                break
            except subprocess.CalledProcessError:
                need(not live.exists(), 'Partial live proof exists; preserve it and stop')
                # This is admission polling while the controller starts its worker,
                # not a retry of any numerical or failed service attempt.
                (self.out / 'production-live-helper.log').rename(self.out / f'production-live-wait-{_:02d}.log')
                time.sleep(2)
        need(live.exists(), 'No independently verified live production/global-FD proof')
        launch = read(self.root / 'control/production-launch.json')
        need(launch['run_sha256'] == proof['run_sha256'] and launch['config_sha256'] == config_sha and
             launch['preflight_sha256'] == sha(self.root / 'control/preflight-passed.json'), 'Production launch is not bound to preflight')
        self.phase_start('publish-launch-ack')
        ack = self.out / 'launch-ack'
        ack.mkdir()
        for source, target in [('control/preflight-passed.json', 'preflight-passed.json'),
                               ('control/logs/preflight-001.process.json', 'preflight-process.json'),
                               ('control/logs/preflight-001.rss.txt', 'preflight-rss.txt'),
                               ('control/production-launch.json', 'production-launch.json'),
                               ('control/source-publication.json', 'source-publication.json'),
                               ('verify_live.py', 'verify_live.py')]:
            shutil.copyfile(self.root / source, ack / target)
        shutil.copyfile(live, ack / live.name)
        if (self.out / 'prerequisite-completion-audit.json').exists():
            shutil.copyfile(self.out / 'prerequisite-completion-audit.json', ack / 'prerequisite-completion-audit.json')
        write(ack / 'host-ack.json', dict(status='production_launched_live_global_lock_verified', N=2048, rate='1/2',
              hydrophone=1, receiver='daria', run_sha256=proof['run_sha256'], config_sha256=config_sha,
              registration_commit=published['commit'], production_unit=CAMPAIGN_UNIT,
              two_case_native_full_state_preflight_passed=True, partial_ber_curves_included=False,
              iris_queued_not_launched=True, h2_and_acer_ownership_unchanged=True, observed_utc=utc()))
        ack_inventory = {p.name: sha(p) for p in ack.iterdir()}
        stage_and_publish(repo, ack, LAUNCH_PREFIX, ack_inventory,
            ('Launch N2048 rate-1/2 H1 s2-log after verified preflight',
             'Two real-input cases passed native/optimized full-state and lossless readback checks. Production service is live with the actual global lock descriptor and one-core/memory caps verified. Preflight inputs/states retained; no partial BER curves or completion claim. H2/Acer ownership unchanged. IRIS remains queued, not launched.'),
            self.out / 'launch-publication.json')
        write(self.out / 'terminal.json', dict(status='production_launched_and_ack_pushed', completed_utc=utc(),
              production_unit=CAMPAIGN_UNIT, production_completion_claimed=False, iris_queued_not_launched=True))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'run'))
    parser.add_argument('--recipe', type=Path, required=True)
    parser.add_argument('--recipe-sha256', required=True)
    args = parser.parse_args()
    handoff = Handoff(args.recipe.resolve(), args.recipe_sha256)
    if args.action == 'check':
        print(json.dumps(dict(status='passed', source_pins=len(handoff.recipe['source_pins']), launched=False)))
        return
    with (handoff.root / 'handoff-orchestration.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        def terminated(signum, frame):
            raise RuntimeError('Handoff interrupted; active numerical units are preserved')
        signal.signal(signal.SIGTERM, terminated)
        existing_attempt = handoff.out.exists()
        try:
            handoff.run()
        except BaseException as error:
            if not existing_attempt and handoff.out.exists() and not (handoff.out / 'failure.json').exists():
                write(handoff.out / 'failure.json', dict(status='operator_stopped' if isinstance(error, OperatorStop) else 'failed',
                      phase=handoff.phase, error=repr(error), automatic_retry=False, active_numerical_units_preserved=True,
                      subprocess_output=getattr(error, 'output', b'').decode(errors='replace') if isinstance(getattr(error, 'output', b''), bytes) else str(getattr(error, 'output', '')),
                      failed_utc=utc()))
            raise


if __name__ == '__main__':
    main()
