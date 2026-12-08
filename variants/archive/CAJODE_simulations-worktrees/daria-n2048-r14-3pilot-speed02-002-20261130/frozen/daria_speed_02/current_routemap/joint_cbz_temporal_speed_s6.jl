module JointCBZTemporalSpeedS6

# DARIA-SPEED-02
#
# SPEED-S6 leaves SPEED-S5's receiver, update order, sparse systems, and
# returned scientific records unchanged.  It only gives repeated diagnostic
# evaluation a solve-local owner: observation energies, robust weights, the
# active-row mask, mapped symbols, and temporal coupling topology are built or
# allocated once and refilled thereafter.  Runtime-sized arrays deliberately
# remain heap objects; their lifetime, rather than their placement, is the
# optimization.

using LinearAlgebra
using SparseArrays
using Statistics

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS5)
    const S5 = getfield(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS5)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s5.jl"))
    const S5 = JointCBZTemporalSpeedS5
end

const S2 = S5.S2
const S1 = S5.S1
const RX = S5.RX
const JT = S5.JT
const JR = S5.JR
const JC = S5.JC
const Core = S5.Core
const Parity = S5.Parity

export RX, JT, JR, JC, EvaluationCache, SolveCache, cache_record,
       workspace_record, evaluation_record, cached_system, pattern_matches,
       audit_records, observation_energies!, weights!, base_objective!,
       robust_objective!, robust_surrogate!, temporal_term!, objective!,
       surrogate!, bit_workspace!, majorizer!, channel_update!, step!, solve

const majorizer! = S5.majorizer!

"""Solve-local storage for exact-order objective and weight evaluation."""
mutable struct EvaluationCache
    problem::Any
    energies::Vector{Float64}
    weights::Vector{Float64}
    diagnostic_energies::Vector{Float64}
    diagnostic_weights::Vector{Float64}
    active_rows::BitVector
    symbols::Vector{Vector{ComplexF64}}
    temporal_pairs::Vector{Vector{Tuple{Int,Int}}}
    temporal_values::Vector{Float64}
    channel_solution::Vector{ComplexF64}
    channel_residual::Vector{ComplexF64}
    weight_refills::Int
    diagnostic_weight_refills::Int
    symbol_refills::Int
    base_objective_evaluations::Int
    robust_objective_evaluations::Int
    robust_surrogate_evaluations::Int
    temporal_evaluations::Int
    channel_buffer_resizes::Int
end

function EvaluationCache(problem)
    rows = JR.rows_count(problem)
    symbols = Vector{Vector{ComplexF64}}(undef, length(problem.locals))
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols[symbol] = similar(local_problem.fixed_symbols)
    end
    pair_count = JT.pair_count(problem)
    temporal_pairs = Vector{Vector{Tuple{Int,Int}}}(undef, pair_count)
    for pair in 1:pair_count
        temporal_pairs[pair] = JT.coupled_indices(problem, pair)
    end
    EvaluationCache(problem, zeros(rows), ones(rows), zeros(rows), ones(rows),
        JR.active_rows(problem), symbols, temporal_pairs, zeros(pair_count),
        ComplexF64[], ComplexF64[], 0, 0, 0, 0, 0, 0, 0, 0)
end

mutable struct SolveCache
    base::S5.SolveCache
    evaluation::Union{Nothing,EvaluationCache}
    solve_claimed::Bool
end

SolveCache() = SolveCache(S5.SolveCache(), nothing, false)

cache_record(cache::SolveCache) = S5.cache_record(cache.base)
workspace_record(cache::SolveCache) = S5.workspace_record(cache.base)
cached_system(cache::SolveCache) = S5.cached_system(cache.base)
pattern_matches(cache::SolveCache) = S5.pattern_matches(cache.base)
audit_records(cache::SolveCache) = S5.audit_records(cache.base)

function evaluation_record(cache::SolveCache)
    evaluation = cache.evaluation
    evaluation === nothing && return (;
        evaluation_cache_builds=0, weight_refills=0,
        diagnostic_weight_refills=0, symbol_refills=0,
        base_objective_evaluations=0, robust_objective_evaluations=0,
        robust_surrogate_evaluations=0, temporal_evaluations=0,
        channel_buffer_resizes=0)
    value = evaluation::EvaluationCache
    (; evaluation_cache_builds=1,
       weight_refills=value.weight_refills,
       diagnostic_weight_refills=value.diagnostic_weight_refills,
       symbol_refills=value.symbol_refills,
       base_objective_evaluations=value.base_objective_evaluations,
       robust_objective_evaluations=value.robust_objective_evaluations,
       robust_surrogate_evaluations=value.robust_surrogate_evaluations,
       temporal_evaluations=value.temporal_evaluations,
       channel_buffer_resizes=value.channel_buffer_resizes)
