# joint CWZ adds phase-only segment weights to the joint CZ calculation.
# W multiplies disjoint time intervals before the FFT. For fixed W this is
# unitary, so white input noise remains white without redundant-view weights.
# The fitted response remains banded; neither the finite band nor the frozen
# pilot variance makes this a full posterior or a globally optimal decoder.

function _cwz_problem(m, code, layouts, observations; cfo=0.0)
  base = _receiver6_problem(m,code,layouts,observations;cfo)
  N,P,S = Int(m.nc),m.partial_fft_parts,length(layouts)
  views = zeros(ComplexF64,P,N,S)
  for symbol in 1:S
    if iszero(cfo)
      views[:,:,symbol] .= observations[symbol] ./ base.scales[symbol]
    else
      # base already applied the candidate CFO in time, including symbol
      # origin. Repartition that corrected signal into the same disjoint cuts.
      samples = ifft(base.locals[symbol].full_fft)
      for part in 1:P
        lo,hi = _part_bounds(N,P,part)
        chunk = zeros(ComplexF64,N)
        chunk[lo:hi] .= samples[lo:hi]
        views[part,:,symbol] .= fft(chunk) ./ base.scales[symbol]
      end
    end
  end
  merge(base,(;views))
end

_cwz_initial_state(problem, x) =
  (C=copy(problem.C0),x,theta=zeros(problem.m.partial_fft_parts,length(problem.locals)))

function _cwz_observation(problem, theta)
  P,N,S = size(problem.views)
  size(theta) == (P,S) || throw(DimensionMismatch("one phase per segment and symbol required"))
  all(isfinite,theta) || throw(ArgumentError("segment phases must be finite"))
  # First segment is fixed at unity, including during finite differences.
  # Writing only the change preserves CZ bit-for-bit at unity weights.
  y = copy(problem.y)
  for symbol in 1:S,part in 2:P
    delta = cis(theta[part,symbol])-1
    iszero(delta) && continue
    for k in 1:N
      y[k,symbol] += delta*problem.views[part,k,symbol]
    end
  end
  y
end

function _cwz_objective_gradient(problem, state)
  y = _cwz_observation(problem,state.theta)
  base = _receiver6_objective_gradient(merge(problem,(;y)),state)
  P,N,S = size(problem.views)
  gtheta = zeros(Float64,P,S)
  phase_anchor,null_carriers = 0.0,0.0
  lambda = problem.m.cwz_phase_anchor/(S*max(P-1,1))
  for (symbol,p) in enumerate(problem.locals)
    s = _receiver6_symbols(p,state.x)
    weights = cis.(@view state.theta[:,symbol])
    a = 1/(problem.nbits*problem.variances[symbol])
    for k in 1:N
      residual = -y[k,symbol]
      for d in axes(state.C,1)
        q = p.neighbor_idx[d,k]
        q == 0 || (residual += state.C[d,k,symbol]*s[q])
      end
      # These terms are constant for CZ, but depend on W for CWZ. Subtract
      # only the original constant, so the unity-weight loss is exactly CZ.
      if p.active_slots[k] == 0
        null_carriers += a*(abs2(y[k,symbol])-abs2(problem.y[k,symbol]))
      end
      for part in 2:P
        b = weights[part]*problem.views[part,k,symbol]
        gtheta[part,symbol] += 2a*imag(conj(residual)*b)
      end
    end
    for part in 2:P
      phase_anchor += lambda*state.theta[part,symbol]^2
      gtheta[part,symbol] += 2lambda*state.theta[part,symbol]
    end
  end
  terms = merge(base.terms,(;null_carriers,phase_anchor))
  (;loss=base.loss+null_carriers+phase_anchor,
    gradient=(;base.gradient.C,base.gradient.x,theta=gtheta),terms)
end

