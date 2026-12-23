#!/usr/bin/env python3
"""Split an authenticated stopped fresh-input remainder; never launch a receiver."""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import csv
import hashlib
import io
import json
from pathlib import Path
import re
import zipfile

try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib

ROOT = Path(__file__).resolve().parent
QUEUE_ID = 'PAYLOAD-PILOT-FILL-3HOSTS-20261224-001'
PARENT_RUN = 'payload-pilot-fill-20261223-002'
PARENT_REGISTRATION_SHA = '3b78bca7c315aeeb1a41d01f0e9f112b95d379cf1c12e0a3b1137f932ad703e0'
PARENT_CASE_PLAN_SHA = '3d9109cd637263e56816dd310ab6d3a1c531f22a649496c0f9008156f56f2123'
HOSTS = (('thinkpad', 'gabiel-ThinkPad-L440'),
         ('biiaja2', 'DESKTOP-BIIAJA2'), ('acer', 'DESKTOP-S3CP09N'))
RECEIVERS = ('standard_ofdm', 'partial_fft')
CASE_FIELDS = ('case_id', 'configuration', 'pilot', 'hydrophone', 'red', 'snr_db',
               'frame', 'N', 'rate', 'bp_iteration_limit', 'payload_bits')
INTEGER_FIELDS = {'hydrophone', 'red', 'snr_db', 'frame', 'N', 'bp_iteration_limit', 'payload_bits'}
EVIDENCE = ('checkpoint.json', 'checkpoint_cases.json', 'parent_case_plan.toml',
            'parent_registration.toml')
STATE = 'queued_pending_portable_consumer_and_host_gates'
HELD = 5687
ADMITTED = 23688
HASH = re.compile(r'[0-9a-f]{64}\Z')
EXCLUDED_DIRS = {'__pycache__', '.pytest_cache', 'acknowledgements', 'host-acks', 'acks'}
PHYSICAL_SUFFIXES = {'.jls', '.wav', '.flac', '.mat', '.npz', '.npy', '.h5', '.hdf5'}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True) + '\n').encode()


def local_bytes(root, relative):
    relative = Path(relative)
    need(not relative.is_absolute() and '..' not in relative.parts, 'Unsafe relative evidence path')
    path = root / relative
    need(path.is_file() and not path.is_symlink() and
         path.resolve().is_relative_to(root.resolve()), 'Missing/nonlocal regular evidence: ' + str(relative))
    return path.read_bytes()


def expected_configurations():
    return ({f'n1024-r05-{p}' for p in ('p07', 'p10', 'p18', 'p22')} |
            {f'n2048{rate}-{p}' for rate in ('', '-r05')
             for p in ('p07', 'p10', 'p18', 'p20', 'p22')})


def validate_case(row, configurations):
    need(set(row) == set(CASE_FIELDS), 'Scientific case fields changed')
    need(all(type(row[field]) is int for field in INTEGER_FIELDS), 'Scientific integer type changed')
    need(all(type(row[field]) is str for field in set(CASE_FIELDS) - INTEGER_FIELDS),
         'Scientific string type changed')
    n, rate, pilot = row['N'], row['rate'], row['pilot']
    expected = f'n{n}' + ('-r05' if rate == '1/2' else '') + '-' + pilot
    need(rate in ('1/4', '1/2') and row['configuration'] == expected and
         expected in expected_configurations(), 'Outside fresh complete-point scope; held repairs excluded')
    need(row['hydrophone'] in (1, 2, 3) and row['red'] in (1, 2, 3, 4) and
         row['snr_db'] in (10, 20, 30) and 1 <= row['frame'] <= 47 and
         row['bp_iteration_limit'] == 8 and row['payload_bits'] > 0, 'Invalid scientific coordinates')
    denominator = 2 if rate == '1/2' else 4
    case_id = (f'n{n}-r{denominator}-{pilot}-snr{row["snr_db"]:02d}'
               f'-red{row["red"]}-h{row["hydrophone"]}-f{row["frame"]:02d}')
    need(row['case_id'] == case_id, 'Case identifier disagrees with scientific coordinates')
    config = configurations.get(expected, {})
    need(all(config.get(field) == row[field] for field in ('configuration', 'N', 'rate', 'pilot', 'payload_bits')),
         'Case differs from registered configuration')


