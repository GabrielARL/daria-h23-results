# JADE uses the full FFT, whose noise is white for white noise at its
# time-sample input. Prior resampling can violate this approximation.
# Its banded response is independent of the redundant partial views.
# The continuous bipolar-bit and code-polynomial objective is a MAP
# relaxation, not a posterior likelihood or a globally optimal decoder.

const _PAPER_MODE_JADE = _MODE_JADE

function _require_receiver_keyword(kwargs, key::Symbol, allowed)
  haskey(kwargs,key) || return
  kwargs[key] in allowed || throw(ArgumentError(
    "$key=$(repr(kwargs[key])) conflicts with this paper-named receiver"))
end

function _require_receiver_keywords(kwargs, keys, allowed)
  for key in keys
    _require_receiver_keyword(kwargs,key,allowed)
  end
end

function JADEModulation(; kwargs...)
  _require_receiver_keyword(kwargs,:mode,(_PAPER_MODE_JADE,_MODE_RECEIVER6))
  _require_receiver_keyword(kwargs,:receiver6_algorithm,(:joint_gradient,))
  _require_receiver_keyword(kwargs,:receiver6_selection,(:gradient,))
  Modulation(; (; baseline_likelihood=:pilot_variance, kwargs...,
    mode=_MODE_JADE)...)
end

function _jade_parity_product(bipolar::AbstractVector{<:Real}, parity_sets)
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
  (; loss, gradient=grad)
end

function _jade_local_problem(m::Modulation, code::_Code, layout::_Layout,
                                  full_fft; ici_half_width::Integer=m.jade_ici_half_width,
                                  frame_slice::Bool=false)
  N = Int(m.nc)
  length(full_fft) == N || throw(DimensionMismatch("JADE local observation must cover every carrier"))
  all(isfinite, full_fft) || throw(ArgumentError("JADE observations must be finite"))
  0 <= ici_half_width < N || throw(ArgumentError("ICI half-width must lie between zero and N-1"))
  nt = frame_slice ? length(layout.coded_idx) : _ndata_tones(m, code.n)
  nt <= length(layout.coded_idx) || throw(DimensionMismatch("the code does not fit the carrier layout"))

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

  received = ComplexF64.(full_fft)
  pilot_response = received[layout.pilot_idx] ./ layout.pilot_syms
  pilot_positions = layout.active_rank[layout.pilot_idx]
  h0 = ComplexF64[
    _interp_response(pilot_positions, pilot_response, layout.active_rank[k])
    for k in layout.active
  ]

  smooth_edges = Tuple{Int,Int}[]
  for k in layout.active
    k < N && active_slots[k+1] > 0 &&
      push!(smooth_edges, (active_slots[k], active_slots[k+1]))
  end

  (; m, code, layout, active=copy(layout.active), active_slots, symbol_slots,
     fixed_symbols, pilot_idx=copy(layout.pilot_idx),
     data_idx=copy(layout.coded_idx[1:nt]), bit_indices=copy(layout.bit_indices[:, 1:nt]),
     inner_mask, inner_bits, fixed_mask=inner_mask, fixed_bits=inner_bits,
     ici_half_width=Int(ici_half_width), offsets, neighbor_idx=neighbors,
     full_fft=received, h0, smooth_edges)
end

function _jade_code_gradient(xi, checks, fixed, parity_weight, binary_weight)
  length(xi) == length(fixed) || throw(DimensionMismatch("fixed-bit mask differs"))
  all(isfinite, xi) || throw(ArgumentError("finite relaxed bits required"))
  n = length(xi)
  n > 0 || throw(ArgumentError("empty codeword"))
  parity = _jade_parity_product(xi, checks)
  factor = parity_weight * length(checks) / n
  gradient = factor .* parity.gradient
  binary = 0.0
  for i in eachindex(xi)
    fixed[i] && continue
    binary += binary_weight * (1-xi[i]^2)^2 / n
    gradient[i] += 4binary_weight * xi[i] * (xi[i]^2-1) / n
  end
  gradient[fixed] .= 0.0
  (; loss=factor*parity.loss+binary, gradient,
     parity=factor*parity.loss, binary)
end

