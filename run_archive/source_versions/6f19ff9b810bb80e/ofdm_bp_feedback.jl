# Experimental Standard-OFDM channel-estimation feedback.  This file exposes
# only internal helpers: the public Standard receiver and its defaults remain
# unchanged.  Round zero is the exact Standard frame candidate.  Later rounds
# use decoder extrinsic information only to refit the one-tap response, then
# cold-start the same normalized min-sum decoder with revised channel metrics.

function _ofdm_bp_feedback_parameters(; feedback_updates::Integer=3,
    bp_iterations::Integer=8, extrinsic_damping::Real=0.5,
    channel_damping::Real=0.5, smoothing_radius::Integer=16,
    anchor_weight::Real=1.0, data_weight_caps=(0.25, 0.5, 1.0),
    extrinsic_clip::Real=_LLR_CLIP)
  caps = Tuple(Float64.(collect(data_weight_caps)))
  parameters = (; feedback_updates=Int(feedback_updates),
    bp_iterations=Int(bp_iterations), extrinsic_damping=Float64(extrinsic_damping),
    channel_damping=Float64(channel_damping), smoothing_radius=Int(smoothing_radius),
    anchor_weight=Float64(anchor_weight), data_weight_caps=caps,
    extrinsic_clip=Float64(extrinsic_clip))
  _validate_ofdm_bp_feedback_parameters(parameters)
end

function _validate_ofdm_bp_feedback_parameters(parameters)
  0 <= parameters.feedback_updates <= 3 ||
    throw(ArgumentError("feedback_updates must be in 0:3"))
  parameters.bp_iterations == 8 ||
    throw(ArgumentError("the controlled feedback candidate requires eight BP iterations per call"))
  isfinite(parameters.extrinsic_damping) && 0 <= parameters.extrinsic_damping <= 1 ||
    throw(ArgumentError("extrinsic_damping must be finite and in [0,1]"))
  isfinite(parameters.channel_damping) && 0 <= parameters.channel_damping <= 1 ||
    throw(ArgumentError("channel_damping must be finite and in [0,1]"))
  parameters.smoothing_radius >= 1 ||
    throw(ArgumentError("smoothing_radius must be positive"))
  isfinite(parameters.anchor_weight) && parameters.anchor_weight >= 0 ||
    throw(ArgumentError("anchor_weight must be finite and nonnegative"))
  length(parameters.data_weight_caps) >= parameters.feedback_updates ||
    throw(ArgumentError("one data-weight cap is required per feedback update"))
  all(cap -> isfinite(cap) && cap >= 0, parameters.data_weight_caps) ||
    throw(ArgumentError("data-weight caps must be finite and nonnegative"))
  isfinite(parameters.extrinsic_clip) && 0 < parameters.extrinsic_clip <= _LLR_CLIP ||
    throw(ArgumentError("extrinsic_clip must be finite and in (0,20]"))
  parameters
end

function _ofdm_bp_feedback_response(layout::_Layout, received)
  length(received) >= maximum(layout.active) ||
    throw(DimensionMismatch("received carriers do not cover the active FFT bins"))
  isempty(layout.pilot_idx) && throw(ArgumentError("channel feedback requires pilots"))
  positions = layout.active_rank[layout.pilot_idx]
  pilot_response = received[layout.pilot_idx] ./ layout.pilot_syms
  response = zeros(ComplexF64, length(received))
  @inbounds for k in layout.active
    response[k] = _interp_response(positions, pilot_response, layout.active_rank[k])
  end
  all(isfinite, @view response[layout.active]) ||
    throw(ArgumentError("pilot response must be finite"))
  response
end

