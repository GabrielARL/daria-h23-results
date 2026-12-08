# Shared symbol and parity mathematics for the joint receivers.
# The physical channel response and the LDPC parity-check matrix are separate:
# `code.H` is used only through `code.check_vars` in the parity penalty.

function _joint_problem(m::Modulation, code::_Code, layout::_Layout,
                        observations; ici_half_width::Integer=m.joint_ici_half_width,
                        frame_slice::Bool=false)
  N = Int(m.nc)
  size(observations) == (m.partial_fft_parts, N) ||
    throw(DimensionMismatch("joint observations must have one row per partial FFT and one column per carrier"))
  all(isfinite, observations) ||
    throw(ArgumentError("joint observations must be finite"))
  0 <= ici_half_width < N ||
    throw(ArgumentError("ICI half-width must lie between zero and N-1"))
  nt = frame_slice ? length(layout.coded_idx) : _ndata_tones(m, code.n)
  nt <= length(layout.coded_idx) ||
    throw(DimensionMismatch("the code does not fit the carrier layout"))
  active_slots = zeros(Int, N)
  symbol_slots = zeros(Int, N)
  fixed_symbols = zeros(ComplexF64, N)
  for (slot, k) in enumerate(layout.active)
    active_slots[k] = slot
    fixed_symbols[k] = m.pilot_placement === :before_encoding ? zero(ComplexF64) : one(ComplexF64)
  end
  for (slot, k) in enumerate(@view layout.coded_idx[1:nt])
    symbol_slots[k] = slot
    fixed_symbols[k] = zero(ComplexF64)
  end
  for (k, pilot) in zip(layout.pilot_idx, layout.pilot_syms)
    fixed_symbols[k] = pilot
  end
  inner_mask = falses(code.n)
  inner_bits = falses(code.n)
  for position in _message_pilot_positions(m, code.k)
    bit = code.invperm[code.n - code.k + position]
    inner_mask[bit] = true
    inner_bits[bit] = _known_inner_bit(m, position)
  end
  offsets = collect(-Int(ici_half_width):Int(ici_half_width))
  neighbors = zeros(Int, length(offsets), N)
  for k in layout.active, (d, offset) in enumerate(offsets)
    q = k + offset
    if 1 <= q <= N && active_slots[q] > 0
      neighbors[d, k] = q
    end
  end
  full_fft = _sum_branches(observations)
  pilot_response = full_fft[layout.pilot_idx] ./ layout.pilot_syms
  pilot_positions = layout.active_rank[layout.pilot_idx]
  h0 = ComplexF64[
    _interp_response(pilot_positions, pilot_response, layout.active_rank[k])
    for k in layout.active
  ]
  observation_scale = max(mean(abs2, h0), eps(Float64))
  weights = (data=1.0, pilot=2.0, combiner_anchor=0.02,
             channel_anchor=0.02, smoothness=0.02,
             observation=1.0, response=0.002, parity=m.joint_parity_weight)
  if receiver_profile(m) === _MODE_RECEIVER5
    weights = merge(weights, (tie=1.0, combiner_regularization=0.02))
  end
  # Smooth only consecutive physical bins. Never connect across nulled DC or
  # an inactive gap, nor wrap the last FFT index around to the first one.
  smooth_edges = Tuple{Int,Int}[]
  for k in layout.active
    k < N && active_slots[k+1] > 0 &&
      push!(smooth_edges, (active_slots[k], active_slots[k+1]))
  end
  (; m, code, layout, mode=receiver_profile(m), observations=ComplexF64.(observations),
     active=copy(layout.active), active_slots, symbol_slots, fixed_symbols,
     pilot_idx=copy(layout.pilot_idx), data_idx=copy(layout.coded_idx[1:nt]),
     bit_indices=copy(layout.bit_indices[:, 1:nt]),
     filler_idx=m.pilot_placement === :before_encoding ? Int[] : copy(layout.data_idx[nt+1:end]),
     band_ids=copy(layout.band_ids), nbands=length(layout.bands),
     nbits=code.n, bpc=_bpc(m), inner_mask, inner_bits,
     fixed_mask=inner_mask, fixed_bits=inner_bits,
     parity_sets=frame_slice ? Vector{Int}[] : code.check_vars,
     ici_half_width=Int(ici_half_width),
     offsets, neighbor_idx=neighbors, full_fft, h0,
     W0=ones(ComplexF64, m.partial_fft_parts), observation_scale,
     weights, smooth_edges)
