"""Prepare, generate and verify separately frozen R14 inputs. Never run receivers.

Preparing a closure is not a geometry/sample/equivalence pass. Generation is an
explicit, exclusively locked operation on the assigned producer host only.
"""
import argparse
import contextlib
import ctypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import time
import verify_inputs as V

HERE = Path(__file__).resolve().parent
N1024 = 'experiments/receiver-compatibility-n1024/'
N2048 = 'experiments/receiver-compatibility-n2048/'
SOURCE_PINS = {
    N1024 + 'fixtures.jl': '99cd604576c42df0d755ab3b682fa0ea04570b0e0df74c754217431c1f2111d5',
    N1024 + 'runtime_compatibility.jl': '791f379aa9f42fa541e0856495c2f835adac2e9c098ea6ab0d52e150c80e305f',
    N1024 + 'sources/runtime/manifest.json': V.RUNTIME_MANIFEST_SHA,
    N2048 + 'fixtures.jl': 'b4e56ad31400c433e64e3a27ad8fe68ef6ad0a704f89ac5647b0ea951bc9fbc8',
    N2048 + 'inputs/export_inputs.jl': '2862b9e219109ad46a2044cc9da5c8788e94353f8f356d3f7ac6d618330edbfd',
}
RESERVE, TEMP_RESERVE, MAX_RSS = 10 * 1024**3, 512 * 1024**2, 2 * 1024**3
TOOLS = ('r14_inputs.py', 'verify_inputs.py', 'fixtures_r14.jl', 'geometry_r14.jl')


def write_json(path, value):
    with Path(path).open('x', encoding='utf-8', newline='\n') as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write('\n')


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def require(ok, message):
    V.require(ok, message)


def fresh(path):
    path = Path(path).absolute()
    require(not path.exists() and not path.is_symlink() and path.parent.is_dir() and
            not any(p.is_symlink() or getattr(p.stat(), 'st_file_attributes', 0) & 1024 for p in path.parents),
            'Use a fresh output with an existing regular parent')
    return path


def replace_once(text, old, new, count=1):
    require(text.count(old) == count, 'Frozen exporter anchor differs: ' + old[:60])
    return text.replace(old, new)


def derive_exporter(raw):
    require(hashlib.sha256(raw).hexdigest() == SOURCE_PINS[N2048 + 'inputs/export_inputs.jl'], 'Parent exporter bytes differ')
    text = raw.decode()
    for old, new, count in (
        ('8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39', V.GRAPH, 1),
        ('"rate"=>"1/2"', '"rate"=>"1/4"', 2),
        ('"code_k"=>6120', '"code_k"=>3060', 1),
        ('10*1024^3 + 64*1024^2', '10*1024^3 + 512*1024^2', 1),
        ('Base.invokelatest(generate,rt,out,h,indices,ARGS[5])',
         'F.validate_all_contexts(rt)\n    Base.invokelatest(generate,rt,out,h,indices,ARGS[5])', 1),
    ):
        text = replace_once(text, old, new, count)
    # No payload, modulation, replay, snapshot, RNG or noise-expression changes.
    return text.encode()


def committed_tools(allow_unpublished=False):
    env = dict(os.environ, GIT_NO_LAZY_FETCH='1')
    repo = Path(subprocess.check_output(['git', '-C', str(HERE), 'rev-parse', '--show-toplevel'], env=env, text=True).strip())
    commit = subprocess.check_output(['git', '-C', str(repo), 'rev-parse', 'HEAD'], env=env, text=True).strip()
    require(len(commit) == 40, 'Missing full tooling commit')
    verified = True
    for name in TOOLS:
        relative = (HERE / name).relative_to(repo).as_posix()
        result = subprocess.run(['git', '-C', str(repo), 'show', commit + ':' + relative], env=env, capture_output=True)
        verified &= result.returncode == 0 and hashlib.sha256(result.stdout).hexdigest() == V.sha(HERE / name)
    require(verified or allow_unpublished, 'Publish the exact preparation tools before freezing an execution closure')
    return commit, verified


