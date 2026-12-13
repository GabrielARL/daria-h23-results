"""Publish the tail queue, concrete canonical-delivery request and prefix completion."""
from pathlib import Path
import datetime as dt,json,sys,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import finalize_iris_publication003 as F
import prepare_iris_tail_queue as T
import h3_status_journal as J
from iris_h3_handoff_gate import lock_existing
P=F.W.P
P.OUT=T.OUT;P.STAGE=T.OUT/'publication'
P.PREFIX='experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001'

def prepare():
    R=T.R;Q=T.Q
    registered=json.loads((T.OUT/'manifest.json').read_text())
    files={}
    for name,record in registered['files'].items():
        data=(T.OUT/name).read_bytes()
        assert len(data)==record['bytes'] and P.sha(data)==record['sha256']
        files[name]=data
    files['queue-manifest.json']=(T.OUT/'manifest.json').read_bytes()
    queue=json.loads(files['queue.json'])
    assert queue['new_cases']==3024 and not queue['offline_ready']
    ids=T.population(3)
    assert ids[:6000]+queue['jobs'][0]['case_ids']+queue['jobs'][1]['case_ids']==ids
    with lock_existing([R.QUEUE/'watcher.lock',R.OUTPUT/'controller.lock',Q.RUNTIME/'tmp/jadejcade-r3-exclusive.lock']):
        assert T.sha(R.OUTPUT/'run.toml')==queue['predecessor']['run_sha256']
        state=J.latest(R.OUTPUT/'status.json');watcher=J.latest(R.QUEUE/'status.json')
        assert state['state']=='complete' and state['completed_cases']==6000
        assert state['authenticated_case_state_hashes'] and state['worker_exit_code']==0
        assert watcher['phase']=='complete'
        for name in ('completion.toml','summary.toml'):
            files['predecessor/'+name]=(R.OUTPUT/name).read_bytes()
        completion=tomllib.loads(files['predecessor/completion.toml'].decode())
        assert completion['run_sha256']==queue['predecessor']['run_sha256']
        assert completion['completed_cases']==6000 and not completion['population_complete']
        assert completion['summary_sha256']==P.sha(files['predecessor/summary.toml'])
        files['predecessor/controller-final-status.json']=(json.dumps(state,indent=2)+'\n').encode()
        evidence={'observed_utc':dt.datetime.now(dt.timezone.utc).isoformat(),
            'status':'prefix_complete','completed_cases':6000,'run_sha256':completion['run_sha256'],
            'controller_final_state_hash_audit_passed':True,'worker_exit_code':0,
            'watcher_controller_and_numerical_locks_acquired':True,
            'tail_cases_executed':0,'active_output_modified':False,
            'scope':'Completion/summary report and launch eligibility observation; full states and case receipts remain preserved locally.'}
        files['predecessor/completion-observed.json']=(json.dumps(evidence,indent=2)+'\n').encode()
    automation={'automation_id':'3c4965a5-0658-4154-b0c0-8b9e1c7df69a','state':'ACTIVE','destination':'current chat',
        'interval_minutes':15,'purpose':'Prepare canonical delivery and automatically launch the two authorized tail jobs when all scientific and predecessor gates pass.',
        'no_repeat_notifications_while_blocked':True,'stop_after':'Both tail jobs completed and all 9024 cases authenticated/published; or cancellation/failure requiring review.'}
    files['automatic-follow-up.json']=(json.dumps(automation,indent=2)+'\n').encode()
    files['implementation/publish_iris_tail_queue.py']=Path(__file__).read_bytes()
    request_sha=P.sha(files['requests/cases-6001-8272/canonical-input-request.toml'])
    message=('Queue Acer IRIS H3 cases 6001-9024; request missing canonical inputs and references\n\n'
        'The user requested the remaining 6000-9024 range. Case 6000 already belongs to the completed prefix; '
        'queue 3024 additional cases without overlap: IRIS-R12-H3-002 is 6001-8272 (2272), then IRIS-R12-H3-003 '
        'is 8273-9024 (752). Exact case IDs and coverage evidence give 9024 unique cases with no gaps.\n\n'
        'The prefix now completed all 6000 cases. Its controller authenticated all case-state hashes and exited 0; '
        'watcher, controller and machine numerical locks are released. Publish its completion/summary report while '
        'preserving the complete raw states and receipts locally. Prefix run SHA '
        +completion['run_sha256']+'. This commit does not claim a full-population run or a tail launch.\n\n'
        'NEEDED FROM THE CANONICAL PRODUCER: export independent physical arrays for H3 N=1024 rate 1/2 '
        'cases 6001-8272 against the supplied existing five-field reference expectations. Request SHA-256 '
        +request_sha+'. Produce inputs only, with completion/request/provenance pins, metadata, lossless object bytes '
        'and archive checksum. Do not rewrite the original 6000-case bundle or replace expected hashes to match an export. '
        'For cases 8273-9024, independently register the missing p15/Red4 reference hashes and provenance first, then '
        'provide their canonical arrays. The 752 missing IDs are listed; their hashes have not been fabricated.\n\n'
        'The source 4605e5f input loader explicitly admits only the old bundle. Separately register tail bundle/reference '
        'pins and a compatible loader/source before launch; preserve receiver algorithms, legacy likelihood, strict stopping '
        'and at most four native BP calls of eight iterations each. One numerical worker/thread, separate outputs, '
        'no predecessor overlap, two-case native/raw/BP equivalence and checkpoint preflight, measured storage budget '
        'and 10 GiB reserve remain required. Every rejection stays in the denominator. No silent failed-execution retry.\n\n'
        'Both tail jobs are queued but blocked, not currently offline-ready. Automatic follow-up in the existing chat '
        'checks for delivery, stages and validates it, and launches after all gates pass. Once staged, numerical execution '
        'will use local inputs/runtime and a local offline handoff. Existing scientific files are unchanged.\n')
    files['manifest.json']=(json.dumps({'files':{k:{'bytes':len(v),'sha256':P.sha(v)} for k,v in files.items()}},indent=2)+'\n').encode()
    P.STAGE.mkdir()
    for name,data in files.items():
        p=P.STAGE/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data)
    (P.OUT/'commit-message.txt').write_text(message,encoding='utf-8')

if __name__=='__main__':
    if not P.STAGE.exists():prepare()
    F.main()
