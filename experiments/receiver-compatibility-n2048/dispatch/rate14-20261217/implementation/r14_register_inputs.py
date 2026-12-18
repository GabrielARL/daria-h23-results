"""Create the compact, authenticated R14 input handoff; never copies signal objects."""
import argparse, gzip, hashlib, importlib.util, io, json, shutil, tarfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
VERIFY = HERE.parent / 'preparation-20261217-001' / 'verify_inputs.py'
spec = importlib.util.spec_from_file_location('r14_verify_inputs', VERIFY)
V = importlib.util.module_from_spec(spec); spec.loader.exec_module(V)

def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''): h.update(chunk)
    return h.hexdigest()

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('input', type=Path); ap.add_argument('registration', type=Path)
    args = ap.parse_args(); root = args.input.resolve(); dest = args.registration.resolve()
    pins = json.loads((root / 'pins.json').read_text(encoding='utf-8'))
    verified = V.verify(root, pins['completion_sha256'], pins['provenance_sha256'])
    V.require(sha(root / 'verification.json') == pins['verification_sha256'], 'Verification receipt changed')
    dest.mkdir(parents=True, exist_ok=False)
    for name in ('provenance.json', 'pins.json', 'verification.json', 'preparation.json'):
        shutil.copyfile(root / name, dest / name)
    for name in ('completion.toml', 'reference.toml'):
        with (root / name).open('rb') as source, (dest / (name + '.gz')).open('xb') as target:
            with gzip.GzipFile(filename='', mode='wb', fileobj=target, mtime=0) as zipped:
                shutil.copyfileobj(source, zipped)
    archive = dest / 'receipts-and-source.tar.gz'
    with archive.open('xb') as output, gzip.GzipFile(filename='', mode='wb', fileobj=output, mtime=0) as gz, tarfile.open(fileobj=gz, mode='w|') as tar:
        for directory in ('cases', 'source_snapshot'):
            for path in sorted((root / directory).iterdir()):
                data = path.read_bytes(); info = tarfile.TarInfo(path.relative_to(root).as_posix())
                info.size = len(data); info.mode = 0o644; info.mtime = 0; tar.addfile(info, io.BytesIO(data))
    record = dict(verified, schema_version=1, campaign_id='DARIA-IRIS-R14-N2048-20261217-001',
        source_commit=json.loads((root / 'provenance.json').read_text())['source_commit'],
        input_manifest_sha256=pins['reference_sha256'], input_pins=pins,
        physical_arrays_location='local_only', archive_contains='case receipts and source snapshots; physical arrays retained locally',
        archive_sha256=sha(archive), receiver_campaign_started=True,
        receiver_campaign_output='C:/DARIA_R14_WORK_H2_20261217_011', receiver_campaign_receivers=['daria', 'iris'])
    (dest / 'registration.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps(record, indent=2, sort_keys=True))

if __name__ == '__main__': main()
