#!/usr/bin/env python3.11
"""RUN-01 serial H2 continuation; immutable source/input registration, no retries."""
import argparse
from contextlib import contextmanager
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import time
import tomllib

ROOT = Path(__file__).resolve().parent
LOCK = Path('/tmp/jadejcade-r3-exclusive.lock')
RESERVE = 10 * 1024**3
SPECS = {'daria': (8988, 9024, 8987), 'iris': (8273, 9024, 8272)}
THREADS = ('JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'FFTW_NUM_THREADS', 'OMP_NUM_THREADS', 'MKL_NUM_THREADS')


def need(ok, message):
    if not ok:
        raise ValueError(message)


def utc():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def sha(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), 'Missing or unsafe file: ' + str(path))
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text())


def read_toml(path):
    with Path(path).open('rb') as stream:
        return tomllib.load(stream)


def save(path, value, replace=False):
    path = Path(path)
    need(replace or not path.exists(), 'Existing evidence cannot be overwritten: ' + str(path))
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.tmp')
    with temporary.open('x') as stream:
        json.dump(value, stream, indent=2, sort_keys=True, allow_nan=False)
        stream.write('\n')
        stream.flush()
        os.fsync(stream.fileno())
    if replace:
        os.replace(temporary, path)
    else:
        os.link(temporary, path)
        temporary.unlink()


def case_id(index):
    need(type(index) is int and 8273 <= index <= 9024, 'Index outside final H2 block')
    offset = index - 8273
    return f'p15-snr{2 * (offset // 47):02d}-red4-h2-f{1 + offset % 47:02d}'


def interval(receiver):
    first, last, _ = SPECS[receiver]
    return list(range(first, last + 1))


def scalar(value):
    if isinstance(value, bool):
        return str(value).lower()
    if isinstance(value, (str, int, float)):
        return json.dumps(value, allow_nan=False)
    raise ValueError('Unsupported registered TOML value')


def run_bytes(fields, files):
    text = ''.join(f'{key} = {scalar(value)}\n' for key, value in sorted(fields.items()))
    for path, digest in sorted(files.items()):
        text += '\n[[files]]\npath = ' + scalar(path) + '\nsha256 = ' + scalar(digest) + '\n'
    data = text.encode()
    expected = dict(fields, files=[dict(path=p, sha256=h) for p, h in sorted(files.items())])
    need(tomllib.loads(data.decode()) == expected, 'Registered TOML round-trip differs')
    return data


def load_config(path, digest):
    path = Path(path).resolve()
    need(path.parent == ROOT and sha(path) == digest, 'Externally pinned controller config differs')
    c = read_json(path)
    need((c['N'], c['rate'], c['hydrophone'], c['authorization']) == (1024, '1/2', 2, 'RUN-01'), 'Wrong campaign authorization')
    need(c['numerical_lock'] == str(LOCK) and c['minimum_free_disk_bytes'] == RESERVE and c['threads'] == 1, 'Numerical resource policy differs')
    need(c['receiver_order'] == ['daria', 'iris'] and c['resume_h1_automatically'] is False and c['automatic_retry'] is False, 'Queue or retry scope differs')
    need(type(c['chunk_cases']) is int and 1 <= c['chunk_cases'] <= 47, 'Unbounded worker chunk')
    need(c['temporary_state_budget_bytes'] >= 512 * 1024**2 and c['max_worker_rss_bytes'] <= 3200 * 1024**2, 'Unsafe state/memory budget')
    need(set(c['receivers']) == set(SPECS), 'Wrong receivers')
    need(c['environment'].get('DARIA_PACKAGE_ROOT') == '/home/gabiel/Documents/GitHub/daria-h23-results-ofdm-runners/code' and
         c['environment'].get('DARIA_DATA_ROOT') == '/home/gabiel/Documents/GitHub/JadeJcade/usb_transfer/DARIA_H23_WINDOWS_4CORE_001/inputs/data',
         'Explicit verified frozen package and data runtime routes required')
    need((Path(c['environment']['DARIA_PACKAGE_ROOT']) / 'app/scaffolds/h2/campaign.toml').is_file() and
         Path(c['environment']['DARIA_DATA_ROOT']).is_dir(), 'Frozen runtime bootstrap paths missing')
    for receiver, spec in c['receivers'].items():
        need((spec['case_start'], spec['case_end'], spec['preserved_completed_cases']) == SPECS[receiver], 'Completed receiver cases reassigned')
    c['_path'], c['_sha256'] = str(path), digest
    return c