def load_boundary(root=ROOT):
    blobs = {name: local_bytes(root, 'evidence/' + name) for name in EVIDENCE}
    need(sha(blobs['parent_registration.toml']) == PARENT_REGISTRATION_SHA and
         sha(blobs['parent_case_plan.toml']) == PARENT_CASE_PLAN_SHA, 'Frozen parent registration/plan pin differs')
    checkpoint, completed = (json.loads(blobs[name]) for name in EVIDENCE[:2])
    plan = tomllib.loads(blobs['parent_case_plan.toml'].decode())['cases']
    registration = tomllib.loads(blobs['parent_registration.toml'].decode())
    need(registration.get('schema_version') == 2 and registration.get('run_id') == PARENT_RUN and
         registration.get('scope') == 'payload_pilot_fill_fresh_complete_points' and
         registration.get('admitted_evidence_policy') == 'fresh_complete_point' and
         registration.get('input_cases') == ADMITTED and registration.get('receiver_decodes') == 2 * ADMITTED and
         registration.get('held_receiver_decodes') == HELD and
         registration.get('queue_planned_receiver_decodes') == 2 * ADMITTED + HELD and
         registration.get('decoder_iterations') == 8, 'Parent fresh/held scope changed')
    need(sha(blobs['parent_case_plan.toml']) == registration.get('case_plan_sha256'), 'Parent plan hash differs')
    config_rows = registration['configurations']
    configurations = {r['configuration']: r for r in config_rows}
    need(len(configurations) == len(config_rows) == 14 and set(configurations) == expected_configurations(),
         'Parent configuration scope changed')
    for record in configurations.values():
        need(HASH.fullmatch(record.get('configuration_sha256', '')) is not None, 'Invalid configuration hash')
    need(len(plan) == ADMITTED, 'Parent plan population changed')
    by_id, coordinates = {}, set()
    for row in plan:
        validate_case(row, configurations)
        need(row['case_id'] not in by_id, 'Duplicate parent case')
        by_id[row['case_id']] = row
        coordinates.add(tuple(row[k] for k in ('configuration', 'hydrophone', 'red', 'frame', 'snr_db')))
    expected = {(c, h, red, frame, snr) for c in configurations for h in (1, 2, 3)
                for red in (1, 2, 3, 4) for frame in range(1, 48) for snr in (10, 20, 30)}
    need(coordinates == expected and len(coordinates) == len(plan), 'Parent plan lacks exact full fresh populations')
    need(checkpoint.get('schema_version') == 1 and checkpoint.get('status') == 'paused_clean_boundary' and
         checkpoint.get('parent_registration_sha256') == sha(blobs['parent_registration.toml']) and
         checkpoint.get('parent_case_plan_sha256') == sha(blobs['parent_case_plan.toml']) and
         checkpoint.get('checkpoint_cases_sha256') == sha(blobs['checkpoint_cases.json']) and
         checkpoint.get('held_receiver_decodes') == HELD and
         checkpoint.get('unfinished_attempts') == [] and checkpoint.get('incomplete_case_ids') == [] and
         checkpoint.get('worker_processes_running') is False and
         checkpoint.get('numerical_lock_released') is True, 'Parent is not an authenticated clean stopped boundary')
    need(completed.get('schema_version') == 1 and isinstance(completed.get('cases'), list),
         'Invalid completed-case checkpoint')
    done = set()
    for record in completed['cases']:
        case_id = record['case_id']
        need(case_id in by_id and case_id not in done and record.get('case') == by_id[case_id],
             'Completed case changed, duplicated, or outside the original plan')
        need(HASH.fullmatch(record.get('complete_sha256', '')) is not None, 'Invalid completion-marker hash')
        artifacts = record.get('artifacts', {})
        need(set(artifacts) == {'input.toml', 'state.jls', 'standard_ofdm.toml', 'partial_fft.toml'} and
             all(type(v) is str and HASH.fullmatch(v) for v in artifacts.values()), 'Invalid completed artifact links')
        scores = record.get('receiver_scores', [])
        need(isinstance(scores, list) and len(scores) == 2 and
             {r.get('receiver') for r in scores} == set(RECEIVERS), 'Completed input lacks paired receiver scores')
        need(all(type(r.get('payload_errors')) is int and r.get('payload_bits') == by_id[case_id]['payload_bits'] and
                 0 <= r['payload_errors'] <= r['payload_bits'] and
                 r.get('exact_payload') is (r['payload_errors'] == 0) and
                 r.get('saved_state_readback_exact') is True and
                 type(r.get('decoder_iterations')) is int and 0 <= r['decoder_iterations'] <= 8 for r in scores),
             'Completed input has an invalid or unverified compact receiver score')
        done.add(case_id)
    need(checkpoint.get('complete_input_cases') == len(done) and
         checkpoint.get('remaining_input_cases') == ADMITTED - len(done), 'Checkpoint population differs')
    return plan, done, checkpoint, {name: sha(raw) for name, raw in blobs.items()}


