"""Validate the non-executing N2048 rate-1/4 six-job handoff (Python 3.11+)."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import tomllib

ROOT = Path(__file__).resolve().parent
OWNERS = {1: 'gabiel-ThinkPad-L440', 2: 'DESKTOP-BIIAJA2', 3: 'DESKTOP-S3CP09N'}
RECEIVERS = ('DARIA s2-log', 'IRIS-BP')
PAYLOAD = {'p025': 2744, 'p05': 2432, 'p15': 1208}
KNOWN = {'p025': 300, 'p05': 612, 'p15': 1836}
CONFIG_SHA = {'p025': '4ed84a63c68184d71bc52432477829f230b21200dcaf6d012602f3eab500b7f6',
              'p05': 'c8e56dfab2d8fd0e13456542731c069e27ca4695d79e9f554bc9a50facf7e258',
              'p15': '55c7f0ae0e532af2b78f12f5465c76f220405ffdcb3b5229151141f1925a4566'}
STATE = 'queued_pending_rate14_preparation'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def exact(record, key, value):
    require(key in record and type(record[key]) is type(value) and record[key] == value,
            f'{key} must be {value!r}')


def job_id(h, receiver, rate='R14'):
    prefix = 'DARIA-S2LOG' if receiver == RECEIVERS[0] else 'IRIS-BP'
    return f'{prefix}-{rate}-N2048-H{h}-001'


def validate_queue(queue, root=ROOT):
    require(isinstance(queue, dict), 'queue must be an object')
    fixed = dict(schema_version=1, campaign_id='DARIA-IRIS-R14-N2048-20261217-001',
                 N=2048, rate='1/4', planned_cases_per_job=9024, planned_total_cases=54144,
                 planned_physical_input_cases=27072, dispatch_transport='published_git_handoff',
                 automatic_consumer_installed=False, automatic_launch_authorized=False,
                 predecessor_policy='authenticate_both_n2048_rate12_jobs_on_this_host_before_rate14',
                 predecessor_campaign_id='DARIA-IRIS-R12-N2048-20261214-001',
                 blocked_prior_cases_do_not_count_as_complete=True,
                 min_free_disk_bytes=10*1024**3, worker_count_per_machine=1, threads=1,
                 numerical_lock='/tmp/jadejcade-r3-exclusive.lock', preflight_new_cases=2,
                 automatic_failure_retry=False)
    for key, value in fixed.items():
        exact(queue, key, value)
    require(isinstance(queue.get('base_commit'), str) and re.fullmatch('[a-f0-9]{40}', queue['base_commit']), 'base_commit must be a full commit')
    exact(queue, 'runtime_config_source_revision', 'd6f9d89390480658a077822fb8cd6b2b34f8322c')
    exact(queue, 'runtime_source_manifest_git_path', 'experiments/receiver-compatibility-n1024/sources/runtime/manifest.json')
    exact(queue, 'runtime_source_manifest_sha256', 'efe5c8dddea48f625c9a36188f98ae6b31388f3b3331883c47e60f2066510e01')
    population = queue.get('population_order', {})
    for key, value in dict(pilot=list(PAYLOAD), capture=[1,2,3,4], snr_db=list(range(0,31,2)), frame=[1,47], axis_order='pilot, capture, snr_db, frame').items():
        exact(population, key, value)
    settings = queue.get('scientific_settings', {})
    for key, value in dict(daria_variant='s2-log', daria_transform='2*log(1+E/2)', daria_outer_iterations=50,
                           daria_strict_acceptance_early_stop=False, ber_tuned_loss_parameter=False,
                           iris_variant='IRIS-BP optimized with native-equivalence gate', native_bp_iterations_per_call=8,
                           native_maximum_bp_calls=4, native_strict_early_stopping=True, likelihood='legacy',
                           julia_version='1.12.6', retune_for_rate14=False).items():
        exact(settings, key, value)
    readiness = queue.get('readiness', {})
    exact(readiness, 'runtime_configurations_pinned', True)
    for key in ('rate14_implementation_registered', 'rate14_geometry_graph_tests_passed', 'rate14_native_equivalence_passed',
                'receiver_independent_inputs_registered', 'real_input_preflight_passed', 'measured_storage_budget_registered', 'execution_confirmed'):
        exact(readiness, key, False)
    for key in ('authorization', 'implementation_policy', 'duplicate_policy', 'failed_predecessor_policy', 'storage_budget_rule', 'publication_rule'):
        require(isinstance(queue.get(key), str) and queue[key].strip(), f'{key} is required')
    require(isinstance(queue.get('shared_launch_gates'), list) and len(queue['shared_launch_gates']) >= 8
            and all(isinstance(gate, str) and gate.strip() for gate in queue['shared_launch_gates']), 'all launch gates are required')
    configs = queue.get('runtime_configs')
    require(isinstance(configs, list) and len(configs) == 3, 'exactly three runtime configs required')
    seen = set()
    for record in configs:
        require(isinstance(record, dict), 'config must be an object')
        pilot = record.get('pilot')
        require(isinstance(pilot, str) and pilot in PAYLOAD and pilot not in seen, 'bad or duplicate pilot')
        seen.add(pilot)
        exact(record, 'config_id', f'n2048-{pilot}')
        exact(record, 'dispatch_path', f'configs/n2048-{pilot}.toml')
        exact(record, 'source_git_path', 'rebecca/archive/consolidated/runs/ls-parity-admm-red-h1-curve-001/frozen/sonique/research/jade/experiments/two_lfm/configs/' + f'n2048-{pilot}.toml')
        exact(record, 'sha256', CONFIG_SHA[pilot])
        geometry = dict(nc=2048, ldpc_n=12240, ldpc_k=3060, frame_ofdm_symbols=3,
                        known_bits=KNOWN[pilot], payload_bits=PAYLOAD[pilot], frame_crc_bits=16)
        for key, value in geometry.items():
            exact(record.get('geometry', {}), key, value)
        path = Path(root) / record['dispatch_path']
        require(not path.is_symlink() and path.resolve().parent == (Path(root)/'configs').resolve(), 'configuration path escaped')
        data = path.read_bytes()
        require(hashlib.sha256(data).hexdigest() == CONFIG_SHA[pilot], 'configuration bytes changed')
        config = tomllib.loads(data.decode())
        exact(config, 'receiver_schema_version', 2)
        for key in ('nc', 'ldpc_n', 'ldpc_k', 'frame_ofdm_symbols', 'frame_crc_bits'):
            exact(config['modem'], key, geometry[key])
        exact(config['modem'], 'np', 512)
        exact(config['campaign'], 'payload_bits', PAYLOAD[pilot])
        exact(config['campaign'], 'frames', 47)
        exact(config['campaign'], 'snr_db', list(range(0,31,2)))
        require(geometry['ldpc_n'] == 4*geometry['ldpc_k'] and PAYLOAD[pilot]+KNOWN[pilot]+16 == 3060, 'quarter-rate payload partition differs')
    jobs = queue.get('jobs')
    require(isinstance(jobs, list) and len(jobs) == 6, 'exactly six jobs required')
    pairs, ids, outputs = set(), set(), set()
    for job in jobs:
        require(isinstance(job, dict), 'job must be an object')
        h, receiver = job.get('hydrophone'), job.get('receiver')
        require(type(h) is int and h in OWNERS and isinstance(receiver, str) and receiver in RECEIVERS, 'foreign host/receiver')
        require((h, receiver) not in pairs, 'duplicate host/receiver pair')
        pairs.add((h, receiver))
        for key, value in dict(job_id=job_id(h,receiver), owner=OWNERS[h],
                               case_start=1, case_end=9024, cases=9024, state=STATE,
                               source_commit=None, input_manifest_sha256=None, source_ready=False,
                               independent_reference_ready=False, execution_confirmed=False, host_ack_required=True,
                               external_predecessor_job_ids=[job_id(h,r,'R12') for r in RECEIVERS],
                               run_after_job_ids=[] if receiver==RECEIVERS[0] else [job_id(h,RECEIVERS[0])]).items():
            exact(job, key, value)
        exact(job, 'host_alias', {1:'ThinkPad',2:'H2 machine',3:'Acer'}[h])
        suffix = 'daria' if receiver == RECEIVERS[0] else 'iris'
        exact(job, 'output_namespace', f'n2048-r14-h{h}-20261217-001/{suffix}')
        require(job['job_id'] not in ids and job['output_namespace'] not in outputs, 'duplicate ID/output')
        ids.add(job['job_id']); outputs.add(job['output_namespace'])
    require(pairs == {(h,r) for h in OWNERS for r in RECEIVERS}, 'missing host/receiver pair')
    return dict(status='valid_queue_registration_only', campaign_id=queue['campaign_id'], jobs=6,
                planned_cases=54144, planned_physical_inputs=27072, execution_confirmed=False,
                automatic_launch_authorized=False, automatic_consumer_installed=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('queue', nargs='?', type=Path, default=ROOT/'queue.json')
    args = parser.parse_args()
    data = args.queue.read_bytes()
    result = validate_queue(json.loads(data), root=args.queue.resolve().parent)
    print(json.dumps(dict(result, queue_sha256=hashlib.sha256(data).hexdigest()), indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
