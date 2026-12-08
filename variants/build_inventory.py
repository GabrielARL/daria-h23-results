#!/usr/bin/env python3
"""Generate a navigable index of original experiment records (Python 3.10+)."""
from collections import Counter
import csv
import io
import json
from pathlib import Path

from archive import Archive


def main():
    archive = Archive()
    index = archive.index
    text = ['# Development archive inventory', '',
            'Each entry below links an existing experiment directory and its original recorded outcomes. '
            'An outcome such as `failed` is preserved exactly. Tests and incomplete runs remain separate from the complete BER populations.', '',
            'The [source index](SOURCE_INDEX.json) records every stored byte sequence, its original name and SHA-256. '
            'Larger text tables use lossless gzip compression. Historical paths describe the original execution environment.', '',
            '## Experiment directories', '',
            '| Existing directory | Files | Recorded outcomes |', '| --- | ---: | --- |']
    for group in index['source_groups']:
        source = group['source']
        outcomes = Counter(r.get('status', str(r.get('passed', 'recorded'))) for r in index['completion_records']
                           if r['source'].startswith(source + '/') and '/cases/' not in r['source'])
        desc = ', '.join(f'`{k}` ({v})' for k,v in sorted(outcomes.items())) or 'Source/configuration records'
        text.append(f"| [{source.split('/')[-1]}](archive/{source}/) | {len(group['files'])} | {desc} |")
    text += ['', '## Source recovery boundaries', '',
             'Receipt-pinned sources are verified by their recorded hashes. The older revisions below were not recovered; '
             'their current versions and the original receipts are both retained. These gaps concern development diagnostics '
             'and experiment-card revisions; the code pinned by the complete H1–H3 populations is present.', '',
             '| Receipt | Unrecovered historical file | Expected SHA-256 |', '| --- | --- | --- |']
    for ref in index['receipt_source_checks']:
        if ref['status'] == 'unresolved':
            receipt = index['source_artifacts'][ref['receipt']]['stored']
            text.append(f"| [record]({receipt}) | `{ref['source']}` | `{ref['sha256']}` |")
    text += ['', '## Included and excluded material', '',
             'Included: source variants, numerical tests, configurations, launch/aggregation code, '
             'frame tables, diagnostic results, completion records, original failed outcomes and interrupted-run records. '
             'The paper and later published H2/H3 campaigns are indexed separately in the repository README.', '',
             'Excluded: raw recordings, binary receiver state, per-case traces, large campaign case directories, '
             'process logs, quarantined attempts, duplicate baseline packet exports, runtime binaries, package depots and Git metadata. '
             'Historical receipts can refer to these excluded artifacts. Archive verification checks the exported files; '
             'it does not rerun every historical case or certify excluded binaries.', '']
    (archive.root/'INVENTORY.md').write_text('\n'.join(text))
    fields = ['source','attempt_id','status','stage','profile','candidate_source','candidate_source_sha256']
    stream = io.StringIO(newline='')
    writer = csv.DictWriter(stream,fields,extrasaction='ignore',lineterminator='\n')
    writer.writeheader()
    writer.writerows(r for r in index['completion_records'] if '/cases/' not in r['source'])
    (archive.root/'completion_index.csv').write_text(stream.getvalue())
    stream = io.StringIO(newline='')
    writer = csv.DictWriter(stream,['original_path','stored_path','sha256','bytes','module'],lineterminator='\n')
    writer.writeheader()
    import re
    for key,entry in sorted(index['source_artifacts'].items()):
        if key.endswith('.jl'):
            match = re.search(r'^module\s+(\w+)',archive.read(key).decode(),re.M)
            writer.writerow(dict(original_path=key,stored_path=entry['stored'],sha256=entry['sha256'],
                                 bytes=entry['bytes'],module=match.group(1) if match else ''))
    (archive.root/'code_index.csv').write_text(stream.getvalue())
    print('Indexed',len(index['source_groups']),'directories and',len(index['source_artifacts']),'files.')


if __name__ == '__main__':
    main()
