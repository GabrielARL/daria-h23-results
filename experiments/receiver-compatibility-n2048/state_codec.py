"""Lossless XZ encoding of Julia serialization bytes using offline Python stdlib."""
import argparse
import lzma
from pathlib import Path
import shutil
import sys

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['encode','decode'])
    parser.add_argument('source',type=Path)
    parser.add_argument('destination',type=Path,nargs='?')
    args=parser.parse_args()
    if args.action=='encode':
        if args.destination is None:parser.error('Encoding requires a destination')
        with args.source.open('rb') as source,args.destination.open('xb') as target:
            with lzma.LZMAFile(target,'w',preset=3) as encoded:
                shutil.copyfileobj(source,encoded,1024**2)
    else:
        with lzma.open(args.source,'rb') as source:
            shutil.copyfileobj(source,sys.stdout.buffer,1024**2)

if __name__=='__main__':main()