function _ofdm_bp_feedback_round0_frontend(m::Modulation, code::_Code, layouts,
                                            observations)
  length(layouts) == length(observations) > 0 ||
    throw(DimensionMismatch("one observation is required per OFDM symbol"))
  carriers = [_sum_branches(parts) for parts in observations]
  responses = [_ofdm_bp_feedback_response(layout, received)
               for (layout, received) in zip(layouts, carriers)]
  likelihood = _effective_baseline_likelihood(m)
  if likelihood === :legacy
    equalized = [_residual_pilot_equalize(m, layout, copy(received))
                 for (layout, received) in zip(layouts, carriers)]
    metrics, pilot_mse = _frame_channel_metrics_from_equalized(m, code, layouts, equalized)
    pilot_mses = [_pilot_mse(layout, values) for (layout, values) in zip(layouts, equalized)]
    scales = max.(pilot_mses, _BETA_FLOOR)
    return (; likelihood, carriers, responses, metrics, pilot_mse, pilot_mses, scales)
  elseif likelihood === :pilot_variance
    calibrated = _baseline_metrics_from_carriers(m, code, layouts, carriers)
    return (; likelihood, carriers, responses, metrics=calibrated.metrics,
      pilot_mse=calibrated.pilot_mse, pilot_mses=fill(calibrated.pilot_mse, length(layouts)),
      scales=copy(calibrated.pilot_variance))
  end
  throw(ArgumentError("channel feedback requires :legacy or :pilot_variance likelihoods"))
end

function _ofdm_bp_feedback_metrics(m::Modulation, code::_Code, layouts, carriers,
                                   responses, likelihood::Symbol, scales)
  length(layouts) == length(carriers) == length(responses) == length(scales) > 0 ||
    throw(DimensionMismatch("one carrier, response, and scale vector is required per symbol"))
  metrics = zeros(Float64, code.n)
  assigned = falses(code.n)
  for (symbol, (layout, received, response)) in
      enumerate(zip(layouts, carriers, responses))
    scale = Float64(scales[symbol])
    isfinite(scale) && scale > 0 ||
      throw(ArgumentError("frozen likelihood scales must be positive and finite"))
    for (tone, k) in enumerate(layout.coded_idx)
      value = if likelihood === :legacy
        h = response[k]
        equalized = abs(h) > eps(Float64) ? received[k] / h : received[k]
        -2.0 * equalized / scale
      elseif likelihood === :pilot_variance
        -2sqrt(2.0) * conj(response[k]) * received[k] / scale
      else
        throw(ArgumentError("unsupported feedback likelihood $likelihood"))
      end
      for coordinate in 1:2
        bit = layout.bit_indices[coordinate, tone]
        if bit == 0 && coordinate == 2 && m.ldpc_scope === :block &&
            isodd(code.n) && tone == length(layout.coded_idx)
          continue
        end
        1 <= bit <= code.n && !assigned[bit] ||
          throw(ArgumentError("carrier mapping must assign each codeword bit exactly once"))
        metrics[bit] = clamp(coordinate == 1 ? real(value) : imag(value),
                             -_LLR_CLIP, _LLR_CLIP)
        assigned[bit] = true
      end
    end
  end
  all(assigned) || throw(ArgumentError("carrier mapping omitted codeword bits"))
  all(isfinite, metrics) || throw(ArgumentError("feedback channel metrics must be finite"))
  metrics
end

function _ofdm_bp_feedback_applied(m::Modulation, code::_Code, metrics)
  length(metrics) == code.n ||
    throw(DimensionMismatch("one channel metric is required per coded bit"))
  applied = -Float64.(metrics) # physical LLR, positive means bit zero
  _apply_inner_clamps!(m, code, applied)
  applied
end

function _ofdm_bp_feedback_pass(m::Modulation, code::_Code, metrics)
  bp = _bp_decode(m, code, metrics) # every call initializes all BP edge messages
  applied = _ofdm_bp_feedback_applied(m, code, metrics)
  posterior = -bp.lpost_metric
  extrinsic = posterior - applied
  (; bp, applied, posterior, extrinsic)
end

