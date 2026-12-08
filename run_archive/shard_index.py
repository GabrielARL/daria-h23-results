#!/usr/bin/env python3
"""Split the generated path index into bounded-size files for publication."""
import csv
import gzip
import json
from pathlib import Path
import tempfile
from archive import ROOT
from build import gz_writer

def main():
    summary=json.loads((ROOT/'SUMMARY.json').read_text())
    if 'file_indexes' in summary: raise SystemExit('Index already partitioned.')
    names=[]; stream=None; raw=None; count=0
    original=ROOT/'data/files.csv.gz'
    with gzip.open(original,'rt',newline='') as f:
        reader=csv.DictReader(f)
        for row in reader:
            if count%200000==0:
                if stream: stream.close(); raw.close()
                name=f'data/files-{len(names):04d}.csv.gz'; names.append(name)
                stream,raw,writer=gz_writer(ROOT/name,reader.fieldnames)
            writer.writerow(row); count+=1
    if stream: stream.close(); raw.close()
    if count!=summary['archived_paths']: raise ValueError('Index row count changed.')
    backup=Path(tempfile.mkdtemp(prefix='daria-unsharded-'))/'files.csv.gz'
    original.rename(backup)
    summary['file_indexes']=names
    (ROOT/'SUMMARY.json').write_text(json.dumps(summary,indent=2)+'\n')
    print('Partitioned',count,'paths into',len(names),'indexes; original retained at',backup)

if __name__=='__main__': main()
