"""Native Windows DARIA N=2048 runner. Normal commands never download anything."""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import contextmanager
import csv
import ctypes
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import threading
import time
import tomllib

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    sys.modules[name] = value
    spec.loader.exec_module(value)
    return value


core = module('campaign_builder', ROOT / 'upstream/N2048_CAMPAIGN.py')
aggregate = module('campaign_aggregator', ROOT / 'harness_fast_frontend/campaign_aggregate.py')
NATIVE_PROFILE = 'windows-speed-v6'
FAST_SOURCE_FILES = ('frontend_fast.jl', 'replay_fast.jl', 'reconstruction_fast.jl')
ORIGINAL_SHA256 = core.CANDIDATE_SHA256
FAST_SHA256 = '8ad7f9b3587808b93caa1bbd283a03da29c481fab5914dea7af669cea073d1d6'
BENCHMARK_PARENT_SHA256 = 'f984a1d3f99d3a9898ee5aecd8438a60ecc4ab6c1ed57be210389ce92f7d1034'
MEMORY = {'heap_hint_mib': 4800, 'gc_every_cases': 0,
          'gc_threads': '1,0', 'compute_threads': 'auto',
          'case_lanes': 8, 'kernel_threads': 1}


class CampaignPaused(RuntimeError):
    pass
THREAD_VARS = ('JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'OMP_NUM_THREADS',
               'MKL_NUM_THREADS', 'BLIS_NUM_THREADS', 'GOTO_NUM_THREADS',
               'VECLIB_MAXIMUM_THREADS', 'NUMEXPR_NUM_THREADS', 'FFTW_NUM_THREADS')


def digest(path):
    return core.sha256(Path(path))


def atomic_json(path, value):
    core.atomic_text(path, json.dumps(value, indent=2, sort_keys=True) + '\n')


def available_memory_mib():
    if os.name != 'nt':
        return None
    class Memory(ctypes.Structure):
        _fields_ = [('length', ctypes.c_uint32), ('load', ctypes.c_uint32)] + [
            (name, ctypes.c_uint64) for name in
            ('total', 'available', 'page_total', 'page_available', 'virtual',
             'virtual_available', 'extended')]
    status = Memory()
    status.length = ctypes.sizeof(status)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status)):
        return None
    return status.available // 1024**2


def worker_count(requested, available=None, cpus=None):
    cpus = cpus or os.cpu_count() or 1
    if cpus != 8 or requested not in ('auto', '1'):
        raise ValueError('Validated profile uses one process with eight independent case lanes')
    if available is None:
        available = available_memory_mib()
    # Prior eight-lane validation peaks at 4,046 MiB. Keep 1,280 MiB free
    # even at the 6,400 MiB restart threshold; the 4,800 MiB heap hint remains.
    if available is None or available < 7680:
        raise RuntimeError('At least 7.5 GiB of available RAM is required for eight concurrent cases')
    return 1


def memory_for_workers(workers, cpus=None):
    cpus = cpus or os.cpu_count() or 1
    if workers != 1 or cpus != 8:
        raise ValueError('Expected one process and eight logical CPUs')
    return dict(MEMORY, compute_threads='8,0', smoke_compute_threads='8,0')


def memory_settings(cfg):
    memory = cfg.get('memory', MEMORY)
    return memory_for_workers(1) if memory['compute_threads'] == 'auto' else memory


def execution_cfg(cfg, index):
    memory = memory_settings(cfg).copy()
    if index == 0:
        memory['compute_threads'] = memory['smoke_compute_threads']
    return dict(cfg, memory=memory)


def settings(args):
    saved = json.loads((ROOT / 'settings-fast-frontend.json').read_text(encoding='utf-8'))
    def local(key):
        value = Path(saved[key])
        return (ROOT / value).resolve() if not value.is_absolute() else value.resolve()
    cfg = {key: local(key) for key in ('package', 'data', 'julia', 'depot', 'results')}
    if args.data:
        cfg['data'] = Path(args.data).resolve()
    cfg['workers_requested'] = args.workers or str(saved['workers'])
    cfg['hydrophones'] = args.hydrophones or [1, 2, 3]
    cfg['memory'] = saved.get('memory', MEMORY).copy()
    if cfg['memory'] != MEMORY:
        raise ValueError('Memory settings differ from the validated windows-speed-v6 profile')
    return cfg


