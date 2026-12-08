module JointCBZTemporalSpeedS2

# R3-PARITY-ADMM-TEMPORAL-SPEED-S2-001
#
# SPEED-S1 already retains the coupled-channel CSC pattern and CHOLMOD symbolic
# analysis. SPEED-S2 keeps that implementation intact and removes the largest
# remaining per-update allocation around the sparse bit quadratic. Its
# solve-local workspace retains row buffers, mapped symbols, sparse-triplet
# storage, matrix-vector buffers, and the Gershgorin-majorizer vectors. The
# sparse matrix itself is still assembled afresh to preserve the frozen path.

using LinearAlgebra
using SparseArrays
using Statistics

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS1)
    const S1 = getfield(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS1)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s1.jl"))
    const S1 = JointCBZTemporalSpeedS1
end

const RX = S1.RX
const JT = S1.JT
const JR = S1.JR
const JC = S1.JC
const Core = S1.Core
const Parity = JC.Parity

export RX, JT, JR, JC, BitWorkspaceCache, SolveCache, cache_record,
       workspace_record, build_channel_cache, cached_system, refill!,
       pattern_matches, audit_records, bit_workspace!, majorizer!,
       channel_update!, step!, solve

const build_channel_cache = S1.build_channel_cache
const refill! = S1.refill!

mutable struct BitWorkspaceCache
    problem::Any
    residual::Vector{ComplexF64}
    row_weight::Vector{Float64}
    row_bits::Vector{Vector{Int}}
    row_coefficients::Vector{Vector{ComplexF64}}
    symbols::Vector{Vector{ComplexF64}}
    variance_concavity::Vector{Float64}
    matrix_rows::Vector{Int}
    matrix_columns::Vector{Int}
    matrix_values::Vector{Float64}
    gradient_x::Vector{Float64}
    Kx::Vector{Float64}
    q::Vector{Float64}
    off_diagonal::Vector{Float64}
    stored_diagonal::Vector{Float64}
    D::Vector{Float64}
    diagonal_pos::Vector{Float64}
    h::Vector{Float64}
    g::Vector{Float64}
    b0::Vector{Float64}
    free_curvatures::Vector{Float64}
    refills::Int
end

function BitWorkspaceCache(problem)
    row_count = JR.rows_count(problem)
    nbits = problem.nbits
    response_count = size(problem.C0, 1)
    maximum_row_bits = 2 * response_count
    row_bits = [Int[] for _ in 1:row_count]
    row_coefficients = [ComplexF64[] for _ in 1:row_count]
    for row in 1:row_count
        sizehint!(row_bits[row], maximum_row_bits)
        sizehint!(row_coefficients[row], maximum_row_bits)
    end
    symbols = [similar(local_problem.fixed_symbols)
               for local_problem in problem.locals]
    maximum_triplets = nbits
    for local_problem in problem.locals
        maximum_triplets += length(local_problem.active) * maximum_row_bits^2
    end
    matrix_rows = Int[]
    matrix_columns = Int[]
    matrix_values = Float64[]
    sizehint!(matrix_rows, maximum_triplets)
    sizehint!(matrix_columns, maximum_triplets)
    sizehint!(matrix_values, maximum_triplets)
    BitWorkspaceCache(problem,
        zeros(ComplexF64, row_count), zeros(Float64, row_count),
        row_bits, row_coefficients, symbols,
        zeros(Float64, nbits), matrix_rows, matrix_columns, matrix_values,
        zeros(Float64, nbits), zeros(Float64, nbits), zeros(Float64, nbits),
        zeros(Float64, nbits), zeros(Float64, nbits), zeros(Float64, nbits),
        zeros(Float64, nbits), zeros(Float64, nbits), zeros(Float64, nbits),
        zeros(Float64, nbits), zeros(Float64, count(!, problem.fixed)), 0)
end

mutable struct SolveCache
    channel::S1.SolveCache
    bit::Union{Nothing,BitWorkspaceCache}
    solve_claimed::Bool
end

SolveCache() = SolveCache(S1.SolveCache(), nothing, false)

cache_record(cache::SolveCache) = S1.cache_record(cache.channel)
cached_system(cache::SolveCache) = S1.cached_system(cache.channel)
pattern_matches(cache::SolveCache) = S1.pattern_matches(cache.channel)
audit_records(cache::SolveCache) = S1.audit_records(cache.channel)

