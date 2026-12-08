# Opt-in consensus splitting for the JADE continuous receiver and a hard LDPC
# codeword. The augmented-Lagrangian terms are deliberately unnormalized:
# lambda' * (x-z) + rho/2 * ||x-z||^2 on free coded-bit coordinates.
# Finite normalized min-sum is an inexact codeword oracle; every proposal is
# checked against the parity checks, known coded pilots, and the exact unclipped
# weighted-codeword score before it can replace the retained valid word.

function _jade_consensus_free_mask(problem)
  length(problem.fixed) == problem.nbits == problem.code.n ||
    throw(DimensionMismatch("consensus bit masks differ from the code length"))
  free = .!problem.fixed
  any(free) || throw(ArgumentError("consensus solving requires a free coded bit"))
  free
end

function _jade_consensus_bipolar(values, n::Integer)
  length(values) == n ||
    throw(DimensionMismatch("consensus codeword differs from the code length"))
  z = values isa AbstractVector{Bool} ? _pm.(values) : Float64.(values)
  all(isfinite, z) || throw(ArgumentError("finite consensus codeword required"))
  all(v -> v == -1.0 || v == 1.0, z) ||
    throw(ArgumentError("consensus codeword must be bipolar"))
  z
end

function _jade_consensus_codeword_record(problem, values)
  z = _jade_consensus_bipolar(values, problem.code.n)
  bits = z .< 0.0
  syndrome = _syndrome_weight(problem.code, bits)
  known_bits_valid = all(bits[problem.fixed] .==
                         problem.fixed_bits[problem.fixed])
  (; z, syndrome, known_bits_valid,
     valid=syndrome == 0 && known_bits_valid)
end

function _jade_consensus_codeword_score(field, z, free)
  length(field) == length(z) == length(free) ||
    throw(DimensionMismatch("codeword score vectors must have equal lengths"))
  all(isfinite, field) && all(isfinite, z) ||
    throw(ArgumentError("finite codeword score inputs required"))
  dot(@view(field[free]), @view(z[free]))
end

function _jade_consensus_decoder_llrs(x, lambda, rho::Real, free)
  length(x) == length(lambda) == length(free) ||
    throw(DimensionMismatch("consensus vectors must have equal lengths"))
  isfinite(rho) && rho > 0 ||
    throw(ArgumentError("rho must be finite and positive"))
  all(isfinite, x) && all(isfinite, lambda) ||
    throw(ArgumentError("finite consensus state required"))
  llrs = zeros(Float64, length(x))
  llrs[free] .= 2 .* (rho .* x[free] .+ lambda[free])
  llrs
end

function _jade_consensus_physical_problem(problem)
  hasproperty(problem, :m) && hasproperty(problem, :code) &&
    hasproperty(problem, :C0) && hasproperty(problem, :fixed) &&
    hasproperty(problem, :fixed_bits) && hasproperty(problem, :nbits) ||
    throw(ArgumentError("receiver problem lacks consensus fields"))
  m = deepcopy(problem.m)
  m.receiver6_parity_weight = 0.0
  m.receiver6_binary_weight = 0.0
  merge(problem, (; m))
end

function _jade_consensus_state(problem, initial)
  hasproperty(initial, :C) && hasproperty(initial, :x) ||
    throw(ArgumentError("consensus initial state requires C and x"))
  size(initial.C) == size(problem.C0) ||
    throw(DimensionMismatch("consensus response differs from the receiver problem"))
  length(initial.x) == problem.nbits ||
    throw(DimensionMismatch("consensus relaxed bits differ from the code length"))
  all(isfinite, initial.C) && all(isfinite, initial.x) ||
    throw(ArgumentError("finite consensus initial state required"))
  C = copy(initial.C)
  x = clamp.(Float64.(initial.x), -1.0, 1.0)
  x[problem.fixed] .= _pm.(problem.fixed_bits[problem.fixed])
  if hasproperty(problem, :views)
    hasproperty(initial, :theta) ||
      throw(ArgumentError("CWZ consensus state requires segment phases"))
    expected = (problem.m.partial_fft_parts, length(problem.locals))
    size(initial.theta) == expected ||
      throw(DimensionMismatch("consensus segment phases differ from the CWZ problem"))
    all(isfinite, initial.theta) ||
      throw(ArgumentError("finite consensus segment phases required"))
    theta = Float64.(initial.theta)
    theta[1, :] .= 0.0
    return (; C, x, theta)
  end
  hasproperty(initial, :theta) &&
    throw(ArgumentError("CZ consensus state must not contain segment phases"))
  (; C, x)