def environment(cfg, offline=True):
    env = os.environ.copy()
    memory = memory_settings(cfg)
    home = str(ROOT)
    env.update({name: '1' for name in THREAD_VARS})
    env.update(JULIA_DEPOT_PATH=str(cfg['depot']), JULIA_LOAD_PATH='@;@stdlib',
               HOME=home, USERPROFILE=home, HOMEDRIVE=home[:2],
               HOMEPATH=home[2:],
               TEMP=str(ROOT / 'runtime/tmp'), TMP=str(ROOT / 'runtime/tmp'),
               JULIA_PKG_OFFLINE='true' if offline else 'false',
               JULIA_PKG_SERVER='' if offline else 'https://pkg.julialang.org',
               JULIA_PKG_PRECOMPILE_AUTO='0', JULIA_NUM_PRECOMPILE_TASKS='1',
               JULIA_HEAP_SIZE_HINT=f'{memory["heap_hint_mib"]}M',
               JULIA_NUM_GC_THREADS=memory['gc_threads'], UV_THREADPOOL_SIZE='1',
               DARIA_GC_EVERY_CASES=str(memory['gc_every_cases']),
               DARIA_CASE_LANES=str(memory['case_lanes']),
               DARIA_KERNEL_THREADS=str(memory['kernel_threads']),
               DARIA_STOP_FILE=str(cfg['results'] / 'STOP'),
               OMP_DYNAMIC='FALSE', MKL_DYNAMIC='FALSE', DARIA_PORTABLE_RUN='1',
               DARIA_DATA_ROOT=str(cfg['data']), PYTHONUTF8='1')
    # A separate temp directory per worker avoids concurrent LDPC cache generation.
    env['JULIA_NUM_THREADS'] = memory['compute_threads'].split(',')[0]
    return env


def julia_options(cfg):
    memory = memory_settings(cfg)
    return ['--compiled-modules=existing',
            f'--heap-size-hint={memory["heap_hint_mib"]}M',
            f'--threads={memory["compute_threads"]}',
            f'--gcthreads={memory["gc_threads"]}']


def source_scaffold(cfg):
    return cfg['package'] / 'app/scaffolds/h2'


def inspect_assets(cfg, hashes=True):
    missing = [f'Optimized source missing: {name}' for name in FAST_SOURCE_FILES if not (ROOT / name).is_file()]
    if not cfg['julia'].is_file():
        missing.append(f'Julia 1.12.6: {cfg["julia"]}')
    if digest(ROOT / 'candidate.jl') != ORIGINAL_SHA256:
        missing.append('candidate.jl differs from the pinned candidate')
    if not (ROOT / 'candidate_case_parallel.jl').is_file() or digest(ROOT / 'candidate_case_parallel.jl') != FAST_SHA256:
        missing.append('candidate_case_parallel.jl differs from the pinned optimized candidate')
    source = source_scaffold(cfg)
    record_path = source / 'campaign.toml'
    if not record_path.is_file():
        return missing + [f'source scaffold: {record_path}']
    record = tomllib.loads(record_path.read_text(encoding='utf-8'))
    for name, expected in record['provenance']['data_capture_sha256'].items():
        path = cfg['data'] / name
        if not path.is_file():
            missing.append(f'Recording missing: {path}')
        elif hashes and digest(path) != expected:
            missing.append(f'Recording checksum differs: {path}')
    lock = source / 'frozen_sha256.csv'
    if not lock.is_file():
        return missing + [f'source lock: {lock}']
    # Linux executable hashes are retained for provenance but Windows requires
    # the locally built .exe siblings. The deterministic randfile is mandatory.
    ignored = {'sonique/research/jade/JadeCore/tools/ldpc/' + x
               for x in ('make-gen', 'make-ldpc', 'print-pchk')}
    absent, changed = [], []
    for entry in csv.DictReader(lock.read_text(encoding='utf-8').splitlines()):
        relative = entry['relative_path']
        if relative in ignored:
            continue
        path = source / 'frozen' / relative
        if not path.is_file():
            absent.append(relative)
        elif hashes and digest(path) != entry['sha256']:
            changed.append(relative)
    if absent:
        missing.append(f'{len(absent)} frozen inputs missing: ' + ', '.join(absent[:5]))
    if changed:
        missing.append(f'{len(changed)} frozen inputs changed: ' + ', '.join(changed[:5]))
    helpers = source / 'frozen/sonique/research/jade/JadeCore/tools/ldpc'
    for tool in ('make-gen.exe', 'make-ldpc.exe', 'print-pchk.exe'):
        if not (helpers / tool).is_file():
            missing.append(f'Native LDPC helper missing: {tool}')
    if not (cfg['depot'] / 'packages').is_dir():
        missing.append('Windows Julia package depot has not been populated')
    return missing