function _jade_problem(m, code, layouts, observations; cfo=0.0)
  length(layouts) == length(observations) > 0 || throw(DimensionMismatch("one observation per symbol required"))
  all(length(l.pilot_idx) >= 3 for l in layouts) || throw(ArgumentError("JADE needs at least three pilots per symbol"))
  N, S, K = Int(m.nc), length(layouts), m.jade_ici_half_width
  all(size(y) == (m.partial_fft_parts,N) && all(isfinite,y) for y in observations) ||
    throw(ArgumentError("finite partial FFT observations with the configured dimensions required"))
  isfinite(cfo) && abs(cfo) < N/2 || throw(ArgumentError("invalid residual carrier offset"))
  locals = map(eachindex(layouts)) do symbol
    full = _sum_branches(observations[symbol])
    if !iszero(cfo)
      times = ((symbol-1)*_blocklen(m)+Int(m.np)) .+ (0:N-1)
      full = fft(ifft(full) .* cis.(-2pi*cfo .* times ./ N))
    end
    _jade_local_problem(m, code, layouts[symbol], full;
      ici_half_width=K, frame_slice=m.ldpc_scope === :frame)
  end
  y = zeros(ComplexF64,N,S)
  C0 = zeros(ComplexF64,2K+1,N,S)
  variances = Float64[]
  scales = Float64[]
  pilot_scores = Float64[]
  for (symbol,p) in enumerate(locals)
    scale = sqrt(max(mean(abs2,p.h0),eps(Float64)))
    variance = _baseline_pilot_variance(p.layout,p.full_fft)
    push!(scales,scale); push!(variances,variance/scale^2)
    push!(pilot_scores,variance/max(mean(abs2,p.full_fft[p.pilot_idx]),eps(Float64)))
    y[:,symbol] .= p.full_fft ./ scale
    C0[K+1,p.active,symbol] .= p.h0 ./ scale
  end
  p = first(locals)
  (; m, code, locals, y, C0, variances, scales, cfo=Float64(cfo),
     fixed=p.inner_mask, fixed_bits=p.inner_bits, nbits=code.n,
     pilot_score=mean(pilot_scores))
end

function _jade_symbols(p, xi)
  soft_symbols = copy(p.fixed_symbols)
  for (tone,k) in enumerate(p.data_idx)
    i,j = p.bit_indices[:,tone]
    a = p.inner_mask[i] ? _pm(p.inner_bits[i]) : xi[i]
    b = j == 0 ? 1.0 : p.inner_mask[j] ? _pm(p.inner_bits[j]) : xi[j]
    soft_symbols[k] = complex(a,b)/sqrt(2.0)
  end
  soft_symbols
end

