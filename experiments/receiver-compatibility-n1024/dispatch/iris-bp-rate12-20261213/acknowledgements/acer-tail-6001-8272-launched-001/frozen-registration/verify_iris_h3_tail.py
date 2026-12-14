"""Verify new work and both pilot gates using the owning supervisors' heartbeats."""
from pathlib import Path
import datetime as dt,json,sys,time
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_tail_config as Q
import h3_status_journal as J
from iris_h3_tail_handoff import read,toml,save,no_failure,gate,case_artifacts

def main():
    deadline=time.monotonic()+3600;last=None
    while not (Q.QUEUE/'launch-confirmed.json').exists():
        no_failure();status=J.latest(Q.QUEUE/'status.json');key=(status.get('phase'),status.get('completed_cases'))
        if key!=last:print('WAITING',key,flush=True);last=key
        assert time.monotonic()<deadline,'Launch verification wait expired; execution left untouched'
        time.sleep(5)
    job=Q.registration();confirm=read(Q.QUEUE/'launch-confirmed.json');before=J.latest(Q.OUTPUT/'status.json')
    watcher_before=J.latest(Q.QUEUE/'status.json');deadline=time.monotonic()+240
    while True:
        no_failure();live=J.latest(Q.OUTPUT/'status.json');watcher=J.latest(Q.QUEUE/'status.json')
        assert live['state']=='running' and watcher['phase']=='production'
        if (live['updated_utc']>before['updated_utc'] and watcher['updated_utc']>watcher_before['updated_utc']
                and live['progress']['completed_cases']>before['progress']['completed_cases']):break
        assert time.monotonic()<deadline,'No new completed production work during liveness verification'
        time.sleep(3)
    for record in (live,watcher):
        assert (dt.datetime.now(dt.timezone.utc)-dt.datetime.fromisoformat(record['updated_utc'])).total_seconds()<20
    launch=read(Q.OUTPUT/'controller_launch.json')
    assert launch['max_new_cases']==0 and launch['worker_pid']==live['worker_pid']==watcher['iris_worker_pid']==confirm['worker_pid']
    assert launch['controller_pid']==watcher['step_pid']==read(Q.QUEUE/'steps/production/process.json')['pid']
    assert read(Q.QUEUE/'steps/production/command.json')['command']==Q.controller(0)
    assert launch['controller_plan_sha256']==Q.sha(Q.OUTPUT/'controller_plan.json')
    assert Path(launch['command'][0])==Q.JULIA and '--threads=1' in launch['command']
    assert str(Q.RUNNER/'iris_windows_startup.jl') in launch['command']
    preflight=read(Q.QUEUE/'preflight-verification.json');assert preflight['status']=='passed'
    for record in preflight['artifacts']:assert Q.sha(record['path'])==record['sha256']
    run=toml(Q.OUTPUT/'run.toml');run_sha=Q.sha(Q.OUTPUT/'run.toml')
    assert run_sha==preflight['run_sha256']==confirm['run_sha256'] and run['source_commit']==job['source_commit']
    startup=toml(Q.OUTPUT/'startup_adapter.toml')
    assert startup['receiver_algorithms_unchanged'] and startup['manifest_sha256']==Q.sha(Q.QUEUE/'startup-registration.toml')
    assert startup['bootstrap_sha256']==Q.sha(Q.RUNNER/'iris_windows_startup.jl')
    gates={p:gate(p,run_sha) for p in ('p05','p15')};artifacts=[];work=[]
    for identifier in run['case_ids'][:18]:
        a,s,w=case_artifacts(identifier,run_sha);artifacts+=a;work.append(w)
    result={'status':'verified_live_production','utc':dt.datetime.now(dt.timezone.utc).isoformat(),
        'job_id':Q.JOB,'source_commit':job['source_commit'],'run_sha256':run_sha,'case_start':6001,'case_end':8272,
        'completed_cases_at_verification':live['progress']['completed_cases'],'authenticated_first_cases':18,
        'native_equivalence':gates,'artifacts':artifacts,'native_work':work,'preflight_states_unchanged':True,
        'workers':1,'numerical_threads':1,'offline':True,'predecessor_preserved_cases':6000,'full_population_complete':False,
        'liveness_evidence':{'method':'owning_supervisor_child_poll_and_advancing_completed_cases',
            'before':before['progress']['completed_cases'],'after':live['progress']['completed_cases'],
            'controller_heartbeat':live['updated_utc'],'handoff_heartbeat':watcher['updated_utc'],
            'controller_pid':launch['controller_pid'],'worker_pid':launch['worker_pid']}}
    assert not (Q.QUEUE/'live-launch-verification.json').exists();save(Q.QUEUE/'live-launch-verification.json',result)
    print(json.dumps({k:v for k,v in result.items() if k not in ('artifacts','native_work','native_equivalence')},indent=2),flush=True)

if __name__=='__main__':main()
