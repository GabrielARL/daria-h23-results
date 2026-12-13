"""Authenticate a live production launch after the repaired two-case preflight."""
from pathlib import Path
import ctypes,datetime as dt,json,sys,time,tomllib
from ctypes import wintypes
sys.path.insert(0,str(Path(__file__).resolve().parent))
import iris_h3_recovery003 as R
import h3_status_journal as J

def native_process(pid,expected):
    k=ctypes.WinDLL('kernel32',use_last_error=True)
    k.OpenProcess.argtypes=[wintypes.DWORD,wintypes.BOOL,wintypes.DWORD];k.OpenProcess.restype=wintypes.HANDLE
    k.GetExitCodeProcess.argtypes=[wintypes.HANDLE,ctypes.POINTER(wintypes.DWORD)]
    k.QueryFullProcessImageNameW.argtypes=[wintypes.HANDLE,wintypes.DWORD,wintypes.LPWSTR,ctypes.POINTER(wintypes.DWORD)]
    k.CloseHandle.argtypes=[wintypes.HANDLE]
    handle=k.OpenProcess(0x1000,False,pid)
    if not handle:raise ctypes.WinError(ctypes.get_last_error())
    try:
        code=wintypes.DWORD();assert k.GetExitCodeProcess(handle,ctypes.byref(code)) and code.value==259
        path=ctypes.create_unicode_buffer(32768);size=wintypes.DWORD(len(path))
        assert k.QueryFullProcessImageNameW(handle,0,path,ctypes.byref(size))
        assert Path(path.value).resolve()==Path(expected).resolve(),path.value
        return {'pid':pid,'image':path.value,'alive':True}
    finally:k.CloseHandle(handle)

def live_processes(launch,state):
    try:
        return [native_process(launch['worker_pid'],R.Q.JULIA),
                native_process(launch['controller_pid'],R.Q.PYTHON)],state
    except OSError as error:
        if error.winerror!=5:raise
        # Separate sandboxed commands cannot open the other command's processes.
        # The frozen owning supervisors already poll their child handles. Require
        # both fresh heartbeats AND new completed work instead of claiming a
        # direct process-image query succeeded.
        q=R.QUEUE;out=R.OUTPUT
        assert Path(launch['command'][0]).resolve()==R.Q.JULIA.resolve()
        assert str(R.BOOTSTRAP) in launch['command'] and '--threads=1' in launch['command']
        assert launch['controller_plan_sha256']==R.sha(out/'controller_plan.json')
        command=json.loads((q/'steps/production/command.json').read_text())['command']
        assert command==R.check()['commands']['production']
        process=json.loads((q/'steps/production/process.json').read_text())
        assert process['pid']==launch['controller_pid']
        before=J.latest(q/'status.json');deadline=time.monotonic()+180
        while True:
            assert not (q/'failure.json').exists() and not (out/'controller_failure.json').exists()
            assert not (out/'failure.toml').exists() and not (out/'STOP').exists()
            newer=J.latest(out/'status.json');watcher=J.latest(q/'status.json')
            assert newer['state']=='running' and newer['worker_pid']==launch['worker_pid']
            assert watcher['phase']=='production' and watcher['step_pid']==launch['controller_pid']
            assert watcher['iris_worker_pid']==launch['worker_pid']
            if (newer['updated_utc']>state['updated_utc'] and watcher['updated_utc']>before['updated_utc']
                    and newer['progress']['completed_cases']>state['progress']['completed_cases']):break
            assert time.monotonic()<deadline,'No new production case during supervisor liveness verification'
            time.sleep(3)
        for item in (newer,watcher):
            assert (dt.datetime.now(dt.timezone.utc)-dt.datetime.fromisoformat(item['updated_utc'])).total_seconds()<15
        evidence={'alive':True,'verification_method':'owning_supervisor_child_poll_and_advancing_completed_cases',
            'direct_process_query':'denied_by_windows_sandbox','previous_completed_cases':state['progress']['completed_cases'],
            'new_completed_cases':newer['progress']['completed_cases'],
            'controller_heartbeat':newer['updated_utc'],'handoff_heartbeat':watcher['updated_utc']}
        return [dict(evidence,pid=launch['worker_pid'],registered_executable=str(R.Q.JULIA)),
                dict(evidence,pid=launch['controller_pid'],registered_executable=str(R.Q.PYTHON))],newer

