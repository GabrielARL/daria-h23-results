"""Read and authenticate the immutable DARIA v4 source bundle."""
import gzip
import hashlib
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent


def digest(data):
    return hashlib.sha256(data).hexdigest()


def inside(root, relative):
    relative = Path(relative)
    if relative.is_absolute() or '..' in relative.parts:
        raise ValueError(f'Unsafe relative path: {relative}')
    path = root / relative
    if path.is_symlink() or not path.resolve().is_relative_to(root.resolve()):
        raise ValueError(f'Path escapes bundle: {relative}')
    return path


class Bundle:
    def __init__(self, root=HERE):
        self.root = Path(root).resolve()
        self.index = json.loads((self.root / 'SOURCE_INDEX.json').read_text())
        if self.index['missing_source_files']:
            raise ValueError('Source bundle contains unresolved missing files')

    def read(self, relative, expected=None):
        entry = self.index['source_artifacts'][relative]
        data = inside(self.root, entry['stored']).read_bytes()
        if entry['encoding'] == 'gzip':
            data = gzip.decompress(data)
        elif entry['encoding'] != 'identity':
            raise ValueError(f'Unknown encoding: {relative}')
        if len(data) != entry['bytes'] or digest(data) != entry['sha256']:
            raise ValueError(f'Archive content mismatch: {relative}')
        if expected is not None and digest(data) != expected:
            raise ValueError(f'Paper source digest mismatch: {relative}')
        return data

    def verify(self):
        seen = set()
        for line in (self.root / 'SHA256SUMS').read_text().splitlines():
            expected, name = line.split('  ', 1)
            if name in seen:
                raise ValueError(f'Duplicate checksum entry: {name}')
            seen.add(name)
            if digest(inside(self.root, name).read_bytes()) != expected:
                raise ValueError(f'Release checksum mismatch: {name}')
        actual = {str(p.relative_to(self.root)) for p in self.root.rglob('*')
                  if p.is_file() and '__pycache__' not in p.parts
                  and p != self.root / 'SHA256SUMS'}
        if actual != seen:
            raise ValueError(f'Unlisted or missing release files: {actual ^ seen}')
        for name in self.index['source_artifacts']:
            self.read(name)
        pinned = json.loads((self.root / 'reference/data/provenance.json').read_text())['source_hashes']
        if set(pinned) != set(self.index['groups']['paper_sources']) or len(pinned) != 79:
            raise ValueError('Paper source population mismatch')
        for name, expected in pinned.items():
            self.read(name, expected)
        prefix = 'JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002/timing-48/'
        frozen = {name[len(prefix):]: entry['sha256']
                  for name, entry in self.index['source_artifacts'].items()
                  if name.startswith((prefix + 'source/', prefix + 'runtime/JadeJcade/'))}
        joined = ''.join(f'{value}  {name}\n' for name, value in sorted(frozen.items())).encode()
        if len(frozen) != 167 or digest(joined) != self.index['daria_frozen_transitive_sha256']:
            raise ValueError('Frozen DARIA transitive source identity mismatch')
        return len(seen), len(self.index['source_artifacts'])
