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
ACQUISITION_MODES = ('native', 'speed01')
SPEED01_FILE = 'speed01_acquisition.jl'
SPEED01_GATE_FILE = 'speed01_gate.jl'
GATE_CHECKS = ('input_hashes_equal', 'acquisition_samples_equal',
               'acquisition_diagnostics_equal', 'decoded_states_equal', 'payload_scores_equal')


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
    acquisition = getattr(args, 'acquisition', 'native')
    need(acquisition in ACQUISITION_MODES, 'Unknown acquisition mode')
    import_run = getattr(args, 'import_run', None)
    imports = build_import_manifest(import_run, output) if import_run else None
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
    if acquisition != 'native':
        acquisition_path = regular(frozen / 'implementation' / SPEED01_FILE)
        gate_path = regular(frozen / 'implementation' / SPEED01_GATE_FILE)
        fields.update(acquisition_mode=acquisition, acquisition_file=str(acquisition_path),
                      acquisition_sha256=sha(acquisition_path), gate_script_file=str(gate_path),
                      gate_script_sha256=sha(gate_path))
    if imports is not None:
        manifest_path = output / 'import-manifest.json'
        save_new(manifest_path, imports)
        fields.update(import_manifest_file=str(manifest_path), import_manifest_sha256=sha(manifest_path))
    write_new(output / 'registration.toml', toml_bytes(fields))
    write_new(output / 'case-plan.toml', toml_bytes(dict(cases=all_cases())))
    save_new(output / 'preparation.json', dict(status='prepared_not_launched', registration_sha256=sha(output / 'registration.toml'),
              case_plan_sha256=sha(output / 'case-plan.toml'), input_cases=10152, receiver_decodes=20304,
              source_files=len(fields['source_files']), physical_captures_verified=4))
    if imports is not None:
        registration(output)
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
    mode = r.get('acquisition_mode', 'native')
    need(mode in ACQUISITION_MODES, 'Unknown registered acquisition mode')
    if mode == 'speed01':
        for path_key, hash_key, filename in (
                ('acquisition_file', 'acquisition_sha256', SPEED01_FILE),
                ('gate_script_file', 'gate_script_sha256', SPEED01_GATE_FILE)):
            expected = str(output / 'frozen' / 'implementation' / filename)
            need(r.get(path_key) == expected and sha(expected) == r.get(hash_key),
                 'Speed01 implementation or gate pin differs: ' + filename)
    if 'import_manifest_file' in r or 'import_manifest_sha256' in r:
        imported_completed(output, r)
    return r


def source_complete_ids(output):
    """A source snapshot may retain partial cases; only durable markers count."""
    cases = {case['case_id'] for case in all_cases()}
    result = set()
    directory = Path(output) / 'cases'
    if directory.exists():
        need(directory.is_dir() and not directory.is_symlink(), 'Unsafe source case directory')
        for entry in directory.iterdir():
            need(entry.name in cases and entry.is_dir() and not entry.is_symlink(),
                 'Source case directory outside registered plan: ' + str(entry))
            need(not (entry / 'complete.toml').is_symlink(), 'Symlinked source completion marker')
            if (entry / 'complete.toml').exists():
                result.add(entry.name)
    return result


def build_import_manifest(source, destination):
    """Authenticate completed origin cases without mutating or relabelling them.

    Attempt logs and incomplete cases are preserved in the origin. They are not
    imported, and a continuation writes any remaining cases in its own root.
    """
    source, destination = Path(source).absolute(), Path(destination).absolute()
    need(source != destination and source not in destination.parents and destination not in source.parents,
         'Import source and destination must be separate run directories')
    r = registration(source)
    need('import_manifest_file' not in r, 'Import origins must be direct runs, not chained continuations')
    need(r.get('acquisition_mode', 'native') == 'native', 'This continuation imports native-acquisition origins only')
    completed = source_complete_ids(source)
    rows, incomplete = [], []
    for case in all_cases():
        directory = source / 'cases' / case['case_id']
        if case['case_id'] not in completed:
            if directory.exists():
                incomplete.append(case['case_id'])
            continue
        marker = directory / 'complete.toml'
        marker_sha = sha(marker)
        marker_artifacts = toml(marker).get('artifacts')
        completed_case(source, case, r['_sha256'])
        rows.append(dict(case_id=case['case_id'], marker_sha256=marker_sha,
                         artifacts=marker_artifacts))
        need(sha(marker) == marker_sha, 'Origin completion changed during import snapshot')
    need(source_complete_ids(source) == completed, 'Origin completed cases changed during import snapshot')
    need(sha(source / 'registration.toml') == r['_sha256'], 'Origin registration changed during import snapshot')
    return dict(schema_version=1, status='authenticated_import', created_utc=utc(),
                source_run_root=str(source), source_registration_sha256=r['_sha256'],
                source_preparation_sha256=sha(source / 'preparation.json'),
                source_case_plan_sha256=sha(source / 'case-plan.toml'), source_source_commit=r['source_commit'],
                source_acquisition_mode='native', imported_case_count=len(rows), cases=rows,
                excluded_incomplete_case_ids=incomplete)