function _cwz_solve(problem, initial)
  m = problem.m
  theta = copy(initial.theta)
  _cwz_observation(problem,theta) # validate before constraining reference
  theta[1,:] .= 0.0
  # Exactly the same arithmetic as CZ when W has no free updates.
  if !m.cwz_update_weights || size(theta,1) == 1
    y = _cwz_observation(problem,theta)
    solved = _receiver6_solve(merge(problem,(;y)),initial)
    return (;state=merge(solved.state,(;theta)),trace=merge(solved.trace,
      (;weight_phase_change=0.0,weight_phases=copy(theta),update_weights=false)))
  end
  state = (C=copy(initial.C),x=clamp.(initial.x,-1.0,1.0),theta)
  state.x[problem.fixed] .= _pm.(problem.fixed_bits[problem.fixed])
  feasible = deepcopy(state)
  current = _cwz_objective_gradient(problem,state)
  first = current
  history = [current.loss]
  step_sizes,directional_derivatives = Float64[],Float64[]
  status = :steps_completed
  P,N,S = size(problem.views)
  lambda = m.cwz_phase_anchor/(S*max(P-1,1))
  htheta = zeros(Float64,P,S)
  for symbol in 1:S,part in 2:P
    htheta[part,symbol] = 2sum(abs2,@view problem.views[part,:,symbol])/
      (problem.nbits*problem.variances[symbol])+2lambda
  end
  for iteration in 1:m.receiver6_steps
    direction = _receiver6_directions(problem,state,current.gradient)
    m.receiver6_update_response || fill!(direction.C,0)
    m.receiver6_update_bits || fill!(direction.x,0)
    dtheta = -current.gradient.theta ./ max.(htheta,eps(Float64))
    accepted = false
    for backtrack in 0:16
      step = m.receiver6_step_size*0.5^backtrack
      trial = (C=state.C+step*direction.C,
        x=clamp.(state.x+step*direction.x,-1.0,1.0),theta=state.theta+step*dtheta)
      trial.x[problem.fixed] .= state.x[problem.fixed]
      evaluation = _cwz_objective_gradient(problem,trial)
      if isfinite(evaluation.loss) && evaluation.loss < current.loss
        push!(directional_derivatives,2real(dot(current.gradient.C,trial.C-state.C))+
          dot(current.gradient.x,trial.x-state.x)+dot(current.gradient.theta,trial.theta-state.theta))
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
  (;state,trace=(;blocks=NamedTuple[],initial_objective=first.loss,final_objective=current.loss,
    initial_terms=first.terms,final_terms=current.terms,objective_history=history,
    step_sizes,directional_derivatives,accepted_steps=length(history)-1,
    steps_requested=m.receiver6_steps,status,
    initial_constraint_rms_change=sqrt(mean(abs2,feasible.x-initial.x)),
    bit_rms_change=sqrt(mean(abs2,state.x-feasible.x)),
    bit_sign_changes=count(i -> signbit(state.x[i]) != signbit(feasible.x[i]),eachindex(state.x)),
    response_change=norm(state.C-feasible.C),weight_phase_change=norm(state.theta-feasible.theta),
    weight_phases=copy(state.theta),preconditioner=:positive_diagonal_curvature,
    update_response=m.receiver6_update_response,update_bits=m.receiver6_update_bits,update_weights=true))
end

function _cwz_phase_curvature(problem)
  m = problem.m
  P,N,S = size(problem.views)
  lambda = m.cwz_phase_anchor/(S*max(P-1,1))
  curvature = zeros(Float64,P,S)
  for symbol in 1:S,part in 2:P
    curvature[part,symbol] = 2sum(abs2,@view problem.views[part,:,symbol])/
      (problem.nbits*problem.variances[symbol])+2lambda
  end
  curvature
end

