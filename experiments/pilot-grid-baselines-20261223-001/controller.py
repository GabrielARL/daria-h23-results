#!/usr/bin/env python3
"""Serial, immutable registration and no-retry control for two BP8 baselines."""
import argparse
from contextlib import contextmanager
import csv
import datetime
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tomllib

HERE = Path(__file__).resolve().parent
LOCK = Path('/tmp/jadejcade-r3-exclusive.lock')
LOCK_ID = (2051, 5242898)
RESERVE = 10 * 1024**3
PILOTS = ('p07', 'p10', 'p12', 'p18', 'p20', 'p22')
RECEIVERS = ('standard_ofdm', 'partial_fft')
PAYLOAD_BITS = dict(zip(PILOTS, (1824, 1514, 1314, 694, 494, 294)))
BATCH_CASES = 564
ORIGINAL_GRID_SHA256 = '80c84757b5b55a5fd6bd31472b5a361d4914cb4df578e8dc19fb44d9a5341fa8'
CAPTURE_HASHES = (
    '09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45',
    '0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb',
    'e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179',
    '115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa',
)
THREAD_KEYS = ('JULIA_NUM_THREADS', 'OPENBLAS_NUM_THREADS', 'FFTW_NUM_THREADS',
               'OMP_NUM_THREADS', 'MKL_NUM_THREADS', 'BLIS_NUM_THREADS')


def need(condition, message):
    if not condition:
        raise ValueError(message)


def utc():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def regular(path):
    p = Path(path).absolute()
    need(p.is_file() and not any(x.is_symlink() for x in (p, *p.parents)),
         'Missing or symlinked file: ' + str(p))
    return p


def sha(path):
    p = regular(path)
    before = p.stat()
    with p.open('rb') as stream:
        digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    after = p.stat()
    need((before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns) ==
         (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns),
         'File changed while hashing: ' + str(p))
    return digest


def toml(path):
    with regular(path).open('rb') as stream:
        return tomllib.load(stream)


def scalar(value):
    if type(value) is bool:
        return str(value).lower()
    if type(value) in (str, int, float):
        return json.dumps(value, allow_nan=False, ensure_ascii=False)
    raise ValueError('Unsupported TOML scalar')


def toml_bytes(value):
    lines = []
    for key, val in value.items():
        if not isinstance(val, list):
            lines.append(f'{key} = {scalar(val)}\n')
    for key, rows in value.items():
        if isinstance(rows, list):
            for row in rows:
                lines.append(f'\n[[{key}]]\n')
                lines.extend(f'{k} = {scalar(v)}\n' for k, v in row.items())
    data = ''.join(lines).encode()
    need(tomllib.loads(data.decode()) == value, 'TOML round trip differs')
    return data


def write_new(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('xb') as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())


def save_new(path, value):
    write_new(path, (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + '\n').encode())


def replace_json(path, value):
    path = Path(path)
    tmp = path.with_name(path.name + '.next')
    write_new(tmp, (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + '\n').encode())
    os.replace(tmp, path)


def all_cases():
    rows = []
    for pilot in PILOTS:
        for h in range(1, 4):
            for red in range(1, 5):
                for frame in range(1, 48):
                    for snr in (10, 20, 30):
                        rows.append(dict(case_id=f'{pilot}-snr{snr:02d}-red{red}-h{h}-f{frame:02d}',
                                         configuration='n1024-' + pilot, pilot=pilot,
                                         hydrophone=h, red=red, snr_db=snr, frame=frame,
                                         N=1024, rate='1/4', bp_iteration_limit=8,
                                         payload_bits=PAYLOAD_BITS[pilot]))
    return rows


def inventory(root):
    root = Path(root)
    entries = []
    for p in sorted(root.rglob('*')):
        need(not p.is_symlink(), 'Symlink forbidden in frozen source closure: ' + str(p))
        if p.is_file():
            entries.append(dict(path=str(p.absolute()), sha256=sha(p), bytes=p.stat().st_size))
    need(entries, 'Empty source closure')
    return entries


