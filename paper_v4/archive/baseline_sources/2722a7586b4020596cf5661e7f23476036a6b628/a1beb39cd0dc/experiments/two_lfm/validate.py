#!/usr/bin/env python3
"""Check two-LFM result coverage, pairing, hashes, and payload denominators."""
import csv
import hashlib
import itertools
import json
from pathlib import Path
import sys

LDPC_HASHES = {
    (2550, 10200): {
        'parity_sha256': '0cc00137e77c1ec49a0326128a0c1fa80ad711b5554c185f4ea0415c69ab69de',
        'generator_sha256': '2128f35b71453e87c10dca73b6cdb4617c60863b3679eda6b9267733dd3941ac',
    },
    (3060, 12240): {
        'parity_sha256': 'd8ff21a54e00db8c6908869ad263cc914014d5b3297791974fafc01a25b69ca5',
        'generator_sha256': '35545c69cd2a7d683fa97a5d57ffb37bce426566d8a0ad559b13dada643b041c',
    },
}


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def validate(folder):
    p = Path(folder)
    manifest = json.loads((p / 'manifest.json').read_text())
    done = json.loads((p / 'completion.json').read_text())
    assert manifest['study'] == 'two_lfm'
    assert manifest['environment']['julia'] == '1.12.6'
    assert manifest['environment']['threads'] == 1
    code = manifest['ldpc_code']
    expected_code = LDPC_HASHES[(code['k'], code['n'])]
    assert code['parity_sha256'] == expected_code['parity_sha256']
    assert code['generator_sha256'] == expected_code['generator_sha256']
    assert done['status'] == 'complete'
    for stem in ('manifest', 'frames', 'aggregate'):
        ext = 'json' if stem == 'manifest' else 'csv'
        assert sha(p / f'{stem}.{ext}') == done[f'{stem}_sha256'], stem
    assert sha(p / 'config.toml') == manifest['configuration_sha256']
    for entry in (manifest['source']['files'] + manifest['frontend_source'] + manifest['environment']['files']):
        assert sha(p / entry['archive']) == entry['sha256'], entry['archive']
    m = manifest['matrix']
    rows = list(csv.DictReader((p / 'frames.csv').open()))
    keys = [(int(r['frame']), float(r['snr_db']), r['receiver']) for r in rows]
    expected = set(itertools.product(m['frame_indices'], m['snr_db'], m['receivers']))
    assert len(keys) == len(set(keys)) == len(expected) == m['frame_rows'] == done['frame_rows']
    assert set(keys) == expected
    bits = manifest['geometry']['payload_bits']
    assert manifest['geometry']['ofdm_symbols'] == manifest['configuration']['modem']['frame_ofdm_symbols']
    for r in rows:
        assert int(r['capture']) == m['capture'] and int(r['hydrophone']) == m['hydrophone']
        assert int(r['payload_bits']) == bits
        assert int(r['transmit_samples']) == 9600 and float(r['transmit_seconds']) == 1.0
        assert int(r['snapshot']) == manifest['schedule']['starts'][int(r['frame'])-1]
        for pathkey, hashkey in (('trace_file', 'trace_sha256'), ('receiver_trace', 'receiver_trace_sha256')):
            assert sha(p / r[pathkey]) == r[hashkey]
        d = json.loads((p / r['trace_file']).read_text())
        assert not d['cp_used'] and not d['data_pilots_used']
        assert abs(d['frequency_offset_hz']-d['carrier_frequency_hz']*(1/d['time_scale']-1)) < 1e-9
        assert d['acquired'] == (r['acquired'] == 'true')
        if r['status'] == 'decoded':
            assert r['acquired'] == 'true' and int(r['decoded_bits']) == bits
            assert 0 <= int(r['bit_errors']) <= bits
            assert (r['frame_success'] == 'true') == (int(r['bit_errors']) == 0)
        else:
            assert r['status'] in ('decode_error', 'acquisition_error')
            assert r['decoded_bits'] == '0' and r['bit_errors'] == '' and r['frame_success'] == 'false'
            if r['status'] == 'acquisition_error':
                assert r['acquired'] == 'false'
    for frame, snr in itertools.product(m['frame_indices'], m['snr_db']):
        group = [r for r in rows if int(r['frame']) == frame and float(r['snr_db']) == snr]
        for key in ('payload_sha256', 'transmitted_sha256', 'noise_sha256', 'received_sha256',
                    'corrected_sha256', 'replayed_sha256', 'trace_sha256', 'acquired'):
            assert len({r[key] for r in group}) == 1, key
    aggregates = list(csv.DictReader((p / 'aggregate.csv').open()))
    aggkeys = {(float(a['snr_db']), a['receiver']) for a in aggregates}
    assert len(aggregates) == len(aggkeys) == len(m['snr_db'])*4 == done['aggregate_rows']
    assert aggkeys == set(itertools.product(m['snr_db'], m['receivers']))
    for a in aggregates:
        group = [r for r in rows if r['receiver'] == a['receiver'] and float(r['snr_db']) == float(a['snr_db'])]
        total = len(group)*bits
        returned = sum(int(r['decoded_bits']) for r in group)
        errors = sum(int(r['bit_errors'] or 0) for r in group)
        exact = sum(r['frame_success'] == 'true' for r in group)
        assert int(a['frames']) == len(group) and int(a['total_bits']) == total
        assert int(a['decoded_bits']) == returned and int(a['bit_errors']) == errors
        assert int(a['exact_frames']) == exact
        assert abs(float(a['ber_lower'])-errors/total) < 1e-12
        assert abs(float(a['ber_upper'])-(errors+total-returned)/total) < 1e-12
        assert abs(float(a['payload_goodput_bps'])-exact*bits/len(group)) < 1e-9
    result = {'status': 'validated', 'scope': manifest['scope'], 'receiver_evaluations': len(rows),
              'paired_cases': len(rows)//4, 'acquisition_failures': sum(r['acquired'] == 'false' for r in rows)//4}
    assert result['acquisition_failures'] == done['acquisition_failures']
    return result


if __name__ == '__main__':
    print(json.dumps(validate(sys.argv[1]), indent=2))
