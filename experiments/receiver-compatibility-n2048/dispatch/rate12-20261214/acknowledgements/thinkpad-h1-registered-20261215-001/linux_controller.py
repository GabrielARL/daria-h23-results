#!/usr/bin/env python3.11
"""Bounded offline Linux/H1 orchestration for the unchanged N2048 DARIA worker.

Each action is explicit. Preflight never starts production; DARIA completion
never starts IRIS. Completed preflight cases remain in the production output.
"""
import argparse
import contextlib
import csv
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import time
import tomllib

LOCK = Path('/tmp/jadejcade-r3-exclusive.lock')
RESERVE = 10 * 1024**3
POPULATION = 9024
THREADS = ('JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'OMP_NUM_THREADS', 'FFTW_NUM_THREADS', 'MKL_NUM_THREADS')
PILOTS = ('p025', 'p05', 'p15')
PAYLOAD = dict(zip(PILOTS, (5804, 5492, 4268)))
_AUTHENTICATED_CASES = {}


def file_signature(path):
    value = Path(path).stat()
    return value.st_dev, value.st_ino, value.st_size, value.st_mtime_ns, value.st_ctime_ns


class IntegrityError(RuntimeError):
    pass


class BusyLock(RuntimeError):
    pass


def require(condition, reason):
    if not condition:
        raise IntegrityError(reason)


def utc():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text())


def read_toml(path):
    return tomllib.loads(Path(path).read_text())


def write_json(path, value, exclusive=False):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    data = json.dumps(value, indent=2, sort_keys=True) + '\n'
    if exclusive:
        with path.open('x') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
    else:
        temporary = path.with_name(path.name + '.tmp')
        with temporary.open('x') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)


