"""Package verified physical inputs, read back every member, and split for delivery."""
import argparse
import datetime
import gzip
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import bundle

RESERVE = 10 * 1024**3
PART_SIZE = 1024**3


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path)
    parser.add_argument('registration', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--tag', required=True)
    args = parser.parse_args()
    root, registration, output = (p.resolve() for p in
                                  (args.input, args.registration, args.output))
    pins = json.loads((registration / 'pins.json').read_text())
    verified = bundle.verify(root, pins['completion_sha256'], pins['provenance_sha256'])
    bundle.require(verified['population_complete'] and verified['cases'] == 9024,
                   'Only a complete physical input population can be delivered')
    for name in ('completion', 'provenance', 'reference', 'verification'):
        extension = '.toml' if name in ('completion', 'reference') else '.json'
        bundle.require(bundle.sha(root / (name + extension)) == pins[name + '_sha256'],
                       f'Registration pin differs: {name}')
    bundle.require(not output.exists(), 'Use a fresh delivery output directory')
    bundle.require(root != output and root not in output.parents,
                   'Delivery output must be outside the input bundle')
    inventory = {}
    for path in sorted(root.rglob('*')):
        bundle.require(not path.is_symlink(), f'Symlink is not a physical input: {path}')
        if path.is_file():
            inventory[path.relative_to(root).as_posix()] = {
                'sha256': bundle.sha(path), 'bytes': path.stat().st_size}
    size = sum(row['bytes'] for row in inventory.values())
    bundle.require(shutil.disk_usage(output.parent).free > RESERVE + 2.1 * size,
                   'Insufficient archive and part budget above 10 GiB reserve')
    output.mkdir()
    archive = output / (args.tag + '.tar.gz')
    print(f'PACKAGING {len(inventory)} files, {size} bytes', flush=True)
    with archive.open('xb') as raw:
        with gzip.GzipFile(filename='', mode='wb', fileobj=raw, compresslevel=1, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode='w|') as tar:
                for index, (name, row) in enumerate(inventory.items(), 1):
                    path = root / name
                    info = tarfile.TarInfo(name)
                    info.size, info.mode, info.mtime = row['bytes'], 0o644, 0
                    with path.open('rb') as source:
                        tar.addfile(info, source)
                    if index % 2000 == 0:
                        bundle.require(shutil.disk_usage(output).free > RESERVE, 'Disk reserve reached')
                        print(f'PACKAGED {index}/{len(inventory)}', flush=True)
    seen = set()
    with tarfile.open(archive, 'r|gz') as tar:
        for member in tar:
            bundle.require(member.isfile() and member.name in inventory and member.name not in seen,
                           'Unexpected or duplicate archive member')
            seen.add(member.name)
            with tar.extractfile(member) as stream:
                digest = hashlib.file_digest(stream, 'sha256').hexdigest()
            expected = inventory[member.name]
            bundle.require(member.size == expected['bytes'] and digest == expected['sha256'],
                           f'Archive readback differs: {member.name}')
    bundle.require(seen == set(inventory), 'Archive omitted physical inputs')
    print(f'ARCHIVE READBACK PASSED {len(seen)} files', flush=True)
    parts, complete_digest = [], hashlib.sha256()
    with archive.open('rb') as source:
        remaining = archive.stat().st_size
        while remaining:
            path = output / (archive.name + f'.part{len(parts)+1:03d}')
            digest, count = hashlib.sha256(), min(remaining, PART_SIZE)
            with path.open('xb') as part:
                left = count
                while left:
                    data = source.read(min(left, 1024**2))
                    bundle.require(bool(data), 'Unexpected archive EOF')
                    part.write(data)
                    digest.update(data)
                    complete_digest.update(data)
                    left -= len(data)
            bundle.require(bundle.sha(path) == digest.hexdigest(), 'Part readback differs')
            parts.append({'name': path.name, 'bytes': count, 'sha256': digest.hexdigest(),
                          'download_url': 'https://github.com/GabrielARL/daria-h23-results/releases/download/'
                                          + args.tag + '/' + path.name})
            remaining -= count
            print(f'PART VERIFIED {path.name} {count}', flush=True)
    result = dict(schema_version=1, status='verified_locally_ready_to_upload',
                  created_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                  N=2048, rate='1/2', hydrophone=verified['hydrophone'], cases=verified['cases'],
                  release_tag=args.tag, pins=pins, archive_name=archive.name,
                  archive_sha256=complete_digest.hexdigest(), archive_bytes=archive.stat().st_size,
                  uncompressed_bytes=size, archive_members=len(seen), parts=parts,
                  all_archive_members_readback_verified=True, receiver_solves=0,
                  packager_sha256=bundle.sha(Path(__file__)), inventory=inventory)
    bundle.write_json(output / 'archive-manifest.json', result)
    checksums = ''.join(p['sha256'] + '  ' + p['name'] + '\n' for p in parts)
    (output / 'SHA256SUMS.txt').write_text(checksums, encoding='utf-8', newline='\n')
    print(json.dumps({k: v for k, v in result.items() if k != 'inventory'}, indent=2), flush=True)


if __name__ == '__main__':
    main()