def run_process(command, cfg, log=None, timeout=None, env=None):
    result = subprocess.run(command, cwd=ROOT, env=env or environment(cfg),
                            stdout=log or subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=timeout, text=True, encoding='utf-8', errors='replace')
    if result.returncode:
        raise RuntimeError(f'Process exited {result.returncode}: ' +
                           ((result.stdout or '')[-5000:] if log is None else str(log.name)))
    return result.stdout


def check(cfg, load_packages=True, require_smoke=True):
    (ROOT / 'runtime/tmp').mkdir(parents=True, exist_ok=True)
    failures = inspect_assets(cfg)
    if failures:
        raise RuntimeError('\n'.join(failures))
    validation = tomllib.loads((ROOT / 'CASE-PARALLEL-VALIDATION.toml').read_text())
    if validation.get('status') != 'passed' or validation.get('candidate_sha256') != FAST_SHA256:
        raise RuntimeError('Optimized candidate has not passed its numerical/speed validation')
    if tuple(validation.get(key) for key in ('compute_threads', 'case_lanes', 'kernel_threads')) != (8, 8, 1):
        raise RuntimeError('Validation used a different concurrency layout')
    sample = validation.get('configurations', [])
    if validation.get('parent_sha256') != BENCHMARK_PARENT_SHA256 or len(sample) != 3 or any(
        row.get('cases') != 8 or row.get('repetitions') != 3 or row.get('exact_matches') != 24
        for row in sample):
        raise RuntimeError('Eight-case execution requires 72 exact numerical comparisons')
    if sum(row['parallel_seconds'] for row in sample) >= sum(row['serial_seconds'] for row in sample):
        raise RuntimeError('Concurrent cases did not improve measured throughput')
    if max(row['peak_rss_mib'] for row in sample) >= 6400:
        raise RuntimeError('Concurrent validation exceeded the memory budget')
    optimized = json.loads((ROOT / 'FAST-FRONTEND-VALIDATION.json').read_text())
    if optimized.get('status') != 'passed' or optimized.get('exact_reconstruction_cases', 0) < 120:
        raise RuntimeError('Fast reconstruction requires 120 exact input comparisons')
    required_sources = {*FAST_SOURCE_FILES, 'runner_fast_frontend.py',
                        'candidate_case_parallel.jl',
                        'harness_fast_frontend/run_campaign_worker.jl',
                        'harness_fast_frontend/receiver_adapter.jl',
                        'harness_fast_frontend/cases.toml',
                        'harness_fast_frontend/campaign_aggregate.py'}
    if not required_sources.issubset(optimized.get('source_sha256', {})):
        raise RuntimeError('Optimized validation receipt is missing source pins')
    for name, expected in optimized['source_sha256'].items():
        if name not in required_sources or digest(ROOT / name) != expected:
            raise RuntimeError(f'Optimized source differs from validation: {name}')
    if require_smoke and optimized.get('smoke', {}).get('exact_cases', 0) != 188:
        raise RuntimeError('The optimized profile requires its isolated 188-case smoke test')
    workers = worker_count(cfg['workers_requested'])
    cfg['memory'] = memory_for_workers(workers)
    if not load_packages:
        # The campaign worker loads these same libraries itself. Avoid a second
        # throwaway JIT process before every launch; explicit check still imports.
        return workers
    project = source_scaffold(cfg) / 'frozen/environment'
    # Loading the numerical packages offline resolves native DLL artifacts too.
    code = ('VERSION == v"1.12.6" || error("Julia 1.12.6 required"); '
            'using FFTW, MAT, JadeJcade, JunaCore, SignalAnalysis; '
            'FFTW.fft(ones(8)); println("OFFLINE_DEPENDENCIES_OK")')
    output = run_process([str(cfg['julia']), *julia_options(cfg),
                          '--startup-file=no', '--history-file=no',
                          f'--project={project}', '-e', code], cfg, timeout=600)
    if 'OFFLINE_DEPENDENCIES_OK' not in output:
        raise RuntimeError('Dependency check did not return its completion marker')
    return workers


