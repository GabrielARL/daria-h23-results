#!/usr/bin/env python3
"""Check, run, validate and publish the Red 1/h1 gradient receiver queue."""
import argparse
import csv
import datetime as dt
import hashlib
import importlib.util
import itertools
import json
import math
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PLAN = Path(__file__).with_name('plan.json')
RECEIVERS = ('receiver3', 'receiver4', 'receiver5')
REUSED = ('standard', 'partial_fft')
CONFIGS = ('n1024-p025', 'n1024-p05', 'n1024-p075', 'n1024-p12', 'n1024-p15')
ACTIVE_CONFIGS = ('n1024-p05', 'n1024-p075', 'n1024-p12', 'n1024-p15')
MACHINE_BY_RECEIVER = {
    'receiver3': 'gabiel-ThinkPad-L440',
    'receiver4': 'DESKTOP-18TO2OC',
    'receiver5': 'DESKTOP-BIIAJA2',
}
RECEIVER_BY_MACHINE = {v.lower(): k for k, v in MACHINE_BY_RECEIVER.items()}
RESULT_FILES = ('config.toml', 'reference_cases.toml', 'frames.csv', 'aggregate.csv',
                'manifest.json', 'completion.json')
_spec = importlib.util.spec_from_file_location('reference_queue', ROOT/'experiments/two_lfm/receiver5_queue.py')
reference = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(reference)
_spec = importlib.util.spec_from_file_location('aggregate_helpers', ROOT/'experiments/two_lfm/publish_incremental.py')
publication = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(publication)
aggregate_rows = publication.aggregate_rows
read_json, write_json, sha, read_rows, require = (reference.read_json, reference.write_json,
                                                   reference.sha, reference.read_rows, reference.require)
HASH_FIELDS = reference.HASH_FIELDS
PAIR_FIELDS = reference.PAIR_FIELDS
INT_FIELDS = reference.INT_FIELDS
FLOAT_FIELDS = reference.FLOAT_FIELDS


def load_plan(path=PLAN):
    plan = read_json(path)
    check_plan(plan)
    return plan


def check_plan(plan):
    require(plan['study'] == 'joint_gradient_red1_h1', 'wrong study')
    require(plan['report'] == 'N1024R3.pdf', 'wrong report')
    require(plan['receivers'] == list(RECEIVERS), 'wrong receiver list')
    require(plan['reuse_receivers'] == list(REUSED), 'wrong comparison baseline list')
    require(isinstance(plan['launch_authorized'], bool), 'launch authorization must be explicit')
    expected = set(itertools.product(CONFIGS, RECEIVERS))
    actual = [(job['configuration'], job['receiver']) for job in plan['jobs']]
    require(len(actual) == len(set(actual)) == 15 and set(actual) == expected, 'wrong job matrix')
    require(len({job['id'] for job in plan['jobs']}) == 15, 'duplicate job IDs')
    active_ids = plan.get('active_job_ids', [job['id'] for job in plan['jobs']])
    require(len(active_ids) == len(set(active_ids)), 'duplicate active job IDs')
    by_id = {job['id']: job for job in plan['jobs']}
    require(all(job_id in by_id for job_id in active_ids), 'active job is not in job matrix')
    active_jobs = [by_id[job_id] for job_id in active_ids]
    active_expected = set(itertools.product(ACTIVE_CONFIGS, RECEIVERS))
    active_actual = {(job['configuration'], job['receiver']) for job in active_jobs}
    require(len(active_jobs) == 12 and active_actual == active_expected, 'wrong active job matrix')
    for job in plan['jobs']:
        require(job['receivers'] == [job['receiver']], 'job must run one receiver')
        require(job['capture'] == 1 and job['hydrophone'] == 1, 'queue must stay on Red 1 / hydrophone 1')
        require(job['machine'] == MACHINE_BY_RECEIVER[job['receiver']], 'receiver assigned to wrong machine')
        require(job['ici_half_width'] == 1 and job['partial_fft_parts'] == 4, 'wrong joint/PFFT configuration')
        require(job['receiver_evaluations'] == 752, 'wrong job evaluation count')
    require(plan['frames'] == 47 and plan['snr_db'] == list(range(0, 31, 2)), 'wrong frame/SNR matrix')
    require(plan['reference_cases'] == 5 * 47 * 16, 'wrong reference case count')
    require(plan['receiver_evaluations'] == 15 * 47 * 16, 'wrong receiver evaluation count')
    require(plan.get('active_reference_cases') == 4 * 47 * 16, 'wrong active reference case count')
    require(plan.get('active_total_jobs') == 12, 'wrong active job count')
    require(plan.get('active_receiver_evaluations') == 12 * 47 * 16, 'wrong active receiver evaluation count')
    require(plan['baseline_rows_reused'] == 2 * 5 * 47 * 16, 'wrong baseline row count')
    require((plan['nfft'], plan['cp'], plan['ldpc_n'], plan['ldpc_k'], plan['ldpc_npc'],
             plan['ofdm_symbols'], plan['packet_samples']) == (1024, 512, 10200, 2550, 14, 5, 9600),
            'wrong archived geometry')
    require({item['machine']: item['receiver'] for item in plan['assignments']} == {
        value: key for key, value in MACHINE_BY_RECEIVER.items()}, 'wrong assignments')
    require(all(item['jobs'] == 4 and item['receiver_evaluations'] == 3008 for item in plan['assignments']),
            'wrong assignment counts')