end

function _jade_consensus_base_objective_gradient(problem, state)
  hasproperty(problem, :views) ? _cwz_objective_gradient(problem, state) :
                                 _receiver6_objective_gradient(problem, state)
end

function _jade_consensus_objective_gradient(problem, state, z, lambda,
                                            rho::Real)
  iszero(problem.m.receiver6_parity_weight) &&
    iszero(problem.m.receiver6_binary_weight) ||
    throw(ArgumentError("consensus physical problem must exclude code-polynomial weights"))
  free = _jade_consensus_free_mask(problem)
  state = _jade_consensus_state(problem, state)
  z = _jade_consensus_bipolar(z, problem.nbits)
  length(lambda) == problem.nbits ||
    throw(DimensionMismatch("consensus dual differs from the code length"))
  all(isfinite, lambda) || throw(ArgumentError("finite consensus dual required"))
  all(iszero, lambda[problem.fixed]) ||
    throw(ArgumentError("known coded pilots cannot have consensus duals"))
  isfinite(rho) && rho > 0 ||
    throw(ArgumentError("rho must be finite and positive"))

  base = _jade_consensus_base_objective_gradient(problem, state)
  residual = state.x .- z
  linear = dot(@view(lambda[free]), @view(residual[free]))
  quadratic = rho/2 * sum(abs2, @view residual[free])
  gx = copy(base.gradient.x)
  gx[free] .+= lambda[free] .+ rho .* residual[free]
  gx[problem.fixed] .= 0.0
  gradient = merge(base.gradient, (; x=gx))
  terms = merge(base.terms, (; consensus_linear=linear,
                              consensus_quadratic=quadratic))
  (; loss=base.loss + linear + quadratic, gradient, terms,
     base_loss=base.loss, agreement=linear + quadratic,
     residual=copy(residual))
end

function _jade_consensus_projected_gradient_rms(problem, state, gradient)
  squared = 0.0
  coordinates = 0
  if problem.m.receiver6_update_response
    # `_receiver6_objective_gradient` returns a Wirtinger derivative for C;
    # the two real-coordinate derivatives are represented by 2g_C.
    squared += 4sum(abs2, gradient.C)
    coordinates += 2length(gradient.C)
  end
  if problem.m.receiver6_update_bits
    free = _jade_consensus_free_mask(problem)
    projected = state.x[free] .-
      clamp.(state.x[free] .- gradient.x[free], -1.0, 1.0)
    squared += sum(abs2, projected)
    coordinates += count(free)
  end
  if hasproperty(state, :theta) && problem.m.cwz_update_weights &&
      size(state.theta, 1) > 1
    free_theta = @view gradient.theta[2:end, :]
    squared += sum(abs2, free_theta)
    coordinates += length(free_theta)
  end
  coordinates == 0 ? 0.0 : sqrt(squared/coordinates)
end

