# Internal three-diagonal control for the Standard-OFDM decoder-feedback
# experiment.  It does not change the public receiver or its defaults.  The
# half-width-zero path returns the frozen CE-002 candidate directly.

function _ofdm_bp_feedback_ici_parameters(; ici_half_width::Integer=1,
    feedback_updates::Integer=3, bp_iterations::Integer=8,
    channel_steps::Integer=8, channel_step_size::Real=0.2,
    maximum_backtracks::Integer=16, anchor_weight::Real=4.0,
    smoothness_weight::Real=0.2, channel_damping::Real=0.5,
    data_weight_caps=(0.25, 0.5, 1.0), posterior_clip::Real=_LLR_CLIP,
    folds::Integer=3)
  caps = Tuple(Float64.(collect(data_weight_caps)))
  parameters = (; ici_half_width=Int(ici_half_width),
    feedback_updates=Int(feedback_updates), bp_iterations=Int(bp_iterations),
    channel_steps=Int(channel_steps), channel_step_size=Float64(channel_step_size),
    maximum_backtracks=Int(maximum_backtracks), anchor_weight=Float64(anchor_weight),
    smoothness_weight=Float64(smoothness_weight),
    channel_damping=Float64(channel_damping), data_weight_caps=caps,
    posterior_clip=Float64(posterior_clip), folds=Int(folds))
  _validate_ofdm_bp_feedback_ici_parameters(parameters)
end

function _validate_ofdm_bp_feedback_ici_parameters(parameters)
  parameters.ici_half_width in 0:1 ||
    throw(ArgumentError("ici_half_width must be zero or one"))
  0 <= parameters.feedback_updates <= 3 ||
    throw(ArgumentError("feedback_updates must be in 0:3"))
  parameters.bp_iterations == 8 ||
    throw(ArgumentError("the persistent control requires eight BP iterations per call"))
  parameters.channel_steps == 8 ||
    throw(ArgumentError("the registered channel fit requires eight steps"))
  isfinite(parameters.channel_step_size) && parameters.channel_step_size > 0 ||
    throw(ArgumentError("channel_step_size must be positive and finite"))
  parameters.maximum_backtracks == 16 ||
    throw(ArgumentError("the registered channel fit requires 16 maximum backtracks"))
  isfinite(parameters.anchor_weight) && parameters.anchor_weight >= 0 ||
    throw(ArgumentError("anchor_weight must be finite and nonnegative"))
  isfinite(parameters.smoothness_weight) && parameters.smoothness_weight >= 0 ||
    throw(ArgumentError("smoothness_weight must be finite and nonnegative"))
  isfinite(parameters.channel_damping) && 0 <= parameters.channel_damping <= 1 ||
    throw(ArgumentError("channel_damping must be finite and in [0,1]"))
  length(parameters.data_weight_caps) >= parameters.feedback_updates ||
    throw(ArgumentError("one data-weight cap is required per feedback update"))
  all(cap -> isfinite(cap) && cap >= 0, parameters.data_weight_caps) ||
    throw(ArgumentError("data-weight caps must be finite and nonnegative"))
  isfinite(parameters.posterior_clip) && 0 < parameters.posterior_clip <= _LLR_CLIP ||
    throw(ArgumentError("posterior_clip must be finite and in (0,20]"))
  parameters.folds == 3 ||
    throw(ArgumentError("the registered soft-information cross-fit requires three folds"))
  parameters
end

function _ofdm_bp_feedback_ici_fold(layout::_Layout, k::Integer; folds::Integer=3)
  folds >= 2 || throw(ArgumentError("at least two soft-information folds are required"))
  bin = Int(k)
  bin in layout.pilot_idx && return 0
  tone = findfirst(==(bin), layout.coded_idx)
  tone === nothing ? 0 : mod(tone - 1, Int(folds)) + 1
end