def population():
    return [f'{p}-snr{s:02d}-red{c}-h1-f{f:02d}' for p in PILOTS
            for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def load_config(path, expected):
    path = Path(path).resolve()
    require(sha(path) == expected, 'Externally pinned controller configuration differs')
    config = read_json(path)
    require((config['N'], config['rate'], config['hydrophone'], config['receiver']) == (2048, '1/2', 1, 'daria'), 'Foreign campaign')
    require(config['numerical_lock'] == str(LOCK), 'Explicit numerical lock differs')
    require(config['minimum_free_disk_bytes'] == RESERVE and config['threads'] == 1, 'Reserve/thread policy differs')
    require(config['preflight_indices'] == [1, 2], 'Registered preflight selection differs')
    require(config['start_iris_automatically'] is False, 'IRIS is queued, not automatically authorized')
    require(config['newly_registered_inputs'] is True and config['historical_reference_equivalence_claimed'] is False, 'Prospective lineage differs')
    require(type(config['chunk_cases']) is int and 1 <= config['chunk_cases'] <= 47, 'Unbounded chunk')
    require(config['case_reserve_bytes'] >= 512 * 1024**2, 'Temporary-state reserve too small')
    require(0 < config['max_worker_rss_bytes'] <= 3200 * 1024**2, 'Worker RSS cap exceeds host budget')
    require(Path(config['wrapper_path']).resolve().parent == path.parent, 'Wrapper must belong to this isolated attempt')
    config['_config_path'] = str(path)
    config['_config_sha256'] = expected
    return config


def environment(config, lock_fd):
    env = dict(os.environ)
    env.update(config['environment'])
    require(env.get('DARIA_IRIS_NUMERICAL_LOCK') == str(LOCK), 'Actual worker environment has a different numerical lock')
    for name in THREADS:
        require(env.get(name) == '1', f'Actual worker thread environment differs: {name}')
    require(env.get('JULIA_PKG_OFFLINE') == 'true' and env.get('JULIA_PKG_PRECOMPILE_AUTO') == '0', 'Offline environment differs')
    env['DARIA_NUMERICAL_LOCK_FD'] = str(lock_fd)
    env['DARIA_CONTROLLER_PID'] = str(os.getpid())
    return env


def verify_prerequisites(config):
    evidence = {}
    for name in ('daria', 'geometry_iris'):
        meta = config['prerequisite_receipts'][name]
        require(sha(meta['path']) == meta['sha256'], f'Synthetic prerequisite hash differs: {name}')
        value = read_toml(meta['path'])
        require(value['status'] == 'passed' and value['N'] == 2048 and value['rate'] == '1/2', f'Synthetic prerequisite did not pass: {name}')
        evidence[name] = value
    checks = evidence['daria']['checks']
    require(len(checks) == 3 and {r['pilot'] for r in checks} == set(PILOTS), 'DARIA does not cover all pilot configurations')
    require(all(r['native_owned_full_state_exact'] and r['input_unchanged'] and r['lossless_readback_exact'] and r['iterations'] == 50 for r in checks), 'DARIA synthetic full-state gate differs')
    geom = evidence['geometry_iris']
    require(len(geom['runtime_geometries']) == 3 and {r['pilot'] for r in geom['runtime_geometries']} == set(PILOTS), 'Pilot geometry coverage differs')
    require(all((r['code_n'], r['code_k'], r['symbols'], r['payload_bits']) == (12240, 6120, 3, PAYLOAD[r['pilot']]) for r in geom['runtime_geometries']), 'Synthetic geometry differs')
    checks = geom['synthetic_equivalence_checks']
    require(len(checks) == 6 and all(r['native_raw_exact'] and r['bp_scratch_exact'] and r['decisions_exact'] and r['input_unchanged'] for r in checks), 'IRIS synthetic equivalence gate differs')
    source = Path(config['source_root']) / 'experiments/receiver-compatibility-n2048'
    require(evidence['daria']['test_sha256'] == sha(source / 'test_daria.jl') and evidence['daria']['adapter_sha256'] == sha(source / 'daria_adapter.jl'), 'DARIA prerequisite source differs')
    require(geom['test_sha256'] == sha(source / 'test_geometry_and_iris.jl') and geom['fixture_sha256'] == sha(source / 'fixtures.jl') and geom['synthetic_fixture_sha256'] == sha(source / 'synthetic_fixture.jl') and geom['native_sources_unchanged'] is True, 'Geometry prerequisite source differs')
    return evidence


def check_inputs(config):
    root = Path(config['input_root'])
    pins = config['input_pins']
    for key, filename in [('completion', 'completion.toml'), ('provenance', 'provenance.json'), ('reference', 'reference.toml'), ('verification', 'verification.json')]:
        require(sha(root / filename) == pins[key + '_sha256'], f'Input registration differs: {filename}')
    done = read_toml(root / 'completion.toml')
    reference = read_toml(root / 'reference.toml')
    verified = read_json(root / 'verification.json')
    meta = done['metadata']
    require(done['status'] == 'complete' and done['production_receiver_solves'] == 0, 'Inputs incomplete or receiver-derived')
    require((meta['N'], meta['rate'], meta['hydrophone'], meta['code_n'], meta['code_k'], meta['frame_ofdm_symbols']) == (2048, '1/2', 1, 12240, 6120, 3), 'Input geometry differs')
    require(meta['population_complete'] is True and meta['case_indices'] == list(range(1, POPULATION + 1)) and meta['case_ids'] == population(), 'Input population differs')
    require(set(done['cases']) == set(reference['cases']) == set(population()) and reference['metadata'] == meta, 'Input/reference inventory differs')
    require(meta['provenance_sha256'] == pins['provenance_sha256'] and done['reference_sha256'] == pins['reference_sha256'], 'Input provenance binding differs')
    require(verified['status'] == 'passed' and verified['cases'] == POPULATION and verified['population_complete'] is True and (verified['N'], verified['rate'], verified['hydrophone']) == (2048, '1/2', 1), 'Independent full input verification missing')
    require(verified['receiver_solves'] == 0 and verified['completion_sha256'] == pins['completion_sha256'] and verified['provenance_sha256'] == pins['provenance_sha256'] and verified['reference_sha256'] == pins['reference_sha256'], 'Input verification binding differs')
    return verified


def source_files(config):
    closure = Path(config['source_closure_path'])
    require(sha(closure) == config['source_closure_sha256'], 'Receiver source closure differs')
    data = read_json(closure)
    require(data['source_commit'] == config['source_commit'] and re.fullmatch('[a-f0-9]{40}', config['source_commit']), 'Scientific source commit differs')
    require(subprocess.check_output(['git', '-C', config['source_root'], 'rev-parse', 'HEAD'], text=True).strip() == config['source_commit'], 'Frozen source checkout advanced')
    require(not subprocess.check_output(['git', '-C', config['source_root'], 'status', '--porcelain', '--untracked-files=no'], text=True).strip(), 'Frozen tracked sources changed')
    files = {r['path']: r['sha256'] for r in data['files']}
    require(len(files) == len(data['files']) and len(files) >= 100, 'Incomplete or duplicate scientific source closure')
    for path, digest in files.items():
        require(sha(path) == digest, f'Receiver source changed: {path}')
    worker = str(Path(config['source_root']) / 'experiments/receiver-compatibility-n2048/receiver_worker.jl')
    require(worker in files and files[worker] == config['worker_sha256'], 'Published worker source is not in closure')
    for key in ('wrapper_path', 'controller_path', 'controller_test_path'):
        require(sha(config[key]) == config[key.replace('_path', '_sha256')], f'Linux orchestration source differs: {key}')
        files[config[key]] = config[key.replace('_path', '_sha256')]
    files[str(closure)] = config['source_closure_sha256']
    files[config['_config_path']] = config['_config_sha256']
    for meta in config['prerequisite_receipts'].values():
        files[meta['path']] = meta['sha256']
    for key, filename in [('completion', 'completion.toml'), ('provenance', 'provenance.json'), ('reference', 'reference.toml'), ('verification', 'verification.json')]:
        files[str(Path(config['input_root']) / filename)] = config['input_pins'][key + '_sha256']
    return files


def check(config):
    verify_prerequisites(config)
    check_inputs(config)
    files = source_files(config)
    environment(config, -1)
    require(Path(config['julia_bin']).is_file() and sha(config['julia_bin']) == config['julia_sha256'], 'Julia executable pin differs')
    return files


def register(config):
    files = check(config)
    control = Path(config['control_root'])
    output = Path(config['output_root'])
    require(not (control / 'run.toml').exists() and not output.exists(), 'Use a fresh registration and receiver output')
    control.mkdir(parents=True, exist_ok=True)
    snapshots = control / 'source_snapshot'
    snapshots.mkdir()
    for path, digest in files.items():
        dest = snapshots / digest
        if not dest.exists():
            shutil.copyfile(path, dest)
        require(sha(dest) == digest, 'Copied source snapshot differs')
    run = dict(schema_version=1, N=2048, rate='1/2', hydrophone=1, receiver='daria', source_commit=config['source_commit'],
               worker_path=str(Path(config['source_root']) / 'experiments/receiver-compatibility-n2048/receiver_worker.jl'),
               worker_sha256=config['worker_sha256'], input_root=config['input_root'],
               reserve_bytes=RESERVE, case_reserve_bytes=config['case_reserve_bytes'],
               population_cases=POPULATION, threads=1, numerical_lock=str(LOCK),
               input_completion_sha256=config['input_pins']['completion_sha256'],
               input_provenance_sha256=config['input_pins']['provenance_sha256'],
               input_reference_sha256=config['input_pins']['reference_sha256'],
               newly_registered_inputs=True, historical_reference_equivalence_claimed=False,
               classification='Replication of published N2048 s2-log receiver; Linux/H1 input admission and disk/lock orchestration only',
               created_utc=utc(), config_sha256=config['_config_sha256'], iris_queued_only=True)
    lines = [key + ' = ' + json.dumps(value) for key, value in run.items()]
    for path, digest in sorted(files.items()):
        lines += ['', '[[files]]', 'path = ' + json.dumps(path), 'sha256 = ' + json.dumps(digest)]
    with (control / 'run.toml').open('x') as stream:
        stream.write('\n'.join(lines) + '\n')
    write_json(control / 'registration.json', dict(status='registered', run_sha256=sha(control / 'run.toml'), config_sha256=config['_config_sha256'],
               files=len(files), scientific_source_commit=config['source_commit'], numerical_lock=str(LOCK),
               campaign_launched=False, production_preflight_passed=False, created_utc=utc()), True)
    return read_json(control / 'registration.json')


def registration(config):
    control = Path(config['control_root'])
    run_path = control / 'run.toml'
    rec = read_json(control / 'registration.json')
    require(rec['run_sha256'] == sha(run_path) and rec['config_sha256'] == config['_config_sha256'], 'Run/config registration differs')
    run = read_toml(run_path)
    for item in run['files']:
        require(sha(item['path']) == item['sha256'] and sha(control / 'source_snapshot' / item['sha256']) == item['sha256'], 'Registered source or snapshot changed')
    require(run['numerical_lock'] == str(LOCK) and run['source_commit'] == config['source_commit'], 'Run identity differs')
    return run_path, rec['run_sha256'], run


def publication_gate(config, run_sha):
    proof = read_json(Path(config['control_root']) / 'source-publication.json')
    require(proof['status'] == 'pushed' and proof['remote_verified'] is True and re.fullmatch('[a-f0-9]{40}', proof['commit']), 'Source registration has not been pushed')
    require(proof['run_sha256'] == run_sha and proof['config_sha256'] == config['_config_sha256'], 'Published run/config binding differs')
    repo = config['publication_checkout']
    git_env = dict(os.environ, GIT_NO_LAZY_FETCH='1')
    subprocess.run(['git', '-C', repo, 'merge-base', '--is-ancestor', proof['commit'], 'refs/remotes/origin/main'], check=True, env=git_env)
    for key, expected in [('run', run_sha), ('config', config['_config_sha256']), ('wrapper', config['wrapper_sha256']), ('controller', config['controller_sha256'])]:
        data = subprocess.check_output(['git', '-C', repo, 'show', proof['commit'] + ':' + proof[key + '_git_path']], env=git_env)
        require(hashlib.sha256(data).hexdigest() == expected, f'Published {key} bytes differ')


@contextlib.contextmanager
def exclusive(path):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('a+') as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise BusyLock(f'Lock is already owned: {path}') from error
        try:
            yield stream.fileno()
        finally:
            fcntl.flock(stream, fcntl.LOCK_UN)


def lock_evidence(fd):
    a, b = os.stat(LOCK), os.fstat(fd)
    require((a.st_dev, a.st_ino) == (b.st_dev, b.st_ino), 'Numerical lock descriptor differs')
    owned = False
    for line in Path('/proc/locks').read_text().splitlines():
        fields = line.split()
        if len(fields) >= 6 and fields[1] == 'FLOCK' and fields[3] == 'WRITE' and fields[4] == str(os.getpid()) and fields[5].split(':')[-1] == str(a.st_ino):
            owned = True
    require(owned, 'Controller does not own the numerical lock')
    return dict(path=str(LOCK), device=a.st_dev, inode=a.st_ino, controller_pid=os.getpid(), inherited_descriptor=fd)


def descendants(pid):
    found = {pid}
    pending = [pid]
    while pending:
        current = pending.pop()
        try:
            children = [int(p) for p in Path(f'/proc/{current}/task/{current}/children').read_text().split()]
        except FileNotFoundError:
            continue
        for child in children:
            if child not in found:
                pending.append(child)
                found.add(child)
    return found


def resident_bytes(pid):
    try:
        fields = dict(line.split(':', 1) for line in Path(f'/proc/{pid}/status').read_text().splitlines() if ':' in line)
        return max(int(fields[k].split()[0]) * 1024 for k in ('VmRSS', 'VmHWM') if k in fields)
    except (FileNotFoundError, ProcessLookupError, ValueError):
        return 0


def run_worker(config, run_path, run_sha, indices, mode, label, lock_fd):
    control = Path(config['control_root'])
    logs = control / 'logs'
    logs.mkdir(exist_ok=True)
    require(not (logs / (label + '.process.json')).exists(), 'Preserved worker attempt cannot automatically be retried')
    registration(config)
    proof = lock_evidence(lock_fd)
    env = environment(config, lock_fd)
    output = str(Path(config['output_root']) / 'daria')
    command = ['/usr/bin/time', '-v', '-o', str(logs / (label + '.rss.txt')), config['julia_bin'], '--startup-file=no',
               '--threads=1', '--gcthreads=1', '--project=' + config['project'], config['wrapper_path'],
               str(run_path), run_sha, 'daria', output, ','.join(map(str, indices)), mode]
    write_json(logs / (label + '.launch.json'), dict(command=command, mode=mode, indices=indices, run_sha256=run_sha,
               lock=proof, actual_numerical_lock=env['DARIA_IRIS_NUMERICAL_LOCK'], created_utc=utc()), True)
    started = time.monotonic()
    peak = 0
    with (logs / (label + '.stdout.log')).open('x') as stdout, (logs / (label + '.stderr.log')).open('x') as stderr:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                                   env=env, pass_fds=(lock_fd,))
        write_json(control / 'status.json', dict(status='preflight' if mode == 'preflight' else 'production',
                   worker_supervisor_pid=process.pid, mode=mode, indices=indices, lock=proof, started_utc=utc()))
        stopped_for_rss = False
        while process.poll() is None:
            family = descendants(process.pid)
            peak = max([peak] + [resident_bytes(pid) for pid in family])
            if peak > config['max_worker_rss_bytes']:
                for pid in family - {process.pid}:
                    try:
                        os.kill(pid, 15)
                    except ProcessLookupError:
                        pass
                stopped_for_rss = True
            time.sleep(.5)
        result = process.wait()
    rss = (logs / (label + '.rss.txt')).read_text()
    match = re.search(r'Maximum resident set size \(kbytes\):\s*(\d+)', rss)
    require(match is not None, 'GNU time did not retain measured peak RSS')
    peak = max(peak, int(match.group(1)) * 1024)
    record = dict(returncode=result, peak_rss_bytes=peak, elapsed_seconds=time.monotonic() - started,
                  rss_limit_stop=stopped_for_rss, run_sha256=run_sha, lock=proof, completed_utc=utc())
    write_json(logs / (label + '.process.json'), record, True)
    require(result == 0 and not stopped_for_rss, 'Worker failed; preserved evidence requires review; no automatic retry')
    return record


