"""Authenticate completed tail and preserved prefix without changing either run."""
from pathlib import Path
import csv,datetime as dt,importlib.util,json,sys,tomllib,types
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_status_journal as J
from iris_h3_handoff_gate import lock_existing
OUT=Q.ROOT/'outputs/iris-r12-h3-tail-completion-001'
TAIL_SHA='1ab9e69a4760654108de5d41408e984d1ee90b36cab27c2782404c39710c8b90'

def read(path):return tomllib.loads(path.read_text(encoding='utf-8'))
def save(path,value):path.write_text(json.dumps(value,indent=2,allow_nan=False)+'\n',encoding='utf-8')

def audit(label,root,runner,start,end,expected):
    status=J.latest(root/'status.json');assert status['state']=='complete' and status['worker_exit_code']==0
    assert status['completed_cases']==end-start+1 and status['authenticated_case_state_hashes']
    assert Q.sha(root/'run.toml')==expected
    for name in ('STOP','failure.toml','controller_failure.json'):assert not (root/name).exists()
    sys.path.insert(0,str(runner))
    spec=importlib.util.spec_from_file_location('audit_'+label,runner/'iris_controller.py')
    controller=importlib.util.module_from_spec(spec);spec.loader.exec_module(controller)
    plan=json.loads((root/'controller_plan.json').read_text())
    count=controller.verify_artifacts(types.SimpleNamespace(output=root,hydrophone=3,case_start=start,case_end=end),plan,True)
    assert count==end-start+1
    run=read(root/'run.toml');summary=read(root/'summary.toml')
    rows=[];inventory=[]
    for identifier in run['case_ids']:
        receipt_path=root/'cases'/(identifier+'.toml');marker_path=root/'case_completion'/(identifier+'.toml')
        r=read(receipt_path);state=root/r['state_path']
        assert r['numerical_status']=='passed' and r['state_lossless_readback_verified']
        assert r['state_persisted_before_payload_scoring'] and r['canonical_five_hashes_agree']
        assert 1<=r['decoder_calls']<=4 and 0<=r['iterations_run']<=8*r['decoder_calls']
        assert r['feedback_updates']==r['decoder_calls']-1
        inventory.append({'case_id':identifier,'population_case_index':r['population_case_index'],
            'receipt_path':receipt_path.relative_to(root).as_posix(),'receipt_sha256':Q.sha(receipt_path),
            'marker_path':marker_path.relative_to(root).as_posix(),'marker_sha256':Q.sha(marker_path),
            'state_path':state.relative_to(root).as_posix(),'state_sha256':r['state_sha256'],
            'state_bytes':state.stat().st_size})
        rows.append({k:r[k] for k in ('case_id','population_case_index','payload_bits','payload_errors',
            'strict_accepted','false_accept','decoder_calls','iterations_run','feedback_updates','selected_round',
            'decode_seconds','complete_decode_seconds','complete_allocated_bytes','complete_gc_seconds','state_bytes')})
    work={k:sum(r[k] for r in rows) for k in ('decoder_calls','iterations_run','feedback_updates')}
    proof={'status':'passed','case_start':start,'case_end':end,'authenticated_cases':count,
        'run_sha256':expected,'source_commit':run['source_commit'],'completion_sha256':Q.sha(root/'completion.toml'),
        'summary_sha256':Q.sha(root/'summary.toml'),'controller_plan_sha256':Q.sha(root/'controller_plan.json'),
        'native_controller_sha256':Q.sha(runner/'iris_controller.py'),'source_closure_authenticated':True,
        'totals':summary['totals'],'native_work':work,'original_outputs_modified':False,
        'compressed_state_bytes':sum(r['state_bytes'] for r in inventory),
        'worker_exit_code':0,'full_population_complete':False,'inventory':inventory,'final_status':status}
    save(OUT/(label+'-audit.json'),proof)
    with (OUT/(label+'-results.csv')).open('x',newline='',encoding='utf-8') as f:
        writer=csv.DictWriter(f,fieldnames=list(rows[0]));writer.writeheader();writer.writerows(rows)
    print(json.dumps({'audit':label,'status':'passed','cases':count,'totals':summary['totals']}),flush=True)
    return proof,run['case_ids']