end

@inline function _validate_evaluation(cache::EvaluationCache, problem)
    cache.problem === problem || throw(ArgumentError(
        "the SPEED-S6 evaluation cache belongs to another problem"))
    rows = JR.rows_count(problem)
    length(cache.energies) == rows && length(cache.weights) == rows &&
        length(cache.diagnostic_energies) == rows &&
        length(cache.diagnostic_weights) == rows &&
        length(cache.active_rows) == rows || throw(DimensionMismatch(
        "the SPEED-S6 observation workspace differs from the problem"))
    length(cache.symbols) == length(problem.locals) ||
        throw(DimensionMismatch(
            "the SPEED-S6 symbol workspace differs from the problem"))
    length(cache.temporal_pairs) == JT.pair_count(problem) &&
        length(cache.temporal_values) == JT.pair_count(problem) ||
        throw(DimensionMismatch(
            "the SPEED-S6 temporal workspace differs from the problem"))
    cache
end

function _evaluation!(cache::SolveCache, problem)
    cache.evaluation === nothing &&
        (cache.evaluation = EvaluationCache(problem))
    _validate_evaluation(cache.evaluation::EvaluationCache, problem)
end

@inline function _mapped_symbols!(cache::EvaluationCache, symbol::Int,
                                  local_problem, x)
    mapped = cache.symbols[symbol]
    Core._joint_cz_symbols!(mapped, local_problem, x)
    cache.symbol_refills += 1
    mapped
end