function _jade_objective_gradient(problem, state)
  (; m,locals,nbits) = problem
  size(state.C) == size(problem.C0) && length(state.xi) == nbits ||
    throw(DimensionMismatch("JADE parameter shape differs"))
  all(isfinite,state.C) && all(isfinite,state.xi) || throw(ArgumentError("finite parameters required"))
  # Evaluate on the feasible set: known bits are constants even if a caller
  # perturbs their unused state coordinates during a gradient check.
  xi = copy(state.xi); xi[problem.fixed] .= _pm.(problem.fixed_bits[problem.fixed])
  code = _jade_code_gradient(xi,problem.code.check_vars,problem.fixed,
    m.jade_parity_weight,m.jade_binary_weight)
  gxi, gC = copy(code.gradient), zero(state.C)
  physical, anchor, smoothness = 0.0,0.0,0.0
  for (symbol,p) in enumerate(locals)
    soft_symbols = _jade_symbols(p,xi)
    symbol_gradient = zeros(ComplexF64,length(soft_symbols))
    a = 1/(nbits*problem.variances[symbol])
    for k in p.active
      prediction = zero(ComplexF64)
      for d in axes(state.C,1)
        q = p.neighbor_idx[d,k]
        q == 0 || (prediction += state.C[d,k,symbol]*soft_symbols[q])
      end
      residual = prediction-problem.y[k,symbol]
      physical += a*abs2(residual)
      for d in axes(state.C,1)
        q = p.neighbor_idx[d,k]
        q == 0 && continue
        delta = state.C[d,k,symbol]-problem.C0[d,k,symbol]
        gC[d,k,symbol] += a*(residual*conj(soft_symbols[q])+m.jade_channel_anchor_weight*delta)
        symbol_gradient[q] += a*conj(state.C[d,k,symbol])*residual
        anchor += a*m.jade_channel_anchor_weight*abs2(delta)
      end
    end
    # Smooth corrections to the pilot response, preserving its resolved
    # frequency selectivity. Never connect across DC, inactive bins or wrap.
    for (l,r) in p.smooth_edges, d in axes(state.C,1)
      left,right = p.active[l],p.active[r]
      p.neighbor_idx[d,left] > 0 && p.neighbor_idx[d,right] > 0 || continue
      delta = (state.C[d,right,symbol]-problem.C0[d,right,symbol])-
              (state.C[d,left,symbol]-problem.C0[d,left,symbol])
      b = a*m.jade_channel_smoothness_weight
      smoothness += b*abs2(delta)
      gC[d,right,symbol] += b*delta
      gC[d,left,symbol] -= b*delta
    end
    for (tone,k) in enumerate(p.data_idx)
      i,j = p.bit_indices[:,tone]
      gxi[i] += sqrt(2.0)*real(symbol_gradient[k])
      j > 0 && (gxi[j] += sqrt(2.0)*imag(symbol_gradient[k]))
    end
  end
  gxi[problem.fixed] .= 0.0
  terms = (; physical,anchor,smoothness,parity=code.parity,binary=code.binary)
  (; loss=sum(values(terms)), gradient=(C=gC,xi=gxi), terms)
end

function _jade_directions(problem, state, gradient)
  m,n = problem.m,problem.nbits
  hC = zeros(Float64,size(state.C))
  hxi = [(2m.jade_parity_weight*length(edges)+8m.jade_binary_weight)/n
        for edges in problem.code.var_edges]
  for (symbol,p) in enumerate(problem.locals)
    soft_symbols = _jade_symbols(p,state.xi)
    a = 1/(n*problem.variances[symbol])
    for k in p.active,d in axes(state.C,1)
      q = p.neighbor_idx[d,k]
      q == 0 && continue
      hC[d,k,symbol] += a*(abs2(soft_symbols[q])+m.jade_channel_anchor_weight)
      tone=p.symbol_slots[q]
      if tone > 0
        for coordinate in 1:2
          bit=p.bit_indices[coordinate,tone]
          bit > 0 && (hxi[bit] += a*abs2(state.C[d,k,symbol]))
        end
      end
    end
    for (l,r) in p.smooth_edges,d in axes(state.C,1)
      left,right=p.active[l],p.active[r]
      p.neighbor_idx[d,left] > 0 && p.neighbor_idx[d,right] > 0 || continue
      hC[d,left,symbol] += a*m.jade_channel_smoothness_weight
      hC[d,right,symbol] += a*m.jade_channel_smoothness_weight
    end
  end
  # Positive diagonal curvature scaling preserves descent and avoids
  # amplifying a nearly zero channel gradient to a unit-size update.
  # hC is the Wirtinger diagonal; hxi bounds the real bit-coordinate diagonal.
  (; C=-gradient.C ./ max.(hC,eps(Float64)),
     xi=-gradient.xi ./ max.(hxi,eps(Float64)))
end

