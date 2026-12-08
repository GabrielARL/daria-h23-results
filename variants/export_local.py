#!/usr/bin/env python3
"""Snapshot existing DARIA development records; never launch an experiment.

The source root is supplied explicitly. Output must be a new directory.
Raw recordings, binary state, per-case traces and process logs are excluded.
"""
import argparse
from collections import Counter
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10
    import tomli as tomllib


SUFFIXES = {'.jl', '.py', '.toml', '.json', '.jsonl', '.csv', '.tsv', '.md',
            '.txt', '.sh', '.service', '.path', '.c', '.h'}
SKIP_DIRS = {'.git', '__pycache__', 'traces', 'logs', 'quarantine', 'chunks',
             'data', 'runtime', 'depot', 'visualizations', 'current-summary',
             'baseline_packets'}
SOURCE_EXTENSIONS = {'.jl', '.py', '.toml', '.md', '.sh', '.c', '.h'}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-root', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    root = args.source_root.resolve()
    dest = args.output.resolve()
    dest.mkdir(parents=True, exist_ok=False)
    runs = root / 'JadeJcade-runs'
    roots = sorted(p for p in runs.iterdir() if p.is_dir() and (
        p.name.startswith(('daria-', 'r3-ls-')) or
        p.name.startswith('r3-pilot-temporal-') or
        p.name == 'r3-cajode-paper-fill-001'))
    roots += [root / 'JadeJcade/work/daria-minimal-search-20261201']
    speed = root / 'CAJODE-worktrees/daria-speed-01-20261129'
    roots += [speed / name for name in ('src', 'test', 'experiments')]
    entries, skipped, records, groups = {}, Counter(), [], []

    def store(path, expected=None, role='snapshot'):
        if not path.is_file() or path.is_symlink():
            return None
        key = str(path.relative_to(root))
        raw = path.read_bytes()
        sha = digest(raw)
        if expected and sha != expected:
            return None
        if key in entries:
            return key
        if b'\x00' in raw:
            skipped['binary-content'] += 1
            return None
        compressed = len(raw) > 150000 and path.suffix in {'.csv', '.json', '.jsonl', '.toml', '.txt'}
        stored = 'archive/' + key + ('.gz' if compressed else '')
        target = dest / stored
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(gzip.compress(raw, mtime=0) if compressed else raw)
        entries[key] = dict(stored=stored, sha256=sha, bytes=len(raw),
                            encoding='gzip' if compressed else 'identity', role=role)
        if path.suffix in {'.json', '.toml'} and len(raw) < 2000000:
            try:
                data = json.loads(raw) if path.suffix == '.json' else tomllib.loads(raw.decode())
            except (ValueError, UnicodeDecodeError):
                return key
            if isinstance(data, dict):
                records.append((key, data))
        return key

    for source in roots:
        group = dict(source=str(source.relative_to(root)), files=[])
        if not source.exists():
            group['missing'] = True
            groups.append(group)
            continue
        for here, dirs, files in os.walk(source):
            rel = Path(here).relative_to(source)
            dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and
                             not d.startswith('.') and not d.startswith('quarantine'))
            # Large campaigns have native aggregate tables. Small diagnostic
            # cases retain their text results and completion records.
            if any('campaign' in part for part in rel.parts):
                dirs[:] = [d for d in dirs if d != 'cases']
            for name in sorted(files):
                path = Path(here) / name
                if name.startswith('.') or name.endswith('.lock'):
                    skipped['private-or-lock'] += 1
                    continue
                if path.suffix not in SUFFIXES and not name.startswith(('SHA256SUMS', 'LICENSE', 'COPYING')):
                    skipped['non-text-extension'] += 1
                    continue
                key = store(path)
                if key:
                    group['files'].append(key)
        groups.append(group)

    # Recover source/configuration files explicitly identified by receipts.
    # Byte mismatches remain visible instead of substituting current code.
    refs = []
    inspected = set()
    index = 0
    while index < len(records):
        record, data = records[index]
        index += 1

        def visit(obj):
            if isinstance(obj, list):
                for item in obj:
                    visit(item)
            elif isinstance(obj, dict):
                for key, value in obj.items():
                    if isinstance(value, str) and value.startswith(str(root) + '/'):
                        path = Path(value)
                        if path.suffix not in SOURCE_EXTENSIONS:
                            continue
                        hashes = [obj.get(key + '_sha256')]
                        for ending in ('_path', '_source'):
                            if key.endswith(ending):
                                hashes.append(obj.get(key[:-len(ending)] + '_sha256'))
                        if key in ('path', 'source', 'candidate'):
                            hashes.append(obj.get('sha256'))
                        sha = next((s for s in hashes if isinstance(s, str) and re.fullmatch('[a-f0-9]{64}', s)), None)
                        if sha and (value, sha) not in inspected:
                            inspected.add((value, sha))
                            found = store(path, sha, 'receipt-pinned-source')
                            refs.append(dict(receipt=record, source=str(path.relative_to(root)),
                                             sha256=sha, status='verified' if found else 'unresolved'))
                    elif isinstance(value, (dict, list)):
                        visit(value)
        visit(data)

    # Resolve changed historical source bytes against other retained snapshots.
    by_hash = {}
    for key, entry in entries.items():
        by_hash.setdefault(entry['sha256'], key)
    for ref in refs:
        if ref['status'] == 'unresolved' and ref['sha256'] in by_hash:
            ref['status'] = 'verified-alternate-snapshot'
            ref['alternate'] = by_hash[ref['sha256']]

    statuses = []
    for key, data in records:
        if Path(key).name.startswith(('completion', 'anchor-score', 'screen-score', 'full-score')):
            statuses.append(dict(source=key, **{k: data[k] for k in (
                'attempt_id', 'status', 'stage', 'profile', 'gate_passed', 'passed',
                'candidate_total_errors', 'total_payload_errors', 'candidate_source',
                'candidate_source_sha256', 'candidate_config', 'finished_utc') if k in data}))
    manifest = dict(schema_version=1, source_root=str(root),
                    scope='DARIA development variants and recorded results; no new execution',
                    exclusions=['raw recordings', 'binary receiver state', 'per-case traces',
                                'large campaign case directories', 'process logs', 'quarantine',
                                'Git metadata', 'runtime binaries', 'package depots',
                                'duplicate baseline packet exports'],
                    source_artifacts=entries, source_groups=groups,
                    receipt_source_checks=refs, completion_records=statuses,
                    excluded_file_counts=dict(skipped))
    (dest / 'SOURCE_INDEX.json').write_text(json.dumps(manifest, indent=2, sort_keys=True) + '\n')
    print(json.dumps(dict(files=len(entries), original_bytes=sum(e['bytes'] for e in entries.values()),
                         receipt_sources=Counter(r['status'] for r in refs),
                         records=len(statuses)), indent=2))


if __name__ == '__main__':
    main()