function _jade_consensus_directions(problem, state, gradient, rho::Real)
  m, n = problem.m, problem.nbits
  hC = zeros(Float64, size(state.C))
  hx = fill(Float64(rho), n)
  for (symbol, p) in enumerate(problem.locals)
    s = _receiver6_symbols(p, state.x)
    a = 1/(n*problem.variances[symbol])
    for k in p.active, d in axes(state.C, 1)
      q = p.neighbor_idx[d, k]
      q == 0 && continue
      hC[d, k, symbol] += a*(abs2(s[q]) + m.receiver6_channel_anchor)
      tone = p.symbol_slots[q]
      if tone > 0
        for coordinate in 1:2
          bit = p.bit_indices[coordinate, tone]
          bit > 0 && (hx[bit] += a*abs2(state.C[d, k, symbol]))
        end
      end
    end
    for (l, r) in p.smooth_edges, d in axes(state.C, 1)
      left, right = p.active[l], p.active[r]
      p.neighbor_idx[d, left] > 0 && p.neighbor_idx[d, right] > 0 || continue
      hC[d, left, symbol] += a*m.receiver6_channel_smoothness
      hC[d, right, symbol] += a*m.receiver6_channel_smoothness
    end
  end
  dC = -gradient.C ./ max.(hC, eps(Float64))
  dx = -gradient.x ./ max.(hx, eps(Float64))
  m.receiver6_update_response || fill!(dC, 0)
  m.receiver6_update_bits || fill!(dx, 0)
  dx[problem.fixed] .= 0.0

  if !hasproperty(state, :theta)
    return (; C=dC, x=dx)
  end
  P, _, S = size(problem.views)
  phase_weight = m.cwz_phase_anchor/(S*max(P-1, 1))
  htheta = zeros(Float64, P, S)
  for symbol in 1:S, part in 2:P
    htheta[part, symbol] =
      2sum(abs2, @view problem.views[part, :, symbol])/
        (n*problem.variances[symbol]) + 2phase_weight
  end
  dtheta = -gradient.theta ./ max.(htheta, eps(Float64))
  (!m.cwz_update_weights || P == 1) && fill!(dtheta, 0)
  dtheta[1, :] .= 0.0
  (; C=dC, x=dx, theta=dtheta)
end

function _jade_consensus_directional_derivative(gradient, state, trial)
  value = 2real(dot(gradient.C, trial.C-state.C)) +
          dot(gradient.x, trial.x-state.x)
  hasproperty(state, :theta) &&
    (value += dot(gradient.theta, trial.theta-state.theta))
  value
end

function _jade_consensus_physical_solve(problem, initial, z, lambda, rho;
                                        inner_steps::Integer,
                                        step_size::Real,
                                        max_backtracks::Integer)
  inner_steps >= 0 || throw(ArgumentError("inner_steps must be nonnegative"))
  isfinite(step_size) && step_size > 0 ||
    throw(ArgumentError("step_size must be finite and positive"))
  max_backtracks >= 0 ||
    throw(ArgumentError("max_backtracks must be nonnegative"))
  state = _jade_consensus_state(problem, initial)
  current = _jade_consensus_objective_gradient(problem, state, z, lambda, rho)
  first = current
  history = [current.loss]
  step_sizes = Float64[]
  directional_derivatives = Float64[]
  status = :inner_limit_reached
  for _ in 1:inner_steps
    direction = _jade_consensus_directions(problem, state, current.gradient, rho)
    raw_derivative = 2real(dot(current.gradient.C, direction.C)) +
      dot(current.gradient.x, direction.x)
    hasproperty(state, :theta) &&
      (raw_derivative += dot(current.gradient.theta, direction.theta))
    if !(isfinite(raw_derivative) && raw_derivative < 0)
      status = :no_descent_direction
      break
    end
    accepted = false
    for backtrack in 0:max_backtracks
      step = Float64(step_size)*0.5^backtrack
      C = state.C + step*direction.C
      x = clamp.(state.x + step*direction.x, -1.0, 1.0)
      x[problem.fixed] .= state.x[problem.fixed]
      trial = if hasproperty(state, :theta)
        theta = state.theta + step*direction.theta
        theta[1, :] .= 0.0
        (; C, x, theta)
      else
        (; C, x)
      end
      evaluation = _jade_consensus_objective_gradient(
        problem, trial, z, lambda, rho)
      if isfinite(evaluation.loss) && evaluation.loss < current.loss
        derivative = _jade_consensus_directional_derivative(
          current.gradient, state, trial)
        isfinite(derivative) && derivative < 0 ||
          error("accepted consensus step is not a descent direction")
        push!(step_sizes, step)
        push!(directional_derivatives, derivative)
        state, current = trial, evaluation
        push!(history, current.loss)
        accepted = true
        break
      end
    end
    if !accepted
      status = :line_search_stalled
      break
    end
  end
  (; state, evaluation=current,
     trace=(; status, accepted_steps=length(step_sizes),
       steps_requested=Int(inner_steps), initial_augmented=first.loss,
       final_augmented=current.loss, initial_base=first.base_loss,
       final_base=current.base_loss, objective_history=history,
       step_sizes, directional_derivatives))
