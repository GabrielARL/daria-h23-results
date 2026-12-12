"""Register a separate 716-case continuation; never edit the failed attempt."""
import csv
import hashlib
import json
from pathlib import Path
import tomllib

ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT / 'outputs/daria-s2log-h3-campaign-20261211-001'
OUT = ROOT / 'outputs/daria-s2log-h3-reference-repair-20261212-001'
REPO = ROOT / 'work/daria-h23-results'
OLD = ROOT / 'outputs/daria-s2log-h3-scaffold-20261211-001/package/app/scaffolds/h3/frozen/evidence/reference_index.csv'
FRESH = ROOT / 'work/h3-red4-p05-reference-repair.csv'
EARLIER = ROOT / 'work/h3-red4-frame21-reference-recheck.csv'

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def read_csv(path):
    with path.open(newline='') as file:
        reader = csv.DictReader(file)
        rows = list(reader)
        assert len(rows) == len({row['case_id'] for row in rows})
        return reader.fieldnames, rows

def prepare():
    assert not (OUT / 'registration.toml').exists(), 'Repair is already registered; do not overwrite it.'
    run = tomllib.loads((BASE / 'run.toml').read_text())
    ids = run['case_ids']
    assert len(ids) == 9024 and run['hydrophone'] == 3
    completed = {path.stem for path in (BASE / 'case_completion').glob('*.toml')}
    assert completed == set(ids[:5284])
    assert (BASE / 'failure.toml').is_file()
    header, old = read_csv(OLD)
    _, fresh = read_csv(FRESH)
    _, earlier = read_csv(EARLIER)
    assert len(old) == 9024 and len(fresh) == 752 and len(earlier) == 16
    fresh_map = {row['case_id']: row for row in fresh}
    assert set(fresh_map) == {f'p05-snr{snr:02d}-red4-h3-f{frame:02d}' for snr in range(0,31,2) for frame in range(1,48)}
    assert all(row == fresh_map[row['case_id']] for row in earlier), 'Fresh reconstructions disagree.'
    expected_changes = {f'p05-snr{snr:02d}-red4-h3-f21' for snr in range(0,31,2)}
    changes = []
    repaired = []
    for row in old:
        replacement = fresh_map.get(row['case_id'], row)
        differences = {key: {'original': row[key], 'corrected': replacement[key]}
                       for key in header if row[key] != replacement[key]}
        if differences:
            assert row['case_id'] not in completed, 'A completed input identity would change.'
            assert set(differences) <= {'replayed_sha256','noise_sha256','received_sha256','corrected_sha256'}
            changes.append({'case_id': row['case_id'], 'differences': differences})
        repaired.append(replacement)
    assert {change['case_id'] for change in changes} == expected_changes
    OUT.mkdir(parents=True, exist_ok=True)
    corrected = OUT / 'reference_index.corrected.csv'
    with corrected.open('w', newline='') as file:
        writer = csv.DictWriter(file, fieldnames=header)
        writer.writeheader()
        writer.writerows(repaired)
    audit = dict(classification='Explicit repair of locally derived reference; decoder and source commit unchanged.',
        original_reference_sha256=digest(OLD), corrected_reference_sha256=digest(corrected),
        full_fragment_reconstruction_sha256=digest(FRESH), independent_frame_reconstruction_sha256=digest(EARLIER),
        regenerated_rows=752, changed_rows=len(changes), unchanged_completed_cases=5284,
        limitation='No external CORAL/DARIA cross-authentication. Cause of original generation discrepancy not established.',
        changes=changes)
    audit_path = OUT / 'reference_repair.json'
    audit_path.write_text(json.dumps(audit, indent=2) + '\n')
    receipt_hashes = {}
    for case in ids[:5284]:
        receipt = BASE / 'cases' / (case + '.toml')
        marker = tomllib.loads((BASE / 'case_completion' / (case + '.toml')).read_text())
        assert digest(receipt) == marker['receipt_sha256']
        receipt_hashes[case] = digest(receipt)
    base_index = OUT / 'base_receipts.toml'
    base_index.write_text('[receipts]\n' + ''.join(f'{json.dumps(key)} = {json.dumps(value)}\n' for key, value in sorted(receipt_hashes.items())))
    data = dict(attempt_id='DARIA-S2LOG-H3-REFERENCE-REPAIR-20261212-001',
        base_output=str(BASE), source_repo=str(REPO), output=str(OUT), source_commit=run['source_commit'],
        base_completed_cases=5284, new_cases=716, target_completed_cases=6000, total_cases=9024,
        base_run_sha256=digest(BASE / 'run.toml'), base_failure_sha256=digest(BASE / 'failure.toml'),
        base_receipts_path=str(base_index), base_receipts_sha256=digest(base_index),
        original_reference_path=str(OLD), original_reference_sha256=digest(OLD),
        corrected_reference_path=str(corrected), corrected_reference_sha256=digest(corrected),
        reference_audit_path=str(audit_path), reference_audit_sha256=digest(audit_path),
        full_fragment_path=str(FRESH), full_fragment_sha256=digest(FRESH),
        earlier_fragment_path=str(EARLIER), earlier_fragment_sha256=digest(EARLIER),
        runner_path=str(ROOT / 'work/h3_reference_continuation.jl'),
        runner_sha256=digest(ROOT / 'work/h3_reference_continuation.jl'),
        prepare_script_path=str(Path(__file__).resolve()), prepare_script_sha256=digest(Path(__file__).resolve()),
        case_ids=ids[5284:6000], changed_case_ids=sorted(expected_changes))
    assert len(data['case_ids']) == 716 and not completed.intersection(data['case_ids'])
    temporary = OUT / 'registration.toml.tmp'
    temporary.write_text(''.join(f'{key} = {json.dumps(value)}\n' for key, value in data.items()))
    temporary.replace(OUT / 'registration.toml')
    print(json.dumps({'registered': str(OUT), 'base_cases': 5284, 'new_cases': 716, 'changed_reference_rows': 16}), flush=True)

if __name__ == '__main__':
    prepare()