def imported_completed(output, r):
    """Recheck origin registrations, frozen inputs and every imported marker."""
    if 'import_manifest_file' not in r and 'import_manifest_sha256' not in r:
        return {}
    output = Path(output).absolute()
    manifest_path = output / 'import-manifest.json'
    need(r.get('import_manifest_file') == str(manifest_path) and
         sha(manifest_path) == r.get('import_manifest_sha256'), 'Import manifest pin differs')
    manifest = json.loads(regular(manifest_path).read_text())
    need(manifest.get('schema_version') == 1 and manifest.get('status') == 'authenticated_import',
         'Import manifest schema/status differs')
    source = Path(manifest['source_run_root']).absolute()
    need(source != output and source not in output.parents and output not in source.parents,
         'Import source and continuation must be separate')
    # Do not recurse through a continuation origin. Check this before loading its
    # registration, so a forged cycle cannot recurse indefinitely.
    source_header = toml(source / 'registration.toml')
    need('import_manifest_file' not in source_header, 'Chained import origin forbidden')
    origin = registration(source)
    need(origin['_sha256'] == manifest.get('source_registration_sha256') and
         sha(source / 'preparation.json') == manifest.get('source_preparation_sha256') and
         sha(source / 'case-plan.toml') == manifest.get('source_case_plan_sha256') and
         origin['source_commit'] == manifest.get('source_source_commit') and
         origin.get('acquisition_mode', 'native') == manifest.get('source_acquisition_mode') == 'native',
         'Import origin registration/preparation identity differs')
    need([x['sha256'] for x in origin['capture_files']] == [x['sha256'] for x in r['capture_files']],
         'Import and continuation physical captures differ')
    for label in ('project', 'package', 'configs'):
        def relative_pins(entries, root):
            root = Path(root)
            return {(str(Path(entry['path']).relative_to(root)), entry['sha256'], entry['bytes'])
                    for entry in entries if Path(entry['path']).is_relative_to(root)}
        old_pins = relative_pins(origin['source_files'], source / 'frozen' / label)
        new_pins = relative_pins(r['source_files'], output / 'frozen' / label)
        need(old_pins and old_pins == new_pins, 'Import execution inputs differ: ' + label)
    plan = {case['case_id']: case for case in all_cases()}
    entries = manifest.get('cases')
    need(type(entries) is list and type(manifest.get('imported_case_count')) is int and
         manifest['imported_case_count'] == len(entries), 'Import case count differs')
    need(all(type(entry) is dict and type(entry.get('case_id')) is str for entry in entries),
         'Import case entry malformed')
    ids = [entry.get('case_id') for entry in entries]
    need(len(ids) == len(set(ids)) and all(case_id in plan for case_id in ids),
         'Duplicate or foreign import case')
    need(source_complete_ids(source) == set(ids), 'Origin completed-case snapshot changed')
    result = {}
    for entry in entries:
        case_id = entry['case_id']
        directory = source / 'cases' / case_id
        marker = directory / 'complete.toml'
        need(sha(marker) == entry.get('marker_sha256') and
             toml(marker).get('artifacts') == entry.get('artifacts'), 'Imported completion marker changed')
        rows = completed_case(source, plan[case_id], origin['_sha256'])
        need(rows is not None, 'Imported completed case is missing')
        need(sha(marker) == entry['marker_sha256'], 'Imported completion changed during validation')
        result[case_id] = [dict(row, origin_run_root=str(source), origin_run_sha256=origin['_sha256'],
                               origin_complete_sha256=entry['marker_sha256'],
                               imported_into_registration_sha256=r['_sha256']) for row in rows]
    return result