function _ofdm_bp_feedback_ici_geometry(layout::_Layout, N::Integer;
                                        ici_half_width::Integer=1)
  count = Int(N)
  count > 0 || throw(ArgumentError("the FFT grid must be nonempty"))
  ici_half_width in 0:1 ||
    throw(ArgumentError("the ICI half-width must be zero or one"))
  active = Int.(collect(layout.active))
  all(k -> 1 <= k <= count, active) ||
    throw(DimensionMismatch("active carriers lie outside the FFT grid"))
  active_slots = zeros(Int, count)
  for (slot, k) in enumerate(active)
    active_slots[k] == 0 || throw(ArgumentError("active carriers must be unique"))
    active_slots[k] = slot
  end
  offsets = collect(-Int(ici_half_width):Int(ici_half_width))
  neighbor_idx = zeros(Int, length(offsets), count)
  for k in active, (d, offset) in enumerate(offsets)
    q = k + offset
    if 1 <= q <= count && active_slots[q] > 0
      neighbor_idx[d, k] = q
    end
  end
  # Corrections are smoothed only across physically adjacent active bins.  A
  # missing DC/inactive bin therefore breaks the edge, as does the FFT boundary.
  smooth_edges = Tuple{Int,Int}[]
  for k in active
    k < count && active_slots[k+1] > 0 && push!(smooth_edges, (k, k+1))
  end
  (; active, active_slots, offsets, neighbor_idx, smooth_edges)
end

function _ofdm_bp_feedback_ici_problem(layout::_Layout, received, h0;
    likelihood::Symbol, noise_scale::Real, ici_half_width::Integer=1)
  N = length(received)
  length(h0) == N ||
    throw(DimensionMismatch("the pilot response and received grid must have equal length"))
  all(isfinite, received) && all(isfinite, h0) ||
    throw(ArgumentError("finite received carriers and pilot response are required"))
  likelihood in (:legacy, :pilot_variance) ||
    throw(ArgumentError("unsupported feedback likelihood $likelihood"))
  isfinite(noise_scale) && noise_scale > 0 ||
    throw(ArgumentError("noise_scale must be positive and finite"))
  geometry = _ofdm_bp_feedback_ici_geometry(layout, N; ici_half_width)
  K = Int(ici_half_width)
  C0 = zeros(ComplexF64, 2K+1, N)
  C0[K+1, geometry.active] .= ComplexF64.(h0[geometry.active])
  response_power = mean(abs2, @view h0[geometry.active])
  response_floor = max(floatmin(Float64), eps(Float64) * response_power)
  raw_variance = fill(Float64(noise_scale), N)
  if likelihood === :legacy
    for k in geometry.active
      raw_variance[k] = max(floatmin(Float64),
        max(abs2(h0[k]), response_floor) * Float64(noise_scale))
    end
  end
  all(k -> isfinite(raw_variance[k]) && raw_variance[k] > 0, geometry.active) ||
    throw(ArgumentError("carrier-domain noise variances must be positive and finite"))
  data_fold = zeros(Int, N)
  for k in layout.coded_idx
    data_fold[k] = _ofdm_bp_feedback_ici_fold(layout, k)
  end
  (; layout, received=ComplexF64.(received), h0=ComplexF64.(h0),
    likelihood, noise_scale=Float64(noise_scale), ici_half_width=K,
    geometry..., C0, raw_variance, data_fold)
end