def pause_guard(c):
    need(sha(c['h1_pause_path']) == c['h1_pause_sha256'], 'H1 pause proof changed')
    p = read_json(c['h1_pause_path'])
    need(p['status'] == 'operator_paused_authenticated' and p['completed_cases'] == 804 and p['next_case'] == 805, 'H1 pause checkpoint differs')
    value = subprocess.check_output(['systemctl', '--user', 'show', c['h1_unit'], '-p', 'MainPID', '--value'], text=True).strip()
    need(value == '0', 'H1 is no longer paused')


def input_guard(c):
    for path, digest in c['input_pins'].items():
        need(sha(path) == digest, 'Registered input/validation/queue evidence changed: ' + path)
    v = read_json(c['input_validation_path'])
    need(v['status'] == 'passed' and v['cases'] == 752 and v['recovered_preexisting_cases_exact'] == 715 and
         v['newly_registered_cases'] == 37 and v['hash_identity_tolerance'] == 0 and v['production_receiver_solves'] == 0,
         'Complete independently verified H2 inputs required')
    prefix_guard(c)


def prefix_guard(c):
    path = c['prefix_preservation_path']
    need(sha(path) == c['prefix_preservation_sha256'] and
         c['input_pins'].get(path) == c['prefix_preservation_sha256'], 'Published prefix proof not pinned')
    proof = read_json(path)
    need(proof['schema_version'] == 1 and proof['status'] == 'published_prefix_metadata_authenticated' and
         (proof['N'], proof['rate'], proof['hydrophone']) == (1024, '1/2', 2) and
         proof['published_commit'] == 'bfc7bec1e4235d3ab8fc4776ad7998e0694a6400' and
         proof['original_states_freshly_rehashed'] is False, 'Prefix evidence scope differs')
    for receiver, (_, _, count) in SPECS.items():
        entry = proof['receivers'][receiver]
        need((entry['case_start'], entry['case_end'], entry['preserved_completed_cases']) == (1, count, count),
             'Published completed prefix count differs')
        evidence = sorted((x for x in proof['evidence'] if x['receiver'] == receiver), key=lambda x: x['case_start'])
        next_case = 1
        for row in evidence:
            need(row['commit'] == proof['published_commit'] and row['case_start'] == next_case and
                 row['completed_cases'] == row['case_end'] - row['case_start'] + 1 and
                 sha(row['path']) == row['sha256'] == c['input_pins'].get(row['path']),
                 'Published metadata prefix has a gap or hash mismatch')
            value = read_json(row['path'])
            need(value['completed_cases'] == row['completed_cases'], 'Published metadata count differs')
            next_case = row['case_end'] + 1
        need(next_case == count + 1, 'Published prefix is incomplete')


