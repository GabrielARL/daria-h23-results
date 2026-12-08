"""Authenticated access to the development archive, without workstation paths."""
import gzip
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent


class Archive:
    def __init__(self, root=ROOT):
        self.root = Path(root).resolve()
        self.index = json.loads((self.root / 'SOURCE_INDEX.json').read_text())
        self.entries = self.index['source_artifacts']

    def read(self, key, expected=None):
        entry = self.entries[key]
        path = (self.root / entry['stored']).resolve()
        if not path.is_relative_to(self.root / 'archive'):
            raise ValueError('Archive path escapes package')
        raw = path.read_bytes()
        if entry['encoding'] == 'gzip':
            raw = gzip.decompress(raw)
        sha = hashlib.sha256(raw).hexdigest()
        if sha != entry['sha256'] or len(raw) != entry['bytes'] or (expected and sha != expected):
            raise ValueError('Archive digest mismatch: ' + key)
        return raw

    def verify(self):
        for key in self.entries:
            self.read(key)
        for ref in self.index['receipt_source_checks']:
            if ref['status'].startswith('verified'):
                self.read(ref.get('alternate', ref['source']), ref['sha256'])
        return len(self.entries)


if __name__ == '__main__':
    print(f'Authenticated {Archive().verify()} archived files.')
