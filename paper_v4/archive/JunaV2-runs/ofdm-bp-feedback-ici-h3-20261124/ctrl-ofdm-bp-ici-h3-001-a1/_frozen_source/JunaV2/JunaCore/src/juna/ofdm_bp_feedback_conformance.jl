# Specification-conforming Standard-OFDM decoder feedback. The archived
# _ofdm_bp_feedback_candidate remains unchanged for the R4 evidence. This
# candidate uses decoder a-posteriori information, retains directed decoder
# messages, updates the likelihood scale, and uses a syndrome-based fallback.

function _ofdm_bp_feedback_conformance_parameters(; feedback_updates::Integer=3,
    bp_iterations::Integer=8, channel_damping::Real=0.5,
    smoothing_radius::Integer=16, anchor_weight::Real=1.0,
    data_weight_caps=(0.25, 0.5, 1.0), posterior_clip::Real=_LLR_CLIP)
  caps = Tuple(Float64.(collect(data_weight_caps)))
  parameters = (; feedback_updates=Int(feedback_updates),
    bp_iterations=Int(bp_iterations), channel_damping=Float64(channel_damping),
    smoothing_radius=Int(smoothing_radius), anchor_weight=Float64(anchor_weight),
    data_weight_caps=caps, posterior_clip=Float64(posterior_clip))
  _validate_ofdm_bp_feedback_conformance_parameters(parameters)
end

function _validate_ofdm_bp_feedback_conformance_parameters(parameters)
  0 <= parameters.feedback_updates <= 3 ||
    throw(ArgumentError("feedback_updates must be in 0:3"))
  parameters.bp_iterations == 8 ||
    throw(ArgumentError("the feedback candidate requires eight BP iterations per call"))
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
  isfinite(parameters.posterior_clip) && 0 < parameters.posterior_clip <= _LLR_CLIP ||
    throw(ArgumentError("posterior_clip must be finite and in (0,20]"))
  parameters
end

function _ofdm_bp_feedback_conformance_pass(m::Modulation, code::_Code, metrics;
                                            continuation::Bool=false)
  bp = continuation ? _bp_decode_continue(m, code, metrics) : _bp_decode(m, code, metrics)
  applied = _ofdm_bp_feedback_applied(m, code, metrics)
  posterior = -bp.lpost_metric
  extrinsic = posterior - applied
  (; bp, applied, posterior, extrinsic)
end

function _ofdm_bp_feedback_conformance_response_update(layout::_Layout, received,
    h0, previous, soft; likelihood::Symbol, noise_scale::Real,
    data_weight_cap::Real, smoothing_radius::Integer, anchor_weight::Real,
    channel_damping::Real)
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
      source == target && continue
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

    reference_information = anchor_weight * anchor_information + pilot_information
    data_scale = data_information > 0 && reference_information > 0 ?
      min(1.0, Float64(data_weight_cap) * reference_information / data_information) : 0.0
    denominator = reference_information + data_scale * data_information
    correction = denominator > 0 ?
      (pilot_numerator + data_scale * data_numerator) / denominator : 0.0 + 0.0im
    fitted = h0[target] + correction
    value = (1 - channel_damping) * previous[target] + channel_damping * fitted
    isfinite(value) || throw(ArgumentError("feedback response update was not finite"))
    updated[target] = value
    squared_change += abs2(value - previous[target])
    changed_count += 1
    useful_data += data_scale > 0 ? local_data : 0
    if reference_information > 0
      maximum_data_ratio = max(maximum_data_ratio,
        data_scale * data_information / reference_information)
    end
  end
  change = changed_count == 0 ? 0.0 : sqrt(squared_change / changed_count)
  (; response=updated, change, useful_data, maximum_data_ratio)
end

function _ofdm_bp_feedback_conformance_scale(layout::_Layout, received, response, soft;
                                             likelihood::Symbol)
  length(received) == length(response) == length(soft.mean) ==
    length(soft.uncertainty) == length(soft.source) ||
    throw(DimensionMismatch("likelihood-scale arrays must cover the same FFT grid"))
  likelihood in (:legacy, :pilot_variance) ||
    throw(ArgumentError("unsupported feedback likelihood $likelihood"))
  response_power = mean(abs2, @view response[layout.active])
  response_floor = max(floatmin(Float64), eps(Float64) * response_power)
  residual_sum = 0.0
  count = 0
  @inbounds for k in layout.active
    soft.source[k] || continue
    h = response[k]
    expected_residual = abs2(received[k] - h * soft.mean[k]) +
      abs2(h) * soft.uncertainty[k]
    residual_sum += likelihood === :legacy ?
      expected_residual / max(abs2(h), response_floor) : expected_residual
    count += 1
  end
  count > 0 || throw(ArgumentError("likelihood-scale update requires soft symbols"))
  estimate = residual_sum / count
  floor = likelihood === :legacy ? _BETA_FLOOR :
    max(eps(Float64), 1e-8 * mean(abs2, @view received[layout.active]))
  scale = max(estimate, floor)
  isfinite(scale) && scale > 0 ||
    throw(ArgumentError("feedback likelihood scale must be positive and finite"))
  scale
end

function _ofdm_bp_feedback_conformance_selected_index(rounds)
  strict = findfirst(record -> record.strict, rounds)
  strict !== nothing && return strict
  selected = firstindex(rounds)
  best_syndrome = rounds[selected].syndrome
  for index in (firstindex(rounds)+1):lastindex(rounds)
    if rounds[index].syndrome < best_syndrome
      selected = index
      best_syndrome = rounds[index].syndrome
    end
  end
  selected
end

