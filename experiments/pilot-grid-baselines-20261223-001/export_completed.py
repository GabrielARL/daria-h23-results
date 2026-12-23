#!/usr/bin/env python3
"""Export complete extra-pilot pooled points; verify exports without local runs.

The offline check authenticates recorded receipts and recomputes aggregates.
It does not reconstruct signals, deserialize saved states or repeat decoding.
"""
import argparse
import csv
import datetime
import gzip
import hashlib
import importlib.util
import io
import json
import math
from pathlib import Path
import re
import sys
import tarfile
import tomllib

sys.dont_write_bytecode = True
PILOTS = ('p07', 'p10', 'p12', 'p18', 'p20', 'p22')
SNRS = (10, 20, 30)
RECEIVERS = ('standard_ofdm', 'partial_fft')
PAYLOAD_BITS = dict(zip(PILOTS, (1824, 1514, 1314, 694, 494, 294)))
ARTIFACTS = ('input.toml', 'standard_ofdm.toml', 'partial_fft.toml', 'complete.toml')
SAMPLE_IDENTITY = 'deterministic_grid_reconstruction_no_archived_grid_sample_hashes'


def need(value, message):
    if not value:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read(path):
    path = Path(path).absolute()
    need(path.is_file() and not any(p.is_symlink() for p in (path, *path.parents)),
         'Missing or symlinked artifact: ' + str(path))
    before = path.stat()
    data = path.read_bytes()
    after = path.stat()
    need((before.st_ino, before.st_size, before.st_mtime_ns) ==
         (after.st_ino, after.st_size, after.st_mtime_ns), 'Artifact changed while reading')
    return data


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + '\n').encode()


def cases():
    return [dict(case_id=f'{p}-snr{s:02d}-red{r}-h{h}-f{f:02d}', configuration='n1024-'+p,
                 pilot=p, hydrophone=h, red=r, snr_db=s, frame=f, N=1024, rate='1/4',
                 bp_iteration_limit=8, payload_bits=PAYLOAD_BITS[p])
            for p in PILOTS for h in range(1, 4) for r in range(1, 5)
            for f in range(1, 48) for s in SNRS]


def select_complete(observed):
    need(type(observed) is list and len(observed) == len(set(observed)), 'Duplicate observed case ID')
    plan = cases()
    known = {c['case_id'] for c in plan}
    need(set(observed) <= known, 'Observed case outside experiment')
    groups, selected, available = [], set(), set(observed)
    for pilot in PILOTS:
        for snr in SNRS:
            expected = {c['case_id'] for c in plan if c['pilot'] == pilot and c['snr_db'] == snr}
            if expected <= available:
                need(len(expected) == 564, 'Unexpected pooled population')
                groups.append((pilot, snr))
                selected.update(expected)
    return groups, [c['case_id'] for c in plan if c['case_id'] in selected]


def csv_bytes(rows):
    need(rows, 'No rows to export')
    fields = sorted({key for row in rows for key in row})
    stream = io.StringIO(newline='')
    writer = csv.DictWriter(stream, fieldnames=fields, lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)
    return stream.getvalue().encode()


def coverage_rows(observed):
    available = set(observed)
    plan = cases()
    return [dict(receiver=receiver, pilot=pilot, snr_db=snr, expected_frames=564,
                 available_frames=count,
                 status=('complete' if count == 564 else 'partial' if count else 'not_run'),
                 payload_errors='', payload_bits='', ber='', correct_payload_bits_per_second='')
            for pilot in PILOTS for snr in SNRS
            for count in [sum(c['case_id'] in available for c in plan
                              if c['pilot'] == pilot and c['snr_db'] == snr)]
            for receiver in RECEIVERS]


