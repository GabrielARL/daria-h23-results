"""Publish immutable tail launch evidence and a verified partial result snapshot."""
from pathlib import Path
import datetime as dt,json,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_status_journal as J
from iris_h3_tail_handoff import read,toml,no_failure,case_artifacts
import finalize_iris_publication003 as F
P=F.W.P
P.OUT=Q.QUEUE;P.STAGE=Q.QUEUE/'publication'
P.PREFIX='experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-8272-launched-001'

def prepare():
    job=Q.registration();no_failure();proof=read(Q.QUEUE/'live-launch-verification.json')
    assert proof['status']=='verified_live_production' and proof['authenticated_first_cases']==18
    assert not P.STAGE.exists()
    run=toml(Q.OUTPUT/'run.toml');run_sha=Q.sha(Q.OUTPUT/'run.toml')
    status=J.latest(Q.OUTPUT/'status.json');count=(status.get('progress') or {}).get('completed_cases',status.get('completed_cases',0))
    assert count>=proof['completed_cases_at_verification']
    files={name:(Q.QUEUE/name).read_bytes() for name in ('job.json','startup-registration.toml',
        'receiver-source-comparison.json','source-publication.json','preflight-verification.json',
        'launch-confirmed.json','live-launch-verification.json')}
    for label,record in job['files'].items():
        data=(Q.QUEUE/record['snapshot']).read_bytes();assert Q.sha(Path(record['path']))==record['sha256']
        files['frozen-registration/'+label]=data
    for name in ('run.toml','startup_adapter.toml','controller_plan.json','controller_launch.json','validation/p05.toml','validation/p15.toml'):
        files['execution/'+name]=(Q.OUTPUT/name).read_bytes()
    for name in ('command.json','result.json','stdout.log','stderr.log'):
        files['preflight/'+name]=(Q.QUEUE/'steps/two-case-preflight'/name).read_bytes()
    files['implementation/publish_iris_h3_tail.py']=Path(__file__).read_bytes()
    totals={k:0 for k in ('payload_errors','payload_bits','strict_accepted','decoder_calls','iterations_run','feedback_updates')}
    inventory=[]
    for identifier in run['case_ids'][:count]:
        artifacts,size,work=case_artifacts(identifier,run_sha);inventory+=artifacts
        receipt=toml(Q.OUTPUT/'cases'/(identifier+'.toml'))
        for key in totals:totals[key]+=int(receipt[key])
        for folder in ('cases','case_completion'):
            path=folder+'/'+identifier+'.toml';files['execution/'+path]=(Q.OUTPUT/path).read_bytes()
    snapshot={'status':'verified_partial_results','utc':dt.datetime.now(dt.timezone.utc).isoformat(),
        'job_id':Q.JOB,'case_start':6001,'case_end':8272,'target_cases':2272,'completed_cases':count,
        'completed_predecessor_cases':6000,'combined_prefix_and_tail_cases':6000+count,
        'tail_first_case':run['case_ids'][0],'tail_last_completed_case':run['case_ids'][count-1],
        'run_sha256':run_sha,'source_commit':job['source_commit'],'totals':totals,
        'all_rejections_retained':True,'full_population_complete':False,'final_752_pending':True,
        'states_authenticated_locally':count,'full_states_uploaded':False,'artifacts':inventory}
    files['partial-results.json']=json.dumps(snapshot,indent=2).encode()
    files['current-status.json']=json.dumps(status,indent=2).encode()
    files['README.md']=(f'# Acer IRIS H3 tail launched\n\n'
        f'N=1024, rate 1/2; cases 6001–8272. Source `{job["source_commit"]}`. '
        f'This publication authenticates {count} completed tail cases ({6000+count} including the preserved prefix).\n\n'
        'All source/input tests and the two-case raw/BP equality and lossless-state preflight passed. '
        'Production reuses both preflight cases. The native p05 and p15 gates both passed. '
        'Liveness was verified through the owning supervisors and advancing completed work.\n\n'
        'One worker/thread, fully local offline runtime and inputs, unchanged receiver algorithms, '
        'legacy likelihood, native strict stopping, maximum four BP calls of eight iterations. '
        '83 existing receiver/controller/source files are byte-identical to the baseline. '
        'All 6000 predecessor states, receipts and markers were reauthenticated before launch.\n\n'
        'Receipts and completion markers for the snapshot are included; lossless compressed states '
        'remain locally preserved and their hashes are included. This is a partial result, not a '
        'complete 9024-case result. Cases 8273–9024 remain pending independent reference records.\n').encode('utf-8')
    files['manifest.json']=json.dumps({'files':{k:{'bytes':len(v),'sha256':P.sha(v)} for k,v in files.items()}},indent=2).encode()
    P.STAGE.mkdir()
    for name,data in files.items():
        target=P.STAGE/name;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(data)
    message=(f'Launch offline IRIS H3 tail 6001-8272; publish {count} verified cases\n\n'
        f'N=1024, rate 1/2, source {job["source_commit"]}. Preserve the completed '
        '6000-case prefix unchanged after reauthenticating every state/receipt/marker triple. '
        'The independent canonical input verifier passed all 2272 cases and 5015 objects. '
        'Source tests passed: 37 Python tests (one POSIX-only skip), 74 native Julia checks, '
        'six Windows startup checks and 40 bundle checks.\n\n'
        'Two-case full raw/BP exact equality and lossless-state preflight passed; production '
        'reused both states. Native p05 and p15 equivalence gates passed, and both owning '
        'supervisors showed fresh heartbeats plus new completed work. One worker/thread, '
        'offline execution, 1000M heap hint, 3.5 GiB memory stop threshold, and 10 GiB disk '
        'reserve plus measured remaining states with 50% margin. No automatic failed-run retry.\n\n'
        f'This snapshot authenticates {count} tail states with receipts and completion markers; '
        f'combined coverage is {6000+count}/9024. Full lossless states remain locally preserved. '
        'All rejected outcomes remain in the denominator. Receiver algorithms, legacy likelihood '
        'and native maximum four BP calls of eight iterations are unchanged.\n\n'
        'STILL NEEDED: independent p15/Red4 reference records for cases 8273-9024, then a '
        'separate canonical input delivery. User disposition: no archive known; keep 752 '
        'pending. Do not substitute regenerated reference hashes or claim full population completion.\n')
    (Q.QUEUE/'commit-message.txt').write_text(message,encoding='utf-8')
    print(json.dumps({'status':'staged','files':len(files),'completed_tail_cases':count}),flush=True)

if __name__=='__main__':
    if not P.STAGE.exists():prepare()
    F.main()