def prepare(source, package, output, allow_unpublished=False):
    source, package, output = Path(source).resolve(), Path(package).resolve(), fresh(output)
    commit, committed = committed_tools(allow_unpublished)
    for relative, digest in SOURCE_PINS.items():
        require(V.sha(source / relative) == digest, 'Unregistered parent source: ' + relative)
    manifest_path = source / (N1024 + 'sources/runtime/manifest.json')
    manifest = read_json(manifest_path)
    require(manifest['revision'] == V.REVISION and len(manifest['files']) == 196, 'Frozen runtime manifest differs')
    runtime = package / 'app/scaffolds/h2/frozen'
    sources = {}
    for item in manifest['files']:
        relative = Path(item['path']).relative_to('cache')
        path = runtime / relative
        require(V.sha(path) == item['sha256'], 'Frozen runtime changed: ' + str(path))
        sources['runtime/' + relative.as_posix()] = dict(path=str(path), sha256=item['sha256'])
    for c, digest in enumerate(V.CAPTURE, 1):
        require(V.sha(package / 'inputs/data' / f'red_{c}.mat') == digest, 'Capture source changed')
    for name in ('Project.toml', 'Manifest.toml'):
        path = runtime / 'environment' / name
        sources['environment/' + name] = dict(path=str(path), sha256=V.sha(path))
    scaffold = package / 'app/scaffolds/h2/campaign.toml'
    sources['scaffold/campaign.toml'] = dict(path=str(scaffold), sha256=V.sha(scaffold))
    output.mkdir()
    closure = output / 'closure'
    n2048 = closure / 'experiments/receiver-compatibility-n2048'
    n1024 = closure / 'experiments/receiver-compatibility-n1024'
    (n2048 / 'inputs').mkdir(parents=True)
    (n2048 / 'configs').mkdir()
    n1024.mkdir()
    for name in ('fixtures.jl', 'runtime_compatibility.jl'):
        shutil.copyfile(source / N1024 / name, n1024 / name)
    shutil.copyfile(HERE / 'fixtures_r14.jl', n2048 / 'fixtures.jl')
    shutil.copyfile(HERE / 'geometry_r14.jl', n2048 / 'inputs/geometry_r14.jl')
    (n2048 / 'inputs/export_inputs.jl').write_bytes(derive_exporter((source / N2048 / 'inputs/export_inputs.jl').read_bytes()))
    for pilot, digest in V.CONFIG.items():
        path = HERE.parent / 'configs' / f'n2048-{pilot}.toml'
        require(V.sha(path) == digest, 'Quarter configuration bytes changed')
        shutil.copyfile(path, n2048 / 'configs' / path.name)
    for path in closure.rglob('*'):
        if path.is_file():
            sources['closure/' + path.relative_to(closure).as_posix()] = dict(path=str(path), sha256=V.sha(path))
    for relative, digest in SOURCE_PINS.items():
        sources['parent/' + relative] = dict(path=str(source / relative), sha256=digest)
    for name in TOOLS:
        sources['tool/' + name] = dict(path=str(HERE / name), sha256=V.sha(HERE / name))
    snap = output / 'source_snapshot'
    snap.mkdir()
    for item in sources.values():
        target = snap / item['sha256']
        if not target.exists():
            shutil.copyfile(item['path'], target)
        require(V.sha(target) == item['sha256'], 'Frozen source snapshot differs')
    value = dict(schema_version=1, kind='r14_input_preparation_only', source_commit=commit,
                 runtime_revision=V.REVISION, runtime_source_manifest_sha256=V.RUNTIME_MANIFEST_SHA,
                 N=2048, rate='1/4', code_n=12240, code_k=3060, frame_ofdm_symbols=3,
                 configs=V.CONFIG, graph_sha256=V.GRAPH, captures=V.CAPTURE,
                 package=str(package), project=str(runtime / 'environment'),
                 exporter=str(n2048 / 'inputs/export_inputs.jl'), geometry_checker=str(n2048 / 'inputs/geometry_r14.jl'),
                 sources=sources, source_inventory_sha256=V.inventory_sha(sources), tooling_committed_verified=committed,
                 geometry_test_passed=False, physical_input_sample_passed=False,
                 native_receiver_equivalence_passed=False, receiver_runs_started=0,
                 automatic_launch_authorized=False, execution_confirmed=False)
    write_json(output / 'preparation.json', value)
    return dict(status='prepared_not_numerically_validated', preparation=str(output / 'preparation.json'),
                preparation_sha256=V.sha(output / 'preparation.json'), source_files=len(sources), receiver_runs_started=0)


