# Diagnostic representation of the deployed finite-sweep normalized min-sum
# equations. It does not change the receiver's decoder or its candidate rule.

function _minsum_auxiliary_trace(m::Modulation, code::_Code, physical_llrs;
                                 message_block_k::Int=code.k)
  length(physical_llrs) == code.n ||
    throw(DimensionMismatch("one physical LLR is required per coded bit"))
  1 <= m.bp_iterations <= 1000 ||
    throw(ArgumentError("bp_iterations must be in 1:1000"))
  all(isfinite, physical_llrs) ||
    throw(ArgumentError("finite physical LLRs required"))

  # Receiver 6/7 and CWZ clip physical evidence before applying finite inner
  # pilot clamps. Messages and posterior LLRs themselves are not clipped.
  applied = clamp.(Float64.(physical_llrs), -_LLR_CLIP, _LLR_CLIP)
  _apply_inner_clamps!(m, code, applied, message_block_k)

  q = [[applied[i] for i in row] for row in code.check_vars]
  r = [zeros(Float64, length(row)) for row in code.check_vars]
  posterior = copy(applied)
  bits = falses(code.n)
  q_before = Vector{typeof(q)}()
  r_after = Vector{typeof(r)}()
  q_after = Vector{typeof(q)}()
  posterior_by_sweep = Vector{Vector{Float64}}()
  bits_by_sweep = BitVector[]
  syndrome_by_sweep = Int[]

  for _ in 1:m.bp_iterations
    push!(q_before, deepcopy(q))
    @inbounds for c in eachindex(code.check_vars)
      _bp_check_normalized_min_sum!(r[c], q[c])
    end
    push!(r_after, deepcopy(r))

    @inbounds for i in 1:code.n
      total = applied[i]
      for (c, a) in code.var_edges[i]
        total += r[c][a]
      end
      posterior[i] = total
      bits[i] = total < 0.0
      for (c, a) in code.var_edges[i]
        q[c][a] = total - r[c][a]
      end
    end
    push!(posterior_by_sweep, copy(posterior))
    push!(bits_by_sweep, copy(bits))
    push!(q_after, deepcopy(q))
    syndrome = _syndrome_weight(code, bits)
    push!(syndrome_by_sweep, syndrome)
    syndrome == 0 && break
  end

  iterations = length(syndrome_by_sweep)
  syndrome = last(syndrome_by_sweep)
  (; applied, q_before, r_after, q_after, posterior_by_sweep,
     bits_by_sweep, syndrome_by_sweep, posterior=copy(posterior),
     extrinsic=posterior-applied, iterations, limit=m.bp_iterations,
     syndrome, valid=syndrome==0)
end

function _minsum_auxiliary_residuals(code::_Code, trace)
  T = trace.iterations
  T == length(trace.q_before) == length(trace.r_after) ==
       length(trace.q_after) == length(trace.posterior_by_sweep) ==
       length(trace.bits_by_sweep) == length(trace.syndrome_by_sweep) ||
    throw(DimensionMismatch("auxiliary sweep arrays must have equal lengths"))
  length(trace.applied) == code.n ||
    throw(DimensionMismatch("auxiliary input differs from code length"))

  initial = checks = posterior = variable = continuity = 0.0
  discrete_ok = 1 <= T <= trace.limit &&
    (trace.syndrome == 0 || T == trace.limit) &&
    trace.syndrome == last(trace.syndrome_by_sweep) &&
    trace.valid == (trace.syndrome == 0) &&
    trace.posterior == last(trace.posterior_by_sweep) &&
    trace.extrinsic == trace.posterior-trace.applied &&
    all(trace.syndrome_by_sweep[t] != 0 for t in 1:T-1)

  for t in 1:T
    length(trace.q_before[t]) == length(code.check_vars) ==
      length(trace.r_after[t]) == length(trace.q_after[t]) ||
      throw(DimensionMismatch("auxiliary check arrays differ from graph"))
    length(trace.posterior_by_sweep[t]) == code.n ==
      length(trace.bits_by_sweep[t]) ||
      throw(DimensionMismatch("auxiliary variable arrays differ from graph"))
    for c in eachindex(code.check_vars)
      row = code.check_vars[c]
      length(trace.q_before[t][c]) == length(row) ==
        length(trace.r_after[t][c]) == length(trace.q_after[t][c]) ||
        throw(DimensionMismatch("auxiliary edge arrays differ from graph"))
      expected = similar(trace.r_after[t][c])
      _bp_check_normalized_min_sum!(expected, trace.q_before[t][c])
      for (a, i) in enumerate(row)
        checks = max(checks, abs(trace.r_after[t][c][a]-expected[a]))
        if t == 1
          initial = max(initial, abs(trace.q_before[t][c][a]-trace.applied[i]))
        else
          continuity = max(continuity,
            abs(trace.q_before[t][c][a]-trace.q_after[t-1][c][a]))
        end
      end
    end
    for i in 1:code.n
      total = trace.applied[i]
      for (c, a) in code.var_edges[i]
        total += trace.r_after[t][c][a]
      end
      posterior = max(posterior,
        abs(trace.posterior_by_sweep[t][i]-total))
      discrete_ok &= trace.bits_by_sweep[t][i] ==
        (trace.posterior_by_sweep[t][i] < 0.0)
      for (c, a) in code.var_edges[i]
        expected = trace.posterior_by_sweep[t][i]-trace.r_after[t][c][a]
        variable = max(variable, abs(trace.q_after[t][c][a]-expected))
      end
    end
    discrete_ok &= trace.syndrome_by_sweep[t] ==
      _syndrome_weight(code, trace.bits_by_sweep[t])
  end
  fields = (initial, checks, posterior, variable, continuity)
  max_abs = all(isfinite, fields) && discrete_ok ? maximum(fields) : Inf
  (; max_abs, initial, checks, posterior, variable, continuity, discrete_ok)
end

# The two-argument check certifies only the message recurrence given its
# applied input. This overload also certifies the receiver's input preparation
# and configured sweep cap. The caller supplies the physical LLRs; this does
# not certify the channel calculation that produced them.
function _minsum_auxiliary_residuals(m::Modulation, code::_Code,
                                     physical_llrs, trace;
                                     message_block_k::Int=code.k)
  length(physical_llrs) == code.n ||
    throw(DimensionMismatch("one physical LLR is required per coded bit"))
  1 <= m.bp_iterations <= 1000 ||
    throw(ArgumentError("bp_iterations must be in 1:1000"))
  all(isfinite, physical_llrs) ||
    throw(ArgumentError("finite physical LLRs required"))

  expected = clamp.(Float64.(physical_llrs), -_LLR_CLIP, _LLR_CLIP)
  _apply_inner_clamps!(m, code, expected, message_block_k)
  recurrence = _minsum_auxiliary_residuals(code, trace)
  input = maximum(abs.(trace.applied .- expected); init=0.0)
  configured_limit_ok = trace.limit == m.bp_iterations
  max_abs = configured_limit_ok && isfinite(input) ?
    max(recurrence.max_abs, input) : Inf
  merge(recurrence, (; input, configured_limit_ok, max_abs))
end

function _minsum_auxiliary_target(trace; damping::Real=0.5,
                                  temperature::Real=1.0)
  isfinite(damping) && 0 <= damping <= 1 ||
    throw(ArgumentError("damping must be finite and in [0,1]"))
  isfinite(temperature) && temperature > 0 ||
    throw(ArgumentError("temperature must be finite and positive"))
  tanh.(clamp.(trace.applied .+ damping .* trace.extrinsic,
               -_LLR_CLIP, _LLR_CLIP) ./ (2temperature))
end
