#!/usr/bin/env python3
"""Freeze source and run the assigned hydrophone with two LFMs."""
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
DEFAULT_CONFIGS = ('n1024-p025', 'n1024-p05', 'n1024-p075')
OWNERS = {'gabiel-thinkpad-l440': 1, 'desktop-18to2oc': 2, 'desktop-biiaja2': 3}
SOURCE_COPY_EXCLUDES = (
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


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--output', required=True, type=Path)
    p.add_argument('--data-dir', required=True, type=Path)
    p.add_argument('--julia', default='julia')
    p.add_argument('--hydrophone', type=int, choices=(1, 2, 3))
    p.add_argument('--configs',
                   help='comma-separated configuration stems; defaults to the original low-pilot set')
    p.add_argument('--captures', type=parse_captures, default=(1, 2, 3, 4),
                   help='comma-separated Red capture numbers from 1 to 4; defaults to all four')
    p.add_argument('--smoke', action='store_true')
    args = p.parse_args()
    output = args.output.expanduser().resolve()
    if output == ROOT or ROOT in output.parents or output.exists():
        p.error('output must be a new directory outside this checkout')
    hydrophone = args.hydrophone or OWNERS.get(socket.gethostname().lower())
    if hydrophone is None:
        p.error('unknown machine; specify --hydrophone')
    data = args.data_dir.expanduser().resolve()
    plan = json.loads((ROOT/'experiments/two_lfm/campaign.json').read_text())
    available = tuple(plan.get('configurations', DEFAULT_CONFIGS))
    if args.configs:
        configs = tuple(x.strip() for x in args.configs.split(',') if x.strip())
    else:
        configs = tuple(c for c in DEFAULT_CONFIGS if c in available)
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
    output.mkdir(parents=True)
    source = output / 'source' / 'JunaV2'
    source.mkdir(parents=True)
    paths = subprocess.check_output(['git', 'ls-files', '-z'], cwd=ROOT).decode().split('\0')
    paths += [str(f.relative_to(ROOT)) for f in (ROOT/'experiments/two_lfm').rglob('*') if f.is_file()]
    paths += ['JunaTest/test/two_lfm.jl']
    hashes = {}
    for name in sorted(n for n in set(filter(None, paths)) if include_source_file(n)):
        origin = ROOT / name
        if not origin.is_file():
            continue
        target = source / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(origin, target)
        hashes[name] = hashlib.sha256(target.read_bytes()).hexdigest()
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    dirty = subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT, text=True)
    jobs = [{'id': f'{c}-red{r}-h{hydrophone}', 'configuration': c, 'capture': r,
             'hydrophone': hydrophone, 'status': 'queued'} for c in configs for r in args.captures]
    state = {'created_utc': dt.datetime.now(dt.timezone.utc).isoformat(), 'pid': os.getpid(),
             'machine': socket.gethostname(), 'source_commit': commit, 'source_dirty_state': dirty,
             'source_sha256': hashes, 'scope': 'smoke' if args.smoke else 'full',
             'configurations': list(configs), 'captures': list(args.captures),
             'campaign_sha256': hashlib.sha256((ROOT/'experiments/two_lfm/campaign.json').read_bytes()).hexdigest(),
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
            job['status'] = 'running'
            job['started_utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
            write(output/'queue.json', state)
            destination = output/'results'/job['id']
            cmd = [args.julia, '--startup-file=no', f'--project={environment}',
                   str(source/'experiments/two_lfm/run.jl'),
                   str(source/f"experiments/two_lfm/configs/{job['configuration']}.toml"),
                   str(data), str(destination), str(job['capture']), str(hydrophone)]
            if args.smoke:
                cmd.append('--smoke')
            job['command'] = cmd
            write(output/'queue.json', state)
            with (output/f"{job['id']}.log").open('w') as log:
                subprocess.run(cmd, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
                subprocess.run([sys.executable, '-B', str(source/'experiments/two_lfm/validate.py'), str(destination)],
                               env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
            job['status'] = 'validated'
            job['finished_utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
            write(output/'queue.json', state)
        state['status'] = 'complete'
        try:
            subprocess.run([sys.executable, '-B', str(source/'experiments/two_lfm/plot.py'), str(output)],
                           env=env, check=True)
            state['plots'] = 'complete'
        except subprocess.CalledProcessError as exc:
            state['plots'] = 'failed'
            state['plot_error'] = str(exc)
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