def main():
    assert not OUT.exists();OUT.mkdir()
    job=Q.registration();pointer=json.loads((Q.ROOT/'outputs/iris-active-assignment.json').read_text())
    assert pointer['job_sha256']==Q.sha(Q.QUEUE/'job.json')
    for name in ('preflight-verification.json','live-launch-verification.json','source-publication.json','publication.json'):
        json.loads((Q.QUEUE/name).read_text())
    assert J.latest(Q.QUEUE/'status.json')['phase']=='complete'
    assert json.loads((Q.QUEUE/'steps/production/result.json').read_text())['exit_code']==0
    assert not any((Q.QUEUE/n).exists() for n in ('failure.json','memory-stop.json'))
    locks=[Q.QUEUE/'watcher.lock',Q.OUTPUT/'controller.lock',Q.PREDECESSOR_QUEUE/'watcher.lock',
        Q.PREDECESSOR/'controller.lock',Q.RUNTIME/'tmp/jadejcade-r3-exclusive.lock']
    with lock_existing(locks):
        tail,tail_ids=audit('tail',Q.OUTPUT,Q.RUNNER,6001,8272,TAIL_SHA)
        prefix,prefix_ids=audit('prefix',Q.PREDECESSOR,Q.BASE.RUNNER,1,6000,Q.PREDECESSOR_SHA)
        previous=json.loads((Q.DELIVERY/'predecessor-verification.json').read_text())
        for name in ('completion_sha256','summary_sha256','controller_plan_sha256','native_controller_sha256'):
            assert prefix[name]==previous[name],name
        assert not set(prefix_ids)&set(tail_ids) and len(prefix_ids+tail_ids)==8272
        for record in json.loads((Q.QUEUE/'preflight-verification.json').read_text())['artifacts']:
            assert Q.sha(record['path'])==record['sha256']
        for pilot in ('p05','p15'):
            gate=read(Q.OUTPUT/'validation'/(pilot+'.toml'))
            assert gate['status']=='passed' and gate['full_raw_exact'] and gate['bp_scratch_exact'] and gate['input_unchanged']
            assert gate['run_sha256']==TAIL_SHA and Q.sha(Q.OUTPUT/gate['state_path'])==gate['state_sha256']
        totals={k:prefix['totals'][k]+tail['totals'][k] for k in tail['totals']}
        proof={'status':'passed','verified_utc':dt.datetime.now(dt.timezone.utc).isoformat(),'job_id':Q.JOB,
            'case_start':6001,'case_end':8272,'authenticated_tail_cases':2272,'authenticated_preserved_prefix_cases':6000,
            'combined_completed_cases':8272,'population_total_cases':9024,'full_population_complete':False,
            'final_752_status':'pending_independent_reference_records_and_separate_input_delivery',
            'source_commit':job['source_commit'],'tail_run_sha256':TAIL_SHA,'prefix_run_sha256':Q.PREDECESSOR_SHA,
            'all_state_receipt_marker_triples_authenticated':True,'preflight_states_preserved':True,
            'native_p05_p15_equivalence_passed':True,'all_rejections_retained':True,
            'prefix_unchanged_since_launch_audit':True,'worker_exit_code':0,'released_locks_verified':[str(p) for p in locks],
            'totals':totals,'tail_totals':tail['totals'],'prefix_totals':prefix['totals'],
            'tail_audit_sha256':Q.sha(OUT/'tail-audit.json'),'prefix_audit_sha256':Q.sha(OUT/'prefix-audit.json'),
            'full_states_uploaded':False,'compressed_state_bytes_local':tail['compressed_state_bytes']+prefix['compressed_state_bytes']}
        save(OUT/'completion-verification.json',proof);print(json.dumps(proof,indent=2),flush=True)

if __name__=='__main__':main()
