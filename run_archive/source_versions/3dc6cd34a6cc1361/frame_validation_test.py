"""Independent failures for frame-wide codeword and physical-symbol evidence."""
import copy
from collections import Counter
import hashlib
import unittest

from validate import RECEIVERS, index_digest, validate_pilot_layouts
from frame_validation import validate_frame_manifest, validate_frame_trace_metadata, validate_frame_row_timing


def fixture():
    n, k, count, nc, symbols = 40, 10, 8, 16, 2
    known = list(range(31, 39))
    other = list(range(1, 31)) + [39, 40]
    layouts = []
    owners = [0] * n
    for s in range(symbols):
        kb = known[s*4:(s+1)*4]
        ub = other[s*16:(s+1)*16]
        bits = kb[:2] + ub[:8] + kb[2:] + ub[8:]
        for bit in bits:
            owners[bit-1] = s+1
        layouts.append(dict(ofdm_symbol=s+1, bit_indices=bits, bit_indices_shape=[2, 10],
            bit_indices_sha256=index_digest(bits), active_carriers=list(range(2, 12)),
            coded_carriers=list(range(2, 12)), pilot_carriers=[2, 7], known_coded_carriers=[2, 7],
            known_coded_symbols=2, partial_known_coded_symbols=0, null_carriers=6))
    checks = [[i+1 for i in range(n) if i % (n-k) == row or (i+5) % (n-k) == row]
              for row in range(n-k)]
    dense = bytearray((n-k)*n)
    for row, variables in enumerate(checks):
        for bit in variables:
            dense[(bit-1)*(n-k)+row] = 1
    identity = list(range(1, n+1))
    code = dict(k=k, n=n, npc=2, code_rate=.25, parity_shape=[n-k, n], generator_shape=[n-k, k],
        graph_edges=2*n, variable_degree_histogram={'2': n},
        check_degree_histogram={str(d): c for d, c in Counter(map(len, checks)).items()},
        systematic_permutation=identity, inverse_systematic_permutation=identity.copy(),
        systematic_permutation_sha256=index_digest(identity), inverse_systematic_permutation_sha256=index_digest(identity),
        parity_sha256=hashlib.sha256(dense).hexdigest(), check_variables=checks,
        codeword_symbol_indices=owners, cross_symbol_checks=sum(len({owners[b-1] for b in row}) > 1 for row in checks))
    message_mask, codeword_mask = [1]*count+[0]*(k-count), [int(i in known) for i in identity]
    bits = [b for layout in layouts for b in layout['bit_indices']]
    pilot = dict(ldpc_scope='frame', placement='before_encoding', bits_per_carrier=2, input_bits=k,
        coded_bits=n, ofdm_symbols_per_frame=symbols, codewords_per_frame=1, known_input_bits=count,
        known_coded_bits=count, payload_bits_per_codeword=k-count, input_pilot_fraction=.8,
        coded_pilot_fraction=.2, known_coded_symbols=4, partial_known_coded_symbols=0,
        outer_comb_symbols=0, filler_symbols=0, null_carriers=6, known_message_positions=list(range(1, count+1)),
        known_codeword_indices=known, known_message_bits=[False, True]*4,
        message_mask=message_mask, codeword_mask=codeword_mask,
        message_mask_sha256=hashlib.sha256(bytes(message_mask)).hexdigest(),
        codeword_mask_sha256=hashlib.sha256(bytes(codeword_mask)).hexdigest(),
        bit_indices=bits, bit_indices_shape=[2, 10, symbols], bit_indices_sha256=index_digest(bits), symbol_layouts=layouts)
    modem = dict(ldpc_scope='frame', frame_duration_s=1., nc=nc, np=4, bpc=2, ldpc_k=k, ldpc_n=n,
        ldpc_npc=2, pilot_ratio=0, pilot_placement='before_encoding', inner_pilot_ratio=.8,
        sync=False, partial_fft_parts=1, partial_fft_nbands=1)
    geometry = dict(ldpc_scope='frame', payload_bits=2, payload_bits_per_codeword=2,
        codewords_per_frame=1, ofdm_symbols_per_frame=2, blocks_per_frame=2,
        frame_duration_s=1., sync_samples=0, occupied_samples=40, trailing_padding_samples=0,
        transmit_samples=40, transmit_seconds=1., channel_input_samples=19200,
        active_carriers=10, outer_pilots=0, known_coded_pilots=4, filler_symbols=0,
        null_carriers=6, known_input_bits=8, known_coded_bits=8, bands=1, partial_fft_parts=1, ldpc_n=40)
    return dict(schema_version=3, configuration=dict(modem=modem, campaign=dict(modem_fs=40.,
        payload_bits=2, pilot_fraction_reference='coded_bits', pilot_fraction=.2, timing='known_frame_start')),
        resolved_receivers={name: copy.deepcopy(modem) for name in RECEIVERS}, geometry=geometry,
        ldpc_codes={name: copy.deepcopy(code) for name in RECEIVERS},
        pilot_layouts={name: copy.deepcopy(pilot) for name in RECEIVERS})


