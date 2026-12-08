#!/usr/bin/env python3
"""Build the additional archive from the owner's local run trees; never run receivers."""
import collections
import csv
import gzip
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import posixpath
import re
import subprocess
import tarfile
import time
import zipfile

ROOT = Path(__file__).resolve().parent
WORK = Path('/home/gabiel/Documents/GitHub')
INPUTS = [WORK/'JunaV2-runs',WORK/'bp-gd-runs']
AUDITS = {'JunaV2-runs':Path('/tmp/junav2-runs-audit.KBi3Vx'),
          'bp-gd-runs':Path('/tmp/bp-gd-runs-audit.DIuApm')}
PRUNE = {'.git','__pycache__','node_modules','.julia','depot','cache','cache-moved'}
TEXT = {'.jl','.py','.sh','.json','.jsonl','.toml','.csv','.tsv','.md','.txt',
        '.c','.h','.cpp','.hpp','.html','.svg','.yaml','.yml','.ini','.cfg','.log',
        '.dat','.sha256','.out','.ids','.m','.js','.cmake'}
NOTICE = {'README','LICENSE','COPYRIGHT','NOTICE','Makefile','SOURCE_SHA256SUMS','ENVIRONMENT_SHA256SUMS'}
SECRET = re.compile(rb'(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|-----BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY-----)')

def sha(raw): return hashlib.sha256(raw).hexdigest()
def csv_read(p):
    with p.open(newline='') as f: return list(csv.DictReader(f))