def completed(config, run_sha, fresh_state_hashes=False):
    output = Path(config['output_root']) / 'daria'
    names = population()
    reference = read_toml(Path(config['input_root']) / 'reference.toml')['cases']
    rows = {}
    for marker_path in sorted((output / 'completion').glob('*.toml')):
        cache_key = (str(output.resolve()), run_sha, marker_path.stem)
        cached = _AUTHENTICATED_CASES.get(cache_key)
        if cached and not fresh_state_hashes:
            paths = [marker_path, output / 'cases' / marker_path.name, Path(cached['state_path'])]
            if [file_signature(p) for p in paths] == cached['signatures']:
                rows[cached['record']['case_index']] = cached['record']
                continue
        marker = read_toml(marker_path)
        case = marker_path.stem
        receipt_path = output / 'cases' / marker_path.name
        rec = read_toml(receipt_path)
        index = rec['case_index']
        require(type(index) is int and 1 <= index <= POPULATION and names[index - 1] == case and index not in rows, 'Completed case identity differs')
        require(marker['case_id'] == rec['case_id'] == case and marker['case_index'] == index, 'Marker case identity differs')
        require(marker['run_sha256'] == rec['run_sha256'] == run_sha and rec['source_commit'] == config['source_commit'], 'Completed run/source binding differs')
        require(sha(receipt_path) == marker['receipt_sha256'], 'Completed receipt changed')
        state = (output / rec['state_path']).resolve()
        require(state.parent == (output / 'states').resolve(), 'State path escaped output')
        require(sha(state) == marker['state_sha256'] == rec['state_sha256'] and state.stat().st_size == rec['state_bytes'], 'Completed saved-state hash differs')
        require(rec['status'] == 'complete' and rec['N'] == 2048 and rec['rate'] == '1/2' and rec['receiver'] == 'daria', 'Completed geometry differs')
        require(rec['state_persisted_before_payload_scoring'] is True and rec['lossless_readback'] is True and rec['iterations_run'] == 50, 'Full-state/schedule proof differs')
        identity = rec['input_identity']
        require(all(identity.get(k) == v for k, v in reference[case].items()), 'Physical input identity differs')
        require(identity['hydrophone'] == 1 and identity['completion_sha256'] == config['input_pins']['completion_sha256'] and identity['reference_sha256'] == config['input_pins']['reference_sha256'], 'External input binding differs')
        require(identity.get('prospective_new_inputs') is True and identity.get('historical_reference_equivalence_claimed') is False, 'Prospective case lineage differs')
        p = identity['pilot_id']
        require(rec['payload_bits'] == PAYLOAD[p] and type(rec['payload_errors']) is int and 0 <= rec['payload_errors'] <= PAYLOAD[p], 'Scoring denominator differs')
        require(rec['false_accept'] == (rec['strict_accepted'] and rec['payload_errors'] > 0), 'False acceptance differs')
        rows[index] = rec
        _AUTHENTICATED_CASES[cache_key] = dict(record=rec, state_path=str(state), signatures=[file_signature(p) for p in (marker_path, receipt_path, state)])
    require({p.stem for p in (output / 'cases').glob('*.toml')} == {r['case_id'] for r in rows.values()}, 'Unmarked receipt requires review')
    require({p.name[:-7] for p in (output / 'states').glob('*.jls.xz')} == {r['case_id'] for r in rows.values()}, 'Unmarked state requires review')
    require({p.stem for p in (output / 'attempts').glob('*.toml')} == {r['case_id'] for r in rows.values()}, 'Incomplete attempted case requires review')
    require(not list(output.glob('failure-*.toml')), 'Retained worker failure requires review')
    return rows