def check(path, expected):
    path = Path(path).resolve()
    require(V.sha(path) == expected, 'External preparation pin differs')
    value = read_json(path)
    require((value['kind'], value['runtime_revision'], value['runtime_source_manifest_sha256'], value['N'], value['rate'], value['code_n'], value['code_k']) ==
            ('r14_input_preparation_only', V.REVISION, V.RUNTIME_MANIFEST_SHA, 2048, '1/4', 12240, 3060), 'Preparation scope differs')
    require(value['configs'] == V.CONFIG and value['graph_sha256'] == V.GRAPH and value['captures'] == V.CAPTURE, 'Preparation scientific pins differ')
    require(all(type(value[k]) is int for k in ('N', 'code_n', 'code_k', 'frame_ofdm_symbols', 'receiver_runs_started')) and
            value['frame_ofdm_symbols'] == 3 and value['receiver_runs_started'] == 0 and
            all(value[k] is False for k in ('geometry_test_passed', 'physical_input_sample_passed',
                'native_receiver_equivalence_passed', 'execution_confirmed', 'automatic_launch_authorized')),
            'Preparation falsely claims a numerical result')
    require(isinstance(value['source_commit'], str) and len(value['source_commit']) == 40 and
            all(c in '0123456789abcdef' for c in value['source_commit']) and
            type(value['tooling_committed_verified']) is bool, 'Preparation commit policy differs')
    require(len(value['sources']) >= 200, 'Incomplete source closure')
    require(value['source_inventory_sha256'] == V.inventory_sha(value['sources']), 'Source inventory changed')
    manifest_key = 'parent/' + N1024 + 'sources/runtime/manifest.json'
    require(value['sources'][manifest_key]['sha256'] == V.RUNTIME_MANIFEST_SHA, 'Runtime manifest absent from closure')
    manifest = read_json(value['sources'][manifest_key]['path'])
    require(manifest['revision'] == V.REVISION and len(manifest['files']) == 196, 'Runtime source inventory differs')
    for entry in manifest['files']:
        key = 'runtime/' + Path(entry['path']).relative_to('cache').as_posix()
        require(value['sources'][key]['sha256'] == entry['sha256'], 'Incomplete runtime source closure')
    for pilot, expected in V.CONFIG.items():
        key = 'closure/' + N2048 + 'configs/n2048-' + pilot + '.toml'
        require(value['sources'][key]['sha256'] == expected, 'Quarter config absent from closure')
    for item in value['sources'].values():
        require(V.sha(V.safe_file(item['path'])) == item['sha256'] and
                V.sha(V.safe_file(path.parent / 'source_snapshot' / item['sha256'])) == item['sha256'], 'Frozen input source changed')
    return value


def validate_owner(h, host):
    require(type(h) is int and h in V.OWNERS and host.upper() == V.OWNERS[h], 'Only the assigned host may produce this hydrophone; no role-based relabelling')


@contextlib.contextmanager
def exclusive(path):
    path = Path(path)
    require(os.name != 'nt' and path == Path('/tmp/jadejcade-r3-exclusive.lock') and path.parent.is_dir(), 'Linux numerical lock differs')
    with path.open('a+b') as stream:
        import fcntl
        fcntl.flock(stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            yield stream.fileno()
        finally:
            fcntl.flock(stream.fileno(), fcntl.LOCK_UN)


@contextlib.contextmanager
def producer_lock(path):
    if os.name != 'nt':
        with exclusive(path) as fd:
            yield fd
        return
    path = Path(path)
    require(socket.gethostname().upper() == 'DESKTOP-BIIAJA2' and
            os.path.normcase(os.path.abspath(path)) == os.path.normcase(os.path.abspath('C:/DARIA_H23/n2048-receiver.lock')),
            'Only BIIA existing N2048 exclusive-create lock is registered; Acer requires its separate byte-lock registration')
    # Existing BIIA controller uses file presence/O_EXCL, not a byte lock.
    with path.open('x', encoding='utf-8') as stream:
        identity = os.fstat(stream.fileno())
        json.dump(dict(pid=os.getpid(), scope='r14_inputs_only'), stream); stream.flush()
    try:
        yield None
    finally:
        current = path.stat()
        require((current.st_dev, current.st_ino) == (identity.st_dev, identity.st_ino) and
                read_json(path)['pid'] == os.getpid(), 'Numerical-lock identity changed; preserve it for review')
        path.unlink()  # Only our authenticated O_EXCL marker; never an Acer byte-lock file.


@contextlib.contextmanager
def acer_h3_lock(path):
    """Hold Acer's pre-existing Windows byte-lock without deleting it."""
    require(os.name == 'nt' and socket.gethostname().upper() == V.OWNERS[3],
            'Acer H3 generation must run on the registered Acer host')
    path = Path(path)
    require(path.is_file() and not path.is_symlink(),
            'Acer H3 requires its existing regular byte-lock file')
    import msvcrt
    with path.open('a+b') as stream:
        stream.seek(0, os.SEEK_END)
        require(stream.tell() >= 1, 'Acer H3 byte-lock must contain a byte')
        stream.seek(0)
        try:
            msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError as exc:
            raise ValueError('Acer H3 numerical byte-lock is already held') from exc
        try:
            yield None
        finally:
            stream.seek(0)
            msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)