def check_entries(entries):
    seen = set()
    for entry in entries:
        path = entry['path']
        need(path not in seen, 'Duplicate source/input pin')
        seen.add(path)
        p = regular(path)
        need(p.stat().st_size == entry['bytes'] and sha(p) == entry['sha256'],
             'Registered file changed: ' + path)


def copy_tree(source, target):
    source = Path(source).absolute()
    need(source.is_dir() and not any(p.is_symlink() for p in (source, *source.parents)),
         'Unsafe source directory: ' + str(source))
    # Do not copy traversal links or silently follow a symlink in any source subtree.
    for p in source.rglob('*'):
        need(not p.is_symlink(), 'Symlink source cannot be frozen: ' + str(p))
    shutil.copytree(source, target)


def copy_project(source, target):
    """Freeze executable top-level files and the complete registered source cache.

    Archived result bundles under results/ and historical validation outputs are
    evidence, not dependencies of fixtures.jl; they are not runtime source.
    """
    source, target = Path(source).absolute(), Path(target)
    target.mkdir()
    for p in sorted(source.iterdir()):
        need(not p.is_symlink(), 'Symlink project entry cannot be frozen')
        if p.is_file() and p.suffix in ('.jl', '.toml', '.json'):
            shutil.copy2(p, target / p.name)
    copy_tree(source / 'sources', target / 'sources')
    need((target / 'fixtures.jl').is_file() and (target / 'Project.toml').is_file() and
         (target / 'Manifest.toml').is_file(), 'Baseline project entrypoints missing')


def git_identity():
    """Bind the new implementation to a local commit, without a Git mutation."""
    repository = HERE.parent.parent
    commit = subprocess.check_output(['git', '-C', str(repository), 'rev-parse', 'HEAD'], text=True).strip()
    need(re.fullmatch('[0-9a-f]{40}', commit) is not None, 'Expected full Git source commit')
    files = sorted(p for p in HERE.rglob('*') if p.is_file())
    need(files, 'Empty implementation namespace')
    for p in files:
        relative = p.relative_to(repository).as_posix()
        blob = subprocess.check_output(['git', '-C', str(repository), 'show', f'{commit}:{relative}'])
        need(hashlib.sha256(blob).hexdigest() == sha(p),
             'Implementation differs from its committed source: ' + relative)
    grid = repository / 'tools/run_pilot_grid_campaign.jl'
    need(sha(grid) == ORIGINAL_GRID_SHA256, 'Original pilot-grid reconstruction source differs')
    blob = subprocess.check_output(['git', '-C', str(repository), 'show',
                                    f'{commit}:tools/run_pilot_grid_campaign.jl'])
    need(hashlib.sha256(blob).hexdigest() == ORIGINAL_GRID_SHA256, 'Committed pilot-grid reconstruction source differs')
    return commit, grid


def check_space(output, extra=0):
    free = shutil.disk_usage(output).free
    need(free >= RESERVE + extra, 'Disk reserve would fall below 10 GiB')
    return free


