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
    layouts = pilot['symbol_layouts']
    require(len(layouts) == symbols, 'missing physical OFDM symbol layout')
    count = pilot['known_input_bits']
    require(pilot['placement'] == 'before_encoding' and count % (symbols*bpc) == 0,
            'frame known bits must distribute as complete pilot symbols')
    owners = [0] * n
    flat_bits, flat_active, flat_coded, flat_pilots, flat_known = [], [], [], [], []
    known_set = set(pilot['known_codeword_indices'])
    for s, layout in enumerate(layouts, 1):
        require(layout['ofdm_symbol'] == s, 'physical symbol order differs')
        bits, active, carriers = (layout[key] for key in ('bit_indices', 'active_carriers', 'coded_carriers'))
        require(layout['bit_indices_shape'] == [bpc, len(carriers)] and len(bits) == bpc*len(carriers),
                'symbol bit mapping shape differs')
        require(index_digest(bits) == layout['bit_indices_sha256'], 'symbol mapping hash differs')
        require(active == carriers and len(active) == geometry['active_carriers'] and
                len(set(active)) == len(active) and all(type(c) is int and 1 <= c <= nc for c in active),
                'invalid physical symbol carrier mapping')
        require(nc-len(active) == layout['null_carriers'] == geometry['null_carriers'] == pilot['null_carriers'],
                'symbol null carrier count differs')
        per_tone = [sum(bit in known_set for bit in bits[i:i+bpc]) for i in range(0, len(bits), bpc)]
        expected_pilots = [carrier for carrier, known in zip(carriers, per_tone) if known == bpc]
        require(expected_pilots == layout['pilot_carriers'] == layout['known_coded_carriers'] and
                len(expected_pilots) == layout['known_coded_symbols'] == count//(symbols*bpc) and
                sum(0 < known < bpc for known in per_tone) == layout['partial_known_coded_symbols'] == 0,
                'per-symbol pilot coverage differs')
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

    capacity = k-count
    require(pilot['payload_bits_per_codeword'] == geometry['payload_bits_per_codeword'] == capacity and
            0 < geometry['payload_bits'] <= capacity and geometry['payload_bits'] == campaign['payload_bits'],
            'frame payload/codeword capacity differs')
    virtual_pilot = dict(pilot, payload_bits_per_block=capacity, bit_indices_shape=[bpc, len(flat_coded)],
        coded_carriers=flat_coded, active_carriers=flat_active, pilot_carriers=flat_pilots,
        known_coded_carriers=flat_known, null_carriers=symbols*nc-len(flat_active))
    virtual_geometry = dict(geometry, payload_bits_per_block=capacity, active_carriers=len(flat_active),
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
    require(symbols == (budget-sync_samples)//block_samples, 'frame does not use maximum complete symbols')
    occupied = sync_samples+symbols*block_samples
    require(geometry['occupied_samples'] == occupied and
            geometry['trailing_padding_samples'] == budget-occupied < block_samples,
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