function _observation_energies!(E::Vector{Float64}, cache::EvaluationCache,
                                problem, C, x,
                                expected_variance_weight::Real)
    _validate_evaluation(cache, problem)
    length(E) == JR.rows_count(problem) || throw(DimensionMismatch(
        "energy vector differs from the observation count"))
    size(C) == size(problem.C0) || throw(DimensionMismatch(
        "channel shape differs"))
    fill!(E, 0.0)
    N = size(problem.y, 1)
    w_ev = Float64(expected_variance_weight)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = _mapped_symbols!(cache, symbol, local_problem, x)
        scale = 1.0 / problem.variances[symbol]
        @inbounds for carrier in local_problem.active
            prediction = zero(ComplexF64)
            variance_term = 0.0
            for response_slot in axes(C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                variance_term += w_ev * abs2(response) *
                    Core._joint_cz_expected_qpsk_variance(symbols[neighbor])
            end
            E[JC._row_index(N, symbol, carrier)] = scale *
                (abs2(prediction - problem.y[carrier, symbol]) +
                 variance_term)
        end
    end
    E
end

function observation_energies!(cache::EvaluationCache, problem, C, x,
                               expected_variance_weight::Real)
    _observation_energies!(cache.energies, cache, problem, C, x,
        expected_variance_weight)
end

function _weights!(E::Vector{Float64}, w::Vector{Float64},
                   cache::EvaluationCache, problem, state::JC.State,
                   config::JR.RobustConfig)
    _observation_energies!(E, cache, problem, state.C, state.x,
        config.jc.expected_variance_weight)
    fill!(w, 1.0)
    total = 0.0
    minimum_weight = 1.0
    below_half = 0
    count_active = 0
    active = cache.active_rows
    @inbounds for row in eachindex(E)
        active[row] || continue
        w[row] = JR.huber_weight(E[row], config.delta)
        total += w[row]
        minimum_weight = min(minimum_weight, w[row])
        below_half += w[row] < 0.5
        count_active += 1
    end
    (; w, E, active,
       weight_mean=count_active == 0 ? 1.0 : total / count_active,
       weight_min=minimum_weight, weights_below_half=below_half,
       active_observations=count_active)
end

"""Refill the block-weight buffers; returned arrays survive diagnostics."""
function weights!(cache::EvaluationCache, problem, state::JC.State,
                  config::JR.RobustConfig)
    stats = _weights!(cache.energies, cache.weights, cache, problem, state,
        config)
    cache.weight_refills += 1
    stats
end

function _diagnostic_weights!(cache::EvaluationCache, problem,
                              state::JC.State, config::JR.RobustConfig)
    stats = _weights!(cache.diagnostic_energies,
        cache.diagnostic_weights, cache, problem, state, config)
    cache.diagnostic_weight_refills += 1
    stats
end

"""JC.objective with its mapped-symbol vectors refilled in place."""
function base_objective!(cache::EvaluationCache, problem, state::JC.State,
                         plan::JC.Plan=JC.prepare(problem);
                         config::JC.Config=JC.Config(),
                         augmented::Bool=true)
    _validate_evaluation(cache, problem)
    JC._validate(config)
    size(state.C) == size(problem.C0) && length(state.b) == problem.nbits ||
        throw(DimensionMismatch("state differs from the joint-CZ problem"))
    plan.parity.nbits == problem.nbits || throw(DimensionMismatch(
        "parity plan differs from the joint-CZ problem"))
    all(isfinite, state.C) && all(isfinite, state.b) ||
        throw(ArgumentError("finite channel and bit state required"))

    physical = 0.0
    expected_variance = 0.0
    anchor = 0.0
    smoothness = 0.0
    response_count = size(state.C, 1)
    response_plane = response_count * size(state.C, 2)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = _mapped_symbols!(cache, symbol, local_problem, state.x)
        scale = 1.0 / problem.variances[symbol]
        smooth_scale = scale * config.channel_smoothness_weight
        symbol_offset = (symbol - 1) * response_plane
        @inbounds for carrier in local_problem.active
            column_offset = symbol_offset + (carrier - 1) * response_count
            neighbor_offset = (carrier - 1) * response_count
            prediction = zero(ComplexF64)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[
                    neighbor_offset + response_slot]
                neighbor == 0 || (prediction +=
                    state.C[column_offset + response_slot] * symbols[neighbor])
            end
            residual = prediction - problem.y[carrier, symbol]
            physical += scale * abs2(residual)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[
                    neighbor_offset + response_slot]
                neighbor == 0 && continue
                response_index = column_offset + response_slot
                response = state.C[response_index]
                delta = response - problem.C0[response_index]
                anchor += scale * config.channel_anchor_weight * abs2(delta)
                tone = local_problem.symbol_slots[neighbor]
                if tone > 0
                    variance = Core._joint_cz_expected_qpsk_variance(
                        symbols[neighbor])
                    expected_variance += scale *
                        config.expected_variance_weight * abs2(response) *
                        variance
                end
            end
        end
        @inbounds for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            left_offset = (left - 1) * response_count
            right_offset = (right - 1) * response_count
            for response_slot in axes(state.C, 1)
                local_problem.neighbor_idx[left_offset + response_slot] > 0 &&
                    local_problem.neighbor_idx[
                        right_offset + response_slot] > 0 || continue
                left_index = symbol_offset + left_offset + response_slot
                right_index = symbol_offset + right_offset + response_slot
                delta = (state.C[right_index] - problem.C0[right_index]) -
                        (state.C[left_index] - problem.C0[left_index])
                smoothness += smooth_scale * abs2(delta)
            end
        end
    end

    binary = 0.0
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] ||
            (binary += config.beta * state.b[bit] * (1.0 - state.b[bit]))
    end
    consensus = 0.0
    if augmented
        @inbounds for edge in eachindex(plan.parity.variables)
            bit = plan.parity.variables[edge]
            residual = state.b[bit] - state.parity.z[edge] +
                state.parity.dual[edge]
            consensus += 0.5 * config.rho * residual^2
        end
    end
    terms = (; physical, expected_variance, anchor, smoothness, binary,
        consensus, scaled_dual_constant_omitted=augmented)
    cache.base_objective_evaluations += 1
    (; loss=physical + expected_variance + anchor + smoothness + binary +
        consensus, terms)
end