def prepare(args):
    output = Path(args.output).absolute()
    need(not output.exists(), 'Use a new run directory; existing evidence is never replaced')
    need(Path(args.julia).is_file(), 'Julia executable missing')
    need((LOCK.stat().st_dev, LOCK.stat().st_ino) == LOCK_ID, 'Global numerical lock identity changed')
    check_space(output.parent, 1024**3)
    source_commit, grid_source = git_identity()
    captures = []
    for red, digest in enumerate(CAPTURE_HASHES, 1):
        p = Path(args.data).absolute() / f'red_{red}.mat'
        need(sha(p) == digest, 'Physical Red recording differs: ' + str(p))
        captures.append(dict(capture=red, path=str(p), sha256=digest, bytes=p.stat().st_size))
    output.mkdir()
    frozen = output / 'frozen'
    frozen.mkdir()
    copy_project(args.project, frozen / 'project')
    for label, source in [('package', args.package), ('configs', args.configs), ('implementation', HERE)]:
        copy_tree(source, frozen / label)
    (frozen / 'provenance').mkdir()
    shutil.copy2(grid_source, frozen / 'provenance' / grid_source.name)
    for pilot in PILOTS:
        need((frozen / 'configs' / f'n1024-{pilot}.toml').is_file(), 'Pilot configuration missing')
    fields = dict(schema_version=1, run_id=output.name, created_utc=utc(),
                  authorization='User: run extra pilot-ratio two-baseline campaign on this desktop',
                  N=1024, rate='1/4', decoder_iterations=8, input_cases=10152, receiver_decodes=20304,
                  source_root=str(frozen / 'project'), project_root=str(frozen / 'project'),
                  package_root=str(frozen / 'package'), config_root=str(frozen / 'configs'),
                  implementation_root=str(frozen / 'implementation'), output_root=str(output),
                  data_root=str(Path(args.data).absolute()), julia=str(Path(args.julia).absolute()),
                  lock_path=str(LOCK), lock_device=LOCK_ID[0], lock_inode=LOCK_ID[1],
                  threads=1, minimum_free_disk_bytes=RESERVE, automatic_retry=False,
                  historical_sample_identity_verified=False,
                  source_commit=source_commit, original_grid_source_sha256=ORIGINAL_GRID_SHA256,
                  source_files=inventory(frozen), capture_files=captures)
    write_new(output / 'registration.toml', toml_bytes(fields))
    write_new(output / 'case-plan.toml', toml_bytes(dict(cases=all_cases())))
    save_new(output / 'preparation.json', dict(status='prepared_not_launched', registration_sha256=sha(output / 'registration.toml'),
              case_plan_sha256=sha(output / 'case-plan.toml'), input_cases=10152, receiver_decodes=20304,
              source_files=len(fields['source_files']), physical_captures_verified=4))
    print(json.dumps(dict(output_root=str(output), registration_sha256=sha(output / 'registration.toml'))))


def registration(output, captures=True):
    output = Path(output).absolute()
    r = toml(output / 'registration.toml')
    need((r.get('schema_version'), r.get('N'), r.get('rate'), r.get('decoder_iterations'),
          r.get('input_cases'), r.get('receiver_decodes')) == (1, 1024, '1/4', 8, 10152, 20304),
         'Registration experiment scope differs')
    need(r['output_root'] == str(output) and r['lock_path'] == str(LOCK) and
         (r['lock_device'], r['lock_inode']) == LOCK_ID and r['threads'] == 1 and
         r['minimum_free_disk_bytes'] == RESERVE and r['automatic_retry'] is False,
         'Registration resource/ownership policy differs')
    need(type(r.get('source_commit')) is str and re.fullmatch('[0-9a-f]{40}', r['source_commit']) is not None and
         r.get('original_grid_source_sha256') == ORIGINAL_GRID_SHA256,
         'Source Git or reconstruction identity missing')
    p = json.loads(regular(output / 'preparation.json').read_text())
    need(sha(output / 'registration.toml') == p['registration_sha256'] and
         sha(output / 'case-plan.toml') == p['case_plan_sha256'], 'Run registration or case plan changed')
    need(toml(output / 'case-plan.toml')['cases'] == all_cases(), 'Case plan identity differs')
    frozen = output / 'frozen'
    need(inventory(frozen) == r['source_files'], 'Frozen source closure differs or gained unregistered files')
    if captures:
        need([x['sha256'] for x in r['capture_files']] == list(CAPTURE_HASHES) and
             [x['capture'] for x in r['capture_files']] == [1, 2, 3, 4], 'Capture registration differs')
        check_entries(r['capture_files'])
    r['_sha256'] = sha(output / 'registration.toml')
    return r


