"""Package every completed quarter-rate H3 state, receipt and offline dependency."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import csv, hashlib, json, os, shutil, sys, tomllib, zipfile

ROOT=Path(__file__).resolve().parent.parent
OUT=ROOT/'outputs/h3-r025-full-bundle-20261212-001'
ART=OUT/'archives'
PAYLOAD=OUT/'repo_payload'
REPO=ROOT/'work/daria-h23-results'
BASE=ROOT/'outputs/daria-s2log-h3-campaign-20261211-001'
REPAIR=ROOT/'outputs/daria-s2log-h3-reference-repair-20261212-001'
SCAFFOLD=ROOT/'outputs/daria-s2log-h3-scaffold-20261211-001'
TAG='h3-r025-execution-6000-20261212'
PUBLIC=f'https://github.com/GabrielARL/daria-h23-results/releases/download/{TAG}/'
COMMIT='4306aedf00411711f4ca651c4e34071bb1176308'

def sha(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()

def toml(path):return tomllib.loads(path.read_text(encoding='utf-8'))

def atomic_json(path,value):
    tmp=path.with_name(path.name+'.tmp')
    tmp.write_text(json.dumps(value,indent=2,ensure_ascii=False)+'\n',encoding='utf-8')
    os.replace(tmp,path)

def collect():
    files={};pins={};rows=[]
    def add(path,category):
        path=path.resolve()
        assert path.is_relative_to(ROOT) and path.is_file() and not path.is_symlink(),str(path)
        relative=path.relative_to(ROOT).as_posix()
        assert '.git' not in path.parts
        files[relative]=(path,category)
    for directory,expected in ((BASE,5284),(REPAIR,716)):
        run=toml(directory/'run.toml');rh=sha(directory/'run.toml')
        assert run['source_commit']==COMMIT
        markers=sorted((directory/'case_completion').glob('*.toml'))
        assert len(markers)==expected
        states=set()
        for marker_path in markers:
            marker=toml(marker_path);rp=directory/'cases'/marker_path.name;r=toml(rp)
            assert r['case_id']==marker['case_id']==marker_path.stem
            assert r['run_sha256']==marker['run_sha256']==rh
            assert sha(rp)==marker['receipt_sha256']
            state=directory/r['state_path'];assert state.is_file()
            assert r['state_sha256']==marker['state_sha256']
            pins[str(state.resolve())]=r['state_sha256'];states.add(state.resolve())
            rows.append(dict(attempt=directory.name,case_id=r['case_id'],payload_bits=r['payload_bits'],
                payload_errors=r['payload_errors'],crc_valid=r['crc_valid'],syndrome=r['syndrome'],
                strict_accepted=r['strict_accepted'],false_accept=r['false_accept'],iterations=r['iterations_run'],
                input_sha256=r['input_sha256'],word_sha256=r['word_sha256'],state_sha256=r['state_sha256'],
                state_path=state.relative_to(ROOT).as_posix(),receipt_sha256=marker['receipt_sha256']))
        assert states=={p.resolve() for p in (directory/'states').glob('*.jls')}
        for path in directory.rglob('*'):
            if path.is_file():add(path,'states' if path.resolve() in states else 'metadata')
        for label,entry in run['sources'].items():
            path=Path(entry['path']);assert sha(path)==entry['sha256'],label
            frozen=directory/entry['snapshot'];assert sha(frozen)==entry['sha256'],label
            prior=pins.get(str(path.resolve()))
            assert prior is None or prior==entry['sha256'],label
            pins[str(path.resolve())]=entry['sha256'];add(path,'metadata')
    assert len(rows)==len({r['case_id'] for r in rows})==6000
    ids=toml(BASE/'run.toml')['case_ids']
    assert {r['case_id'] for r in rows}==set(ids[:6000])
    positions={cid:i for i,cid in enumerate(ids)};rows.sort(key=lambda r:positions[r['case_id']])
    reg=toml(REPAIR/'registration.toml')
    for key,value in reg.items():
        if key.endswith('_path'):
            path=Path(value);expected=reg.get(key[:-5]+'_sha256')
            if expected:assert sha(path)==expected
            add(path,'metadata')
    for path in SCAFFOLD.rglob('*'):
        if path.is_file():add(path,'recordings' if path.suffix=='.mat' else 'metadata')
    # Verify each distributed Red recording against the identities recorded during execution.
    with (SCAFFOLD/'package/app/scaffolds/h3/frozen/evidence/reference_index.csv').open(newline='',encoding='utf-8') as f:
        references=list(csv.DictReader(f))
    for capture in range(1,5):
        hashes={r['capture_sha256'] for r in references if int(r['capture'])==capture}
        assert len(hashes)==1
        path=SCAFFOLD/f'package/inputs/data/red_{capture}.mat';pins[str(path.resolve())]=hashes.pop()
    runtime=ROOT/'outputs/daria-windows/runtime'
    for name in ('julia-1.12.6','python'):
        for path in (runtime/name).rglob('*'):
            if path.is_file():add(path,'runtime')
    for name in ('packages','artifacts','registries'):
        for path in (runtime/'depot'/name).rglob('*'):
            if path.is_file() and '.git' not in path.parts:add(path,'runtime')
    experiment=REPO/'experiments/receiver-compatibility-n1024'
    for path in experiment.iterdir():
        if path.is_file():add(path,'metadata')
    extra=('audit_h3_quarter_bundle.jl','replay_h3_quarter_bundle.jl','use_h3_quarter_bundle.ps1',
        'verify_h3_quarter_bundle.py','build_h3_quarter_bundle.py','publish_h3_quarter_bundle.py',
        'h3_quarter_bundle_README.md','h3_reference_continuation.jl','prepare_h3_repair.py','run_h3_reference_repair.ps1',
        'h3_reference_repair_README.md','compare_h3_reference.py','diagnose_h3_identity.jl',
        'diagnose_h3_identity.ps1','check_h3_resume.py','publish_h3_repair.py','github_owner_access.py')
    for name in extra:add(ROOT/'work'/name,'metadata')
    audit=toml(OUT/'scientific-audit.toml')
    assert audit['status']=='passed' and audit['full_states_deserialized_and_validated']==6000
    add(OUT/'scientific-audit.toml','metadata')
    return files,pins,rows,audit

def pack(name,entries,pins):
    dest=ART/name;partial=dest.with_suffix('.zip.partial')
    index=OUT/(name+'.index.json')
    if dest.exists() and index.exists():
        old=json.loads(index.read_text(encoding='utf-8'))
        recorded={r['path']:r for r in old['files']}
        current={relative for relative,path,category in entries}
        reusable=set(recorded)==current and sha(dest)==old['archive']['sha256']
        if reusable:
            for relative,path,category in entries:
                r=recorded[relative]
                if path.stat().st_size!=r['bytes'] or sha(path)!=r['sha256'] or pins.get(str(path.resolve()),r['sha256'])!=r['sha256']:
                    reusable=False;break
        if reusable:
            print('ARCHIVE_REUSED '+name,flush=True)
            return old['archive'],old['files']
    records=[]
    with zipfile.ZipFile(partial,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=1,allowZip64=True) as z:
        for relative,path,category in entries:
            size=path.stat().st_size
            info=zipfile.ZipInfo(relative,date_time=(2026,12,12,0,0,0))
            info.compress_type=zipfile.ZIP_DEFLATED;info._compresslevel=1;info.external_attr=0o100644<<16
            h=hashlib.sha256();count=0
            with path.open('rb') as source,z.open(info,'w',force_zip64=True) as target:
                while block:=source.read(4*1024*1024):target.write(block);h.update(block);count+=len(block)
            assert count==size and path.stat().st_size==size
            digest=h.hexdigest();expected=pins.get(str(path.resolve()))
            assert expected is None or expected==digest,'Pinned file changed: '+relative
            records.append(dict(path=relative,bytes=size,sha256=digest,archive=name,category=category))
    assert partial.stat().st_size<2*1024**3
    os.replace(partial,dest)
    record=dict(name=name,bytes=dest.stat().st_size,sha256=sha(dest),files=len(records),url=PUBLIC+name)
    atomic_json(OUT/(name+'.index.json'),dict(archive=record,files=records))
    print(json.dumps({'archive_ready':name,'bytes':record['bytes'],'files':len(records)}),flush=True)
    return record,records

def main():
    ART.mkdir(parents=True,exist_ok=True);PAYLOAD.mkdir(exist_ok=True)
    files,pins,rows,audit=collect()
    groups={};state_groups=[];chunk=[];size=0
    for relative,(path,category) in sorted(files.items()):
        entry=(relative,path,category)
        if category=='states':
            if chunk and size+path.stat().st_size>512*1024**2:state_groups.append(chunk);chunk=[];size=0
            chunk.append(entry);size+=path.stat().st_size
        else:groups.setdefault(category,[]).append(entry)
    if chunk:state_groups.append(chunk)
    jobs=[('execution-metadata.zip',groups['metadata']),('offline-windows-runtime.zip',groups['runtime']),
          ('red-recordings.zip',groups['recordings'])]
    jobs += [(f'states-{i:03d}.zip',g) for i,g in enumerate(state_groups,1)]
    print(json.dumps({'packing_archives':len(jobs),'files':len(files),'uncompressed_bytes':sum(p.stat().st_size for p,c in files.values())}),flush=True)
    archives=[];records=[]
    with ThreadPoolExecutor(max_workers=8) as pool:
        futures={pool.submit(pack,name,entries,pins):name for name,entries in jobs}
        for f in as_completed(futures):
            a,r=f.result();archives.append(a);records+=r
    summary=dict(bundle_id=TAG,source_commit=COMMIT,code_rate=0.25,ofdm_n=1024,hydrophone=3,
        completed_cases=6000,canonical_total_cases=9024,requested_target_reached=True,
        full_population_complete=False,attempt_cases=[5284,716],saved_states=6000,
        includes=['full serialized states and 50-step traces','all receipts and completion markers',
                  'original failure and separate repair provenance','frozen sources and both references',
                  'Julia 1.12.6 Windows runtime and offline package depot','Red 1-4 recordings','audit and exact replay tools'],
        external_thinkpad_waveform_identity_verified=False,scientific_audit=audit,
        totals=dict(payload_errors=sum(r['payload_errors'] for r in rows),payload_bits=sum(r['payload_bits'] for r in rows),
                    crc_valid_cases=sum(r['crc_valid'] for r in rows),strict_accepted_cases=sum(r['strict_accepted'] for r in rows),
                    false_accepts=sum(r['false_accept'] for r in rows)),
        release_url=f'https://github.com/GabrielARL/daria-h23-results/releases/tag/{TAG}')
    manifest=dict(schema_version=1,**summary,created_utc=datetime.now(timezone.utc).isoformat(),
        archives=sorted(archives,key=lambda r:r['name']),files=sorted(records,key=lambda r:r['path']),
        exclusions=['Git authentication/configuration','Julia compiled caches and usage logs','unrelated campaigns','rate-1/2 diagnostics'])
    atomic_json(PAYLOAD/'bundle-manifest.json',manifest);atomic_json(PAYLOAD/'summary.json',summary)
    with (PAYLOAD/'cases.csv').open('w',newline='',encoding='utf-8') as f:
        writer=csv.DictWriter(f,fieldnames=list(rows[0]));writer.writeheader();writer.writerows(rows)
    shutil.copy2(ART/'execution-metadata.zip',PAYLOAD/'execution-metadata.zip')
    for name in ('verify_h3_quarter_bundle.py','audit_h3_quarter_bundle.jl','replay_h3_quarter_bundle.jl','use_h3_quarter_bundle.ps1','build_h3_quarter_bundle.py','publish_h3_quarter_bundle.py'):
        shutil.copy2(ROOT/'work'/name,PAYLOAD/name)
    shutil.copy2(OUT/'scientific-audit.toml',PAYLOAD/'scientific-audit.toml')
    shutil.copy2(ROOT/'work/h3_quarter_bundle_README.md',PAYLOAD/'README.md')
    checksums=''.join(f"{a['sha256']}  {a['name']}\n" for a in manifest['archives'])
    (PAYLOAD/'SHA256SUMS').write_text(checksums,encoding='ascii')
    print(json.dumps({'bundle_ready':str(PAYLOAD),'archives':len(archives),'compressed_bytes':sum(a['bytes'] for a in archives)}),flush=True)

if __name__=='__main__':main()