def verify():
    R.check();q=R.QUEUE;out=R.OUTPUT
    assert not (q/'failure.json').exists() and not (out/'failure.toml').exists()
    assert not (out/'controller_failure.json').exists() and not (out/'STOP').exists()
    confirm=json.loads((q/'launch-confirmed.json').read_text())
    assert confirm['status']=='production_confirmed' and confirm['completed_cases']>2
    state=J.latest(out/'status.json');progress=state.get('progress') or {}
    assert state['state']=='running' and progress['completed_cases']>2
    assert (dt.datetime.now(dt.timezone.utc)-dt.datetime.fromisoformat(state['updated_utc'])).total_seconds()<45
    launch=json.loads((out/'controller_launch.json').read_text())
    assert launch['max_new_cases']==0 and launch['worker_pid']==state['worker_pid']==confirm['worker_pid']
    processes,state=live_processes(launch,state);progress=state['progress']
    preflight=json.loads((q/'preflight-verification.json').read_text());assert preflight['status']=='passed' and preflight['cases']==2
    for record in preflight['artifacts']:assert R.sha(record['path'])==record['sha256']
    for name in ('python-controller-tests','julia-campaign-tests','julia-canonical-bundle-tests','two-case-preflight'):
        assert json.loads((q/'steps'/name/'result.json').read_text())['exit_code']==0
    run=tomllib.loads((out/'run.toml').read_text());run_sha=R.sha(out/'run.toml')
    assert run_sha==preflight['run_sha256'] and run['source_commit']==R.Q.SOURCE and len(run['case_ids'])==6000
    startup=tomllib.loads((out/'startup_adapter.toml').read_text())
    assert startup['manifest_sha256']==R.sha(q/'startup-registration.toml')
    assert startup['bootstrap_sha256']==R.sha(R.BOOTSTRAP) and startup['numerical_source_unchanged']
    records=[]
    for identifier in run['case_ids'][:3]:
        receipt_path=out/'cases'/(identifier+'.toml');marker_path=out/'case_completion'/(identifier+'.toml')
        receipt=tomllib.loads(receipt_path.read_text());marker=tomllib.loads(marker_path.read_text())
        checkpoint=(out/receipt['state_path']).resolve()
        assert checkpoint.parent==(out/'states').resolve()
        assert receipt['case_id']==marker['case_id']==identifier
        assert receipt['run_sha256']==marker['run_sha256']==run_sha
        assert R.sha(receipt_path)==marker['receipt_sha256']
        assert R.sha(checkpoint)==receipt['state_sha256']==marker['state_sha256']
        assert receipt['numerical_status']=='passed' and receipt['state_lossless_readback_verified']
        assert receipt['state_persisted_before_payload_scoring']
        assert 1<=receipt['decoder_calls']<=4 and 0<=receipt['iterations_run']<=8*receipt['decoder_calls']
        assert receipt['feedback_updates']==receipt['decoder_calls']-1
        records.append({k:receipt[k] for k in ('case_id','state_path','state_sha256','decoder_calls',
            'iterations_run','feedback_updates','strict_accepted','payload_errors','payload_bits')})
    result={'status':'verified_live_production','utc':dt.datetime.now(dt.timezone.utc).isoformat(),
        'job_id':R.Q.JOB,'source_commit':R.Q.SOURCE,'output':str(out),'run_sha256':run_sha,
        'completed_cases_at_verification':progress['completed_cases'],'first_three_case_states_authenticated':records,
        'preflight_states_unchanged':True,'native_equivalence_passed':True,'workers':1,'offline':True,
        'startup_manifest_sha256':startup['manifest_sha256'],'startup_bootstrap_sha256':startup['bootstrap_sha256'],
        'prior_failed_execution_preserved':str(R.ORIGINAL_OUTPUT),'processes':processes,'live_status':state}
    J.STRICT_WRITE(q/'live-launch-verification.json',json.dumps(result,indent=2)+'\n')
    print(json.dumps({k:v for k,v in result.items() if k not in ('first_three_case_states_authenticated','live_status')},indent=2),flush=True)

if __name__=='__main__':
    deadline=time.monotonic()+2400;last=None
    while not (R.QUEUE/'launch-confirmed.json').exists():
        if (R.QUEUE/'failure.json').exists():raise RuntimeError('Fresh attempt failed; preserve and review without retry')
        s=J.latest(R.QUEUE/'status.json');phase=s.get('phase')
        if phase!=last:print('WAITING',phase,flush=True);last=phase
        assert time.monotonic()<deadline,'Verification wait expired; execution left untouched'
        time.sleep(5)
    verify()