function _ofdm_bp_feedback_soft_symbols(m::Modulation, layouts, a_priori)
  m.bpc == 2 || throw(ArgumentError("channel feedback currently requires QPSK"))
  all(isfinite, a_priori) || throw(ArgumentError("finite decoder information required"))
  map(layouts) do layout
    count = length(layout.band_ids)
    means = zeros(ComplexF64, count)
    uncertainty = ones(Float64, count)
    source = falses(count)
    pilot = falses(count)
    @inbounds for (k, symbol) in zip(layout.pilot_idx, layout.pilot_syms)
      means[k] = symbol
      uncertainty[k] = 0.0
      source[k] = true
      pilot[k] = true
    end
    @inbounds for (tone, k) in enumerate(layout.coded_idx)
      pilot[k] && continue
      i = layout.bit_indices[1, tone]
      q = layout.bit_indices[2, tone]
      1 <= i <= length(a_priori) || throw(ArgumentError("invalid in-phase bit mapping"))
      mi = tanh(Float64(a_priori[i]) / 2)
      mq = q == 0 ? 1.0 : begin
        1 <= q <= length(a_priori) || throw(ArgumentError("invalid quadrature bit mapping"))
        tanh(Float64(a_priori[q]) / 2)
      end
      means[k] = ComplexF64(mi, mq) / sqrt(2)
      uncertainty[k] = clamp(1.0 - abs2(means[k]), 0.0, 1.0)
      source[k] = true
    end
    (; mean=means, uncertainty, source, pilot)
  end
end

function _ofdm_bp_feedback_response_update(layout::_Layout, received, h0, previous,
    soft; likelihood::Symbol, noise_scale::Real, data_weight_cap::Real,
    smoothing_radius::Integer, anchor_weight::Real, channel_damping::Real)
  N = length(received)
  length(h0) == length(previous) == length(soft.mean) ==
    length(soft.uncertainty) == length(soft.source) == length(soft.pilot) == N ||
    throw(DimensionMismatch("response-update arrays must cover the same FFT grid"))
  isfinite(noise_scale) && noise_scale > 0 ||
    throw(ArgumentError("noise_scale must be positive and finite"))
  likelihood in (:legacy, :pilot_variance) ||
    throw(ArgumentError("unsupported feedback likelihood $likelihood"))
  isfinite(data_weight_cap) && data_weight_cap >= 0 ||
    throw(ArgumentError("data_weight_cap must be finite and nonnegative"))
  smoothing_radius >= 1 || throw(ArgumentError("smoothing_radius must be positive"))
  isfinite(anchor_weight) && anchor_weight >= 0 ||
    throw(ArgumentError("anchor_weight must be finite and nonnegative"))
  isfinite(channel_damping) && 0 <= channel_damping <= 1 ||
    throw(ArgumentError("channel_damping must be finite and in [0,1]"))

  updated = copy(previous)
  updated[layout.pilot_idx] .= h0[layout.pilot_idx]
  if data_weight_cap == 0 || channel_damping == 0
    return (; response=updated, change=0.0, useful_data=0, maximum_data_ratio=0.0)
  end
  squared_change = 0.0
  changed_count = 0
  useful_data = 0
  maximum_data_ratio = 0.0
  radius_denominator = smoothing_radius + 1.0
  # Legacy beta is measured after one-tap equalization.  Convert it back to
  # carrier-domain variance with the pilot response.  Pilot-variance scales
  # already live in the carrier domain and must not receive this conversion.
  response_power = mean(abs2, @view h0[layout.active])
  response_power_floor = max(floatmin(Float64), eps(Float64) * response_power)
  raw_noise(k) = max(floatmin(Float64), likelihood === :legacy ?
    max(abs2(h0[k]), response_power_floor) * Float64(noise_scale) :
    Float64(noise_scale))

  @inbounds for target in layout.coded_idx
    soft.pilot[target] && continue
    target_rank = layout.active_rank[target]
    pilot_information = 0.0
    data_information = 0.0
    data_numerator = 0.0 + 0.0im
    pilot_numerator = 0.0 + 0.0im
    local_data = 0
    anchor_information = inv(raw_noise(target))
    first_rank = max(1, target_rank - smoothing_radius)
    last_rank = min(length(layout.active), target_rank + smoothing_radius)
    for source_rank in first_rank:last_rank
      source = layout.active[source_rank]
      source == target && continue # exact leave-one-out, including cap normalization
      soft.source[source] || continue
      distance = abs(source_rank - target_rank)
      kernel = (smoothing_radius + 1 - distance) / radius_denominator
      symbol = soft.mean[source]
      variance = raw_noise(source) +
        abs2(previous[source]) * soft.uncertainty[source]
      variance = max(variance, eps(Float64))
      weight = kernel / variance
      information = weight * abs2(symbol)
      residual = received[source] - h0[source] * symbol
      contribution = weight * conj(symbol) * residual
      if soft.pilot[source]
        pilot_information += information
        pilot_numerator += contribution
      else
        data_information += information
        data_numerator += contribution
        information > 0 && (local_data += 1)
      end
    end
    data_scale = if data_information > 0 && pilot_information > 0
      min(1.0, Float64(data_weight_cap) * pilot_information / data_information)
    else
      0.0
    end
    denominator = anchor_weight * anchor_information + pilot_information +
      data_scale * data_information
    correction = denominator > 0 ?
      (pilot_numerator + data_scale * data_numerator) / denominator : 0.0 + 0.0im
    fitted = h0[target] + correction
    value = (1 - channel_damping) * previous[target] + channel_damping * fitted
    isfinite(value) || throw(ArgumentError("feedback response update was not finite"))
    updated[target] = value
    squared_change += abs2(value - previous[target])
    changed_count += 1
    useful_data += data_scale > 0 ? local_data : 0
    if pilot_information > 0
      maximum_data_ratio = max(maximum_data_ratio,
        data_scale * data_information / pilot_information)
    end
  end
  change = changed_count == 0 ? 0.0 : sqrt(squared_change / changed_count)
  (; response=updated, change, useful_data, maximum_data_ratio)
