#!/usr/bin/env python3
"""Verify or restore a checkout using saved files and the existing run archive."""
import argparse
import collections
import csv
import hashlib
import importlib.util
import io
import json
from pathlib import Path, PurePosixPath
import re

ROOT = Path(__file__).resolve().parent
DEFAULT = ROOT / 'JunaV2-publish-n1024r5-h1'


def safe_relative(value):
    path = PurePosixPath(value)
    if (not value or not path.parts or path.is_absolute() or '..' in path.parts
            or '\\' in value or re.match(r'^[A-Za-z]:', value)):
        raise ValueError('Unsafe path: ' + value)
    return path


def stored_path(value):
    path = safe_relative(value)
    # Archived Git control files must remain data, not alter this export's Git behavior.
    if path.name in ('.gitattributes', '.gitignore', '.gitmodules'):
        path = path.with_name(path.name + '.original')
    return path


class Snapshot:
    def __init__(self, root=DEFAULT):
        self.root = Path(root).resolve()
        self.source = json.loads((self.root / 'SOURCE.json').read_text())
        inventory_hash = self.source.get('inventory_sha256')
        if inventory_hash and hashlib.sha256((self.root / 'FILES.csv').read_bytes()).hexdigest() != inventory_hash:
            raise ValueError('Snapshot inventory hash mismatch')
        with (self.root / 'FILES.csv').open(newline='') as stream:
            self.rows = list(csv.DictReader(stream))
        self.by_path = {}
        for row in self.rows:
            path = str(safe_relative(row['path']))
            if path != row['path'] or path in self.by_path:
                raise ValueError('Duplicate or noncanonical path: ' + row['path'])
            if row['storage'] not in ('run_archive', 'added', 'excluded'):
                raise ValueError('Unknown storage: ' + row['storage'])
            self.by_path[path] = row
        self.base = None

    def read(self, row):
        if row['storage'] == 'added':
            base = self.root / 'added'
            path = base / stored_path(row['path'])
            if path.is_symlink() or not path.resolve().is_relative_to(base.resolve()):
                raise ValueError('Added file escapes snapshot')
            raw = path.read_bytes()
        elif row['storage'] == 'run_archive':
            if self.base is None:
                spec = importlib.util.spec_from_file_location('existing_run_archive', ROOT.parent / 'run_archive/archive.py')
                module = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(module)
                self.base = module.Archive(ROOT.parent / 'run_archive')
            raw = self.base.read_digest(row['sha256'])
        else:
            raise ValueError('File is excluded: ' + row['path'])
        if len(raw) != int(row['bytes']) or hashlib.sha256(raw).hexdigest() != row['sha256']:
            raise ValueError('File verification failed: ' + row['path'])
        return raw

    def verify(self):
        checked = set()
        counts = collections.Counter()
        for row in self.rows:
            counts[row['storage']] += 1
            if row['storage'] == 'excluded':
                continue
            key = (row['storage'], row['path'] if row['storage'] == 'added' else row['sha256'])
            if key not in checked:
                self.read(row)
                checked.add(key)
        included = counts['added'] + counts['run_archive']
        if included != self.source['included_files'] or counts['excluded'] != self.source['excluded_files']:
            raise ValueError('Snapshot inventory count mismatch')
        actual_added = {str(p.relative_to(self.root / 'added')) for p in (self.root / 'added').rglob('*') if p.is_file()}
        expected_added = {str(stored_path(row['path'])) for row in self.rows if row['storage'] == 'added'}
        if actual_added != expected_added:
            raise ValueError('Added file inventory mismatch')
        supplemental = list(self.supplemental_files())
        return dict(included_files=included, excluded_files=counts['excluded'],
                    reused_files=counts['run_archive'], added_files=counts['added'],
                    verified_storage_entries=len(checked), verified_supplemental_files=len(supplemental))

    def supplemental_files(self):
        seen = set()
        for entry in self.source.get('supplemental_files', []):
            target = str(safe_relative(entry['path']))
            if target in self.by_path or target in seen:
                raise ValueError('Supplement would overwrite a source file: ' + target)
            seen.add(target)
            path = ROOT / safe_relative(entry['package_path'])
            if path.is_symlink() or not path.resolve().is_relative_to(ROOT.resolve()):
                raise ValueError('Supplement escapes archive')
            raw = path.read_bytes()
            if hashlib.sha256(raw).hexdigest() != entry['sha256']:
                raise ValueError('Supplement hash mismatch: ' + target)
            yield target, raw

    def verify_n1024r5(self):
        counts = collections.Counter()
        aggregate_rows = collections.Counter()
        frame_rows = collections.Counter()
        for path, row in self.by_path.items():
            if not re.fullmatch(r'experiments/n1024r5/results/h[123]/jobs/[^/]+/completion.json', path):
                continue
            completion = json.loads(self.read(row))
            if completion['status'] != 'complete':
                raise ValueError('Unexpected completion state: ' + path)
            job = path.rsplit('/', 1)[0]
            hydrophone = path.split('/')[3]
            for name, field in [('aggregate.csv', 'aggregate_sha256'), ('frames.csv', 'frames_sha256'), ('manifest.json', 'manifest_sha256')]:
                content = self.read(self.by_path[job + '/' + name])
                if hashlib.sha256(content).hexdigest() != completion[field]:
                    raise ValueError('Completion hash mismatch: ' + job + '/' + name)
                if name.endswith('.csv'):
                    total = sum(1 for _ in csv.DictReader(io.StringIO(content.decode('utf-8-sig'), newline='')))
                    count_field = 'aggregate_rows' if name == 'aggregate.csv' else 'frame_rows'
                    if total != completion[count_field]:
                        raise ValueError('Completion row count mismatch: ' + job + '/' + name)
                    (aggregate_rows if name == 'aggregate.csv' else frame_rows)[hydrophone] += total
            counts[hydrophone] += 1
        return dict(completed_jobs=dict(counts), aggregate_rows=dict(aggregate_rows), frame_rows=dict(frame_rows))

    def extract(self, output, prefix=''):
        output = Path(output)
        if output.exists() or output.is_symlink():
            raise FileExistsError('Choose a new extraction directory.')
        selected = [row for row in self.rows if row['storage'] != 'excluded' and row['path'].startswith(prefix)]
        if not selected:
            raise ValueError('No included files match the prefix')
        output.mkdir(parents=True)
        destination = output.resolve()
        for row in selected:
            target = destination / safe_relative(row['path'])
            if not target.resolve().is_relative_to(destination):
                raise ValueError('Extraction escapes destination')
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open('xb') as stream:
                stream.write(self.read(row))
        supplemental_count = 0
        for name, raw in self.supplemental_files():
            if name.startswith(prefix):
                target = destination / safe_relative(name)
                target.parent.mkdir(parents=True, exist_ok=True)
                with target.open('xb') as stream:
                    stream.write(raw)
                supplemental_count += 1
        return len(selected) + supplemental_count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--snapshot', type=Path, default=DEFAULT)
    parser.add_argument('--list', action='store_true')
    parser.add_argument('--prefix', default='')
    parser.add_argument('--extract', type=Path)
    args = parser.parse_args()
    snapshot = Snapshot(args.snapshot)
    if args.list:
        for row in snapshot.rows:
            if row['path'].startswith(args.prefix):
                print(row['storage'], row['path'], sep='\t')
    elif args.extract:
        print('Extracted', snapshot.extract(args.extract, args.prefix), 'files.')
    else:
        report = snapshot.verify()
        report['n1024r5'] = snapshot.verify_n1024r5()
        print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