def aggregates(rows):
    need(len(rows) == len({(row['case_id'], row['receiver']) for row in rows}), 'Duplicate receiver/frame row')
    pooled, cells = [], []
    for receiver in RECEIVERS:
        for pilot in PILOTS:
            for snr in SNRS:
                group = [r for r in rows if (r['receiver'], r['pilot'], r['snr_db']) == (receiver, pilot, snr)]
                if not group:
                    continue
                need(len(group) == 564 and len({r['case_id'] for r in group}) == 564,
                     'Pooled point lacks exactly 564 distinct frames')
                errors = sum(r['payload_errors'] for r in group)
                bits = sum(r['payload_bits'] for r in group)
                seconds = sum(r['frame_seconds'] for r in group)
                correct = sum(r['payload_bits'] for r in group if r['exact_payload'])
                pooled.append(dict(receiver=receiver, pilot=pilot, pilot_percent=int(pilot[1:]),
                    snr_db=snr, N=1024, rate='1/4', status='complete', completed_frames=564,
                    expected_frames=564, payload_errors=errors, payload_bits=bits, ber=errors/bits,
                    exact_frames=sum(r['exact_payload'] for r in group),
                    strict_accepted_frames=sum(r['strict_accepted'] for r in group),
                    correct_payload_bits=correct, transmitted_seconds=seconds,
                    correct_payload_bits_per_second=correct/seconds))
                for h in range(1, 4):
                    for red in range(1, 5):
                        cell = [r for r in group if r['hydrophone'] == h and r['red'] == red]
                        need(len(cell) == 47 and {r['frame'] for r in cell} == set(range(1, 48)),
                             'Condition lacks exactly frames 1--47')
                        eb, pb = sum(r['payload_errors'] for r in cell), sum(r['payload_bits'] for r in cell)
                        cells.append(dict(receiver=receiver, pilot=pilot, snr_db=snr, hydrophone=h, red=red,
                            status='complete', completed_frames=47, expected_frames=47,
                            payload_errors=eb, payload_bits=pb, ber=eb/pb,
                            exact_frames=sum(r['exact_payload'] for r in cell),
                            strict_accepted_frames=sum(r['strict_accepted'] for r in cell)))
    return pooled, cells


def check_case_bytes(raw, case, origin, state, registration):
    marker = tomllib.loads(raw['complete.toml'].decode())
    need(marker.get('schema_version') == 1 and marker.get('status') == 'complete' and
         marker.get('case_id') == case['case_id'] and marker.get('run_sha256') == origin['run_sha256'],
         'Completion marker identity differs')
    expected = {'input.toml', 'state.jls', 'standard_ofdm.toml', 'partial_fft.toml'}
    need(set(marker.get('artifacts', {})) == expected, 'Completion artifact set differs')
    for name in ARTIFACTS[:-1]:
        need(digest(raw[name]) == marker['artifacts'][name], 'Receipt/input artifact hash differs: '+name)
    inp = tomllib.loads(raw['input.toml'].decode())
    need(inp.get('case_id') == case['case_id'] and inp.get('run_sha256') == origin['run_sha256'] and
         all(inp.get(key) == value for key, value in case.items()), 'Input coordinates/run differ')
    geometry = inp.get('geometry', {})
    need(geometry.get('fs') == 9600.0 and geometry.get('packet_samples') == 9600 and
         inp.get('sample_identity_basis') == SAMPLE_IDENTITY, 'Input duration or identity basis differs')
    need(inp.get('capture_sha256') == registration['capture_files'][case['red']-1]['sha256'],
         'Input capture pin differs')
    need(state['case_id'] == case['case_id'] and state['origin_run_id'] == origin['run_id'] and
         state['run_sha256'] == origin['run_sha256'] and
         state['sha256'] == marker['artifacts']['state.jls'] and
         state['completion_marker_sha256'] == digest(raw['complete.toml']), 'State manifest links differ')
    need(type(state.get('bytes')) is int and state['bytes'] > 0 and
         all(type(state.get(key)) is str and re.fullmatch('[0-9a-f]{64}', state[key])
             for key in ('sha256', 'completion_marker_sha256', 'run_sha256', 'continuation_run_sha256')),
         'State manifest hashes/size invalid')
    rows = []
    for receiver in RECEIVERS:
        name = receiver+'.toml'
        row = tomllib.loads(raw[name].decode())
        need(row.get('schema_version') == 1 and row.get('status') == 'complete' and
             row.get('numerical_status') == 'passed' and row.get('receiver') == receiver and
             row.get('run_sha256') == origin['run_sha256'] and
             all(row.get(key) == value for key, value in case.items()), 'Receiver receipt identity differs')
        need(row.get('input_sha256') == digest(raw['input.toml']) and
             row.get('state_sha256') == state['sha256'] and row.get('saved_state_readback_exact') is True,
             'Receiver state/input/readback binding differs')
        need(type(row.get('payload_errors')) is int and 0 <= row['payload_errors'] <= row['payload_bits'] and
             row.get('exact_payload') is (row['payload_errors'] == 0) and
             all(type(row.get(k)) is bool for k in ('strict_accepted', 'crc_valid', 'known_bits_valid')) and
             type(row.get('syndrome')) is int and row['syndrome'] >= 0 and
             type(row.get('decoder_iterations')) is int and 0 <= row['decoder_iterations'] <= 8,
             'Receiver scoring fields invalid')
        rows.append(dict(row, origin_run_id=origin['run_id'], origin_run_root=origin['local_root'],
            origin_run_sha256=origin['run_sha256'], origin_acquisition_mode=origin['acquisition_mode'],
            origin_complete_sha256=digest(raw['complete.toml']), receipt_sha256=digest(raw[name]),
            archive_prefix=state['archive_prefix'], frame_seconds=1.0,
            imported_into_registration_sha256=state['continuation_run_sha256'] if origin['imported'] else ''))
    return rows