function robust_objective!(cache::EvaluationCache, problem, state::JC.State,
                           plan::JC.Plan=JC.prepare(problem);
                           config::JR.RobustConfig,
                           augmented::Bool=true)
    base = base_objective!(cache, problem, state, plan;
        config=config.jc, augmented)
    terms = base.terms
    quadratic_fit = terms.physical + terms.expected_variance
    stats = _diagnostic_weights!(cache, problem, state, config)
    robust_fit = quadratic_fit
    if !isinf(config.delta)
        robust_fit = 0.0
        @inbounds for row in eachindex(stats.E)
            stats.active[row] || continue
            robust_fit += JR.huber_fit(stats.E[row], config.delta)
        end
    end
    loss = robust_fit + terms.anchor + terms.smoothness + terms.binary +
        terms.consensus
    cache.robust_objective_evaluations += 1
    (; loss, terms=merge(terms, (; robust_fit, quadratic_fit,
        delta=config.delta, weight_mean=stats.weight_mean,
        weight_min=stats.weight_min,
        weights_below_half=stats.weights_below_half)))
end

function robust_surrogate!(cache::EvaluationCache, problem, state::JC.State,
                           plan::JC.Plan, w::AbstractVector{<:Real};
                           config::JR.RobustConfig,
                           augmented::Bool=true)
    base = base_objective!(cache, problem, state, plan;
        config=config.jc, augmented)
    stats = _diagnostic_weights!(cache, problem, state, config)
    fit = 0.0
    @inbounds for row in eachindex(stats.E)
        stats.active[row] || continue
        fit += w[row] * stats.E[row] +
            JR.huber_dual(w[row], config.delta)
    end
    cache.robust_surrogate_evaluations += 1
    fit + base.terms.anchor + base.terms.smoothness + base.terms.binary +
        base.terms.consensus
end

function temporal_term!(cache::EvaluationCache, problem, C,
                        prior::JT.TemporalPrior)
    _validate_evaluation(cache, problem)
    JT._validate_prior(problem, prior)
    size(C) == size(problem.C0) || throw(DimensionMismatch(
        "channel shape differs"))
    total = 0.0
    for pair in 1:JT.pair_count(problem)
        precision = prior.precision[pair]
        value = 0.0
        if precision > 0
            gain = prior.gain[pair]
            @inbounds for (left, right) in cache.temporal_pairs[pair]
                value += precision * abs2(C[right] - gain * C[left])
            end
        end
        cache.temporal_values[pair] = value
        total += value
    end
    cache.temporal_evaluations += 1
    (; value=total, pairs=cache.temporal_values)
end

function objective!(cache::EvaluationCache, problem, state::JC.State,
                    plan::JC.Plan=JC.prepare(problem);
                    config::JT.TemporalConfig, augmented::Bool=true)
    base = robust_objective!(cache, problem, state, plan;
        config=config.robust, augmented)
    JT.active_prior(config.prior) || return (; loss=base.loss,
        terms=merge(base.terms, (; temporal=0.0)))
    temporal = temporal_term!(cache, problem, state.C, config.prior).value
    (; loss=base.loss + temporal,
       terms=merge(base.terms, (; temporal)))
end

function surrogate!(cache::EvaluationCache, problem, state::JC.State,
                    plan::JC.Plan, w::AbstractVector{<:Real};
                    config::JT.TemporalConfig, augmented::Bool=true)
    base = robust_surrogate!(cache, problem, state, plan, w;
        config=config.robust, augmented)
    JT.active_prior(config.prior) || return base
    base + temporal_term!(cache, problem, state.C, config.prior).value
end

function bit_workspace!(cache::SolveCache, problem, state::JC.State,
                        w::AbstractVector{<:Real};
                        config::JR.RobustConfig)
    S5.bit_workspace!(cache.base, problem, state, w; config)
end

