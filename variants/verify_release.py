#!/usr/bin/env python3
"""Seal or verify the variant/plot release, including its complete file set."""
import argparse
import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if os.name == 'nt':
    # Some sealed historical filenames exceed the Win32 MAX_PATH limit.
    ROOT = Path('\\\\?\\' + str(ROOT))
SEAL = ROOT/'variants/RELEASE_SHA256SUMS'


def files():
    return sorted([ROOT/'README.md'] + [p for folder in ('variants','plots')
                  for p in (ROOT/folder).rglob('*') if p.is_file() and p != SEAL
                  and '__pycache__' not in p.parts],
                  key=lambda p: p.relative_to(ROOT).as_posix())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--seal',action='store_true',help='regenerate the release hash list after intentional edits')
    args = parser.parse_args()
    actual = {p.relative_to(ROOT).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in files()}
    if args.seal:
        SEAL.write_text(''.join(f'{value}  {key}\n' for key,value in actual.items()),
                        encoding='utf-8', newline='\n')
        print('Sealed',len(actual),'release files.')
    else:
        expected = {line.split('  ',1)[1]:line.split('  ',1)[0] for line in SEAL.read_text().splitlines()}
        if actual != expected:
            changed = sorted(k for k in actual.keys() | expected.keys() if actual.get(k) != expected.get(k))
            raise ValueError('Release changed: '+', '.join(changed[:12]))
        print('Verified',len(actual),'release files and exact file inventory.')


if __name__ == '__main__':
    main()
