"""Register the authorized H3 tail without changing the active campaign."""
from pathlib import Path
import datetime as dt,hashlib,json,sys,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_recovery003 as R
import h3_status_journal as J
Q=R.Q
OUT=Q.ROOT/'outputs/iris-r12-h3-tail-queue-001'
sys.path.insert(0,str(Q.RUNNER))
from prepare_iris_campaign import population

def sha(path):
    with Path(path).open('rb') as stream:return hashlib.file_digest(stream,'sha256').hexdigest()

def write(name,value):
    path=OUT/name;path.parent.mkdir(parents=True,exist_ok=True)
    data=(json.dumps(value,indent=2,ensure_ascii=False)+'\n').encode() if not isinstance(value,str) else value.encode()
    with path.open('xb') as stream:stream.write(data)

def main():
    assert not OUT.exists(),'Queue already exists; do not replace its registration'
    R.check();ids=population(3)
    run=tomllib.loads((R.OUTPUT/'run.toml').read_text())
    assert len(ids)==len(set(ids))==9024 and run['case_ids']==ids[:6000]
    assert sha(R.OUTPUT/'run.toml')=='572af9c7dea5a9f3129dd352ece8e811e400abe35d9a79e60283bcc3179a3919'
    assert sha(Q.REFERENCE)==Q.REFERENCE_SHA
    refs=tomllib.loads(Q.REFERENCE.read_text())
    assert set(refs['cases'])==set(ids[:8272])
    bundle=tomllib.loads((Q.INPUTS/'completion.toml').read_text())
    assert bundle['case_ids']==ids[:6000]
    dispatch=json.loads((R.ORIGINAL_QUEUE/'dispatch-queue.json').read_text())
    jobs=[]
    for number,start,end in [(2,6001,8272),(3,8273,9024)]:
        job_id=f'IRIS-R12-H3-{number:03d}'
        original=next(j for j in dispatch['pending_jobs'] if j['job_id']==job_id)
        assert (original['case_start'],original['case_end'])==(start,end)
        selected=ids[start-1:end]
        jobs.append(dict(original,queue_order=number-1,case_ids=selected,
            requested=True,authorized=True,executable=False,launched=False,completed_cases=0,
            after_job_id=f'IRIS-R12-H3-{number-1:03d}',
            output=str(Q.ROOT/f'outputs/iris-r12-h3-cases-{start}-{end}-001'),
            existing_reference_cases=sum(c in refs['cases'] for c in selected),
            existing_input_cases=len(set(selected)&set(bundle['case_ids'])),
            execution_source_commit=None,input_bundle=None,input_bundle_sha256=None,
            source_admission_required='Separate immutable tail registration after independent input/reference delivery; current adapter is pinned to cases 1-6000'))
    assert len(jobs[0]['case_ids'])==2272 and len(jobs[1]['case_ids'])==752
    assert ids[:6000]+jobs[0]['case_ids']+jobs[1]['case_ids']==ids
    OUT.mkdir()
    utc=dt.datetime.now(dt.timezone.utc).isoformat()
    queue={'schema_version':1,'queue_id':'acer-iris-h3-tail-6001-9024-001','created_utc':utc,
        'authorization':'User requested: queue 6000-9024 too. Case 6000 is already in the active run; additional cases are 6001-9024.',
        'state':'queued_blocked_on_canonical_artifacts','new_cases':3024,'total_h3_population':9024,
        'receiver':'IRIS-BP','hydrophone':3,'N':1024,'rate':'1/2','workers':1,'numerical_threads':1,
        'baseline_likelihood':'legacy','native_bp_iterations_per_call':8,'native_maximum_bp_calls':4,
        'native_strict_early_stopping':True,'automatic_failure_retry':False,
        'baseline_receiver_source_commit':Q.SOURCE,'dispatch_commit':Q.DISPATCH,
        'predecessor':{'job_id':Q.JOB,'output':str(R.OUTPUT),'queue':str(R.QUEUE),
            'run_sha256':sha(R.OUTPUT/'run.toml'),'case_start':1,'case_end':6000,'required_completed_cases':6000},
        'jobs':jobs,'network_required_for_numerical_execution':False,
        'offline_ready':False,'offline_readiness_reason':'Additional canonical arrays, final 752 independent references and separate pinned input adapter are not yet available.',
        'launch_gates':['All predecessor cases and raw-state/receipt/marker hashes authenticated',
            'Predecessor worker/controller and machine numerical locks released; no overlap',
            'Independent five-field references and canonical arrays verified exactly for each new case',
            'Separate clean source and immutable input/reference/adapter registration; existing output and 6000-case bundle unchanged',
            'Native tests plus two-case native/optimized raw and BP equivalence preflight passed',
            'Saved-state lossless readback and hash checks, scoring order, actual native work counts verified',
            'At least 10 GiB free plus measured remaining checkpoint estimate with 50 percent margin',
            'Preserve native rejections in the denominator; never present a partial range as a full curve']}
    write('queue.json',queue)
    write('active-status-at-registration.json',J.latest(R.OUTPUT/'status.json'))
    write('coverage-verification.json',{'status':'passed','canonical_population_sha256':hashlib.sha256(('\n'.join(ids)+'\n').encode()).hexdigest(),
        'active_cases':6000,'new_cases':3024,'union_cases':9024,'duplicate_cases':0,'gaps':0,
        'additional_inputs_available':0,'additional_independent_references_available':2272,'missing_independent_references':752,
        'reference_sha256':Q.REFERENCE_SHA,'existing_bundle_completion_sha256':sha(Q.INPUTS/'completion.toml'),
        'active_run_sha256':sha(R.OUTPUT/'run.toml'),'active_run_modified':False})
    write('case-order.tsv','index\tcase_id\tjob_id\tindependent_reference_available\n'+''.join(
        f'{i+1}\t{case}\tIRIS-R12-H3-{2 if i<8272 else 3:03d}\t{str(case in refs["cases"]).lower()}\n'
        for i,case in enumerate(ids) if i>=6000))
    # Keep existing reference bytes/values as independent expectations. This is
    # an export request, never a claim that the physical arrays already exist.
    fields=['payload_sha256','transmitted_sha256','replayed_sha256','noise_sha256','received_sha256']
    header={'schema_version':1,'ofdm_n':1024,'rate_numerator':1,'rate_denominator':2,'hydrophone':3,
        'case_ids':ids[6000:8272],'required_hash_fields':fields,'reference_table_sha256':Q.REFERENCE_SHA}
    lines=[k+' = '+json.dumps(v) for k,v in header.items()]
    expected={}
    for case in ids[6000:8272]:
        values={k:refs['cases'][case][k] for k in ('snapshot','payload_seed','noise_seed','payload_bits',*fields,'configuration_sha256')}
        expected[case]=values;lines+=['','[cases.'+json.dumps(case)+']']+[k+' = '+json.dumps(v) for k,v in values.items()]
    text='\n'.join(lines)+'\n'
    parsed=tomllib.loads(text);assert parsed['cases']==expected and parsed['case_ids']==ids[6000:8272]
    write('requests/cases-6001-8272/canonical-input-request.toml',text)
    for pilot in ('p05','p15'):
        source=Q.RUNNER/'requests/h3-r05-canonical-inputs-6000-20261213-001/configs'/f'n1024-r05-{pilot}.toml'
        assert all(refs['cases'][case]['configuration_sha256']==sha(source) for case in ids[6000:8272] if case.startswith(pilot+'-'))
        target=OUT/'requests/cases-6001-8272/configs'/source.name;target.parent.mkdir(exist_ok=True)
        target.write_bytes(source.read_bytes())
    write('requests/cases-8273-9024/independent-reference-request.json',{'schema_version':1,'hydrophone':3,'N':1024,'rate':'1/2',
        'case_start':8273,'case_end':9024,'case_ids':ids[8272:],'required_hash_fields':fields,
        'reference_status':'missing','physical_arrays_status':'missing','hashes_invented':False,
        'requirements':'Independent p15/Red4 references with configuration/graph/capture/runtime/source provenance, then a separately pinned input-only array bundle. Locally generated arrays must not certify their own reference hashes.'})
    write('README.md',f'''# Acer IRIS H3 remaining cases

The user queued the rest of N=1024, rate 1/2, H3. Case 6000 already belongs to the active output, so this adds **6001–9024: 3024 cases**, with no duplicates or gaps.

| Order | Job | Cases | Current prerequisite |
| --- | --- | --- | --- |
| 1 | IRIS-R12-H3-002 | 6001–8272 (2272) | Canonical physical-array export and new immutable bundle/adapter pins |
| 2 | IRIS-R12-H3-003 | 8273–9024 (752) | Independent p15/Red4 references, canonical arrays and new immutable pins |

The active IRIS output is `{R.OUTPUT}` with run SHA `{sha(R.OUTPUT/'run.toml')}`. It continues unchanged through case 6000. Each follow-up uses a separate output and starts only after its predecessor completes and releases its locks. The existing 6000-case input bundle is not extended or rewritten.

**This queue is blocked, not executable or offline-ready yet.** The only published canonical-array release covers cases 1–6000. The pinned loader at `{Q.SOURCE}` explicitly admits only that bundle. New tail arrays and loader/reference pins must be separately registered; dropping another folder into place cannot satisfy the current loader.

For the canonical producer: `requests/cases-6001-8272/canonical-input-request.toml` contains the existing independent five-field expectations and seed/snapshot/configuration records. Export input arrays only on the pinned canonical host; do not run a receiver or replace expected hashes to match an export. Deliver immutable completion, request and provenance hashes, case metadata, array bytes and an archive checksum. The final 752 case IDs are listed separately because the archived independent references are missing. Obtain and register those references with independent provenance before producing/validating their array bundle.

Receiver likelihood, native stopping and BP budgets remain unchanged: legacy likelihood, at most four calls, eight iterations per call, one worker/thread. Native tests, a two-case preflight, complete raw/BP equality, state round trips and measured storage checks gate each launch. Preserve unsuccessful decode outcomes and all states; no automatic retry of a failed execution. Keep at least 10 GiB free plus the remaining-state estimate and 50% margin. Full-population completion may be claimed only after the disjoint three ranges together authenticate all 9024 cases.

Automatic follow-up in this chat checks for the missing delivery and prepares a separately registered offline runner when it becomes available. The queue and scientific state remain local while internet is unavailable. Numerical execution will not require internet once inputs and the runner are staged. This registration does not claim that the tail has launched.
''')
    write('implementation/prepare_iris_tail_queue.py',Path(__file__).read_text(encoding='utf-8'))
    files={str(p.relative_to(OUT)).replace('\\','/'):{'bytes':p.stat().st_size,'sha256':sha(p)} for p in OUT.rglob('*') if p.is_file()}
    write('manifest.json',{'schema_version':1,'files':files})
    print(json.dumps({'status':queue['state'],'queue':str(OUT),'new_cases':3024,'jobs':[j['job_id'] for j in jobs],
        'coverage':'9024 unique cases, no overlap or gaps','receiver_runs_started':0},indent=2),flush=True)

if __name__=='__main__':main()