@contextmanager
def exclusive_lock(root):
    import msvcrt
    root.mkdir(parents=True, exist_ok=True)
    with (root / 'runner.lock').open('a+b') as handle:
        if handle.tell() == 0:
            handle.write(b'0')
            handle.flush()
        handle.seek(0)
        try:
            msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError as error:
            raise RuntimeError('Another Windows DARIA runner is active') from error
        try:
            yield
        finally:
            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)


def configure_builder(cfg, workers):
    cfg['memory'] = memory_for_workers(workers)
    core.PACKAGE_ROOT = cfg['package']
    core.WORK_ROOT = ROOT
    core.HARNESS_ROOT = ROOT / 'harness_fast_frontend'
    core.CANDIDATE_SOURCE = ROOT / 'candidate_case_parallel.jl'
    core.CANDIDATE_SHA256 = FAST_SHA256
    core.SOURCE_SCAFFOLD = source_scaffold(cfg)
    core.SCAFFOLD_ROOT = cfg['results'] / 'scaffolds'
    core.RESULTS_ROOT = cfg['results']
    core.JULIA = cfg['julia']
    core.WORKERS = workers
    core.RSS_LIMIT_MIB = 6400
    core.ATTEMPT_IDS = {h: f'DARIA-N2048-H{h}-WINDOWS-SPEED-010' for h in (1, 2, 3)}
    core.capture_hashes = lambda: {i: digest(cfg['data'] / f'red_{i}.mat') for i in range(1, 5)}
    # Paths in TOML use forward slashes; Julia normalizes them on comparison.
    original_manifest = core.campaign_manifest_text
    def manifest(*args, **kwargs):
        text = original_manifest(*args, **kwargs).replace('\\', '/')
        text = text.replace('initial_workers = 2', f'initial_workers = {workers}')
        text = text.replace('maximum_workers = 2', f'maximum_workers = {workers}')
        text = text.replace('physical_cpu_affinity = [0, 2]', 'physical_cpu_affinity = []')
        return text + f'\n[windows_port]\nprofile = "{NATIVE_PROFILE}"\n' + ''.join(
            f'{key} = {json.dumps(value)}\n' for key, value in cfg['memory'].items()) + (
                f'parent_candidate_sha256 = "{ORIGINAL_SHA256}"\n') + '\n[fast_frontend_sources]\n' + ''.join(
                f'{json.dumps(name)} = "{digest(ROOT / name)}"\n' for name in FAST_SOURCE_FILES)
    core.campaign_manifest_text = manifest


def case_identity(ordinal, hydrophone):
    return aggregate.expected_specs(hydrophone)[ordinal - 1]


def verify_chunk(campaign, index, hydrophone, attempt, require_receipt=True):
    start, stop, label = core.chunk_bounds(index)
    if require_receipt and not core.chunk_done(campaign, index, attempt):
        return False
    for spec in aggregate.expected_specs(hydrophone)[start - 1:stop]:
        result = aggregate.verify_case(campaign, spec, attempt)
        if result.get('ber_eligible') is not True:
            raise RuntimeError(f'{spec.case_id}: ineligible result retained; inspect before continuing')
        inp = tomllib.loads((campaign / spec.relative_directory / 'input.toml').read_text())
        if inp.get('candidate_source_sha256') != core.CANDIDATE_SHA256:
            raise RuntimeError(f'{spec.case_id}: candidate identity differs')
    return True


def command_for(cfg, h, index, lane):
    campaign = cfg['results'] / f'h{h}/campaign'
    scaffold = cfg['results'] / f'scaffolds/h{h}'
    # Reuse registered scientific parameters, stripping only Linux taskset.
    command = core.worker_command(h, campaign, scaffold, index, lane)[3:]
    command[1:1] = julia_options(execution_cfg(cfg, index))
    return command