def csv_write(p,rows):
    if rows:
        with p.open('w',newline='') as f:
            w=csv.DictWriter(f,fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
def gz_writer(p,fields):
    raw=p.open('wb'); z=gzip.GzipFile(filename='',mode='wb',fileobj=raw,mtime=0,compresslevel=6)
    stream=io.TextIOWrapper(z,newline=''); w=csv.DictWriter(stream,fieldnames=fields); w.writeheader()
    return stream,raw,w

def policy(name,scope):
    p=PurePosixPath(name)
    if p.is_absolute() or '..' in p.parts: return 'unsafe member path'
    if any(x in PRUNE for x in p.parts): return 'cache or private repository metadata'
    if p.name.startswith('.env') or p.name in ('credentials','id_rsa','id_ed25519'): return 'private configuration'
    if p.suffix in TEXT or p.name in NOTICE: return ''
    if p.suffix in ('.pdf','.png','.jpg') and any(x in p.parts for x in ('figures','analysis')): return ''
    if scope=='bp-gd-runs' and p.suffix in ('.bits','.bin'): return ''
    if p.suffix=='.tex' and 'analysis' in p.parts: return ''
    return 'raw input, state/runtime binary, manuscript/build artifact, or unsupported auxiliary format'

class Builder:
    def __init__(self):
        (ROOT/'data').mkdir(exist_ok=False)
        (ROOT/'data/packs').mkdir()
        self.fs,self.fr,self.fw=gz_writer(ROOT/'data/files.csv.gz',['path','sha256','bytes','origin'])
        self.es,self.er,self.ew=gz_writer(ROOT/'data/exclusions.csv.gz',['path','reason','bytes'])
        self.objects={}; self.first={}; self.count=0; self.total_bytes=0; self.excluded=0
        self.folders=collections.defaultdict(lambda:dict(paths=0,bytes=0))
        self.pack=None; self.packnum=-1; self.packsize=0; self.container_cache={}
        self.start=time.monotonic(); self.last=self.start; self.filecache={}
        self.recovery=[]

    def exclude(self,name,reason,size=''):
        self.ew.writerow(dict(path=name,reason=reason,bytes=size)); self.excluded+=1

    def add(self,name,raw,origin=None,expected=None):
        digest=sha(raw)
        if expected and digest!=expected: raise ValueError('Wrong recovered revision: '+name)
        if digest not in self.objects:
            if SECRET.search(raw): raise ValueError('Credential-like material found in '+name)
            encoded=gzip.compress(raw,compresslevel=5,mtime=0)
            if len(encoded)>75*1024**2: raise ValueError('Oversized compressed object: '+name)
            if self.pack is None or self.packsize+len(encoded)>32*1024**2:
                if self.pack: self.pack.close()
                self.packnum+=1; self.packsize=0
                self.packname=f'data/packs/{self.packnum:04d}.pack'
                self.pack=(ROOT/self.packname).open('wb')
            self.objects[digest]=dict(sha256=digest,bytes=len(raw),pack=self.packname,
                                      offset=self.packsize,compressed_bytes=len(encoded))
            self.pack.write(encoded); self.packsize+=len(encoded); self.first[digest]=name
        self.reference(name,digest,len(raw),origin or name)
        return digest

    def reference(self,name,digest,size,origin):
        self.fw.writerow(dict(path=name,sha256=digest,bytes=size,origin=origin))
        self.count+=1; self.total_bytes+=size
        group='/'.join(name.split('/')[:2])
        self.folders[group]['paths']+=1; self.folders[group]['bytes']+=size
        if time.monotonic()-self.last>20:
            print(json.dumps(dict(paths=self.count,objects=len(self.objects),packs=self.packnum+1,
                                  stored_MB=round(sum(v['compressed_bytes'] for v in self.objects.values())/1e6,1),
                                  current=group)),flush=True)
            self.last=time.monotonic(); self.fs.flush()

    def read_object(self,digest):
        if self.pack: self.pack.flush()
        r=self.objects[digest]
        with (ROOT/r['pack']).open('rb') as f:
            f.seek(r['offset']); return gzip.decompress(f.read(r['compressed_bytes']))

    def container(self,p,name,scope):
        raw=p.read_bytes(); digest=sha(raw)
        self.exclude(name,'container expanded with the same publication filters; original sha256='+digest,len(raw))
        if digest in self.container_cache:
            for member,h,size in self.container_cache[digest]:
                self.reference(name+'.contents/'+member,h,size,name+'!'+member)
            return
        entries=[]
        def consume(member,data):
            reason=policy(member,scope)
            if reason: self.exclude(name+'!'+member,reason,len(data)); return
            h=self.add(name+'.contents/'+member,data,name+'!'+member)
            entries.append((member,h,len(data)))
        if p.name.endswith('.zip'):
            with zipfile.ZipFile(io.BytesIO(raw)) as z:
                for item in z.infolist():
                    if item.is_dir(): continue
                    reason=policy(item.filename,scope)
                    if reason: self.exclude(name+'!'+item.filename,reason,item.file_size); continue
                    consume(item.filename,z.read(item))
        else:
            with tarfile.open(fileobj=io.BytesIO(raw),mode='r:*') as tar:
                for item in tar:
                    if not item.isfile(): continue
                    reason=policy(item.name,scope)
                    if reason: self.exclude(name+'!'+item.name,reason,item.size); continue
                    consume(item.name,tar.extractfile(item).read())
        self.container_cache[digest]=entries

    def scan(self):
        for base in INPUTS:
            for here,dirs,files in os.walk(base):
                dirs.sort(); files.sort()
                for d in list(dirs):
                    p=Path(here)/d
                    if d in PRUNE or p.is_symlink():
                        self.exclude(str(p.relative_to(WORK))+'/', 'cache/private metadata or symlink subtree')
                        dirs.remove(d)
                for filename in files:
                    p=Path(here)/filename; name=str(p.relative_to(WORK))
                    if p.is_symlink(): self.exclude(name,'symlink'); continue
                    if p.name.endswith(('.zip','.tar.gz','.tgz')):
                        self.container(p,name,base.name); continue
                    if p.suffix=='.gz' and Path(p.stem).suffix in TEXT:
                        raw=p.read_bytes(); plain=gzip.decompress(raw)
                        if SECRET.search(plain): raise ValueError('Credential-like material in '+name)
                        self.add(name,raw); continue
                    reason=policy(str(p.relative_to(base)),base.name)
                    if reason: self.exclude(name,reason,p.stat().st_size); continue
                    stat=p.stat(); cachekey=(stat.st_dev,stat.st_ino,stat.st_size,stat.st_mtime_ns)
                    if cachekey in self.filecache:
                        digest=self.filecache[cachekey]
                        self.reference(name,digest,stat.st_size,name); continue
                    raw=p.read_bytes()
                    after=p.stat()
                    if (after.st_size,after.st_mtime_ns)!=(stat.st_size,stat.st_mtime_ns):
                        raise ValueError('Source changed during snapshot: '+name)
                    if p.suffix in TEXT and b'\x00' in raw[:8192]:
                        self.exclude(name,'binary data under text extension',len(raw)); continue
                    self.filecache[cachekey]=self.add(name,raw)

    def recover(self):
        pins=[]
        for scope,audit in AUDITS.items():
            seen=set()
            for r in csv_read(audit/'source_pins.csv'):
                h=r['sha256']
                if h in seen: continue
                seen.add(h)
                pins.append(dict(scope=scope,sha256=h,source=r.get('source_path',r.get('source','')),
                                 manifest=r.get('first_manifest',r.get('metadata',''))))
        bpnames={r['source'] for r in pins if r['scope']=='bp-gd-runs'}
        # Companion sources are read only. Exact receipt hashes select revisions.
        for p in (WORK/'bp-gd').rglob('*'):
            if p.is_file() and p.name in bpnames:
                raw=p.read_bytes(); h=sha(raw)
                if h in {r['sha256'] for r in pins} and h not in self.objects:
                    self.add('recovered/bp-gd/'+str(p.relative_to(WORK/'bp-gd')),raw,str(p),h)
        schedule=WORK/'JadeJcade-runs/r3-trained-parity-admm-awgn-001/train/frozen_schedule.toml'
        self.add('recovered/bp-gd/frozen_schedule.toml',schedule.read_bytes(),str(schedule),
                 '8b18d95d1161cf3da6892801b9e5f1da7747cfd40034dba7cf24b6fb2ecc8e8f')
        # Publication correction: the historical S3 facade pins this exact file.
        revision='486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af'
        filename='src/current_routemap/joint_cbz_temporal_speed_s3.jl'
        raw=subprocess.check_output(['git','-C',str(WORK/'CAJODE'),'show',revision+':'+filename])
        h=self.add('recovered/CAJODE/'+filename,raw,'git:CAJODE:'+revision+':'+filename,
                   '228455661aabb7db5c954d3b1436d2d08efe9d57c122ec98e7d1d8cc70ebaa52')
        pins.append(dict(scope='DARIA historical SPEED-S3',sha256=h,source=filename,manifest='previously published historical manifests'))
        commits={r['path'].rsplit('/',1)[0]:r['source_commit'] for r in csv_read(AUDITS['JunaV2-runs']/'runs.csv')}
        gitcache={}
        for r in pins:
            h=r['sha256']; name=r['source'].replace('\\','/')
            while '//' in name: name=name.replace('//','/')
            ext=Path(name).suffix.lower()
            if h not in self.objects and ext not in ('.exe','.so','.dll'):
                rev=commits.get(r['manifest'].rsplit('/',1)[0],'')
                relative=None
                for token in ('/JunaCore/','/JunaTest/','/experiments/'):
                    if token in name:
                        relative=posixpath.normpath(name[name.index(token)+1:]); break
                if relative and rev:
                    key=(rev,relative)
                    if key not in gitcache:
                        q=subprocess.run(['git','-C',str(WORK/'JunaV2'),'show',rev+':'+relative],capture_output=True)
                        gitcache[key]=q.stdout if q.returncode==0 else None
                    raw=gitcache[key]
                    if raw is not None:
                        for candidate in (raw,raw.replace(b'\r\n',b'\n'),raw.replace(b'\r\n',b'\n').replace(b'\n',b'\r\n')):
                            if sha(candidate)==h:
                                self.add('recovered/JunaV2/'+h[:16]+'/'+relative,candidate,'git:JunaV2:'+rev+':'+relative,h)
                                break
            status='verified' if h in self.objects else ('excluded_runtime_binary' if ext in ('.exe','.so','.dll') else 'unresolved')
            r.update(status=status,archive_path=self.first.get(h,''),readable_source='')
            if status=='verified':
                target=ROOT/'source_versions'/h[:16]/(Path(name).name or 'source')
                target.parent.mkdir(parents=True,exist_ok=True)
                target.write_bytes(self.read_object(h))
                r['readable_source']=str(target.relative_to(ROOT))
            self.recovery.append(r)
        csv_write(ROOT/'source_index.csv',self.recovery)

    def finish(self):
        self.pack.close(); self.fs.close(); self.fr.close(); self.es.close(); self.er.close()
        stream,raw,w=gz_writer(ROOT/'data/objects.csv.gz',['sha256','bytes','pack','offset','compressed_bytes'])
        for record in self.objects.values(): w.writerow(record)
        stream.close(); raw.close()
        source_counts=collections.Counter(r['status'] for r in self.recovery)
        summary=dict(archived_paths=self.count,unique_objects=len(self.objects),
                     original_bytes_including_duplicates=self.total_bytes,
                     stored_object_bytes=sum(v['compressed_bytes'] for v in self.objects.values()),
                     pack_files=self.packnum+1,excluded_entries=self.excluded,source_pins=dict(source_counts),
                     input_roots=[str(p) for p in INPUTS],elapsed_seconds=round(time.monotonic()-self.start,1),
                     source_snapshot_date='2026-12-08',
                     publication_authority='Owner requested: push all the variants and their results',
                     scope='Receiver source, configurations, derived tables, diagnostic traces, receipts and result figures; filtered containers expanded. Raw recordings, runtime/state binaries, caches, manuscripts and Git metadata excluded. AWGN generated candidate inputs and hard decisions retained.')
        (ROOT/'SUMMARY.json').write_text(json.dumps(summary,indent=2)+'\n')
        csv_write(ROOT/'directory_inventory.csv',[dict(directory=k,**v) for k,v in sorted(self.folders.items())])
        print(json.dumps(summary,indent=2),flush=True)

if __name__=='__main__':
    build=Builder(); build.scan(); build.recover(); build.finish()
