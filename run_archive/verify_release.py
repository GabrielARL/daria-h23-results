#!/usr/bin/env python3
"""Seal or verify this static export, including the exact published file set."""
import argparse
import hashlib
from pathlib import Path

ROOT=Path(__file__).resolve().parent
SEAL=ROOT/'RELEASE_SHA256SUMS'

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--seal',action='store_true')
    args=parser.parse_args()
    actual={str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(ROOT.rglob('*')) if p.is_file() and p!=SEAL
            and '__pycache__' not in p.parts}
    if args.seal:
        SEAL.write_text(''.join(f'{h}  {name}\n' for name,h in actual.items()))
        print('Sealed',len(actual),'files.')
    else:
        expected={line.split('  ',1)[1]:line.split('  ',1)[0]
                  for line in SEAL.read_text().splitlines()}
        if actual!=expected:
            changed=sorted(k for k in actual.keys()|expected.keys() if actual.get(k)!=expected.get(k))
            raise ValueError('Release changed: '+', '.join(changed[:10]))
        print('Verified',len(actual),'files and exact inventory.')

if __name__=='__main__': main()
