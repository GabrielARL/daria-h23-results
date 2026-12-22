"""Offline, single-worker N2048 receiver preflight and bounded campaign controller."""
import argparse
import contextlib
import csv
import ctypes
import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import time
import tomllib

HERE=Path(__file__).resolve().parent
REPO=HERE.parents[4]
sys.path.insert(0,str(HERE.parents[2]/'inputs'))
import bundle
RESERVE=10*1024**3
LOCK=Path('C:/DARIA_H23/n2048-receiver.lock')

def require(ok,message):
    if not ok: raise ValueError(message)

def write(path,value,exclusive=False):
    path=Path(path);path.parent.mkdir(parents=True,exist_ok=True)
    if exclusive:
        with path.open('x',encoding='utf-8',newline='\n') as f:json.dump(value,f,indent=2,sort_keys=True)
    else:
        temp=path.with_suffix(path.suffix+'.tmp')
        temp.write_text(json.dumps(value,indent=2,sort_keys=True),encoding='utf-8',newline='\n')
        os.replace(temp,path)

def toml(path):return tomllib.loads(Path(path).read_text(encoding='utf-8'))
def utc():return datetime.datetime.now(datetime.timezone.utc).isoformat()

@contextlib.contextmanager
def numerical_lock(path):
    path=Path(path)
    if os.name=='nt' and socket.gethostname().upper()=='DESKTOP-S3CP09N':
        require(path.is_file() and not path.is_symlink() and path.stat().st_size>=1,
                'Acer requires its existing regular non-empty numerical byte-lock')
        import msvcrt
        with path.open('a+b') as stream:
            stream.seek(0)
            try:msvcrt.locking(stream.fileno(),msvcrt.LK_NBLCK,1)
            except OSError as error:raise ValueError('Acer numerical byte-lock is already held') from error
            try:yield
            finally:
                stream.seek(0);msvcrt.locking(stream.fileno(),msvcrt.LK_UNLCK,1)
        return
    with path.open('x',encoding='utf-8') as stream:
        json.dump(dict(pid=os.getpid(),created_utc=utc()),stream);stream.flush()
    try:yield
    finally:path.unlink()