function _ofdm_bp_feedback_ici_effective_soft(problem, soft;
    data_weight_cap::Real=1.0, held_fold=nothing, folds::Integer=3)
  N = length(problem.received)
  length(soft.mean) == length(soft.uncertainty) == length(soft.source) ==
    length(soft.pilot) == N ||
    throw(DimensionMismatch("soft-symbol arrays must cover the FFT grid"))
  isfinite(data_weight_cap) && data_weight_cap >= 0 ||
    throw(ArgumentError("data_weight_cap must be finite and nonnegative"))
  folds >= 2 || throw(ArgumentError("at least two soft-information folds are required"))
  held_fold === nothing || 1 <= Int(held_fold) <= folds ||
    throw(ArgumentError("held_fold must identify one soft-information fold"))
  all(isfinite, soft.mean) && all(isfinite, soft.uncertainty) ||
    throw(ArgumentError("soft means and uncertainties must be finite"))

  means = ComplexF64.(soft.mean)
  uncertainty = clamp.(Float64.(soft.uncertainty), 0.0, 1.0)
  source = BitVector(soft.source)
  pilot = BitVector(soft.pilot)
  # The pilots are fixed observations, independent of the decoder state.
  for (k, symbol) in zip(problem.layout.pilot_idx, problem.layout.pilot_syms)
    means[k] = symbol
    uncertainty[k] = 0.0
    source[k] = true
    pilot[k] = true
  end
  # Data positions remain explicit uncertain sources when held out.  Their
  # zero mean and unit uncertainty prevent their soft decision from entering
  # the fit while retaining their expected residual energy.
  for k in problem.layout.coded_idx
    pilot[k] && continue
    source[k] = true
    if held_fold !== nothing && problem.data_fold[k] == Int(held_fold)
      means[k] = 0.0 + 0.0im
      uncertainty[k] = 1.0
    end
  end

  pilot_information = 0.0
  data_information = 0.0
  useful_data = 0
  for k in problem.active
    source[k] || continue
    information = abs2(means[k]) / problem.raw_variance[k]
    if pilot[k]
      pilot_information += information
    else
      data_information += information
      information > 0 && (useful_data += 1)
    end
  end
  data_scale = data_information > 0 && pilot_information > 0 ?
    min(1.0, Float64(data_weight_cap) * pilot_information / data_information) : 0.0
  amplitude_scale = sqrt(data_scale)
  for k in problem.layout.coded_idx
    pilot[k] && continue
    means[k] *= amplitude_scale
    uncertainty[k] = clamp(1.0 - abs2(means[k]), 0.0, 1.0)
  end
  useful_data = data_scale > 0 ? useful_data : 0
  maximum_data_ratio = pilot_information > 0 ?
    data_scale * data_information / pilot_information : 0.0
  (; mean=means, uncertainty, source, pilot, data_scale, useful_data,
    maximum_data_ratio, held_fold=held_fold === nothing ? nothing : Int(held_fold))
end

function _ofdm_bp_feedback_ici_objective_gradient(problem, C, soft;
    data_weight_cap::Real=1.0, held_fold=nothing, folds::Integer=3,
    anchor_weight::Real=4.0, smoothness_weight::Real=0.2)
  size(C) == size(problem.C0) ||
    throw(DimensionMismatch("the fitted response has the wrong shape"))
  all(isfinite, C) || throw(ArgumentError("the fitted response must be finite"))
  isfinite(anchor_weight) && anchor_weight >= 0 ||
    throw(ArgumentError("anchor_weight must be finite and nonnegative"))
  isfinite(smoothness_weight) && smoothness_weight >= 0 ||
    throw(ArgumentError("smoothness_weight must be finite and nonnegative"))
  effective = _ofdm_bp_feedback_ici_effective_soft(problem, soft;
    data_weight_cap, held_fold, folds)
  gradient = zeros(ComplexF64, size(C))
  curvature = zeros(Float64, size(C))
  physical = 0.0
  anchor = 0.0
  smoothness = 0.0

  for k in problem.active
    weight = inv(problem.raw_variance[k])
    prediction = 0.0 + 0.0im
    for d in axes(C, 1)
      q = problem.neighbor_idx[d, k]
      q == 0 && continue
      prediction += C[d, k] * effective.mean[q]
    end
    residual = prediction - problem.received[k]
    expected_variance = 0.0
    for d in axes(C, 1)
      q = problem.neighbor_idx[d, k]
      q == 0 && continue
      coefficient = C[d, k]
      uncertainty = effective.uncertainty[q]
      expected_variance += abs2(coefficient) * uncertainty
      gradient[d, k] += weight *
        (residual * conj(effective.mean[q]) + coefficient * uncertainty)
      curvature[d, k] += weight * (abs2(effective.mean[q]) + uncertainty)
      delta = coefficient - problem.C0[d, k]
      anchor += weight * Float64(anchor_weight) * abs2(delta)
      gradient[d, k] += weight * Float64(anchor_weight) * delta
      curvature[d, k] += weight * Float64(anchor_weight)
    end
    physical += weight * (abs2(residual) + expected_variance)
  end

  for (left, right) in problem.smooth_edges, d in axes(C, 1)
    problem.neighbor_idx[d, left] > 0 && problem.neighbor_idx[d, right] > 0 || continue
    correction_left = C[d, left] - problem.C0[d, left]
    correction_right = C[d, right] - problem.C0[d, right]
    delta = correction_right - correction_left
    weight = Float64(smoothness_weight) *
      0.5 * (inv(problem.raw_variance[left]) + inv(problem.raw_variance[right]))
    smoothness += weight * abs2(delta)
    gradient[d, right] += weight * delta
    gradient[d, left] -= weight * delta
    curvature[d, right] += weight
    curvature[d, left] += weight
  end
  terms = (; physical, anchor, smoothness)
  (; loss=sum(values(terms)), gradient, curvature, terms, effective_soft=effective)