function majorized_bit_block!(problem, state::JC.State, plan::JC.Plan,
                              w::AbstractVector{<:Real}, cache::SolveCache;
                              config::JT.TemporalConfig)
    evaluation = _evaluation!(cache, problem)
    robust = config.robust
    workspace = bit_workspace!(cache, problem, state, w; config=robust)
    before = objective!(evaluation, problem, state, plan; config).loss
    surrogate_before = surrogate!(evaluation, problem, state, plan, w;
        config)
    scratch = cache.base.bit::S5.BitWorkspaceCache
    base = scratch.base
    major = majorizer!(base, workspace.K,
        workspace.variance_concavity, problem.fixed)
    @inbounds for bit in eachindex(base.g)
        base.g[bit] = -2.0 * (workspace.q[bit] + workspace.Kx[bit])
    end
    copyto!(base.b0, state.b)
    update = RX.bit_update!(state.b, base.b0, base.g, major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=robust.jc.rho, beta=robust.jc.beta)
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
    end
    surrogate_after = surrogate!(evaluation, problem, state, plan, w;
        config)
    after = objective!(evaluation, problem, state, plan; config).loss
    free = 0
    @inbounds for bit in eachindex(major.h)
        problem.fixed[bit] && continue
        free += 1
        base.free_curvatures[free] = major.h[bit]
    end
    free == length(base.free_curvatures) || S5._poison!(scratch.csc,
        "the SPEED-S6 free-bit mask changed during a solve")
    (; before, after, surrogate_before, surrogate_after,
       surrogate_change=surrogate_after - surrogate_before,
       majorization_gap=surrogate_after - after,
       curvature_max=free == 0 ? 0.0 : maximum(base.free_curvatures),
       curvature_mean=free == 0 ? 0.0 : mean(base.free_curvatures),
       curvature_zeroed=major.zeroed_curvatures,
       update.changed_coordinates, update.clipped_coordinates)
end

