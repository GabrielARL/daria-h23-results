#!/usr/bin/env python3
"""Check or run the N1024R5 assignment with a frozen source copy."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CONFIGS = ('n1024-p025', 'n1024-p05', 'n1024-p075', 'n1024-p12', 'n1024-p15')
OWNERS = {'gabiel-thinkpad-l440': 1, 'desktop-18to2oc': 2, 'desktop-biiaja2': 3}
SOURCE_COPY_EXCLUDES = (
    'paper/',
    'experiments/n1024r5/results/',
    'experiments/receiver_diagnostics/results/',
    'experiments/red12_four_receivers/results/',
    'experiments/two_lfm/results/',
)


def include_source_file(name):
    normalized = name.replace('\\', '/')
    return not any(normalized.startswith(prefix) for prefix in SOURCE_COPY_EXCLUDES)


def parse_captures(value):
    fields = tuple(item.strip() for item in value.split(','))
    if not all(fields):
        raise argparse.ArgumentTypeError('captures must contain nonempty integers from 1 to 4')
    try:
        captures = tuple(int(item) for item in fields)
    except ValueError as exc:
        raise argparse.ArgumentTypeError('captures must be comma-separated integers from 1 to 4') from exc
    if any(capture not in (1, 2, 3, 4) for capture in captures):
        raise argparse.ArgumentTypeError('captures must be integers from 1 to 4')
    if len(set(captures)) != len(captures):
        raise argparse.ArgumentTypeError('captures must not contain duplicates')
    return captures


def write(path, value):
    temp = path.with_suffix('.tmp')
    temp.write_text(json.dumps(value, indent=2)+'\n')
    temp.replace(path)


def check_plan(plan, root=None):
    root = ROOT if root is None else root
    import itertools
    expected=set(itertools.product(DEFAULT_CONFIGS,range(1,5),range(1,4)))
    actual=[(j['configuration'],j['capture'],j['hydrophone']) for j in plan['jobs']]
    if len(actual)!=60 or len(set(actual))!=60 or set(actual)!=expected:
        raise ValueError('N1024R5 must contain 60 unique jobs')
    if plan['frames']!=47 or plan['snr_db']!=list(range(0,21,2)):
        raise ValueError('wrong frame/SNR matrix')
    for job in plan['jobs']:
        if OWNERS[job['machine'].lower()]!=job['hydrophone']:
            raise ValueError('job assigned to the wrong machine')
    if plan['receivers']!=['standard','partial_fft','receiver3','receiver4','receiver5']:
        raise ValueError('all five receivers are required')
    for name,expected_hash in plan['source_sha256'].items():
        actual_hash=hashlib.sha256((root/name).read_bytes().replace(b'\r\n',b'\n')).hexdigest()
        if actual_hash!=expected_hash:
            raise ValueError('source differs from N1024R5 assignment: '+name)


def old_workers():
    markers=('two_lfm/launch.py','two_lfm/run.jl','two_lfm/receiver5_queue.py',
             'two_lfm/receiver5_run.jl','launch_sweep.py','launch_integer_cfo_followup.py',
             'launch_lower_pilot_followup.py')
    if os.name=='nt':
        raw=subprocess.check_output(['powershell','-NoProfile','-Command',
            'Get-CimInstance Win32_Process | Select-Object ProcessId,Name,CommandLine | ConvertTo-Json'],text=True)
        processes=json.loads(raw)
        if isinstance(processes,dict): processes=[processes]
        rows=[(str(p['ProcessId']),p['Name'],p.get('CommandLine') or '') for p in processes]
    else:
        raw=subprocess.check_output(['ps','-eo','pid=,comm=,args='],text=True)
        rows=[line.strip().split(None,2) for line in raw.splitlines() if len(line.strip().split(None,2))==3]
    return [{'pid':pid,'command':cmd} for pid,name,cmd in rows
            if pid!=str(os.getpid()) and name.lower().startswith(('julia','python','py.exe'))
            and any(marker in cmd.replace('\\','/') for marker in markers)]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--run', action='store_true', help='explicitly start this machine assignment')
    p.add_argument('--output', type=Path)
    p.add_argument('--data-dir', type=Path)
    p.add_argument('--julia', default='julia')
    p.add_argument('--hydrophone', type=int, choices=(1, 2, 3))
    p.add_argument('--configs',
                   help='comma-separated configuration stems; defaults to all five pilot ratios')
    p.add_argument('--captures', type=parse_captures, default=(1, 2, 3, 4),
                   help='comma-separated Red capture numbers from 1 to 4; defaults to all four')
    p.add_argument('--smoke', action='store_true')
    args = p.parse_args()
    plan = json.loads((ROOT/'experiments/n1024r5/plan.json').read_text())
    check_plan(plan)
    if not args.run:
        print(json.dumps({'status': plan['status'], 'jobs': len(plan['jobs']),
                          'assignments': plan['assignments'], 'launched': False}, indent=2))
        return
    if plan['status'] != 'queued' or (ROOT/'experiments/n1024r5/STOP.json').exists():
        p.error('N1024R5 queue is disabled')
    if not args.output or not args.data_dir:
        p.error('--run requires --output and --data-dir')
    active = old_workers()
    if active:
        p.error('Stop old workers and their restart watchers first: ' + str(active))
    output = args.output.expanduser().resolve()
    if output == ROOT or ROOT in output.parents or output.exists():
        p.error('output must be a new directory outside this checkout')
    hydrophone = args.hydrophone or OWNERS.get(socket.gethostname().lower())
    if hydrophone is None:
        p.error('unknown machine; specify --hydrophone')
    data = args.data_dir.expanduser().resolve()
    available = tuple(plan.get('configurations', DEFAULT_CONFIGS))
    if args.configs:
        configs = tuple(x.strip() for x in args.configs.split(',') if x.strip())
    else:
        configs = tuple(c for c in DEFAULT_CONFIGS if c in available)
    if len(set(configs)) != len(configs):
        p.error('duplicate configurations')
    if not configs:
        p.error('no configurations selected')
    unknown = sorted(set(configs) - set(available))
    if unknown:
        p.error('unknown configuration: ' + ', '.join(unknown))
    for name, expected in plan['source_sha256'].items():
        actual = hashlib.sha256((ROOT/name).read_bytes().replace(b'\r\n', b'\n')).hexdigest()
        if actual != expected:
            p.error(f'source differs from the shared LFM assignment: {name}')
    for n in range(1, 5):
        f = data / f'red_{n}.mat'
        if not f.is_file() or f.is_symlink():
            p.error(f'missing regular input: {f}')
        if hashlib.sha256(f.read_bytes()).hexdigest() != plan['input_sha256'][f.name]:
            p.error(f'input hash differs: {f}')
    output.mkdir(parents=True)
    source = output / 'source' / 'JunaV2'
    source.mkdir(parents=True)
    paths = subprocess.check_output(['git', 'ls-files', '-z'], cwd=ROOT).decode().split('\0')
    paths += [str(f.relative_to(ROOT)) for f in (ROOT/'experiments/n1024r5').rglob('*') if f.is_file()]
    paths += list(plan['source_sha256']) + ['experiments/n1024r5/plan.json']
    hashes = {}
    for name in sorted(n for n in set(filter(None, paths)) if include_source_file(n)):
        origin = ROOT / name
        if not origin.is_file():
            continue
        target = source / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(origin, target)
        hashes[name] = hashlib.sha256(target.read_bytes()).hexdigest()
    check_plan(plan, source)
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    dirty = subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT, text=True)
    jobs = [{'id': f'n1024r5-{c}-red{r}-h{hydrophone}', 'configuration': c, 'capture': r,
             'hydrophone': hydrophone, 'status': 'queued'} for c in configs for r in args.captures]
    state = {'created_utc': dt.datetime.now(dt.timezone.utc).isoformat(), 'pid': os.getpid(),
             'machine': socket.gethostname(), 'study': 'n1024r5', 'source_commit': commit, 'source_dirty_state': dirty,
             'source_sha256': hashes, 'scope': 'smoke' if args.smoke else 'full',
             'configurations': list(configs), 'captures': list(args.captures),
             'campaign_sha256': hashlib.sha256((ROOT/'experiments/n1024r5/plan.json').read_bytes()).hexdigest(),
             'data_dir': str(data), 'source': str(source), 'jobs': jobs, 'status': 'preparing'}
    write(output/'queue.json', state)
    env = os.environ.copy()
    env.update(JULIA_NUM_THREADS='1', OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1',
               JUNA_CORE_ROOT=str(source/'JunaCore'), PYTHONDONTWRITEBYTECODE='1',
               JUNA_TWO_LFM_SOURCE_COMMIT=commit, JUNA_TWO_LFM_SOURCE_DIRTY=dirty)
    environment = output/'environment'
    environment.mkdir()
    shutil.copy2(source/'experiments/receiver_diagnostics/Project.toml', environment/'Project.toml')
    # JULIA uses ARGS rather than interpolated path literals for Windows portability.
    setup = 'using Pkg; Pkg.develop(path=ARGS[1]); Pkg.instantiate()'
    try:
        with (output/'setup.log').open('w') as log:
            subprocess.run([args.julia, '--startup-file=no', f'--project={environment}', '-e', setup,
                            str(source/'JunaCore')], env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
        state['status'] = 'running'
        for job in jobs:
            if (ROOT/'experiments/n1024r5/STOP.json').exists():
                raise RuntimeError('N1024R5 stop requested before next job')
            job['status'] = 'running'
            job['started_utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
            write(output/'queue.json', state)
            destination = output/'results'/job['id']
            cmd = [args.julia, '--startup-file=no', f'--project={environment}',
                   str(source/'experiments/n1024r5/run.jl'),
                   str(source/f"experiments/n1024r5/configs/{job['configuration']}.toml"),
                   str(data), str(destination), str(job['capture']), str(hydrophone)]
            if args.smoke:
                cmd.append('--smoke')
            job['command'] = cmd
            write(output/'queue.json', state)
            with (output/f"{job['id']}.log").open('w') as log:
                subprocess.run(cmd, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
                subprocess.run([sys.executable, '-B', str(source/'experiments/n1024r5/validate.py'), str(destination)],
                               env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
            job['status'] = 'validated'
            job['finished_utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
            write(output/'queue.json', state)
        state['status'] = 'complete'
    except BaseException as exc:
        state['status'] = 'failed'
        state['error'] = str(exc)
        for job in jobs:
            if job['status'] == 'running':
                job['status'] = 'failed'
        raise
    finally:
        write(output/'queue.json', state)


if __name__ == '__main__':
    main()
