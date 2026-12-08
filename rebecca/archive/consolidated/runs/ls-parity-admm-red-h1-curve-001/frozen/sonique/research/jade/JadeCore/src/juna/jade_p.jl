# JADE-P adds phase-only segment weights to the JADE calculation.
# The phase multipliers act on disjoint time intervals before the FFT. For
# fixed phases this operation is
# unitary, so white input noise remains white without redundant-view weights.
# The fitted response remains banded; neither the finite band nor the frozen
# pilot variance makes this a full posterior or a globally optimal decoder.

const _PAPER_MODE_JADE_P = _MODE_JADE_P

function JADEPModulation(; kwargs...)
  _require_receiver_keyword(kwargs,:mode,(_PAPER_MODE_JADE_P,_MODE_JOINT_CWZ))
  _require_receiver_keyword(kwargs,:receiver6_algorithm,(:joint_gradient,))
  _require_receiver_keyword(kwargs,:receiver6_selection,(:gradient,))
  _require_receiver_keywords(kwargs,(:jade_p_update_phases,:cwz_update_weights),(true,))
  modulation = Modulation(; (; baseline_likelihood=:pilot_variance, kwargs...,
    mode=_MODE_JADE_P,jade_p_update_phases=true)...)
  modulation.partial_fft_parts > 1 || throw(ArgumentError(
    "JADE-P requires more than one partial-FFT segment"))
  modulation.jade_gradient_steps > 0 || throw(ArgumentError(
    "JADE-P requires at least one gradient step"))
  modulation
end

function _jade_p_problem(m, code, layouts, observations; cfo=0.0)
  base = _jade_problem(m,code,layouts,observations;cfo)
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

_jade_p_initial_state(problem, xi) =
  (C=copy(problem.C0),xi,vartheta=zeros(problem.m.partial_fft_parts,length(problem.locals)))

function _jade_p_observation(problem, vartheta)
  P,N,S = size(problem.views)
  size(vartheta) == (P,S) || throw(DimensionMismatch("one phase per segment and symbol required"))
  all(isfinite,vartheta) || throw(ArgumentError("segment phases must be finite"))
  # First segment is fixed at unity, including during finite differences.
  # Writing only the change preserves JADE bit-for-bit at unity weights.
  y = copy(problem.y)
  for symbol in 1:S,part in 2:P
    delta = cis(vartheta[part,symbol])-1
    iszero(delta) && continue
    for k in 1:N
      y[k,symbol] += delta*problem.views[part,k,symbol]
    end
  end
  y
end

function _jade_p_objective_gradient(problem, state)
  y = _jade_p_observation(problem,state.vartheta)
  base = _jade_objective_gradient(merge(problem,(;y)),state)
  P,N,S = size(problem.views)
  gvartheta = zeros(Float64,P,S)
  phase_penalty,null_carriers = 0.0,0.0
  lambda = problem.m.jade_p_phase_penalty_weight/(S*max(P-1,1))
  for (symbol,p) in enumerate(problem.locals)
    soft_symbols = _jade_symbols(p,state.xi)
    phase_multipliers = cis.(@view state.vartheta[:,symbol])
    a = 1/(problem.nbits*problem.variances[symbol])
    for k in 1:N
      residual = -y[k,symbol]
      for d in axes(state.C,1)
        q = p.neighbor_idx[d,k]
        q == 0 || (residual += state.C[d,k,symbol]*soft_symbols[q])
      end
      # These terms are constant for JADE, but depend on the phases for
      # JADE-P. Subtract only the original constant, so the zero-phase loss
      # is exactly the JADE loss.
      if p.active_slots[k] == 0
        null_carriers += a*(abs2(y[k,symbol])-abs2(problem.y[k,symbol]))
      end
      for part in 2:P
        b = phase_multipliers[part]*problem.views[part,k,symbol]
        gvartheta[part,symbol] += 2a*imag(conj(residual)*b)
      end
    end
    for part in 2:P
      phase_penalty += lambda*state.vartheta[part,symbol]^2
      gvartheta[part,symbol] += 2lambda*state.vartheta[part,symbol]
    end
  end
  terms = merge(base.terms,(;null_carriers,phase_penalty))
  (;loss=base.loss+null_carriers+phase_penalty,
    gradient=(;base.gradient.C,base.gradient.xi,vartheta=gvartheta),terms)
end