def prepare(c):
    pause_guard(c)
    input_guard(c)
    need(sha(ROOT / 'controller.py') == c['controller_sha256'], 'Controller source changed')
    need(sha(c['_path']) == c['_sha256'], 'Controller config changed')
    for receiver in c['receiver_order']:
        spec = c['receivers'][receiver]
        control = ROOT / 'control' / receiver
        need(not (control / 'run.toml').exists(), 'Registration already exists; do not regenerate its run identity')
        need(sha(spec['scientific_source_run_path']) == spec['scientific_source_run_sha256'], 'Frozen scientific source registration differs')
        old = read_toml(spec['scientific_source_run_path'])
        need(old['source_commit'] == spec['source_commit'], 'Scientific source commit differs')
        paths = {}
        for rec in old['sources'].values():
            actual = sha(rec['path'])
            need(actual == rec['sha256'], 'Original scientific closure changed: ' + rec['path'])
            paths[str(Path(rec['path']).resolve())] = actual
        for filename in c['registered_local_files']:
            path = ROOT / filename
            need(path.parent == ROOT, 'Registered local source escapes run root')
            paths[str(path)] = sha(path)
        for path, digest in c['input_pins'].items():
            paths[path] = digest
        paths[spec['scientific_source_run_path']] = spec['scientific_source_run_sha256']
        paths[c['h1_pause_path']] = c['h1_pause_sha256']
        paths[c['_path']] = c['_sha256']
        snapshot = control / 'source_snapshot'
        snapshot.mkdir(parents=True)
        for path, digest in paths.items():
            dest = snapshot / digest
            if not dest.exists():
                with open(path, 'rb') as src, dest.open('xb') as out:
                    shutil.copyfileobj(src, out)
            need(sha(dest) == digest, 'Local frozen source snapshot differs')
        fields = dict(schema_version=1, authorization='RUN-01', receiver=receiver, source_commit=spec['source_commit'],
            N=1024, rate='1/2', hydrophone=2, case_start=spec['case_start'], case_end=spec['case_end'],
            preserved_completed_cases=spec['preserved_completed_cases'], input_root=c['input_root'],
            output_root=str(ROOT / 'output' / receiver),
            reference_path=c['reference_path'], reference_sha256=c['reference_sha256'],
            pins_path=str(ROOT / 'runtime-pins.toml'), pins_sha256=sha(ROOT / 'runtime-pins.toml'),
            scientific_source_run_path=spec['scientific_source_run_path'],
            scientific_source_run_sha256=spec['scientific_source_run_sha256'], controller_config_sha256=c['_sha256'],
            numerical_lock=str(LOCK), h1_automatic_resume=False, registered_utc=utc())
        data = run_bytes(fields, paths)
        with (control / 'run.toml').open('xb') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        save(control / 'registration.json', dict(status='registered', receiver=receiver, source_commit=spec['source_commit'],
            run_sha256=sha(control / 'run.toml'), files=len(paths), config_sha256=c['_sha256'], created_utc=utc(),
            completed_results_reassigned=0, numerical_execution_started=False))
    save(ROOT / 'control' / 'registration.json', dict(status='registered', authorization='RUN-01',
         receiver_order=c['receiver_order'], queued_receiver_cases=789, h1_stays_paused=True, registered_utc=utc()))


def registration(c, receiver):
    control = ROOT / 'control' / receiver
    rec = read_json(control / 'registration.json')
    need(sha(control / 'run.toml') == rec['run_sha256'] and rec['config_sha256'] == c['_sha256'], 'Run/config binding changed')
    run = read_toml(control / 'run.toml')
    for item in run['files']:
        need(sha(item['path']) == item['sha256'] and sha(control / 'source_snapshot' / item['sha256']) == item['sha256'], 'Registered source changed')
    return control / 'run.toml', rec['run_sha256']


@contextmanager
def exclusive(path):
    with Path(path).open('a+') as stream:
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            yield stream.fileno()
        finally:
            fcntl.flock(stream, fcntl.LOCK_UN)