def validate_gate_report(report, r):
    need(r.get('acquisition_mode', 'native') == 'speed01', 'Exactness gate is only for speed01')
    need(report.get('schema_version') == 1 and report.get('status') == 'passed',
         'Speed01 exactness report did not pass')
    need(report.get('registration_sha256') == r['_sha256'] and
         report.get('acquisition_sha256') == r['acquisition_sha256'] and
         report.get('gate_script_sha256') == r['gate_script_sha256'],
         'Speed01 exactness report source pins differ')
    need(all(report.get(key) is True for key in GATE_CHECKS), 'Speed01 exactness equality check missing/false')
    cases = report.get('comparison_case_ids')
    plan = {case['case_id']: case for case in all_cases()}
    need(type(cases) is list and len(cases) >= 6 and len(cases) == len(set(cases)) and
         all(case_id in plan for case_id in cases), 'Speed01 gate needs at least six distinct registered cases')
    need({plan[case_id]['pilot'] for case_id in cases} == set(PILOTS) and
         {plan[case_id]['hydrophone'] for case_id in cases} == {1, 2, 3},
         'Speed01 gate must cover all six pilots and three hydrophones')
    if 'import_manifest_file' in r:
        manifest = json.loads(regular(r['import_manifest_file']).read_text())
        need(report.get('source_registration_sha256') == manifest['source_registration_sha256'],
             'Speed01 gate origin registration differs')


def check_gate_artifacts(output, report, report_sha256=None):
    """Authenticate the gate's retained execution evidence, not just flags."""
    directory = Path(output).absolute() / 'speed01-gate'
    canonical_report = directory / 'report.json'
    canonical_sha = sha(canonical_report)
    if report_sha256 is None:
        report_sha256 = canonical_sha
    need(report_sha256 == canonical_sha and json.loads(regular(canonical_report).read_text()) == report,
         'Speed01 canonical gate report differs')
    for filename, key in (('result.toml', 'result_sha256'), ('cases.toml', 'case_list_sha256'),
                          ('started.json', 'started_sha256')):
        need(sha(directory / filename) == report.get(key), 'Speed01 gate artifact pin differs: ' + filename)
    started = json.loads(regular(directory / 'started.json').read_text())
    need(type(report.get('source_registration_sha256')) is str and
         re.fullmatch('[0-9a-f]{64}', report['source_registration_sha256']) is not None and
         started.get('status') == 'started' and started.get('automatic_retry') is False and
         all(started.get(key) == report.get(key) for key in
             ('registration_sha256', 'source_registration_sha256', 'gate_script_sha256', 'case_list_sha256')),
         'Speed01 gate execution source pins differ')
    terminal = json.loads(regular(directory / 'terminal.json').read_text())
    need(terminal.get('status') == 'passed' and type(terminal.get('exit_code')) is int and
         terminal['exit_code'] == 0 and terminal.get('automatic_retry') is False and
         terminal.get('report_sha256') == report_sha256, 'Speed01 gate terminal proof differs')
    result = toml(directory / 'result.toml')
    ids = report.get('comparison_case_ids')
    need(type(ids) is list and type(report.get('comparison_cases')) is int and
         report['comparison_cases'] == len(ids) and result.get('comparison_cases') == len(ids) and
         result.get('comparison_case_ids') == ids and result.get('schema_version') == 1 and
         result.get('status') == 'passed' and all(result.get(key) is True for key in GATE_CHECKS) and
         result.get('registration_sha256') == report.get('registration_sha256') and
         result.get('source_registration_sha256') == report.get('source_registration_sha256') and
         all(report.get(key) == value for key, value in result.items()), 'Speed01 gate result/report differs')
    plan = {case['case_id']: case for case in all_cases()}
    selected = toml(directory / 'cases.toml').get('cases')
    need(type(selected) is list and all(case_id in plan for case_id in ids) and
         selected == [plan[case_id] for case_id in ids], 'Speed01 gate executed case list differs')
    rows = result.get('cases')
    need(type(rows) is list and all(type(row) is dict for row in rows) and
         [row.get('case_id') for row in rows] == ids, 'Speed01 gate saved-state coverage differs')
    for row in rows:
        need(sha(directory / 'cases' / (row['case_id'] + '.jls')) == row.get('state_sha256'),
             'Speed01 gate case saved-state hash differs: ' + row['case_id'])


