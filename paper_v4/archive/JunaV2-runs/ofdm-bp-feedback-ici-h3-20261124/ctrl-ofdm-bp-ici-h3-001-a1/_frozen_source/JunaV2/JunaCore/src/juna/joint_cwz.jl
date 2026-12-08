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
  (;state,trace=(;initial_objective=first.loss,final_objective=current.loss,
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

_cwz_channel_llrs(problem,state) =
  _receiver6_channel_llrs(merge(problem,(;y=_cwz_observation(problem,state.theta))),state)