end

function _jade_consensus_channel_llrs(problem, state)
  hasproperty(state, :theta) ? _cwz_channel_llrs(problem, state) :
                               _receiver6_channel_llrs(problem, state)
end

function _jade_consensus_minsum_oracle(m, code, llrs)
  trace = _minsum_auxiliary_trace(m, code, llrs)
  z = _pm.(last(trace.bits_by_sweep))
  (; z, source=:finite_normalized_min_sum, iterations=trace.iterations,
     decoder_valid=trace.valid, decoder_syndrome=trace.syndrome,
     constraint_residual=_minsum_auxiliary_residuals(m, code, llrs, trace).max_abs,
     certificate_evaluated=true)
end

function _jade_consensus_reencoded_codeword(problem, physical_llrs)
  code = problem.code
  length(physical_llrs) == code.n ||
    throw(DimensionMismatch("physical likelihood differs from the code length"))
  all(isfinite, physical_llrs) ||
    throw(ArgumentError("finite physical likelihood required"))
  message = falses(code.k)
  assigned = falses(code.k)
  nparity = code.n-code.k
  for output in 1:code.n
    source = code.icols[output]
    source > nparity || continue
    index = source-nparity
    message[index] = physical_llrs[output] < 0.0
    assigned[index] = true
  end
  all(assigned) || throw(ArgumentError("systematic message positions are incomplete"))
  for output in findall(problem.fixed)
    source = code.icols[output]
    source > nparity || continue
    message[source-nparity] = problem.fixed_bits[output]
  end
  _pm.(_encode(code, message))
end

function _jade_consensus_oracle_record(problem, oracle_result)
  values = oracle_result isa NamedTuple && hasproperty(oracle_result, :z) ?
    oracle_result.z : oracle_result
  codeword = try
    _jade_consensus_codeword_record(problem, values)
  catch err
    err isa InterruptException && rethrow()
    return (; z=nothing, syndrome=typemax(Int), known_bits_valid=false,
      valid=false, source=:oracle_error, iterations=0,
      decoder_valid=false, decoder_syndrome=typemax(Int),
      constraint_residual=Inf, certificate_evaluated=false,
      error=sprint(showerror, err))
  end
  source = oracle_result isa NamedTuple && hasproperty(oracle_result, :source) ?
    oracle_result.source : :unspecified_oracle
  iterations = oracle_result isa NamedTuple && hasproperty(oracle_result, :iterations) ?
    oracle_result.iterations : 0
  decoder_valid = oracle_result isa NamedTuple &&
    hasproperty(oracle_result, :decoder_valid) ? oracle_result.decoder_valid :
    codeword.valid
  decoder_syndrome = oracle_result isa NamedTuple &&
    hasproperty(oracle_result, :decoder_syndrome) ?
    oracle_result.decoder_syndrome : codeword.syndrome
  constraint_residual = oracle_result isa NamedTuple &&
    hasproperty(oracle_result, :constraint_residual) ?
    oracle_result.constraint_residual : NaN
  certificate_evaluated = oracle_result isa NamedTuple &&
    hasproperty(oracle_result, :certificate_evaluated) ?
    oracle_result.certificate_evaluated : false
  merge(codeword, (; source, iterations, decoder_valid, decoder_syndrome,
                     constraint_residual, certificate_evaluated, error=""))
end