def summarize(config, run_sha, rows=None):
    rows = completed(config, run_sha) if rows is None else rows
    groups = {}
    for row in rows.values():
        x = row['input_identity']
        key = (x['pilot_id'], x['capture'], x['snr_db'])
        group = groups.setdefault(key, dict(cases=0, payload_errors=0, payload_bits=0, strict_successes=0, false_accepts=0))
        for k, v in [('cases', 1), ('payload_errors', row['payload_errors']), ('payload_bits', row['payload_bits']), ('strict_successes', row['strict_accepted']), ('false_accepts', row['false_accept'])]:
            group[k] += v
    output = Path(config['output_root'])
    output.mkdir(exist_ok=True)
    temporary = output / 'results.csv.tmp'
    with temporary.open('x', newline='') as stream:
        writer = csv.writer(stream)
        writer.writerow(['pilot', 'capture', 'snr_db', 'completed_cases', 'payload_errors', 'payload_bits', 'ber', 'complete_cell'])
        for key, value in sorted(groups.items()):
            writer.writerow([*key, value['cases'], value['payload_errors'], value['payload_bits'], value['payload_errors'] / value['payload_bits'], value['cases'] == 47])
    os.replace(temporary, output / 'results.csv')
    value = dict(status='complete' if len(rows) == POPULATION else 'partial', N=2048, rate='1/2', hydrophone=1,
                 receiver='DARIA s2-log', completed_cases=len(rows), population_total_cases=POPULATION,
                 pending_cases=POPULATION - len(rows), payload_errors=sum(r['payload_errors'] for r in rows.values()),
                 payload_bits=sum(r['payload_bits'] for r in rows.values()), all_completed_decodes_in_denominator=True,
                 newly_registered_inputs=True, historical_reference_equivalence_claimed=False,
                 run_sha256=run_sha, source_commit=config['source_commit'], updated_utc=utc(), iris_queued_only=True)
    write_json(output / 'summary.json', value)
    return value


