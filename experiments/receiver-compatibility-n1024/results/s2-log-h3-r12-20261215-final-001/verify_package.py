#!/usr/bin/env python3.11
"""Verify the portable H3 result package without Julia, input arrays or states."""
import argparse
import csv
import hashlib
import json
import tarfile
import tomllib
from collections import defaultdict
from pathlib import Path, PurePosixPath


def require(value, message):
    if not value:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def files(root):
    return sorted(p for p in root.rglob('*') if p.is_file() and p.name != 'SHA256.json'
                  and '__pycache__' not in p.parts)


def inventory(root):
    return {str(p.relative_to(root)): {'sha256': sha(p.read_bytes()), 'bytes': p.stat().st_size}
            for p in files(root)}


def write_inventory(root):
    (root/'SHA256.json').write_text(json.dumps(inventory(root), indent=2, sort_keys=True) + '\n')


def read_csv(path):
    with path.open(newline='') as f:
        return list(csv.DictReader(f))


def read_tar(path):
    result = {}
    with tarfile.open(path, 'r:gz') as archive:
        for member in archive:
            require(member.isfile() and member.name not in result, f'archive duplicate/non-file: {member.name}')
            require(not PurePosixPath(member.name).is_absolute() and '..' not in PurePosixPath(member.name).parts,
                    f'unsafe archive path: {member.name}')
            result[member.name] = archive.extractfile(member).read()
    return result