end

function _ofdm_bp_feedback_ici_fit(problem, initial_C, soft;
    data_weight_cap::Real, held_fold=nothing,
    parameters=_ofdm_bp_feedback_ici_parameters())
  parameters = _validate_ofdm_bp_feedback_ici_parameters(parameters)
  parameters.ici_half_width == problem.ici_half_width ||
    throw(ArgumentError("the problem and fit use different ICI half-widths"))
  size(initial_C) == size(problem.C0) ||
    throw(DimensionMismatch("the initial response has the wrong shape"))
  C = ComplexF64.(initial_C)
  for k in axes(C, 2), d in axes(C, 1)
    problem.neighbor_idx[d, k] == 0 && (C[d, k] = 0.0 + 0.0im)
  end
  initial = copy(C)
  current = _ofdm_bp_feedback_ici_objective_gradient(problem, C, soft;
    data_weight_cap, held_fold, folds=parameters.folds,
    anchor_weight=parameters.anchor_weight,
    smoothness_weight=parameters.smoothness_weight)
  objective_history = [current.loss]
  step_sizes = Float64[]
  directional_derivatives = Float64[]
  status = :steps_completed
  for _ in 1:parameters.channel_steps
    direction = zeros(ComplexF64, size(C))
    for k in problem.active, d in axes(C, 1)
      problem.neighbor_idx[d, k] == 0 && continue
      direction[d, k] = -current.gradient[d, k] /
        max(current.curvature[d, k], eps(Float64))
    end
    derivative = 2real(dot(current.gradient, direction))
    if !isfinite(derivative) || derivative >= -eps(Float64)
      status = :stationary
      break
    end
    accepted = false
    for backtrack in 0:parameters.maximum_backtracks
      step = parameters.channel_step_size * 0.5^backtrack
      trial_C = C + step * direction
      trial = _ofdm_bp_feedback_ici_objective_gradient(problem, trial_C, soft;
        data_weight_cap, held_fold, folds=parameters.folds,
        anchor_weight=parameters.anchor_weight,
        smoothness_weight=parameters.smoothness_weight)
      if isfinite(trial.loss) && trial.loss < current.loss
        push!(directional_derivatives, derivative)
        push!(step_sizes, step)
        C = trial_C
        current = trial
        push!(objective_history, current.loss)
        accepted = true
        break
      end
    end
    if !accepted
      status = :line_search_stalled
      break
    end
  end

  response = initial + parameters.channel_damping * (C - initial)
  final = _ofdm_bp_feedback_ici_objective_gradient(problem, response, soft;
    data_weight_cap, held_fold, folds=parameters.folds,
    anchor_weight=parameters.anchor_weight,
    smoothness_weight=parameters.smoothness_weight)
  change = isempty(problem.active) ? 0.0 :
    norm(response - initial) / sqrt(length(problem.active) * size(response, 1))
  trace = (; held_fold=held_fold === nothing ? nothing : Int(held_fold),
    initial_objective=first(objective_history), fitted_objective=current.loss,
    final_objective=final.loss, objective_history, step_sizes,
    directional_derivatives, accepted_steps=length(step_sizes),
    steps_requested=parameters.channel_steps, status, response_change=change,
    data_scale=final.effective_soft.data_scale,
    useful_data=final.effective_soft.useful_data,
    maximum_data_ratio=final.effective_soft.maximum_data_ratio)
  (; response, trace, effective_soft=final.effective_soft)
end

function _ofdm_bp_feedback_ici_crossfit(problem, initial_responses, soft;
    data_weight_cap::Real, parameters=_ofdm_bp_feedback_ici_parameters())
  parameters = _validate_ofdm_bp_feedback_ici_parameters(parameters)
  length(initial_responses) == parameters.folds ||
    throw(DimensionMismatch("one initial response is required per soft-information fold"))
  responses = Vector{Matrix{ComplexF64}}(undef, parameters.folds)
  traces = Vector{Any}(undef, parameters.folds)
  useful_data = 0
  maximum_data_ratio = 0.0
  squared_change = 0.0
  for fold in 1:parameters.folds
    fitted = _ofdm_bp_feedback_ici_fit(problem, initial_responses[fold], soft;
      data_weight_cap, held_fold=fold, parameters)
    responses[fold] = fitted.response
    traces[fold] = fitted.trace
    useful_data += fitted.trace.useful_data
    maximum_data_ratio = max(maximum_data_ratio, fitted.trace.maximum_data_ratio)
    squared_change += fitted.trace.response_change^2
  end
  change = sqrt(squared_change / parameters.folds)
  (; responses, traces, change, useful_data, maximum_data_ratio)