end

function _joint_symbols(problem, z::AbstractVector{<:Real})
  length(z) == problem.nbits ||
    throw(DimensionMismatch("one joint logit is required per coded bit"))
  all(isfinite, z) || throw(ArgumentError("joint logits must be finite"))
  bipolar = Vector{Float64}(undef, problem.nbits)
  derivative = zeros(Float64, problem.nbits)
  for i in eachindex(z)
    if problem.inner_mask[i]
      bipolar[i] = _pm(problem.inner_bits[i])
    else
      bipolar[i] = tanh(0.5 * z[i])
      derivative[i] = 0.5 * (1.0 - bipolar[i]^2)
    end
  end
  symbols = copy(problem.fixed_symbols)
  for (tone, k) in enumerate(problem.data_idx)
    i = problem.bit_indices[1, tone]
    if problem.bpc == 1
      symbols[k] = ComplexF64(bipolar[i], 0.0)
    else
      j = problem.bit_indices[2, tone]
      # An unpaired final QPSK coordinate is the fixed transmitted zero bit.
      q = 0 < j <= length(bipolar) ? bipolar[j] : 1.0
      symbols[k] = ComplexF64(bipolar[i], q) / sqrt(2.0)
    end
  end
  (; symbols, bipolar, derivative)
end

function _joint_parity(bipolar::AbstractVector{<:Real}, parity_sets)
  all(isfinite, bipolar) || throw(ArgumentError("parity values must be finite"))
  grad = zeros(Float64, length(bipolar))
  count = length(parity_sets)
  count == 0 && return (loss=0.0, gradient=grad)
  scale = 1.0 / count
  loss = 0.0
  prefix = Vector{Float64}(undef, maximum(length, parity_sets; init=0))
  for check in parity_sets
    product = 1.0
    for (position, bit) in enumerate(check)
      1 <= bit <= length(bipolar) ||
        throw(ArgumentError("parity index lies outside the codeword"))
      prefix[position] = product
      product *= bipolar[bit]
    end
    residual = 1.0 - product
    loss += scale * residual^2
    factor = -2.0 * scale * residual
    suffix = 1.0
    for position in length(check):-1:1
      bit = check[position]
      grad[bit] += factor * prefix[position] * suffix
      suffix *= bipolar[bit]
    end
  end
  # Products excluding each bit handle zeros exactly, with no division and
  # no clipped-product derivative that differs from the reported objective.
  (; loss, gradient=grad)
end

function _joint_logit_gradient(problem, relaxation, symbol_gradient,
                               parity_gradient, parity_weight::Real)
  gz = Float64(parity_weight) .* parity_gradient .* relaxation.derivative
  for (tone, k) in enumerate(problem.data_idx)
    i = problem.bit_indices[1, tone]
    if problem.bpc == 1
      gz[i] += 2real(symbol_gradient[k]) * relaxation.derivative[i]
    else
      gz[i] += sqrt(2.0) * real(symbol_gradient[k]) * relaxation.derivative[i]
      j = problem.bit_indices[2, tone]
      if 0 < j <= problem.nbits
        gz[j] += sqrt(2.0) * imag(symbol_gradient[k]) * relaxation.derivative[j]
      end
    end
  end
  gz
end

_joint_parity_loss_gradient(checks, bipolar::AbstractVector{<:Real}) =
  _joint_parity(bipolar, checks)