def validation_summary(states, rows, pooled, cells):
    return dict(schema_version=1, status='passed', selected_inputs=len(states),
        selected_receiver_receipts=len(rows), local_selected_state_hashes_verified=len(states),
        input_receipts_and_markers_verified=len(states), complete_pooled_points=len(pooled),
        complete_condition_cells=len(cells), state_deserialization_or_rescoring_in_export=False,
        raw_captures_or_states_included=False)


def check_public_gate(output, origin, reg, reference_sha):
    base = output/'evidence/runs'/origin['run_id']
    report_data = read(base/'speed01-gate.json')
    report = json.loads(report_data)
    acceptance = json.loads(read(base/'gate-acceptance.json'))
    need(acceptance.get('status') == 'accepted' and acceptance.get('registration_sha256') == origin['run_sha256'] and
         acceptance.get('report_sha256') == digest(report_data) and
         read(base/'speed01-gate/report.json') == report_data, 'Public gate acceptance/report links differ')
    need(report.get('status') == 'passed' and report.get('registration_sha256') == origin['run_sha256'] and
         report.get('source_registration_sha256') == reference_sha and
         report.get('acquisition_sha256') == reg.get('acquisition_sha256') and
         report.get('gate_script_sha256') == reg.get('gate_script_sha256') and
         all(report.get(key) is True for key in ('input_hashes_equal', 'acquisition_samples_equal',
             'acquisition_diagnostics_equal', 'decoded_states_equal', 'payload_scores_equal')),
         'Public gate identity/equality attestations differ')
    directory = base/'speed01-gate'
    for name, key in (('result.toml', 'result_sha256'), ('started.json', 'started_sha256'),
                       ('cases.toml', 'case_list_sha256')):
        need(digest(read(directory/name)) == report.get(key), 'Public gate artifact link differs: '+name)
    started = json.loads(read(directory/'started.json'))
    terminal = json.loads(read(directory/'terminal.json'))
    need(started.get('status') == 'started' and started.get('automatic_retry') is False and
         all(started.get(key) == report.get(key) for key in
             ('registration_sha256', 'source_registration_sha256', 'gate_script_sha256', 'case_list_sha256')) and
         terminal.get('status') == 'passed' and type(terminal.get('exit_code')) is int and terminal['exit_code'] == 0 and
         terminal.get('automatic_retry') is False and terminal.get('report_sha256') == digest(report_data),
         'Public gate start/terminal proof differs')
    result = tomllib.loads(read(directory/'result.toml').decode())
    ids = report.get('comparison_case_ids')
    plan = {case['case_id']: case for case in cases()}
    need(type(ids) is list and len(ids) >= 6 and len(ids) == len(set(ids)) and set(ids) <= set(plan) and
         report.get('comparison_cases') == len(ids) and result.get('comparison_case_ids') == ids and
         result.get('comparison_cases') == len(ids) and all(report.get(key) == val for key, val in result.items()) and
         {plan[key]['pilot'] for key in ids} == set(PILOTS) and
         {plan[key]['hydrophone'] for key in ids} == {1, 2, 3} and
         tomllib.loads(read(directory/'cases.toml').decode())['cases'] == [plan[key] for key in ids],
         'Public gate result/coverage differs')
    need(json.loads(read(output/'evidence/gate-state-manifest.json')) == result.get('cases') and
         [row.get('case_id') for row in result.get('cases', [])] == ids and
         all(type(row.get('state_sha256')) is str and re.fullmatch('[0-9a-f]{64}', row['state_sha256'])
             for row in result.get('cases', [])), 'Public gate saved-state hash attestations differ')