def prepare(cfg, workers):
    configure_builder(cfg, workers)
    signature = {'profile': NATIVE_PROFILE, 'workers': workers, 'memory': cfg['memory'],
                 'data': str(cfg['data']), 'root': str(ROOT),
                 'sources': {str(p.relative_to(ROOT)): digest(p)
                             for p in [ROOT / 'runner_fast_frontend.py', ROOT / 'upstream/N2048_CAMPAIGN.py',
                                       ROOT / 'candidate.jl', ROOT / 'candidate_case_parallel.jl',
                                       *(ROOT / name for name in FAST_SOURCE_FILES),
                                       *sorted((ROOT / 'harness_fast_frontend').glob('*.*'))]
                             if p.is_file()}}
    receipt = cfg['results'] / 'configuration.json'
    if receipt.exists():
        if json.loads(receipt.read_text()) != signature:
            raise RuntimeError('Existing run has different settings/source. Use a new results folder.')
    else:
        if any(cfg['results'].glob('h*/campaign')):
            raise RuntimeError('Existing campaign has no Windows configuration receipt')
        atomic_json(receipt, signature)
    for h in cfg['hydrophones']:
        scaffold = core.build_scaffold(h)
        campaign = core.build_campaign(h, scaffold)
        frozen_frontend = campaign / 'source-snapshot/fast_frontend'
        frozen_frontend.mkdir(exist_ok=True)
        for name in FAST_SOURCE_FILES:
            target = frozen_frontend / name
            if not target.exists():
                target.write_bytes((ROOT / name).read_bytes())
            if digest(target) != digest(ROOT / name):
                raise RuntimeError(f'Frozen optimized source changed: {target}')


def execute(cfg, workers, smoke_only=False):
    stop = threading.Event()
    active = set()
    guard = threading.Lock()
    def launch(h, index, lane):
        campaign = cfg['results'] / f'h{h}/campaign'
        attempt = core.ATTEMPT_IDS[h]
        if core.chunk_done(campaign, index, attempt):
            verify_chunk(campaign, index, h, attempt)
            return
        label = core.chunk_bounds(index)[2]
        scratch = cfg['results'] / 'temp' / f'h{h}-lane{lane}'
        scratch.mkdir(parents=True, exist_ok=True)
        env = environment(execution_cfg(cfg, index))
        env.update(TEMP=str(scratch), TMP=str(scratch))
        with (campaign / 'logs' / f'{label}.log').open('a', encoding='utf-8') as log:
            for restart in range(core.CASES_PER_CHUNK + 1):
                if stop.is_set() or (cfg['results'] / 'STOP').exists():
                    raise CampaignPaused('Stop requested; completed cases preserved')
                with guard:
                    process = subprocess.Popen(command_for(cfg, h, index, lane), cwd=ROOT,
                                               env=env, stdout=log, stderr=subprocess.STDOUT)
                    active.add(process)
                try:
                    code = process.wait()
                finally:
                    with guard:
                        active.discard(process)
                if code == 0:
                    if not verify_chunk(campaign, index, h, attempt):
                        raise RuntimeError('Worker exited without a valid chunk receipt')
                    print(f'H{h} {label} verified', flush=True)
                    return
                if code == 76:
                    raise CampaignPaused('Paused at a case boundary; completed cases preserved')
                if code != 75:
                    raise RuntimeError(f'Worker failed ({code}); see {log.name}')
            raise RuntimeError(f'{label}: excessive memory restarts')
    def lane_run(h, indices, lane):
        for index in indices:
            launch(h, index, lane)
    try:
        for h in cfg['hydrophones']:
            atomic_json(cfg['results'] / 'job-status.json',
                        {'status': 'running', 'phase': 'smoke', 'hydrophone': h,
                         'pid': os.getpid(), 'workers': workers, 'case_lanes': cfg['memory']['case_lanes'],
                         'compute_threads': cfg['memory']['smoke_compute_threads'], 'time': core.utc_now()})
            launch(h, 0, 1)
            if smoke_only:
                continue
            atomic_json(cfg['results'] / 'job-status.json',
                        {'status': 'running', 'phase': 'campaign', 'hydrophone': h,
                         'pid': os.getpid(), 'workers': workers, 'case_lanes': cfg['memory']['case_lanes'],
                         'compute_threads': cfg['memory']['compute_threads'], 'time': core.utc_now()})
            pool = ThreadPoolExecutor(max_workers=workers)
            try:
                futures = [pool.submit(lane_run, h, list(range(1 + lane, 48, workers)), lane + 1)
                           for lane in range(workers)]
                for future in as_completed(futures):
                    future.result()
            except BaseException:
                stop.set()
                with guard:
                    for process in list(active):
                        if process.poll() is None:
                            process.terminate()
                raise
            finally:
                pool.shutdown(wait=True, cancel_futures=True)
            campaign = cfg['results'] / f'h{h}/campaign'
            # A new aggregate on each invocation prevents stale failed finals.
            out = campaign / 'aggregation' / f'checked-{time.time_ns()}'
            code = aggregate.aggregate(campaign, out)
            if code:
                raise RuntimeError(f'H{h} aggregate failed integrity: {out}')
            atomic_json(campaign / 'latest-complete.json', {'path': str(out), 'status': 'complete'})
        atomic_json(cfg['results'] / 'job-status.json',
                    {'status': 'smoke_passed' if smoke_only else 'complete', 'time': core.utc_now()})
    finally:
        stop.set()
        with guard:
            for process in list(active):
                if process.poll() is None:
                    process.terminate()