function _joint_initial_state(m::Modulation, code::_Code, layout::_Layout, problem;
                              initial_logits=nothing)
  z = if initial_logits === nothing
    equalized = _residual_pilot_equalize(m, layout, copy(problem.full_fft))
    metrics, _ = _channel_metrics_from_equalized(m, code.n, layout, equalized)
    clamp.(-metrics, -m.joint_logit_clip, m.joint_logit_clip)
  else
    length(initial_logits) == code.n && all(isfinite, initial_logits) ||
      throw(ArgumentError("initial frame logits must be finite and cover the entire codeword"))
    clamp.(Float64.(initial_logits), -m.joint_logit_clip, m.joint_logit_clip)
  end
  for i in eachindex(z)
    problem.inner_mask[i] &&
      (z[i] = _pm(problem.inner_bits[i]) * m.joint_logit_clip)
  end
  if problem.mode === _MODE_RECEIVER3
    return (W=copy(problem.W0), h=copy(problem.h0), z=z)
  elseif problem.mode in (_MODE_RECEIVER4, _MODE_RECEIVER5)
    relaxation = _joint_symbols(problem, z)
    P = size(problem.observations, 1)
    D = length(problem.offsets)
    C = zeros(ComplexF64, P, problem.nbands, D)
    # This ridge initialization conditions only on pilot-estimated soft
    # symbols. No transmitted payload or decoder result is consulted.
    ridge = problem.weights.response * length(problem.active) / (problem.nbands * D)
    for (band, carriers) in enumerate(layout.bands)
      A = zeros(ComplexF64, length(carriers), D)
      for (row, k) in enumerate(carriers), d in 1:D
        q = problem.neighbor_idx[d, k]
        q > 0 && (A[row, d] = relaxation.symbols[q])
      end
      gram = A' * A + max(ridge, eps(Float64)) * I
      for p in 1:P
        C[p, band, :] = gram \ (A' * problem.observations[p, carriers])
      end
    end
    if problem.mode === _MODE_RECEIVER5
      # C supplies only the initial W. Every later W update is independent
      # analytic descent in the joint W,C,z objective.
      W = _joint_derived_weights(problem, (; C, z))
      return (; W, C, z)
    end
    return (; C, z)
  end
  throw(ArgumentError("joint initialization requires receiver3, receiver4, or receiver5"))
end

_joint_state_names(mode) = mode === _MODE_RECEIVER3 ? (:W, :h, :z) :
  mode === _MODE_RECEIVER5 ? (:W, :C, :z) : (:C, :z)

function _joint_validate_state(problem, state)
  problem.mode in _JOINT_MODES ||
    throw(ArgumentError("joint objectives require receiver3, receiver4, or receiver5"))
  names = _joint_state_names(problem.mode)
  keys(state) == names || throw(ArgumentError("joint state fields must be $names"))
  all(value -> all(isfinite, value), values(state)) ||
    throw(ArgumentError("joint state must be finite"))
  length(state.z) == problem.nbits ||
    throw(DimensionMismatch("joint state has the wrong number of logits"))
  P = size(problem.observations, 1)
  if problem.mode === _MODE_RECEIVER3
    size(state.W) == (P,) && size(state.h) == (length(problem.active),) ||
      throw(DimensionMismatch("receiver3 needs one global P-vector and one diagonal gain per active carrier"))
  else
    size(state.C) == (P, problem.nbands, length(problem.offsets)) ||
      throw(DimensionMismatch("joint C must have dimensions views by bands by ICI offsets"))
    if problem.mode === _MODE_RECEIVER5
      size(state.W) == (P, problem.nbands) ||
        throw(DimensionMismatch("receiver5 W must have dimensions views by bands"))
    end
  end
  nothing
end

function _joint_objective_gradient(problem, state)
  hasproperty(problem, :symbol_problems) &&
    return _joint_frame_objective_gradient(problem, state)
  _joint_validate_state(problem, state)
  relaxation = _joint_symbols(problem, state.z)
  parity = isempty(problem.parity_sets) ?
    (loss=0.0, gradient=zeros(Float64, problem.nbits)) :
    _joint_parity(relaxation.bipolar, problem.parity_sets)
  symbol_gradient = zeros(ComplexF64, length(relaxation.symbols))
  w = problem.weights
  scale = problem.observation_scale
  P = size(problem.observations, 1)
  if problem.mode === _MODE_RECEIVER3
    gW = zero(state.W)
    gh = zero(state.h)
    data_loss = 0.0
    pilot_loss = 0.0
    # All nonpilot active carriers participate, including fixed filler tones.
    nonpilots = length(problem.active) - length(problem.pilot_idx)
    pilot_mask = falses(length(relaxation.symbols))
    pilot_mask[problem.pilot_idx] .= true
    for (slot, k) in enumerate(problem.active)
      combined = dot(state.W, @view problem.observations[:, k])
      residual = combined - state.h[slot] * relaxation.symbols[k]
      a = pilot_mask[k] ? w.pilot / (max(length(problem.pilot_idx), 1) * scale) :
                          w.data / (max(nonpilots, 1) * scale)
      if pilot_mask[k]
        pilot_loss += a * abs2(residual)
      else
        data_loss += a * abs2(residual)
      end
      for p in 1:P
        gW[p] += a * problem.observations[p, k] * conj(residual)
      end
      gh[slot] -= a * residual * conj(relaxation.symbols[k])
      symbol_gradient[k] -= a * conj(state.h[slot]) * residual
    end
    dW = state.W - problem.W0
    dh = state.h - problem.h0
    aW = w.combiner_anchor / length(state.W)
    ah = w.channel_anchor / (length(state.h) * scale)
    combiner_loss = aW * sum(abs2, dW)
    channel_loss = ah * sum(abs2, dh)
    gW .+= aW .* dW
    gh .+= ah .* dh
    smoothness_loss = 0.0
    as = w.smoothness / (max(length(problem.smooth_edges), 1) * scale)
    for (left, right) in problem.smooth_edges
      delta = dh[right] - dh[left]
      smoothness_loss += as * abs2(delta)
      gh[right] += as * delta
      gh[left] -= as * delta
    end
    gz = _joint_logit_gradient(problem, relaxation, symbol_gradient,
                               parity.gradient, w.parity)
    terms = (data=data_loss, pilot=pilot_loss,
             combiner_anchor=combiner_loss, channel_anchor=channel_loss,
             smoothness=smoothness_loss, parity=w.parity * parity.loss)
    return (loss=sum(values(terms)), gradient=(W=gW, h=gh, z=gz), terms=terms)
  end

  problem.mode === _MODE_RECEIVER5 &&
    return _joint_wcz_objective_gradient(problem, state, relaxation, parity, symbol_gradient)
  _joint_response_objective_gradient(problem, state, relaxation, parity, symbol_gradient)
end

function _joint_response_objective_gradient(problem, state, relaxation, parity, symbol_gradient)
  w, scale = problem.weights, problem.observation_scale
  P = size(problem.observations, 1)
  gC = zero(state.C)
  observation_loss = 0.0
  a = w.observation / (P * length(problem.active) * scale)
  for k in problem.active
    band = problem.band_ids[k]
    for p in 1:P
      prediction = zero(ComplexF64)
      for d in eachindex(problem.offsets)
        q = problem.neighbor_idx[d, k]
        q > 0 && (prediction += state.C[p, band, d] * relaxation.symbols[q])
      end
      residual = prediction - problem.observations[p, k]
      observation_loss += a * abs2(residual)
      for d in eachindex(problem.offsets)
        q = problem.neighbor_idx[d, k]
        if q > 0
          gC[p, band, d] += a * residual * conj(relaxation.symbols[q])
          symbol_gradient[q] += a * conj(state.C[p, band, d]) * residual
        end
      end
    end
  end
  aC = w.response / (length(state.C) * scale)
  response_loss = aC * sum(abs2, state.C)
  gC .+= aC .* state.C
  gz = _joint_logit_gradient(problem, relaxation, symbol_gradient,
                             parity.gradient, w.parity)
  terms = (observation=observation_loss, response=response_loss,
           parity=w.parity * parity.loss)
  (loss=sum(values(terms)), gradient=(C=gC, z=gz), terms=terms)
end

# One frame has a single codeword and independent physical parameters for each
# OFDM symbol. Global codeword indices are retained in every local symbol map.
# Local objectives have no parity checks; the complete code's penalty is added
# once after averaging the physical losses across symbols.
function _joint_frame_problem(m::Modulation, code::_Code, layouts, observations)
  length(layouts) == length(observations) > 0 ||
    throw(DimensionMismatch("frame joint observations require one matrix per OFDM layout"))
  m.pilot_placement in (:before_encoding, :outer_comb) ||
    throw(ArgumentError("unknown frame pilot placement"))
  symbol_problems = [_joint_problem(m, code, layout, observation; frame_slice=true)
                     for (layout, observation) in zip(layouts, observations)]
  first_problem = first(symbol_problems)
  all(problem -> problem.active == first_problem.active &&
        problem.band_ids == first_problem.band_ids &&
        problem.inner_mask == first_problem.inner_mask &&
        problem.inner_bits == first_problem.inner_bits, symbol_problems) ||
    throw(ArgumentError("frame layouts must share carrier geometry and global known-bit masks"))
  bit_symbol = zeros(Int, code.n)
  for (symbol, problem) in enumerate(symbol_problems), bit in problem.bit_indices
    1 <= bit <= code.n || throw(ArgumentError("frame mapping contains a non-codeword coordinate"))
    bit_symbol[bit] == 0 || throw(ArgumentError("frame mapping repeats a codeword bit"))
    bit_symbol[bit] = symbol
  end
  all(>(0), bit_symbol) || throw(ArgumentError("frame mapping omits codeword bits"))
  cross_symbol_checks = count(code.check_vars) do check
    !isempty(check) && any(bit -> bit_symbol[bit] != bit_symbol[first(check)], check)
  end
  (; m, code, mode=receiver_profile(m), symbol_problems, nbits=code.n,
     ofdm_symbols=length(symbol_problems), inner_mask=first_problem.inner_mask,
     inner_bits=first_problem.inner_bits, parity_sets=code.check_vars,
     ici_half_width=first_problem.ici_half_width, weights=first_problem.weights,
     observation_scale=mean(problem.observation_scale for problem in symbol_problems),
     bit_symbol, cross_symbol_checks)
end

function _joint_frame_initial_state(m::Modulation, code::_Code, layouts, problem)
  equalized = [_residual_pilot_equalize(m, layout, copy(local_problem.full_fft))
               for (layout, local_problem) in zip(layouts, problem.symbol_problems)]
  metrics, _ = _frame_channel_metrics_from_equalized(m, code, layouts, equalized)
  z = clamp.(-metrics, -m.joint_logit_clip, m.joint_logit_clip)
  z[problem.inner_mask] .= _pm.(problem.inner_bits[problem.inner_mask]) .* m.joint_logit_clip
  states = [_joint_initial_state(m, code, layout, local_problem; initial_logits=z)
            for (layout, local_problem) in zip(layouts, problem.symbol_problems)]
  if problem.mode === _MODE_RECEIVER3
    return (W=hcat((state.W for state in states)...),
            h=hcat((state.h for state in states)...), z=z)
  elseif problem.mode === _MODE_RECEIVER5
    return (W=cat((state.W for state in states)...; dims=3),
            C=cat((state.C for state in states)...; dims=4), z=z)
  end
  (C=cat((state.C for state in states)...; dims=4), z=z)
end

function _joint_frame_symbol_state(problem, state, symbol::Integer)
  if problem.mode === _MODE_RECEIVER3
    return (W=view(state.W, :, symbol), h=view(state.h, :, symbol), z=state.z)
  elseif problem.mode === _MODE_RECEIVER5
    return (W=view(state.W, :, :, symbol), C=view(state.C, :, :, :, symbol), z=state.z)
  end
  (C=view(state.C, :, :, :, symbol), z=state.z)
end

function _joint_frame_validate_state(problem, state)
  problem.mode in _JOINT_MODES || throw(ArgumentError("invalid joint frame mode"))
  names = _joint_state_names(problem.mode)
  keys(state) == names || throw(ArgumentError("joint frame state fields must be $names"))
  length(state.z) == problem.nbits && all(value -> all(isfinite, value), values(state)) ||
    throw(ArgumentError("joint frame state must be finite and cover the complete codeword"))
  local_problem = first(problem.symbol_problems)
  P, S = size(local_problem.observations, 1), problem.ofdm_symbols
  if problem.mode === _MODE_RECEIVER3
    size(state.W) == (P, S) && size(state.h) == (length(local_problem.active), S) ||
      throw(DimensionMismatch("frame receiver3 needs one combiner and diagonal response per symbol"))
  else
    size(state.C) == (P, local_problem.nbands, length(local_problem.offsets), S) ||
      throw(DimensionMismatch("frame C dimensions must be views by bands by offsets by symbols"))
    if problem.mode === _MODE_RECEIVER5
      size(state.W) == (P, local_problem.nbands, S) ||
        throw(DimensionMismatch("frame receiver5 W must have dimensions views by bands by symbols"))
    end
  end
  nothing
end

function _joint_frame_objective_gradient(problem, state)
  _joint_frame_validate_state(problem, state)
  S = problem.ofdm_symbols
  evaluations = [_joint_objective_gradient(local_problem,
                   _joint_frame_symbol_state(problem, state, symbol))
                 for (symbol, local_problem) in enumerate(problem.symbol_problems)]
  relaxation = _joint_symbols(first(problem.symbol_problems), state.z)
  parity = _joint_parity(relaxation.bipolar, problem.parity_sets)
  gz = zeros(Float64, problem.nbits)
  for evaluation in evaluations
    gz .+= evaluation.gradient.z ./ S
  end
  gz .+= problem.weights.parity .* parity.gradient .* relaxation.derivative
  term_names = keys(first(evaluations).terms)
  physical_terms = NamedTuple{term_names}(map(term_names) do name
    sum(getproperty(evaluation.terms, name) for evaluation in evaluations) / S
  end)
  terms = merge(physical_terms, (parity=problem.weights.parity * parity.loss,))
  gradient = if problem.mode === _MODE_RECEIVER3
    (W=hcat((evaluation.gradient.W for evaluation in evaluations)...) ./ S,
     h=hcat((evaluation.gradient.h for evaluation in evaluations)...) ./ S, z=gz)
  elseif problem.mode === _MODE_RECEIVER5
    (W=cat((evaluation.gradient.W for evaluation in evaluations)...; dims=3) ./ S,
     C=cat((evaluation.gradient.C for evaluation in evaluations)...; dims=4) ./ S, z=gz)
  else
    (C=cat((evaluation.gradient.C for evaluation in evaluations)...; dims=4) ./ S, z=gz)
  end
  (loss=sum(values(terms)), gradient=gradient, terms=terms)
end

_joint_objective(problem, state) = _joint_objective_gradient(problem, state).loss

_joint_combiner_blocks(W::AbstractVector) = (W,)
_joint_combiner_blocks(W::AbstractMatrix) = eachcol(W)
_joint_combiner_norm_record(W::AbstractVector) = norm(W)
_joint_combiner_norm_record(W::AbstractMatrix) = [norm(column) for column in eachcol(W)]

function _joint_normalize_combiners!(W)
  for column in _joint_combiner_blocks(W)
    value = norm(column)
    isfinite(value) && value > 0 || return false
    column .*= sqrt(length(column)) / value
  end
  true
end

function _joint_gradient_norm(gradient)
  sqrt(sum(name === :z ? sum(abs2, value) : 4sum(abs2, value)
           for (name, value) in pairs(gradient)))
end

function _joint_solve(m::Modulation, problem, initial_state)
  state = map(copy, initial_state)
  if problem.mode === _MODE_RECEIVER3
    _joint_normalize_combiners!(state.W) ||
      throw(ArgumentError("receiver3 requires a nonzero finite initial combiner"))
  end
  reference_state = map(copy, state)
  first = _joint_objective_gradient(problem, state)
  isfinite(first.loss) || throw(ArgumentError("initial joint objective is not finite"))
  all(value -> all(isfinite, value), values(first.gradient)) ||
    throw(ArgumentError("initial joint gradient is not finite"))
  current = first
  history = [first.loss]
  combiner_norm_history = problem.mode === _MODE_RECEIVER3 ?
    [_joint_combiner_norm_record(state.W)] : Float64[]
  iteration_history = NamedTuple[]
  accepted = 0
  rejected = 0
  backtracks = 0
  attempted = 0
  status = :steps_completed
  for iteration in 1:m.joint_steps
    attempted += 1
    # One positive scalar per variable block preserves a descent direction,
    # while accounting for the different units of h/C, W, and real logits.
    directions = map(keys(state), values(state), values(current.gradient)) do name, value, gradient
      real_gradient = name === :z ? gradient : 2 .* gradient
      rms_gradient = sqrt(sum(abs2, real_gradient) / max(length(real_gradient), 1))
      variable_scale = name === :z ? 1.0 :
        max(sqrt(sum(abs2, value) / max(length(value), 1)), 1.0)
      rms_gradient <= eps(Float64) ? zero(value) :
        (-variable_scale / rms_gradient) .* real_gradient
    end
    direction = NamedTuple{keys(state)}(directions)
    if problem.mode === _MODE_RECEIVER3
      # Tangent projection on the complex sphere fixes ||W||²=P. This removes
      # the joint W/h scale-collapse direction from the effective-channel fit.
      for (column, delta) in zip(_joint_combiner_blocks(state.W), _joint_combiner_blocks(direction.W))
        radial = real(dot(column, delta)) / sum(abs2, column)
        delta .-= radial .* column
      end
    end
    if all(value -> all(iszero, value), values(direction))
      status = :stationary
      attempted -= 1
      break
    end
    retained = false
    chosen_scale = 0.0
    for trial_index in 0:m.joint_max_backtracks
      step = m.joint_step_size * 0.5^trial_index
      trial_values = map(keys(state), values(state), values(direction)) do name, value, delta
        candidate = value .+ step .* delta
        name === :z ? clamp.(candidate, -m.joint_logit_clip, m.joint_logit_clip) : candidate
      end
      trial = NamedTuple{keys(state)}(trial_values)
      trial.z[problem.inner_mask] .= state.z[problem.inner_mask]
      if problem.mode === _MODE_RECEIVER3
        if !_joint_normalize_combiners!(trial.W)
          backtracks += 1
          continue
        end
      end
      evaluation = all(value -> all(isfinite, value), values(trial)) ?
        _joint_objective_gradient(problem, trial) : nothing
      # The returned state is selected solely by this stated objective.
      # Decoded bits, transmitted bits, and baseline validity never select it.
      if evaluation !== nothing && isfinite(evaluation.loss) &&
          all(value -> all(isfinite, value), values(evaluation.gradient)) &&
          evaluation.loss < current.loss
        state = trial
        current = evaluation
        accepted += 1
        chosen_scale = step
        retained = true
        push!(history, current.loss)
        problem.mode === _MODE_RECEIVER3 &&
          push!(combiner_norm_history, _joint_combiner_norm_record(state.W))
        break
      end
      backtracks += 1
    end
    push!(iteration_history, (iteration=iteration, objective=current.loss,
                               accepted=retained, step_size=chosen_scale))
    if !retained
      rejected += 1
      status = :line_search_stalled
      break
    end
  end
  updates = NamedTuple{keys(state)}(map((a, b) -> norm(a - b), values(state), values(reference_state)))
  trace = (mode=problem.mode, initial_objective=first.loss,
           final_objective=current.loss, initial_terms=first.terms,
           final_terms=current.terms, objective_history=history,
           iteration_history, steps_requested=m.joint_steps,
           steps_attempted=attempted, accepted_steps=accepted,
           rejected_steps=rejected, backtracks,
           initial_gradient_norm=_joint_gradient_norm(first.gradient),
           final_gradient_norm=_joint_gradient_norm(current.gradient),
           update_norms=updates, status, ici_half_width=problem.ici_half_width,
           observation_scale=problem.observation_scale,
           weights=problem.weights, fallback_used=false,
           initialization=:pilot_seeded_soft_symbols, selection=:objective_only,
           combiner_constraint=problem.mode === _MODE_RECEIVER3 ?
             (hasproperty(problem, :symbol_problems) ? :per_symbol_fixed_norm_sqrt_parts : :fixed_norm_sqrt_parts) :
             :not_applicable,
           combiner_norm_history,
           combiner_constraint_satisfied=problem.mode === _MODE_RECEIVER3 ?
             all(record -> all(value -> isapprox(value^2, size(state.W, 1); atol=1e-10, rtol=1e-10),
                               record isa Real ? (record,) : record), combiner_norm_history) : nothing,
           parameter_shapes=NamedTuple{keys(state)}(map(size, values(state))))
  (; state, trace)
end

function _joint_derived_weights(problem, state)
  haskey(state, :C) || throw(ArgumentError("derived weights require a banded C response"))
  center = problem.ici_half_width + 1
  W = zeros(ComplexF64, size(state.C, 1), size(state.C, 2))
  for band in axes(W, 2)
    wanted = @view state.C[:, band, center]
    W[:, band] .= wanted ./ (sum(abs2, wanted) + _RIDGE)
  end
  W
end

function _joint_candidate(m::Modulation, code::_Code, layout::_Layout, observations)
  problem = _joint_problem(m, code, layout, observations;
                           ici_half_width=m.joint_ici_half_width)
  initial = _joint_initial_state(m, code, layout, problem)
  result = _joint_solve(m, problem, initial)
  # Optimized logits are soft evidence for the existing decoder, not calibrated
  # extrinsic likelihoods. Positive public metrics represent bit one.
  bp = _bp_decode(m, code, clamp.(-result.state.z, -_LLR_CLIP, _LLR_CLIP))
  equalized = zeros(ComplexF64, Int(m.nc))
  if problem.mode === _MODE_RECEIVER3
    for (slot, k) in enumerate(problem.active)
      h = result.state.h[slot]
      abs(h) > eps(Float64) &&
        (equalized[k] = dot(result.state.W, @view observations[:, k]) / h)
    end
  else
    W = problem.mode === _MODE_RECEIVER5 ? result.state.W :
      _joint_derived_weights(problem, result.state)
    for k in problem.active
      equalized[k] = dot(@view(W[:, problem.band_ids[k]]), @view(observations[:, k]))
    end
  end
  block_trace = merge(result.trace, (decoder_syndrome=bp.syndrome,
                                      decoder_valid=bp.valid, bp_input=:negative_optimized_logits))
  m.receiver_trace === nothing && (m.receiver_trace = NamedTuple[])
  push!(m.receiver_trace, block_trace)
  (; bp.lpost_metric, bp.valid, bp.syndrome,
     pilot_mse=_pilot_mse(layout, equalized))
end

function _joint_frame_candidate(m::Modulation, code::_Code, layouts, observations)
  problem = _joint_frame_problem(m, code, layouts, observations)
  initial = _joint_frame_initial_state(m, code, layouts, problem)
  result = _joint_solve(m, problem, initial)
  # All OFDM symbols contribute evidence to one codeword decoder invocation.
  bp = _bp_decode(m, code, clamp.(-result.state.z, -_LLR_CLIP, _LLR_CLIP))
  pilot_mses = Float64[]
  for (symbol, local_problem) in enumerate(problem.symbol_problems)
    state = _joint_frame_symbol_state(problem, result.state, symbol)
    equalized = zeros(ComplexF64, Int(m.nc))
    if problem.mode === _MODE_RECEIVER3
      for (slot, k) in enumerate(local_problem.active)
        h = state.h[slot]
        abs(h) > eps(Float64) &&
          (equalized[k] = dot(state.W, view(observations[symbol], :, k)) / h)
      end
    else
      W = problem.mode === _MODE_RECEIVER5 ? state.W :
        _joint_derived_weights(local_problem, state)
      for k in local_problem.active
        equalized[k] = dot(view(W, :, local_problem.band_ids[k]), view(observations[symbol], :, k))
      end
    end
    push!(pilot_mses, _pilot_mse(layouts[symbol], equalized))
  end
  frame_trace = merge(result.trace, (
    ldpc_scope=:frame, ofdm_symbols=problem.ofdm_symbols, codewords=1,
    parity_checks=length(code.check_vars), cross_symbol_checks=problem.cross_symbol_checks,
    physical_loss_normalization=:mean_over_symbols, parity_evaluations_per_objective=1,
    symbol_observation_scales=[local_problem.observation_scale for local_problem in problem.symbol_problems],
    decoder_syndrome=bp.syndrome, decoder_valid=bp.valid,
    bp_input=:negative_optimized_logits, decoder_calls=1,
    bp_iterations=m.bp_iterations, decoder_iterations=bp.iterations))
  m.receiver_trace === nothing && (m.receiver_trace = NamedTuple[])
  push!(m.receiver_trace, frame_trace)
  (; bp.lpost_metric, bp.valid, bp.syndrome, pilot_mse=mean(pilot_mses))
end

_joint_last_trace(m::Modulation) = receiver_trace(m)
