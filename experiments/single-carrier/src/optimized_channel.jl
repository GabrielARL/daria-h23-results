# Specialize only the package-owned problem type; the frozen source remains
# unchanged. Its retained sparse factor is stored as Any. A function barrier
# restores the concrete factor/solution types before the O(number of channel
# coefficients) residual and scatter loops.
function S2.S1._refill_local!(channel::S2.S1.CoupledChannelCache,
                              local_pattern::S2.S1.LocalPattern,
                              problem::SCProblem, state::JC.State,
                              w::AbstractVector{<:Real},
                              config::JT.TemporalConfig)
    problem.causal_geometry[] && return _refill_causal_local!(channel,
        local_pattern, problem, state, w, config)
    values = nonzeros(local_pattern.normal)
    fill!(values, 0.0 + 0.0im)
    fill!(local_pattern.seen, false)
    offset = local_pattern.offset
    rhs = channel.rhs
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        rhs[offset + local_id] = 0.0 + 0.0im
    end

    local_problem = problem.locals[local_pattern.symbol]
    symbols = RC._joint_cz_symbols!(problem.symbols[local_pattern.symbol],
        local_problem, state.x)
    scale = 1.0 / problem.variances[local_pattern.symbol]
    expected_weight = config.robust.jc.expected_variance_weight
    for carrier in local_pattern.carrier_patterns
        weight = scale * w[carrier.row_index]
        @inbounds for a_index in eachindex(carrier.local_ids)
            left_id = carrier.local_ids[a_index]
            left_symbol = symbols[carrier.neighbors[a_index]]
            rhs[offset + left_id] += weight * conj(left_symbol) *
                problem.y[carrier.carrier, local_pattern.symbol]
            for b_index in eachindex(carrier.local_ids)
                S2.S1._accumulate!(values, local_pattern.seen,
                    carrier.normal_ptrs[a_index, b_index],
                    weight * conj(left_symbol) * symbols[carrier.neighbors[b_index]])
            end
        end
        @inbounds for index in eachindex(carrier.local_ids)
            pointer = carrier.variance_ptrs[index]
            pointer == 0 && continue
            variance = RC._joint_cz_expected_qpsk_variance(
                symbols[carrier.neighbors[index]])
            S2.S1._accumulate!(values, local_pattern.seen, pointer,
                weight * expected_weight * variance)
        end
    end

    anchor_weight = scale * config.robust.jc.channel_anchor_weight
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        S2.S1._accumulate!(values, local_pattern.seen,
            local_pattern.anchor_ptrs[local_id], anchor_weight)
        rhs[offset + local_id] += anchor_weight *
            problem.C0[local_pattern.global_indices[local_id]]
    end

    smooth_weight = scale * config.robust.jc.channel_smoothness_weight
    if smooth_weight > 0
        @inbounds for edge in local_pattern.smooth_patterns
            S2.S1._accumulate!(values, local_pattern.seen,
                edge.left_diagonal_ptr, smooth_weight)
            S2.S1._accumulate!(values, local_pattern.seen,
                edge.right_diagonal_ptr, smooth_weight)
            S2.S1._accumulate!(values, local_pattern.seen,
                edge.left_right_ptr, -smooth_weight)
            S2.S1._accumulate!(values, local_pattern.seen,
                edge.right_left_ptr, -smooth_weight)
            rhs[offset + edge.left_id] -= smooth_weight * edge.delta0
            rhs[offset + edge.right_id] += smooth_weight * edge.delta0
        end
    end
    all(local_pattern.seen) || error(
        "the frozen local channel pattern contains an unfilled numerical entry")
    nothing
end

function _finish_channel_update!(factor::F, problem::SCProblem,
                                 channel::S2.S1.CoupledChannelCache,
                                 state::JC.State, cache::S2.S1.SolveCache,
                                 kkt_tolerance::Real) where {F}
    system = S2.S1.cached_system(channel)
    cache.counters.linear_solve_attempts += 1
    solution = problem.channel_solution
    resize!(solution, system.variable_count)
    storage = problem.channel_numeric[]
    if storage isa ChannelNumericStorage && storage.normal === system.normal
        _channel_ldiv!(solution, factor, system.rhs, storage)
    else
        ldiv!(solution, factor, system.rhs)
    end
    cache.counters.linear_solves += 1
    residual = problem.channel_residual
    resize!(residual, system.variable_count)
    mul!(residual, Hermitian(system.normal), solution)
    @inbounds for i in eachindex(residual)
        residual[i] -= system.rhs[i]
    end
    blocks = JT.block_residuals(system, residual)
    @inbounds for (local_id, global_index) in enumerate(system.global_indices)
        state.C[global_index] = solution[local_id]
    end
    (; solved_variables=system.variable_count,
       maximum_absolute_kkt=blocks.maximum_absolute_kkt,
       maximum_relative_kkt=blocks.maximum_relative_kkt,
       system_relative_kkt=blocks.system_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=blocks.maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt=blocks.symbol_kkt,
       solver=:sparse_cholesky_weighted_normal_equations_coupled,
       conditional_exact=true, coupled=true,
       coupled_entries=system.coupled_entries)
end

function S2.S1.channel_update!(problem::SCProblem, state::JC.State,
                               w::AbstractVector{<:Real},
                               cache::S2.S1.SolveCache;
                               config::JT.TemporalConfig,
                               kkt_tolerance::Real=1e-10)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    JT.active_prior(config.prior) || error(
        "SPEED-S1 is registered only for the active coupled temporal prior")
    cache.poisoned && error(
        "the SPEED-S1 solve cache is poisoned after a failed factorization or solve")

    try
        channel = cache.channel
        if channel === nothing
            channel = S2.S1.build_channel_cache(problem, state, w; config,
                counters=cache.counters)
            cache.channel = channel
        else
            system = if problem.causal_geometry[]
                _refill_causal_channel!(channel, problem, state, w; config,
                    counters=cache.counters)
            else
                S2.S1.refill!(channel, problem, state, w; config,
                    counters=cache.counters)
            end
            cache.counters.numeric_factorization_attempts += 1
            _refactor_channel_factor!(problem, channel.factor, system.normal)
            cache.counters.numeric_factorizations += 1
        end
        _finish_channel_update!(channel.factor, problem, channel, state, cache,
            kkt_tolerance)
    catch
        cache.poisoned = true
        rethrow()
    end
end