end

function _ofdm_bp_feedback_known_bits_valid(m::Modulation, code::_Code, lpost_metric)
  length(lpost_metric) == code.n ||
    throw(DimensionMismatch("one posterior metric is required per coded bit"))
  mparity = code.n - code.k
  @inbounds for p in 1:code.k
    _message_is_pilot(m, p, code.k) || continue
    bit = code.invperm[mparity + p]
    (lpost_metric[bit] > 0) == _known_inner_bit(m, p) || return false
  end
  true
end

function _ofdm_bp_feedback_crc(m::Modulation, code::_Code, lpost_metric,
                               payload_nbits::Integer)
  m.frame_crc_bits == 0 && return nothing
  m.frame_crc_bits == 16 || throw(ArgumentError("feedback selection supports CRC-16"))
  count = Int(payload_nbits) + m.frame_crc_bits
  0 < count <= Modulations.bitspersymbol(m) + m.frame_crc_bits ||
    throw(ArgumentError("payload length is incompatible with the frame"))
  framed = Vector{Float64}(undef, count)
  stop = _write_payload_metrics!(framed, 1, m, code, lpost_metric, count)
  stop == count + 1 || throw(ArgumentError("codeword does not contain the requested payload and CRC"))
  _frame_crc_valid(framed .> 0, 16)
end

