#!/usr/bin/env python3
"""Check N1024R5 coverage, receiver execution, paired samples and airtime."""
import csv
import hashlib
import itertools
import json
from pathlib import Path
import sys

try:
    import tomllib
except ImportError:
    import tomli as tomllib

RECEIVERS = ['standard','partial_fft','receiver3','receiver4','receiver5']
SECONDS = 21632/9600


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def validate(folder, *, compact=False):
    p = Path(folder)
    manifest = json.loads((p / 'manifest.json').read_text())
    done = json.loads((p / 'completion.json').read_text())
    assert manifest['study'] == 'n1024r5'
    assert manifest['environment']['julia'] == '1.12.6'
    assert manifest['environment']['threads'] == 1
    code = manifest['ldpc_code']
    assert (code['k'], code['n']) == (7140,28560)
    expected_code = tomllib.loads(Path(__file__).with_name('ldpc_identity.toml').read_text())
    assert code['parity_sha256'] == expected_code['parity_sha256']
    assert code['generator_sha256'] == expected_code['generator_sha256']
    assert done['status'] == 'complete'
    for stem in ('manifest', 'frames', 'aggregate'):
        ext = 'json' if stem == 'manifest' else 'csv'
        assert sha(p / f'{stem}.{ext}') == done[f'{stem}_sha256'], stem
    assert sha(p / 'config.toml') == manifest['configuration_sha256']
    for entry in (manifest['source']['files'] + manifest['frontend_source'] + manifest['environment']['files']):
        if not compact:
            assert sha(p / entry['archive']) == entry['sha256'], entry['archive']
    plan=json.loads(Path(__file__).with_name('plan.json').read_text())
    runtime=plan['runtime_sha256']
    if not compact:
        for name,digest in runtime.items():
            if name.startswith('JunaCore/'):
                archive='source/'+name
            elif name.startswith('experiments/red12_four_receivers/'):
                archive='source/experiment/'+Path(name).name
            else:
                archive='source/'+name.removeprefix('experiments/')
            actual=hashlib.sha256((p/archive).read_bytes().replace(b'\r\n',b'\n')).hexdigest()
            assert actual==digest, 'runtime differs from shared assignment: '+name
    m = manifest['matrix']
    assert manifest['scope'] in ('full','smoke')
    assert m['receivers'] == RECEIVERS
    assert 1 <= m['capture'] <= 4 and 1 <= m['hydrophone'] <= 3
    assert m['frame_indices'] == (list(range(1,48)) if manifest['scope']=='full' else [1])
    assert m['snr_db'] == (list(range(0,21,2)) if manifest['scope']=='full' else [0,10,20])
    config=manifest['configuration']; modem=config['modem']; geometry=manifest['geometry']
    assert modem['nc']==1024 and modem['np']==384 and modem['frame_ofdm_symbols']==14
    assert modem['ldpc_k']==7140 and modem['ldpc_n']==28560 and modem['ldpc_npc']==14
    assert modem['ldpc_scope']=='frame' and modem['ldpc_method']=='frame_sparse'
    assert modem['partial_fft_parts']==4 and modem['partial_fft_combiner']=='anchored'
    assert modem['joint_ici_half_width']==1 and modem['pilot_placement']=='before_encoding'
    assert modem['frame_duration_s']==SECONDS and config['campaign']['frames']==47
    assert config['campaign']['snr_db']==list(range(0,21,2))
    assert geometry['packet_samples']==21632 and geometry['payload_samples']==19712
    assert geometry['frame_seconds']==SECONDS and geometry['fs']==9600
    assert geometry['chirp_samples_each']==480 and geometry['guard_samples_each']==480
    assert config['campaign']['modem_fc']==25000
    pilot_bits=round(modem['inner_pilot_ratio']*7140)
    assert pilot_bits in [700,1428,2128,3416,4284]
    assert abs(pilot_bits/28560-config['campaign']['pilot_fraction'])<1e-12
    assert geometry['payload_bits']==7140-pilot_bits-16==config['campaign']['payload_bits']
    if compact:
        receipt=json.loads((p/'validation.json').read_text())
        assert receipt['status']=='validated' and receipt['scope']==manifest['scope']
        assert receipt['completion_sha256']==sha(p/'completion.json')
        assert receipt['runtime_sha256']==runtime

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
        assert int(r['transmit_samples']) == 21632 and float(r['transmit_seconds']) == SECONDS
        assert int(r['snapshot']) == manifest['schedule']['starts'][int(r['frame'])-1]
        if not compact:
            for pathkey, hashkey in (('trace_file', 'trace_sha256'), ('receiver_trace', 'receiver_trace_sha256')):
                assert sha(p / r[pathkey]) == r[hashkey]
            d = json.loads((p / r['trace_file']).read_text())
            assert not d['cp_used'] and not d['data_pilots_used']
            assert abs(d['frequency_offset_hz']-d['carrier_frequency_hz']*(1/d['time_scale']-1)) < 1e-9
            assert d['acquired'] == (r['acquired'] == 'true')
        if r['status'] == 'decoded':
            assert r['acquired'] == 'true' and int(r['decoded_bits']) == bits
            if not compact and r['receiver'] in ('receiver3','receiver4','receiver5'):
                trace=json.loads((p/r['receiver_trace']).read_text())
                assert len(trace)==1 and trace[0]['mode']==r['receiver']
                assert trace[0]['bp_input']=='negative_optimized_logits' and not trace[0]['fallback_used']
                assert trace[0]['ici_half_width']==1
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
    assert len(aggregates) == len(aggkeys) == len(m['snr_db'])*5 == done['aggregate_rows']
    assert aggkeys == set(itertools.product(m['snr_db'], m['receivers']))
    for a in aggregates:
        group = [r for r in rows if r['receiver'] == a['receiver'] and float(r['snr_db']) == float(a['snr_db'])]
        total = len(group)*bits
        returned = sum(int(r['decoded_bits']) for r in group)
        errors = sum(int(r['bit_errors'] or 0) for r in group)
        exact = sum(r['frame_success'] == 'true' for r in group)
        assert int(a['frames']) == len(group) and int(a['total_bits']) == total
        assert int(a['decoded_bits']) == returned and int(a['bit_errors']) == errors
        assert int(a['capture'])==m['capture'] and int(a['hydrophone'])==m['hydrophone']
        assert int(a['exact_frames']) == exact
        assert int(a['decoded_frames'])==sum(r['status']=='decoded' for r in group)
        assert int(a['decode_errors'])==sum(r['status']!='decoded' for r in group)
        assert int(a['delivered_bits'])==exact*bits
        assert abs(float(a['transmit_seconds'])-len(group)*SECONDS)<1e-9
        assert abs(float(a['configured_rate_bps'])-bits/SECONDS)<1e-9
        assert abs(float(a['psr'])-exact/len(group))<1e-12
        assert a['decoded_ber']=='' if returned==0 else abs(float(a['decoded_ber'])-errors/returned)<1e-12
        assert abs(float(a['ber_lower'])-errors/total) < 1e-12
        assert abs(float(a['ber_upper'])-(errors+total-returned)/total) < 1e-12
        assert abs(float(a['payload_goodput_bps'])-exact*bits/(len(group)*SECONDS)) < 1e-9
    result = {'status': 'validated', 'scope': manifest['scope'], 'receiver_evaluations': len(rows),
              'paired_cases': len(rows)//5, 'acquisition_failures': sum(r['acquired'] == 'false' for r in rows)//5}
    assert result['acquisition_failures'] == done['acquisition_failures']
    result['completion_sha256']=sha(p/'completion.json')
    result['runtime_sha256']=runtime
    return result


if __name__ == '__main__':
    print(json.dumps(validate(sys.argv[1]), indent=2))