function _jade_p_solve(problem, initial)
  m = problem.m
  vartheta = copy(initial.vartheta)
  _jade_p_observation(problem,vartheta) # validate before constraining reference
  vartheta[1,:] .= 0.0
  # Exactly the same arithmetic as JADE when the phases have no free updates.
  if !m.jade_p_update_phases || size(vartheta,1) == 1
    y = _jade_p_observation(problem,vartheta)
    solved = _jade_solve(merge(problem,(;y)),initial)
    return (;state=merge(solved.state,(;vartheta)),trace=merge(solved.trace,
      (;phase_change=0.0,phases=copy(vartheta),update_phases=false)))
  end
  state = (C=copy(initial.C),xi=clamp.(initial.xi,-1.0,1.0),vartheta)
  state.xi[problem.fixed] .= _pm.(problem.fixed_bits[problem.fixed])
  feasible = deepcopy(state)
  current = _jade_p_objective_gradient(problem,state)
  first = current
  history = [current.loss]
  step_sizes,directional_derivatives = Float64[],Float64[]
  status = :steps_completed
  P,N,S = size(problem.views)
  lambda = m.jade_p_phase_penalty_weight/(S*max(P-1,1))
  hvartheta = zeros(Float64,P,S)
  for symbol in 1:S,part in 2:P
    hvartheta[part,symbol] = 2sum(abs2,@view problem.views[part,:,symbol])/
      (problem.nbits*problem.variances[symbol])+2lambda
  end
  for iteration in 1:m.jade_gradient_steps
    direction = _jade_directions(problem,state,current.gradient)
    m.jade_update_channel_response || fill!(direction.C,0)
    m.jade_update_relaxed_bits || fill!(direction.xi,0)
    dvartheta = -current.gradient.vartheta ./ max.(hvartheta,eps(Float64))
    accepted = false
    for backtrack in 0:16
      step = m.jade_initial_step_size*0.5^backtrack
      trial = (C=state.C+step*direction.C,
        xi=clamp.(state.xi+step*direction.xi,-1.0,1.0),
        vartheta=state.vartheta+step*dvartheta)
      trial.xi[problem.fixed] .= state.xi[problem.fixed]
      evaluation = _jade_p_objective_gradient(problem,trial)
      if isfinite(evaluation.loss) && evaluation.loss < current.loss
        push!(directional_derivatives,2real(dot(current.gradient.C,trial.C-state.C))+
          dot(current.gradient.xi,trial.xi-state.xi)+
          dot(current.gradient.vartheta,trial.vartheta-state.vartheta))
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
    steps_requested=m.jade_gradient_steps,status,
    initial_constraint_rms_change=sqrt(mean(abs2,feasible.xi-initial.xi)),
    bit_rms_change=sqrt(mean(abs2,state.xi-feasible.xi)),
    bit_sign_changes=count(i -> signbit(state.xi[i]) != signbit(feasible.xi[i]),eachindex(state.xi)),
    response_change=norm(state.C-feasible.C),phase_change=norm(state.vartheta-feasible.vartheta),
    phases=copy(state.vartheta),preconditioner=:positive_diagonal_curvature,
    update_channel_response=m.jade_update_channel_response,
    update_relaxed_bits=m.jade_update_relaxed_bits,update_phases=true))
end

_jade_p_channel_llrs(problem,state) =
  _jade_channel_llrs(merge(problem,(;y=_jade_p_observation(problem,state.vartheta))),state)

# Private compatibility names retain the former x and theta state fields.
const _cwz_problem = _jade_p_problem
_cwz_initial_state(problem, x) =
  (C=copy(problem.C0),x,theta=zeros(problem.m.partial_fft_parts,length(problem.locals)))
_cwz_observation(problem, theta) = _jade_p_observation(problem,theta)

function _cwz_objective_gradient(problem, state)
  evaluated = _jade_p_objective_gradient(problem,
    (C=state.C,xi=state.x,vartheta=state.theta))
  merge(evaluated,(;gradient=(C=evaluated.gradient.C,x=evaluated.gradient.xi,
    theta=evaluated.gradient.vartheta),terms=_legacy_jade_terms(evaluated.terms)))
end

function _cwz_solve(problem, initial)
  solved = _jade_p_solve(problem,(C=initial.C,xi=initial.x,vartheta=initial.theta))
  (;state=(C=solved.state.C,x=solved.state.xi,theta=solved.state.vartheta),
    trace=_legacy_jade_round(solved.trace))
end

_cwz_channel_llrs(problem, state) = _jade_p_channel_llrs(problem,
  (C=state.C,xi=state.x,vartheta=state.theta))