def prepare(args):
    root=args.output.resolve();package=args.package.resolve()
    require(not root.exists(),'Use a fresh execution output root')
    require(shutil.disk_usage(root.parent).free>RESERVE+1024**3,'Insufficient disk budget')
    require(args.hydrophone in (1, 2, 3),'Unknown hydrophone assignment')
    h=args.hydrophone
    pins=json.loads((args.inputs/'pins.json').read_text())
    for name in ('completion','provenance','reference','verification'):
        extension='.toml' if name in ('completion','reference') else '.json'
        require(bundle.sha(args.inputs/(name+extension))==pins[name+'_sha256'],'Input pin differs: '+name)
    verified=json.loads((args.inputs/'verification.json').read_text())
    require(verified['status']=='passed' and verified['cases']==9024 and verified['hydrophone']==h and
            verified['N']==2048 and verified['rate']=='1/4' and verified['population_complete'], 'Incomplete or foreign R14 input validation')
    commit=subprocess.check_output(['git','-C',str(REPO),'rev-parse','HEAD'],text=True).strip()
    helper=HERE.parents[3]/'receiver-compatibility-n1024/prepare_sources.py'
    spec=importlib.util.spec_from_file_location('n2048_frozen_sources',helper)
    cache_helper=importlib.util.module_from_spec(spec);spec.loader.exec_module(cache_helper)
    cache_pins={}
    for revision,item,target in cache_helper.records():
        digest=item['sha256'];cache_pins[str(target)]=digest
        if not target.exists():
            data=subprocess.check_output(['git','-C',str(REPO),'show',revision+':'+item['source']])
            require(hashlib.sha256(data).hexdigest()==digest,'Frozen cache blob differs')
            target.parent.mkdir(parents=True,exist_ok=True)
            with target.open('xb') as f:f.write(data)
        require(bundle.sha(target)==digest,'Frozen cache differs: '+str(target))
    files={}
    # The frozen logarithmic backend authenticates its owned kernels against
    # the published run007 inventory, even when results are sparsely checked out.
    relative='experiments/receiver-compatibility-n1024/results/paper-speed-007/plan.toml'
    target=REPO/relative
    data=subprocess.check_output(['git','-C',str(REPO),'show',commit+':'+relative])
    digest=hashlib.sha256(data).hexdigest()
    if not target.exists():
        target.parent.mkdir(parents=True,exist_ok=True)
        with target.open('xb') as f:f.write(data)
    require(bundle.sha(target)==digest,'Frozen DARIA inventory differs')
    files[str(target)]=digest
    for directory in (HERE,HERE.parents[3]/'receiver-compatibility-n1024'):
        paths=[p for p in directory.iterdir() if p.suffix in ('.jl','.py','.toml') and p.is_file()]
        for extra in ('configs','sources'):
            if (directory/extra).exists():paths.extend(p for p in (directory/extra).rglob('*') if p.is_file())
        for p in paths:
            if str(p) in cache_pins:
                files[str(p)]=cache_pins[str(p)];continue
            relative=p.relative_to(REPO).as_posix()
            tracked=subprocess.run(['git','-C',str(REPO),'cat-file','blob',commit+':'+relative],capture_output=True)
            require(tracked.returncode==0 and hashlib.sha256(tracked.stdout).hexdigest()==bundle.sha(p),'Uncommitted source: '+relative)
            files[str(p)]=bundle.sha(p)
    manifest=json.loads((HERE.parents[3]/'receiver-compatibility-n1024/sources/runtime/manifest.json').read_text())
    require(manifest['revision']==bundle.REVISION,'Frozen runtime revision changed')
    for entry in manifest['files']:
        p=package/'app/scaffolds/h2/frozen'/Path(entry['path']).relative_to('cache')
        require(bundle.sha(p)==entry['sha256'],'Frozen runtime differs: '+str(p))
        files[str(p)]=entry['sha256']
    project=package/'app/scaffolds/h2/frozen/environment'
    for name in ('Project.toml','Manifest.toml'):files[str(project/name)]=bundle.sha(project/name)
    for name in ('r14_input_bundle.jl','r14_daria_adapter.jl','r14_receiver_worker.jl','r14_worker_fixtures.jl','r14_controller.py'):
        require(str(HERE/name) in files,'Source closure incomplete')
    root.mkdir();(root/'source_snapshot').mkdir()
    for path,digest in files.items():
        target=root/'source_snapshot'/digest
        if not target.exists():shutil.copyfile(path,target)
    run=dict(schema_version=1,N=2048,rate='1/4',hydrophone=h,source_commit=commit,
        input_root=str(args.inputs.resolve()),package=str(package),project=str(project),
        reserve_bytes=RESERVE,case_reserve_bytes=512*1024**2,threads=1,
        max_worker_rss_bytes=6*1024**3,chunk_cases=47,population_cases=9024,
        created_utc=utc(),input_completion_sha256=pins['completion_sha256'],
        input_provenance_sha256=pins['provenance_sha256'],input_reference_sha256=pins['reference_sha256'])
    legacy_run_sha=os.environ.get('DARIA_LEGACY_RUN_SHA256')
    legacy_source_commit=os.environ.get('DARIA_LEGACY_SOURCE_COMMIT')
    if legacy_run_sha:
        run['legacy_run_sha256']=legacy_run_sha
    if legacy_source_commit:
        run['legacy_source_commit']=legacy_source_commit
    lines=[k+' = '+json.dumps(v) for k,v in run.items()]
    for path,digest in sorted(files.items()):lines.extend(['','[[files]]','path = '+json.dumps(path),'sha256 = '+json.dumps(digest)])
    (root/'run.toml').write_text('\n'.join(lines)+'\n',encoding='utf-8',newline='\n')
    write(root/'registration.json',dict(run_sha256=bundle.sha(root/'run.toml'),source_commit=commit,
      files=len(files),inputs=verified,output=str(root),campaign_launched=False),True)
    print('PREPARED '+str(root),flush=True)

class MemoryCounters(ctypes.Structure):
    _fields_=[('cb',ctypes.c_ulong),('PageFaultCount',ctypes.c_ulong)]+[(name,ctypes.c_size_t) for name in
       ('PeakWorkingSetSize','WorkingSetSize','QuotaPeakPagedPoolUsage','QuotaPagedPoolUsage',
        'QuotaPeakNonPagedPoolUsage','QuotaNonPagedPoolUsage','PagefileUsage','PeakPagefileUsage','PrivateUsage')]