function _ofdm_bp_feedback_round_record(m::Modulation, code::_Code, round::Integer,
    metrics, pass, payload_nbits::Integer; iterations::Integer,
    channel_change::Real, llr_change::Real, data_weight_cap::Real,
    useful_data::Integer=0, maximum_data_ratio::Real=0.0)
  fixed = _ofdm_bp_feedback_known_bits_valid(m, code, pass.bp.lpost_metric)
  crc = _ofdm_bp_feedback_crc(m, code, pass.bp.lpost_metric, payload_nbits)
  strict = pass.bp.valid && fixed && crc === true
  (; round=Int(round), metrics=copy(metrics), lpost_metric=copy(pass.bp.lpost_metric),
    applied=copy(pass.applied), posterior=copy(pass.posterior), extrinsic=copy(pass.extrinsic),
    syndrome=pass.bp.syndrome, valid=pass.bp.valid, crc, fixed, strict,
    iterations=Int(iterations), channel_change=Float64(channel_change),
    llr_change=Float64(llr_change), data_weight_cap=Float64(data_weight_cap),
    useful_data=Int(useful_data), maximum_data_ratio=Float64(maximum_data_ratio),
    extrinsic_identity_error=maximum(abs, pass.posterior - pass.applied - pass.extrinsic))
end

function _ofdm_bp_feedback_selected_index(rounds)
  selected = findfirst(record -> record.strict, rounds)
  selected === nothing ? firstindex(rounds) : selected
end

function _ofdm_bp_feedback_exact_round0(m::Modulation, code::_Code, layouts,
                                        observations, payload_nbits::Integer)
  saved_trace = m.receiver_trace
  m.receiver_trace = NamedTuple[]
  candidate = nothing
  iterations = 0
  applied = Float64[]
  try
    candidate = _frame_baseline_candidate(m, code, layouts, observations, _MODE_STANDARD;
      record_trace=true, payload_nbits)
    trace = only(m.receiver_trace)
    iterations = trace.decoder_iterations
    applied = copy((_bp_scratch(m, code)).lch)
  finally
    m.receiver_trace = saved_trace
  end
  (; candidate, iterations, applied)
end

