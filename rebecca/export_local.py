#!/usr/bin/env python3
"""Export existing REBECCA source/results without raw recordings or binaries."""
import argparse
from collections import Counter
import csv
import gzip
import hashlib
import json
import os
from pathlib import Path

SKIP = {'.git','__pycache__','cases','inputs','truth','traces','logs','papers',
        'slides','quarantine','data','depot','node_modules'}
EXTENSIONS = {'.jl','.py','.toml','.json','.csv','.tsv','.md','.txt','.sh','.c','.h'}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--github-root',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    args=p.parse_args()
    base=args.github_root.resolve()
    consolidated=base/'DARIA_REBECCA_IRIS/rebecca'
    out=args.output.resolve()
    out.mkdir(parents=True,exist_ok=False)
    roots=[('consolidated',consolidated)]
    roots += [('anchors/'+q.name,q) for q in sorted((base/'JadeJcade-runs').glob('rebecca-red-anchor-*')) if q.is_dir()]
    entries={}
    excluded=Counter()
    external_locked_artifacts=[]

    def store(source,key,expected=None):
        raw=source.read_bytes()
        digest=hashlib.sha256(raw).hexdigest()
        if expected and digest!=expected:
            raise ValueError('Source pin mismatch: '+str(source))
        if b'\0' in raw:
            if not expected:
                raise ValueError('Unexpected binary in text export: '+str(source))
            external_locked_artifacts.append(dict(path=key,sha256=digest,bytes=len(raw),
                    reason='compiled executable' if raw.startswith(b'\x7fELF') else 'binary decoder support input'))
            return
        compressed=len(raw)>150000 and source.suffix in {'.csv','.json','.toml','.txt'}
        stored='archive/'+key+('.gz' if compressed else '')
        target=out/stored
        target.parent.mkdir(parents=True,exist_ok=True)
        target.write_bytes(gzip.compress(raw,mtime=0) if compressed else raw)
        entries[key]=dict(stored=stored,sha256=digest,bytes=len(raw),
                          encoding='gzip' if compressed else 'identity',
                          origin=str(source.relative_to(base)))

    for prefix,source in roots:
        for here,dirs,files in os.walk(source):
            dirs[:]=sorted(d for d in dirs if d not in SKIP and not d.startswith('.') and 'staging' not in d)
            for name in sorted(files):
                q=Path(here)/name
                if q.is_symlink() or name.startswith('.') or (q.suffix not in EXTENSIONS and
                   not name.startswith(('SHA256SUMS','CODE_SHA','FAST_ANALYTIC','LICENSE','COPYING','Makefile','README'))):
                    excluded[q.suffix or 'no-extension']+=1
                    continue
                store(q,prefix+'/'+str(q.relative_to(source)))

    campaigns=[]
    for d in sorted((consolidated/'runs').iterdir()):
        if not d.is_dir():continue
        lock=d/'frozen_sha256.csv'
        if lock.exists():
            locked=list(csv.DictReader(lock.open()))
            for r in locked:
                # Include every source in the actual campaign lock, including
                # extensionless third-party notices and build files.
                source=d/'frozen'/r['relative_path']
                store(source,'consolidated/'+str(source.relative_to(consolidated)),r['sha256'])
            campaigns.append(dict(name=d.name,locked_files=len(locked),
                                  has_terminal_record=(d/'campaign_completion.toml').exists()))

    by_hash={}
    for key,entry in entries.items(): by_hash.setdefault(entry['sha256'],key)
    lock_audit=[]
    for lock in sorted((consolidated/'provenance').glob('*SHA256SUMS')):
        for line in lock.read_text().splitlines():
            if not line.strip():continue
            expected,path=line.split(maxsplit=1)
            relative=path.strip().removeprefix('*')
            key='consolidated/'+relative
            if key not in entries and (consolidated/relative).is_file():
                store(consolidated/relative,key,expected)
            found=by_hash.get(expected)
            exact=key in entries and entries[key]['sha256']==expected
            external=any(r['path']==key and r['sha256']==expected for r in external_locked_artifacts)
            lock_audit.append(dict(lock=lock.name,original_path=key,expected_sha256=expected,
                                   status='verified' if exact else 'recovered_other_snapshot' if found else
                                          'excluded_external_input' if external else 'unrecovered_revision',
                                   recovered_path=key if exact else found))
    index=dict(schema_version=1,source_root=str(base),source_artifacts=entries,
               receipt_source_checks=[],historical_lock_audit=lock_audit,campaigns=campaigns,
               external_locked_artifacts=external_locked_artifacts,
               source_roots=[dict(prefix=prefix,original=str(source.relative_to(base))) for prefix,source in roots],
               excluded_file_extensions=dict(excluded),
               exclusions=['raw recordings','receiver-state binaries','per-case case directories','input and truth arrays',
                           'per-case traces','process logs','papers and slides','Git metadata','package depots'])
    (out/'SOURCE_INDEX.json').write_text(json.dumps(index,indent=2,sort_keys=True)+'\n')
    print(json.dumps(dict(files=len(entries),original_bytes=sum(e['bytes'] for e in entries.values()),
                         frozen_campaigns=campaigns,external_locked_artifacts=len(external_locked_artifacts),
                         historical_locks=Counter(r['status'] for r in lock_audit)),indent=2))


if __name__=='__main__':main()
