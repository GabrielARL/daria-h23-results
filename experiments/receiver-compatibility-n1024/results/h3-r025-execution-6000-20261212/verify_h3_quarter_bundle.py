"""Verify and safely extract the complete quarter-rate H3 execution bundle."""
from pathlib import Path, PurePosixPath
import argparse, hashlib, json, os, zipfile

def native(path):
    """Use Windows extended paths for the archive's deeply nested source tree."""
    path=path.resolve()
    if os.name=='nt' and not str(path).startswith('\\\\?\\'):
        value=str(path)
        return Path('\\\\?\\UNC\\'+value[2:] if value.startswith('\\\\') else '\\\\?\\'+value)
    return path

def digest(path):
    with native(path).open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--manifest',type=Path,default=Path(__file__).with_name('bundle-manifest.json'))
    p.add_argument('--archives',type=Path,default=Path(__file__).resolve().parent)
    p.add_argument('--extract',type=Path)
    p.add_argument('--verify-extracted',type=Path)
    a=p.parse_args(); manifest=json.loads(a.manifest.read_text(encoding='utf-8'))
    assert manifest['completed_cases']==6000 and manifest['canonical_total_cases']==9024
    expected={f['path']:f for f in manifest['files']}
    assert len(expected)==len(manifest['files'])
    if a.verify_extracted:
        for i,(name,record) in enumerate(expected.items(),1):
            path=(a.verify_extracted/name).resolve()
            assert path.is_relative_to(a.verify_extracted.resolve()),name
            assert native(path).stat().st_size==record['bytes'] and digest(path)==record['sha256'],name
            if i%1000==0: print(f'Verified {i}/{len(expected)} extracted files',flush=True)
    else:
        for archive in manifest['archives']:
            path=a.archives/archive['name']
            assert path.stat().st_size==archive['bytes'] and digest(path)==archive['sha256'],path.name
            with zipfile.ZipFile(path) as z:
                members=z.infolist()
                planned={k for k,v in expected.items() if v['archive']==archive['name']}
                assert len(members)==len(planned) and {m.filename for m in members}==planned
                for m in members:
                    rel=PurePosixPath(m.filename)
                    assert not rel.is_absolute() and '..' not in rel.parts and ':' not in m.filename
                    assert m.file_size==expected[m.filename]['bytes']
                    if a.extract:
                        target=(a.extract/Path(*rel.parts)).resolve()
                        assert target.is_relative_to(a.extract.resolve())
                        target=native(target)
                        if target.exists():
                            assert digest(target)==expected[m.filename]['sha256'],'Existing file differs: '+str(target)
                            continue
                        target.parent.mkdir(parents=True,exist_ok=True)
                        tmp=target.with_name(target.name+'.extracting')
                        h=hashlib.sha256()
                        with z.open(m) as source,tmp.open('xb') as output:
                            while block:=source.read(4*1024*1024): output.write(block);h.update(block)
                            output.flush();os.fsync(output.fileno())
                        assert h.hexdigest()==expected[m.filename]['sha256'],m.filename
                        os.replace(tmp,target)
            print('Verified '+archive['name'],flush=True)
    print(f"BUNDLE_VERIFIED: {len(expected)} files; all 6000 recorded cases retained",flush=True)

if __name__=='__main__': main()
