"""Freeze an offline H3 job and derive its production budget from real preflight."""
from pathlib import Path
import argparse,hashlib,json,math,shutil,subprocess,sys,tomllib
import controller as C
HERE=Path(__file__).resolve().parent
GIB=1024**3

def toml(data):
    lines=[]
    def table(values,prefix=()):
        if prefix:lines.append('['+'.'.join(json.dumps(k) for k in prefix)+']')
        for key,value in values.items():
            if not isinstance(value,dict):lines.append(json.dumps(key)+' = '+json.dumps(value,allow_nan=False))
        lines.append('')
        for key,value in values.items():
            if isinstance(value,dict):table(value,(*prefix,key))
    table(data)
    return '\n'.join(lines)

def once(path,value):
    path=Path(path)
    with path.open('x',encoding='utf-8',newline='\n') as stream:stream.write(toml(value))
    assert tomllib.loads(path.read_text())==value
    return C.sha(path)

def git(repo,*args):
    result=subprocess.run(['git','-c','safe.directory='+repo.as_posix(),'-C',str(repo),*args],capture_output=True,check=True)
    return result.stdout.decode('utf-8').strip()

def initialize(a):
    repo=a.repo.resolve();output=a.output.resolve();package=a.package.resolve()
    C.require(not output.exists(),'Preserve existing registration')
    source=git(repo,'rev-parse','HEAD')
    C.require(not git(repo,'status','--porcelain','--untracked-files=no'),'Source has uncommitted changes')
    proof=json.loads(a.comparison.read_text())
    C.require(proof['cases_compared']==9024 and proof['all_compared_identities_equal'],'Independent physical inputs differ')
    C.require(len(a.publication_commit)==40,'Input publication commit required')
    pins=json.loads((a.inputs/'pins.json').read_text())
    pins.update(root=str(a.inputs.resolve()),publication_commit=a.publication_commit,
        independent_reference_sha256=proof['independent_reference_sha256'],independent_commit=proof['independent_commit'])
    paths=set()
    prefixes=['experiments/receiver-compatibility-n1024','experiments/receiver-compatibility-n2048']
    for name in git(repo,'ls-files','--',*prefixes).splitlines():
        path=repo/name
        if '/dispatch/' not in name and '/requests/' not in name and path.suffix in ('.jl','.py','.json','.toml'):
            paths.add(path)
    base=repo/prefixes[0]
    sys.path.insert(0,str(base));import prepare_sources
    for _,record,path in prepare_sources.records():
        C.require(C.sha(path)==record['sha256'],'Frozen cache changed: '+str(path))
        paths.add(path)
    manifest=json.loads((base/'sources/runtime/manifest.json').read_text())
    for record in manifest['files']:
        path=package/'app/scaffolds/h2/frozen'/Path(record['path']).relative_to('cache')
        C.require(C.sha(path)==record['sha256'],'Frozen package changed: '+str(path))
        paths.add(path)
    paths.update([a.julia.resolve(),Path(sys.executable).resolve()])
    output.mkdir(parents=True);snap=output/'source_snapshot';snap.mkdir()
    sources={}
    for index,path in enumerate(sorted(paths)):
        target=snap/(str(index).zfill(4)+'-'+path.name)
        shutil.copyfile(path,target)
        sources[str(index).zfill(4)]={'path':str(path),'snapshot':str(target),'sha256':C.sha(path)}
    job=dict(N=2048,rate='1/2',hydrophone=3,cases=9024,workers=1,threads=1,
        receiver_order=['daria','iris'],preflight_indices=[1,706],source_commit=source,
        repo=str(repo),package=str(package),output_root=str(output),julia=str(a.julia.resolve()),
        python=str(Path(sys.executable).resolve()),depot=str(a.depot.resolve()),
        project=str(package/'app/scaffolds/h2/frozen/environment'),
        numerical_lock=str(a.numerical_lock.resolve()),minimum_free_disk_bytes=10*GIB,
        preflight_memory_limit_bytes=6*GIB,maximum_case_seconds=3600,maximum_startup_seconds=900,
        outputs={n:str(output/n) for n in ('daria','iris')},inputs=pins,sources=sources)
    C.validate_job(job)
    digest=once(output/'registration.toml',job)
    C.write_once(output/'registration-pin.json',dict(sha256=digest,source_commit=source,input_publication_commit=a.publication_commit))
    C.load_job(output/'registration.toml',digest)
    print(json.dumps(dict(registration=str(output/'registration.toml'),sha256=digest,sources=len(sources))))

def budget(a):
    root=a.output.resolve();path=root/'registration.toml';digest=C.sha(path)
    reg=C.load_job(path,digest)
    sequence=json.loads((root/'preflight-sequence-complete.json').read_text())
    C.require(sequence['registration_sha256']==digest and sequence['status']=='complete','Preflight sequence not complete')
    sizes={};peaks={};pins={};verification_pins={}
    for name in reg['receiver_order']:
        output=Path(reg['outputs'][name]);r=json.loads((output/'preflight-verification.json').read_text())
        audit=C.verify_receipts(output,reg,digest,name,[1,706])
        C.require(r['exit_code']==0 and r['audit']==audit and r['peak_working_set_bytes']>0,'Missing measured preflight')
        p=C.read_toml(output/'preflight.toml')
        C.require(p['status']=='passed' and p['real_canonical_cases']==2 and p['registration_sha256']==digest,'Preflight binding differs')
        sizes[name]=math.ceil(audit['maximum_state_bytes']*2)
        peaks[name]=r['peak_working_set_bytes']
        pins[name]=C.sha(output/'preflight.toml');verification_pins[name]=C.sha(output/'preflight-verification.json')
    memory_limit=max(2*GIB,math.ceil(max(peaks.values())*1.5))
    C.require(memory_limit<=6*GIB,'Measured memory exceeds registered host budget')
    required=10*GIB+sum(sizes.values())*9024+2*GIB
    C.require(required<=shutil.disk_usage(root).free,'Measured full-run storage does not fit')
    result=dict(registration_sha256=digest,preflight_sha256=pins,preflight_verification_sha256=verification_pins,
        maximum_state_bytes=sizes,observed_peak_working_set_bytes=peaks,memory_limit_bytes=memory_limit,
        required_free_bytes=required,max_new_cases={'daria':9024,'iris':9024},
        state_size_multiplier=2.0,rss_multiplier=1.5,receivers_sequential=True,
        completed_preflight_cases_retained=True,no_automatic_numerical_retry=True)
    sha=once(root/'budget.toml',result)
    C.write_once(root/'budget-pin.json',dict(sha256=sha,required_free_bytes=required,memory_limit_bytes=memory_limit))
    print(json.dumps(dict(budget=str(root/'budget.toml'),sha256=sha,required_free_bytes=required,memory_limit_bytes=memory_limit)))

def main():
    p=argparse.ArgumentParser(description=__doc__);s=p.add_subparsers(dest='mode',required=True)
    init=s.add_parser('init')
    for key in ('repo','output','package','inputs','comparison','julia','depot','numerical-lock'):
        init.add_argument('--'+key,type=Path,required=True)
    init.add_argument('--publication-commit',required=True)
    b=s.add_parser('budget');b.add_argument('--output',type=Path,required=True)
    a=p.parse_args();initialize(a) if a.mode=='init' else budget(a)

if __name__=='__main__':main()