@contextmanager
def numerical_lock(lock=LOCK, expected=LOCK_ID):
    # Existing lock only: do not create, truncate, unlink or replace its inode.
    fd = os.open(lock, os.O_RDWR | os.O_NOFOLLOW)
    try:
        st = os.fstat(fd)
        need((st.st_dev, st.st_ino) == expected, 'Numerical lock inode differs')
        need((os.stat(lock).st_dev, os.stat(lock).st_ino) == expected, 'Numerical lock pathname changed')
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        os.set_inheritable(fd, True)
        yield fd
    finally:
        os.close(fd)


def completed_case(output, case, run_sha):
    directory = Path(output) / 'cases' / case['case_id']
    if not directory.exists():
        return None
    need(directory.is_dir() and not directory.is_symlink(), 'Unsafe case directory')
    marker = toml(directory / 'complete.toml')
    need(marker.get('schema_version') == 1 and marker.get('status') == 'complete' and
         marker.get('run_sha256') == run_sha and marker.get('case_id') == case['case_id'],
         'Case completion identity differs')
    expected = {'input.toml', 'state.jls', 'standard_ofdm.toml', 'partial_fft.toml'}
    need(set(marker.get('artifacts', {})) == expected, 'Case artifact set differs')
    for name, digest in marker['artifacts'].items():
        need(sha(directory / name) == digest, 'Case artifact hash differs: ' + name)
    input_receipt = toml(directory / 'input.toml')
    need(input_receipt.get('schema_version') == 1 and input_receipt.get('run_sha256') == run_sha and
         input_receipt.get('case_id') == case['case_id'],
         'Input receipt identity differs')
    for key, value in case.items():
        need(input_receipt.get(key) == value, 'Input receipt coordinate differs: ' + key)
    need(input_receipt.get('capture_sha256') == CAPTURE_HASHES[case['red'] - 1] and
         input_receipt.get('configuration_sha256') ==
         sha(Path(output) / 'frozen' / 'configs' / (case['configuration'] + '.toml')),
         'Input capture or configuration provenance differs')
    for key in ('graph_sha256', 'payload_sha256', 'transmitted_sha256', 'replayed_sha256',
                'noise_sha256', 'received_sha256', 'corrected_sha256'):
        need(type(input_receipt.get(key)) is str and
             re.fullmatch('[0-9a-f]{64}', input_receipt[key]) is not None,
             'Input sample/graph hash missing: ' + key)
    result = []
    for receiver in RECEIVERS:
        row = toml(directory / (receiver + '.toml'))
        need(row.get('schema_version') == 1 and row.get('status') == 'complete' and
             row.get('numerical_status') == 'passed' and row.get('run_sha256') == run_sha and
             row.get('case_id') == case['case_id'] and
             row.get('receiver') == receiver, 'Receiver receipt identity differs')
        for key, value in case.items():
            need(row.get(key) == value, 'Receiver receipt coordinate differs: ' + key)
        need(row.get('state_sha256') == marker['artifacts']['state.jls'] and
             row.get('input_sha256') == marker['artifacts']['input.toml'], 'Receiver artifact links differ')
        need(type(row.get('payload_bits')) is int and row['payload_bits'] > 0 and
             type(row.get('payload_errors')) is int and 0 <= row['payload_errors'] <= row['payload_bits'],
             'Payload score outside valid range')
        need(type(row.get('exact_payload')) is bool and row['exact_payload'] == (row['payload_errors'] == 0),
             'Exact payload flag differs from bit score')
        need(type(row.get('decoder_iterations')) is int and 0 <= row['decoder_iterations'] <= 8,
             'Actual native BP iteration count outside registered limit')
        need(type(row.get('syndrome')) is int and row['syndrome'] >= 0 and
             type(row.get('known_bits_valid')) is bool and type(row.get('strict_accepted')) is bool,
             'Parity/known-bit score types differ')
        need(row.get('saved_state_readback_exact') is True, 'Saved-state readback not verified')
        # Native decoder acceptance can include its own validity/CRC predicate.
        # Keep that recorded predicate; do not replace it by a new policy here.
        for key in ('solve_seconds', 'decode_seconds'):
            need(type(row.get(key)) in (int, float) and math.isfinite(row[key]) and row[key] >= 0,
                 'Invalid timing')
        result.append(row)
    return result


