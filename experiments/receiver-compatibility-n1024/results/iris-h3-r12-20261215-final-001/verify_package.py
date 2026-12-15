#!/usr/bin/env python3.11
"""Verify published IRIS metrics and metadata without Julia or binary states."""
import argparse
from collections import defaultdict
from pathlib import Path
from publication_common import *


def inventory(root):
    return {str(p.relative_to(root)): dict(sha256=hash_file(p), bytes=p.stat().st_size)
            for p in sorted(root.rglob('*')) if p.is_file() and p.name != 'SHA256.json'
            and '__pycache__' not in p.parts}


def write_inventory(root):
    write_json(root/'SHA256.json', inventory(root))


def verify(root):
    expected = json.loads((root/'SHA256.json').read_text())
    actual = inventory(root)
    need(actual == expected, 'Package file inventory/hash/size mismatch')
    need(max(v['bytes'] for v in actual.values()) < 50*1024**2, 'Ordinary Git artifact exceeds 50MiB')
    snapshot = json.loads((root/'snapshot.json').read_text())
    need(snapshot['status'] == 'complete' and snapshot['N'] == 1024 and snapshot['rate'] == '1/2'
         and snapshot['hydrophone'] == 3 and snapshot['completed_cases'] == 9024, 'Package scope/completion')
    rows = csv_rows((root/'frames.csv').read_bytes()); ids = population()
    need([r['case_id'] for r in rows] == ids, 'Full ordered 9024-case coverage')
    published = root/'evidence/published-8272'
    manifest = json.loads((published/'manifest.json').read_text())['files']
    for name, meta in manifest.items():
        if name.startswith(('tail/cases/', 'tail/case_completion/')):
            continue
        need(hash_file(published/name) == meta['sha256'] and (published/name).stat().st_size == meta['bytes'],
             f'Published predecessor file {name}')
    prefix_csv = csv_rows((published/'prefix-results.csv').read_bytes())
    prefix_inventory = {r['case_id']: r for r in json.loads((published/'prefix-audit.json').read_text())['inventory']}
    historical_path = published/'historical-reference.toml'
    need(hash_file(historical_path) == '70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d',
         'Historical input reference changed')
    historical = load(historical_path)['cases']
    pairs = archive_bytes((root/'receipts-and-markers.tar.gz').read_bytes())
    need(set(pairs) == {f'{kind}/{case}.toml' for kind in ('cases', 'case_completion') for case in ids[6000:]},
         'Exactly 3024 raw receipt/marker pairs required')
    processed, groups, by_snr = [], defaultdict(list), defaultdict(list)
    for index, row in enumerate(rows, 1):
        case = row['case_id']; p, c, s, f = axis(case); m = metrics(row)
        need(int(row['population_case_index']) == index and row['pilot_id'] == p
             and int(row['capture']) == c and int(row['snr_db']) == s and int(row['frame']) == f, f'Frame axes {case}')
        prospective = index > 8272
        need(boolean(row['prospective_inputs']) == prospective
             and boolean(row['historical_reference_equivalence_claimed']) != prospective
             and boolean(row['state_rehashed_this_export']) == prospective
             and boolean(row['receipt_metadata_included']) == (index > 6000), f'Frame provenance flags {case}')
        if index <= 6000:
            inv = prefix_inventory[case]
            need(metrics(prefix_csv[index-1]) == m and prefix_csv[index-1]['case_id'] == case, f'Prefix published metrics {case}')
            need(row['state_sha256'] == inv['state_sha256'] and row['receipt_sha256'] == inv['receipt_sha256']
                 and row['completion_marker_sha256'] == inv['marker_sha256'], f'Prefix checkpoint inventory {case}')
            need(row['verification_scope'] == 'published_metrics_and_publisher_checkpoint_audit', f'Prefix verification scope {case}')
            need(all(row[k] == historical[case][k] for k in FIVE), f'Prefix reference-derived hash fields {case}')
        else:
            rb, mb = pairs[f'cases/{case}.toml'], pairs[f'case_completion/{case}.toml']
            rec = toml(rb)
            _, native_metrics = verify_receipt(case, rb, mb, row['run_sha256'], row['source_commit'], rec['reference_identity'])
            need(native_metrics == m and sha(rb) == row['receipt_sha256'] and sha(mb) == row['completion_marker_sha256']
                 and rec['state_sha256'] == row['state_sha256'], f'Receipt metrics/hash binding {case}')
            need(all(rec['input_identity'][k] == row[k] for k in FIVE), f'CSV physical identities {case}')
            if not prospective:
                need(all(rec['input_identity'][k] == historical[case][k] for k in FIVE), f'Historical physical input identity {case}')
                for kind, data in [('cases', rb), ('case_completion', mb)]:
                    meta = manifest[f'tail/{kind}/{case}.toml']
                    need(sha(data) == meta['sha256'] and len(data) == meta['bytes'], f'Published tail raw bytes {case}')
            else:
                need(rec['input_identity']['prospective_new_inputs'] is True
                     and rec['input_identity']['historical_reference_equivalence_claimed'] is False, f'Prospective receipt scope {case}')
        m.update(case_id=case, prospective_inputs=prospective)
        processed.append(m); groups[p, c, s].append(m); by_snr[p, s].append(m)
    need(totals(processed) == snapshot['totals'] and snapshot['totals']['payload_bits'] == 38989696,
         'Complete weighted denominator/totals')
    for filename, grouped, n, count in [('cells.csv', groups, 47, 192), ('ber_vs_snr.csv', by_snr, 188, 48)]:
        table = csv_rows((root/filename).read_bytes()); seen = set()
        need(len(table) == len(grouped) == count, 'Aggregate count')
        for row in table:
            key = ((row['pilot_id'], int(row['capture']), int(row['snr_db'])) if filename == 'cells.csv'
                   else (row['pilot_id'], int(row['snr_db'])))
            need(key in grouped and key not in seen, 'Duplicate/unknown aggregate')
            seen.add(key); group = grouped[key]; t = totals(group)
            need(len(group) == n and boolean(row['complete'])
                 and all(int(row[k]) == v for k, v in t.items()), 'Aggregate complete metrics')
            need(float(row['ber']) == t['payload_errors']/t['payload_bits'], 'BER must use summed error/bit counts')
            need(int(row['prospective_input_cases']) == sum(r['prospective_inputs'] for r in group), 'Aggregate provenance')
    sources = archive_bytes((root/'frozen-source-snapshots.tar.gz').read_bytes())
    omitted = json.loads((root/'retained-local-source-blobs.json').read_text())
    source_maps = json.loads((root/'source-map.json').read_text())
    for name, data in sources.items():
        need(Path(name).name == sha(data), f'Content-addressed source blob {name}')
    for binding in source_maps['local_prospective_8273_9024'].values():
        digest = binding['sha256']
        if digest in omitted:
            need(f'source_snapshot/{digest}' not in sources, 'Retained binary array was uploaded')
        else:
            need(f'source_snapshot/{digest}' in sources, 'Source closure blob missing')
    compatibility = json.loads((root/'scientific-kernel-compatibility.json').read_text())
    need(compatibility['status'] == 'passed' and compatibility['scientific_kernels_equal'] is True
         and compatibility['kernel_count'] >= 11 and compatibility['cross_platform_state_equality_claimed'] is False,
         'Scientific compatibility scope')
    local = {k.replace('\\', '/'): v for k, v in source_maps['local_prospective_8273_9024'].items()}
    for label, comparison in compatibility['comparisons'].items():
        previous = {k.replace('\\', '/'): v for k, v in source_maps[label].items()}
        for key, digest in comparison.items():
            need(previous[key]['sha256'] == local[key]['sha256'] == digest, 'Scientific captured-source hashes differ')
    inputs = archive_bytes((root/'prospective-input-metadata.tar.gz').read_bytes())
    need(set(inputs) == {f'cases/{case}.toml' for case in ids[8272:]}, 'Prospective input metadata scope')
    for case in ids[8272:]:
        rec = toml(pairs[f'cases/{case}.toml'])
        need(sha(inputs[f'cases/{case}.toml']) == rec['input_identity']['canonical_case_metadata_sha256'], 'Prospective input metadata binding')
    return dict(status='passed', files=len(actual), bytes=sum(v['bytes'] for v in actual.values()),
                metrics_cases_verified=9024, raw_receipt_marker_pairs_verified=3024,
                prefix_metrics_publisher_audit_cases=6000, complete_cells=192, complete_snr_aggregates=48,
                prospective_input_cases=752, binary_solver_states_or_waveforms_included=False)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', nargs='?', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--write-inventory', action='store_true')
    args = parser.parse_args()
    if args.write_inventory:
        write_inventory(args.root)
    print(json.dumps(verify(args.root), indent=2, sort_keys=True))