function _jade_solve(problem, initial)
  m = problem.m
  state = (C=copy(initial.C),xi=clamp.(initial.xi,-1.0,1.0))
  state.xi[problem.fixed] .= _pm.(problem.fixed_bits[problem.fixed])
  feasible_initial = (C=copy(state.C),xi=copy(state.xi))
  current = _jade_objective_gradient(problem,state)
  first = current
  history = [current.loss]
  step_sizes = Float64[]
  directional_derivatives = Float64[]
  status = :steps_completed
  for iteration in 1:m.jade_gradient_steps
    direction = _jade_directions(problem,state,current.gradient)
    m.jade_update_channel_response || fill!(direction.C,0)
    m.jade_update_relaxed_bits || fill!(direction.xi,0)
    accepted = false
    for backtrack in 0:16
      step = m.jade_initial_step_size*0.5^backtrack
      trial = (C=state.C+step*direction.C,xi=clamp.(state.xi+step*direction.xi,-1.0,1.0))
      trial.xi[problem.fixed] .= state.xi[problem.fixed]
      evaluation = _jade_objective_gradient(problem,trial)
      if isfinite(evaluation.loss) && evaluation.loss < current.loss
        push!(directional_derivatives,2real(dot(current.gradient.C,trial.C-state.C))+
          dot(current.gradient.xi,trial.xi-state.xi))
        push!(step_sizes,step)
        state,current = trial,evaluation
        push!(history,current.loss)
        accepted = true
        break
      end
    end
    if !accepted
      status = :line_search_stalled
      break
    end
  end
  (; state, trace=(; initial_objective=first.loss,final_objective=current.loss,
    initial_terms=first.terms,final_terms=current.terms,objective_history=history,
    step_sizes,directional_derivatives,
    accepted_steps=length(history)-1,steps_requested=m.jade_gradient_steps,status,
    initial_constraint_rms_change=sqrt(mean(abs2,feasible_initial.xi-initial.xi)),
    bit_rms_change=sqrt(mean(abs2,state.xi-feasible_initial.xi)),
    bit_sign_changes=count(i -> signbit(state.xi[i]) != signbit(feasible_initial.xi[i]), eachindex(state.xi)),
    response_change=norm(state.C-feasible_initial.C),preconditioner=:positive_diagonal_curvature,
    update_channel_response=m.jade_update_channel_response,
    update_relaxed_bits=m.jade_update_relaxed_bits))
end

# Conditional Gaussian QPSK messages on a frozen fitted channel. The target
# symbol is excluded from both interference and its variance. Uncertainty of
# other relaxed symbols is approximated as independent proper complex noise.
# Correlations across rows sharing an uncertain symbol are also omitted.
function _jade_channel_llrs(problem, state)
  llrs = zeros(Float64,problem.nbits)
  assigned = falses(problem.nbits)
  for (symbol,p) in enumerate(problem.locals)
    soft_symbols = _jade_symbols(p,state.xi)
    sufficient = zeros(ComplexF64,length(soft_symbols))
    for k in p.active
      for target in axes(state.C,1)
        q = p.neighbor_idx[target,k]
        q == 0 && continue
        residual = problem.y[k,symbol]
        variance = problem.variances[symbol]
        for d in axes(state.C,1)
          neighbor = p.neighbor_idx[d,k]
          (neighbor == 0 || d == target) && continue
          response = state.C[d,k,symbol]
          residual -= response*soft_symbols[neighbor]
          variance += abs2(response)*max(0.0,1-abs2(soft_symbols[neighbor]))
        end
        sufficient[q] += conj(state.C[target,k,symbol])*residual/variance
      end
    end
    for (tone,k) in enumerate(p.data_idx), coordinate in 1:2
      bit = p.bit_indices[coordinate,tone]
      bit == 0 && continue
      assigned[bit] && throw(ArgumentError("duplicate coded-bit mapping"))
      llrs[bit] = 2sqrt(2.0)*(coordinate == 1 ? real(sufficient[k]) : imag(sufficient[k]))
      assigned[bit] = true
    end
  end
  all(assigned) || throw(ArgumentError("incomplete coded-bit mapping"))
  all(isfinite,llrs) || throw(ArgumentError("non-finite channel likelihood"))
  llrs
end

function _jade_decoder_pass(m, code, llrs)
  applied = clamp.(llrs,-_LLR_CLIP,_LLR_CLIP)
  _apply_inner_clamps!(m,code,applied)
  bp = _bp_decode(m,code,-applied)
  posterior = -bp.lpost_metric
  # Subtract exactly the clipped, pilot-clamped input, without accumulating
  # earlier posteriors. No parity term is passed to BP as channel evidence.
  extrinsic = posterior-applied
  (; bp,applied,posterior,extrinsic)
end

