#!/usr/bin/env python3
"""Generate or check publication coverage and recorded artifact checks."""
import argparse
import csv
import hashlib
import json
from collections import defaultdict
from pathlib import Path
try:
    import tomllib
except ImportError:
    import tomli as tomllib
from archive import Archive, ROOT

def read_csv(p):
    with p.open(newline='') as f: return list(csv.DictReader(f))
def write_csv(p,rows):
    if rows:
        with p.open('w',newline='') as f:
            w=csv.DictWriter(f,fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)

def verify():
    archive=Archive()
    runs=read_csv(ROOT/'juna_runs.csv')+read_csv(ROOT/'bp_results.csv')
    checks=read_csv(ROOT/'receipt_checks.csv')
    wanted={r['archive_path']:r['sha256'] for r in runs}
    for r in checks:
        if r['target_path'] in wanted and wanted[r['target_path']]!=r['expected_sha256']:
            raise ValueError('Conflicting expected hash')
        wanted[r['target_path']]=r['expected_sha256']
    for r in archive.entries():
        if r['path'] in wanted:
            if wanted.pop(r['path'])!=r['sha256']:
                raise ValueError('Recorded hash differs: '+r['path'])
    if wanted: raise ValueError('Missing catalogued paths: '+str(list(wanted)[:5]))
    source_rows=read_csv(ROOT/'source_index.csv')
    for r in source_rows:
        if r['status']=='verified':
            archive.read_digest(r['sha256'])
            raw=(ROOT/r['readable_source']).read_bytes()
            if hashlib.sha256(raw).hexdigest()!=r['sha256']:
                raise ValueError('Readable source differs: '+r['readable_source'])
    result=dict(catalogued_result_tables=len(runs),receipt_checks=len(checks),
                verified_source_references=sum(r['status']=='verified' for r in source_rows),
                unresolved_source_references=sum(r['status']=='unresolved' for r in source_rows),
                excluded_runtime_source_references=sum(r['status']=='excluded_runtime_binary' for r in source_rows))
    print(json.dumps(result,indent=2))
    return result

def generate(juna,bp):
    archive=Archive()
    jrows=read_csv(juna/'runs.csv'); brows=read_csv(bp/'results.csv')
    primary={('JunaV2-runs/'+r['path']).rsplit('/',1)[0] for r in jrows}
    entries={}; inventory=defaultdict(lambda:dict(paths=0,bytes=0))
    for r in archive.entries():
        group='/'.join(r['path'].split('/')[:2])
        inventory[group]['paths']+=1; inventory[group]['bytes']+=int(r['bytes'])
        if r['path'].rsplit('/',1)[0] in primary and Path(r['path']).name in (
                'completion.json','completion.toml','campaign_completion.toml','frames.csv','aggregate.csv','manifest.json','manifest.toml'):
            entries[r['path']]=r
    write_csv(ROOT/'directory_inventory.csv',[dict(directory=k,**v) for k,v in sorted(inventory.items())])
    results=[]
    for r in jrows:
        key='JunaV2-runs/'+r['path']
        if entries[key]['sha256']!=r['frames_sha256']: raise ValueError('Changed frame table: '+key)
        results.append(dict(archive_path=key,N=r['N'],rate=r['rate'],receivers=r['receivers'],
                            hydrophones=r['hydrophones'],rows=r['rows'],completion_status=r['completion_status'],
                            configurations=r['configurations'],source_commit=r['source_commit'],
                            row_statuses=r['row_statuses'],sha256=r['frames_sha256']))
    write_csv(ROOT/'juna_runs.csv',results)
    write_csv(ROOT/'bp_results.csv',[dict(archive_path='bp-gd-runs/'+r['path'],rows=r['rows'],
                                       sha256=r['sha256'],fields=r['fields']) for r in brows])
    for audit,scope,prefix in [(juna,'JunaV2-runs','juna'),(bp,'bp-gd-runs','bp')]:
        rows=read_csv(audit/'folders.csv')
        for r in rows:
            # The earlier publication lookup is superseded by this export.
            for k in list(r):
                if 'published' in k: del r[k]
            r['archive_prefix']=scope+'/'+r['folder']+'/'
        write_csv(ROOT/(prefix+'_folders.csv'),rows)
    checks=[]
    for directory in sorted(primary):
        record=next((entries[directory+'/'+n] for n in ('completion.json','completion.toml','campaign_completion.toml')
                     if directory+'/'+n in entries),None)
        if not record: continue
        raw=archive.read_digest(record['sha256'])
        data=json.loads(raw) if record['path'].endswith('.json') else tomllib.loads(raw.decode())
        expected={}
        for name,field in [('frames.csv','frames_sha256'),('aggregate.csv','aggregate_sha256'),('manifest.json','manifest_sha256')]:
            if data.get(field):
                if name=='manifest.json' and directory+'/'+name not in entries: name='manifest.toml'
                expected[name]=data[field]
        for group in ('artifact_hashes','artifacts'):
            for name,h in data.get(group,{}).items():
                if name in ('frames.csv','aggregate.csv','manifest.json','manifest.toml') and isinstance(h,str): expected[name]=h
        for name,h in expected.items():
            target=directory+'/'+name
            if target not in entries or entries[target]['sha256']!=h: raise ValueError('Receipt mismatch: '+target)
            checks.append(dict(receipt_path=record['path'],field=name,target_path=target,expected_sha256=h))
    for r in read_csv(bp/'hash_checks.csv'):
        if r['status']!='pass': raise ValueError('Nonpassing input audit')
        target='bp-gd-runs/'+str(Path(r['target']).relative_to('/home/gabiel/Documents/GitHub/bp-gd-runs'))
        checks.append(dict(receipt_path='bp-gd-runs/'+r['metadata'],field=r['field'],target_path=target,expected_sha256=r['expected']))
    write_csv(ROOT/'receipt_checks.csv',checks)
    result=verify()
    (ROOT/'VALIDATION.json').write_text(json.dumps(result,indent=2)+'\n')

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--juna-audit',type=Path)
    parser.add_argument('--bp-audit',type=Path)
    args=parser.parse_args()
    if args.juna_audit and args.bp_audit: generate(args.juna_audit,args.bp_audit)
    elif args.juna_audit or args.bp_audit: parser.error('Supply both audit directories')
    else: verify()

if __name__=='__main__': main()