def load_controller(run):
    path = Path(run) / 'frozen/implementation/controller.py'
    read(path)
    spec = importlib.util.spec_from_file_location('frozen_baseline_export_controller', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def export(run, output):
    run, output = Path(run).absolute(), Path(output).absolute()
    need(not output.exists(), 'Use a fresh export directory')
    need(output != run and run not in output.parents and output not in run.parents,
         'Export must be separate from execution root')
    started = datetime.datetime.now(datetime.timezone.utc).isoformat()
    C = load_controller(run)
    registration = C.registration(run)
    C.check_gate(run, registration)
    need(registration.get('acquisition_mode') == 'speed01', 'Expected authenticated SPEED-01 continuation')
    imports = json.loads(read(registration['import_manifest_file']))
    source = Path(imports['source_run_root'])
    old = C.registration(source)
    origins = {old['_sha256']: dict(run_id=source.name, run_sha256=old['_sha256'], local_root=str(source),
                                    acquisition_mode='native', imported=True),
               registration['_sha256']: dict(run_id=run.name, run_sha256=registration['_sha256'],
                    local_root=str(run), acquisition_mode='speed01', imported=False)}
    origin_cases = {item['case_id']: old['_sha256'] for item in imports['cases']}
    plan = cases()
    need(plan == C.all_cases(), 'Exporter and frozen case plans differ')
    for case in plan:
        directory = run / 'cases' / case['case_id']
        if (directory / 'complete.toml').exists():
            need(case['case_id'] not in origin_cases, 'Duplicate imported/local completion')
            marker = tomllib.loads(read(directory / 'complete.toml').decode())
            need(marker.get('status') == 'complete' and marker.get('schema_version') == 1 and
                 marker.get('run_sha256') == registration['_sha256'] and marker.get('case_id') == case['case_id'],
                 'Observed completion marker header differs')
            origin_cases[case['case_id']] = registration['_sha256']
    observed = [case['case_id'] for case in plan if case['case_id'] in origin_cases]
    groups, selected = select_complete(observed)
    need(selected, 'No complete pooled point is available')
    selected_set, members, rows, states = set(selected), {}, [], []
    for case in plan:
        if case['case_id'] not in selected_set:
            continue
        origin = origins[origin_cases[case['case_id']]]
        root = Path(origin['local_root'])
        C.completed_case(root, case, origin['run_sha256'])
        directory = root / 'cases' / case['case_id']
        raw = {name: read(directory / name) for name in ARTIFACTS}
        marker = tomllib.loads(raw['complete.toml'].decode())
        prefix = origin['run_id']+'/'+case['case_id']
        state = dict(case_id=case['case_id'], origin_run_id=origin['run_id'], run_sha256=origin['run_sha256'],
            local_state_path=str(directory / 'state.jls'), bytes=(directory / 'state.jls').stat().st_size,
            sha256=marker['artifacts']['state.jls'], completion_marker_sha256=digest(raw['complete.toml']),
            archive_prefix=prefix, continuation_run_sha256=registration['_sha256'])
        rows.extend(check_case_bytes(raw, case, origin, state, old if origin['imported'] else registration))
        states.append(state)
        members.update({prefix+'/'+name: data for name, data in raw.items()})
    output.mkdir(parents=True)
    files = {}
    for origin in origins.values():
        root = Path(origin['local_root'])
        base = 'evidence/runs/'+origin['run_id']+'/'
        names = ['registration.toml', 'preparation.json', 'case-plan.toml', 'preflight.json',
                 'import-manifest.json', 'gate-acceptance.json', 'speed01-gate.json',
                 'speed01-gate/report.json', 'speed01-gate/result.toml', 'speed01-gate/started.json',
                 'speed01-gate/terminal.json', 'speed01-gate/cases.toml']
        names += ['frozen/configs/n1024-'+pilot+'.toml' for pilot in PILOTS]
        for name in names:
            if (root / name).exists():
                files[base+name] = read(root / name)
    gate_result = tomllib.loads(read(run / 'speed01-gate/result.toml').decode())
    files['evidence/gate-state-manifest.json'] = json_bytes(gate_result['cases'])
    pooled, cells = aggregates(rows)
    snapshot = dict(schema_version=1, status='complete_points_partial_campaign',
        run_id=run.name, run_sha256=registration['_sha256'], source_commit=registration['source_commit'],
        export_started_utc=started, export_verified_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        total_input_cases=len(plan), observed_case_ids=observed, selected_case_ids=selected,
        observed_inputs=len(observed), selected_inputs=len(selected), selected_receiver_rows=len(rows),
        excluded_observed_inputs=len(observed)-len(selected), complete_pooled_points=len(pooled),
        complete_pilot_snr_groups=[dict(pilot=p, snr_db=s) for p, s in groups], origins=list(origins.values()),
        historical_sample_identity_verified=False, sample_identity_basis=SAMPLE_IDENTITY,
        selection='Only exact complete 564-frame populations; preflights make this a non-prefix snapshot',
        full_saved_states_included=False, local_selected_state_hashes_verified=len(states),
        export_deserialized_states_or_rescored=False,
        public_verification_scope='Sealed receipt/metadata hashes and aggregate recomputation; no numerical replay or local saved-state availability claim',
        observed_count_scope='Imported cases authenticated; local observed marker headers checked; excluded local saved states not rehashed',
        source_controller_sha256=digest(read(run/'frozen/implementation/controller.py')),
        exporter_sha256=digest(read(__file__)))
    files.update({'frames.csv': csv_bytes(rows), 'pooled.csv': csv_bytes(pooled), 'cells.csv': csv_bytes(cells),
                  'coverage.csv': csv_bytes(coverage_rows(observed)), 'snapshot.json': json_bytes(snapshot),
                  'state-manifest.json': json_bytes(states),
                  'validation.json': json_bytes(validation_summary(states, rows, pooled, cells))})
    archive = io.BytesIO()
    with gzip.GzipFile(filename='', mode='wb', fileobj=archive, mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode='w') as tar:
            for name, data in sorted(members.items()):
                info = tarfile.TarInfo(name)
                info.size, info.mode, info.mtime = len(data), 0o644, 0
                tar.addfile(info, io.BytesIO(data))
    files['receipts.tar.gz'] = archive.getvalue()
    for name, data in files.items():
        destination = output/name
        destination.parent.mkdir(parents=True, exist_ok=True)
        with destination.open('xb') as stream:
            stream.write(data)
    seal = dict(schema_version=1, files={name: dict(bytes=len(data), sha256=digest(data))
                                       for name, data in sorted(files.items())})
    (output/'SHA256.json').write_bytes(json_bytes(seal))
    verify_export(output)
    return snapshot


def verify_export(output):
    output = Path(output).absolute()
    seal = json.loads(read(output/'SHA256.json'))
    need(seal.get('schema_version') == 1 and type(seal.get('files')) is dict, 'Seal schema differs')
    paths = list(output.rglob('*'))
    need(not any(p.is_symlink() for p in paths), 'Symlink in export inventory')
    actual = {p.relative_to(output).as_posix() for p in paths if p.is_file() and p != output/'SHA256.json'}
    need(actual == set(seal['files']), 'Export inventory differs')
    for name, pin in seal['files'].items():
        need(not Path(name).is_absolute() and '..' not in Path(name).parts, 'Unsafe sealed path')
        data = read(output/name)
        need(len(data) == pin['bytes'] and digest(data) == pin['sha256'], 'Export file hash differs: '+name)
    snapshot = json.loads(read(output/'snapshot.json'))
    need(snapshot.get('schema_version') == 1 and snapshot.get('status') == 'complete_points_partial_campaign' and
         snapshot.get('full_saved_states_included') is False and
         snapshot.get('export_deserialized_states_or_rescored') is False, 'Snapshot verification boundary differs')
    observed, selected = snapshot['observed_case_ids'], snapshot['selected_case_ids']
    groups, expected_selected = select_complete(observed)
    need(selected == expected_selected and snapshot['selected_inputs'] == len(selected) and
         snapshot['observed_inputs'] == len(observed) and snapshot['total_input_cases'] == 10152 and
         snapshot['excluded_observed_inputs'] == len(observed)-len(selected) and
         snapshot['historical_sample_identity_verified'] is False and
         snapshot['sample_identity_basis'] == SAMPLE_IDENTITY, 'Snapshot coverage/boundary differs')
    origin_map = {origin['run_id']: origin for origin in snapshot['origins']}
    need(len(origin_map) == 2, 'Origin run set differs')
    registrations = {}
    for run_id, origin in origin_map.items():
        base = output/'evidence/runs'/run_id
        data = read(base/'registration.toml')
        need(digest(data) == origin['run_sha256'], 'Original registration hash differs')
        reg = tomllib.loads(data.decode())
        preparation = json.loads(read(base/'preparation.json'))
        need(reg['run_id'] == run_id and reg['N'] == 1024 and reg['rate'] == '1/4' and
             reg['decoder_iterations'] == 8 and
             preparation['registration_sha256'] == origin['run_sha256'] and
             preparation['case_plan_sha256'] == digest(read(base/'case-plan.toml')) and
             tomllib.loads(read(base/'case-plan.toml').decode())['cases'] == cases(),
             'Original registration/preparation/case plan differs')
        registrations[run_id] = reg
        need(origin['acquisition_mode'] == reg.get('acquisition_mode', 'native') and
             origin['imported'] is (reg.get('acquisition_mode', 'native') == 'native'), 'Origin acquisition/import identity differs')
    continuation = [origin for origin in origin_map.values() if not origin['imported']]
    native = [origin for origin in origin_map.values() if origin['imported']]
    need(len(continuation) == len(native) == 1 and continuation[0]['acquisition_mode'] == 'speed01' and
         continuation[0]['run_id'] == snapshot['run_id'] and continuation[0]['run_sha256'] == snapshot['run_sha256'] and
         registrations[continuation[0]['run_id']]['source_commit'] == snapshot['source_commit'],
         'Snapshot continuation run/source identity differs')
    continuation, native = continuation[0], native[0]
    reg = registrations[continuation['run_id']]
    controller = [entry for entry in reg['source_files']
                  if entry['path'] == reg['implementation_root']+'/controller.py']
    need(len(controller) == 1 and controller[0]['sha256'] == snapshot['source_controller_sha256'],
         'Snapshot frozen-controller pin differs')
    manifest_data = read(output/'evidence/runs'/continuation['run_id']/'import-manifest.json')
    manifest = json.loads(manifest_data)
    native_base = output/'evidence/runs'/native['run_id']
    need(digest(manifest_data) == reg.get('import_manifest_sha256') and manifest.get('schema_version') == 1 and
         manifest.get('status') == 'authenticated_import' and manifest.get('source_run_root') == native['local_root'] and
         manifest.get('source_registration_sha256') == native['run_sha256'] and
         manifest.get('source_preparation_sha256') == digest(read(native_base/'preparation.json')) and
         manifest.get('source_case_plan_sha256') == digest(read(native_base/'case-plan.toml')) and
         manifest.get('source_source_commit') == registrations[native['run_id']]['source_commit'] and
         manifest.get('source_acquisition_mode') == 'native', 'Public import lineage differs')
    import_entries = {entry['case_id']: entry for entry in manifest['cases']}
    need(len(import_entries) == len(manifest['cases']) == manifest.get('imported_case_count') and
         set(import_entries) <= set(observed), 'Public import population differs')
    check_public_gate(output, continuation, reg, native['run_sha256'])
    states = json.loads(read(output/'state-manifest.json'))
    need([state['case_id'] for state in states] == selected and
         snapshot['local_selected_state_hashes_verified'] == len(states), 'State-manifest coverage differs')
    members = {}
    with tarfile.open(fileobj=io.BytesIO(read(output/'receipts.tar.gz')), mode='r:gz') as tar:
        for member in tar:
            need(member.isfile() and not member.name.startswith('/') and '..' not in Path(member.name).parts and
                 member.name not in members and not member.name.endswith('.jls'), 'Unsafe/duplicate archive member')
            members[member.name] = tar.extractfile(member).read()
    expected_members = {state['archive_prefix']+'/'+name for state in states for name in ARTIFACTS}
    need(set(members) == expected_members, 'Receipt archive population differs')
    plan = {case['case_id']: case for case in cases()}
    rows = []
    for state in states:
        origin = origin_map[state['origin_run_id']]
        need(state['archive_prefix'] == origin['run_id']+'/'+state['case_id'] and
             state['continuation_run_sha256'] == snapshot['run_sha256'], 'State origin prefix differs')
        raw = {name: members[state['archive_prefix']+'/'+name] for name in ARTIFACTS}
        if origin['imported']:
            entry = import_entries.get(state['case_id'])
            need(entry is not None and entry['marker_sha256'] == digest(raw['complete.toml']) and
                 entry['artifacts'] == tomllib.loads(raw['complete.toml'].decode())['artifacts'],
                 'Published native case import links differ')
        else:
            need(state['case_id'] not in import_entries, 'Imported case relabelled as new continuation result')
        reg = registrations[origin['run_id']]
        inp = tomllib.loads(raw['input.toml'].decode())
        config = output/'evidence/runs'/origin['run_id']/'frozen/configs'/(plan[state['case_id']]['configuration']+'.toml')
        need(inp['configuration_sha256'] == digest(read(config)), 'Published configuration pin differs')
        rows.extend(check_case_bytes(raw, plan[state['case_id']], origin, state, reg))
    pooled, cells = aggregates(rows)
    need(json.loads(read(output/'validation.json')) == validation_summary(states, rows, pooled, cells),
         'Published validation counters differ')
    need(snapshot['selected_receiver_rows'] == len(rows) and snapshot['complete_pooled_points'] == len(pooled) and
         snapshot['complete_pilot_snr_groups'] == [dict(pilot=p, snr_db=s) for p, s in groups],
         'Snapshot totals differ')
    for name, expected in [('frames.csv', rows), ('pooled.csv', pooled), ('cells.csv', cells),
                           ('coverage.csv', coverage_rows(observed))]:
        need(read(output/name) == csv_bytes(expected), 'Public aggregate/row recomputation differs: '+name)
    return dict(status='passed', selected_inputs=len(states), receiver_rows=len(rows),
                complete_pooled_points=len(pooled), numerical_replay=False, local_states_verified_offline=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', type=Path)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--verify', type=Path)
    args = parser.parse_args()
    need((args.verify is not None and args.run is None and args.output is None) or
         (args.verify is None and args.run is not None and args.output is not None),
         'Use --run RUN --output FRESHDIR or --verify EXPORTDIR')
    print(json.dumps(verify_export(args.verify) if args.verify else export(args.run, args.output), indent=2))


if __name__ == '__main__':
    main()