function _jade_candidate_score(problem, metrics)
  xi = ifelse.(metrics .> 0,-1.0,1.0)
  score = 0.0
  for (symbol,p) in enumerate(problem.locals)
    soft_symbols = _jade_symbols(p,xi)
    variance = problem.variances[symbol]
    # The pilot-only response and variance stay frozen for every decoded
    # candidate, so a more flexible response cannot win by fitting itself.
    for k in eachindex(soft_symbols)
      residual = problem.y[k,symbol]-problem.C0[p.ici_half_width+1,k,symbol]*soft_symbols[k]
      score += abs2(residual)/variance + log(variance*problem.scales[symbol]^2)
    end
  end
  score/problem.nbits
end

function _jade_candidate_admissible(record, reference)
  all(isfinite,(record.score,record.pilot_score,reference.score,reference.pilot_score)) || return false
  tolerance = 64eps(Float64)*max(1.0,abs(reference.score))
  record.known_bits_valid && record.pilot_score <= reference.pilot_score+tolerance &&
    record.score <= reference.score+tolerance
end

function _jade_prefer_candidate(candidate, current)
  # Keep the calibrated seed unless a candidate passes every guard, even
  # when BP gives the seed an incorrect hard decision on a known pilot bit.
  candidate.admissible || return false
  current.admissible || return true
  (candidate.syndrome != 0,candidate.syndrome,candidate.score) <
    (current.syndrome != 0,current.syndrome,current.score)
end

function _jade_gradient_admissible(record, reference)
  all(isfinite,(record.score,record.pilot_score,reference.pilot_score)) || return false
  tolerance=64eps(Float64)*max(1.0,abs(reference.pilot_score))
  record.kind in (:joint_gradient,:gradient_disabled) &&
    record.pilot_score <= reference.pilot_score+tolerance
end

function _jade_gradient_prefer_candidate(candidate, current)
  candidate.admissible || return false
  current.admissible || return true
  # A valid codeword may cost more received-data residual than an invalid
  # word. Compare gradient candidates after screening CFO with the pilots.
  (!candidate.known_bits_valid,candidate.syndrome != 0,candidate.syndrome,candidate.score) <
    (!current.known_bits_valid,current.syndrome != 0,current.syndrome,current.score)
end

_jade_initial_state(problem, xi) = (C=copy(problem.C0),xi)