def geometry_lock(path):
    """Use the registered numerical lock for the local producer host."""
    if os.name == 'nt' and socket.gethostname().upper() == V.OWNERS[3]:
        return acer_h3_lock(path)
    return producer_lock(path)


def runtime_environment(prep, depot):
    overrides = dict(DARIA_PACKAGE_ROOT=prep['package'], JULIA_DEPOT_PATH=str(depot), JULIA_PKG_OFFLINE='true',
        JULIA_PKG_PRECOMPILE_AUTO='0', JULIA_NUM_THREADS='1', OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1',
        MKL_NUM_THREADS='1', FFTW_NUM_THREADS='1', JULIA_LOAD_PATH=os.pathsep.join(('@', '@stdlib')),
        JULIA_HEAP_SIZE_HINT='1000M', MALLOC_ARENA_MAX='2')
    return dict(os.environ, **overrides), overrides


def run_process(command, env, out, lock_fd=None):
    started, peak = time.monotonic(), 0
    with (out / 'generator.stdout.log').open('x') as log, (out / 'generator.stderr.log').open('x') as err:
        inherited = dict(pass_fds=(lock_fd,)) if os.name != 'nt' and lock_fd is not None else {}
        process = subprocess.Popen(command, env=env, stdout=log, stderr=err, **inherited)
        try:
            while process.poll() is None:
                peak = max(peak, rss_bytes(process.pid))
                if peak > MAX_RSS:
                    process.terminate()
                    raise RuntimeError('Producer RSS guard reached; preserve this attempt, no automatic retry')
                time.sleep(.25)
            require(process.returncode == 0, 'Julia input preparation failed; inspect preserved logs, no automatic retry')
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    process.kill(); process.wait()
            write_json(out / 'process.json', dict(returncode=process.returncode, peak_rss_bytes=peak,
                elapsed_seconds=time.monotonic() - started, automatic_retry=False, receiver_solves=0))


def geometry(args):
    prep = check(args.preparation, args.preparation_sha256)
    out = fresh(args.output)
    julia, depot = Path(args.julia).resolve(), Path(args.depot).resolve()
    require(julia.is_file() and depot.is_dir(), 'Supply the installed offline Julia/depot')
    with geometry_lock(args.lock) as lock_fd:
        require(shutil.disk_usage(out.parent).free > RESERVE + TEMP_RESERVE, 'Disk reserve reached')
        out.mkdir()
        env, overrides = runtime_environment(prep, depot)
        command = [str(julia), '--startup-file=no', '--compiled-modules=no', '--threads=1', '--gcthreads=1',
            '--heap-size-hint=1000M', '--project=' + prep['project'], prep['geometry_checker'], prep['package'], str(out / 'geometry.toml')]
        write_json(out / 'launch.json', dict(command=command, environment_overrides=overrides, physical_input_objects_generated=0, receiver_runs_started=0))
        run_process(command, env, out, lock_fd)
        check(args.preparation, args.preparation_sha256)
        receipt = V.read_toml(out / 'geometry.toml')
        require(receipt['status'] == 'passed' and receipt['physical_input_objects_generated'] == receipt['receiver_runs_started'] == 0,
                'Geometry-only receipt differs')
        return dict(status='geometry_and_type_passed_only', geometry_sha256=V.sha(out / 'geometry.toml'),
                    preparation_sha256=args.preparation_sha256, physical_input_objects_generated=0, receiver_runs_started=0,
                    canonical_inputs_registered=False, receiver_equivalence_passed=False)


