"""Read-only authentication of every saved case before the second resume."""
from pathlib import Path
import ctypes,datetime as dt,hashlib,json,sys,tomllib
from ctypes import wintypes
sys.path.insert(0,str(Path(__file__).resolve().parent))
import h3_half_resume_controller as OLD
import h3_windows_status_io as IO
RUN=OLD.RUN
RESUME=RUN/'resume-002'

def no_old_workers():
    k=ctypes.WinDLL('kernel32',use_last_error=True)
    k.OpenProcess.argtypes=[wintypes.DWORD,wintypes.BOOL,wintypes.DWORD];k.OpenProcess.restype=wintypes.HANDLE
    k.GetExitCodeProcess.argtypes=[wintypes.HANDLE,ctypes.POINTER(wintypes.DWORD)]
    k.CloseHandle.argtypes=[wintypes.HANDLE]
    pids={IO.read_status(p)['pid'] for p in (RUN/'workers').glob('lane-*/status.toml')}
    for pid in pids:
        h=k.OpenProcess(0x1000,False,pid)
        if not h:
            assert ctypes.get_last_error()==87,ctypes.WinError(ctypes.get_last_error())
            continue
        try:
            code=wintypes.DWORD();assert k.GetExitCodeProcess(h,ctypes.byref(code))
            assert code.value!=259,('Old worker remains alive',pid)
        finally:k.CloseHandle(h)
    assert not list((RUN/'workers').glob('lane-*/command.toml'))

def audit(expected=None):
    assert OLD.sha(RUN/'run.toml')==OLD.RUN_SHA
    run=tomllib.loads((RUN/'run.toml').read_text())
    ids={p.stem for p in (RUN/'case_completion').glob('*.toml')}
    if expected is not None:assert len(ids)==expected
    assert ids<=set(run['case_ids'])
    for name,suffix in [('states','.jls'),('cases','.toml'),('case_completion','.toml')]:
        paths=list((RUN/name).iterdir())
        assert all(p.is_file() and p.suffix==suffix for p in paths),(name,'orphan output')
        assert {p.stem for p in paths}==ids
    baseline_manifest=json.loads((OLD.BASELINE/'manifest.json').read_text())
    assert OLD.sha(OLD.BASELINE/'state-manifest.json')==baseline_manifest['files']['state-manifest.json']['sha256']
    baseline={r['case_id']:r for r in json.loads((OLD.BASELINE/'state-manifest.json').read_text())}
    assert len(baseline)==1098 and set(baseline)<=ids
    for source in run['sources'].values():
        assert OLD.sha(source['path'])==OLD.sha(RUN/source['snapshot'])==source['sha256']
    OLD.original.validate_smoke(RUN,OLD.original.SMOKE)
    records=[];by_lane={str(i):0 for i in range(1,9)}
    for i,identifier in enumerate(run['case_ids']):
        if identifier not in ids:continue
        receipt=RUN/'cases'/(identifier+'.toml');marker=RUN/'case_completion'/(identifier+'.toml')
        r=tomllib.loads(receipt.read_text());m=tomllib.loads(marker.read_text());state=(RUN/r['state_path']).resolve()
        assert state.parent==(RUN/'states').resolve() and state.stem==identifier and not state.is_symlink()
        assert r['case_id']==m['case_id']==identifier and r['run_sha256']==m['run_sha256']==OLD.RUN_SHA
        assert r['status']=='complete' and r['numerical_status']=='passed' and r['iterations_run']==50
        assert r['state_persisted_before_payload_scoring'] and r['lane']==i%8+1
        rh=OLD.sha(receipt);mh=OLD.sha(marker);sh=OLD.sha(state)
        assert rh==m['receipt_sha256'] and sh==r['state_sha256']==m['state_sha256']
        if identifier in baseline:
            b=baseline[identifier]
            assert sh==b['sha256'] and rh==b['receipt_sha256'] and mh==b['completion_marker_sha256']
        records.append({'case_id':identifier,'state_path':r['state_path'],'bytes':state.stat().st_size,
            'sha256':sh,'receipt_sha256':rh,'completion_marker_sha256':mh})
        by_lane[str(r['lane'])]+=1
        if len(records)%500==0:print('AUTHENTICATED',len(records),flush=True)
    for lane in range(1,9):
        assigned=run['case_ids'][lane-1::8]
        assert ids.intersection(assigned)==set(assigned[:by_lane[str(lane)]])
    return {'status':'passed','verified_utc':dt.datetime.now(dt.timezone.utc).isoformat(),
        'run_sha256':OLD.RUN_SHA,'preserved_cases':len(ids),'original_1098_unchanged':True,
        'remaining_cases':6000-len(ids),'completed_by_lane':by_lane,'records':records}

if __name__=='__main__':
    from iris_h3_handoff_gate import lock_existing
    with lock_existing([RUN/'resume-controller.lock',RUN/'controller.lock']):
        no_old_workers();proof=audit(4005)
        RESUME.mkdir(exist_ok=False)
        IO.atomic_write(RESUME/'preservation-proof.json',json.dumps(proof,indent=2)+'\n')
        print(json.dumps({k:v for k,v in proof.items() if k!='records'}),flush=True)
