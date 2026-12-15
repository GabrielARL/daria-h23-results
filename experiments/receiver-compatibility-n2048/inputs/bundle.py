"""Prepare, generate and independently verify new N2048 physical inputs offline."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import time
import tomllib

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
BASE = ROOT / 'experiments/receiver-compatibility-n1024'
REVISION = 'd6f9d89390480658a077822fb8cd6b2b34f8322c'
GRAPH = '8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39'
PAYLOAD = dict(p025=5804, p05=5492, p15=4268)
CONFIG = dict(p025='2e35fc85c42a862bb01a188399259636170da0c1a91306b4be9d74a8a45f8153',
              p05='f1cda1796544e866a73bad486f31cd9e84fd2657ee48f857e6349a9ae5c6e948',
              p15='ad765479f4e22ce43ddd718b79568266de938046a69ca7fd824c34323023157b')
CAPTURE = ['09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45',
           '0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb',
           'e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179',
           '115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa']
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')

def sha(path):
    with Path(path).open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()

def read_toml(path):
    return tomllib.loads(Path(path).read_text(encoding='utf-8'))

def write_json(path, value):
    with Path(path).open('x', encoding='utf-8', newline='\n') as f:
        json.dump(value, f, indent=2, sort_keys=True); f.write('\n')

def require(ok, message):
    if not ok:
        raise ValueError(message)

def population(h):
    return [(f'{p}-snr{s:02d}-red{c}-h{h}-f{f:02d}', p,c,s,f)
            for p in PAYLOAD for c in range(1,5) for s in range(0,31,2) for f in range(1,48)]

def runtime_paths(package, julia=None, depot=None):
    """Resolve an existing offline runtime without changing the package layout."""
    julia = (julia or package/'runtime/julia/bin/julia.exe').resolve()
    depot = (depot or package/'runtime/depot').resolve()
    require(julia.is_file(), 'Julia executable missing; supply --julia')
    require(depot.is_dir(), 'Julia depot missing; supply --depot')
    return julia, depot

def verify(out, completion_sha, provenance_sha):
    import numpy as np
    require(sha(out/'completion.toml') == completion_sha, 'External completion pin differs')
    require(sha(out/'provenance.json') == provenance_sha, 'External provenance pin differs')
    prov = json.loads((out/'provenance.json').read_text())
    done = read_toml(out/'completion.toml'); meta = done['metadata']
    require(done['status']=='complete' and done['production_receiver_solves']==0, 'Incomplete generation')
    require((meta['N'],meta['rate'],meta['code_n'],meta['code_k'],meta['frame_ofdm_symbols']) ==
            (2048,'1/2',12240,6120,3), 'Foreign geometry')
    require(prov['runtime_revision']==REVISION and meta['provenance_sha256']==provenance_sha, 'Provenance binding')
    require(meta['case_indices']==prov['case_indices'] and meta['hydrophone']==prov['hydrophone'], 'Selection changed')
    require(meta['population_complete']==(meta['case_indices']==list(range(1,9025))), 'Incorrect completeness')
    canonical=population(meta['hydrophone'])
    expected=[canonical[i-1] for i in meta['case_indices']]
    require(meta['case_ids']==[r[0] for r in expected] and set(done['cases'])==set(meta['case_ids']), 'Coverage changed')
    require(sha(out/'reference.toml')==done['reference_sha256'], 'Reference pin differs')
    reference=read_toml(out/'reference.toml')
    require(reference['metadata']==meta and set(reference['cases'])==set(done['cases']), 'Reference coverage differs')
    for entry in prov['sources'].values():
        require(sha(out/'source_snapshot'/entry['sha256'])==entry['sha256'], 'Source snapshot changed')
    checked=set(); object_bytes=0; frame_noise={}
    for number,(id,p,c,s,f) in enumerate(expected,1):
        path=out/'cases'/f'{id}.toml'
        require(sha(path)==done['cases'][id], f'Receipt changed: {id}')
        row=read_toml(path); identity=row['canonical_identity']
        require(row['N']==2048 and row['rate']=='1/2' and row['hydrophone']==meta['hydrophone'], 'Receipt geometry')
        require(row['population_case_index']==meta['case_indices'][number-1] and row['case_id']==id, 'Receipt selection')
        require(identity==reference['cases'][id] and row['provenance_sha256']==provenance_sha, 'Identity differs')
        require(identity['configuration_sha256']==CONFIG[p] and identity['graph_sha256']==GRAPH and
                identity['capture_sha256']==CAPTURE[c-1] and identity['payload_bits']==PAYLOAD[p], 'Input pins differ')
        require(identity['payload_seed']==4+100000*c+f and
                identity['noise_seed']==4+10000000+100000*c+1000*meta['hydrophone']+f, 'Seeds differ')
        arrays={}
        for name in FIVE:
            obj=row['arrays'][name]; digest=obj['sha256']; relative=f'objects/{digest}.bin'
            require(len(digest)==64 and all(x in '0123456789abcdef' for x in digest) and obj['path']==relative, 'Unsafe object path')
            path=out/relative; itemsize=1 if name=='payload' else 16
            require(obj['dtype']==('UInt8' if name=='payload' else 'ComplexF64') and obj['endianness']=='little' and
                    obj['shape']==[obj['elements']] and obj['bytes']==obj['elements']*itemsize and
                    path.stat().st_size==obj['bytes'] and identity[name+'_sha256']==digest, 'Array metadata differs')
            if digest not in checked:
                require(sha(path)==digest, f'Object changed: {id}/{name}')
                checked.add(digest);object_bytes+=obj['bytes']
            arrays[name]=np.fromfile(path,dtype='u1' if name=='payload' else '<c16')
            require(bool(np.isfinite(arrays[name]).all()), 'Nonfinite array')
        require(len(arrays['payload'])==PAYLOAD[p] and bool((arrays['payload']<=1).all()), 'Payload bits invalid')
        require(arrays['replayed'].shape==arrays['noise'].shape==arrays['received'].shape, 'Signal length differs')
        require(np.array_equal(arrays['replayed']+arrays['noise'],arrays['received']), 'Received construction differs')
        power=float(np.mean(np.abs(arrays['replayed'])**2))
        require(bool(np.isclose(power,row['reference_power'],rtol=1e-12,atol=0)) and power>0, 'Replay power differs')
        require(bool(np.isclose(row['noise_power'],power/10**(s/10),rtol=1e-12,atol=0)), 'Noise power differs')
        key=(p,c,f)
        if key not in frame_noise:
            frame_noise[key]=(s,arrays['noise'].copy())
        else:
            snr0,n0=frame_noise[key]
            require(bool(np.allclose(arrays['noise'],n0*10**(-(s-snr0)/20),rtol=1e-12,atol=1e-14)), 'Noise seed reuse differs')
        if number%752==0: print(f'VERIFIED {number}/{len(expected)}',flush=True)
    return dict(status='passed',cases=len(expected),population_complete=meta['population_complete'],
                N=2048,rate='1/2',hydrophone=meta['hydrophone'],unique_objects=len(checked),
                object_bytes=object_bytes,completion_sha256=completion_sha,provenance_sha256=provenance_sha,
                reference_sha256=done['reference_sha256'],receiver_solves=0)

def generate(args):
    out=args.output.resolve(); package=args.package.resolve()
    require(not out.exists(), 'Use a new output directory')
    julia,depot=runtime_paths(package,args.julia,args.depot)
    indices=[1,2,3009,3010,6017,6018] if args.sample else list(range(1,9025))
    source_manifest=BASE/'sources/runtime/manifest.json'
    manifest=json.loads(source_manifest.read_text())
    require(manifest['revision']==REVISION, 'Wrong frozen runtime')
    sources={}
    for entry in manifest['files']:
        relative=Path(entry['path']).relative_to('cache')
        path=package/'app/scaffolds/h2/frozen'/relative
        require(sha(path)==entry['sha256'], f'Frozen source mismatch: {path}')
        sources['runtime/'+relative.as_posix()]=dict(path=str(path),sha256=entry['sha256'])
    for p,digest in CONFIG.items():
        require(sha(HERE.parent/'configs'/f'n2048-r05-{p}.toml')==digest, 'Config mismatch')
    for c,digest in enumerate(CAPTURE,1):
        require(sha(package/'inputs/data'/f'red_{c}.mat')==digest, 'Capture mismatch')
    own=[HERE/'export_inputs.jl',HERE/'bundle.py',HERE.parent/'fixtures.jl',BASE/'fixtures.jl',
         BASE/'runtime_compatibility.jl',source_manifest]+list((HERE.parent/'configs').glob('*.toml'))
    for path in own:
        sources[path.relative_to(ROOT).as_posix()]=dict(path=str(path),sha256=sha(path))
    envroot=package/'app/scaffolds/h2/frozen/environment'
    for name in ('Project.toml','Manifest.toml'):
        path=envroot/name;sources['environment/'+name]=dict(path=str(path),sha256=sha(path))
    campaign=package/'app/scaffolds/h2/campaign.toml'
    sources['scaffold/campaign.toml']=dict(path=str(campaign),sha256=sha(campaign))
    require(shutil.disk_usage(out.parent).free>12*1024**3,'Insufficient generation budget')
    for directory in ('objects','cases','source_snapshot'):
        (out/directory).mkdir(parents=True,exist_ok=False)
    for entry in sources.values():
        dest=out/'source_snapshot'/entry['sha256']
        if not dest.exists():shutil.copyfile(entry['path'],dest)
    provenance=dict(schema_version=1,campaign_id='DARIA-IRIS-R12-N2048-20261214-001',
        classification='new physical input registration before receiver solves; no archived-equivalence claim',
        producer_hostname=socket.gethostname(),producer_commit=subprocess.check_output(
            ['git','-C',str(ROOT),'rev-parse','HEAD'],text=True).strip(),runtime_revision=REVISION,
        N=2048,rate='1/2',hydrophone=args.hydrophone,case_indices=indices,sources=sources,
        configs=CONFIG,captures=CAPTURE,graph_sha256=GRAPH,receiver_solves=0,offline=True,
        execution=dict(julia=str(julia),julia_sha256=sha(julia),depot=str(depot),project=str(envroot),
                       julia_threads=1,gc_threads=1,blas_threads=1,fftw_threads=1,compiled_modules=False))
    write_json(out/'provenance.json',provenance);provenance_sha=sha(out/'provenance.json')
    env=dict(os.environ,DARIA_PACKAGE_ROOT=str(package),JULIA_DEPOT_PATH=str(depot),
        JULIA_PKG_OFFLINE='true',JULIA_PKG_PRECOMPILE_AUTO='0',JULIA_NUM_THREADS='1',
        JULIA_LOAD_PATH=os.pathsep.join(('@','@stdlib')),JULIA_HEAP_SIZE_HINT='1000M',
        OPENBLAS_NUM_THREADS='1',OMP_NUM_THREADS='1',MKL_NUM_THREADS='1',FFTW_NUM_THREADS='1')
    command=[str(julia),'--startup-file=no','--compiled-modules=no','--threads=1','--gcthreads=1',
             '--heap-size-hint=1000M',f'--project={envroot}',
             str(HERE/'export_inputs.jl'),str(package),str(out),str(args.hydrophone),
             ','.join(map(str,indices)) if args.sample else '1:9024',provenance_sha]
    started=time.monotonic()
    with (out/'generator.stdout.log').open('x') as log,(out/'generator.stderr.log').open('x') as err:
        result=subprocess.run(command,env=env,stdout=log,stderr=err,
                              creationflags=subprocess.CREATE_NO_WINDOW if os.name=='nt' else 0)
    require(result.returncode==0, f'Generator failed: {out}/generator.stderr.log')
    for entry in sources.values():require(sha(entry['path'])==entry['sha256'], 'Live source changed during generation')
    pins=dict(completion_sha256=sha(out/'completion.toml'),provenance_sha256=provenance_sha)
    verified=verify(out,pins['completion_sha256'],pins['provenance_sha256']);verified['elapsed_seconds']=time.monotonic()-started
    write_json(out/'verification.json',verified)
    write_json(out/'pins.json',dict(**pins,reference_sha256=sha(out/'reference.toml'),verification_sha256=sha(out/'verification.json')))
    print(json.dumps(verified,indent=2),flush=True)

def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest='action',required=True)
    run=sub.add_parser('generate');run.add_argument('--package',type=Path,default=Path('C:/DARIA_H23'))
    run.add_argument('--output',type=Path,required=True);run.add_argument('--hydrophone',type=int,choices=(1,2,3),required=True)
    run.add_argument('--sample',action='store_true')
    run.add_argument('--julia',type=Path,help='Existing Julia executable; defaults to package/runtime/julia/bin/julia.exe')
    run.add_argument('--depot',type=Path,help='Existing offline Julia depot; defaults to package/runtime/depot')
    check=sub.add_parser('verify');check.add_argument('--output',type=Path,required=True)
    check.add_argument('--completion-sha',required=True);check.add_argument('--provenance-sha',required=True)
    args=parser.parse_args()
    if args.action=='generate':generate(args)
    else:print(json.dumps(verify(args.output,args.completion_sha,args.provenance_sha),indent=2))

if __name__=='__main__':main()