def table(cfg):
    failures = inspect_assets(cfg, hashes=False)
    status_path = cfg['results'] / 'job-status.json'
    status = json.loads(status_path.read_text()) if status_path.exists() else {}
    active = False
    if cfg['results'].exists():
        try:
            with exclusive_lock(cfg['results']):
                pass
        except RuntimeError:
            active = True
    print('DARIA N=2048 / rate 1/4 / offline native Windows')
    print(f'Logical CPUs: {os.cpu_count()}  Available RAM: {available_memory_mib()} MiB')
    if status:
        label = status['status']
        if label in ('running', 'checking') and not active:
            label = 'interrupted'
        print(f'Job: {label}  Phase: {status.get("phase", "-")}  '
              f'Worker limit: {status.get("workers", "-")}  '
              f'Threads/process: {status.get("compute_threads", "-")}  PID: {status.get("pid", "-")}')
        if status.get('error'):
            print('Last error: ' + status['error'])
    print('Hydrophone  Configuration   Expected  Recorded  State')
    for h in cfg['hydrophones']:
        for _, pilot, _ in core.CONFIGURATIONS:
            root = cfg['results'] / f'h{h}/campaign/cases/{pilot}'
            count = sum(1 for _ in root.rglob('completion.toml')) if root.exists() else 0
            state = 'BLOCKED' if failures else 'READY / RESUMABLE'
            if active:
                state = 'RUNNING' if status.get('hydrophone') == h else 'QUEUED'
            elif status.get('status') == 'paused':
                state = 'PAUSED'
            elif status.get('status') == 'blocked':
                state = 'STOPPED; SEE ERROR'
            elif (cfg['results'] / f'h{h}/campaign/latest-complete.json').exists():
                state = 'VERIFIED COMPLETE'
            print(f'H{h:<10} n2048-{pilot:<8} {3008:>8} {count:>9}  {state}')
    if failures:
        print('\nMissing prerequisites:')
        for failure in failures:
            print(' - ' + failure)
    print('\nRecorded counts are progress only; check/run verify hashes and eligibility.')
    return 2 if failures else 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['status', 'check', 'prepare', 'smoke', 'run', 'stop'])
    parser.add_argument('--data', help='Folder containing red_1.mat through red_4.mat')
    parser.add_argument('--workers', help='auto uses all logical CPUs subject to RAM limits')
    parser.add_argument('--hydrophones', type=int, choices=[1, 2, 3], nargs='+')
    args = parser.parse_args(argv)
    cfg = settings(args)
    if args.action == 'status':
        return table(cfg)
    if args.action == 'stop':
        core.atomic_text(cfg['results'] / 'STOP', 'Pause after the current atomic case\n')
        return 0
    with exclusive_lock(cfg['results']):
        if (cfg['results'] / 'STOP').exists():
            raise RuntimeError('STOP marker exists. Remove it when ready to resume.')
        is_job = args.action in ('run', 'smoke')
        try:
            if is_job:
                atomic_json(cfg['results'] / 'job-status.json',
                            {'status': 'checking', 'pid': os.getpid(), 'time': core.utc_now()})
            workers = check(cfg, load_packages=not is_job, require_smoke=args.action != 'smoke')
            print(f'Offline asset checks passed; workers: {workers}; '
                  f'compute threads per worker: {cfg["memory"]["compute_threads"]}', flush=True)
            if args.action == 'check':
                return 0
            prepare(cfg, workers)
            if is_job:
                execute(cfg, workers, smoke_only=args.action == 'smoke')
        except (Exception, KeyboardInterrupt) as error:
            if is_job:
                atomic_json(cfg['results'] / 'job-status.json',
                            {'status': 'paused' if isinstance(error, CampaignPaused) else 'blocked',
                             'error': str(error), 'time': core.utc_now()})
            raise
    return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (Exception, KeyboardInterrupt) as error:
        print(f'BLOCKED/STOPPED: {error}', file=sys.stderr)
        raise SystemExit(2)
