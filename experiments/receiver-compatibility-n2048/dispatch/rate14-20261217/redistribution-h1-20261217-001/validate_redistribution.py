"""Validate the active H1 offload; never run receivers or alter control state."""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PARENT_SHA = '4833d88d4b355c65cc655c5cb9cba550d030ff70ae52636730061abd3b619a9f'
RECEIVERS = ('DARIA s2-log', 'IRIS-BP')
OWNERS = {1: 'DESKTOP-BIIAJA2', 2: 'DESKTOP-S3CP09N'}
RANGES = {1: [[1,1504],[3009,4512],[6017,7520]], 2: [[1505,3008],[4513,6016],[7521,9024]]}
PLAN_PATH = 'redistribution-h1-20261217-001/redistribution.json'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def exact(record, key, value):
    require(isinstance(record, dict) and key in record and type(record[key]) is type(value) and record[key] == value,
            f'{key} must be {value!r}')


def original_id(h, receiver, rate='R14'):
    return f'{"DARIA-S2LOG" if receiver==RECEIVERS[0] else "IRIS-BP"}-{rate}-N2048-H{h}-001'


def shard_id(shard, receiver):
    return f'{"DARIA-S2LOG" if receiver==RECEIVERS[0] else "IRIS-BP"}-R14-N2048-H1-SHARD{shard}-001'