def run_process(root,run,label,script,arguments=(),extra_env=None):
    registration=json.loads((root/'registration.json').read_text())
    require(bundle.sha(root/'run.toml')==registration['run_sha256'],'Run manifest changed')
    for file in run['files']:
        require(bundle.sha(file['path'])==file['sha256'] and bundle.sha(root/'source_snapshot'/file['sha256'])==file['sha256'],
                'Registered source changed: '+file['path'])
    julia=Path(os.environ.get('DARIA_JULIA',str(Path(run['package'])/'runtime/julia/bin/julia.exe'))).resolve()
    depot=Path(os.environ.get('DARIA_DEPOT',str(Path(run['package'])/'runtime/depot'))).resolve()
    require(julia.is_file() and depot.is_dir(),'Supply the installed offline Julia and depot')
    env=dict(os.environ,DARIA_PACKAGE_ROOT=run['package'],DARIA_REPO_ROOT=str(REPO),DARIA_PYTHON=sys.executable,
      JULIA_DEPOT_PATH=str(depot),JULIA_PKG_OFFLINE='true',
      JULIA_PKG_PRECOMPILE_AUTO='0',JULIA_NUM_THREADS='1',OPENBLAS_NUM_THREADS='1',OMP_NUM_THREADS='1',FFTW_NUM_THREADS='1')
    env.update(extra_env or {})
    command=[str(julia),'--startup-file=no','--threads=1','--gcthreads=1',
             '--project='+run['project'],str(HERE/script),*map(str,arguments)]
    start=time.monotonic();peak=0
    (root/'logs').mkdir(exist_ok=True)
    with (root/'logs'/(label+'.stdout.log')).open('x') as out,(root/'logs'/(label+'.stderr.log')).open('x') as err:
        process=subprocess.Popen(command,stdout=out,stderr=err,stdin=subprocess.DEVNULL,env=env,
                                 creationflags=subprocess.CREATE_NO_WINDOW)
        write(root/'progress.json',dict(status='running',stage=label,pid=process.pid,started_utc=utc()))
        psapi=ctypes.WinDLL('psapi',use_last_error=True)
        psapi.GetProcessMemoryInfo.argtypes=[ctypes.c_void_p,ctypes.POINTER(MemoryCounters),ctypes.c_ulong]
        while process.poll() is None:
            mem=MemoryCounters();mem.cb=ctypes.sizeof(mem)
            if psapi.GetProcessMemoryInfo(int(process._handle),ctypes.byref(mem),mem.cb):peak=max(peak,mem.PeakWorkingSetSize)
            if peak>run['max_worker_rss_bytes']:
                process.kill();process.wait();raise RuntimeError('Worker exceeded registered RSS limit; no automatic retry')
            time.sleep(1)
    receipt=dict(label=label,returncode=process.returncode,peak_rss_bytes=peak,elapsed_seconds=time.monotonic()-start,finished_utc=utc())
    write(root/'logs'/(label+'.process.json'),receipt,True)
    require(process.returncode==0,'Worker failed: '+label+'; evidence retained, no automatic retry')
    return receipt

def receiver(root,run,name,indices,mode,label):
    out=root/(('preflight-' if mode=='preflight' else '')+name)
    out.mkdir(exist_ok=True)
    return run_process(root,run,label,'r14_receiver_worker.jl',
      [root/'run.toml',bundle.sha(root/'run.toml'),name,out,','.join(map(str,indices)),mode])

def completed(output):
    rows=[]
    for path in sorted((output/'completion').glob('*.toml')):
        c=toml(path);rpath=output/'cases'/path.name;r=toml(rpath)
        require(bundle.sha(rpath)==c['receipt_sha256'],'Receipt hash changed')
        require(bundle.sha(output/r['state_path'])==c['state_sha256']==r['state_sha256'],'State hash changed')
        require(r['status']=='complete' and r['state_persisted_before_payload_scoring'] and r['lossless_readback'],'Incomplete state proof')
        rows.append(r)
    return rows

def summarize(root):
    groups={};counts={}
    for receiver_name in ('daria','iris'):
        out=root/receiver_name;rows=completed(out)
        attempted=len(list((out/'attempts').glob('*.toml')))
        counts[receiver_name]=dict(complete=len(rows),attempted=attempted,failed_or_incomplete=attempted-len(rows))
        for row in rows:
            identity=row['input_identity'];key=(receiver_name,identity['pilot_id'],identity['capture'],identity['snr_db'])
            item=groups.setdefault(key,[0,0,0,0.0]);item[0]+=1;item[1]+=row['payload_errors'];item[2]+=row['payload_bits'];item[3]+=row['decode_seconds']
    with (root/'results.csv.tmp').open('w',newline='',encoding='utf-8') as f:
        writer=csv.writer(f);writer.writerow(['receiver','pilot','capture','snr_db','completed_cases','payload_errors','payload_bits','ber','decode_seconds'])
        for key,(cases,errors,bits,seconds) in sorted(groups.items()):writer.writerow([*key,cases,errors,bits,errors/bits,seconds])
    os.replace(root/'results.csv.tmp',root/'results.csv')
    write(root/'summary.json',dict(N=2048,rate='1/4',receivers=counts,updated_utc=utc(),ber_scope='completed scored cases; failed/incomplete attempts reported separately'))
    return counts