function _refill_local!(evaluation::EvaluationCache,
                        channel::S1.CoupledChannelCache,
                        local_pattern::S1.LocalPattern, problem,
                        state::JC.State, w::AbstractVector{<:Real},
                        config::JT.TemporalConfig)
    values = nonzeros(local_pattern.normal)
    fill!(values, 0.0 + 0.0im)
    fill!(local_pattern.seen, false)
    offset = local_pattern.offset
    rhs = channel.rhs
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        rhs[offset + local_id] = 0.0 + 0.0im
    end

    local_problem = problem.locals[local_pattern.symbol]
    symbols = _mapped_symbols!(evaluation, local_pattern.symbol,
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
                S1._accumulate!(values, local_pattern.seen,
                    carrier.normal_ptrs[a_index, b_index],
                    weight * conj(left_symbol) *
                        symbols[carrier.neighbors[b_index]])
            end
        end
        @inbounds for index in eachindex(carrier.local_ids)
            pointer = carrier.variance_ptrs[index]
            pointer == 0 && continue
            variance = Core._joint_cz_expected_qpsk_variance(
                symbols[carrier.neighbors[index]])
            S1._accumulate!(values, local_pattern.seen, pointer,
                weight * expected_weight * variance)
        end
    end

    anchor_weight = scale * config.robust.jc.channel_anchor_weight
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        S1._accumulate!(values, local_pattern.seen,
            local_pattern.anchor_ptrs[local_id], anchor_weight)
        rhs[offset + local_id] += anchor_weight *
            problem.C0[local_pattern.global_indices[local_id]]
    end

    smooth_weight = scale * config.robust.jc.channel_smoothness_weight
    if smooth_weight > 0
        @inbounds for edge in local_pattern.smooth_patterns
            S1._accumulate!(values, local_pattern.seen,
                edge.left_diagonal_ptr, smooth_weight)
            S1._accumulate!(values, local_pattern.seen,
                edge.right_diagonal_ptr, smooth_weight)
            S1._accumulate!(values, local_pattern.seen,
                edge.left_right_ptr, -smooth_weight)
            S1._accumulate!(values, local_pattern.seen,
                edge.right_left_ptr, -smooth_weight)
            rhs[offset + edge.left_id] -= smooth_weight * edge.delta0
            rhs[offset + edge.right_id] += smooth_weight * edge.delta0
        end
    end
    all(local_pattern.seen) || error(
        "the frozen local channel pattern contains an unfilled numerical entry")
    nothing
end

function _refill_channel!(evaluation::EvaluationCache,
                          channel::S1.CoupledChannelCache, problem,
                          state::JC.State, w::AbstractVector{<:Real};
                          config::JT.TemporalConfig,
                          counters::S1.CacheCounters)
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    S1._validate_cache!(channel, problem, config, counters)
    for local_pattern in channel.locals
        _refill_local!(evaluation, channel, local_pattern, problem, state, w,
            config)
    end
    values = nonzeros(channel.normal)
    fill!(values, 0.0 + 0.0im)
    fill!(channel.seen, false)
    for local_pattern in channel.locals
        local_values = nonzeros(local_pattern.normal)
        @inbounds for pointer in eachindex(local_values)
            global_pointer = local_pattern.local_to_global_ptr[pointer]
            values[global_pointer] = local_values[pointer]
            channel.seen[global_pointer] = true
        end
    end
    @inbounds for entry in channel.temporal_entries
        S1._accumulate!(values, channel.seen, entry.pointer, entry.value)
    end
    all(channel.seen) || error(
        "the frozen coupled channel pattern contains an unfilled numerical entry")
    counters.numeric_refills += 1
    S1.cached_system(channel)
end

function _ensure_channel_buffers!(evaluation::EvaluationCache,
                                  variable_count::Int)
    if length(evaluation.channel_solution) != variable_count ||
            length(evaluation.channel_residual) != variable_count
        isempty(evaluation.channel_solution) &&
            isempty(evaluation.channel_residual) || throw(DimensionMismatch(
            "the SPEED-S6 channel workspace size changed during a solve"))
        resize!(evaluation.channel_solution, variable_count)
        resize!(evaluation.channel_residual, variable_count)
        evaluation.channel_buffer_resizes += 1
    end
    nothing
end

function channel_update!(problem, state::JC.State,
                         w::AbstractVector{<:Real}, cache::SolveCache;
                         config::JT.TemporalConfig,
                         kkt_tolerance::Real=1e-10)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    JT.active_prior(config.prior) || error(
        "SPEED-S6 is registered only for the active coupled temporal prior")
    cache.base.channel.poisoned && error(
        "the SPEED-S6 solve cache is poisoned after a failed factorization or solve")
    evaluation = _evaluation!(cache, problem)

    try
        channel = cache.base.channel.channel
        if channel === nothing
            channel = S1.build_channel_cache(problem, state, w; config,
                counters=cache.base.channel.counters)
            cache.base.channel.channel = channel
        else
            system = _refill_channel!(evaluation, channel, problem, state, w;
                config, counters=cache.base.channel.counters)
            cache.base.channel.counters.numeric_factorization_attempts += 1
            cholesky!(channel.factor, Hermitian(system.normal); check=true)
            cache.base.channel.counters.numeric_factorizations += 1
        end
        system = S1.cached_system(channel)
        _ensure_channel_buffers!(evaluation, system.variable_count)
        cache.base.channel.counters.linear_solve_attempts += 1
        ldiv!(evaluation.channel_solution, channel.factor, system.rhs)
        cache.base.channel.counters.linear_solves += 1
        mul!(evaluation.channel_residual, Hermitian(system.normal),
            evaluation.channel_solution)
        @inbounds for index in eachindex(evaluation.channel_residual,
                                         system.rhs)
            evaluation.channel_residual[index] -= system.rhs[index]
        end
        blocks = JT.block_residuals(system, evaluation.channel_residual)
        @inbounds for (local_id, global_index) in
                enumerate(system.global_indices)
            state.C[global_index] = evaluation.channel_solution[local_id]
        end
        return (; solved_variables=system.variable_count,
           maximum_absolute_kkt=blocks.maximum_absolute_kkt,
           maximum_relative_kkt=blocks.maximum_relative_kkt,
           system_relative_kkt=blocks.system_relative_kkt,
           kkt_tolerance=Float64(kkt_tolerance),
           stationarity_passed=
               blocks.maximum_relative_kkt <= kkt_tolerance,
           symbol_kkt=blocks.symbol_kkt,
           solver=:sparse_cholesky_weighted_normal_equations_coupled,
           conditional_exact=true, coupled=true,
           coupled_entries=system.coupled_entries)
    catch
        cache.base.channel.poisoned = true
        rethrow()
    end
end

function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               config::JT.TemporalConfig,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               audit_systems::Bool=false)
    evaluation = _evaluation!(cache, problem)
    attempt = state.steps + 1
    bit_weights = weights!(evaluation, problem, state, config.robust)
    bit = majorized_bit_block!(problem, state, plan, bit_weights.w, cache;
        config)
    bit_monotonicity = RX._nonincrease(
        bit.before, bit.after, nonincrease_tolerance)
    surrogate_monotonicity = RX._nonincrease(bit.surrogate_before,
        bit.surrogate_after, nonincrease_tolerance)
    bit_trace = (; attempt, completed=false, completed_update=nothing,
        stopped_after=:bit_block, channel_ran=false, consensus_ran=false,
        before_b=bit.before, after_b=bit.after,
        bit_surrogate_before=bit.surrogate_before,
        bit_surrogate_after=bit.surrogate_after,
        bit_surrogate_change=bit.surrogate_change,
        bit_surrogate_monotonicity_passed=surrogate_monotonicity.passed,
        bit_monotonicity_tolerance=bit_monotonicity.tolerance,
        bit_monotonicity_passed=bit_monotonicity.passed,
        bit_objective_change=bit_monotonicity.change,
        bit_majorization_gap=bit.majorization_gap,
        bit_curvature_max=bit.curvature_max,
        bit_curvature_mean=bit.curvature_mean,
        bit_curvature_zeroed=bit.curvature_zeroed,
        bit_changed_coordinates=bit.changed_coordinates,
        bit_clipped_coordinates=bit.clipped_coordinates,
        bit_weight_mean=bit_weights.weight_mean,
        bit_weight_min=bit_weights.weight_min,
        bit_weights_below_half=bit_weights.weights_below_half)
    bit_ok = bit_monotonicity.passed && surrogate_monotonicity.passed
    if !bit_ok
        return merge(bit_trace, (; numerical_status=:failed,
            numerical_reason=!bit_monotonicity.finite ?
                :bit_objective_nonfinite :
                !surrogate_monotonicity.passed ? :bit_surrogate_increase :
                :bit_objective_increase))
    end

    channel_weights = weights!(evaluation, problem, state, config.robust)
    before_C = bit.after
    audit_reference = audit_systems ?
        JT.coupled_system(problem, state, channel_weights.w; config) : nothing
    channel = channel_update!(problem, state, channel_weights.w, cache;
        config, kkt_tolerance=channel_kkt_tolerance)
    audit_systems && S1._record_system_audit!(
        cache.base.channel, audit_reference)
    after_C = objective!(evaluation, problem, state, plan; config).loss
    channel_monotonicity = RX._nonincrease(
        before_C, after_C, nonincrease_tolerance)
    channel_trace = (; channel_ran=true, before_C, after_C,
        channel_monotonicity_tolerance=channel_monotonicity.tolerance,
        channel_monotonicity_passed=channel_monotonicity.passed,
        channel_objective_change=channel_monotonicity.change,
        channel_weight_mean=channel_weights.weight_mean,
        channel_weight_min=channel_weights.weight_min,
        channel_weights_below_half=channel_weights.weights_below_half,
        channel...)
    if !channel.stationarity_passed || !channel_monotonicity.passed
        return merge(bit_trace, channel_trace, (;
            stopped_after=:channel_block, numerical_status=:failed,
            numerical_reason=JC._channel_failure_reason(
                channel, channel_monotonicity)))
    end

    consensus = JC.consensus_update!(problem, state, plan;
        config=config.robust.jc)
    state.steps += 1
    after_update_evaluation = objective!(
        evaluation, problem, state, plan; config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed,
        numerical_reason=:complete_update_passed), consensus)
