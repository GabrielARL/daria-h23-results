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


def outer_fixture():
    """Small independently assembled H=[G I] with partial inner QPSK pilots."""
    data = fixture()
    n, k, nc, symbols, count, crc = 160, 40, 64, 2, 5, 16
    checks = [[k+row+1] for row in range(n-k)]
    for column in range(k):
        for row in ((7*column) % (n-k), (7*column+61) % (n-k)):
            checks[row].insert(0, column+1)
    dense = bytearray((n-k)*n)
    for row, variables in enumerate(checks):
        for bit in variables:
            dense[(bit-1)*(n-k)+row] = 1
    permutation = list(range(n-k+1, n+1)) + list(range(1, n-k+1))
    inverse = [permutation.index(i)+1 for i in range(1, n+1)]
    owners = [1]*80 + [2]*80
    code = dict(k=k, n=n, npc=2, method='frame_sparse', seed=169616412, no4cycle=False,
        degree_scope='message_columns', no4cycle_enforced=False, code_rate=.25,
        parity_shape=[n-k, n], generator_shape=[n-k, k], graph_edges=200,
        variable_degree_histogram={'2': k, '1': n-k},
        check_degree_histogram={str(d): c for d, c in Counter(map(len, checks)).items()},
        systematic_permutation=permutation, inverse_systematic_permutation=inverse,
        systematic_permutation_sha256=index_digest(permutation),
        inverse_systematic_permutation_sha256=index_digest(inverse),
        parity_sha256=hashlib.sha256(dense).hexdigest(),
        generator_sha256=hashlib.sha256(dense[:(n-k)*k]).hexdigest(), check_variables=checks,
        codeword_symbol_indices=owners,
        cross_symbol_checks=sum(len({owners[b-1] for b in row}) > 1 for row in checks))
    positions = list(range(1, k+1, 8))
    active = list(range(2, nc+1))
    outer = list(range(2, nc+1, 8))
    nonpilots = [c for c in active if c not in outer]
    coded, filler = nonpilots[:40], nonpilots[40:]
    layouts = []
    for symbol in range(1, symbols+1):
        bits = list(range((symbol-1)*80+1, symbol*80+1))
        known_per_tone = [sum(b in positions for b in bits[i:i+2]) for i in range(0, 80, 2)]
        known = [c for c, number in zip(coded, known_per_tone) if number == 2]
        layouts.append(dict(ofdm_symbol=symbol, bit_indices=bits, bit_indices_shape=[2, 40],
            bit_indices_sha256=index_digest(bits), active_carriers=active, coded_carriers=coded,
            pilot_carriers=outer, outer_pilot_carriers=outer, filler_carriers=filler,
            outer_comb_symbols=len(outer), filler_symbols=len(filler), known_coded_carriers=known,
            known_coded_symbols=len(known), partial_known_coded_symbols=known_per_tone.count(1),
            null_carriers=1))
    message_mask = [int(i in positions) for i in range(1, k+1)]
    codeword_mask = message_mask + [0]*(n-k)
    bits = list(range(1, n+1))
    pilot = dict(ldpc_scope='frame', placement='outer_comb', bits_per_carrier=2, input_bits=k,
        coded_bits=n, ofdm_symbols_per_frame=symbols, codewords_per_frame=1,
        known_input_bits=count, known_coded_bits=count, payload_bits_per_codeword=k-count-crc,
        nonpilot_input_bits=k-count, frame_crc_bits=crc, input_pilot_fraction=count/k,
        coded_pilot_fraction=count/n, known_coded_symbols=0, partial_known_coded_symbols=count,
        outer_comb_symbols=symbols*len(outer), filler_symbols=symbols*len(filler), null_carriers=1,
        known_message_positions=positions, known_codeword_indices=positions,
        known_message_bits=[False]*count, message_mask=message_mask, codeword_mask=codeword_mask,
        message_mask_sha256=hashlib.sha256(bytes(message_mask)).hexdigest(),
        codeword_mask_sha256=hashlib.sha256(bytes(codeword_mask)).hexdigest(),
        bit_indices=bits, bit_indices_shape=[2, 40, symbols], bit_indices_sha256=index_digest(bits),
        symbol_layouts=layouts)
    modem = dict(ldpc_scope='frame', frame_duration_s=1., frame_ofdm_symbols=2, frame_crc_bits=crc,
        nc=nc, np=16, bpc=2, bw=1., compatibility_profile='juna', ldpc_k=k, ldpc_n=n,
        ldpc_npc=2, ldpc_method='frame_sparse', ldpc_seed=169616412, ldpc_no4cycle=False,
        pilot_ratio=1/8, pilot_placement='outer_comb', inner_pilot_ratio=1/8, bp_iterations=8,
        sync=False, partial_fft_parts=1, partial_fft_nbands=1)
    geometry = dict(ldpc_scope='frame', payload_bits=19, payload_bits_per_codeword=19,
        frame_crc_bits=crc, frame_ofdm_symbols_requested=2, codewords_per_frame=1,
        ofdm_symbols_per_frame=symbols, blocks_per_frame=symbols, frame_duration_s=1.,
        sync_samples=0, occupied_samples=160, trailing_padding_samples=80, transmit_samples=240,
        transmit_seconds=1., channel_input_samples=19200, active_carriers=63,
        outer_pilots=16, known_coded_pilots=0, filler_symbols=30, null_carriers=1,
        known_input_bits=count, known_coded_bits=count, bands=1, partial_fft_parts=1, ldpc_n=n)
    data.update(schema_version=4, geometry=geometry,
        configuration=dict(modem=modem, campaign=dict(modem_fs=240., payload_bits=19,
            timing='known_frame_start', pilot_fraction_reference='input_bits', pilot_fraction=1/8)),
        resolved_receivers={name: copy.deepcopy(modem) for name in RECEIVERS},
        ldpc_codes={name: copy.deepcopy(code) for name in RECEIVERS},
        pilot_layouts={name: copy.deepcopy(pilot) for name in RECEIVERS})
    return data


