# Recursive least squares for the anchored partial-FFT receiver. The recursion
# uses wᴴy; public combining stores conj(w) and uses a direct weighted sum.
# Forgetting is fixed at one, so a complete pilot pass matches anchored ridge.
function _pfft_rls_weights(yparts, target_idx, targets, lambda::Real;
                           target_weights=nothing)
  length(target_idx) == length(targets) || throw(DimensionMismatch("one target per row"))
  _validate_target_weights(target_idx, target_weights)
  isfinite(lambda) && lambda >= 0 || throw(ArgumentError("RLS anchor must be finite and nonnegative"))
  parts = size(yparts, 1)
  parts > 0 || throw(ArgumentError("RLS requires at least one view"))
  all(k -> 1 <= k <= size(yparts, 2), target_idx) || throw(ArgumentError("RLS target bin outside FFT"))
  all(isfinite, targets) && all(isfinite, @view yparts[:, target_idx]) ||
    throw(ArgumentError("RLS rows must be finite"))
  weights = ones(ComplexF64, parts)
  if lambda == 0
    all((target_weights !== nothing && target_weights[row] == 0) ||
        all(iszero, @view yparts[:, bin]) for (row, bin) in enumerate(target_idx)) ||
      throw(ArgumentError("nonzero RLS rows require a positive anchor"))
    return weights
  end
  # Normalize both observations and targets: the anchor becomes one. This
  # avoids enormous inverse matrices when the received signal has low gain.
  scale = sqrt(Float64(lambda))
  inverse = Matrix{ComplexF64}(I, parts, parts)
  for (row, bin) in enumerate(target_idx)
    alpha = target_weights === nothing ? 1.0 : Float64(target_weights[row])
    alpha == 0 && continue
    y = yparts[:, bin] ./ scale
    target = targets[row] / scale
    direction = inverse * y
    denominator = 1 + alpha * real(dot(y, direction))
    isfinite(denominator) && denominator > 0 || throw(ArgumentError("invalid RLS denominator"))
    gain = (alpha / denominator) .* direction
    error = target - dot(weights, y)
    weights .+= gain .* conj(error)
    inverse .-= gain * direction'
    inverse .= (inverse .+ inverse') ./ 2
  end
  conj.(weights)
end

function _pfft_phase_project!(weights)
  for p in eachindex(weights)
    magnitude = abs(weights[p])
    weights[p] = magnitude > eps(Float64) ? weights[p] / magnitude : one(ComplexF64)
  end
  weights
end

# A response prediction excludes the scored pilot from interpolation. The
# combiner and decoded decisions still depend on all pilots. This score is a
# receiver-side consistency check, not an independent validation observation.
function _pfft_excluded_pilot_score(layouts, carriers)
  residual = energy = 0.0
  for (layout, received) in zip(layouts, carriers)
    count = length(layout.pilot_idx)
    count >= 2 || return Inf
    response = received[layout.pilot_idx] ./ layout.pilot_syms
    positions = layout.active_rank[layout.pilot_idx]
    for row in 1:count
      predicted = if row == 1
        response[2]
      elseif row == count
        response[count-1]
      else
        fraction = (positions[row] - positions[row-1]) / (positions[row+1] - positions[row-1])
        (1-fraction) * response[row-1] + fraction * response[row+1]
      end
      target = predicted * layout.pilot_syms[row]
      observed = received[layout.pilot_idx[row]]
      residual += abs2(observed - target)
      energy += abs2(observed) + abs2(target)
    end
  end
  energy > 0 ? residual / energy : Inf
end

function _pfft_rls_decode(m::Modulation, code::_Code, layouts, carriers; payload_nbits=nothing)
  likelihood = if _effective_baseline_likelihood(m) === :pilot_variance
    _baseline_metrics_from_carriers(m, code, layouts, carriers)
  else
    equalized = [_residual_pilot_equalize(m, layout, copy(received))
                 for (layout, received) in zip(layouts, carriers)]
    metrics, pilot_mse = m.ldpc_scope === :frame ?
      _frame_channel_metrics_from_equalized(m, code, layouts, equalized) :
      _channel_metrics_from_equalized(m, code.n, only(layouts), only(equalized))
    (; metrics, pilot_mse)
  end
  bp = _bp_decode(m, code, likelihood.metrics)
  crc = if m.ldpc_scope === :frame && m.frame_crc_bits == 16 && payload_nbits !== nothing
    framed = Vector{Float64}(undef, payload_nbits + 16)
    _write_payload_metrics!(framed, 1, m, code, bp.lpost_metric, length(framed))
    _frame_crc_valid(framed .> 0, 16)
  else
    nothing
  end
  (; bp..., crc, likelihood.pilot_mse, metrics=likelihood.metrics,
    score=_pfft_excluded_pilot_score(layouts, carriers))
end

function _pfft_decision_codeword(m::Modulation, code::_Code, metrics)
  message = Bool[metrics[code.invperm[code.n-code.k+p]] > 0 for p in 1:code.k]
  for p in 1:code.k
    _message_is_pilot(m, p, code.k) && (message[p] = _known_inner_bit(m, p))
  end
  _encode(code, message)
end

function _pfft_decision_rows(m::Modulation, code::_Code, layout::_Layout,
                             received, decoded, posterior)
  bins = copy(layout.pilot_idx)
  targets = ComplexF64[received[k] for k in bins]
  alpha = ones(Float64, length(bins))
  pilot_count = length(bins)
  pilot_set = Set(bins)
  response = received[bins] ./ layout.pilot_syms
  positions = layout.active_rank[bins]
  for (tone, k) in enumerate(layout.coded_idx)
    k in pilot_set && continue
    bits = layout.bit_indices[:, tone]
    indices = filter(>(0), bits) # the final block Q coordinate may be padding
    isempty(indices) && continue
    all(i -> abs(posterior[i]) >= m.partial_fft_dd_min_metric &&
      (posterior[i] > 0) == decoded[i], indices) || continue
    confidence = min(1.0, minimum(abs(posterior[i]) for i in indices) / _LLR_CLIP)
    symbol = ComplexF64(_pm(decoded[bits[1]]), bits[2] == 0 ? 1 : _pm(decoded[bits[2]])) / sqrt(2)
    h = _interp_response(positions, response, layout.active_rank[k])
    push!(bins, k)
    push!(targets, h * symbol)
    push!(alpha, m.partial_fft_dd_weight * confidence)
  end
  decision_rows = length(bins) - pilot_count
  total = sum(@view alpha[pilot_count+1:end])
  cap = m.partial_fft_dd_max_weight * pilot_count
  if total > cap
    @views alpha[pilot_count+1:end] .*= cap / total
  end
  order = sortperm(layout.active_rank[bins])
  (; bins=bins[order], targets=targets[order], alpha=alpha[order], decision_rows,
    decision_weight=min(total, cap), pilot_count)
end

function _pfft_dd_accept(seed, trial)
  # A passing seed codeword is retained. Without a CRC, accepting a different
  # valid codeword would have no receiver-side evidence of a corrected payload.
  seed.crc === true && trial.crc !== true && return :crc_regression
  seed.valid && !trial.valid && return :syndrome_regression
  if seed.valid && !(seed.crc === false && trial.crc === true) &&
      (seed.lpost_metric .> 0) != (trial.lpost_metric .> 0)
    return :codeword_changed
  end
  trial.syndrome > seed.syndrome && return :syndrome_regression
  isfinite(trial.score) && isfinite(seed.score) || return :pilot_score
  improved = trial.syndrome < seed.syndrome || (seed.crc === false && trial.crc === true)
  (improved ? trial.score <= seed.score :
    trial.score < seed.score - max(1e-12, 1e-8 * seed.score)) ||
    return :pilot_score
  :accepted
end

function _pfft_rls_candidate(m::Modulation, code::_Code, layouts, observations;
                              record_trace::Bool=true, profile::Symbol=m.mode, payload_nbits=nothing)
  predictions = NamedTuple[]
  weights = _frame_anchored_weights(m, layouts, observations; diagnostics=predictions)
  carriers = [vec(transpose(w) * parts) for (w, parts) in zip(weights, observations)]
  candidate = _pfft_rls_decode(m, code, layouts, carriers; payload_nbits)
  initial = candidate
  trials = NamedTuple[]
  attempts = accepted = rows_used = 0
  decoder_calls = 1
  reason = :disabled
  max_change = 0.0
  if m.partial_fft_decision_directed
    reason = :decoder_gate
    for pass in 1:m.partial_fft_dd_passes
      (candidate.valid || candidate.crc === true) || break
      decoded = _pfft_decision_codeword(m, code, candidate.lpost_metric)
      rows = [_pfft_decision_rows(m, code, layout, received, decoded, candidate.lpost_metric)
              for (layout, received) in zip(layouts, carriers)]
      used = sum(row.decision_rows for row in rows)
      reason = :no_reliable_rows
      used > 0 || break
      attempts += 1
      rows_used += used
      trial_weights = map(zip(layouts, observations, rows, weights)) do (layout, parts, row, current)
        row.decision_rows == 0 && return copy(current)
        # Keep the anchor determined by known tones, independent of DD count.
        energy = sum(abs2, @view parts[:, layout.pilot_idx])
        lambda = _PFFT_ANCHOR * energy / m.partial_fft_parts
        _pfft_phase_project!(_pfft_rls_weights(parts, row.bins, row.targets, lambda;
          target_weights=row.alpha))
      end
      change = maximum(norm(a-b) for (a,b) in zip(weights, trial_weights))
      max_change = max(max_change, change)
      trial_carriers = [vec(transpose(w) * parts) for (w, parts) in zip(trial_weights, observations)]
      trial = _pfft_rls_decode(m, code, layouts, trial_carriers; payload_nbits)
      decoder_calls += 1
      reason = _pfft_dd_accept(candidate, trial)
      push!(trials, (; pass, decision_rows=used, decision_weight=sum(r.decision_weight for r in rows),
        pilot_rows=sum(r.pilot_count for r in rows), weight_change=change,
        before_score=candidate.score, after_score=trial.score,
        before_syndrome=candidate.syndrome, after_syndrome=trial.syndrome,
        before_crc=candidate.crc, after_crc=trial.crc, reason))
      reason === :accepted || break
      accepted += 1
      candidate, carriers, weights = trial, trial_carriers, trial_weights
    end
  end
  if record_trace
    m.receiver_trace === nothing && (m.receiver_trace = NamedTuple[])
    push!(m.receiver_trace, (; mode=profile, ldpc_scope=m.ldpc_scope,
      ofdm_symbols=length(layouts), codewords=1, decoder_syndrome=candidate.syndrome,
      decoder_valid=candidate.valid, decoder_calls, decoder_iterations=candidate.iterations,
      bp_iterations=m.bp_iterations, bp_input=:channel_metrics,
      partial_fft_combiner=:rls, baseline_likelihood=_effective_baseline_likelihood(m),
      combiner_predictions=predictions, dd_attempts=attempts, dd_accepted=accepted,
      dd_rows=rows_used, dd_weight_change=max_change, dd_reason=reason, dd_trials=trials,
      fallback_used=m.partial_fft_decision_directed && accepted == 0,
      initial_syndrome=initial.syndrome, initial_pilot_score=initial.score,
      final_pilot_score=candidate.score))
  end
  (; candidate.lpost_metric, candidate.valid, candidate.syndrome, candidate.pilot_mse)
end