function _jade_candidate(m, code, layouts, observations;
    build_problem=_is_jade_p_mode(m.mode) ? _jade_p_problem : _jade_problem,
    initialize=_is_jade_p_mode(m.mode) ? _jade_p_initial_state : _jade_initial_state,
    solve_problem=_is_jade_p_mode(m.mode) ? _jade_p_solve : _jade_solve,
    channel_llrs=_is_jade_p_mode(m.mode) ? _jade_p_channel_llrs : _jade_channel_llrs)
  problems = [build_problem(m,code,layouts,observations;cfo) for cfo in m.jade_residual_cfo_candidates]
  zero_index = findfirst(p -> iszero(p.cfo),problems)
  order = sortperm(problems;by=p -> (p.pilot_score,abs(p.cfo),p.cfo))
  chosen = [zero_index; filter(!=(zero_index),order)[1:m.jade_retained_cfo_count-1]]
  records = NamedTuple[]
  traces = NamedTuple[]
  decoder_calls = 0
  best = nothing
  reference = nothing
  function retain(problem,pass;kind,temperature=0.0,round=0,solve=nothing,seed_applied=pass.applied)
    score = _jade_candidate_score(problem,pass.bp.lpost_metric)
    known_ok = all((pass.bp.lpost_metric[problem.fixed] .> 0) .== problem.fixed_bits[problem.fixed])
    record = (; cfo_subcarriers=problem.cfo,kind,temperature,round,
      syndrome=pass.bp.syndrome,known_bits_valid=known_ok,score,pilot_score=problem.pilot_score,
      decoder_iterations=pass.bp.iterations,
      response_change=solve === nothing ? 0.0 : solve.trace.response_change,
      bit_rms_change=solve === nothing ? 0.0 : solve.trace.bit_rms_change,
      accepted_steps=solve === nothing ? 0 : solve.trace.accepted_steps,
      channel_llr_rms_change=sqrt(mean(abs2,pass.applied-seed_applied)))
    if _is_jade_p_mode(m.mode)
      record = merge(record,(;phase_change=solve === nothing ? 0.0 : solve.trace.phase_change))
    end
    reference === nothing && (reference = record)
    seed_guard = _jade_candidate_admissible(record,reference)
    admissible = _compat_selection(m) === :guarded ? seed_guard :
      _jade_gradient_admissible(record,reference)
    record = merge(record,(;admissible,satisfies_seed_guard=seed_guard))
    push!(records,record)
    if _compat_selection(m) === :gradient && !admissible
      return
    end
    preferred = best === nothing || (_compat_selection(m) === :guarded ?
      _jade_prefer_candidate(record,best.record) :
      _jade_gradient_prefer_candidate(record,best.record))
    if preferred
      best = (; pass,problem,record,index=length(records))
    end
  end
  for index in chosen
    problem = problems[index]
    initial_state = initialize(problem,zeros(code.n))
    channel = channel_llrs(problem,initial_state)
    initial_pass = _jade_decoder_pass(m,code,channel); decoder_calls += 1
    retain(problem,initial_pass;kind=:calibrated_seed)
    for temperature in m.jade_relaxation_temperatures
      # A softened start gives code-inconsistent coordinates room to move.
      feedback = initial_pass.applied + m.jade_feedback_damping .* initial_pass.extrinsic
      state = initialize(problem,tanh.(clamp.(feedback,-_LLR_CLIP,_LLR_CLIP)./(2temperature)))
      for round in 1:m.jade_feedback_rounds
        solved = solve_problem(problem,state)
        state = solved.state
        physical = channel_llrs(problem,state)
        pass = _jade_decoder_pass(m,code,physical); decoder_calls += 1
        kind=m.jade_gradient_steps == 0 ? :gradient_disabled : :joint_gradient
        retain(problem,pass;kind,temperature,round,solve=solved,seed_applied=initial_pass.applied)
        push!(traces,merge(solved.trace,(; cfo_subcarriers=problem.cfo,temperature,round,
          decoder_syndrome=pass.bp.syndrome,extrinsic_rms=sqrt(mean(abs2,pass.extrinsic)),
          extrinsic_identity_error=maximum(abs,pass.posterior-pass.applied-pass.extrinsic))))
        # Feedback is an initialization for the next constrained solve, not
        # another term in its objective. We do not differentiate through BP.
        if round < m.jade_feedback_rounds
          feedback = pass.applied + m.jade_feedback_damping .* pass.extrinsic
          state = merge(state,(;xi=tanh.(clamp.(feedback,-_LLR_CLIP,_LLR_CLIP)./(2temperature))))
        end
      end
    end
  end
  best === nothing && error("JADE has no finite gradient candidate passing its pilot screen")
  selected = best
  # Restore BP scratch to the selected candidate, not the last tested one.
  final_pass = _jade_decoder_pass(m,code,selected.pass.applied); decoder_calls += 1
  bp = final_pass.bp
  all(bp.lpost_metric .== selected.pass.bp.lpost_metric) || error("JADE decoder replay differs")
  trace = (; trace_schema=:jade_receiver,trace_version=2,mode=m.mode,algorithm=:joint_gradient,
    ldpc_scope=m.ldpc_scope,ofdm_symbols=length(layouts),codewords=1,
    parameterization=:continuous_bipolar_bits,objective=:gaussian_residual_code_polynomial,
    likelihood=:pilot_variance,noise_model=:full_fft_diagonal,
    ici_half_width=m.jade_ici_half_width,decoder_calls,
    decoder_syndrome=bp.syndrome,decoder_valid=bp.valid,
    bp_iterations=m.bp_iterations,decoder_iterations=bp.iterations,
    bp_input=:conditional_channel_llrs,feedback=:damped_extrinsic_initialization,
    selection=_compat_selection(m) === :guarded ? :pilot_likelihood_guard_then_syndrome : :pilot_screen_then_gradient_codeword,
    parameter_updates=m.jade_gradient_steps == 0 ? :disabled :
      m.jade_update_channel_response && m.jade_update_relaxed_bits ? :joint_gradient_descent :
      m.jade_update_channel_response ? :response_only_gradient_descent : :bits_only_gradient_descent,
    initialization=:calibrated_channel_and_damped_bp_extrinsic,
    reference_score=reference.score,reference_pilot_score=reference.pilot_score,
    fallback_used=selected.record.kind === :calibrated_seed,
    selected_candidate=selected.index,selected_kind=selected.record.kind,
    selected_cfo_subcarriers=selected.problem.cfo,
    selected_response_change=selected.record.response_change,
    selected_bit_rms_change=selected.record.bit_rms_change,
    selected_accepted_steps=selected.record.accepted_steps,
    selected_channel_llr_rms_change=selected.record.channel_llr_rms_change,
    returned_cfo=:shared_acquisition_only,
    pilot_variance=selected.problem.variances .* selected.problem.scales.^2,
    acquisition_candidates=[(;cfo_subcarriers=p.cfo,pilot_score=p.pilot_score,retained=i in chosen)
                            for (i,p) in enumerate(problems)],
    candidates=records,rounds=traces,
    accepted_steps=sum(t.accepted_steps for t in traces),
    gradient_rounds=length(traces),parity_checks=length(code.check_vars))
  if _is_jade_p_mode(m.mode)
    trace = merge(trace,(;objective=:gaussian_residual_code_polynomial_phase_penalty,
      noise_model=:unit_phase_full_fft_diagonal,combiner=:per_symbol_segment_phase,
      partial_fft_parts=m.partial_fft_parts,fixed_reference_segment=1,
      phase_penalty_weight=m.jade_p_phase_penalty_weight,
      configured_update_phases=m.jade_p_update_phases,
      update_phases=m.jade_p_update_phases && m.partial_fft_parts > 1 && m.jade_gradient_steps > 0,
      parameter_updates=m.jade_gradient_steps == 0 ? :disabled :
        m.jade_update_channel_response && m.jade_update_relaxed_bits && m.jade_p_update_phases && m.partial_fft_parts > 1 ?
        :joint_channel_bits_phase_gradient_descent : :controlled_gradient_descent,
      selected_phase_change=selected.record.phase_change))
  end
  m.mode in (_MODE_RECEIVER6,_MODE_JOINT_CWZ) &&
    (trace = legacy_receiver_trace(trace))
  m.receiver_trace === nothing && (m.receiver_trace = NamedTuple[])
  push!(m.receiver_trace,trace)
  pilot_mse = mean(_pilot_mse(p.layout,
    _residual_pilot_equalize(m,p.layout,copy(p.full_fft))) for p in selected.problem.locals)
  (; bp.lpost_metric,bp.valid,bp.syndrome,pilot_mse)