function workspace_record(cache::SolveCache)
    (; bit_workspace_builds=cache.bit === nothing ? 0 : 1,
       bit_workspace_refills=cache.bit === nothing ? 0 : cache.bit.refills)
end

@inline function _combine_bits_noalloc!(bits::Vector{Int},
                                        coefficients::Vector{ComplexF64})
    n = length(bits)
    n == length(coefficients) || throw(DimensionMismatch(
        "row bit and coefficient counts differ"))
    # Stable insertion sort reproduces the ascending stable order used by the
    # frozen sortperm, but the maximum row has only six entries and allocates no
    # temporary permutation or copied arrays.
    @inbounds for index in 2:n
        bit = bits[index]
        coefficient = coefficients[index]
        cursor = index - 1
        while cursor >= 1 && bits[cursor] > bit
            bits[cursor + 1] = bits[cursor]
            coefficients[cursor + 1] = coefficients[cursor]
            cursor -= 1
        end
        bits[cursor + 1] = bit
        coefficients[cursor + 1] = coefficient
    end
    n <= 1 && return nothing
    write_index = 1
    @inbounds for read_index in 2:n
        if bits[write_index] == bits[read_index]
            coefficients[write_index] += coefficients[read_index]
        else
            write_index += 1
            bits[write_index] = bits[read_index]
            coefficients[write_index] = coefficients[read_index]
        end
    end
    resize!(bits, write_index)
    resize!(coefficients, write_index)
    nothing
end

function _validate_bit_cache(cache::BitWorkspaceCache, problem, w)
    cache.problem === problem || error(
        "the SPEED-S2 bit workspace belongs to another problem")
    length(w) == length(cache.residual) || throw(DimensionMismatch(
        "weights differ from the observations"))
    length(cache.q) == problem.nbits || error(
        "the SPEED-S2 bit workspace dimensions changed")
    nothing
end