def preflight(config, fd):
    control = Path(config['control_root'])
    require(not (control / 'preflight-passed.json').exists(), 'Preflight already finished; never rerun completed cases')
    run_path, run_sha, run = registration(config)
    publication_gate(config, run_sha)
    require(not completed(config, run_sha), 'Preflight output is not fresh')
    require(shutil.disk_usage(Path(config['output_root']).parent).free > RESERVE + config['case_reserve_bytes'] + 2 * 512 * 1024**2, 'Insufficient preflight disk reserve')
    measured = run_worker(config, run_path, run_sha, config['preflight_indices'], 'preflight', 'preflight-001', fd)
    rows = completed(config, run_sha)
    require(set(rows) == {1, 2} and all(r['native_optimized_exact'] is True for r in rows.values()), 'Two full native/optimized preflight states required')
    per_case = 2 * max(r['state_bytes'] for r in rows.values()) + 1024**2
    proof = dict(status='passed', run_sha256=run_sha, config_sha256=config['_config_sha256'], cases=2,
                 case_indices=[1, 2], native_optimized_full_state_exact=True, lossless_readback_before_scoring=True,
                 peak_rss_bytes=measured['peak_rss_bytes'], measured_state_bytes=[rows[i]['state_bytes'] for i in (1, 2)],
                 production_per_case_budget_bytes=per_case, reserve_bytes=RESERVE,
                 temporary_state_reserve_bytes=config['case_reserve_bytes'],
                 estimated_remaining_state_budget_bytes=(POPULATION - 2) * per_case,
                 iris_queued_only=True, passed_utc=utc())
    summarize(config, run_sha, rows)
    write_json(control / 'preflight-passed.json', proof, True)
    write_json(control / 'status.json', dict(status='preflight_passed_production_not_started', completed_cases=2, updated_utc=utc()))
    return proof