def validate_attempts(output, run_sha):
    attempts = Path(output) / 'attempts'
    seen_cases = set()
    plan = {c['case_id']: c for c in all_cases()}
    for directory in sorted(attempts.glob('*')) if attempts.exists() else []:
        start = json.loads(regular(directory / 'started.json').read_text())
        need(start.get('run_sha256') == run_sha, 'Attempt run identity differs')
        case_list = directory / 'cases.toml'
        need(sha(case_list) == start.get('case_list_sha256'), 'Attempt case-list hash differs')
        cases = toml(case_list)['cases']
        need([c['case_id'] for c in cases] == start.get('case_ids') and 1 <= len(cases) <= BATCH_CASES,
             'Attempt case-list identity differs')
        for case in cases:
            need(case.get('case_id') in plan and case == plan[case['case_id']] and
                 case['case_id'] not in seen_cases, 'Attempt scope repeated or outside experiment')
            seen_cases.add(case['case_id'])
        finished = directory / 'finished.json'
        need(finished.is_file(), 'Unfinished attempt requires manual review: ' + str(directory))
        end = json.loads(regular(finished).read_text())
        need(end.get('status') == 'passed' and end.get('exit_code') == 0 and
             end.get('started_sha256') == sha(directory / 'started.json') and
             end.get('completed_cases') == len(cases),
             'Failed attempt requires manual review: ' + str(directory))


def collect_completed(output, r):
    result = {}
    for case in all_cases():
        score = completed_case(output, case, r['_sha256'])
        if score is not None:
            result[case['case_id']] = score
    return result


def status(output, r, phase, completed_map=None):
    cases = all_cases()
    if completed_map is None:
        completed_map = collect_completed(output, r)
    rows = []
    for case in cases:
        for row in completed_map.get(case['case_id'], []):
            rows.append(dict(case, **{k: v for k, v in row.items() if k not in case}))
    completed = len(completed_map)
    value = dict(schema_version=1, status='complete' if completed == len(cases) else phase,
                 updated_utc=utc(), registration_sha256=r['_sha256'], completed_inputs=completed,
                 completed_decodes=2 * completed, total_inputs=len(cases), total_decodes=2 * len(cases),
                 automatic_retry=False, historical_sample_identity_verified=False)
    replace_json(Path(output) / 'status.json', value)
    if rows:
        fields = sorted({key for row in rows for key in row})
        tmp = Path(output) / 'results.csv.next'
        with tmp.open('x', newline='') as stream:
            writer = csv.DictWriter(stream, fields)
            writer.writeheader()
            writer.writerows(rows)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, Path(output) / 'results.csv')
    return value


def run_batch(output, r, cases, fd, phase):
    need(cases and len(cases) <= BATCH_CASES, 'Worker batch must contain 1..564 input cases')
    output = Path(output)
    check_space(output, 256 * 1024**2)
    attempts = output / 'attempts'
    attempts.mkdir(exist_ok=True)
    sequence = len(list(attempts.iterdir())) + 1
    directory = attempts / f'{sequence:06d}-{phase}'
    directory.mkdir()
    batch = directory / 'cases.toml'
    write_new(batch, toml_bytes(dict(cases=cases)))
    start = dict(schema_version=1, started_utc=utc(), run_sha256=r['_sha256'], phase=phase,
                 case_list_sha256=sha(batch), case_ids=[c['case_id'] for c in cases], automatic_retry=False)
    save_new(directory / 'started.json', start)
    environment = os.environ.copy()
    environment.update({key: '1' for key in THREAD_KEYS})
    environment.update(PILOT_BASELINE_LOCK_FD=str(fd), JULIA_PKG_OFFLINE='true', JULIA_PKG_PRECOMPILE_AUTO='0')
    command = [r['julia'], '--startup-file=no', '--threads=1', '--project=' + r['project_root'],
               str(Path(r['implementation_root']) / 'baseline_worker.jl'),
               '--registration', str(output / 'registration.toml'), '--case-list', str(batch)]
    try:
        with (directory / 'worker.log').open('xb') as log:
            process = subprocess.run(command, env=environment, pass_fds=(fd,), stdout=log,
                                     stderr=subprocess.STDOUT, check=False, cwd=output)
        need(process.returncode == 0, 'Worker failed; preserve attempt and request manual review')
        completed = {}
        for case in cases:
            score = completed_case(output, case, r['_sha256'])
            need(score is not None, 'Worker omitted completed case')
            completed[case['case_id']] = score
        # Recheck immutable implementation before accepting a worker batch.
        check_entries(r['source_files'])
        save_new(directory / 'finished.json', dict(status='passed', exit_code=0, finished_utc=utc(),
                 started_sha256=sha(directory / 'started.json'), completed_cases=len(cases)))
        return completed
    except BaseException as error:
        save_new(directory / 'failure.json', dict(status='failed_requires_review', observed_utc=utc(),
                 error=str(error), started_sha256=sha(directory / 'started.json')))
        raise


