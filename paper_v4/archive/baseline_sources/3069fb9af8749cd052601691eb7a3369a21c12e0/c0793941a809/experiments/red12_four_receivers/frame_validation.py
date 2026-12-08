"""Validate one global LDPC codeword distributed across physical OFDM symbols."""
from collections import Counter
import hashlib
import math

FRAME_TIMING_FIELDS = ('raw_guarded_replay_sha256', 'raw_guarded_replay_samples',
    'discarded_replay_guard_samples', 'receiver_start_capture_sample', 'receiver_input_samples')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def index_digest(values):
    return hashlib.sha256(','.join(map(str, values)).encode()).hexdigest()


def ratio_spacing(ratio, minimum):
    require(type(ratio) in (float, int) and math.isfinite(ratio) and 0 <= ratio <= 1,
            'invalid periodic pilot ratio')
    if ratio == 0:
        return 0
    lower = max(minimum, math.floor(1/ratio))
    return lower if abs(ratio-1/lower) <= abs(ratio-1/(lower+1)) else lower+1


def native_frame_carriers(modem, fs):
    """Reconstruct available native FFT bins independently of pilot allocation."""
    nc = modem['nc']
    require(modem['compatibility_profile'] == 'juna', 'schema4 requires native Juna carrier geometry')
    require(type(modem['bw']) in (int, float) and math.isfinite(modem['bw']) and modem['bw'] > 0,
            'invalid occupied bandwidth')
    occupied = min(1., modem['bw']*24000/fs)
    count = min(nc-1, max(2, math.floor((nc-1)*occupied)))
    positive = count//2
    active = list(range(2, positive+2)) + list(range(nc-(count-positive)+1, nc+1))
    return active


def outer_frame_carriers(modem, fs, n, symbols, bpc):
    active = native_frame_carriers(modem, fs)
    spacing = ratio_spacing(modem['pilot_ratio'], 2)
    require(spacing > 0, 'outer frame requires a nonzero outer pilot ratio')
    outer = [carrier for carrier in active if (carrier-2) % spacing == 0]
    data = [carrier for carrier in active if carrier not in set(outer)]
    require(n % (symbols*bpc) == 0, 'global codeword must fill equal complete coded tones')
    tones = n//(symbols*bpc)
    require(0 < tones <= len(data), 'global codeword exceeds outer frame coded capacity')
    return active, outer, data[:tones], data[tones:]