def check_gate(output, r):
    if r.get('acquisition_mode', 'native') == 'native':
        return
    output = Path(output)
    report_path = output / 'speed01-gate.json'
    acceptance = json.loads(regular(output / 'gate-acceptance.json').read_text())
    need(acceptance.get('schema_version') == 1 and acceptance.get('status') == 'accepted' and
         acceptance.get('registration_sha256') == r['_sha256'] and
         acceptance.get('report_sha256') == sha(report_path), 'Speed01 gate acceptance pin differs')
    report = json.loads(regular(report_path).read_text())
    validate_gate_report(report, r)
    check_gate_artifacts(output, report, sha(report_path))


def accept_gate(args):
    output = Path(args.output).absolute()
    r = registration(output)
    source = regular(args.report)
    payload = source.read_bytes()
    report = json.loads(payload)
    validate_gate_report(report, r)
    check_gate_artifacts(output, report, hashlib.sha256(payload).hexdigest())
    target = output / 'speed01-gate.json'
    write_new(target, payload)
    save_new(output / 'gate-acceptance.json', dict(schema_version=1, status='accepted', accepted_utc=utc(),
             registration_sha256=r['_sha256'], report_sha256=sha(target)))
    check_gate(output, r)
    print(json.dumps(dict(status='accepted', report_sha256=sha(target), registration_sha256=r['_sha256'])))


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
    result = imported_completed(output, r)
    for case in all_cases():
        if case['case_id'] in result:
            need(not (Path(output) / 'cases' / case['case_id']).exists(),
                 'Imported case was also recomputed in continuation: ' + case['case_id'])
            continue
        score = completed_case(output, case, r['_sha256'])
        if score is not None:
            result[case['case_id']] = score
    return result


def status(output, r, phase, completed_map=None):
    cases = all_cases()
    if completed_map is None:
        completed_map = collect_completed(output, r)
    else:
        imported = imported_completed(output, r)
        for case_id, origin_rows in imported.items():
            need(completed_map.get(case_id) == origin_rows, 'Status imported result identity differs')
            need(not (Path(output) / 'cases' / case_id).exists(), 'Imported case has duplicate local result')
    rows = []
    for case in cases:
        for row in completed_map.get(case['case_id'], []):
            rows.append(dict(case, **{k: v for k, v in row.items() if k not in case}))
    completed = len(completed_map)
    value = dict(schema_version=1, status='complete' if completed == len(cases) else phase,
                 updated_utc=utc(), registration_sha256=r['_sha256'], completed_inputs=completed,
                 completed_decodes=2 * completed, total_inputs=len(cases), total_decodes=2 * len(cases),
                 automatic_retry=False, historical_sample_identity_verified=False)
    if 'import_manifest_file' in r:
        imported_count = sum(any(row.get('imported_into_registration_sha256') == r['_sha256']
                                 for row in rows) for rows in completed_map.values())
        value.update(imported_inputs=imported_count, imported_decodes=2 * imported_count,
                     new_inputs=completed-imported_count, new_decodes=2*(completed-imported_count))
    if r.get('acquisition_mode', 'native') == 'speed01':
        accepted = (Path(output) / 'gate-acceptance.json').exists()
        if accepted:
            check_gate(output, r)
        value.update(acquisition_mode='speed01', exactness_gate='accepted' if accepted else 'pending')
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
        check_gate(output, r)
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
    prep.add_argument('--import-run', help='Authenticate completed native-origin cases without copying/relabeling them')
    prep.add_argument('--acquisition', choices=ACQUISITION_MODES, default='native')
    gate = sub.add_parser('accept-gate')
    gate.add_argument('--output', required=True)
    gate.add_argument('--report', required=True)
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
    elif args.action == 'accept-gate':
        accept_gate(args)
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