end

step!(problem, state::JC.State, cache::SolveCache;
      plan::JC.Plan=JC.prepare(problem), kwargs...) =
    step!(problem, state, plan, cache; kwargs...)

@inline function _fixed_bits_valid(word, fixed, fixed_bits)
    @inbounds for bit in eachindex(fixed)
        fixed[bit] && word[bit] != fixed_bits[bit] && return false
    end
    true
end

"""SPEED-S5's bounded solve with exact-order evaluation buffers."""
function solve(problem, initial_C, initial_b;
               plan::JC.Plan=JC.prepare(problem),
               config::JT.TemporalConfig,
               iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               cache::SolveCache=SolveCache(), audit_systems::Bool=false)
    iterations > 0 || throw(ArgumentError(
        "iteration count must be positive"))
    !cache.solve_claimed && cache.evaluation === nothing &&
        !cache.base.solve_claimed && cache.base.bit === nothing &&
        !cache.base.channel.solve_claimed && !cache.base.channel.poisoned &&
        cache.base.channel.channel === nothing &&
        cache_record(cache).pattern_builds == 0 || throw(ArgumentError(
            "a receiver solve requires a fresh empty SPEED-S6 cache"))
    cache.solve_claimed = true
    cache.base.solve_claimed = true
    cache.base.channel.solve_claimed = true
    evaluation = _evaluation!(cache, problem)
    state = JC.initialize(problem, initial_C, initial_b; plan)
    traces = NamedTuple[]
    hard_word_history = BitVector[]
    accepted = false
    first_accepted_iteration = nothing
    first_valid_iteration = nothing
    acceptance_checks = 0
    numerical_status = :passed
    numerical_reason = :all_completed_updates_passed
    numerical_failure_update = nothing
    termination_reason = :iteration_budget_exhausted
    exception = nothing
    for iteration in 1:Int(iterations)
        update = try
            step!(problem, state, plan, cache; config,
                channel_kkt_tolerance, nonincrease_tolerance, audit_systems)
        catch err
            record = RX._exception_record(state.steps + 1, err)
            exception = record.exception
            record
        end
        push!(traces, update)
        if !update.completed
            numerical_status = :failed
            numerical_reason = update.numerical_reason
            numerical_failure_update = iteration
            termination_reason = :numerical_failure
            accepted = false
            break
        end
        word = JC.hard_word(problem, state)
        push!(hard_word_history, copy(word))
        valid = JC.syndrome_weight(plan, word) == 0 &&
            _fixed_bits_valid(word, problem.fixed, problem.fixed_bits)
        if valid
            first_valid_iteration === nothing &&
                (first_valid_iteration = iteration)
            acceptance_checks += 1
            accepted = try
                Bool(accept_word(word))
            catch err
                exception = first(sprint(showerror, err), 4000)
                numerical_status = :failed
                numerical_reason = :acceptance_exception
                numerical_failure_update = iteration
                termination_reason = :numerical_failure
                false
            end
            numerical_status == :failed && break
        else
            accepted = false
        end
        if accepted
            first_accepted_iteration = iteration
            if early_stop_on_accepted
                termination_reason = :crc_accepted
                break
            end
        end
    end
    word = JC.hard_word(problem, state)
    syndrome = JC.syndrome_weight(plan, word)
    known_bits_valid = _fixed_bits_valid(
        word, problem.fixed, problem.fixed_bits)
    last_consensus = nothing
    for update in Iterators.reverse(traces)
        if update.consensus_ran
            last_consensus = update
            break
        end
    end
    available = last_consensus !== nothing
    trace = (;
        algorithm=:majorized_jacobi_b_coupled_exact_C_parity_admm_pseudo_huber_temporal_prior,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        bit_block=:gershgorin_majorized_closed_form_jacobi,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true, parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=JT.active_prior(config.prior) ?
            :sparse_cholesky_weighted_normal_equations_coupled :
            :sparse_cholesky_weighted_normal_equations,
        conditional_channel_minimization=true,
        data_fit=:pseudo_huber_of_expected_residual_energy,
        half_quadratic_weights=:one_per_observation_recomputed_before_each_block,
        channel_prior=:cross_symbol_innovation_on_C,
        prior_gain=copy(config.prior.gain),
        prior_precision=copy(config.prior.precision),
        delta=config.robust.delta,
        expected_variance_weight=config.robust.jc.expected_variance_weight,
        channel_anchor_weight=config.robust.jc.channel_anchor_weight,
        channel_smoothness_weight=config.robust.jc.channel_smoothness_weight,
        beta=config.robust.jc.beta, rho=config.robust.jc.rho,
        channel_kkt_tolerance=Float64(channel_kkt_tolerance),
        nonincrease_relative_tolerance=Float64(nonincrease_tolerance),
        crc_role=:post_update_acceptance_only,
        acceptance_checks, first_valid_iteration,
        final_consensus_available=available,
        final_consensus_update=available ?
            last_consensus.completed_update : nothing,
        final_primal_rms=available ? last_consensus.primal_rms : nothing,
        final_dual_rms=available ? last_consensus.dual_rms : nothing,
        final_integrality_rms=available ?
            last_consensus.integrality_rms : nothing,
        final_integrality_max=available ?
            last_consensus.integrality_max : nothing,
        final_maximum_abs_b_minus_z=available ?
            last_consensus.maximum_abs_b_minus_z : nothing,
        numerical_status, numerical_reason, numerical_failure_update,
        termination_reason, exception,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status,
       numerical_reason, numerical_failure_update, termination_reason, trace,
       hard_word_history, cache_counters=cache_record(cache),
       workspace_counters=workspace_record(cache))
end

end # module