def before_encoding_extended_fixture():
    """Known systematic pairs distributed over two symbols, with CRC16/BP8."""
    data = outer_fixture()
    n, k, count, nc, symbols = 160, 40, 16, 64, 2
    active = list(range(2, 22)) + list(range(45, 65))
    known, others = list(range(1, count+1)), list(range(count+1, n+1))
    pilots = active[::10]
    layouts, owners = [], [0]*n
    for symbol in range(symbols):
        kb = iter(known[symbol*8:(symbol+1)*8])
        ub = iter(others[symbol*72:(symbol+1)*72])
        bits = []
        for carrier in active:
            source = kb if carrier in pilots else ub
            bits.extend((next(source), next(source)))
        for bit in bits:
            owners[bit-1] = symbol+1
        layouts.append(dict(ofdm_symbol=symbol+1, bit_indices=bits,
            bit_indices_shape=[2, 40], bit_indices_sha256=index_digest(bits),
            active_carriers=active, coded_carriers=active, pilot_carriers=pilots,
            known_coded_carriers=pilots, known_coded_symbols=4,
            partial_known_coded_symbols=0, null_carriers=24,
            outer_pilot_carriers=[], filler_carriers=[], outer_comb_symbols=0, filler_symbols=0))
    bits = [b for layout in layouts for b in layout['bit_indices']]
    for code in data['ldpc_codes'].values():
        code['codeword_symbol_indices'] = owners
        code['cross_symbol_checks'] = sum(len({owners[b-1] for b in row}) > 1
                                         for row in code['check_variables'])
    for pilot in data['pilot_layouts'].values():
        pilot.update(placement='before_encoding', known_input_bits=count, known_coded_bits=count,
            payload_bits_per_codeword=8, nonpilot_input_bits=24, input_pilot_fraction=.4,
            coded_pilot_fraction=.1, known_coded_symbols=8, partial_known_coded_symbols=0,
            outer_comb_symbols=0, filler_symbols=0, null_carriers=24,
            known_message_positions=known, known_codeword_indices=known,
            known_message_bits=[False, True]*8, bit_indices=bits,
            bit_indices_sha256=index_digest(bits), symbol_layouts=copy.deepcopy(layouts))
        for key, size in (('message', k), ('codeword', n)):
            mask = [1]*count + [0]*(size-count)
            pilot[key+'_mask'] = mask
            pilot[key+'_mask_sha256'] = hashlib.sha256(bytes(mask)).hexdigest()
    data['configuration']['modem'].update(pilot_placement='before_encoding',
        pilot_ratio=0., inner_pilot_ratio=.4)
    data['configuration']['campaign'].update(payload_bits=8,
        pilot_fraction_reference='coded_bits', pilot_fraction=.1)
    data['resolved_receivers'] = {name: copy.deepcopy(data['configuration']['modem']) for name in RECEIVERS}
    data['geometry'].update(payload_bits=8, payload_bits_per_codeword=8, active_carriers=40,
        outer_pilots=0, known_coded_pilots=8, filler_symbols=0, null_carriers=24,
        known_input_bits=count, known_coded_bits=count)
    return data


