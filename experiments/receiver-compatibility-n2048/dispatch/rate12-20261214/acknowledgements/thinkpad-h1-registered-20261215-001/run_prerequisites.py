#!/usr/bin/env python3.11
"""Run the two unchanged published synthetic gates, serially and before inputs."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import time

JULIA_ADMISSION = r'''
using SHA
path = ENV["DARIA_IRIS_NUMERICAL_LOCK"]
path == "/tmp/jadejcade-r3-exclusive.lock" || error("Wrong global numerical lock")
fd = parse(Int, ENV["DARIA_NUMERICAL_LOCK_FD"])
controller = parse(Int, ENV["DARIA_CONTROLLER_PID"])
a, b = stat(path), stat("/proc/self/fd/$fd")
(a.device, a.inode) == (b.device, b.inode) || error("Inherited numerical descriptor differs")
owned = any(eachline("/proc/locks")) do line
    x = split(line)
    length(x) >= 6 && x[2] == "FLOCK" && x[4] == "WRITE" &&
        x[5] == string(controller) && last(split(x[6], ':')) == string(a.inode)
end
owned || error("Parent numerical lock ownership missing")
ccall(:flock, Cint, (Cint,Cint), fd, 2|4) == 0 || error("Inherited lock not exclusive")
include(ARGS[1])
'''


def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def require(value, reason):
    if not value:
        raise RuntimeError(reason)


def load(recipe_path, digest):
    require(sha(recipe_path) == digest, 'Externally pinned prerequisites recipe differs')
    recipe = json.loads(Path(recipe_path).read_text())
    require(recipe['N'] == 2048 and recipe['rate'] == '1/2' and recipe['hydrophone'] == 1, 'Wrong prerequisites geometry')
    require(sha(__file__) == recipe['runner_sha256'], 'Prerequisites runner changed')
    require(sha(recipe['controller_path']) == recipe['controller_sha256'], 'Controller utility changed')
    spec = importlib.util.spec_from_file_location('prerequisite_utilities', recipe['controller_path'])
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    require(recipe['numerical_lock'] == str(m.LOCK), 'Prerequisites lock differs')
    require(sha(recipe['source_closure_path']) == recipe['source_closure_sha256'], 'Frozen source closure changed')
    closure = json.loads(Path(recipe['source_closure_path']).read_text())
    require(closure['source_commit'] == recipe['source_commit'] and len(closure['files']) >= 100, 'Frozen source registration differs')
    require(subprocess.check_output(['git', '-C', recipe['source_root'], 'rev-parse', 'HEAD'], text=True).strip() == recipe['source_commit'], 'Frozen checkout advanced')
    require(not subprocess.check_output(['git', '-C', recipe['source_root'], 'status', '--porcelain', '--untracked-files=no'], text=True).strip(), 'Frozen tracked source changed')
    for item in closure['files']:
        require(sha(item['path']) == item['sha256'], 'Frozen scientific source changed: ' + item['path'])
    require(sha(recipe['julia_bin']) == recipe['julia_sha256'], 'Julia executable differs')
    m.environment(recipe, -1)
    require(0 < recipe['max_worker_rss_bytes'] <= 3200 * 1024**2, 'Prerequisites RSS cap differs')
    return recipe, closure, m


def run_script(recipe, m, root, script, extra, fd, label):
    source = Path(recipe['source_root']) / 'experiments/receiver-compatibility-n2048' / script
    env = m.environment(recipe, fd)
    env.update(extra)
    command = ['/usr/bin/time', '-v', '-o', str(root / (label + '.rss.txt')), recipe['julia_bin'],
               '--startup-file=no', '--threads=1', '--gcthreads=1', '--project=' + recipe['project'],
               '-e', JULIA_ADMISSION, str(source)]
    proof = m.lock_evidence(fd)
    m.write_json(root / (label + '.launch.json'), dict(command=command, lock=proof, script_sha256=sha(source),
                 actual_numerical_lock=env['DARIA_IRIS_NUMERICAL_LOCK'], started_utc=m.utc()), True)
    peak = 0
    started = time.monotonic()
    limited = False
    with (root / (label + '.stdout.log')).open('x') as out, (root / (label + '.stderr.log')).open('x') as err:
        process = subprocess.Popen(command, stdout=out, stderr=err, stdin=subprocess.DEVNULL, env=env, pass_fds=(fd,))
        m.write_json(root / 'status.json', dict(status='running', stage=label, supervisor_pid=process.pid, lock=proof, updated_utc=m.utc()))
        while process.poll() is None:
            family = m.descendants(process.pid)
            peak = max([peak] + [m.resident_bytes(pid) for pid in family])
            if peak > recipe['max_worker_rss_bytes']:
                limited = True
                for pid in family - {process.pid}:
                    try:
                        os.kill(pid, 15)
                    except ProcessLookupError:
                        pass
            time.sleep(.5)
        code = process.wait()
    raw = (root / (label + '.rss.txt')).read_text()
    match = re.search(r'Maximum resident set size \(kbytes\):\s*(\d+)', raw)
    require(match is not None, 'Measured GNU time RSS missing')
    peak = max(peak, int(match.group(1)) * 1024)
    m.write_json(root / (label + '.process.json'), dict(returncode=code, peak_rss_bytes=peak,
                 elapsed_seconds=time.monotonic() - started, rss_limit_stop=limited, finished_utc=m.utc()), True)
    require(code == 0 and not limited, 'Prerequisites failed; evidence retained and no automatic retry')


def run(recipe_path, digest):
    recipe, closure, m = load(recipe_path, digest)
    root = Path(recipe['output_root'])
    require(not root.exists(), 'Prerequisites output already exists; no automatic retry')
    with m.exclusive(root.parent / 'prerequisites.lock'), m.exclusive(m.LOCK) as fd:
        require(m.shutil.disk_usage(root.parent).free > m.RESERVE + 1024**3, 'Insufficient prerequisites disk reserve')
        root.mkdir()
        snapshots = root / 'source_snapshot'
        snapshots.mkdir()
        for item in closure['files']:
            target = snapshots / item['sha256']
            if not target.exists():
                m.shutil.copyfile(item['path'], target)
            require(sha(target) == item['sha256'], 'Prerequisites source snapshot differs')
        m.write_json(root / 'registration.json', dict(recipe_sha256=digest, source_closure_sha256=recipe['source_closure_sha256'],
                     runner_sha256=sha(__file__), source_commit=recipe['source_commit'], lock=m.lock_evidence(fd),
                     production_receiver_solves=0, synthetic_tests_only=True, created_utc=m.utc()), True)
        try:
            run_script(recipe, m, root, 'test_daria.jl', {'N2048_DARIA_TEST_OUTPUT': str(root / 'daria')}, fd, 'daria-all-pilots')
            load(recipe_path, digest)
            run_script(recipe, m, root, 'test_geometry_and_iris.jl', {'N2048_GEOMETRY_TEST_RECEIPT': str(root / 'geometry-iris.toml')}, fd, 'geometry-iris-all-pilots')
            load(recipe_path, digest)
            gate_config = dict(source_root=recipe['source_root'], prerequisite_receipts={
                'daria': dict(path=str(root / 'daria/receipt.toml'), sha256=sha(root / 'daria/receipt.toml')),
                'geometry_iris': dict(path=str(root / 'geometry-iris.toml'), sha256=sha(root / 'geometry-iris.toml'))})
            m.verify_prerequisites(gate_config)
            terminal = dict(status='passed', N=2048, rate='1/2', hydrophone=1, source_commit=recipe['source_commit'],
                            recipe_sha256=digest, receipts=gate_config['prerequisite_receipts'], synthetic_tests_only=True,
                            production_receiver_solves=0, production_preflight_passed=False, completed_utc=m.utc())
            m.write_json(root / 'terminal.json', terminal, True)
            m.write_json(root / 'status.json', dict(status='passed', production_receiver_solves=0, updated_utc=m.utc()))
            print(json.dumps(terminal, indent=2, sort_keys=True))
        except BaseException as error:
            m.write_json(root / 'failure.json', dict(status='failed', error=str(error), automatic_retry=False, failed_utc=m.utc()), True)
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'run'))
    parser.add_argument('--recipe', type=Path, required=True)
    parser.add_argument('--recipe-sha256', required=True)
    args = parser.parse_args()
    if args.action == 'check':
        recipe, closure, m = load(args.recipe, args.recipe_sha256)
        print(json.dumps(dict(status='passed', files=len(closure['files']), numerical_execution=False)))
    else:
        run(args.recipe, args.recipe_sha256)


if __name__ == '__main__':
    main()