function _ofdm_bp_feedback_conformance_candidate(m::Modulation, code::_Code,
    layouts, observations; payload_nbits,
    parameters=_ofdm_bp_feedback_conformance_parameters())
  parameters = _validate_ofdm_bp_feedback_conformance_parameters(parameters)
  m.mode === _MODE_STANDARD ||
    throw(ArgumentError("the feedback candidate requires Standard mode"))
  m.ldpc_scope === :frame ||
    throw(ArgumentError("the feedback candidate requires frame-wide LDPC"))
  m.frame_crc_bits == 16 ||
    throw(ArgumentError("the feedback candidate requires CRC-16"))
  m.bpc == 2 || throw(ArgumentError("the feedback candidate requires QPSK"))
  m.bp_iterations == parameters.bp_iterations || throw(ArgumentError(
    "modulation BP limit must equal the candidate's eight-iteration limit"))
  payload_nbits = _positive_nbits(payload_nbits)
  _require_frame_payload(m, payload_nbits)
  length(layouts) == length(observations) > 0 ||
    throw(DimensionMismatch("one observation is required per OFDM symbol"))

  front = _ofdm_bp_feedback_round0_frontend(m, code, layouts, observations)
  round0_pass = _ofdm_bp_feedback_conformance_pass(m, code, front.metrics)
  round0_record = _ofdm_bp_feedback_round_record(m, code, 0, front.metrics,
    round0_pass, payload_nbits; iterations=round0_pass.bp.iterations,
    channel_change=0.0, llr_change=0.0, data_weight_cap=0.0)
  rounds = [merge(round0_record, (; likelihood_scales=copy(front.scales)))]

  responses = front.responses
  scales = copy(front.scales)
  previous_metrics = front.metrics
  previous_pass = round0_pass
  nonpilot_counts = [count(k -> !(k in layout.pilot_idx), layout.coded_idx)
                     for layout in layouts]
  if !rounds[1].strict
    for update in 1:parameters.feedback_updates
      posterior = clamp.(previous_pass.posterior,
        -parameters.posterior_clip, parameters.posterior_clip)
      soft = _ofdm_bp_feedback_soft_symbols(m, layouts, posterior)
      revised = Vector{Vector{ComplexF64}}(undef, length(layouts))
      revised_scales = Vector{Float64}(undef, length(layouts))
      squared_change = 0.0
      changed_count = useful_data = 0
      maximum_data_ratio = 0.0
      cap = parameters.data_weight_caps[update]
      for symbol in eachindex(layouts)
        fitted = _ofdm_bp_feedback_conformance_response_update(layouts[symbol],
          front.carriers[symbol], front.responses[symbol], responses[symbol], soft[symbol];
          likelihood=front.likelihood, noise_scale=scales[symbol], data_weight_cap=cap,
          smoothing_radius=parameters.smoothing_radius,
          anchor_weight=parameters.anchor_weight,
          channel_damping=parameters.channel_damping)
        revised[symbol] = fitted.response
        revised_scales[symbol] = _ofdm_bp_feedback_conformance_scale(layouts[symbol],
          front.carriers[symbol], revised[symbol], soft[symbol]; likelihood=front.likelihood)
        local_count = nonpilot_counts[symbol]
        squared_change += fitted.change^2 * local_count
        changed_count += local_count
        useful_data += fitted.useful_data
        maximum_data_ratio = max(maximum_data_ratio, fitted.maximum_data_ratio)
      end
      channel_change = changed_count == 0 ? 0.0 : sqrt(squared_change / changed_count)
      metrics = _ofdm_bp_feedback_metrics(m, code, layouts, front.carriers,
        revised, front.likelihood, revised_scales)
      llr_change = sqrt(mean(abs2, metrics - previous_metrics))
      pass = _ofdm_bp_feedback_conformance_pass(m, code, metrics; continuation=true)
      record = _ofdm_bp_feedback_round_record(m, code, update, metrics, pass,
        payload_nbits; iterations=pass.bp.iterations, channel_change, llr_change,
        data_weight_cap=cap, useful_data, maximum_data_ratio)
      push!(rounds, merge(record, (; likelihood_scales=copy(revised_scales))))
      responses = revised
      scales = revised_scales
      previous_metrics = metrics
      previous_pass = pass
      rounds[end].strict && break
    end
  end

  selected_index = _ofdm_bp_feedback_conformance_selected_index(rounds)
  selected = rounds[selected_index]
  raw = last(rounds)
  reason = selected.strict ? (selected.round == 0 ? :round0_strict : :strict_acceptance) :
    (selected.round == 0 ? :round0_minimum_syndrome : :minimum_syndrome_weight)
  decoder_iterations = sum(record.iterations for record in rounds)
  decoder_calls = length(rounds)
  decoder_calls <= 4 && decoder_iterations <= 4 * parameters.bp_iterations ||
    error("feedback decoder budget exceeded")
  (; selected_lpost_metric=selected.lpost_metric,
    guarded_lpost_metric=selected.lpost_metric,
    raw_lpost_metric=raw.lpost_metric,
    round0_lpost_metric=first(rounds).lpost_metric,
    selected_metrics=selected.metrics, guarded_metrics=selected.metrics,
    raw_metrics=raw.metrics, round0_metrics=first(rounds).metrics,
    selected_round=selected.round, guarded_round=selected.round,
    selected_reason=reason, guarded_reason=reason, rounds, decoder_calls,
    decoder_iterations, decoder_iteration_budget=decoder_calls * parameters.bp_iterations,
    likelihood=front.likelihood, initial_scales=front.scales, final_scales=scales,
    pilot_mse=front.pilot_mse, round0_responses=front.responses,
    raw_responses=responses, parameters)
end