def campaign(config, fd, resume=False):
    control = Path(config['control_root'])
    run_path, run_sha, run = registration(config)
    publication_gate(config, run_sha)
    pre = read_json(control / 'preflight-passed.json')
    require(pre['status'] == 'passed' and pre['run_sha256'] == run_sha and pre['case_indices'] == [1, 2], 'Measured preflight is not bound to this run')
    require(not (control / 'failure.json').exists(), 'Preserved controller failure requires explicit reviewed continuation')
    production = control / 'production-launch.json'
    rows = completed(config, run_sha)
    if resume:
        require(production.is_file() and read_json(production)['run_sha256'] == run_sha, 'No original production registration')
        previous = read_json(control / 'status.json')
        require(previous['status'] in ('storage_hold', 'paused') and set(rows) == set(range(1, len(rows) + 1)), 'Only a clean operator pause/storage hold can be explicitly continued')
        launch_path = control / f'continuation-after-{len(rows):04d}.json'
    else:
        require(not production.exists(), 'Production was already attempted; use explicit resume only for a clean storage/operator hold')
        require(set(rows) == {1, 2}, 'Fresh production must preserve exactly its two preflight cases')
        launch_path = production
    write_json(launch_path, dict(run_sha256=run_sha, config_sha256=config['_config_sha256'],
               preflight_sha256=sha(control / 'preflight-passed.json'), preserved_preflight_cases=2,
               lock=lock_evidence(fd), created_utc=utc()), True)
    budget = pre['production_per_case_budget_bytes']
    while len(rows) < POPULATION:
        if (control / 'STOP').exists() or (Path(config['output_root']) / 'STOP').exists():
            write_json(control / 'status.json', dict(status='paused', completed_cases=len(rows), next_case=len(rows) + 1, updated_utc=utc()))
            return summarize(config, run_sha, rows)
        available = shutil.disk_usage(config['output_root']).free - RESERVE - config['case_reserve_bytes']
        capacity = available // budget
        if capacity < 1:
            summary = summarize(config, run_sha, rows)
            write_json(control / 'status.json', dict(status='storage_hold', completed_cases=len(rows), pending_cases=POPULATION - len(rows),
                       free_disk_bytes=shutil.disk_usage(config['output_root']).free, per_case_budget_bytes=budget, updated_utc=utc()))
            return summary
        missing = [i for i in range(1, POPULATION + 1) if i not in rows]
        indices = missing[:min(config['chunk_cases'], capacity)]
        label = f'production-{indices[0]:04d}-{indices[-1]:04d}'
        run_worker(config, run_path, run_sha, indices, 'campaign', label, fd)
        rows = completed(config, run_sha)
        summarize(config, run_sha, rows)
        # A larger retained state tightens, never relaxes, the remaining budget.
        budget = max(budget, 2 * max(r['state_bytes'] for r in rows.values()) + 1024**2)
    # Always reread every actual retained-state byte for terminal authentication.
    rows = completed(config, run_sha, fresh_state_hashes=True)
    summary = summarize(config, run_sha, rows)
    write_json(control / 'terminal.json', dict(state='complete', completed_cases=POPULATION, pending_cases=0,
               run_sha256=run_sha, summary_sha256=sha(Path(config['output_root']) / 'summary.json'),
               all_state_hashes_checked=True, all_receipts_and_markers_checked=True,
               iris_queued_not_launched=True, completed_utc=utc()), True)
    write_json(control / 'status.json', dict(status='complete', completed_cases=POPULATION, pending_cases=0, updated_utc=utc()))
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check', 'register', 'preflight', 'campaign', 'resume'))
    parser.add_argument('--config', type=Path, required=True)
    parser.add_argument('--config-sha256', required=True)
    args = parser.parse_args()
    config = load_config(args.config, args.config_sha256)
    if args.action == 'check':
        print(json.dumps(dict(status='passed', files=len(check(config)), numerical_execution=False), sort_keys=True))
        return
    if args.action == 'register':
        print(json.dumps(register(config), sort_keys=True))
        return
    control = Path(config['control_root'])
    try:
        with exclusive(control / 'controller.lock'), exclusive(LOCK) as fd:
            try:
                result = preflight(config, fd) if args.action == 'preflight' else campaign(config, fd, resume=args.action == 'resume')
                print(json.dumps(result, indent=2, sort_keys=True))
            except BaseException as error:
                if not (control / 'failure.json').exists():
                    write_json(control / 'failure.json', dict(status='failed', error=str(error), automatic_retry=False, failed_utc=utc()), True)
                raise
    except BusyLock as error:
        print(json.dumps(dict(status='waiting_exclusive_lock', reason=str(error), receiver_started=False)))
        raise SystemExit(75)


if __name__ == '__main__':
    main()