def rss_bytes(pid):
    if os.name != 'nt':
        try:
            fields = Path(f'/proc/{pid}/status').read_text().splitlines()
            return max(int(line.split()[1]) * 1024 for line in fields if line.startswith(('VmRSS:', 'VmHWM:')))
        except (FileNotFoundError, ProcessLookupError, ValueError):
            return 0
    from ctypes import wintypes
    class Counters(ctypes.Structure):
        _fields_ = [('cb', wintypes.DWORD), ('PageFaultCount', wintypes.DWORD)] + [(name, ctypes.c_size_t) for name in
                    ('PeakWorkingSetSize', 'WorkingSetSize', 'QuotaPeakPagedPoolUsage', 'QuotaPagedPoolUsage',
                     'QuotaPeakNonPagedPoolUsage', 'QuotaNonPagedPoolUsage', 'PagefileUsage', 'PeakPagefileUsage')]
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    kernel.CloseHandle.restype = wintypes.BOOL
    psapi = ctypes.WinDLL('psapi', use_last_error=True)
    psapi.GetProcessMemoryInfo.argtypes = (wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD)
    psapi.GetProcessMemoryInfo.restype = wintypes.BOOL
    handle = kernel.OpenProcess(0x0400 | 0x0010, False, pid)
    require(bool(handle), 'Cannot inspect producer RSS')
    try:
        value = Counters(); value.cb = ctypes.sizeof(value)
        require(psapi.GetProcessMemoryInfo(handle, ctypes.byref(value), value.cb), 'Cannot measure producer RSS')
        return max(value.WorkingSetSize, value.PeakWorkingSetSize)
    finally:
        kernel.CloseHandle(handle)