end

function _ofdm_bp_feedback_ici_channel_metrics(m::Modulation, code::_Code,
    problems, responses_by_symbol, soft_by_symbol; folds::Integer=3)
  length(problems) == length(responses_by_symbol) == length(soft_by_symbol) > 0 ||
    throw(DimensionMismatch("one problem, fitted response, and soft grid is required per symbol"))
  metrics = zeros(Float64, code.n)
  assigned = falses(code.n)
  for symbol in eachindex(problems)
    problem = problems[symbol]
    responses = responses_by_symbol[symbol]
    soft = soft_by_symbol[symbol]
    length(responses) == folds ||
      throw(DimensionMismatch("one fitted response is required per soft-information fold"))
    length(soft.mean) == length(problem.received) ||
      throw(DimensionMismatch("the interference soft grid has the wrong length"))
    for (tone, q) in enumerate(problem.layout.coded_idx)
      fold = problem.data_fold[q]
      # Before-encoding pilot tones retain coded-bit coordinates. Their known
      # symbol enters every fit, so use one deterministic fold for them. Only
      # unknown data targets require held-out fold selection.
      fold == 0 && (fold = 1)
      C = responses[fold]
      size(C) == size(problem.C0) ||
        throw(DimensionMismatch("a fold response has the wrong shape"))
      sufficient = 0.0 + 0.0im
      for k in problem.active, target in axes(C, 1)
        problem.neighbor_idx[target, k] == q || continue
        coefficient = C[target, k]
        iszero(coefficient) && continue
        residual = problem.received[k]
        variance = problem.raw_variance[k]
        for d in axes(C, 1)
          neighbor = problem.neighbor_idx[d, k]
          (neighbor == 0 || neighbor == q) && continue
          interference = C[d, k]
          residual -= interference * soft.mean[neighbor]
          variance += abs2(interference) *
            clamp(Float64(soft.uncertainty[neighbor]), 0.0, 1.0)
        end
        variance = max(variance, floatmin(Float64))
        sufficient += conj(coefficient) * residual / variance
      end
      factor = problem.likelihood === :legacy ? 2.0 : 2sqrt(2.0)
      value = -factor * sufficient
      for coordinate in 1:2
        bit = problem.layout.bit_indices[coordinate, tone]
        if bit == 0 && coordinate == 2 && m.ldpc_scope === :block &&
            isodd(code.n) && tone == length(problem.layout.coded_idx)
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
  all(isfinite, metrics) || throw(ArgumentError("ICI channel metrics must be finite"))
  metrics
end

function _ofdm_bp_feedback_ici_cold_pass(m::Modulation, code::_Code, metrics,
                                         iterations::Integer)
  1 <= iterations <= 1000 || throw(ArgumentError("invalid cold-decoder iteration limit"))
  saved = m.bp_iterations
  try
    m.bp_iterations = Int(iterations)
    _ofdm_bp_feedback_conformance_pass(m, code, metrics)
  finally
    m.bp_iterations = saved
  end
end

function _ofdm_bp_feedback_ici_validate_candidate(m::Modulation, code::_Code,
    layouts, observations, payload_nbits, parameters)
  m.mode === _MODE_STANDARD ||
    throw(ArgumentError("the ICI feedback control requires Standard mode"))
  m.ldpc_scope === :frame ||
    throw(ArgumentError("the ICI feedback control requires frame-wide LDPC"))
  m.frame_crc_bits == 16 ||
    throw(ArgumentError("the ICI feedback control requires CRC-16"))
  m.bpc == 2 || throw(ArgumentError("the ICI feedback control requires QPSK"))
  m.bp_iterations == parameters.bp_iterations || throw(ArgumentError(
    "modulation BP limit must equal the control's eight-iteration limit"))
  bits = _positive_nbits(payload_nbits)
  _require_frame_payload(m, bits)
  length(layouts) == length(observations) > 0 ||
    throw(DimensionMismatch("one observation is required per OFDM symbol"))
  bits