def split_cases(plan, done):
    """Use three-SNR frame bundles first; split only to meet exact input quotas."""
    need(len({r['case_id'] for r in plan}) == len(plan) and done <= {r['case_id'] for r in plan},
         'Invalid split parent/done population')
    remaining = [r for r in plan if r['case_id'] not in done]
    quotient, remainder = divmod(len(remaining), len(HOSTS))
    targets = {slug: quotient + (i < remainder) for i, (slug, _) in enumerate(HOSTS)}
    assigned = {slug: [] for slug, _ in HOSTS}
    by_bundle = defaultdict(list)
    for row in remaining:
        by_bundle[tuple(row[k] for k in ('configuration', 'hydrophone', 'red', 'frame'))].append(row)
    groups = sorted(by_bundle.values(), key=lambda rows: -len(rows))  # Stable original-plan order within size.
    per_config, per_geometry, per_snr = Counter(), Counter(), Counter()
    split_bundles = []

    def score(slug, rows):
        row = rows[0]
        return (per_config[slug, row['configuration']], per_geometry[slug, row['N'], row['rate']],
                len(assigned[slug]), sum(per_snr[slug, r['snr_db']] for r in rows),
                next(i for i, pair in enumerate(HOSTS) if pair[0] == slug))

    def add(slug, rows):
        assigned[slug].extend(rows)
        for row in rows:
            per_config[slug, row['configuration']] += 1
            per_geometry[slug, row['N'], row['rate']] += 1
            per_snr[slug, row['snr_db']] += 1

    for rows in groups:
        candidates = [slug for slug, _ in HOSTS if len(assigned[slug]) + len(rows) <= targets[slug]]
        if candidates:
            add(min(candidates, key=lambda slug: score(slug, rows)), rows)
        else:
            split_bundles.append([r['case_id'] for r in rows])
            for row in rows:
                candidates = [slug for slug, _ in HOSTS if len(assigned[slug]) < targets[slug]]
                need(bool(candidates), 'Cannot meet exact host quotas')
                add(min(candidates, key=lambda slug: score(slug, [row])), [row])
    position = {r['case_id']: i for i, r in enumerate(plan)}
    for slug in assigned:
        assigned[slug].sort(key=lambda row: position[row['case_id']])
    validate_partition(plan, done, assigned)
    return assigned, dict(targets=targets, shared_frame_bundles=len(groups),
                          split_shared_frame_bundles=split_bundles,
                          preserved_full_three_snr_bundles=sum(len(rows) == 3 and
                              [r['case_id'] for r in rows] not in split_bundles for rows in groups))


def validate_partition(plan, done, assigned):
    original = {r['case_id']: r for r in plan}
    need(len(original) == len(plan) and set(assigned) == {slug for slug, _ in HOSTS} and
         done <= set(original), 'Partition scope differs')
    seen, counts = set(), []
    positions = {r['case_id']: i for i, r in enumerate(plan)}
    for slug, _ in HOSTS:
        rows = assigned[slug]; counts.append(len(rows))
        need([positions.get(r['case_id'], -1) for r in rows] ==
             sorted(positions.get(r['case_id'], -1) for r in rows), 'Host case order differs from parent plan')
        for row in rows:
            case_id = row['case_id']
            need(original.get(case_id) == row and case_id not in done and case_id not in seen,
                 'Partition changes, repeats, or reruns an original scientific case')
            seen.add(case_id)
    need(seen == set(original) - done and max(counts) - min(counts) <= 1,
         'Host partitions do not exactly and equally cover the remainder')