class BeforeEncodingExtendedEvidence(unittest.TestCase):
    def test_explicit_frame_crc_and_bp_support_one_encoded_pilot_set(self):
        validate_frame_manifest(before_encoding_extended_fixture(), validate_pilot_layouts)

    def test_extra_outer_or_filler_is_rejected(self):
        for field in ('outer_pilot_carriers', 'filler_carriers'):
            data = before_encoding_extended_fixture()
            for pilot in data['pilot_layouts'].values():
                pilot['symbol_layouts'][0][field] = [22]
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'outer|filler'):
                validate_frame_manifest(data, validate_pilot_layouts)

    def test_consistently_shifted_grid_is_rejected(self):
        data = before_encoding_extended_fixture()
        for pilot in data['pilot_layouts'].values():
            for layout in pilot['symbol_layouts']:
                for field in ('active_carriers', 'coded_carriers', 'pilot_carriers', 'known_coded_carriers'):
                    layout[field] = [c-1 for c in layout[field]]
        with self.assertRaisesRegex(ValueError, 'carrier|grid'):
            validate_frame_manifest(data, validate_pilot_layouts)

    def test_crc_capacity_still_counts_known_inputs(self):
        data = before_encoding_extended_fixture()
        data['configuration']['campaign']['payload_bits'] = data['geometry']['payload_bits'] = 9
        with self.assertRaisesRegex(ValueError, 'capacity'):
            validate_frame_manifest(data, validate_pilot_layouts)