function _cwz_alternating_solve(problem, initial)
  m = problem.m
  theta = copy(initial.theta)
  _cwz_observation(problem,theta)
  theta[1,:] .= 0.0
  state = (C=copy(initial.C),x=clamp.(initial.x,-1.0,1.0),theta)
  state.x[problem.fixed] .= _pm.(problem.fixed_bits[problem.fixed])
  feasible = deepcopy(state)
  current = _cwz_objective_gradient(problem,state)
  first = current
  history = [current.loss]
  blocks = NamedTuple[]
  step_sizes,directional_derivatives = Float64[],Float64[]
  objective_evaluations = 1
  free_weights = m.cwz_update_weights && size(theta,1) > 1
  schedule = Symbol[]
  (m.receiver6_update_response || m.receiver6_update_bits) && push!(schedule,:cz)
  free_weights && push!(schedule,:wz)
  phase_curvature = _cwz_phase_curvature(problem)
  status = isempty(schedule) ? :no_active_blocks : :steps_completed
  cycle_accepted = false

  for attempt in 1:(isempty(schedule) ? 0 : m.receiver6_steps)
    block = schedule[mod1(attempt,length(schedule))]
    start = state
    initial_objective = current.loss
    update_response = block === :cz && m.receiver6_update_response
    direction = _receiver6_directions(problem,state,current.gradient;
      update_response,update_bits=m.receiver6_update_bits)
    dC,dx = direction.C,direction.x
    dtheta = block === :wz ?
      -current.gradient.theta ./ max.(phase_curvature,eps(Float64)) : nothing
    dtheta === nothing || (dtheta[1,:] .= 0.0)
    active_direction = (dC !== nothing && any(!iszero,dC)) ||
      (dx !== nothing && any(!iszero,dx)) ||
      (dtheta !== nothing && any(!iszero,dtheta))
    accepted = false
    evaluations = 0
    accepted_step = 0.0
    accepted_derivative = 0.0
    backtracks = 0
    if active_direction
      for backtrack in 0:16
        step = m.receiver6_step_size*0.5^backtrack
        trial_C = dC === nothing ? state.C : state.C+step*dC
        trial_x = dx === nothing ? state.x : clamp.(state.x+step*dx,-1.0,1.0)
        dx === nothing || (trial_x[problem.fixed] .= state.x[problem.fixed])
        trial_theta = dtheta === nothing ? state.theta : state.theta+step*dtheta
        dtheta === nothing || (trial_theta[1,:] .= 0.0)
        trial = (C=trial_C,x=trial_x,theta=trial_theta)
        evaluation = _cwz_objective_gradient(problem,trial)
        evaluations += 1
        if isfinite(evaluation.loss) && evaluation.loss < current.loss
          accepted_derivative =
            (dC === nothing ? 0.0 : 2step*real(dot(current.gradient.C,dC)))+
            (dx === nothing ? 0.0 :
              sum(current.gradient.x[i]*(trial.x[i]-state.x[i]) for i in eachindex(state.x)))+
            (dtheta === nothing ? 0.0 : step*dot(current.gradient.theta,dtheta))
          accepted_step = step
          backtracks = backtrack
          state,current = trial,evaluation
          push!(history,current.loss)
          push!(step_sizes,step)
          push!(directional_derivatives,accepted_derivative)
          accepted = true
          break
        end
        backtracks = backtrack+1
      end
    end
    objective_evaluations += evaluations
    push!(blocks,(;block,accepted,initial_objective,final_objective=current.loss,
      objective_evaluations=evaluations,backtracks,step_size=accepted_step,
      directional_derivative=accepted_derivative,
      response_change=accepted && dC !== nothing ? accepted_step*norm(dC) : 0.0,
      bit_rms_change=dx === nothing ? 0.0 :
        sqrt(sum(abs2(state.x[i]-start.x[i]) for i in eachindex(state.x))/length(state.x)),
      weight_phase_change=accepted && dtheta !== nothing ? accepted_step*norm(dtheta) : 0.0))
    cycle_accepted |= accepted
    if length(schedule) == 1
      if !accepted
        status = :line_search_stalled
        break
      end
    elseif block === last(schedule)
      if !cycle_accepted
        status = :block_cycle_stalled
        break
      end
      cycle_accepted = false
    end
  end

  (;state,trace=(;algorithm=:alternating_cwz_no_bp,
    initial_objective=first.loss,final_objective=current.loss,
    initial_terms=first.terms,final_terms=current.terms,objective_history=history,
    blocks,block_attempts=length(blocks),objective_evaluations,
    step_sizes,directional_derivatives,accepted_steps=length(history)-1,
    steps_requested=m.receiver6_steps,status,
    initial_constraint_rms_change=sqrt(mean(abs2,feasible.x-initial.x)),
    bit_rms_change=sqrt(mean(abs2,state.x-feasible.x)),
    bit_sign_changes=count(i -> signbit(state.x[i]) != signbit(feasible.x[i]),eachindex(state.x)),
    response_change=norm(state.C-feasible.C),weight_phase_change=norm(state.theta-feasible.theta),
    weight_phases=copy(state.theta),preconditioner=:positive_diagonal_curvature,
    update_response=m.receiver6_update_response,update_bits=m.receiver6_update_bits,
    update_weights=free_weights))
