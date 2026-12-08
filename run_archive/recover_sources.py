#!/usr/bin/env python3
"""Recover remaining receipt-pinned text revisions without changing research trees."""
import csv
import gzip
import hashlib
import json
from pathlib import Path
import posixpath
import subprocess
from collections import Counter
from archive import Archive, ROOT
from build import SECRET

WORK=Path('/home/gabiel/Documents/GitHub')
def sha(raw): return hashlib.sha256(raw).hexdigest()
def read_csv(p):
    with p.open(newline='') as f: return list(csv.DictReader(f))
def write_csv(p,rows):
    with p.open('w',newline='') as f:
        w=csv.DictWriter(f,fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)

def main():
    archive=Archive(); rows=read_csv(ROOT/'source_index.csv')
    objects=[]; files=[]; summary=archive.summary
    packname=f'data/packs/{summary["pack_files"]:04d}.pack'
    pack=None; offset=0
    def add(path,raw,origin):
        nonlocal pack,offset
        if SECRET.search(raw): raise ValueError('Credential-like material in '+path)
        h=sha(raw)
        if h not in archive.objects:
            if pack is None: pack=(ROOT/packname).open('xb')
            encoded=gzip.compress(raw,mtime=0)
            r=dict(sha256=h,bytes=len(raw),pack=packname,offset=offset,compressed_bytes=len(encoded))
            pack.write(encoded); offset+=len(encoded); objects.append(r); archive.objects[h]=r
        files.append(dict(path=path,sha256=h,bytes=len(raw),origin=origin))
        return h

    # An analysis script is pinned by its analysis manifest, separately from
    # the decoder's frozen source list.
    relative='experiments/rq3_check_local_persistence_split_awgn_001/analyze_persistence_split.py'
    p=WORK/'bp-gd'/relative
    meta=WORK/'bp-gd-runs/rq3-check-local-persistence-split-awgn-001-20261111/analysis/analysis_manifest.json'
    expected=json.loads(meta.read_text())['analysis_source_sha256']
    if not any(r['sha256']==expected for r in rows):
        raw=p.read_bytes()
        if sha(raw)!=expected: raise ValueError('Analysis source changed')
        key='recovered/bp-gd/'+relative
        add(key,raw,str(p))
        target=ROOT/'source_versions'/expected[:16]/p.name
        target.parent.mkdir(parents=True,exist_ok=True); target.write_bytes(raw)
        rows.append(dict(scope='bp-gd-runs',sha256=expected,source=str(p),
                         manifest=str(meta.relative_to(WORK/'bp-gd-runs')),
                         status='verified',archive_path=key,readable_source=str(target.relative_to(ROOT))))

    groups={}
    for r in rows:
        if r['status']!='unresolved' or r['scope']!='JunaV2-runs': continue
        name=r['source'].replace('\\','/')
        while '//' in name: name=name.replace('//','/')
        for token in ('/JunaCore/','/JunaTest/','/experiments/'):
            if token in name:
                rel=posixpath.normpath(name[name.index(token)+1:]); groups.setdefault(rel,[]).append(r); break
    repo=WORK/'JunaV2'
    for relative,needed in groups.items():
        wanted={r['sha256'] for r in needed}
        candidates=[]
        current=repo/relative
        if current.is_file(): candidates.append(('working file',current.read_bytes()))
        history=subprocess.check_output(['git','-C',str(repo),'log','--all','--format=%H','--',relative],text=True).splitlines()
        found={}
        def consider(origin,raw):
            for value in (raw,raw.replace(b'\r\n',b'\n'),raw.replace(b'\r\n',b'\n').replace(b'\n',b'\r\n')):
                h=sha(value)
                if h in wanted: found[h]=(origin,value)
        for origin,raw in candidates: consider(origin,raw)
        for rev in history:
            if wanted<=found.keys(): break
            result=subprocess.run(['git','-C',str(repo),'show',rev+':'+relative],capture_output=True)
            if result.returncode==0: consider('git:JunaV2:'+rev+':'+relative,result.stdout)
        for r in needed:
            if r['sha256'] not in found: continue
            origin,raw=found[r['sha256']]
            key='recovered/JunaV2/'+r['sha256'][:16]+'/'+relative
            add(key,raw,origin)
            target=ROOT/'source_versions'/r['sha256'][:16]/Path(relative).name
            target.parent.mkdir(parents=True,exist_ok=True); target.write_bytes(raw)
            r.update(status='verified',archive_path=key,readable_source=str(target.relative_to(ROOT)))
        print(relative, 'recovered',len(found),'of',len(wanted),flush=True)
    if pack: pack.close()
    file_index=summary.get('file_indexes',['data/files.csv.gz'])[-1]
    for name,new in [('data/objects.csv.gz',objects),(file_index,files)]:
        if new:
            with gzip.open(ROOT/name,'at',newline='') as f:
                csv.DictWriter(f,fieldnames=list(new[0])).writerows(new)
    write_csv(ROOT/'source_index.csv',rows)
    summary['archived_paths']+=len(files)
    summary['unique_objects']+=len(objects)
    summary['original_bytes_including_duplicates']+=sum(r['bytes'] for r in files)
    summary['stored_object_bytes']+=sum(r['compressed_bytes'] for r in objects)
    summary['pack_files']+=bool(pack)
    summary['source_pins']=dict(Counter(r['status'] for r in rows))
    summary['scope']='Receiver source, configurations, derived tables, diagnostic traces, receipts and result figures; filtered containers expanded. Raw recordings, receiver-state binaries, Julia runtimes, caches, manuscripts and Git metadata excluded. AWGN generated candidate inputs, hard decisions and recovered receipt-pinned LDPC helper dependencies retained.'
    (ROOT/'SUMMARY.json').write_text(json.dumps(summary,indent=2)+'\n')
    print(json.dumps(summary['source_pins'],indent=2))

if __name__=='__main__': main()
