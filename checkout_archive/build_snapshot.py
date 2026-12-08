#!/usr/bin/env python3
"""Assemble the approved checkout scope without changing source files or running receivers."""
import argparse
import collections
import csv
import gzip
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import zipfile

from snapshot import ROOT, safe_relative, stored_path

TEXT = {'.jl', '.py', '.sh', '.ps1', '.json', '.jsonl', '.toml', '.csv', '.tsv', '.md',
        '.txt', '.c', '.h', '.cpp', '.hpp', '.html', '.svg', '.yaml', '.yml', '.ini',
        '.cfg', '.log', '.dat', '.sha256', '.out', '.ids', '.m', '.js', '.cmake',
        '.stdout', '.stderr'}
NAMES = {'README', 'LICENSE', 'COPYRIGHT', 'NOTICE', 'Makefile', 'SHA256SUMS',
         'SOURCE_SHA256SUMS', 'ENVIRONMENT_SHA256SUMS', '.gitattributes', '.gitignore',
         '.gitmodules', '.gitkeep', 'LGPL'}
PRUNE = {'.git', '__pycache__', 'node_modules', '.julia', 'depot', 'cache'}
SECRET = re.compile(rb'(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|-----BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY-----)')


def policy(name):
    p = safe_relative(name)
    if any(part in PRUNE for part in p.parts):
        return 'Cache or private Git metadata'
    if p.name.startswith('.env') or p.name in ('credentials', 'id_rsa', 'id_ed25519'):
        return 'Private configuration'
    if 'paper' in p.parts:
        rest = p.parts[p.parts.index('paper') + 1:]
        if not any(part in ('data', 'figures') for part in rest):
            if str(p) not in ('paper/n1024r5/N1024R5.pdf', 'paper/n1024r5/N1024R5.json'):
                return 'Manuscript, reference paper, tutorial, or unrelated report'
    if p.suffix == '.zip':
        return 'Container expanded through the same filters; original bytes excluded'
    if p.suffix in TEXT or p.name in NAMES:
        return ''
    if p.suffix.lower() in ('.png', '.jpg', '.jpeg', '.pdf'):
        if any(part in ('results', 'verification', 'figures', 'data', 'analysis', 'n1024r5') for part in p.parts):
            return ''
    if str(p).endswith(tuple('JunaCore/tools/ldpc/' + n for n in ('make-gen', 'make-ldpc', 'print-pchk', 'src/randfile'))):
        return ''
    return 'Raw input, runtime or state binary, or auxiliary file outside the export scope'


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def git(source, *args):
    return subprocess.check_output(['git', '-C', str(source), *args], text=True).strip()