end

function _cwz_alternating_candidate(m, code, layouts, observations)
  problems = [_cwz_problem(m,code,layouts,observations;cfo)
              for cfo in m.receiver6_cfo_candidates]
  zero_index = findfirst(p -> iszero(p.cfo),problems)
  order = sortperm(problems;by=p -> (p.pilot_score,abs(p.cfo),p.cfo))
  chosen = [zero_index; filter(!=(zero_index),order)[1:m.receiver6_cfo_keep-1]]
  reference_pilot_score = problems[zero_index].pilot_score
  records = NamedTuple[]
  traces = NamedTuple[]
  best = nothing

  function retain(problem,state,metrics;kind,temperature,round,solve=nothing)
    bits = metrics .> 0
    syndrome = _syndrome_weight(code,bits)
    known_ok = all(bits[problem.fixed] .== problem.fixed_bits[problem.fixed])
    score = _receiver6_candidate_score(problem,metrics)
    objective = solve === nothing ? _cwz_objective_gradient(problem,state).loss :
      solve.trace.final_objective
    tolerance = 64eps(Float64)*max(1.0,abs(reference_pilot_score))
    admissible = known_ok && isfinite(score) &&
      problem.pilot_score <= reference_pilot_score+tolerance
    record = (;cfo_subcarriers=problem.cfo,kind,temperature,round,syndrome,
      known_bits_valid=known_ok,score,objective,pilot_score=problem.pilot_score,
      admissible,response_change=solve === nothing ? 0.0 : solve.trace.response_change,
      bit_rms_change=solve === nothing ? 0.0 : solve.trace.bit_rms_change,
      weight_phase_change=solve === nothing ? 0.0 : solve.trace.weight_phase_change,
      accepted_steps=solve === nothing ? 0 : solve.trace.accepted_steps,
      block_attempts=solve === nothing || !hasproperty(solve.trace,:block_attempts) ? 0 : solve.trace.block_attempts,
      objective_evaluations=solve === nothing || !hasproperty(solve.trace,:objective_evaluations) ? 1 : solve.trace.objective_evaluations)
    push!(records,record)
    preferred = admissible && (best === nothing || !best.record.admissible ||
      (!known_ok,syndrome != 0,syndrome,score) <
      (!best.record.known_bits_valid,best.record.syndrome != 0,
       best.record.syndrome,best.record.score))
    preferred && (best=(;problem,state,metrics,record,index=length(records)))
    nothing
  end

  for index in chosen
    problem = problems[index]
    neutral = _cwz_initial_state(problem,zeros(code.n))
    channel = clamp.(_cwz_channel_llrs(problem,neutral),-_LLR_CLIP,_LLR_CLIP)
    _apply_inner_clamps!(m,code,channel)
    seed = _cwz_initial_state(problem,tanh.(channel./2))
    retain(problem,seed,-copy(seed.x);kind=:channel_seed,temperature=1.0,round=0)
    for temperature in m.receiver6_temperatures
      state = _cwz_initial_state(problem,tanh.(channel./(2temperature)))
      for round in 1:m.receiver6_rounds
        solved = m.receiver6_algorithm === :simultaneous_cwz_no_bp ?
          _cwz_solve(problem,state) : _cwz_alternating_solve(problem,state)
        state = solved.state
        metrics = -copy(state.x)
        retain(problem,state,metrics;kind=m.receiver6_algorithm,
          temperature,round,solve=solved)
        record = last(records)
        push!(traces,merge(solved.trace,(;cfo_subcarriers=problem.cfo,temperature,round,
          syndrome=record.syndrome,known_bits_valid=record.known_bits_valid)))
      end
    end
  end

  best === nothing && error("joint CWZ has no finite alternating candidate passing its pilot screen")
  selected = best
  syndrome = selected.record.syndrome
  valid = syndrome == 0
  trace = (;mode=:joint_cwz,receiver6_algorithm=m.receiver6_algorithm,
    ldpc_scope=m.ldpc_scope,ofdm_symbols=length(layouts),codewords=1,
    parameterization=:continuous_bipolar_bits,
    objective=:gaussian_residual_code_polynomial_phase_anchor,
    likelihood=:pilot_variance,noise_model=:unit_phase_full_fft_diagonal,
    ici_half_width=m.joint_ici_half_width,decoder=:none,decoder_calls=0,
    decoder_syndrome=syndrome,decoder_valid=valid,bp_iterations=0,
    decoder_iterations=0,feedback=:none,decision=:relaxed_bit_sign,
    selection=:pilot_screen_then_syndrome_then_frozen_response_score,
    parameter_updates=m.receiver6_algorithm === :simultaneous_cwz_no_bp ?
      :simultaneous_CWZ_gradient_descent : :alternating_CZ_WZ_gradient_descent,
    initialization=:conditional_channel_llrs,
    fallback_used=selected.record.kind === :channel_seed,selected_candidate=selected.index,
    selected_kind=selected.record.kind,
    selected_cfo_subcarriers=selected.problem.cfo,
    selected_response_change=selected.record.response_change,
    selected_bit_rms_change=selected.record.bit_rms_change,
    selected_weight_phase_change=selected.record.weight_phase_change,
    selected_accepted_steps=selected.record.accepted_steps,
    selected_objective=selected.record.objective,
    partial_fft_parts=m.partial_fft_parts,fixed_reference_segment=1,
    phase_anchor=m.cwz_phase_anchor,configured_update_weights=m.cwz_update_weights,
    update_weights=m.cwz_update_weights && m.partial_fft_parts > 1 && m.receiver6_steps > 0,
    pilot_variance=selected.problem.variances .* selected.problem.scales.^2,
    acquisition_candidates=[(;cfo_subcarriers=p.cfo,pilot_score=p.pilot_score,retained=i in chosen)
                            for (i,p) in enumerate(problems)],
    candidates=records,rounds=traces,
    accepted_steps=sum(t.accepted_steps for t in traces),
    block_attempts=sum(hasproperty(t,:block_attempts) ? t.block_attempts : 0 for t in traces),
    objective_evaluations=sum(record.objective_evaluations for record in records),
    gradient_rounds=length(traces),parity_checks=length(code.check_vars))
  m.receiver_trace === nothing && (m.receiver_trace = NamedTuple[])
  push!(m.receiver_trace,trace)
  pilot_mse = mean(_pilot_mse(p.layout,
    _residual_pilot_equalize(m,p.layout,copy(p.full_fft))) for p in selected.problem.locals)
  (;lpost_metric=selected.metrics,valid,syndrome,pilot_mse)
end

_cwz_channel_llrs(problem,state) =
  _receiver6_channel_llrs(merge(problem,(;y=_cwz_observation(problem,state.theta))),state)