def csv_bytes(rows):
    output = io.StringIO(newline='')
    writer = csv.DictWriter(output, fieldnames=CASE_FIELDS, lineterminator='\n')
    writer.writeheader(); writer.writerows(rows)
    return output.getvalue().encode()


def toml_bytes(rows):
    lines = []
    if not rows:
        return b'cases = []\n'
    for row in rows:
        lines.append('[[cases]]')
        lines.extend(field + ' = ' + (str(row[field]) if field in INTEGER_FIELDS else json.dumps(row[field]))
                     for field in CASE_FIELDS)
        lines.append('')
    return ('\n'.join(lines) + '\n').encode()


def distribution(rows, fields):
    counts = Counter(tuple(row[field] for field in fields) for row in rows)
    return [dict(zip(fields, key), inputs=count, receiver_evaluations=2 * count)
            for key, count in sorted(counts.items())]


def generated(root=ROOT):
    plan, done, checkpoint, pins = load_boundary(root)
    assigned, balance = split_cases(plan, done)
    files, jobs = {}, []
    for slug, owner in HOSTS:
        rows = assigned[slug]; prefix = 'hosts/' + slug + '/'
        csv_raw, toml_raw = csv_bytes(rows), toml_bytes(rows)
        assignment = dict(schema_version=1, queue_id=QUEUE_ID, assignment_id=QUEUE_ID + '-' + slug,
            owner=owner, host_alias=slug, status=STATE, runnable=False,
            automatic_launch_authorized=False, host_ack_verified=False,
            portable_consumer_implemented=False, numerical_launch_authorized=False,
            receivers=list(RECEIVERS), both_receivers_per_input_indivisible=True,
            input_cases=len(rows), receiver_evaluations=2 * len(rows),
            original_case_ids_preserved=True, original_scientific_cases_preserved=True,
            case_order='parent_plan_order', case_csv=prefix + 'cases.csv',
            case_csv_sha256=sha(csv_raw), case_plan=prefix + 'cases.toml', case_plan_sha256=sha(toml_raw),
            parent_run_id=PARENT_RUN, evidence_sha256=pins,
            configuration_distribution=distribution(rows, ('configuration', 'N', 'rate', 'pilot')),
            snr_distribution=distribution(rows, ('snr_db',)),
            hydrophone_distribution=distribution(rows, ('hydrophone',)),
            held_conditional_repairs_admitted=False, held_receiver_evaluations=HELD,
            existing_other_campaign_assignments_changed=False)
        files[prefix + 'cases.csv'] = csv_raw; files[prefix + 'cases.toml'] = toml_raw
        files[prefix + 'assignment.json'] = json_bytes(assignment)
        jobs.append(dict(owner=owner, host_alias=slug, input_cases=len(rows),
                         receiver_evaluations=2 * len(rows), assignment=prefix + 'assignment.json',
                         assignment_sha256=sha(files[prefix + 'assignment.json']), status=STATE))
    queue = dict(schema_version=1, queue_id=QUEUE_ID, parent_run_id=PARENT_RUN,
        status=STATE, runnable=False, numerical_launch_authorized=False,
        automatic_launch_authorized=False, automatic_consumer_installed=False,
        portable_consumer_implemented=False, host_acks_verified=False, automatic_failure_retry=False,
        compact_publication_authorized=True, publication_approval_id='QUEUE-PUB-05',
        physical_inputs_published=False, receiver_states_published=False,
        admitted_evidence_policy='fresh_complete_point', both_receivers_per_input_indivisible=True,
        parent_admitted_input_cases=len(plan), parent_completed_input_cases=len(done),
        remaining_input_cases=len(plan) - len(done), remaining_receiver_evaluations=2 * (len(plan) - len(done)),
        held_receiver_evaluations=HELD, held_conditional_repairs_admitted=False,
        existing_other_campaign_assignments_changed=False, receivers=list(RECEIVERS),
        evidence_sha256=pins, generator_sha256=sha(Path(__file__).read_bytes()), balance=balance,
        resources=dict(workers_per_host=1, numerical_threads=1, minimum_free_disk_bytes=10 * 1024**3,
                       preserve_existing_host_lock=True, cpu_quota_percent=100,
                       memory_high_bytes=3758096384, memory_max_bytes=4831838208, memory_swap_max_bytes=0,
                       measured_retained_state_and_temporary_storage_budget_required=True),
        required_gates=['portable_consumer_review', 'host_ack_and_disjoint_case_ownership',
                        'frozen_source_configuration_graph_and_capture_hashes',
                        'cross_host_parent_input_and_score_witness_equality',
                        'receiver_independent_physical_inputs_registered_before_both_decodes',
                        'native_equivalence_and_reconstruction', 'bounded_real_input_preflight',
                        'lossless_saved_state_readback_before_scoring',
                        'host_lock_resource_and_disk_budget', 'separate_explicit_launch_authorization'],
        historical_sample_identity_verified=False, jobs=jobs)
    files['queue.json'] = json_bytes(queue)
    return files