def completed(c, receiver, run_sha):
    output = ROOT / 'output' / receiver
    reference = read_toml(c['reference_path'])['cases']
    rows = {}
    for marker_path in sorted((output / 'completion').glob('*.toml')):
        marker = read_toml(marker_path)
        receipt = output / 'cases' / marker_path.name
        r = read_toml(receipt)
        i, ident = r['case_index'], marker_path.stem
        need(i in interval(receiver) and i not in rows and ident == r['case_id'] == case_id(i), 'Foreign/duplicate completed case')
        need(marker['case_index'] == i and marker['case_id'] == ident and r['run_sha256'] == marker['run_sha256'] == run_sha, 'Receipt/marker run identity differs')
        need(sha(receipt) == marker['receipt_sha256'] and r['source_commit'] == c['receivers'][receiver]['source_commit'], 'Completed receipt/source differs')
        need((r['status'], r['receiver'], r['N'], r['rate']) == ('complete', receiver, 1024, '1/2'), 'Completed scope differs')
        state = (output / r['state_path']).resolve()
        need(state.parent == (output / 'states').resolve() and state.stat().st_size == r['state_bytes'] and
             sha(state) == marker['state_sha256'] == r['state_sha256'], 'Full retained state differs')
        need(r['state_persisted_before_payload_scoring'] and r['lossless_readback'], 'Scientific state must precede payload scoring')
        need(r['payload_bits'] == 3554 and type(r['payload_errors']) is int and 0 <= r['payload_errors'] <= 3554, 'Payload scoring denominator differs')
        need(r['false_accept'] == (r['strict_accepted'] and r['payload_errors'] > 0), 'False acceptance differs')
        expected = reference[ident]
        keys = [k + '_sha256' for k in ('payload', 'transmitted', 'replayed', 'noise', 'received')]
        keys += ['payload_seed', 'noise_seed', 'snapshot', 'payload_bits', 'configuration']
        need(all(r['input_identity'].get(k) == expected[k] for k in keys), 'Physical inputs changed')
        origin_keys = ('input_origin', 'newly_registered_case', 'recovered_preexisting_identity')
        need(all(r['input_identity'].get(k) == expected[k] and r.get(k) == expected[k] for k in origin_keys),
             'Recovered versus newly registered input provenance changed')
        need(r['input_identity']['hydrophone'] == 2, 'Hydrophone changed')
        if receiver == 'daria':
            need(r['iterations_run'] == 50, 'DARIA update schedule changed')
        rows[i] = r
    names = {r['case_id'] for r in rows.values()}
    need({p.stem for p in (output / 'cases').glob('*.toml')} == names, 'Unmarked receipt retained; review required')
    need({p.stem for p in (output / 'attempts').glob('*.toml')} == names, 'Incomplete attempted case retained; review required')
    need({(output / r['state_path']).resolve() for r in rows.values()} ==
         {p.resolve() for p in (output / 'states').iterdir()} if (output / 'states').exists() else not rows,
         'Unmarked or partial state retained; review required')
    need(not list(output.glob('failure-*.toml')), 'Worker failure retained; explicit review required')
    return rows


def summary(c, receiver, run_sha, rows):
    first, last, preserved = SPECS[receiver]
    record = dict(status='complete' if len(rows) == last - first + 1 else 'partial', receiver=receiver,
        N=1024, rate='1/2', hydrophone=2, run_sha256=run_sha, source_commit=c['receivers'][receiver]['source_commit'],
        case_start=first, case_end=last, completed_new_cases=len(rows), new_cases_total=last-first+1,
        preserved_completed_cases=preserved, combined_completed_cases=preserved+len(rows), population_total_cases=9024,
        payload_errors=sum(r['payload_errors'] for r in rows.values()), payload_bits=sum(r['payload_bits'] for r in rows.values()),
        all_completed_decodes_in_denominator=True, updated_utc=utc(), h1_n2048_remains_paused=True)
    save(ROOT / 'output' / receiver / 'summary.json', record, replace=True)
    return record


def stopped():
    return (ROOT / 'STOP').exists() or (ROOT / 'control' / 'STOP').exists()


def process_family(pid):
    found, pending = set(), [pid]
    while pending:
        current = pending.pop()
        if current in found:
            continue
        found.add(current)
        try:
            pending.extend(map(int, Path(f'/proc/{current}/task/{current}/children').read_text().split()))
        except FileNotFoundError:
            pass
    return found


def rss(pid):
    try:
        text = Path(f'/proc/{pid}/status').read_text()
        return max([0] + [int(x) * 1024 for x in re.findall(r'^Vm(?:RSS|HWM):\s+(\d+) kB', text, re.M)])
    except FileNotFoundError:
        return 0