def check_sources(plan, root=ROOT):
    require(bool(plan['source_sha256']), 'source hashes must be pinned before this queue is ready')
    for name, digest in plan['source_sha256'].items():
        path = root/name
        require(path.is_file(), 'missing pinned source: '+name)
        actual = hashlib.sha256(path.read_bytes().replace(b'\r\n', b'\n')).hexdigest()
        require(actual == digest, 'source differs from assignment: '+name)


def reference_rows(job, root=ROOT):
    cases, manifest = reference.reference_rows(job, root)
    require(all(int(row['capture']) == 1 and int(row['hydrophone']) == 1 for row in cases),
            'reference row path differs')
    modem = manifest['configuration']['modem']
    require((modem['np'], modem['ldpc_n'], modem['ldpc_k'], modem['ldpc_npc'],
             modem['frame_ofdm_symbols'], modem['frame_duration_s']) == (512, 10200, 2550, 14, 5, 1),
            'wrong reference geometry')
    require(modem['partial_fft_combiner'] == 'anchored' and modem['partial_fft_parts'] == 4,
            'wrong reference combiner')
    return cases, manifest


def prepare_cases(job, destination, root=ROOT, authorized=False):
    reference_rows(job, root)
    reference.prepare_cases(job, destination, root)
    path = Path(destination)
    prefix = '\n'.join([
        'launch_authorized = '+str(bool(authorized)).lower(),
        'receiver = '+json.dumps(job['receiver']),
        'receivers = ['+json.dumps(job['receiver'])+']',
    ])
    path.write_text(prefix+'\n'+path.read_text(encoding='utf-8'), encoding='utf-8')


def check_result_row(row, original, job, *, cross_platform=False):
    require(row['receiver'] == job['receiver'], 'result contains another receiver')
    require(all(row.get('reference_'+field) == original[field] for field in HASH_FIELDS),
            'missing or wrong reference sample hash')
    surrogate = dict(row)
    surrogate['receiver'] = 'receiver5'
    reference.check_result_row(surrogate, original, cross_platform=cross_platform)


def artifact(folder, relative):
    path = (folder/relative).resolve()
    require(folder.resolve() in path.parents, 'artifact escapes result directory')
    require(path.is_file() and not (folder/relative).is_symlink(), 'missing regular artifact: '+relative)
    return path


def source_name(archive):
    if archive == 'environment/Project.toml':
        return 'experiments/receiver_diagnostics/Project.toml'
    prefixes = {
        'source/JunaCore/': 'JunaCore/',
        'source/experiment/': 'experiments/red12_four_receivers/',
        'source/joint_gradient_red1_h1/': 'experiments/joint_gradient_red1_h1/',
        'source/two_lfm/': 'experiments/two_lfm/',
        'source/receiver_diagnostics/': 'experiments/receiver_diagnostics/',
    }
    for prefix, target in prefixes.items():
        if archive.startswith(prefix):
            return target+archive[len(prefix):]
    return None


def trace_has_receiver(path, receiver):
    trace = read_json(path)
    if isinstance(trace, list) and trace:
        entries = trace
    elif isinstance(trace, dict):
        entries = [trace]
    else:
        require(False, 'receiver trace has unexpected shape')
    decoded = [item for item in entries if isinstance(item, dict) and item.get('mode') == receiver]
    require(decoded, 'receiver trace does not identify '+receiver)
    last = decoded[-1]
    require(last.get('fallback_used') is False, 'joint receiver used a fallback')
    require(last.get('bp_input') == 'negative_optimized_logits', 'wrong decoder input for joint receiver')


