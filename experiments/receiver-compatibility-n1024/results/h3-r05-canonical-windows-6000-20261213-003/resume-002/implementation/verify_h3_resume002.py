"""Wait for exact revalidation and new production on every resumed lane."""
from pathlib import Path
import datetime as dt,json,sys,time,tomllib
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_half_resume002_audit as A
import h3_half_resume_controller as OLD
import h3_status_journal as J

def ready(proof):
    if (A.RUN/'failure.json').exists() or (A.RUN/'STOP').exists():
        raise RuntimeError('Resume stopped; preserve failure and inspect before retrying')
    s=J.latest(A.RUN/'status.json')
    assert s.get('resume_id')=='h3-r05-resume-002'
    rows=s.get('worker_status',[])
    return s if s.get('phase')=='campaign_running' and s.get('cpu_active_workers_since_poll')==8 and len(rows)==8 \
        and all(r.get('kind')=='campaign' and r.get('done',0)>proof['completed_by_lane'][str(r['lane'])] for r in rows) else None

def main():
    proof=json.loads((A.RESUME/'preservation-proof.json').read_text())
    deadline=time.monotonic()+2400;last=None
    while time.monotonic()<deadline:
        current=ready(proof)
        if current:break
        s=J.latest(A.RUN/'status.json');phase=s.get('phase')
        if phase!=last:print('WAITING',phase,'saved',s.get('completed_cases'),flush=True);last=phase
        time.sleep(5)
    else:raise TimeoutError('Resume verification deadline; campaign left intact for inspection')
    rows=current['worker_status']
    assert {r['logical_cpu'] for r in rows}==set(range(8)) and len({r['pid'] for r in rows})==8
    token=rows[0]['token'].split('-campaign-')[0]
    parallel_path=A.RUN/('parallel-recheck-'+token+'.toml')
    parallel=tomllib.loads(parallel_path.read_text())
    assert parallel['status']=='passed' and parallel['all_exact'] and parallel['full_state_trace_comparisons']==64
    run=tomllib.loads((A.RUN/'run.toml').read_text());checked=[]
    for lane in range(1,9):
        identifier=run['case_ids'][lane-1::8][proof['completed_by_lane'][str(lane)]]
        rp=A.RUN/'cases'/(identifier+'.toml');mp=A.RUN/'case_completion'/(identifier+'.toml')
        r=tomllib.loads(rp.read_text());m=tomllib.loads(mp.read_text())
        assert r['case_id']==m['case_id']==identifier and r['lane']==lane
        assert r['run_sha256']==m['run_sha256']==OLD.RUN_SHA
        assert OLD.sha(rp)==m['receipt_sha256'] and OLD.sha(A.RUN/r['state_path'])==r['state_sha256']==m['state_sha256']
        assert r['numerical_status']=='passed' and r['iterations_run']==50 and r['state_persisted_before_payload_scoring']
        checked.append({'lane':lane,'first_new_case':identifier,'state_receipt_marker_verified':True})
    # Prove the already authenticated receipts/markers were not rewritten.
    # The unchanged Julia worker independently hashes/deserializes every saved
    # state before skipping it, and each lane is now past its saved prefix.
    for r in proof['records']:
        assert OLD.sha(A.RUN/'cases'/(r['case_id']+'.toml'))==r['receipt_sha256']
        assert OLD.sha(A.RUN/'case_completion'/(r['case_id']+'.toml'))==r['completion_marker_sha256']
    current=ready(proof)
    assert current,'Workers no longer active at final verification'
    result={'status':'passed','utc':dt.datetime.now(dt.timezone.utc).isoformat(),'run_sha256':OLD.RUN_SHA,
        'preserved_cases':4005,'original_1098_unchanged':True,'preservation_proof_sha256':OLD.sha(A.RESUME/'preservation-proof.json'),
        'all_preserved_receipt_and_marker_hashes_unchanged':True,'native_saved_state_audits_completed_by_all_lanes':True,
        'fresh_exact_parallel_comparisons':64,'parallel_recheck_path':str(parallel_path),'parallel_recheck_sha256':OLD.sha(parallel_path),
        'workers_with_new_production_results':8,'cpu_active_workers':current['cpu_active_workers_since_poll'],
        'completed_cases':current['completed_cases'],'logical_cpu_equivalents':current['logical_cpu_equivalents'],
        'new_cases_since_resume':current['completed_cases']-4005,'verified_new_cases':checked,'live_status':current}
    J.STRICT_WRITE(A.RESUME/'resume-verification.json',json.dumps(result,indent=2)+'\n')
    print(json.dumps({k:v for k,v in result.items() if k not in ('verified_new_cases','live_status')},indent=2),flush=True)

if __name__=='__main__':main()