def build(root=ROOT):
    need(not (root / 'queue.json').exists() and not (root / 'hosts').exists(),
         'Refusing to overwrite an existing queue/host assignment')
    files = generated(root)
    for relative, raw in files.items():
        target = root / relative
        need(not target.exists(), 'Refusing to overwrite: ' + relative)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(raw)
    return json.loads(files['queue.json'])


def excluded(relative):
    return (relative.as_posix() == 'SHA256.json' or relative.suffix == '.pyc' or
            any(part in EXCLUDED_DIRS or part.startswith('.test-') for part in relative.parts))


def check_zip(raw):
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        seen = set()
        for entry in archive.infolist():
            path = Path(entry.filename)
            need(not path.is_absolute() and '..' not in path.parts and entry.filename not in seen and
                 (entry.external_attr >> 16) & 0o170000 != 0o120000 and
                 path.suffix.lower() not in PHYSICAL_SUFFIXES, 'Unsafe/physical/duplicate source archive member')
            seen.add(entry.filename)


def inventory(root=ROOT):
    files = {}
    for path in sorted(root.rglob('*')):
        relative = path.relative_to(root)
        if excluded(relative):
            continue
        need(not path.is_symlink() and path.resolve().is_relative_to(root.resolve()), 'Nonlocal/symlink queue member')
        if path.is_dir():
            continue
        need(path.is_file() and path.suffix.lower() not in PHYSICAL_SUFFIXES, 'Noncompact queue member')
        raw = path.read_bytes()
        if path.suffix.lower() == '.zip':
            check_zip(raw)
        files[relative.as_posix()] = dict(bytes=len(raw), sha256=sha(raw))
    need(bool(files), 'Empty queue package')
    return files


def verify_assignments(root=ROOT):
    files = generated(root)
    for relative, raw in files.items():
        need(local_bytes(root, relative) == raw, 'Altered/noncanonical assignment: ' + relative)
    return json.loads(files['queue.json'])


def seal(root=ROOT):
    queue = verify_assignments(root)
    data = dict(schema_version=1, queue_id=QUEUE_ID, status='sealed_compact_nonlaunching_queue',
                files=inventory(root), automatic_launch_authorized=False, numerical_launch_authorized=False)
    (root / 'SHA256.json').write_bytes(json_bytes(data))
    return queue


def verify(root=ROOT):
    queue = verify_assignments(root)
    seal_data = json.loads(local_bytes(root, 'SHA256.json'))
    need(seal_data.get('schema_version') == 1 and seal_data.get('queue_id') == QUEUE_ID and
         seal_data.get('status') == 'sealed_compact_nonlaunching_queue' and
         seal_data.get('automatic_launch_authorized') is False and
         seal_data.get('numerical_launch_authorized') is False and
         seal_data.get('files') == inventory(root), 'Compact queue seal differs')
    return queue


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('build', 'seal', 'verify'))
    parser.add_argument('--root', type=Path, default=ROOT)
    args = parser.parse_args()
    result = {'build': build, 'seal': seal, 'verify': verify}[args.command](args.root.resolve())
    print(json.dumps(dict(status='PASS', command=args.command, runnable=result['runnable'],
                         remaining_input_cases=result['remaining_input_cases'], jobs=result['jobs']), sort_keys=True))


if __name__ == '__main__':
    main()
