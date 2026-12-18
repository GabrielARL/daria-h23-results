"""Materialize Acer's R14 H1 metadata and Red3-4 object subset from saved bytes."""
import argparse, hashlib, json, shutil, tomllib
from pathlib import Path

RANGES = ((1505, 3008), (4513, 6016), (7521, 9024))

def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''): h.update(chunk)
    return h.hexdigest()

def copy_file(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists():
        if sha(source) != sha(target): raise ValueError(f'Existing handoff file differs: {target}')
        return
    shutil.copyfile(source, target)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('input', type=Path)
    ap.add_argument('output', type=Path)
    args = ap.parse_args(); root = args.input.resolve(); out = args.output.resolve()
    if out.exists(): raise ValueError('Use a fresh Acer handoff directory')
    full = out / 'full-manifest'; subset = out / 'subset'
    for name in ('completion.toml', 'provenance.json', 'reference.toml', 'preparation.json', 'verification.json', 'pins.json'):
        copy_file(root / name, full / name)
    for directory in ('cases', 'source_snapshot'):
        for path in (root / directory).iterdir(): copy_file(path, full / directory / path.name)
    done = tomllib.loads((root / 'completion.toml').read_text(encoding='utf-8'))
    selected = set()
    for first, last in RANGES: selected.update(range(first, last + 1))
    case_ids = done['metadata']['case_ids']
    required = set(); selected_rows = []
    for index in sorted(selected):
        case = case_ids[index - 1]; src = root / 'cases' / f'{case}.toml'
        row = tomllib.loads(src.read_text(encoding='utf-8')); selected_rows.append(case)
        copy_file(src, subset / 'cases' / src.name)
        for descriptor in row['arrays'].values(): required.add(descriptor['sha256'])
    for digest in sorted(required): copy_file(root / 'objects' / f'{digest}.bin', subset / 'objects' / f'{digest}.bin')
    for path in (root / 'source_snapshot').iterdir(): copy_file(path, subset / 'source_snapshot' / path.name)
    record = {
        'schema_version': 1, 'status': 'prepared_from_saved_bytes', 'N': 2048, 'rate': '1/4',
        'hydrophone': 1, 'manifest_cases': 9024, 'assigned_cases': len(selected_rows),
        'global_case_ranges': [list(pair) for pair in RANGES], 'case_ids_preserved': True,
        'source_commit': json.loads((root / 'provenance.json').read_text())['source_commit'],
        'completion_sha256': sha(root / 'completion.toml'), 'provenance_sha256': sha(root / 'provenance.json'),
        'reference_sha256': sha(root / 'reference.toml'), 'preparation_sha256': sha(root / 'preparation.json'),
        'verification_sha256': sha(root / 'verification.json'), 'unique_subset_objects': len(required),
        'subset_object_bytes': sum((subset / 'objects' / f'{d}.bin').stat().st_size for d in required),
        'reconstructed_inputs': False, 'receiver_solves': 0,
    }
    (out / 'handoff.json').write_text(json.dumps(record, indent=2, sort_keys=True) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps(record, indent=2, sort_keys=True))

if __name__ == '__main__': main()