"""
Refill the frozen robust bit quadratic using solve-local storage. The loop and
triplet insertion order match `JointCBZRobustADMM.bit_workspace`; only storage
ownership changes.
"""
function bit_workspace!(cache::BitWorkspaceCache, problem, state::JC.State,
                        w::AbstractVector{<:Real}; config::JR.RobustConfig)
    _validate_bit_cache(cache, problem, w)
    N = size(problem.y, 1)
    symbol_count = size(problem.y, 2)
    length(w) == N * symbol_count || throw(DimensionMismatch(
        "weights differ from the observations"))
    fill!(cache.residual, 0.0 + 0.0im)
    fill!(cache.row_weight, 0.0)
    fill!(cache.variance_concavity, 0.0)
    fill!(cache.gradient_x, 0.0)
    for row in eachindex(cache.row_bits)
        empty!(cache.row_bits[row])
        empty!(cache.row_coefficients[row])
    end
    empty!(cache.matrix_rows)
    empty!(cache.matrix_columns)
    empty!(cache.matrix_values)

    root_two = sqrt(2.0)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            cache.symbols[symbol], local_problem, state.x)
        scale = 1.0 / problem.variances[symbol]
        @inbounds for carrier in local_problem.active
            row = JC._row_index(N, symbol, carrier)
            weight = scale * w[row]
            prediction = zero(ComplexF64)
            bits = cache.row_bits[row]
            coefficients = cache.row_coefficients[row]
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = state.C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                i_bit = local_problem.bit_indices[1, tone]
                j_bit = local_problem.bit_indices[2, tone]
                if !problem.fixed[i_bit]
                    push!(bits, i_bit)
                    push!(coefficients, response / root_two)
                    cache.variance_concavity[i_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(bits, j_bit)
                    push!(coefficients, im * response / root_two)
                    cache.variance_concavity[j_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
            end
            cache.residual[row] = prediction - problem.y[carrier, symbol]
            cache.row_weight[row] = weight
        end
    end

    for row in eachindex(cache.row_bits)
        bits = cache.row_bits[row]
        coefficients = cache.row_coefficients[row]
        _combine_bits_noalloc!(bits, coefficients)
        weight = cache.row_weight[row]
        @inbounds for left_position in eachindex(bits)
            left_bit = bits[left_position]
            left_coefficient = coefficients[left_position]
            cache.gradient_x[left_bit] += 2.0 * weight *
                real(conj(left_coefficient) * cache.residual[row])
            for right_position in eachindex(bits)
                push!(cache.matrix_rows, left_bit)
                push!(cache.matrix_columns, bits[right_position])
                push!(cache.matrix_values, 2.0 * weight * real(
                    conj(left_coefficient) * coefficients[right_position]))
            end
        end
    end
    @inbounds for bit in eachindex(cache.variance_concavity)
        problem.fixed[bit] && continue
        push!(cache.matrix_rows, bit)
        push!(cache.matrix_columns, bit)
        push!(cache.matrix_values, -0.5 * cache.variance_concavity[bit])
        cache.gradient_x[bit] -=
            0.5 * cache.variance_concavity[bit] * state.x[bit]
    end
    K = sparse(cache.matrix_rows, cache.matrix_columns, cache.matrix_values,
        problem.nbits, problem.nbits)
    dropzeros!(K)
    mul!(cache.Kx, K, state.x)
    @inbounds for bit in eachindex(cache.q)
        cache.q[bit] = cache.gradient_x[bit] - cache.Kx[bit]
    end
    cache.refills += 1
    JC.BitWorkspace(K, cache.q, cache.Kx, cache.variance_concavity)
end

function bit_workspace!(cache::SolveCache, problem, state::JC.State,
                        w::AbstractVector{<:Real}; config::JR.RobustConfig)
    cache.bit === nothing && (cache.bit = BitWorkspaceCache(problem))
    bit_workspace!(cache.bit, problem, state, w; config)
end

"""Allocation-free refill of SPEED-S1's Gershgorin majorizer vectors."""
function majorizer!(cache::BitWorkspaceCache,
                    K::SparseMatrixCSC{Float64,Int},
                    vc::AbstractVector{<:Real}, fixed)
    n = size(K, 1)
    size(K, 2) == n == length(vc) == length(fixed) == length(cache.h) ||
        throw(DimensionMismatch(
            "bit matrix, variance concavity, fixed mask and cache differ"))
    fill!(cache.off_diagonal, 0.0)
    fill!(cache.stored_diagonal, 0.0)
    rows = rowvals(K)
    values = nonzeros(K)
    @inbounds for column in 1:n
        for pointer in nzrange(K, column)
            row = rows[pointer]
            value = values[pointer]
            if row == column
                cache.stored_diagonal[column] = value
            else
                cache.off_diagonal[column] += abs(value)
            end
        end
    end
    zeroed = 0
    @inbounds for bit in 1:n
        cache.diagonal_pos[bit] = cache.stored_diagonal[bit] + 0.5 * vc[bit]
        cache.D[bit] = cache.off_diagonal[bit] + abs(cache.diagonal_pos[bit])
        if fixed[bit]
            cache.h[bit] = 0.0
            continue
        end
        raw = 4.0 * cache.D[bit] - 2.0 * vc[bit]
        tolerance = 64 * eps(Float64) *
            (4.0 * cache.D[bit] + 2.0 * vc[bit])
        isfinite(raw) || error("nonfinite majorized bit curvature at bit $bit")
        raw < -tolerance && error(
            "the majorized bit curvature is negative at bit $bit: " *
            "the expected-variance weight exceeds one")
        zeroed += raw <= tolerance
        cache.h[bit] = raw <= tolerance ? 0.0 : raw
    end
    (; D=cache.D, h=cache.h, diagonal_pos=cache.diagonal_pos,
       zeroed_curvatures=zeroed, off_diagonal=cache.off_diagonal)
end

function majorized_bit_block!(problem, state::JC.State, plan::JC.Plan,
                              w::AbstractVector{<:Real}, cache::SolveCache;
                              config::JT.TemporalConfig)
    robust = config.robust
    workspace = bit_workspace!(cache, problem, state, w; config=robust)
    before = JT.objective(problem, state, plan; config).loss
    surrogate_before = JT.surrogate(problem, state, plan, w; config)
    scratch = cache.bit::BitWorkspaceCache
    major = majorizer!(scratch, workspace.K,
        workspace.variance_concavity, problem.fixed)
    @inbounds for bit in eachindex(scratch.g)
        scratch.g[bit] = -2.0 * (workspace.q[bit] + workspace.Kx[bit])
    end
    copyto!(scratch.b0, state.b)
    update = RX.bit_update!(state.b, scratch.b0, scratch.g, major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=robust.jc.rho, beta=robust.jc.beta)
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
    end
    surrogate_after = JT.surrogate(problem, state, plan, w; config)
    after = JT.objective(problem, state, plan; config).loss
    free = 0
    @inbounds for bit in eachindex(major.h)
        problem.fixed[bit] && continue
        free += 1
        scratch.free_curvatures[free] = major.h[bit]
    end
    free == length(scratch.free_curvatures) || error(
        "the SPEED-S2 free-bit mask changed during a solve")
    (; before, after, surrogate_before, surrogate_after,
       surrogate_change=surrogate_after - surrogate_before,
       majorization_gap=surrogate_after - after,
       curvature_max=free == 0 ? 0.0 : maximum(scratch.free_curvatures),
       curvature_mean=free == 0 ? 0.0 : mean(scratch.free_curvatures),
       curvature_zeroed=major.zeroed_curvatures,
       update.changed_coordinates, update.clipped_coordinates)
end

function channel_update!(problem, state::JC.State, w::AbstractVector{<:Real},
                         cache::SolveCache; kwargs...)
    S1.channel_update!(problem, state, w, cache.channel; kwargs...)
end

function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               config::JT.TemporalConfig, channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               audit_systems::Bool=false)
    attempt = state.steps + 1
    bit_weights = JR.weights(problem, state, config.robust)
    bit = majorized_bit_block!(problem, state, plan, bit_weights.w, cache; config)
    bit_monotonicity = RX._nonincrease(bit.before, bit.after, nonincrease_tolerance)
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
            numerical_reason=!bit_monotonicity.finite ? :bit_objective_nonfinite :
                !surrogate_monotonicity.passed ? :bit_surrogate_increase :
                :bit_objective_increase))
    end

    channel_weights = JR.weights(problem, state, config.robust)
    before_C = bit.after
    audit_reference = audit_systems ?
        JT.coupled_system(problem, state, channel_weights.w; config) : nothing
    channel = channel_update!(problem, state, channel_weights.w, cache; config,
        kkt_tolerance=channel_kkt_tolerance)
    audit_systems && S1._record_system_audit!(cache.channel, audit_reference)
    after_C = JT.objective(problem, state, plan; config).loss
    channel_monotonicity = RX._nonincrease(before_C, after_C, nonincrease_tolerance)
    channel_trace = (; channel_ran=true, before_C, after_C,
        channel_monotonicity_tolerance=channel_monotonicity.tolerance,
        channel_monotonicity_passed=channel_monotonicity.passed,
        channel_objective_change=channel_monotonicity.change,
        channel_weight_mean=channel_weights.weight_mean,
        channel_weight_min=channel_weights.weight_min,
        channel_weights_below_half=channel_weights.weights_below_half,
        channel...)
    if !channel.stationarity_passed || !channel_monotonicity.passed
        return merge(bit_trace, channel_trace, (; stopped_after=:channel_block,
            numerical_status=:failed,
            numerical_reason=JC._channel_failure_reason(channel, channel_monotonicity)))
    end

    consensus = JC.consensus_update!(problem, state, plan; config=config.robust.jc)
    state.steps += 1
    after_update_evaluation = JT.objective(problem, state, plan; config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed, numerical_reason=:complete_update_passed),
        consensus)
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

