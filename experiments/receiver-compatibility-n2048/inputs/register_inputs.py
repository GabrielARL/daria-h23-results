"""Publish compact, externally pinnable metadata for a verified local bundle."""
import argparse
import gzip
import io
from pathlib import Path
import shutil
import tarfile
import bundle

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input',type=Path);parser.add_argument('registration',type=Path)
    args=parser.parse_args();root=args.input.resolve();dest=args.registration.resolve()
    pins=__import__('json').loads((root/'pins.json').read_text())
    verified=bundle.verify(root,pins['completion_sha256'],pins['provenance_sha256'])
    bundle.require(bundle.sha(root/'verification.json')==pins['verification_sha256'],'Verification receipt changed')
    dest.mkdir(parents=True,exist_ok=False)
    for name in ('provenance.json','pins.json','verification.json'):
        shutil.copyfile(root/name,dest/name)
    for name in ('completion.toml','reference.toml'):
        with (root/name).open('rb') as source,(dest/(name+'.gz')).open('xb') as target:
            with gzip.GzipFile(filename='',mode='wb',fileobj=target,mtime=0) as zipped:
                shutil.copyfileobj(source,zipped)
    archive=dest/'receipts-and-source.tar.gz'
    with archive.open('xb') as output:
        with gzip.GzipFile(filename='',mode='wb',fileobj=output,mtime=0) as gz:
            with tarfile.open(fileobj=gz,mode='w|') as tar:
                for directory in ('cases','source_snapshot'):
                    for path in sorted((root/directory).iterdir()):
                        data=path.read_bytes();info=tarfile.TarInfo(path.relative_to(root).as_posix())
                        info.size=len(data);info.mode=0o644;info.mtime=0
                        tar.addfile(info,io.BytesIO(data))
    record=dict(verified,local_bundle_path=str(root),physical_arrays_location='local_only',
        registration_verifier_sha256=bundle.sha(bundle.HERE/'bundle.py'),
        receiver_campaign_launched=False,archive_contains='case receipts and source snapshots; physical arrays retained locally',
        registration_files={p.name:bundle.sha(p) for p in dest.iterdir() if p.is_file()})
    bundle.write_json(dest/'registration.json',record)
    print(__import__('json').dumps(record,indent=2))

if __name__=='__main__':main()