def preflight(root,run):
    require(not (root/'readiness.json').exists(),'Preflight already registered')
    geometry=root/'geometry-iris-equivalence.toml'
    run_process(root,run,'geometry-iris','r14_geometry_and_iris.jl',extra_env={'N2048_GEOMETRY_TEST_RECEIPT':str(geometry)})
    evidence={}
    for name in ('daria','iris'):
        measured=receiver(root,run,name,[1,706,6017,6722],'preflight',name+'-preflight')
        rows=completed(root/('preflight-'+name))
        require(len(rows)==4 and all(r['native_optimized_exact'] for r in rows),'Four real low/high-SNR equivalence/readback cases required')
        evidence[name]=dict(**measured,case_indices=[r['case_index'] for r in rows],max_state_bytes=max(r['state_bytes'] for r in rows),
                            mean_sample_state_bytes=sum(r['state_bytes'] for r in rows)/len(rows),
                            receipts={r['case_id']:bundle.sha(root/('preflight-'+name)/'cases'/(r['case_id']+'.toml')) for r in rows})
    available=shutil.disk_usage(root).free-RESERVE-run['case_reserve_bytes']
    require(available>0,'No production storage budget')
    budgets={name:max(1,int(e['max_state_bytes']*2)+1024**2) for name,e in evidence.items()}
    ready=dict(status='passed',run_sha256=bundle.sha(root/'run.toml'),source_commit=run['source_commit'],
      geometry_receipt_sha256=bundle.sha(geometry),receivers=evidence,peak_rss_bytes=max(e['peak_rss_bytes'] for e in evidence.values()),
      retained_state_budget_bytes=available,per_case_budget_bytes=budgets,reserve_bytes=RESERVE,
      planned_cases_per_receiver=9024,max_initial_daria_cases=min(9024,available//budgets['daria']),
      two_receivers_full_population_estimated_bytes=9024*sum(budgets.values()),campaign_launched=False)
    ready['state_encoding']='XZ level 3 over unchanged Julia serialization; full readback before scoring'
    ready['sample_mean_full_population_bytes']=9024*sum(e['mean_sample_state_bytes'] for e in evidence.values())
    ready['sample_max_full_population_bytes']=9024*sum(e['max_state_bytes'] for e in evidence.values())
    require(ready['max_initial_daria_cases']>=1,'No case fits storage budget')
    write(root/'readiness.json',ready,True);write(root/'progress.json',dict(status='preflight_passed',updated_utc=utc()))
    print(json.dumps(ready,indent=2),flush=True)

def campaign(root,run):
    ready=json.loads((root/'readiness.json').read_text())
    require(ready['status']=='passed' and ready['run_sha256']==bundle.sha(root/'run.toml'),'Readiness binding changed')
    for name in ('daria','iris'):
        out=root/name;out.mkdir(exist_ok=True)
        rows=completed(out);indices={r['case_index'] for r in rows}
        if indices:
            missing=sorted(set(range(1,max(indices)+1))-indices)
            for index in missing:
                receiver(root,run,name,[index],'campaign',f'{name}-repair-{index:04d}')
            rows=completed(out);indices={r['case_index'] for r in rows}
        require(indices==set(range(1,len(rows)+1)),'Completed campaign interval is not contiguous')
        if name=='iris':require(len(completed(root/'daria'))==9024,'IRIS predecessor is incomplete')
        start=len(rows)+1
        while start<=9024:
            require(not (root/'STOP').exists(),'Operator stop requested')
            available=shutil.disk_usage(root).free-RESERVE-run['case_reserve_bytes']
            capacity=available//ready['per_case_budget_bytes'][name]
            if capacity<1:
                write(root/'progress.json',dict(status='storage_hold',receiver=name,next_case=start,completed=summarize(root)));return
            end=min(9024,start+run['chunk_cases']-1,start+capacity-1)
            receiver(root,run,name,list(range(start,end+1)),'campaign',f'{name}-{start:04d}-{end:04d}')
            summarize(root);start=end+1
    write(root/'progress.json',dict(status='complete',completed=summarize(root),finished_utc=utc()))

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['prepare','preflight','campaign'])
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--inputs',type=Path)
    parser.add_argument('--package',type=Path,default=Path('C:/DARIA_H23'))
    parser.add_argument('--hydrophone',type=int,default=2)
    parser.add_argument('--julia',type=Path)
    parser.add_argument('--depot',type=Path)
    parser.add_argument('--lock',type=Path,default=LOCK)
    args=parser.parse_args()
    if args.action=='prepare':prepare(args);return
    root=args.output.resolve();run=toml(root/'run.toml')
    if args.julia:os.environ['DARIA_JULIA']=str(args.julia.resolve())
    if args.depot:os.environ['DARIA_DEPOT']=str(args.depot.resolve())
    with numerical_lock(args.lock):
        try:
            if args.action=='preflight':preflight(root,run)
            else:campaign(root,run)
        except BaseException as error:
            write(root/'progress.json',dict(status='stopped' if (root/'STOP').exists() else 'failed',error=str(error),updated_utc=utc()))
            if args.action=='campaign':summarize(root)
            raise

if __name__=='__main__':main()