class FrameEvidence(unittest.TestCase):
    def validate(self, value):
        validate_frame_manifest(value, validate_pilot_layouts)

    def test_complete_global_codeword(self):
        self.validate(fixture())

    def test_duplicate_mapping_even_with_updated_hashes(self):
        data = fixture()
        for p in data['pilot_layouts'].values():
            p['symbol_layouts'][1]['bit_indices'][2] = p['symbol_layouts'][0]['bit_indices'][2]
            p['symbol_layouts'][1]['bit_indices_sha256'] = index_digest(p['symbol_layouts'][1]['bit_indices'])
            p['bit_indices'] = [b for s in p['symbol_layouts'] for b in s['bit_indices']]
            p['bit_indices_sha256'] = index_digest(p['bit_indices'])
        with self.assertRaisesRegex(ValueError, 'permutation|mapping'):
            self.validate(data)

    def test_missing_symbol_not_hidden_by_aggregate_counts(self):
        data = fixture()
        for p in data['pilot_layouts'].values():
            p['symbol_layouts'].pop()
        with self.assertRaisesRegex(ValueError, 'symbol'):
            self.validate(data)

    def test_time_budget_requires_maximum_complete_symbols(self):
        data = fixture()
        data['geometry']['trailing_padding_samples'] = 20
        data['geometry']['transmit_samples'] = 60
        with self.assertRaisesRegex(ValueError, 'frame|sample|budget'):
            self.validate(data)

    def test_no_acquisition_requires_explicit_timing(self):
        data = fixture()
        del data['configuration']['campaign']['timing']
        with self.assertRaisesRegex(ValueError, 'timing'):
            self.validate(data)

    def test_independent_symbol_codes_cannot_claim_frame_coupling(self):
        data = fixture()
        for c in data['ldpc_codes'].values():
            c['cross_symbol_checks'] = 0
        with self.assertRaisesRegex(ValueError, 'cross.symbol|coupl'):
            self.validate(data)

    def test_graph_must_match_actual_parity_hash(self):
        data = fixture()
        for c in data['ldpc_codes'].values():
            c['check_variables'][0][0] = 40
        with self.assertRaisesRegex(ValueError, 'parity|graph|degree'):
            self.validate(data)

    def test_configured_rate_cannot_disagree_with_resolved_code(self):
        data = fixture()
        data['configuration']['modem']['ldpc_k'] = 20
        with self.assertRaisesRegex(ValueError, 'configured and resolved'):
            self.validate(data)

    def test_baseline_trace_identity_and_decoder_input(self):
        record = dict(ldpc_scope='frame', ofdm_symbols=2, codewords=1, decoder_syndrome=0,
            decoder_valid=True, fallback_used=False, decoder_calls=1, mode='standard', bp_input='channel_metrics')
        validate_frame_trace_metadata([record], 'standard', fixture())
        for changed in (dict(mode='pfft'), dict(bp_input='negative_optimized_logits'), dict(decoder_calls=2)):
            with self.assertRaises(ValueError):
                validate_frame_trace_metadata([dict(record, **changed)], 'standard', fixture())

    def test_nominal_origin_is_recovered_before_resampling(self):
        data = fixture()
        support = dict(pre_guard_samples=7, nominal_output_start_index=8, guarded_output_samples=19207)
        row = dict(raw_guarded_replay_sha256='a'*64, raw_guarded_replay_samples='19207',
            discarded_replay_guard_samples='7', receiver_start_capture_sample='8', receiver_input_samples='40')
        validate_frame_row_timing(row, support, data)
        with self.assertRaisesRegex(ValueError, 'origin'):
            validate_frame_row_timing(dict(row, discarded_replay_guard_samples='0', receiver_start_capture_sample='1'), support, data)


if __name__ == '__main__':
    unittest.main()