end

function _ofdm_bp_feedback_ici_problems(front, layouts, parameters)
  [_ofdm_bp_feedback_ici_problem(layouts[symbol], front.carriers[symbol],
      front.responses[symbol]; likelihood=front.likelihood,
      noise_scale=front.scales[symbol],
      ici_half_width=parameters.ici_half_width)
   for symbol in eachindex(layouts)]
end

function _ofdm_bp_feedback_ici_fixed_candidate(m::Modulation, code::_Code,
    layouts, observations; payload_nbits,
    parameters=_ofdm_bp_feedback_ici_parameters())
  parameters = _validate_ofdm_bp_feedback_ici_parameters(parameters)
  payload_nbits = _ofdm_bp_feedback_ici_validate_candidate(m, code, layouts,
    observations, payload_nbits, parameters)
  front = _ofdm_bp_feedback_round0_frontend(m, code, layouts, observations)
  problems = _ofdm_bp_feedback_ici_problems(front, layouts, parameters)
  pilot_soft = _ofdm_bp_feedback_soft_symbols(m, layouts, zeros(Float64, code.n))
  responses = Vector{Vector{Matrix{ComplexF64}}}(undef, length(problems))
  fit_traces = Vector{Any}(undef, length(problems))
  for symbol in eachindex(problems)
    fitted = _ofdm_bp_feedback_ici_fit(problems[symbol], problems[symbol].C0,
      pilot_soft[symbol]; data_weight_cap=0.0, held_fold=nothing, parameters)
    responses[symbol] = [copy(fitted.response) for _ in 1:parameters.folds]
    fit_traces[symbol] = fitted.trace
  end
  metrics = _ofdm_bp_feedback_ici_channel_metrics(m, code, problems, responses,
    pilot_soft; folds=parameters.folds)
  pass = _ofdm_bp_feedback_ici_cold_pass(m, code, metrics, 32)
  record = _ofdm_bp_feedback_round_record(m, code, 1, metrics, pass, payload_nbits;
    iterations=pass.bp.iterations, channel_change=sqrt(mean(
      trace.response_change^2 for trace in fit_traces)),
    llr_change=sqrt(mean(abs2, metrics - front.metrics)), data_weight_cap=0.0)
  record = merge(record, (; fit_traces))
  (; selected_lpost_metric=record.lpost_metric,
    guarded_lpost_metric=record.lpost_metric, raw_lpost_metric=record.lpost_metric,
    round0_lpost_metric=nothing, selected_metrics=metrics, guarded_metrics=metrics,
    raw_metrics=metrics, round0_metrics=front.metrics, selected_round=1,
    guarded_round=1, selected_reason=:fixed_response_cold_bp32,
    guarded_reason=:fixed_response_cold_bp32, rounds=[record], decoder_calls=1,
    decoder_iterations=record.iterations, decoder_iteration_budget=32,
    likelihood=front.likelihood, initial_scales=front.scales,
    final_scales=front.scales, pilot_mse=front.pilot_mse,
    round0_responses=front.responses, raw_responses=responses, fit_traces,
    parameters)
end