def validate_result(folder, job, root=ROOT, plan=None, verify_inputs=False):
    folder = Path(folder)
    plan = load_plan() if plan is None else plan
    cases, original = reference_rows(job, root)
    by_case = {reference.key(row): row for row in cases}
    manifest = read_json(artifact(folder, 'manifest.json'))
    done = read_json(artifact(folder, 'completion.json'))
    require(manifest['study'] == 'joint_gradient_red1_h1' and manifest['scope'] == 'full', 'wrong result study/scope')
    matrix = manifest['matrix']
    require(matrix['receivers'] == [job['receiver']] and matrix['capture'] == 1 and matrix['hydrophone'] == 1 and
            matrix['frame_indices'] == list(range(1, 48)) and matrix['snr_db'] == list(range(0, 31, 2)) and
            matrix['frame_rows'] == 752, 'wrong result matrix')
    require(manifest['reference_job'] == job['id'] and manifest['reference_hashes'] == job['reference_hashes'],
            'wrong reference assignment')
    require(manifest['comparison_reuse'] == list(REUSED), 'wrong comparison reuse list')
    require(manifest['reference_kernel'] == original['environment']['kernel'], 'reference platform differs')
    require(manifest['environment']['julia'] == '1.12.6' and manifest['environment']['threads'] == 1, 'wrong runtime')
    cross_platform = manifest['environment']['kernel'] != original['environment']['kernel']
    require(done['status'] == 'complete' and done['frame_rows'] == 752 and done['aggregate_rows'] == 16,
            'incomplete result matrix')
    for stem, ext in (('frames', 'csv'), ('aggregate', 'csv'), ('manifest', 'json')):
        require(sha(artifact(folder, f'{stem}.{ext}')) == done[stem+'_sha256'], 'result hash differs: '+stem)
    require(sha(artifact(folder, 'config.toml')) == job['reference_hashes']['config.toml'] == manifest['configuration_sha256'],
            'configuration changed')
    require(sha(artifact(folder, 'reference_cases.toml')) == manifest['reference_cases_sha256'],
            'reference cases changed')
    entries = manifest['source']['files'] + manifest['frontend_source'] + manifest['environment']['files']
    pinned = {}
    for entry in entries:
        path = artifact(folder, entry['archive'])
        require(sha(path) == entry['sha256'], 'runtime source/environment hash differs')
        name = source_name(entry['archive'])
        if name is not None:
            pinned[name] = hashlib.sha256(path.read_bytes().replace(b'\r\n', b'\n')).hexdigest()
    for name, digest in plan['source_sha256'].items():
        require(pinned.get(name) == digest, 'runtime source differs from assignment: '+name)
    inputs = manifest['inputs']
    require(len(inputs) == 4 and {item['capture'] for item in inputs} == set(range(1, 5)), 'wrong input matrix')
    for item in inputs:
        require(item['sha256'] == plan['input_sha256'][f"red_{item['capture']}.mat"] and item['bytes'] > 0,
                'input identity differs')
        if verify_inputs:
            path = Path(item['path'])
            require(path.is_file() and not path.is_symlink() and sha(path) == item['sha256'], 'input file changed')
    rows = read_rows(folder/'frames.csv')
    expected = {(key, job['receiver']) for key in by_case}
    require(len(rows) == 752 and {(reference.key(row), row['receiver']) for row in rows} == expected,
            'incomplete or duplicate result matrix')
    for row in rows:
        key = reference.key(row)
        check_result_row(row, by_case[key], job, cross_platform=cross_platform)
        trace = artifact(folder, row['receiver_trace'])
        require(sha(trace) == row['receiver_trace_sha256'], 'receiver trace hash differs')
        if row['status'] == 'decoded':
            trace_has_receiver(trace, job['receiver'])
    expected_aggregate = {float(row['snr_db']): row for row in aggregate_rows(rows, ['snr_db', 'receiver'])}
    aggregates = read_rows(folder/'aggregate.csv')
    require(len(aggregates) == 16 and len({float(row['snr_db']) for row in aggregates}) == 16,
            'aggregate matrix differs')
    for row in aggregates:
        expected_row = expected_aggregate[float(row['snr_db'])]
        for field, value in expected_row.items():
            if field == 'decoded_ber' and value == '':
                require(row[field] == '', 'decoded BER must be missing for an erasure-only group')
            elif field == 'receiver':
                require(row[field] == value, 'wrong aggregate receiver')
            else:
                require(abs(float(row[field]) - float(value)) < 1e-9, 'aggregate differs: '+field)
    exact = sum(row['sample_hashes_match'] == 'true' for row in rows)
    return {'job_id': job['id'], 'receiver': job['receiver'], 'status': 'validated', 'scope': 'full',
            'receiver_evaluations': 752, 'paired_cases': 752, 'exact_sample_cases': exact,
            'cross_platform_cases': 752-exact, 'frames_sha256': done['frames_sha256']}