def source_files(source, plain=False):
    """Inventory a clean Git checkout (including pinned submodules), or a plain folder."""
    source = Path(source).resolve()
    if plain:
        if (source / '.git').exists():
            raise ValueError('Plain-directory mode cannot bypass a Git checkout audit')
        paths = []
        for here, dirs, files in os.walk(source):
            dirs[:] = sorted(d for d in dirs if d not in PRUNE)
            if any((Path(here) / d).is_symlink() for d in dirs):
                raise ValueError('Directory symlink requires review')
            paths.extend(str((Path(here) / f).relative_to(source)) for f in sorted(files))
        return sorted(paths), dict(source_kind='directory', source_commit=None,
                                  source_repository=None, source_clean=None, submodules=[])
    if git(source, 'status', '--porcelain=v1'):
        raise ValueError('Source checkout must be clean')
    paths, submodules = [], []
    for entry in git(source, 'ls-files', '--stage', '-z').split('\0'):
        if not entry:
            continue
        info, name = entry.split('\t', 1)
        mode, revision, stage = info.split()
        safe_relative(name)
        if stage != '0':
            raise ValueError('Unmerged input: ' + name)
        if mode == '160000':
            nested = source / name
            if nested.is_symlink() or not nested.is_dir() or git(nested, 'rev-parse', 'HEAD') != revision:
                raise ValueError('Submodule pin mismatch: ' + name)
            children, metadata = source_files(nested)
            paths.extend(name + '/' + child for child in children)
            submodules.append(dict(path=name, **metadata))
        else:
            paths.append(name)
    return sorted(paths), dict(source_kind='git', source_commit=git(source, 'rev-parse', 'HEAD'),
                              source_repository=git(source, 'remote', 'get-url', 'origin'),
                              source_clean=True, submodules=submodules)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--plain-directory', action='store_true', help='Explicitly inventory a folder without Git metadata')
    args = parser.parse_args()
    source, output = args.source.resolve(), args.output.resolve()
    if output.exists():
        raise SystemExit('Choose a new output directory.')
    files, source_metadata = source_files(source, args.plain_directory)
    with gzip.open(ROOT.parent / 'run_archive/data/objects.csv.gz', 'rt', newline='') as stream:
        existing = {row['sha256']: int(row['bytes']) for row in csv.DictReader(stream)}
    output.mkdir(parents=True)
    rows, seen = [], set()
    def add(name, raw, reason=''):
        name = str(safe_relative(name))
        if name in seen:
            raise ValueError('Duplicate input path: ' + name)
        seen.add(name)
        digest = sha(raw)
        reason = reason or policy(name)
        storage = 'excluded' if reason else 'run_archive' if digest in existing else 'added'
        if storage != 'excluded' and SECRET.search(raw):
            raise ValueError('Credential-like material in ' + name)
        if storage != 'excluded' and PurePosixPath(name).suffix in TEXT and b'\0' in raw[:8192]:
            reason, storage = 'Binary content under a text extension', 'excluded'
        if storage == 'run_archive' and existing[digest] != len(raw):
            raise ValueError('Existing archive byte count mismatch')
        if storage == 'added':
            if len(raw) >= 95 * 1024 ** 2:
                raise ValueError('Added file too large for direct Git storage: ' + name)
            target = output / 'added' / stored_path(name)
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open('xb') as stream:
                stream.write(raw)
        rows.append(dict(path=name, sha256=digest, bytes=len(raw), storage=storage, reason=reason))
    for number, name in enumerate(files, 1):
        p = source / safe_relative(name)
        if p.is_symlink():
            raise ValueError('Source symlink requires review: ' + name)
        before = p.stat()
        raw = p.read_bytes()
        after = p.stat()
        if (before.st_size, before.st_mtime_ns) != (after.st_size, after.st_mtime_ns):
            raise ValueError('Source changed during collection: ' + name)
        add(name, raw)
        if p.suffix == '.zip':
            with zipfile.ZipFile(p) as archive:
                for member in archive.infolist():
                    if member.is_dir():
                        continue
                    rel = str(safe_relative(member.filename))
                    reason = 'Archive symlink' if stat.S_ISLNK(member.external_attr >> 16) else ''
                    add(name + '.contents/' + rel, archive.read(member), reason)
        if number % 200 == 0:
            print('Scanned', number, 'tracked paths;', len(rows), 'inventory entries', flush=True)
    if source_files(source, args.plain_directory) != (files, source_metadata):
        raise ValueError('Source checkout changed during collection')
    if args.plain_directory:
        for row in rows:
            if '.contents/' not in row['path'] and sha((source / row['path']).read_bytes()) != row['sha256']:
                raise ValueError('Plain-directory file changed during collection: ' + row['path'])
    rows.sort(key=lambda row: row['path'])
    with (output / 'FILES.csv').open('w', newline='') as stream:
        writer = csv.DictWriter(stream, fieldnames=['path', 'sha256', 'bytes', 'storage', 'reason'])
        writer.writeheader()
        writer.writerows(rows)
    counts = collections.Counter(row['storage'] for row in rows)
    summary = dict(source_directory=str(source), **source_metadata, source_files=len(files),
                   base_archive_commit=git(ROOT.parent, 'rev-parse', 'HEAD'),
                   included_files=counts['run_archive'] + counts['added'], excluded_files=counts['excluded'],
                   reused_files=counts['run_archive'], added_files=counts['added'],
                   added_bytes=sum(row['bytes'] for row in rows if row['storage'] == 'added'),
                   inventory_sha256=sha((output / 'FILES.csv').read_bytes()),
                   scope='Receiver implementation, tests, configurations, original experiment results, receipts and saved figures. Filtered ZIP members retain .contents paths. Manuscripts, raw recordings, caches and state binaries are excluded.',
                   publication_status='PUB-03: owner approved public export of eligible implementation and results on 2026-12-08; original notices and exclusions retained.')
    (output / 'SOURCE.json').write_text(json.dumps(summary, indent=2, sort_keys=True) + '\n')
    print(json.dumps(summary, indent=2, sort_keys=True), flush=True)


if __name__ == '__main__':
    main()