function _ofdm_bp_feedback_ici_candidate(m::Modulation, code::_Code, layouts,
    observations; payload_nbits,
    parameters=_ofdm_bp_feedback_ici_parameters())
  parameters = _validate_ofdm_bp_feedback_ici_parameters(parameters)
  if parameters.ici_half_width == 0
    conformance = _ofdm_bp_feedback_conformance_parameters(
      feedback_updates=parameters.feedback_updates,
      bp_iterations=parameters.bp_iterations,
      channel_damping=parameters.channel_damping,
      smoothing_radius=16,
      anchor_weight=1.0,
      data_weight_caps=parameters.data_weight_caps,
      posterior_clip=parameters.posterior_clip)
    return _ofdm_bp_feedback_conformance_candidate(m, code, layouts, observations;
      payload_nbits, parameters=conformance)
  end
  payload_nbits = _ofdm_bp_feedback_ici_validate_candidate(m, code, layouts,
    observations, payload_nbits, parameters)
  front = _ofdm_bp_feedback_round0_frontend(m, code, layouts, observations)
  round0_pass = _ofdm_bp_feedback_conformance_pass(m, code, front.metrics)
  round0_record = _ofdm_bp_feedback_round_record(m, code, 0, front.metrics,
    round0_pass, payload_nbits; iterations=round0_pass.bp.iterations,
    channel_change=0.0, llr_change=0.0, data_weight_cap=0.0)
  rounds = [merge(round0_record, (; likelihood_scales=copy(front.scales),
    fit_traces=Any[]))]
  problems = _ofdm_bp_feedback_ici_problems(front, layouts, parameters)
  responses = [[copy(problem.C0) for _ in 1:parameters.folds]
               for problem in problems]
  previous_metrics = front.metrics
  previous_pass = round0_pass

  if !rounds[1].strict
    for update in 1:parameters.feedback_updates
      posterior = clamp.(previous_pass.posterior,
        -parameters.posterior_clip, parameters.posterior_clip)
      extrinsic = clamp.(previous_pass.extrinsic,
        -parameters.posterior_clip, parameters.posterior_clip)
      fit_soft = _ofdm_bp_feedback_soft_symbols(m, layouts, posterior)
      interference_soft = _ofdm_bp_feedback_soft_symbols(m, layouts, extrinsic)
      revised = Vector{Vector{Matrix{ComplexF64}}}(undef, length(problems))
      fit_traces = Vector{Any}(undef, length(problems))
      squared_change = 0.0
      useful_data = 0
      maximum_data_ratio = 0.0
      cap = parameters.data_weight_caps[update]
      for symbol in eachindex(problems)
        fitted = _ofdm_bp_feedback_ici_crossfit(problems[symbol], responses[symbol],
          fit_soft[symbol]; data_weight_cap=cap, parameters)
        revised[symbol] = fitted.responses
        fit_traces[symbol] = fitted.traces
        squared_change += fitted.change^2
        useful_data += fitted.useful_data
        maximum_data_ratio = max(maximum_data_ratio, fitted.maximum_data_ratio)
      end
      channel_change = sqrt(squared_change / length(problems))
      metrics = _ofdm_bp_feedback_ici_channel_metrics(m, code, problems, revised,
        interference_soft; folds=parameters.folds)
      llr_change = sqrt(mean(abs2, metrics - previous_metrics))
      pass = _ofdm_bp_feedback_conformance_pass(m, code, metrics; continuation=true)
      record = _ofdm_bp_feedback_round_record(m, code, update, metrics, pass,
        payload_nbits; iterations=pass.bp.iterations, channel_change, llr_change,
        data_weight_cap=cap, useful_data,
        maximum_data_ratio=maximum_data_ratio)
      push!(rounds, merge(record, (; likelihood_scales=copy(front.scales),
        fit_traces)))
      responses = revised
      previous_metrics = metrics
      previous_pass = pass
      rounds[end].strict && break
    end
  end

  selected_index = _ofdm_bp_feedback_conformance_selected_index(rounds)
  selected = rounds[selected_index]
  raw = last(rounds)
  reason = selected.strict ?
    (selected.round == 0 ? :round0_strict : :strict_acceptance) :
    (selected.round == 0 ? :round0_minimum_syndrome : :minimum_syndrome_weight)
  decoder_iterations = sum(record.iterations for record in rounds)
  decoder_calls = length(rounds)
  decoder_calls <= 4 && decoder_iterations <= 4 * parameters.bp_iterations ||
    error("ICI feedback decoder budget exceeded")
  (; selected_lpost_metric=selected.lpost_metric,
    guarded_lpost_metric=selected.lpost_metric,
    raw_lpost_metric=raw.lpost_metric,
    round0_lpost_metric=first(rounds).lpost_metric,
    selected_metrics=selected.metrics, guarded_metrics=selected.metrics,
    raw_metrics=raw.metrics, round0_metrics=first(rounds).metrics,
    selected_round=selected.round, guarded_round=selected.round,
    selected_reason=reason, guarded_reason=reason, rounds, decoder_calls,
    decoder_iterations, decoder_iteration_budget=decoder_calls * parameters.bp_iterations,
    likelihood=front.likelihood, initial_scales=front.scales,
    final_scales=front.scales, pilot_mse=front.pilot_mse,
    round0_responses=front.responses, raw_responses=responses, parameters)
end