function _ofdm_bp_feedback_candidate(m::Modulation, code::_Code, layouts, observations;
    payload_nbits, parameters=_ofdm_bp_feedback_parameters())
  parameters = _validate_ofdm_bp_feedback_parameters(parameters)
  m.mode === _MODE_STANDARD ||
    throw(ArgumentError("the controlled feedback candidate requires Standard mode"))
  m.ldpc_scope === :frame ||
    throw(ArgumentError("the controlled feedback candidate requires frame-wide LDPC"))
  m.frame_crc_bits == 16 ||
    throw(ArgumentError("the guarded feedback candidate requires CRC-16"))
  m.bpc == 2 || throw(ArgumentError("the controlled feedback candidate requires QPSK"))
  m.bp_iterations == parameters.bp_iterations || throw(ArgumentError(
    "modulation BP limit must equal the candidate's eight-iteration limit"))
  payload_nbits = _positive_nbits(payload_nbits)
  _require_frame_payload(m, payload_nbits)
  length(layouts) == length(observations) > 0 ||
    throw(DimensionMismatch("one observation is required per OFDM symbol"))

  front = _ofdm_bp_feedback_round0_frontend(m, code, layouts, observations)
  exact = _ofdm_bp_feedback_exact_round0(m, code, layouts, observations, payload_nbits)
  reconstructed = _ofdm_bp_feedback_metrics(m, code, layouts, front.carriers,
    front.responses, front.likelihood, front.scales)
  reconstructed == front.metrics ||
    error("feedback round-zero metric reconstruction differs from Standard")
  expected_applied = _ofdm_bp_feedback_applied(m, code, front.metrics)
  exact.applied == expected_applied ||
    error("feedback round-zero decoder input differs from Standard")
  round0_bp = (; lpost_metric=copy(exact.candidate.lpost_metric),
    valid=exact.candidate.valid, syndrome=exact.candidate.syndrome,
    iterations=exact.iterations)
  round0_pass = (; bp=round0_bp, applied=exact.applied,
    posterior=-exact.candidate.lpost_metric,
    extrinsic=-exact.candidate.lpost_metric-exact.applied)
  rounds = [_ofdm_bp_feedback_round_record(m, code, 0, front.metrics, round0_pass,
    payload_nbits; iterations=exact.iterations, channel_change=0.0,
    llr_change=0.0, data_weight_cap=0.0)]

  responses = deepcopy(front.responses)
  previous_metrics = copy(front.metrics)
  previous_pass = round0_pass
  a_priori = zeros(Float64, code.n)
  if !rounds[1].strict
    for update in 1:parameters.feedback_updates
      clipped = clamp.(previous_pass.extrinsic, -parameters.extrinsic_clip,
                       parameters.extrinsic_clip)
      a_priori .= (1 - parameters.extrinsic_damping) .* a_priori .+
        parameters.extrinsic_damping .* clipped
      soft = _ofdm_bp_feedback_soft_symbols(m, layouts, a_priori)
      revised = Vector{Vector{ComplexF64}}(undef, length(layouts))
      squared_change = 0.0
      changed_count = useful_data = 0
      maximum_data_ratio = 0.0
      cap = parameters.data_weight_caps[update]
      for symbol in eachindex(layouts)
        fitted = _ofdm_bp_feedback_response_update(layouts[symbol], front.carriers[symbol],
          front.responses[symbol], responses[symbol], soft[symbol];
          likelihood=front.likelihood, noise_scale=front.scales[symbol], data_weight_cap=cap,
          smoothing_radius=parameters.smoothing_radius,
          anchor_weight=parameters.anchor_weight,
          channel_damping=parameters.channel_damping)
        revised[symbol] = fitted.response
        local_count = count(k -> !(k in layouts[symbol].pilot_idx), layouts[symbol].coded_idx)
        squared_change += fitted.change^2 * local_count
        changed_count += local_count
        useful_data += fitted.useful_data
        maximum_data_ratio = max(maximum_data_ratio, fitted.maximum_data_ratio)
      end
      channel_change = changed_count == 0 ? 0.0 : sqrt(squared_change / changed_count)
      metrics = _ofdm_bp_feedback_metrics(m, code, layouts, front.carriers,
        revised, front.likelihood, front.scales)
      llr_change = sqrt(mean(abs2, metrics - previous_metrics))
      pass = _ofdm_bp_feedback_pass(m, code, metrics)
      push!(rounds, _ofdm_bp_feedback_round_record(m, code, update, metrics, pass,
        payload_nbits; iterations=pass.bp.iterations, channel_change, llr_change,
        data_weight_cap=cap, useful_data, maximum_data_ratio))
      responses = revised
      previous_metrics = metrics
      previous_pass = pass
      rounds[end].strict && break
    end
  end

  guarded_index = _ofdm_bp_feedback_selected_index(rounds)
  guarded = rounds[guarded_index]
  raw = last(rounds)
  reason = guarded_index == 1 ?
    (guarded.strict ? :round0_strict : :round0_fallback) : :strict_crc
  decoder_iterations = sum(record.iterations for record in rounds)
  decoder_calls = length(rounds)
  decoder_calls <= 4 && decoder_iterations <= 4 * parameters.bp_iterations ||
    error("feedback decoder budget exceeded")
  (; guarded_lpost_metric=copy(guarded.lpost_metric),
    raw_lpost_metric=copy(raw.lpost_metric),
    round0_lpost_metric=copy(first(rounds).lpost_metric),
    guarded_metrics=copy(guarded.metrics), raw_metrics=copy(raw.metrics),
    round0_metrics=copy(first(rounds).metrics), guarded_round=guarded.round,
    guarded_reason=reason, rounds, decoder_calls, decoder_iterations,
    decoder_iteration_budget=decoder_calls * parameters.bp_iterations,
    likelihood=front.likelihood, frozen_scales=copy(front.scales),
    pilot_mse=front.pilot_mse, round0_responses=deepcopy(front.responses),
    raw_responses=deepcopy(responses), parameters)
end
