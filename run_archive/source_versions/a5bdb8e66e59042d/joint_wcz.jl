# Receiver 5 shares Receiver 4's banded observation model, with independent
# combiner weights coupled to that model through the same relaxed coded bits.
# Complex gradients use dL/dconj(x); real-coordinate derivatives are 2Re/2Im.
function _joint_wcz_objective_gradient(problem, state, relaxation, parity, symbol_gradient)
  forward = _joint_response_objective_gradient(problem, state, relaxation, parity, symbol_gradient)
  # The forward result already includes the observation and parity gradients.
  # Accumulate only the additional combined-symbol derivatives below.
  fill!(symbol_gradient, 0)
  w, scale = problem.weights, problem.observation_scale
  P = size(problem.observations, 1)
  gW = zero(state.W)
  pilot_mask = falses(length(relaxation.symbols))
  pilot_mask[problem.pilot_idx] .= true
  data_count = count(k -> !pilot_mask[k], problem.data_idx)
  pilot_loss = 0.0
  tie_loss = 0.0
  for k in problem.active
    pilot = pilot_mask[k]
    # Fixed filler tones constrain C through the forward model. Known pilots
    # constrain W here once, even when they are also mapped codeword symbols.
    (pilot || problem.symbol_slots[k] > 0) || continue
    band = problem.band_ids[k]
    residual = dot(view(state.W, :, band), view(problem.observations, :, k)) -
      relaxation.symbols[k]
    a = pilot ? w.pilot / max(length(problem.pilot_idx), 1) : w.tie / max(data_count, 1)
    if pilot
      pilot_loss += a * abs2(residual)
    else
      tie_loss += a * abs2(residual)
    end
    for p in 1:P
      gW[p, band] += a * problem.observations[p, k] * conj(residual)
    end
    symbol_gradient[k] -= a * residual
  end
  # W is an equalizer, so its norm must follow the received channel gain.
  # Ridge regularization and fixed pilots replace Receiver 3's fixed norm.
  aW = w.combiner_regularization * scale / length(state.W)
  combiner_loss = aW * sum(abs2, state.W)
  gW .+= aW .* state.W
  # Adjacent bands are connected only at consecutive active physical bins.
  # Do not smooth across DC, an inactive gap, or the FFT wrap boundary.
  edges = Tuple{Int,Int}[]
  for (left, right) in problem.smooth_edges
    l = problem.band_ids[problem.active[left]]
    r = problem.band_ids[problem.active[right]]
    l != r && push!(edges, (l, r))
  end
  unique!(edges)
  aS = w.smoothness * scale / max(P * length(edges), 1)
  smoothness_loss = 0.0
  for (l, r) in edges, p in 1:P
    delta = state.W[p, r] - state.W[p, l]
    smoothness_loss += aS * abs2(delta)
    gW[p, r] += aS * delta
    gW[p, l] -= aS * delta
  end
  gz = forward.gradient.z + _joint_logit_gradient(problem, relaxation,
    symbol_gradient, zeros(problem.nbits), 0.0)
  terms = merge(forward.terms, (pilot=pilot_loss, tie=tie_loss,
    combiner_regularization=combiner_loss, smoothness=smoothness_loss))
  (loss=sum(values(terms)), gradient=(W=gW, C=forward.gradient.C, z=gz), terms=terms)
end
