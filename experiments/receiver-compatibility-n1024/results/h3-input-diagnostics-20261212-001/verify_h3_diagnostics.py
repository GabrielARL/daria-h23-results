"""Verify every diagnostic ZIP member and optionally extract without overwriting."""
from pathlib import Path, PurePosixPath
import argparse, hashlib, json, zipfile
def digest(path):
    with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--root',type=Path,default=Path(__file__).resolve().parent)
    p.add_argument('--extract',type=Path);a=p.parse_args()
    manifest=json.loads((a.root/'export-manifest.json').read_text())
    files=0
    for archive in manifest['archives']:
        path=a.root/archive['name']
        if path.stat().st_size!=archive['bytes'] or digest(path)!=archive['sha256']:raise ValueError('Archive digest mismatch')
        expected={r['path']:r for r in archive['members']}
        with zipfile.ZipFile(path) as z:
            if len(z.infolist())!=len(expected) or set(z.namelist())!=set(expected):raise ValueError('Archive member mismatch')
            for member in z.infolist():
                q=PurePosixPath(member.filename)
                if q.is_absolute() or '..' in q.parts or '\\' in member.filename or ':' in member.filename:raise ValueError('Unsafe archive path')
                r=expected[member.filename];data=z.read(member)
                if len(data)!=r['bytes'] or hashlib.sha256(data).hexdigest()!=r['sha256']:raise ValueError('Member checksum mismatch')
                if a.extract:
                    target=a.extract.joinpath(*q.parts)
                    if target.exists():
                        if digest(target)!=r['sha256']:raise ValueError('Existing destination differs')
                    else:
                        target.parent.mkdir(parents=True,exist_ok=True)
                        with target.open('xb') as f:f.write(data)
                files+=1
    for r in manifest['sidecar_files']:
        path=a.root/r['path']
        if path.stat().st_size!=r['bytes'] or digest(path)!=r['sha256']:raise ValueError('Sidecar checksum mismatch: '+r['path'])
    print(json.dumps({'status':'passed','archives':len(manifest['archives']),'members':files,'sidecars':len(manifest['sidecar_files'])}))
if __name__=='__main__':main()