function _jade_consensus_failure(problem, state, z, lambda, initialization, rho,
                                 outer_steps, inner_steps, status)
  outer = NamedTuple[]
  trace = (; formulation=:unnormalized_augmented_lagrangian,
    solver_class=:inexact_nonconvex_augmented_lagrangian,
    codeword_update=:finite_normalized_min_sum_inexact_oracle,
    rho=Float64(rho), outer_steps_requested=Int(outer_steps),
    inner_steps_requested=Int(inner_steps), initialization, outer,
    final_lambda=copy(lambda), final_primal_rms=Inf,
    final_dual_rms=Inf, final_projected_gradient_rms_post_dual=Inf,
    exact_subproblem_claimed=false, convergence_claimed=false)
  (; state, z, valid=false, status, trace)
end

function _jade_consensus_solve(problem, initial;
    rho::Real=1.0,
    outer_steps::Integer=3,
    inner_steps::Integer=problem.m.receiver6_steps,
    z_initial=nothing,
    lambda_initial=nothing,
    step_size::Real=problem.m.receiver6_step_size,
    max_backtracks::Integer=16,
    codeword_oracle=_jade_consensus_minsum_oracle)
  isfinite(rho) && rho > 0 ||
    throw(ArgumentError("rho must be finite and positive"))
  outer_steps >= 0 || throw(ArgumentError("outer_steps must be nonnegative"))
  inner_steps >= 0 || throw(ArgumentError("inner_steps must be nonnegative"))
  isfinite(step_size) && step_size > 0 ||
    throw(ArgumentError("step_size must be finite and positive"))
  max_backtracks >= 0 ||
    throw(ArgumentError("max_backtracks must be nonnegative"))
  codeword_oracle isa Function ||
    throw(ArgumentError("codeword_oracle must be callable"))

  physical_problem = _jade_consensus_physical_problem(problem)
  free = _jade_consensus_free_mask(physical_problem)
  nfree = count(free)
  state = _jade_consensus_state(physical_problem, initial)
  lambda = lambda_initial === nothing ? zeros(Float64, problem.nbits) :
    Float64.(lambda_initial)
  length(lambda) == problem.nbits ||
    throw(DimensionMismatch("consensus dual differs from the code length"))
  all(isfinite, lambda) || throw(ArgumentError("finite consensus dual required"))
  all(iszero, lambda[problem.fixed]) ||
    throw(ArgumentError("known coded pilots cannot have consensus duals"))

  physical_llrs = _jade_consensus_channel_llrs(physical_problem, state)
  initialization = nothing
  z = nothing
  if z_initial !== nothing
    supplied = _jade_consensus_codeword_record(physical_problem, z_initial)
    initialization = merge(supplied, (; source=:provided,
      decoder_valid=supplied.valid, decoder_syndrome=supplied.syndrome,
      fallback_used=false))
    supplied.valid || return _jade_consensus_failure(
      physical_problem, state, supplied.z, lambda, initialization, rho,
      outer_steps, inner_steps, :invalid_initial_codeword)
    z = supplied.z
  else
    decoded = _jade_consensus_oracle_record(physical_problem,
      codeword_oracle(physical_problem.m, physical_problem.code, physical_llrs))
    if decoded.valid
      z = decoded.z
      initialization = merge(decoded, (; source=:conditional_minsum,
        fallback_used=false))
    else
      reencoded = _jade_consensus_codeword_record(physical_problem,
        _jade_consensus_reencoded_codeword(physical_problem, physical_llrs))
      initialization = merge(reencoded, (; source=:systematic_reencode,
        decoder_valid=decoded.decoder_valid,
        decoder_syndrome=decoded.decoder_syndrome,
        decoder_source=decoded.source, fallback_used=true))
      reencoded.valid || return _jade_consensus_failure(
        physical_problem, state, reencoded.z, lambda, initialization, rho,
        outer_steps, inner_steps, :no_valid_initial_codeword)
      z = reencoded.z
    end
  end

  outer = NamedTuple[]
  final_primal = sqrt(sum(abs2, state.x[free] .- z[free])/nfree)
  final_dual = 0.0
  for iteration in 1:outer_steps
    retained_before = copy(z)
    solved = _jade_consensus_physical_solve(physical_problem, state, z,
      lambda, rho; inner_steps, step_size, max_backtracks)
    state = solved.state
    augmented_after_physical = solved.evaluation.loss
    base_after_physical = solved.evaluation.base_loss
    agreement_after_physical = solved.evaluation.agreement
    projected_gradient_rms_after_physical_pre_code =
      _jade_consensus_projected_gradient_rms(
        physical_problem, state, solved.evaluation.gradient)

    field = rho .* state.x .+ lambda
    llrs = _jade_consensus_decoder_llrs(state.x, lambda, rho, free)
    proposed = _jade_consensus_oracle_record(physical_problem,
      codeword_oracle(physical_problem.m, physical_problem.code, llrs))
    retained_score = _jade_consensus_codeword_score(
      field, retained_before, free)
    proposed_score = proposed.z === nothing ? -Inf :
      _jade_consensus_codeword_score(field, proposed.z, free)
    proposal_accepted = proposed.valid && proposed_score >= retained_score
    proposal_accepted && (z = proposed.z)
    code_evaluation = _jade_consensus_objective_gradient(
      physical_problem, state, z, lambda, rho)
    projected_gradient_rms_after_code_pre_dual =
      _jade_consensus_projected_gradient_rms(
        physical_problem, state, code_evaluation.gradient)

    lambda[free] .+= rho .* (state.x[free] .- z[free])
    lambda[problem.fixed] .= 0.0
    final_primal = sqrt(sum(abs2, state.x[free] .- z[free])/nfree)
    final_dual = rho*sqrt(sum(abs2,
      z[free] .- retained_before[free])/nfree)
    code_no_movement_reason = proposal_accepted ? :none :
      !proposed.valid ? :invalid_codeword : :lower_weighted_score
    physical_no_movement_reason = solved.trace.accepted_steps > 0 ? :none :
      solved.trace.status
    push!(outer, (; iteration, physical_status=solved.trace.status,
      physical_accepted_steps=solved.trace.accepted_steps,
      physical_no_movement_reason,
      physical_objective_history=solved.trace.objective_history,
      augmented_after_physical, base_after_physical,
      agreement_after_physical, augmented_after_code=code_evaluation.loss,
      projected_gradient_rms_after_physical_pre_code,
      projected_gradient_rms_after_code_pre_dual,
      retained_score, proposed_score, proposal_valid=proposed.valid,
      proposal_syndrome=proposed.syndrome,
      proposal_known_bits_valid=proposed.known_bits_valid,
      proposal_accepted, code_no_movement_reason,
      proposal_source=proposed.source,
      decoder_iterations=proposed.iterations,
      decoder_constraint_residual=proposed.constraint_residual,
      decoder_certificate_evaluated=proposed.certificate_evaluated,
      primal_rms=final_primal, dual_rms=final_dual))
  end

  final_word = _jade_consensus_codeword_record(physical_problem, z)
  final_evaluation = _jade_consensus_objective_gradient(
    physical_problem, state, z, lambda, rho)
  final_projected_gradient_rms_post_dual =
    _jade_consensus_projected_gradient_rms(
      physical_problem, state, final_evaluation.gradient)
  trace = (; formulation=:unnormalized_augmented_lagrangian,
    solver_class=:inexact_nonconvex_augmented_lagrangian,
    codeword_update=:finite_normalized_min_sum_inexact_oracle,
    rho=Float64(rho), outer_steps_requested=Int(outer_steps),
    inner_steps_requested=Int(inner_steps), initialization, outer,
    final_lambda=copy(lambda), final_primal_rms=final_primal,
    final_dual_rms=final_dual, final_projected_gradient_rms_post_dual,
    exact_subproblem_claimed=false, convergence_claimed=false)
  (; state, z=final_word.z, valid=final_word.valid,
     status=:outer_limit_reached, trace)
end