def verify(root):
    recorded = json.loads((root/'SHA256.json').read_text())
    actual = inventory(root)
    require(actual == recorded, 'package file inventory/hash/size mismatch')
    require(max(m['bytes'] for m in actual.values()) < 50 * 1024 * 1024, 'oversized ordinary Git file')
    snapshot = json.loads((root/'snapshot.json').read_text())
    validation = json.loads((root/'validation.json').read_text())
    require(snapshot['N'] == 1024 and snapshot['rate'] == '1/2' and snapshot['hydrophone'] == 3, 'package scope')
    require(snapshot['status'] == 'complete' and snapshot['completed_cases'] == 9024 and snapshot['pending_cases'] == 0,
            'package incomplete')
    require(validation['status'] == 'passed' and validation['saved_state_hashes_rehashed_locally'] == 3024
            and validation['saved_state_hashes_from_published_prefix_audit'] == 6000, 'audit scope')
    ids = [f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}' for p in ('p025', 'p05', 'p15')
           for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]
    rows = read_csv(root/'frames.csv')
    require([r['case_id'] for r in rows] == ids, 'complete ordered 9024-case CSV')
    receipts = read_tar(root/'receipts-and-markers.tar.gz')
    require(set(receipts) == {f'{kind}/{case}.toml' for kind in ('cases', 'case_completion') for case in ids},
            'receipt/marker archive inventory')
    groups = defaultdict(list)
    snrs = defaultdict(list)
    prospective = 0
    for index, row in enumerate(rows, 1):
        case = row['case_id']
        rb = receipts[f'cases/{case}.toml']
        mb = receipts[f'case_completion/{case}.toml']
        rec = tomllib.loads(rb.decode())
        marker = tomllib.loads(mb.decode())
        require(sha(rb) == row['receipt_sha256'] == marker['receipt_sha256'], f'receipt SHA {case}')
        require(sha(mb) == row['completion_marker_sha256'], f'marker SHA {case}')
        require(rec['state_sha256'] == marker['state_sha256'] == row['state_sha256'], f'state SHA binding {case}')
        require(rec['run_sha256'] == marker['run_sha256'] == row['run_sha256'], f'run SHA binding {case}')
        require(rec['case_id'] == marker['case_id'] == case and int(row['population_case_index']) == index, f'case identity {case}')
        for key in ('payload_errors', 'payload_bits', 'syndrome', 'iterations_run'):
            require(rec[key] == int(row[key]), f'CSV {key}: {case}')
        for key in ('crc_valid', 'strict_accepted', 'false_accept', 'known_bits_valid'):
            require(str(rec[key]) == row[key], f'CSV {key}: {case}')
        for key in ('payload_sha256', 'transmitted_sha256', 'replayed_sha256', 'noise_sha256', 'received_sha256'):
            require(rec['input_identity'][key] == row[key], f'CSV input hash {key}: {case}')
        require(rec['configuration']['formula'] == '2log1p(E/2)' and rec['iterations_run'] == 50
                and rec['configuration']['early_stop_on_accepted'] is False, f'frozen receiver variant {case}')
        require(rec['state_persisted_before_payload_scoring'] is True, f'scoring order {case}')
        expected_prospective = index > 8272
        require(row['prospective_inputs'] == str(expected_prospective), f'input lineage flag {case}')
        require(row['historical_reference_equivalence_claimed'] == str(not expected_prospective), f'historical flag {case}')
        if expected_prospective:
            require(rec['input_identity'].get('prospective_new_inputs') is True
                    and rec['input_identity'].get('historical_reference_equivalence_claimed') is False,
                    f'prospective receipt lineage {case}')
            prospective += 1
        groups[row['pilot_id'], row['capture'], row['snr_db']].append(row)
        snrs[row['pilot_id'], row['snr_db']].append(row)

    def totals(group):
        return {'cases': len(group), 'payload_errors': sum(int(r['payload_errors']) for r in group),
                'payload_bits': sum(int(r['payload_bits']) for r in group),
                'exact_payloads': sum(int(r['payload_errors']) == 0 for r in group),
                'crc_valid_cases': sum(r['crc_valid'] == 'True' for r in group),
                'strict_successes': sum(r['strict_accepted'] == 'True' for r in group),
                'false_accepts': sum(r['false_accept'] == 'True' for r in group)}

    require(totals(rows) == snapshot['totals'] and totals(rows)['payload_bits'] == 38989696, 'combined recomputed totals')
    require(prospective == snapshot['newly_registered_input_cases'] == 752, 'prospective count')
    cells = read_csv(root/'cells.csv')
    curves = read_csv(root/'ber_vs_snr.csv')
    require(len(cells) == len(groups) == 192 and len(curves) == len(snrs) == 48, 'curve/cell inventory')
    for table, keyed, size in [(cells, groups, 47), (curves, snrs, 188)]:
        seen = set()
        for row in table:
            key = (row['pilot_id'], row['capture'], row['snr_db']) if 'capture' in row else (row['pilot_id'], row['snr_db'])
            require(key in keyed and key not in seen, f'unknown or duplicate aggregate {key}')
            seen.add(key)
            group = keyed[key]
            t = totals(group)
            require(len(group) == size and row['complete'] == 'True', f'aggregate count {key}')
            require(all(int(row[k]) == value for k, value in t.items()), f'aggregate metrics {key}')
            require(float(row['ber']) == t['payload_errors']/t['payload_bits'], f'aggregate BER {key}')
            require(int(row['prospective_input_cases']) == sum(r['prospective_inputs'] == 'True' for r in group),
                    f'aggregate provenance {key}')
        require(seen == set(keyed), 'aggregate completeness')
    sources = read_tar(root/'frozen-source-snapshots.tar.gz')
    retained = json.loads((root/'retained-local-source-blobs.json').read_text())
    source_map = json.loads((root/'source-map.json').read_text())
    for name, data in sources.items():
        require(PurePosixPath(name).name == sha(data), f'source blob SHA {name}')
    for mapping in source_map.values():
        for key, meta in mapping.items():
            digest = meta['sha256']
            if digest in retained:
                require(key.endswith('.jls'), f'excluded non-state source {key}')
                require(f'source_snapshot/{digest}' not in sources, f'binary state accidentally uploaded {key}')
            else:
                require(f'source_snapshot/{digest}' in sources, f'missing source blob {key}')
    require(len(retained) == validation['binary_preflight_states_excluded'] == 4, 'excluded binary state inventory')
    compatibility = json.loads((root/'scientific-kernel-compatibility.json').read_text())
    require(compatibility['status'] == 'passed' and compatibility['scientific_kernel_hashes_equal'] is True
            and compatibility['cross_platform_bitwise_state_equality_claimed'] is False, 'kernel compatibility scope')
    inputs = read_tar(root/'prospective-input-metadata.tar.gz')
    require(set(inputs) == {f'cases/{case}.toml' for case in ids[8272:]}, 'prospective input metadata inventory')
    for case in ids[8272:]:
        rec = tomllib.loads(receipts[f'cases/{case}.toml'].decode())
        require(sha(inputs[f'cases/{case}.toml']) == rec['input_identity']['canonical_case_metadata_sha256'], f'input metadata SHA {case}')
    return {'status': 'passed', 'files': len(actual), 'completed_cases': 9024, 'complete_cells': 192,
            'complete_snr_aggregates': 48, 'receipt_and_marker_pairs': 9024, 'prospective_input_cases': 752,
            'binary_preflight_state_blobs_excluded': 4, 'raw_input_or_solver_state_arrays_included': False,
            'bytes': sum(v['bytes'] for v in actual.values())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', nargs='?', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--write-inventory', action='store_true', help='Write SHA256.json after reviewed packaging edits')
    args = parser.parse_args()
    if args.write_inventory:
        write_inventory(args.root)
    print(json.dumps(verify(args.root), indent=2, sort_keys=True))


if __name__ == '__main__':
    main()