def parent(root):
    data = (Path(root)/'queue.json').read_bytes()
    require(hashlib.sha256(data).hexdigest() == PARENT_SHA, 'Historical parent queue changed')
    spec = importlib.util.spec_from_file_location('historical_rate14_validator', Path(root)/'validate_queue.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    queue = json.loads(data)
    module.validate_queue(queue, root=root)
    return queue


def validate_redistribution(plan, root=ROOT):
    queue = parent(root)
    fixed = dict(schema_version=1, redistribution_id='H1-R14-OFFLOAD-20261217-001',
                 campaign_id=queue['campaign_id'], base_commit='2bb215a05b746f195c499b483f93b434deee32a4',
                 parent_queue_sha256=PARENT_SHA, N=2048, rate='1/4', state='queued_not_armed',
                 effective_execution_jobs=8, planned_total_cases=54144, planned_physical_input_cases=27072,
                 automatic_consumer_installed=False, automatic_launch_authorized=False,
                 automatic_failure_retry=False, execution_confirmed=False, rate12_ownership_changed=False,
                 cross_host_wait_for_thinkpad_rate12_h1=False, worker_count_per_machine=1, threads=1,
                 min_free_disk_bytes=10*1024**3, all_parent_scientific_and_resource_gates_required=True,
                 source_ready=False, receiver_independent_inputs_registered=False,
                 real_input_preflight_passed=False, remote_shard_host_acks_verified=False,
                 case_indexing='original_global_h1_ordinals_no_renumbering',
                 superseded_job_ids=[original_id(1,r) for r in RECEIVERS],
                 retained_job_ids=[original_id(h,r) for h in (2,3) for r in RECEIVERS])
    for key, value in fixed.items():
        exact(plan, key, value)
    for key in ('authorization', 'supersession_policy', 'case_identity_rule', 'shard_preflight_rule', 'aggregation_rule'):
        require(isinstance(plan.get(key), str) and plan[key].strip(), f'{key} is required')
    inputs = plan.get('h1_input_policy')
    for key, value in dict(producer_owner='DESKTOP-BIIAJA2', hydrophone=1, canonical_population_cases=9024,
                           canonical_input_manifest_sha256=None, source_commit=None, graph_sha256=None,
                           registered=False, shared_full_manifest_required=True,
                           independent_per_host_reconstruction_allowed=False).items():
        exact(inputs, key, value)
    require(isinstance(inputs.get('delivery_rule'), str) and inputs['delivery_rule'].strip(), 'input delivery rule required')
    jobs = plan.get('jobs')
    require(isinstance(jobs, list) and len(jobs) == 4, 'four replacement H1 jobs required')
    seen, by_receiver, all_jobs = set(), {r:set() for r in RECEIVERS}, {}
    retained = [j for j in queue['jobs'] if j['job_id'] in plan['retained_job_ids']]
    for j in retained:
        all_jobs[j['job_id']] = j
    canonical = [(p,c,s,f) for p in ('p025','p05','p15') for c in (1,2,3,4) for s in range(0,31,2) for f in range(1,48)]
    for job in jobs:
        require(isinstance(job, dict), 'job must be an object')
        shard, receiver = job.get('shard'), job.get('receiver')
        require(type(shard) is int and shard in OWNERS and isinstance(receiver,str) and receiver in RECEIVERS, 'foreign shard/receiver')
        require((shard,receiver) not in seen, 'duplicate shard/receiver')
        seen.add((shard,receiver))
        h = shard+1
        for key,value in dict(job_id=shard_id(shard,receiver), owner=OWNERS[shard],
                              host_alias='H2 machine' if shard==1 else 'Acer', owner_primary_hydrophone=h,
                              hydrophone=1, captures=[1,2] if shard==1 else [3,4],
                              case_ranges=RANGES[shard], cases=4512,
                              state='queued_pending_rate14_preparation', source_commit=None, input_manifest_sha256=None,
                              source_ready=False, independent_reference_ready=False, execution_confirmed=False,
                              host_ack_required=True, external_predecessor_job_ids=[original_id(h,r,'R12') for r in RECEIVERS],
                              run_after_job_ids=[original_id(h,r) for r in RECEIVERS] if receiver==RECEIVERS[0] else [shard_id(shard,RECEIVERS[0])],
                              output_namespace=f'n2048-r14-h1-shard{shard}-20261217-001/{"daria" if receiver==RECEIVERS[0] else "iris"}').items():
            exact(job,key,value)
        indices=[]
        require(all(type(c) is int for c in job['captures']), 'capture IDs must be integers')
        for bounds in job['case_ranges']:
            require(isinstance(bounds,list) and len(bounds)==2 and all(type(x) is int for x in bounds), 'ranges require integer inclusive bounds')
            indices.extend(range(bounds[0],bounds[1]+1))
        require(len(indices)==len(set(indices))==4512, 'duplicate/wrong-size shard coverage')
        expected={i for i,(_,capture,_,_) in enumerate(canonical,1) if capture in job['captures']}
        require(set(indices)==expected, 'global H1 capture/range mapping differs')
        require(not (set(indices)&by_receiver[receiver]), 'shards overlap')
        by_receiver[receiver].update(indices)
        all_jobs[job['job_id']]=job
    require(seen=={(s,r) for s in OWNERS for r in RECEIVERS}, 'missing shard receiver')
    require(all(v==set(range(1,9025)) for v in by_receiver.values()), 'H1 coverage is not exactly 1-9024 per receiver')
    require(len(all_jobs)==8 and sum(j['cases'] for j in all_jobs.values())==54144, 'effective population changed')
    require(not (set(plan['superseded_job_ids'])&set(all_jobs)), 'superseded H1 jobs remain active')
    visited, active = set(), set()
    def visit(identifier):
        require(identifier not in active, 'dependency cycle')
        if identifier in visited:
            return
        active.add(identifier)
        job=all_jobs[identifier]
        for dep in job['run_after_job_ids']:
            require(dep in all_jobs and all_jobs[dep]['owner']==job['owner'], 'missing/cross-host quarter predecessor')
            visit(dep)
        active.remove(identifier);visited.add(identifier)
    for identifier in all_jobs:
        visit(identifier)
    return dict(status='valid_redistributed_queue_only', effective_jobs=8, planned_cases=54144,
                h1_cases_per_receiver=9024, h1_cases_per_host_per_receiver=4512,
                execution_confirmed=False, automatic_consumer_installed=False, automatic_launch_authorized=False)


def validate_active(root=ROOT):
    root=Path(root)
    pointer=json.loads((root/'ACTIVE_QUEUE.json').read_text())
    for key,value in dict(schema_version=1, kind='h1_redistribution', plan_path=PLAN_PATH,
                          parent_queue_sha256=PARENT_SHA,
                          superseded_job_ids=[original_id(1,r) for r in RECEIVERS],
                          automatic_consumer_installed=False, automatic_launch_authorized=False).items():
        exact(pointer,key,value)
    data=(root/PLAN_PATH).read_bytes()
    require(pointer.get('plan_sha256')==hashlib.sha256(data).hexdigest(), 'Active redistribution hash differs')
    plan=json.loads(data)
    result=validate_redistribution(plan,root=root)
    withdrawal=json.loads((root/PLAN_PATH).with_name('thinkpad-withdrawal.json').read_text())
    old_ack_path='acknowledgements/thinkpad-queued-001/host-ack.json'
    old_ack_sha='2443b5ae45dec00bcd76db6274312b7fba2bfdbfb265a6955c11bd4ca874c224'
    for key,value in dict(schema_version=1, redistribution_id=plan['redistribution_id'],
                          actual_hostname='gabiel-ThinkPad-L440',
                          status='original_h1_rate14_assignments_withdrawn_before_launch',
                          original_ack_path=old_ack_path, original_ack_sha256=old_ack_sha,
                          original_queue_sha256=PARENT_SHA, redistribution_sha256=pointer['plan_sha256'],
                          withdrawn_job_ids=plan['superseded_job_ids'],
                          replacement_job_ids=[job['job_id'] for job in plan['jobs']],
                          original_source_and_input_pins_were_null=True, original_queue_was_not_armed=True,
                          no_local_rate14_execution_or_consumer_found=True, original_queue_and_ack_preserved=True,
                          rate12_h1_ownership_changed=False, rate12_sources_inputs_outputs_or_services_changed=False,
                          remote_shard_host_acknowledgements_verified=False, new_numerical_execution=False,
                          completion_claim=False).items():
        exact(withdrawal,key,value)
    require(hashlib.sha256((root/old_ack_path).read_bytes()).hexdigest()==old_ack_sha, 'Historical ThinkPad ACK changed')
    return dict(result,plan_sha256=pointer['plan_sha256'])


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root',type=Path,default=ROOT)
    args=parser.parse_args()
    print(json.dumps(validate_active(args.root),indent=2,sort_keys=True))


if __name__=='__main__':
    main()