"""SPEED-S1's bounded receiver with one solve-local bit workspace added."""
function solve(problem, initial_C, initial_b; plan::JC.Plan=JC.prepare(problem),
               config::JT.TemporalConfig,
               iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               cache::SolveCache=SolveCache(), audit_systems::Bool=false)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    !cache.solve_claimed && !cache.channel.solve_claimed &&
        !cache.channel.poisoned && cache.channel.channel === nothing &&
        cache_record(cache).pattern_builds == 0 || throw(ArgumentError(
            "a receiver solve requires a fresh empty SPEED-S2 cache"))
    cache.solve_claimed = true
    cache.channel.solve_claimed = true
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
            step!(problem, state, plan, cache; config, channel_kkt_tolerance,
                nonincrease_tolerance, audit_systems)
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
            first_valid_iteration === nothing && (first_valid_iteration = iteration)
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
    trace = (; algorithm=:majorized_jacobi_b_coupled_exact_C_parity_admm_pseudo_huber_temporal_prior,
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
        final_consensus_update=available ? last_consensus.completed_update : nothing,
        final_primal_rms=available ? last_consensus.primal_rms : nothing,
        final_dual_rms=available ? last_consensus.dual_rms : nothing,
        final_integrality_rms=available ? last_consensus.integrality_rms : nothing,
        final_integrality_max=available ? last_consensus.integrality_max : nothing,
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
