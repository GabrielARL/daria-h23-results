#!/usr/bin/env python3
"""Verify, list, or extract authenticated files from the additional run archive."""
import argparse
import csv
import gzip
import hashlib
import json
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent

def safe_relative(value):
    path = PurePosixPath(value)
    if path.is_absolute() or '..' in path.parts or not path.parts:
        raise ValueError('Unsafe archive path: ' + value)
    return path

class Archive:
    def __init__(self, root=ROOT):
        self.root = Path(root).resolve()
        self.summary = json.loads((self.root/'SUMMARY.json').read_text())
        self.objects = {}
        with gzip.open(self.root/'data/objects.csv.gz', 'rt', newline='') as f:
            for row in csv.DictReader(f):
                if row['sha256'] in self.objects:
                    raise ValueError('Duplicate object digest')
                self.objects[row['sha256']] = row

    def entries(self):
        for name in self.summary.get('file_indexes',['data/files.csv.gz']):
            path=(self.root/safe_relative(name)).resolve()
            if not path.is_relative_to(self.root/'data'):
                raise ValueError('File index escapes archive')
            with gzip.open(path, 'rt', newline='') as f:
                yield from csv.DictReader(f)

    def read_digest(self, sha):
        r = self.objects[sha]
        rel = safe_relative(r['pack'])
        p = (self.root/rel).resolve()
        if not p.is_relative_to(self.root/'data/packs'):
            raise ValueError('Pack escapes archive')
        with p.open('rb') as f:
            f.seek(int(r['offset']))
            raw = gzip.decompress(f.read(int(r['compressed_bytes'])))
        if hashlib.sha256(raw).hexdigest() != sha or len(raw) != int(r['bytes']):
            raise ValueError('Object verification failed: ' + sha)
        return raw

    def verify(self):
        for sha in self.objects:
            self.read_digest(sha)
        count = 0
        for r in self.entries():
            safe_relative(r['path'])
            if r['sha256'] not in self.objects or r['bytes'] != self.objects[r['sha256']]['bytes']:
                raise ValueError('Bad file reference: '+r['path'])
            count += 1
        if count != self.summary['archived_paths'] or len(self.objects) != self.summary['unique_objects']:
            raise ValueError('Inventory count mismatch')
        return count

    def extract(self, prefix, output):
        output = Path(output).resolve()
        output.mkdir(parents=True, exist_ok=True)
        count = 0
        for r in self.entries():
            if not r['path'].startswith(prefix):
                continue
            rel = safe_relative(r['path'])
            target = output/rel
            if not target.resolve().is_relative_to(output):
                raise ValueError('Extraction escapes destination')
            target.parent.mkdir(parents=True, exist_ok=True)
            raw = self.read_digest(r['sha256'])
            # Never replace a user's existing file.
            with target.open('xb') as f:
                f.write(raw)
            count += 1
        return count

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--list', action='store_true')
    parser.add_argument('--prefix', default='')
    parser.add_argument('--extract', type=Path, metavar='NEW_DIRECTORY')
    args = parser.parse_args()
    archive = Archive()
    if args.list:
        for row in archive.entries():
            if row['path'].startswith(args.prefix):
                print(row['path'])
    elif args.extract:
        if args.extract.exists():
            raise SystemExit('Choose a new extraction directory.')
        print('Extracted',archive.extract(args.prefix,args.extract),'files.')
    else:
        print('Verified',archive.verify(),'paths and',len(archive.objects),'distinct objects.')

if __name__ == '__main__':
    main()