def jobs_for_current_machine(plan):
    host = socket.gethostname()
    receiver = RECEIVER_BY_MACHINE.get(host.lower())
    require(receiver is not None, 'this machine has no assigned receiver: '+host)
    active_ids = set(plan.get('active_job_ids', [job['id'] for job in plan['jobs']]))
    jobs = [job for job in plan['jobs'] if job['receiver'] == receiver and job['id'] in active_ids]
    require(len(jobs) == 4 and all(job['machine'].lower() == host.lower() for job in jobs),
            'current machine assignment is incomplete')
    return host, receiver, jobs


def copy_jobs(jobs):
    return [dict(job, status='queued') for job in jobs]


def launch(plan, output, data, julia):
    require(plan['launch_authorized'], 'launch is not authorized in plan.json')
    host, receiver, jobs = jobs_for_current_machine(plan)
    check_sources(plan)
    require(not output.exists() and ROOT not in output.parents and output != ROOT,
            'use a new external output directory')
    for capture in range(1, 5):
        path = data/f'red_{capture}.mat'
        require(path.is_file() and not path.is_symlink(), f'missing regular capture: {path}')
    for job in jobs:
        reference_rows(job)
    output.mkdir(parents=True)
    source = output/'source'/'JunaV2'
    paths = set(subprocess.check_output(['git', 'ls-files', '-z'], cwd=ROOT).decode().split('\0'))
    paths.update(plan['source_sha256'])
    for name in sorted(paths):
        if not name or name.startswith(('paper/', 'experiments/two_lfm/results/',
                'experiments/red12_four_receivers/results/', 'experiments/receiver_diagnostics/results/')):
            continue
        target = source/name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT/name, target)
    check_sources(plan, source)
    revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    dirty = subprocess.check_output(['git', 'status', '--porcelain=v1', '--untracked-files=all'], cwd=ROOT, text=True)
    state = {'status': 'preparing', 'machine': host, 'receiver': receiver,
             'source_commit': revision, 'source_dirty_state': dirty, 'plan_sha256': sha(PLAN),
             'receivers': [receiver], 'jobs': copy_jobs(jobs),
             'created_utc': dt.datetime.now(dt.timezone.utc).isoformat()}
    write_json(output/'queue.json', state)
    environment = output/'environment'
    environment.mkdir()
    shutil.copy2(source/'experiments/receiver_diagnostics/Project.toml', environment/'Project.toml')
    env = dict(os.environ, JULIA_NUM_THREADS='1', OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1',
               JUNA_CORE_ROOT=str(source/'JunaCore'), JUNA_TWO_LFM_SOURCE_COMMIT=revision,
               JUNA_TWO_LFM_SOURCE_DIRTY=dirty, JUNA_JOINT_GRADIENT_LAUNCH_AUTHORIZED='true')
    try:
        with (output/'setup.log').open('w') as log:
            subprocess.run([julia, '--startup-file=no', f'--project={environment}', '-e',
                'using Pkg; Pkg.develop(path=ARGS[1]); Pkg.instantiate()', str(source/'JunaCore')],
                env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
        state['status'] = 'running'
        for job in state['jobs']:
            ref = output/'references'/job['id']
            ref.mkdir(parents=True)
            shutil.copy2(ROOT/job['reference_job']/'config.toml', ref/'config.toml')
            prepare_cases(job, ref/'cases.toml', authorized=plan['launch_authorized'])
            job['status'] = 'running'
            write_json(output/'queue.json', state)
            destination = output/'results'/job['id']
            command = [julia, '--startup-file=no', f'--project={environment}',
                       str(source/'experiments/joint_gradient_red1_h1/run.jl'), str(ref/'config.toml'),
                       str(ref/'cases.toml'), str(data), str(destination)]
            with (output/(job['id']+'.log')).open('w') as log:
                subprocess.run(command, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
                receipt = validate_result(destination, job)
                log.write(json.dumps(receipt)+'\n')
            job['status'] = 'validated'
            job['finished_utc'] = dt.datetime.now(dt.timezone.utc).isoformat()
            write_json(output/'queue.json', state)
        state['status'] = 'complete'
    except BaseException as exc:
        state['status'] = 'failed'
        state['error'] = str(exc)
        for job in state['jobs']:
            if job['status'] == 'running':
                job['status'] = 'failed'
        raise
    finally:
        write_json(output/'queue.json', state)


def publish(plan, run_root, package):
    state = read_json(run_root/'queue.json')
    require(len(state['receivers']) == 1 and state['receivers'][0] in RECEIVERS, 'wrong run queue')
    selected = {job['id'] for job in state['jobs'] if job['status'] == 'validated'}
    receipts = []
    for job in plan['jobs']:
        if job['id'] not in selected:
            continue
        src = run_root/'results'/job['id']
        receipt = validate_result(src, job, plan=plan)
        target = package/'jobs'/job['id']
        target.mkdir(parents=True, exist_ok=True)
        for name in RESULT_FILES:
            shutil.copy2(src/name, target/name)
        shutil.copy2(run_root/(job['id']+'.log'), target/'run.log')
        receipts.append(receipt)
    require(bool(receipts), 'no validated joint-gradient jobs to publish')
    queues = package/'queues'
    queues.mkdir(parents=True, exist_ok=True)
    shutil.copy2(run_root/'queue.json', queues/(state['machine']+'.json'))
    write_json(package/('validation_'+state['machine']+'.json'), receipts)
    package.mkdir(parents=True, exist_ok=True)
    all_jobs = sorted((package/'jobs').iterdir()) if (package/'jobs').exists() else []
    write_json(package/'verification.json', {
        'status': state['status'], 'published_jobs': len(all_jobs), 'published_this_run': len(receipts),
        'expected_jobs': 15, 'receiver_evaluations': 752*len(all_jobs),
        'baseline_reference': 'baseline_reference.csv', 'external_run_root': str(run_root),
        'trace_policy': 'retained with frozen source in external run root'})
    (package/'README.md').write_text('# Joint gradient Red 1/h1 results\n\n'
        f'This package contains {len(all_jobs)} of 15 validated joint-gradient jobs.\n'
        'Standard and Partial FFT baseline rows are reused from baseline_reference.csv.\n'
        'Each job reuses the reference seeds, channel snapshots and LFM correction.\n'
        'Validation receipts distinguish exact samples from different-platform replays.\n'
        'Receiver traces and frozen source remain in the external run root recorded in verification.json.\n',
        encoding='utf-8')
    shutil.copy2(ROOT/'experiments/joint_gradient_red1_h1/baseline_reference.csv', package/'baseline_reference.csv')
    (package/'.gitattributes').write_text('* -text\n', encoding='utf-8')
    publication.write_sha256sums(package)
    print(json.dumps({'published_jobs': len(receipts), 'package': str(package)}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--run', action='store_true')
    mode.add_argument('--publish', action='store_true')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--data-dir', type=Path)
    parser.add_argument('--julia', default='julia')
    args = parser.parse_args()
    plan = load_plan()
    check_sources(plan)
    if args.run:
        require(args.output is not None and args.data_dir is not None, '--run needs --output and --data-dir')
        launch(plan, args.output.expanduser().resolve(), args.data_dir.expanduser().resolve(), args.julia)
    elif args.publish:
        require(args.output is not None, '--publish needs the external run --output')
        publish(plan, args.output.expanduser().resolve(), ROOT/plan['package_root'])
    else:
        for job in plan['jobs']:
            reference_rows(job)
        print(json.dumps({
            'status': plan['status'], 'launch_authorized': plan['launch_authorized'],
            'assignments': plan['assignments'], 'jobs': len(plan['jobs']),
            'active_jobs': len(plan.get('active_job_ids', plan['jobs'])),
            'receiver_evaluations': plan['receiver_evaluations'],
            'active_receiver_evaluations': plan.get('active_receiver_evaluations'),
            'comparison_baselines': list(REUSED), 'launch_requested': False}, indent=2))


if __name__ == '__main__':
    main()