class OuterFrameEvidence(unittest.TestCase):
    def validate(self, data):
        validate_frame_manifest(data, validate_pilot_layouts)

    def test_explicit_symbols_crc_outer_and_partial_inner_pilots(self):
        self.validate(outer_fixture())

    def test_outer_frame_can_use_maximum_symbol_count_without_crc(self):
        data = outer_fixture()
        data['configuration']['modem'].update(frame_ofdm_symbols=0, frame_crc_bits=0)
        data['configuration']['campaign']['modem_fs'] = 160.
        for parameters in data['resolved_receivers'].values():
            parameters.update(frame_ofdm_symbols=0, frame_crc_bits=0)
        data['geometry'].update(frame_ofdm_symbols_requested=0, frame_crc_bits=0,
            payload_bits_per_codeword=35, transmit_samples=160, trailing_padding_samples=0)
        for pilot in data['pilot_layouts'].values():
            pilot.update(frame_crc_bits=0, payload_bits_per_codeword=35)
        self.validate(data)

    def test_rehashed_nonperiodic_inner_mask_rejected(self):
        data = outer_fixture()
        for p in data['pilot_layouts'].values():
            p['known_message_positions'][0] = p['known_codeword_indices'][0] = 3
            for key in ('message', 'codeword'):
                p[key+'_mask'][0], p[key+'_mask'][2] = 0, 1
                p[key+'_mask_sha256'] = hashlib.sha256(bytes(p[key+'_mask'])).hexdigest()
        with self.assertRaisesRegex(ValueError, 'periodic'):
            self.validate(data)

    def test_partial_known_tone_cannot_be_labelled_fully_known(self):
        data = outer_fixture()
        for p in data['pilot_layouts'].values():
            p['symbol_layouts'][0]['known_coded_carriers'] = [3]
        with self.assertRaisesRegex(ValueError, 'known|pilot'):
            self.validate(data)

    def test_coded_filler_swap_is_rejected_even_with_equal_counts(self):
        data = outer_fixture()
        for p in data['pilot_layouts'].values():
            s = p['symbol_layouts'][0]
            s['coded_carriers'][0], s['filler_carriers'][0] = s['filler_carriers'][0], s['coded_carriers'][0]
        with self.assertRaisesRegex(ValueError, 'coded|filler'):
            self.validate(data)

    def test_rehashed_regrouped_known_bits_cannot_change_transmission_order(self):
        data = outer_fixture()
        for p in data['pilot_layouts'].values():
            p['bit_indices'][0], p['bit_indices'][1] = p['bit_indices'][1], p['bit_indices'][0]
            s = p['symbol_layouts'][0]
            s['bit_indices'] = p['bit_indices'][:80]
            s['bit_indices_sha256'] = index_digest(s['bit_indices'])
            p['bit_indices_sha256'] = index_digest(p['bit_indices'])
        with self.assertRaisesRegex(ValueError, 'contiguous'):
            self.validate(data)

    def test_explicit_symbol_count_cannot_claim_maximum_mode(self):
        data = outer_fixture()
        data['configuration']['modem']['frame_ofdm_symbols'] = 0
        for p in data['resolved_receivers'].values():
            p['frame_ofdm_symbols'] = 0
        data['geometry']['frame_ofdm_symbols_requested'] = 0
        with self.assertRaisesRegex(ValueError, 'maximum'):
            self.validate(data)

    def test_crc_capacity_and_width_are_verified(self):
        for crc in (False, -1, 8, 17):
            data = outer_fixture()
            data['configuration']['modem']['frame_crc_bits'] = crc
            with self.subTest(crc=crc), self.assertRaisesRegex(ValueError, 'CRC|crc'):
                self.validate(data)
        data = outer_fixture()
        data['geometry']['payload_bits'] = data['configuration']['campaign']['payload_bits'] = 20
        with self.assertRaisesRegex(ValueError, 'capacity'):
            self.validate(data)

    def test_generator_hash_and_degree_semantics_are_authenticated(self):
        for field, value in (('generator_sha256', 'a'*64), ('degree_scope', 'all_columns'),
                             ('no4cycle_enforced', True)):
            data = outer_fixture()
            for c in data['ldpc_codes'].values():
                c[field] = value
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'generator|degree|cycle'):
                self.validate(data)

    def test_rehashed_graph_cannot_change_message_degree_or_parity_identity(self):
        for alteration in ('message_degree', 'parity_identity'):
            data = outer_fixture()
            for code in data['ldpc_codes'].values():
                checks, n, k = code['check_variables'], code['n'], code['k']
                if alteration == 'message_degree':
                    checks[0].remove(1)
                else:
                    checks[0][checks[0].index(k+1)] = k+2
                    checks[1][checks[1].index(k+2)] = k+1
                dense = bytearray((n-k)*n)
                degrees = [0]*n
                for row, variables in enumerate(checks):
                    for bit in variables:
                        dense[(bit-1)*(n-k)+row] = 1
                        degrees[bit-1] += 1
                code.update(parity_sha256=hashlib.sha256(dense).hexdigest(),
                    generator_sha256=hashlib.sha256(dense[:(n-k)*k]).hexdigest(),
                    graph_edges=sum(degrees),
                    variable_degree_histogram={str(d): c for d, c in Counter(degrees).items()},
                    check_degree_histogram={str(d): c for d, c in Counter(map(len, checks)).items()},
                    cross_symbol_checks=sum(len({code['codeword_symbol_indices'][b-1] for b in row}) > 1
                                            for row in checks))
            with self.subTest(alteration=alteration), self.assertRaisesRegex(ValueError, 'degree|identity'):
                self.validate(data)

    def test_new_layout_cannot_masquerade_as_schema3(self):
        data = outer_fixture()
        data['schema_version'] = 3
        with self.assertRaisesRegex(ValueError, 'schema|before|known'):
            self.validate(data)

    def test_crc_diagnostic_does_not_override_valid_syndrome(self):
        record = dict(ldpc_scope='frame', ofdm_symbols=2, codewords=1, decoder_syndrome=0,
            decoder_valid=True, fallback_used=False, decoder_calls=1, mode='standard',
            bp_input='channel_metrics', frame_crc_bits=16, crc_valid=False,
            bp_iterations=8, decoder_iterations=3)
        validate_frame_trace_metadata([record], 'standard', outer_fixture())
        for change in (dict(frame_crc_bits=0), dict(crc_valid=None), dict(bp_iterations=20),
                       dict(decoder_iterations=9), dict(decoder_iterations=True)):
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate_frame_trace_metadata([dict(record, **change)], 'standard', outer_fixture())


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
