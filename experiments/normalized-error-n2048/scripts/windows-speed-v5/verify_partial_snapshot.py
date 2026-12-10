"""Verify exported text evidence; original binary artifacts remain on the host."""
import csv
import sys
import hashlib
import gzip
import json
from pathlib import Path
import tomllib

root = Path(sys.argv[1]).resolve()
manifest = json.loads((root / 'completion.json').read_text(encoding='utf-8'))['artifact_sha256']
assert {p.relative_to(root).as_posix() for p in root.rglob('*') if p.is_file()} == set(manifest) | {'completion.json', 'publication.json', 'SHA256SUMS.txt'}
for name, expected in manifest.items():
    assert hashlib.sha256((root / name).read_bytes()).hexdigest() == expected, name
summary = json.loads((root / 'snapshot.json').read_text(encoding='utf-8'))
rows = list(csv.DictReader((root / 'frames.csv').open(newline='', encoding='utf-8')))
indexed = {r['case_id']: r for r in rows}
assert len(indexed) == len(rows) == summary['completed_cases']
seen = set()
evidence = root / summary.get('case_records_file', 'case-records.jsonl')
evidence_text = gzip.decompress(evidence.read_bytes()).decode('utf-8') if evidence.suffix == '.gz' else evidence.read_text(encoding='utf-8')
for line in evidence_text.splitlines():
    entry = json.loads(line)
    assert entry['case_id'] not in seen
    seen.add(entry['case_id'])
    texts = entry['records']
    completed = tomllib.loads(texts['completion.toml'])
    assert completed['atomic_complete'] is True
    for name in ('input.toml', 'result.toml'):
        assert hashlib.sha256(texts[name].encode('utf-8')).hexdigest() == completed['artifact_sha256'][name]
    inputs = tomllib.loads(texts['input.toml'])
    result = tomllib.loads(texts['result.toml'])
    assert inputs['candidate_source_sha256'] == summary['candidate_sha256']
    assert inputs['case_id'] == result['case_id'] == entry['case_id']
    assert result['ber_eligible'] is True
    row = indexed[entry['case_id']]
    assert int(row['payload_errors']) == result['payload_errors']
    assert int(row['payload_bits']) == inputs['payload_bits'] == result['decoded_bits']
    assert row['decoder_bits_sha256'] == result['decoder_bits_sha256']
    assert row['payload_output_sha256'] == result['payload_output_sha256']
assert seen == set(indexed)
coverage = list(csv.DictReader((root / 'coverage.csv').open(newline='', encoding='utf-8')))
assert len(coverage) == 192
assert sum(int(c['completed_frames']) for c in coverage) == len(rows)
for cell in coverage:
    selected = [r for r in rows if all(r[k] == cell[k] for k in ('hydrophone', 'configuration', 'capture', 'snr_db'))]
    assert int(cell['completed_frames']) == len(selected)
    assert int(cell['observed_payload_errors']) == sum(int(r['payload_errors']) for r in selected)
    assert int(cell['observed_payload_bits']) == sum(int(r['payload_bits']) for r in selected)
print(f'PASS: {len(rows)} cases, {len(coverage)} coverage cells, {len(manifest)} file hashes; partial snapshot.')