def before_frame_carriers(modem, fs, n, symbols, bpc):
    """Keep nearest-to-DC bins that fit equal complete codeword slices."""
    available = native_frame_carriers(modem, fs)
    require(n % (symbols*bpc) == 0, 'global codeword must fill equal complete coded tones')
    tones = n//(symbols*bpc)
    require(0 < tones <= len(available), 'global codeword exceeds before-encoding capacity')
    positive = [c for c in available if 2 <= c <= modem['nc']//2]
    negative = sorted((c for c in available if c > modem['nc']//2), reverse=True)
    npositive = min((tones+1)//2, len(positive))
    nnegative = min(tones-npositive, len(negative))
    npositive = tones-nnegative
    selected = set(positive[:npositive] + negative[:nnegative])
    return [c for c in available if c in selected]


def validate_frame_manifest(manifest, validate_legacy_pilots):
    codes, pilots = manifest['ldpc_codes'], manifest['pilot_layouts']
    pilot, code = pilots['standard'], codes['standard']
    geometry = manifest['geometry']
    modem, campaign = (manifest['configuration'][section] for section in ('modem', 'campaign'))
    require(geometry['ldpc_scope'] == modem['ldpc_scope'] == pilot['ldpc_scope'] == 'frame',
            'frame coding scope differs')
    require(all(value == code for value in codes.values()) and all(value == pilot for value in pilots.values()),
            'frame receiver code/pilot identities differ')
    symbols = geometry['ofdm_symbols_per_frame']
    require(type(symbols) is int and symbols > 0 and symbols == geometry['blocks_per_frame'] ==
            pilot['ofdm_symbols_per_frame'], 'physical OFDM symbol count differs')
    require(geometry['codewords_per_frame'] == pilot['codewords_per_frame'] == 1,
            'frame must contain exactly one LDPC codeword')
    n, k, bpc, nc = code['n'], code['k'], pilot['bits_per_carrier'], modem['nc']
    require(type(n) is int and type(k) is int and 0 < k < n and type(bpc) is int and bpc in (1, 2),
            'invalid frame code geometry')
    layouts = pilot['symbol_layouts']
    require(len(layouts) == symbols, 'missing physical OFDM symbol layout')
    count = pilot['known_input_bits']
    extended = manifest['schema_version'] == 4
    outer = pilot['placement'] == 'outer_comb'
    crc = modem.get('frame_crc_bits', 0)
    requested = modem.get('frame_ofdm_symbols', 0)
    require(type(crc) is int and crc in (0, 16), 'invalid frame CRC width')
    require(type(requested) is int and requested >= 0, 'invalid explicit OFDM symbol count')
    if extended:
        require(pilot['placement'] in ('outer_comb', 'before_encoding'), 'unknown frame pilot placement')
        require(type(pilot['frame_crc_bits']) is int and type(geometry['frame_crc_bits']) is int and
                pilot['frame_crc_bits'] == geometry['frame_crc_bits'] == crc and
                pilot['nonpilot_input_bits'] == k-count, 'frame CRC input capacity differs')
        require(type(geometry['frame_ofdm_symbols_requested']) is int and
                geometry['frame_ofdm_symbols_requested'] == requested,
                'explicit OFDM symbol count evidence differs')
        require(type(modem['bp_iterations']) is int and modem['bp_iterations'] > 0,
                'invalid configured BP iteration cap')
    else:
        require(crc == requested == 0, 'schema3 requires default symbol count and no CRC')
        require(not outer, 'schema3 requires before-encoding pilots')
    if outer:
        spacing = ratio_spacing(modem['inner_pilot_ratio'], 1)
        expected_positions = list(range(1, k+1, spacing)) if spacing else []
        require(pilot['known_message_positions'] == expected_positions,
                'periodic inner message pilot positions differ')
        expected_active, expected_outer, expected_coded, expected_filler = outer_frame_carriers(
            modem, campaign['modem_fs'], n, symbols, bpc)
    else:
        require(pilot['placement'] == 'before_encoding' and type(count) is int and
                0 < count < k and count % (symbols*bpc) == 0,
                'frame known bits must distribute as complete pilot symbols')
        if extended:
            expected_active = before_frame_carriers(modem, campaign['modem_fs'], n, symbols, bpc)
    owners = [0] * n
    flat_bits, flat_active, flat_coded, flat_pilots, flat_known = [], [], [], [], []
    known_set = set(pilot['known_codeword_indices'])
    for s, layout in enumerate(layouts, 1):
        require(layout['ofdm_symbol'] == s, 'physical symbol order differs')
        bits, active, carriers = (layout[key] for key in ('bit_indices', 'active_carriers', 'coded_carriers'))
        require(layout['bit_indices_shape'] == [bpc, len(carriers)] and len(bits) == bpc*len(carriers),
                'symbol bit mapping shape differs')
        require(index_digest(bits) == layout['bit_indices_sha256'], 'symbol mapping hash differs')
        require((outer or active == carriers) and len(active) == geometry['active_carriers'] and
                len(set(active)) == len(active) and all(type(c) is int and 1 <= c <= nc for c in active),
                'invalid physical symbol carrier mapping')
        require(nc-len(active) == layout['null_carriers'] == geometry['null_carriers'] == pilot['null_carriers'],
                'symbol null carrier count differs')
        per_tone = [sum(bit in known_set for bit in bits[i:i+bpc]) for i in range(0, len(bits), bpc)]
        expected_pilots = [carrier for carrier, known in zip(carriers, per_tone) if known == bpc]
        require(expected_pilots == layout['known_coded_carriers'] and
                len(expected_pilots) == layout['known_coded_symbols'] and
                sum(0 < known < bpc for known in per_tone) == layout['partial_known_coded_symbols'],
                'per-symbol known coded pilot coverage differs')
        if outer:
            require(active == expected_active and layout['pilot_carriers'] ==
                    layout['outer_pilot_carriers'] == expected_outer, 'native outer pilot mapping differs')
            require(carriers == expected_coded and layout['filler_carriers'] == expected_filler,
                    'native coded/filler carrier partition differs')
            require(layout['outer_comb_symbols'] == len(expected_outer) and
                    layout['filler_symbols'] == len(expected_filler), 'per-symbol outer/filler count differs')
            require(bits == list(range((s-1)*(n//symbols)+1, s*(n//symbols)+1)),
                    'outer frame mapping must preserve contiguous global codeword slices')
        else:
            require(expected_pilots == layout['pilot_carriers'] and
                    len(expected_pilots) == count//(symbols*bpc) and
                    layout['partial_known_coded_symbols'] == 0, 'per-symbol pilot coverage differs')
            if extended:
                require(active == expected_active, 'native before-encoding carrier grid differs')
                require(layout['outer_pilot_carriers'] == layout['filler_carriers'] == [] and
                        layout['outer_comb_symbols'] == layout['filler_symbols'] == 0,
                        'before-encoding frame has extra outer/filler pilots')
                slots = [i*len(active)//len(expected_pilots) for i in range(len(expected_pilots))]
                require(layout['pilot_carriers'] == [active[i] for i in slots],
                        'before-encoding pilots are not evenly distributed')
        for bit in bits:
            require(type(bit) is int and 1 <= bit <= n and owners[bit-1] == 0,
                    'frame mapping is not a global codeword permutation')
            owners[bit-1] = s
        flat_bits.extend(bits)
        # Temporary virtual indices let the existing strict bit/pilot validator
        # check the global permutation; physical boundaries are checked above.
        for target, values in ((flat_active, active), (flat_coded, carriers),
                               (flat_pilots, layout['pilot_carriers']), (flat_known, expected_pilots)):
            target.extend((s-1)*nc+c for c in values)
    require(all(owners) and flat_bits == pilot['bit_indices'] and
            pilot['bit_indices_shape'] == [bpc, len(layouts[0]['coded_carriers']), symbols] and
            index_digest(flat_bits) == pilot['bit_indices_sha256'], 'global frame mapping differs')

    capacity = k-count-crc
    require(pilot['payload_bits_per_codeword'] == geometry['payload_bits_per_codeword'] == capacity and
            0 < geometry['payload_bits'] <= capacity and geometry['payload_bits'] == campaign['payload_bits'],
            'frame payload/codeword capacity differs')
    if outer:
        require(pilot['outer_comb_symbols'] == symbols*len(expected_outer) and
                pilot['filler_symbols'] == symbols*len(expected_filler), 'frame outer/filler totals differ')
    virtual_pilot = dict(pilot, payload_bits_per_block=k-count, bit_indices_shape=[bpc, len(flat_coded)],
        coded_carriers=flat_coded, active_carriers=flat_active, pilot_carriers=flat_pilots,
        known_coded_carriers=flat_known, null_carriers=symbols*nc-len(flat_active))
    virtual_geometry = dict(geometry, payload_bits_per_block=k-count, active_carriers=len(flat_active),
                            null_carriers=virtual_pilot['null_carriers'])
    virtual_parameters = {name: dict(parameters, nc=nc*symbols)
                          for name, parameters in manifest['resolved_receivers'].items()}
    for parameters in manifest['resolved_receivers'].values():
        require(all(key in parameters and parameters[key] == value for key, value in modem.items()),
                'configured and resolved shared modem parameters differ')
        require(parameters['ldpc_scope'] == 'frame' and parameters['nc'] == nc and
                parameters['np'] == modem['np'] and parameters['frame_duration_s'] == modem['frame_duration_s']
                and parameters['sync'] == modem['sync'], 'resolved physical frame parameters differ')
    validate_legacy_pilots(dict(manifest, geometry=virtual_geometry, resolved_receivers=virtual_parameters,
        pilot_layouts={name: virtual_pilot for name in pilots}))

    fs = campaign['modem_fs']
    budget = round(modem['frame_duration_s']*fs)
    require(math.isclose(modem['frame_duration_s']*fs, budget, rel_tol=0, abs_tol=1e-8),
            'frame duration does not define an integer sample budget')
    require(geometry['frame_duration_s'] == modem['frame_duration_s'] and
            geometry['transmit_samples'] == budget and
            math.isclose(geometry['transmit_seconds'], budget/fs, rel_tol=1e-12), 'frame sample budget differs')
    sync_samples = geometry['sync_samples']
    require(type(sync_samples) is int and 0 <= sync_samples < budget, 'invalid frame sync sample count')
    if not modem['sync']:
        require(sync_samples == 0 and campaign.get('timing') == 'known_frame_start',
                'preamble-free frame timing must be declared')
    elif modem['sync_profile'] == 'rpchan':
        require(sync_samples == round(.2*fs)+round(modem.get('rpchan_guard_s', .02)*fs),
                'frame preamble/guard sample count differs')
    else:
        require(modem['sync_profile'] == 'lfm' and sync_samples == 4096, 'unknown frame sync profile')
    block_samples = nc+modem['np']
    maximum = (budget-sync_samples)//block_samples
    if requested:
        require(symbols == requested <= maximum, 'explicit OFDM symbols exceed or differ from frame budget')
    else:
        require(symbols == maximum, 'frame does not use maximum complete symbols')
    occupied = sync_samples+symbols*block_samples
    require(geometry['occupied_samples'] == occupied and
            geometry['trailing_padding_samples'] == budget-occupied >= 0 and
            (requested > 0 or budget-occupied < block_samples),
            'frame trailing padding/sample count differs')
    require(abs(geometry['channel_input_samples']/19200-budget/fs) <= 1/19200+1e-12,
            'resampled frame duration differs')

    # Reconstruct the parity matrix bytes from its recorded Tanner graph. This
    # authenticates the cross-symbol coupling against the actual code.H hash.
    checks = code['check_variables']
    require(len(checks) == n-k and code['codeword_symbol_indices'] == owners,
            'frame parity graph/ownership shape differs')
    dense = bytearray((n-k)*n)
    degrees = [0]*n
    for row, variables in enumerate(checks):
        require(len(set(variables)) == len(variables) and
                all(type(bit) is int and 1 <= bit <= n for bit in variables), 'invalid parity graph indices')
        for bit in variables:
            dense[(bit-1)*(n-k)+row] = 1
            degrees[bit-1] += 1
    require(hashlib.sha256(dense).hexdigest() == code['parity_sha256'], 'frame parity graph hash differs')
    require({str(d): c for d, c in Counter(degrees).items()} == code['variable_degree_histogram'] and
            {str(d): c for d, c in Counter(map(len, checks)).items()} == code['check_degree_histogram'],
            'frame parity graph degree histograms differ')
    crossing = sum(len({owners[bit-1] for bit in variables}) > 1 for variables in checks)
    require(crossing == code['cross_symbol_checks'] and (symbols == 1 or crossing > 0),
            'cross-symbol parity coupling differs or is absent')
    if extended:
        require(code['method'] == modem['ldpc_method'] == 'frame_sparse' and
                code['seed'] == modem['ldpc_seed'] and code['no4cycle'] is modem['ldpc_no4cycle'],
                'frame sparse code method/seed/request differs')
        require(code['degree_scope'] == 'message_columns' and code['no4cycle_enforced'] is False,
                'frame sparse degree/cycle semantics differ')
        inverse = code['inverse_systematic_permutation']
        message_columns, parity_columns = inverse[n-k:], inverse[:n-k]
        require(type(code['npc']) is int and 0 < code['npc'] <= n-k and
                all(degrees[column-1] == code['npc'] for column in message_columns),
                'frame sparse message column degree differs')
        require(all(degrees[column-1] == 1 and dense[(column-1)*(n-k)+row] == 1
                    for row, column in enumerate(parity_columns)), 'frame sparse parity identity differs')
        generator = b''.join(dense[(column-1)*(n-k):column*(n-k)] for column in message_columns)
        require(hashlib.sha256(generator).hexdigest() == code['generator_sha256'],
                'frame sparse generator hash differs from parity graph')


def validate_frame_trace_metadata(trace, receiver, manifest):
    geometry, code = manifest['geometry'], manifest['ldpc_codes'][receiver]
    require(isinstance(trace, list) and len(trace) == 1, 'frame must record one decoder/codeword trace')
    record = trace[0]
    require(record['ldpc_scope'] == 'frame' and record['ofdm_symbols'] == geometry['ofdm_symbols_per_frame']
            and record['codewords'] == 1, 'trace frame scope/codeword count differs')
    require(type(record['decoder_syndrome']) is int and 0 <= record['decoder_syndrome'] <= code['n']-code['k']
            and type(record['decoder_valid']) is bool and
            record['decoder_valid'] == (record['decoder_syndrome'] == 0), 'frame decoder syndrome differs')
    require(record['fallback_used'] is False, 'frame receiver used a fallback')
    if manifest['schema_version'] == 4:
        parameters = manifest['resolved_receivers'][receiver]
        crc = parameters['frame_crc_bits']
        require(type(record['frame_crc_bits']) is int and record['frame_crc_bits'] == crc and
                (type(record['crc_valid']) is bool if crc else record['crc_valid'] is None),
                'frame CRC trace metadata differs')
        require(type(record['bp_iterations']) is int and
                record['bp_iterations'] == parameters['bp_iterations'] > 0 and
                type(record['decoder_iterations']) is int and
                0 <= record['decoder_iterations'] <= record['bp_iterations'],
                'frame BP iteration evidence differs')
    require(type(record['decoder_calls']) is int and record['decoder_calls'] == 1,
            'frame must invoke exactly one codeword decoder')
    expected_mode = 'pfft' if receiver == 'partial_fft' else receiver
    require(record['mode'] == expected_mode, 'frame trace receiver mode differs')
    if receiver in ('standard', 'partial_fft'):
        require(record['bp_input'] == 'channel_metrics', 'baseline frame decoder input differs')
    if receiver in ('receiver3', 'receiver4'):
        require(record['parity_checks'] == code['n']-code['k'] and
                record['cross_symbol_checks'] == code['cross_symbol_checks'] and
                record['physical_loss_normalization'] == 'mean_over_symbols' and
                record['parity_evaluations_per_objective'] == 1 and
                record['bp_input'] == 'negative_optimized_logits', 'frame joint parity/decoder semantics differ')


def validate_frame_row_timing(row, support, manifest):
    require(all(key in row for key in FRAME_TIMING_FIELDS), 'frame timing evidence is missing')
    raw_hash = row['raw_guarded_replay_sha256']
    require(len(raw_hash) == 64 and set(raw_hash) <= set('0123456789abcdef'), 'invalid raw guarded replay hash')
    raw = int(row['raw_guarded_replay_samples'])
    discarded = int(row['discarded_replay_guard_samples'])
    start = int(row['receiver_start_capture_sample'])
    received = int(row['receiver_input_samples'])
    expected_discarded = 0 if manifest['configuration']['modem']['sync'] else support['pre_guard_samples']
    require(raw == support['guarded_output_samples'] and discarded == expected_discarded and
            start == discarded+1 and 0 <= discarded < raw, 'recorded receiver origin differs from replay support')
    if not manifest['configuration']['modem']['sync']:
        require(start == support['nominal_output_start_index'], 'receiver does not begin at nominal frame origin')
    fs = manifest['configuration']['campaign']['modem_fs']
    require(received >= manifest['geometry']['transmit_samples'] and
            abs(received/fs-(raw-discarded)/19200) <= 1/fs+1e-12, 'receiver window resampling duration differs')