def execute(args):
    output = Path(args.output).absolute()
    with numerical_lock() as fd:
        r = registration(output)
        validate_attempts(output, r['_sha256'])
        cases = all_cases()
        completed_map = collect_completed(output, r)
        if args.action == 'preflight':
            chosen = args.case or [cases[0]['case_id'], cases[-1]['case_id']]
            lookup = {c['case_id']: c for c in cases}
            need(len(chosen) == len(set(chosen)) and 1 <= len(chosen) <= 47 and
                 all(x in lookup for x in chosen), 'Preflight cases outside registered plan')
            selected = [lookup[x] for x in chosen]
            for case in selected:
                if case['case_id'] not in completed_map:
                    completed_map.update(run_batch(output, r, [case], fd, 'preflight'))
            save_new(output / 'preflight.json', dict(status='passed', registration_sha256=r['_sha256'],
                     completed_case_ids=chosen, case_count=len(chosen), saved_states_reused_in_campaign=True,
                     completed_utc=utc()))
            print(json.dumps(status(output, r, 'preflight_passed', completed_map)))
            return
        preflight = json.loads(regular(output / 'preflight.json').read_text())
        need(preflight.get('status') == 'passed' and preflight.get('registration_sha256') == r['_sha256'],
             'Same-run preflight required')
        need(preflight['case_count'] == len(preflight['completed_case_ids']) >= 1,
             'Preflight coverage missing')
        for case_id in preflight['completed_case_ids']:
            case = next(c for c in cases if c['case_id'] == case_id)
            need(case['case_id'] in completed_map, 'Preflight saved result changed')
        status(output, r, 'running', completed_map)
        # A pilot/hydrophone block reuses each replay across its three SNRs.
        for offset in range(0, len(cases), BATCH_CASES):
            pending = [c for c in cases[offset:offset + BATCH_CASES] if c['case_id'] not in completed_map]
            if pending:
                completed_map.update(run_batch(output, r, pending, fd, 'campaign'))
                status(output, r, 'running', completed_map)
        print(json.dumps(status(output, r, 'complete', completed_map)))


def parser():
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest='action', required=True)
    prep = sub.add_parser('prepare')
    for key in ('output', 'project', 'package', 'configs', 'data', 'julia'):
        prep.add_argument('--' + key, required=True)
    for name in ('preflight', 'campaign', 'verify', 'status'):
        command = sub.add_parser(name)
        command.add_argument('--output', required=True)
        if name == 'preflight':
            command.add_argument('--case', action='append')
    return p


def main():
    args = parser().parse_args()
    if args.action == 'prepare':
        prepare(args)
    elif args.action in ('preflight', 'campaign'):
        execute(args)
    else:
        r = registration(args.output)
        validate_attempts(args.output, r['_sha256'])
        print(json.dumps(status(args.output, r, 'verified_not_running')))


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