end

# Private compatibility names remain available for downstream tests and tools.
# The active implementation and its state use the paper symbols C and xi.
const _receiver6_parity_product = _jade_parity_product
const _receiver6_local_problem = _jade_local_problem
const _receiver6_code_gradient = _jade_code_gradient
const _receiver6_problem = _jade_problem
const _receiver6_symbols = _jade_symbols
const _receiver6_decoder_pass = _jade_decoder_pass
const _receiver6_candidate_score = _jade_candidate_score
const _receiver6_candidate_admissible = _jade_candidate_admissible
const _receiver6_prefer_candidate = _jade_prefer_candidate
const _receiver6_gradient_admissible = _jade_gradient_admissible
const _receiver6_gradient_prefer_candidate = _jade_gradient_prefer_candidate

function _receiver6_objective_gradient(problem, state)
  evaluated = _jade_objective_gradient(problem,(C=state.C,xi=state.x))
  merge(evaluated,(;gradient=(C=evaluated.gradient.C,x=evaluated.gradient.xi)))
end

function _receiver6_directions(problem, state, gradient)
  direction = _jade_directions(problem,(C=state.C,xi=state.x),
    (C=gradient.C,xi=gradient.x))
  (C=direction.C,x=direction.xi)
end

function _receiver6_solve(problem, initial)
  solved = _jade_solve(problem,(C=initial.C,xi=initial.x))
  (;state=(C=solved.state.C,x=solved.state.xi),trace=_legacy_jade_round(solved.trace))
end

_receiver6_channel_llrs(problem, state) =
  _jade_channel_llrs(problem,(C=state.C,xi=state.x))
_receiver6_initial_state(problem, x) = (C=copy(problem.C0),x)
_receiver6_candidate(args...; kwargs...) = _jade_candidate(args...; kwargs...)