def worker(c, receiver, indices, mode, lock_fd):
    need(indices and indices == sorted(set(indices)) and all(i in interval(receiver) for i in indices), 'Worker range exceeds assignment')
    run_path, run_sha = registration(c, receiver)
    spec = c['receivers'][receiver]
    log = ROOT / 'control' / receiver / 'logs'
    log.mkdir(exist_ok=True)
    label = f'{mode}-{indices[0]:04d}-{indices[-1]:04d}'
    need(not any(log.glob(label + '.*')), 'Preserved attempt cannot be retried automatically')
    env = dict(os.environ, **c['environment'])
    env['DARIA_JULIA_PROJECT'] = spec['project']
    env.update(DARIA_IRIS_NUMERICAL_LOCK=str(LOCK), DARIA_NUMERICAL_LOCK_FD=str(lock_fd), DARIA_CONTROLLER_PID=str(os.getpid()))
    need(all(env.get(k) == '1' for k in THREADS), 'Actual numerical thread environment differs')
    command = ['/usr/bin/time', '-v', '-o', str(log / (label + '.rss.txt')), c['julia_bin'], '--startup-file=no',
        '--threads=1', '--gcthreads=1', '--project=' + spec['project'], str(ROOT / spec['worker']), str(run_path),
        run_sha, str(ROOT / 'output' / receiver), ','.join(map(str, indices)), mode]
    save(log / (label + '.launch.json'), dict(command=command, indices=indices, receiver=receiver, mode=mode,
        run_sha256=run_sha, global_lock=str(LOCK), inherited_fd=lock_fd, controller_pid=os.getpid(), launched_utc=utc()))
    started = time.monotonic()
    peak, cap_stop = 0, False
    with (log / (label + '.stdout.log')).open('x') as out, (log / (label + '.stderr.log')).open('x') as err:
        p = subprocess.Popen(command, stdout=out, stderr=err, stdin=subprocess.DEVNULL, env=env, pass_fds=(lock_fd,))
        save(ROOT / 'control' / 'status.json', dict(status=mode, receiver=receiver, indices=indices,
             completed_before_chunk=indices[0]-SPECS[receiver][0], worker_supervisor_pid=p.pid,
             controller_pid=os.getpid(), inherited_fd=lock_fd, run_sha256=run_sha, updated_utc=utc()), replace=True)
        while p.poll() is None:
            family = process_family(p.pid)
            peak = max([peak] + [rss(pid) for pid in family])
            if peak > c['max_worker_rss_bytes']:
                cap_stop = True
                for pid in family - {p.pid}:
                    try:
                        os.kill(pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
            time.sleep(.5)
        code = p.wait()
    timing = (log / (label + '.rss.txt')).read_text()
    m = re.search(r'Maximum resident set size \(kbytes\):\s*(\d+)', timing)
    need(m is not None, 'GNU time peak memory evidence missing')
    peak = max(peak, int(m.group(1)) * 1024)
    record = dict(returncode=code, peak_rss_bytes=peak, rss_limit_stop=cap_stop,
         elapsed_seconds=time.monotonic()-started, receiver=receiver, indices=indices, completed_utc=utc())
    save(log / (label + '.process.json'), record)
    need(code == 0 and not cap_stop, 'Worker failed; artifacts preserved; no automatic retry')
    return record


def run(c):
    control = ROOT / 'control'
    need(not (control / 'failure.json').exists() and not (control / 'terminal.json').exists(), 'Prior terminal/failure requires explicit review; never auto-retry')
    with exclusive(control / 'controller.lock'), exclusive(LOCK) as fd:
        pause_guard(c)
        input_guard(c)
        for receiver in c['receiver_order']:
            run_path, run_sha = registration(c, receiver)
            need(not completed(c, receiver, run_sha), 'This one-shot queue must begin with fresh tail output')
        save(control / 'launch.json', dict(authorization='RUN-01', controller_pid=os.getpid(), lock=str(LOCK),
            inherited_fd=fd, lock_device=LOCK.stat().st_dev, lock_inode=LOCK.stat().st_ino,
            h1_n2048_remains_paused=True, receiver_order=c['receiver_order'], started_utc=utc()))
        try:
            for receiver in c['receiver_order']:
                indices = interval(receiver)
                run_path, run_sha = registration(c, receiver)
                rows = {}
                if stopped():
                    save(control / 'status.json', dict(status='paused', next_receiver=receiver, updated_utc=utc()), replace=True)
                    return
                need(shutil.disk_usage(ROOT).free >= RESERVE + c['temporary_state_budget_bytes'] + 2 * 64 * 1024**2, 'Insufficient preflight reserve')
                measured = worker(c, receiver, indices[:2], 'preflight', fd)
                rows = completed(c, receiver, run_sha)
                if stopped():
                    summary(c, receiver, run_sha, rows)
                    save(control / 'status.json', dict(status='paused', receiver=receiver,
                         completed_new_cases=len(rows), updated_utc=utc()), replace=True)
                    return
                need(set(rows) == set(indices[:2]) and all(r['native_optimized_exact'] is True for r in rows.values()), 'Two full native/optimized preflight states required')
                budget = 2 * max(r['state_bytes'] for r in rows.values()) + 1024**2
                save(control / receiver / 'preflight-passed.json', dict(status='passed', receiver=receiver, case_indices=indices[:2],
                    cases=2, run_sha256=run_sha, peak_rss_bytes=measured['peak_rss_bytes'],
                    measured_state_bytes=[rows[i]['state_bytes'] for i in indices[:2]], per_case_budget_bytes=budget,
                    native_optimized_full_state_exact=True, state_readback_before_scoring=True, reserve_bytes=RESERVE, passed_utc=utc()))
                summary(c, receiver, run_sha, rows)
                while len(rows) < len(indices):
                    pause_guard(c)
                    if stopped():
                        save(control / 'status.json', dict(status='paused', receiver=receiver, completed_new_cases=len(rows), updated_utc=utc()), replace=True)
                        return
                    capacity = (shutil.disk_usage(ROOT).free - RESERVE - c['temporary_state_budget_bytes']) // budget
                    if capacity < 1:
                        save(control / 'status.json', dict(status='storage_hold', receiver=receiver, completed_new_cases=len(rows), updated_utc=utc()), replace=True)
                        return
                    missing = [i for i in indices if i not in rows]
                    batch = missing[:min(c['chunk_cases'], capacity)]
                    worker(c, receiver, batch, 'campaign', fd)
                    rows = completed(c, receiver, run_sha)
                    summary(c, receiver, run_sha, rows)
                    budget = max(budget, 2 * max(r['state_bytes'] for r in rows.values()) + 1024**2)
                final = summary(c, receiver, run_sha, completed(c, receiver, run_sha))
                save(control / receiver / 'terminal.json', dict(state='complete', receiver=receiver,
                    completed_new_cases=len(rows), preserved_completed_cases=SPECS[receiver][2],
                    combined_completed_cases=9024, run_sha256=run_sha, all_retained_states_rehashed=True,
                    summary_sha256=sha(ROOT / 'output' / receiver / 'summary.json'), completed_utc=utc()))
            pause_guard(c)
            save(control / 'terminal.json', dict(state='complete', authorization='RUN-01', completed_receiver_cases=789,
                daria_new_cases=37, iris_new_cases=752, h1_n2048_remains_paused=True, h1_next_case=805, completed_utc=utc()))
            save(control / 'status.json', dict(status='complete', completed_receiver_cases=789, h1_n2048_remains_paused=True, updated_utc=utc()), replace=True)
        except BaseException as error:
            save(control / 'failure.json', dict(status='failed', error=str(error), automatic_retry=False,
                 artifacts_preserved=True, h1_automatic_resume=False, failed_utc=utc()))
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('register', 'run', 'audit'))
    parser.add_argument('--config', type=Path, required=True)
    parser.add_argument('--config-sha256', required=True)
    args = parser.parse_args()
    c = load_config(args.config, args.config_sha256)
    if args.action == 'register':
        prepare(c)
    elif args.action == 'run':
        run(c)
    else:
        for receiver in c['receiver_order']:
            _, digest = registration(c, receiver)
            rows = completed(c, receiver, digest)
            print(json.dumps(dict(receiver=receiver, authenticated_new_cases=len(rows),
                 preserved_completed_cases=SPECS[receiver][2], combined_completed_cases=SPECS[receiver][2]+len(rows),
                 assigned_new_cases=len(interval(receiver)), run_sha256=digest), sort_keys=True))


if __name__ == '__main__':
    main()