def generate(args):
    V.single_thread_environment()
    import numpy  # Fail before numerical work if the independent verifier is unavailable.
    host = socket.gethostname()
    validate_owner(args.hydrophone, host)
    require(args.hydrophone in (1, 2, 3), 'Unknown hydrophone assignment')
    prep_path = Path(args.preparation).resolve()
    prep = check(prep_path, args.preparation_sha256)
    require(prep['tooling_committed_verified'] is True, 'Draft preparation may run geometry only, never produce physical inputs')
    out = fresh(args.output)
    julia, depot = Path(args.julia).resolve(), Path(args.depot).resolve()
    require(julia.is_file() and depot.is_dir(), 'Supply the installed offline Julia 1.12.6 and depot')
    indices = V.selection(args.mode)
    lock_context = acer_h3_lock(args.lock) if args.hydrophone == 3 else producer_lock(args.lock)
    with lock_context as lock_fd:
        if args.mode == 'full':
            require(args.sample_output and args.sample_verification_sha256, 'Full generation requires an independently verified sample')
            sample = Path(args.sample_output)
            require(V.sha(sample / 'verification.json') == args.sample_verification_sha256, 'Sample verification pin differs')
            saved = read_json(sample / 'verification.json')
            tested = V.verify(sample, saved['completion_sha256'], saved['provenance_sha256'])
            require(tested == saved and tested['mode'] == 'sample' and tested['cases'] == 24 and tested['hydrophone'] == args.hydrophone and
                    tested['preparation_sha256'] == args.preparation_sha256 and tested['producer_hostname'] == host, 'Sample is not for this exact prepared producer')
            full_budget = (saved['object_bytes'] * 9024 + 23) // 24 + 64 * 1024**2
        else:
            full_budget = 64 * 1024**2
        require(shutil.disk_usage(out.parent).free > RESERVE + TEMP_RESERVE + full_budget, 'Insufficient measured input/storage budget')
        out.mkdir()
        for directory in ('objects', 'cases', 'source_snapshot'):
            (out / directory).mkdir()
        shutil.copyfile(prep_path, out / 'preparation.json')
        for item in prep['sources'].values():
            target = out / 'source_snapshot' / item['sha256']
            if not target.exists():
                shutil.copyfile(item['path'], target)
        require(all(V.sha(Path(prep['package']) / 'inputs/data' / f'red_{c}.mat') == digest for c, digest in enumerate(V.CAPTURE, 1)), 'Capture changed before generation')
        provenance = dict(schema_version=1, campaign_id='DARIA-IRIS-R14-N2048-20261217-001',
            classification='new receiver-independent quarter-rate inputs; no archived-equivalence claim',
            mode=args.mode, producer_hostname=host, source_commit=prep['source_commit'], producer_commit=prep['source_commit'], runtime_revision=V.REVISION,
            runtime_source_manifest_sha256=V.RUNTIME_MANIFEST_SHA, N=2048, rate='1/4', hydrophone=args.hydrophone,
            case_indices=indices, sources=prep['sources'], configs=V.CONFIG, captures=V.CAPTURE, graph_sha256=V.GRAPH,
            receiver_solves=0, offline=True, preparation_sha256=args.preparation_sha256,
            source_inventory_sha256=prep['source_inventory_sha256'],
            exporter_sha256=V.sha(prep['exporter']), numerical_lock=str(Path(args.lock).resolve()),
            sample_verification_sha256=args.sample_verification_sha256 if args.mode == 'full' else None,
            execution=dict(julia=str(julia), julia_sha256=V.sha(julia), depot=str(depot), project=prep['project'],
                           threads=1, julia_threads=1, blas_threads=1, fftw_threads=1, gc_threads=1, compiled_modules=False, max_rss_bytes=MAX_RSS,
                           reserve_bytes=RESERVE, temporary_reserve_bytes=TEMP_RESERVE, input_budget_bytes=full_budget))
        write_json(out / 'provenance.json', provenance)
        provenance_sha = V.sha(out / 'provenance.json')
        env, overrides = runtime_environment(prep, depot)
        env['DARIA_IRIS_NUMERICAL_LOCK'] = overrides['DARIA_IRIS_NUMERICAL_LOCK'] = str(Path(args.lock).resolve())
        command = [str(julia), '--startup-file=no', '--compiled-modules=no', '--threads=1', '--gcthreads=1',
            '--heap-size-hint=1000M', '--project=' + prep['project'], prep['exporter'], prep['package'], str(out),
            str(args.hydrophone), '1:9024' if args.mode == 'full' else ','.join(map(str, indices)), provenance_sha]
        write_json(out / 'launch.json', dict(command=command, environment_overrides=overrides, receiver_solves=0, source_commit=prep['source_commit']))
        run_process(command, env, out, lock_fd)
        check(prep_path, args.preparation_sha256)
        completion_sha = V.sha(out / 'completion.toml')
        verified = V.verify(out, completion_sha, provenance_sha)
        write_json(out / 'verification.json', verified)
        write_json(out / 'pins.json', dict(completion_sha256=completion_sha, provenance_sha256=provenance_sha,
            reference_sha256=V.sha(out / 'reference.toml'), verification_sha256=V.sha(out / 'verification.json'),
            preparation_sha256=args.preparation_sha256))
        return verified


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    p = sub.add_parser('prepare')
    p.add_argument('--source-root', type=Path, required=True); p.add_argument('--package', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--allow-unpublished-preparation', action='store_true', help='Geometry-only draft; physical generation stays forbidden')
    p = sub.add_parser('check')
    p.add_argument('--preparation', type=Path, required=True); p.add_argument('--preparation-sha256', required=True)
    p = sub.add_parser('generate')
    p.add_argument('--preparation', type=Path, required=True); p.add_argument('--preparation-sha256', required=True)
    p.add_argument('--output', type=Path, required=True); p.add_argument('--hydrophone', type=int, choices=(1, 2, 3), required=True)
    p.add_argument('--mode', choices=('sample', 'full'), required=True)
    p.add_argument('--julia', type=Path, required=True); p.add_argument('--depot', type=Path, required=True)
    p.add_argument('--lock', type=Path, required=True)
    p.add_argument('--sample-output', type=Path); p.add_argument('--sample-verification-sha256')
    p = sub.add_parser('geometry')
    p.add_argument('--preparation', type=Path, required=True); p.add_argument('--preparation-sha256', required=True)
    p.add_argument('--output', type=Path, required=True); p.add_argument('--julia', type=Path, required=True)
    p.add_argument('--depot', type=Path, required=True); p.add_argument('--lock', type=Path, required=True)
    p = sub.add_parser('verify')
    p.add_argument('--output', type=Path, required=True); p.add_argument('--completion-sha256', required=True)
    p.add_argument('--provenance-sha256', required=True)
    args = parser.parse_args()
    if args.action == 'prepare':
        result = prepare(args.source_root, args.package, args.output, args.allow_unpublished_preparation)
    elif args.action == 'check':
        value = check(args.preparation, args.preparation_sha256)
        result = dict(status='source_closure_passed_only', source_files=len(value['sources']), receiver_runs_started=0,
                      geometry_test_passed=False, physical_input_sample_passed=False, execution_confirmed=False)
    elif args.action == 'generate':
        result = generate(args)
    elif args.action == 'geometry':
        result = geometry(args)
    else:
        result = V.verify(args.output, args.completion_sha256, args.provenance_sha256)
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
