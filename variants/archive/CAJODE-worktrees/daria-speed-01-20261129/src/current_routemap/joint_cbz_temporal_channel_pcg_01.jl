module JointCBZTemporalChannelPCG01

# DARIA-CHANNEL-PCG-01
#
# The scientific blocks and b -> C -> (z, phi) cadence are inherited from
# DARIA-SPEED-02.  The first C block is direct.  A later C block first tries
# at most four complex PCG steps, warm-started from the preceding channel and
# preconditioned by the most recent direct CHOLMOD factor.  An observed first-
# step contraction must predict the registered KKT tolerance at the cap.  Any
# failed gate refactorizes and solves the unchanged assembled system directly.

using LinearAlgebra
using SparseArrays

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS6)
    const S6 = getfield(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS6)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s6.jl"))
    const S6 = JointCBZTemporalSpeedS6
end

const S5 = S6.S5
const S1 = S6.S1
const RX = S6.RX
const JT = S6.JT
const JR = S6.JR
const JC = S6.JC
const Core = S6.Core
const Parity = S6.Parity

const PCG_CAP = 4

export S6, RX, JT, JR, JC, PCG_CAP, PCGCounters, SolveCache,
       pcg_record, cache_record, workspace_record, evaluation_record,
       cached_system, pattern_matches, audit_records, observation_energies!,
       weights!, base_objective!, robust_objective!, robust_surrogate!,
       temporal_term!, objective!, surrogate!, bit_workspace!, majorizer!,
       channel_update!, step!, solve

const observation_energies! = S6.observation_energies!
const weights! = S6.weights!
const base_objective! = S6.base_objective!
const robust_objective! = S6.robust_objective!
const robust_surrogate! = S6.robust_surrogate!
const temporal_term! = S6.temporal_term!
const objective! = S6.objective!
const surrogate! = S6.surrogate!
const bit_workspace! = S6.bit_workspace!
const majorizer! = S6.majorizer!

mutable struct PCGCounters
    channel_blocks::Int
    initial_direct_solves::Int
    direct_solves::Int
    pcg_attempts::Int
    pcg_accepted::Int
    pcg_iterations::Int
    preconditioner_applications::Int
    matrix_vector_products::Int
    completed_probe_preconditioner_applications::Int
    completed_probe_matrix_vector_products::Int
    prediction_rejections::Int
    nonfinite_fallbacks::Int
    nonpositive_curvature_fallbacks::Int
    preconditioner_exception_fallbacks::Int
    cap_exhaustion_fallbacks::Int
    objective_fallbacks::Int
    direct_fallbacks::Int
    workspace_resizes::Int
end

PCGCounters() = PCGCounters(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0)

mutable struct SolveCache
    base::S6.SolveCache
    x::Vector{ComplexF64}
    r::Vector{ComplexF64}
    z::Vector{ComplexF64}
    p::Vector{ComplexF64}
    Ap::Vector{ComplexF64}
    counters::PCGCounters
    solve_claimed::Bool
end

SolveCache() = SolveCache(S6.SolveCache(), ComplexF64[], ComplexF64[],
    ComplexF64[], ComplexF64[], ComplexF64[], PCGCounters(), false)

cache_record(cache::SolveCache) = S6.cache_record(cache.base)
workspace_record(cache::SolveCache) = S6.workspace_record(cache.base)
evaluation_record(cache::SolveCache) = S6.evaluation_record(cache.base)
cached_system(cache::SolveCache) = S6.cached_system(cache.base)
pattern_matches(cache::SolveCache) = S6.pattern_matches(cache.base)
audit_records(cache::SolveCache) = S6.audit_records(cache.base)

function pcg_record(cache::SolveCache)
    c = cache.counters
    attempt_accounting_passed =
        c.pcg_attempts == c.pcg_accepted + c.direct_fallbacks
    channel_accounting_passed = c.channel_blocks ==
        c.initial_direct_solves + c.pcg_accepted + c.direct_fallbacks
    direct_accounting_passed =
        c.direct_solves == c.initial_direct_solves + c.direct_fallbacks
    categorized_fallbacks = c.prediction_rejections +
        c.nonfinite_fallbacks + c.nonpositive_curvature_fallbacks +
        c.preconditioner_exception_fallbacks +
        c.cap_exhaustion_fallbacks + c.objective_fallbacks
    fallback_reason_accounting_passed =
        c.direct_fallbacks == categorized_fallbacks
    preconditioner_work_accounting_passed =
        c.preconditioner_applications ==
            c.completed_probe_preconditioner_applications
    matrix_vector_work_accounting_passed =
        c.matrix_vector_products == c.completed_probe_matrix_vector_products
    integrity_passed = attempt_accounting_passed &&
        channel_accounting_passed && direct_accounting_passed &&
        fallback_reason_accounting_passed &&
        preconditioner_work_accounting_passed &&
        matrix_vector_work_accounting_passed
    (; pcg_cap=PCG_CAP,
       channel_blocks=c.channel_blocks,
       initial_direct_solves=c.initial_direct_solves,
       direct_solves=c.direct_solves,
       pcg_attempts=c.pcg_attempts,
       pcg_accepted=c.pcg_accepted,
       pcg_iterations=c.pcg_iterations,
       preconditioner_applications=c.preconditioner_applications,
       matrix_vector_products=c.matrix_vector_products,
       completed_probe_preconditioner_applications=
           c.completed_probe_preconditioner_applications,
       completed_probe_matrix_vector_products=
           c.completed_probe_matrix_vector_products,
       prediction_rejections=c.prediction_rejections,
       nonfinite_fallbacks=c.nonfinite_fallbacks,
       nonpositive_curvature_fallbacks=
           c.nonpositive_curvature_fallbacks,
       preconditioner_exception_fallbacks=
           c.preconditioner_exception_fallbacks,
       cap_exhaustion_fallbacks=c.cap_exhaustion_fallbacks,
       objective_fallbacks=c.objective_fallbacks,
       direct_fallbacks=c.direct_fallbacks,
       workspace_resizes=c.workspace_resizes,
       attempt_accounting_passed,
       channel_accounting_passed,
       direct_accounting_passed,
       fallback_reason_accounting_passed,
       preconditioner_work_accounting_passed,
       matrix_vector_work_accounting_passed,
       integrity_passed)
end

function _ensure_workspace!(cache::SolveCache, variable_count::Int)
    arrays = (cache.x, cache.r, cache.z, cache.p, cache.Ap)
    if any(array -> length(array) != variable_count, arrays)
        all(isempty, arrays) || throw(DimensionMismatch(
            "the DARIA-CHANNEL-PCG-01 workspace size changed during a solve"))
        for array in arrays
            resize!(array, variable_count)
        end
        cache.counters.workspace_resizes += 1
    end
    nothing
end

@inline _finite_vector(values) = all(isfinite, values)

function _maximum_relative_kkt(system, residual)
    maximum_relative_kkt = 0.0
    @inbounds for symbol in eachindex(system.symbol_counts)
        system.symbol_counts[symbol] == 0 && continue
        block = system.offsets[symbol]+1:system.offsets[symbol + 1]
        relative = norm(@view residual[block]) /
            max(1.0, norm(@view system.rhs[block]))
        isfinite(relative) || return relative
        maximum_relative_kkt = max(maximum_relative_kkt, relative)
    end
    maximum_relative_kkt
end

function _register_fallback!(counters::PCGCounters, reason::Symbol)
    counters.direct_fallbacks += 1
    if reason === :insufficient_predicted_contraction
        counters.prediction_rejections += 1
    elseif reason === :nonfinite_initial_residual ||
            reason === :nonfinite_preconditioner ||
            reason === :nonfinite_matvec || reason === :nonfinite_step
        counters.nonfinite_fallbacks += 1
    elseif reason === :nonpositive_preconditioned_residual ||
            reason === :nonpositive_curvature
        counters.nonpositive_curvature_fallbacks += 1
    elseif reason === :preconditioner_exception
        counters.preconditioner_exception_fallbacks += 1
    elseif reason === :cap_exhausted || reason === :kkt_recheck_failed
        counters.cap_exhaustion_fallbacks += 1
    elseif reason === :objective_increase || reason === :objective_nonfinite
        counters.objective_fallbacks += 1
    else
        error("unregistered DARIA channel-PCG fallback reason: $reason")
    end
    nothing
end

function _pcg_failure(iterations::Int, reason::Symbol;
                       initial_kkt=nothing, first_step_kkt=nothing,
                       contraction=nothing, predicted_cap_kkt=nothing)
    (; accepted=false, iterations, blocks=nothing, reason,
       initial_kkt, first_step_kkt, contraction, predicted_cap_kkt)
end

function _true_residual!(cache::SolveCache, system)
    mul!(cache.r, Hermitian(system.normal), cache.x)
    cache.counters.matrix_vector_products += 1
    @inbounds for index in eachindex(cache.r, system.rhs)
        cache.r[index] = system.rhs[index] - cache.r[index]
    end
    cache.r
end

function _apply_preconditioner!(cache::SolveCache, factor,
                                source::AbstractVector{ComplexF64})
    cache.counters.preconditioner_applications += 1
    try
        ldiv!(cache.z, factor, source)
        true
    catch
        false
    end
end

function _pcg_probe_core!(cache::SolveCache, system, factor,
                          initial_x::AbstractVector{ComplexF64},
                          kkt_tolerance::Real)
    _ensure_workspace!(cache, system.variable_count)
    cache.x === initial_x || copyto!(cache.x, initial_x)
    _true_residual!(cache, system)
    _finite_vector(cache.r) || return _pcg_failure(
        0, :nonfinite_initial_residual)
    initial_kkt = _maximum_relative_kkt(system, cache.r)
    isfinite(initial_kkt) || return _pcg_failure(
        0, :nonfinite_initial_residual; initial_kkt)

    _apply_preconditioner!(cache, factor, cache.r) ||
        return _pcg_failure(0, :preconditioner_exception; initial_kkt)
    _finite_vector(cache.z) || return _pcg_failure(
        0, :nonfinite_preconditioner; initial_kkt)
    copyto!(cache.p, cache.z)
    rz = real(dot(cache.r, cache.z))
    isfinite(rz) && rz > 0 || return _pcg_failure(
        0, isfinite(rz) ? :nonpositive_preconditioned_residual :
                          :nonfinite_preconditioner; initial_kkt)

    first_step_kkt = nothing
    contraction = nothing
    predicted_cap_kkt = nothing
    for iteration in 1:PCG_CAP
        mul!(cache.Ap, Hermitian(system.normal), cache.p)
        cache.counters.matrix_vector_products += 1
        _finite_vector(cache.Ap) || return _pcg_failure(
            iteration - 1, :nonfinite_matvec; initial_kkt,
            first_step_kkt, contraction, predicted_cap_kkt)
        curvature = real(dot(cache.p, cache.Ap))
        isfinite(curvature) && curvature > 0 || return _pcg_failure(
            iteration - 1,
            isfinite(curvature) ? :nonpositive_curvature : :nonfinite_step;
            initial_kkt, first_step_kkt, contraction, predicted_cap_kkt)
        alpha = rz / curvature
        isfinite(alpha) || return _pcg_failure(
            iteration - 1, :nonfinite_step; initial_kkt,
            first_step_kkt, contraction, predicted_cap_kkt)
        @inbounds for index in eachindex(cache.x, cache.r, cache.p, cache.Ap)
            cache.x[index] += alpha * cache.p[index]
            cache.r[index] -= alpha * cache.Ap[index]
        end
        cache.counters.pcg_iterations += 1
        _finite_vector(cache.x) && _finite_vector(cache.r) ||
            return _pcg_failure(iteration, :nonfinite_step; initial_kkt,
                first_step_kkt, contraction, predicted_cap_kkt)
        current_kkt = _maximum_relative_kkt(system, cache.r)
        isfinite(current_kkt) || return _pcg_failure(
            iteration, :nonfinite_step; initial_kkt, first_step_kkt,
            contraction, predicted_cap_kkt)

        if iteration == 1
            first_step_kkt = current_kkt
            contraction = initial_kkt == 0.0 ? 0.0 :
                current_kkt / initial_kkt
            predicted_cap_kkt = current_kkt <= kkt_tolerance ?
                current_kkt : current_kkt * contraction^(PCG_CAP - 1)
            if current_kkt > kkt_tolerance &&
                    !(isfinite(contraction) && 0.0 <= contraction < 1.0 &&
                      isfinite(predicted_cap_kkt) &&
                      predicted_cap_kkt <= kkt_tolerance)
                return _pcg_failure(iteration,
                    :insufficient_predicted_contraction; initial_kkt,
                    first_step_kkt, contraction, predicted_cap_kkt)
            end
        end

        if current_kkt <= kkt_tolerance
            _true_residual!(cache, system)
            _finite_vector(cache.r) || return _pcg_failure(
                iteration, :nonfinite_step; initial_kkt, first_step_kkt,
                contraction, predicted_cap_kkt)
            certified = JT.block_residuals(system, cache.r)
            if certified.maximum_relative_kkt <= kkt_tolerance
                return (; accepted=true, iterations=iteration,
                    blocks=certified, reason=nothing, initial_kkt,
                    first_step_kkt, contraction, predicted_cap_kkt)
            end
            return _pcg_failure(iteration, :kkt_recheck_failed;
                initial_kkt, first_step_kkt, contraction,
                predicted_cap_kkt)
        end
        iteration == PCG_CAP && break

        _apply_preconditioner!(cache, factor, cache.r) ||
            return _pcg_failure(iteration, :preconditioner_exception;
                initial_kkt, first_step_kkt, contraction,
                predicted_cap_kkt)
        _finite_vector(cache.z) || return _pcg_failure(
            iteration, :nonfinite_preconditioner; initial_kkt,
            first_step_kkt, contraction, predicted_cap_kkt)
        rz_next = real(dot(cache.r, cache.z))
        isfinite(rz_next) && rz_next > 0 || return _pcg_failure(
            iteration,
            isfinite(rz_next) ? :nonpositive_preconditioned_residual :
                                :nonfinite_preconditioner;
            initial_kkt, first_step_kkt, contraction,
            predicted_cap_kkt)
        beta = rz_next / rz
        isfinite(beta) || return _pcg_failure(
            iteration, :nonfinite_step; initial_kkt, first_step_kkt,
            contraction, predicted_cap_kkt)
        @inbounds for index in eachindex(cache.p, cache.z)
            cache.p[index] = cache.z[index] + beta * cache.p[index]
        end
        _finite_vector(cache.p) || return _pcg_failure(
            iteration, :nonfinite_step; initial_kkt, first_step_kkt,
            contraction, predicted_cap_kkt)
        rz = rz_next
    end
    _pcg_failure(PCG_CAP, :cap_exhausted; initial_kkt, first_step_kkt,
        contraction, predicted_cap_kkt)
end

"""One registered previous-direct-factor PCG attempt on an assembled system."""
function _pcg_probe!(cache::SolveCache, system, factor,
                     initial_x::AbstractVector{ComplexF64},
                     kkt_tolerance::Real)
    preconditioner_start = cache.counters.preconditioner_applications
    matrix_vector_start = cache.counters.matrix_vector_products
    probe = _pcg_probe_core!(cache, system, factor, initial_x,
        kkt_tolerance)
    merge(probe, (;
        preconditioner_applications=
            cache.counters.preconditioner_applications -
                preconditioner_start,
        matrix_vector_products=
            cache.counters.matrix_vector_products - matrix_vector_start))
end

function _channel_record(system, blocks, kkt_tolerance;
                         solver::Symbol, conditional_exact::Bool,
                         pcg_attempted::Bool, pcg_accepted::Bool,
                         pcg_iterations::Int, fallback_reason,
                         direct_fallback::Bool, pcg_initial_kkt=nothing,
                         pcg_first_step_kkt=nothing,
                         pcg_contraction=nothing,
                         pcg_predicted_cap_kkt=nothing,
                         pcg_preconditioner_applications::Int,
                         pcg_matrix_vector_products::Int)
    (; solved_variables=system.variable_count,
       maximum_absolute_kkt=blocks.maximum_absolute_kkt,
       maximum_relative_kkt=blocks.maximum_relative_kkt,
       system_relative_kkt=blocks.system_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=
           blocks.maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt=blocks.symbol_kkt,
       solver, conditional_exact, coupled=true,
       coupled_entries=system.coupled_entries,
       pcg_attempted, pcg_accepted, pcg_iterations, fallback_reason,
       direct_fallback, pcg_initial_kkt, pcg_first_step_kkt,
       pcg_contraction, pcg_predicted_cap_kkt,
       pcg_preconditioner_applications, pcg_matrix_vector_products)
end

function _initial_direct_record(record)
    merge(record, (; pcg_attempted=false, pcg_accepted=false,
        pcg_iterations=0, fallback_reason=nothing, direct_fallback=false,
        pcg_initial_kkt=nothing, pcg_first_step_kkt=nothing,
        pcg_contraction=nothing, pcg_predicted_cap_kkt=nothing,
        pcg_preconditioner_applications=0,
        pcg_matrix_vector_products=0))
end

function _direct_refactor_solve!(problem, state::JC.State,
                                 cache::SolveCache, system;
                                 kkt_tolerance::Real, reason::Symbol,
                                 probe)
    channel_cache = cache.base.base.channel
    channel = channel_cache.channel::S1.CoupledChannelCache
    evaluation = S6._evaluation!(cache.base, problem)
    _register_fallback!(cache.counters, reason)
    try
        channel_cache.counters.numeric_factorization_attempts += 1
        cholesky!(channel.factor, Hermitian(system.normal); check=true)
        channel_cache.counters.numeric_factorizations += 1
        S6._ensure_channel_buffers!(evaluation, system.variable_count)
        channel_cache.counters.linear_solve_attempts += 1
        ldiv!(evaluation.channel_solution, channel.factor, system.rhs)
        channel_cache.counters.linear_solves += 1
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
        cache.counters.direct_solves += 1
        _channel_record(system, blocks, kkt_tolerance;
            solver=:sparse_cholesky_weighted_normal_equations_coupled,
            conditional_exact=true, pcg_attempted=true,
            pcg_accepted=false, pcg_iterations=probe.iterations,
            fallback_reason=reason, direct_fallback=true,
            pcg_initial_kkt=probe.initial_kkt,
            pcg_first_step_kkt=probe.first_step_kkt,
            pcg_contraction=probe.contraction,
            pcg_predicted_cap_kkt=probe.predicted_cap_kkt,
            pcg_preconditioner_applications=
                probe.preconditioner_applications,
            pcg_matrix_vector_products=probe.matrix_vector_products)
    catch
        channel_cache.poisoned = true
        rethrow()
    end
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
        "DARIA-CHANNEL-PCG-01 requires the active coupled temporal prior")
    channel_cache = cache.base.base.channel
    channel_cache.poisoned && error(
        "the DARIA channel cache is poisoned after a failed direct solve")
    cache.counters.channel_blocks += 1

    if channel_cache.channel === nothing
        record = S6.channel_update!(problem, state, w, cache.base;
            config, kkt_tolerance)
        cache.counters.initial_direct_solves += 1
        cache.counters.direct_solves += 1
        return _initial_direct_record(record)
    end

    evaluation = S6._evaluation!(cache.base, problem)
    channel = channel_cache.channel::S1.CoupledChannelCache
    system = S6._refill_channel!(evaluation, channel, problem, state, w;
        config, counters=channel_cache.counters)
    _ensure_workspace!(cache, system.variable_count)
    @inbounds for (local_id, global_index) in enumerate(system.global_indices)
        cache.x[local_id] = state.C[global_index]
    end
    cache.counters.pcg_attempts += 1
    probe = _pcg_probe!(cache, system, channel.factor, cache.x,
        kkt_tolerance)
    cache.counters.completed_probe_preconditioner_applications +=
        probe.preconditioner_applications
    cache.counters.completed_probe_matrix_vector_products +=
        probe.matrix_vector_products
    if probe.accepted
        @inbounds for (local_id, global_index) in
                enumerate(system.global_indices)
            state.C[global_index] = cache.x[local_id]
        end
        cache.counters.pcg_accepted += 1
        return _channel_record(system, probe.blocks, kkt_tolerance;
            solver=:previous_direct_factor_pcg_coupled,
            conditional_exact=false, pcg_attempted=true,
            pcg_accepted=true, pcg_iterations=probe.iterations,
            fallback_reason=nothing, direct_fallback=false,
            pcg_initial_kkt=probe.initial_kkt,
            pcg_first_step_kkt=probe.first_step_kkt,
            pcg_contraction=probe.contraction,
            pcg_predicted_cap_kkt=probe.predicted_cap_kkt,
            pcg_preconditioner_applications=
                probe.preconditioner_applications,
            pcg_matrix_vector_products=probe.matrix_vector_products)
    end
    _direct_refactor_solve!(problem, state, cache, system;
        kkt_tolerance, reason=probe.reason, probe)
end

function _objective_fallback!(problem, state::JC.State, cache::SolveCache,
                              channel, monotonicity;
                              kkt_tolerance::Real)
    channel.pcg_accepted || return channel
    monotonicity.passed && return channel
    cache.counters.pcg_accepted > 0 || error(
        "cannot revoke an uncounted PCG acceptance")
    cache.counters.pcg_accepted -= 1
    reason = monotonicity.finite ? :objective_increase : :objective_nonfinite
    probe = (; iterations=channel.pcg_iterations,
        initial_kkt=channel.pcg_initial_kkt,
        first_step_kkt=channel.pcg_first_step_kkt,
        contraction=channel.pcg_contraction,
        predicted_cap_kkt=channel.pcg_predicted_cap_kkt,
        preconditioner_applications=
            channel.pcg_preconditioner_applications,
        matrix_vector_products=channel.pcg_matrix_vector_products)
    system = S1.cached_system(
        cache.base.base.channel.channel::S1.CoupledChannelCache)
    _direct_refactor_solve!(problem, state, cache, system;
        kkt_tolerance, reason, probe)
end

function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               config::JT.TemporalConfig,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               audit_systems::Bool=false)
    evaluation = S6._evaluation!(cache.base, problem)
    attempt = state.steps + 1
    bit_weights = weights!(evaluation, problem, state, config.robust)
    bit = S6.majorized_bit_block!(problem, state, plan, bit_weights.w,
        cache.base; config)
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
    after_C = objective!(evaluation, problem, state, plan; config).loss
    channel_monotonicity = RX._nonincrease(
        before_C, after_C, nonincrease_tolerance)
    if channel.pcg_accepted && !channel_monotonicity.passed
        channel = _objective_fallback!(problem, state, cache, channel,
            channel_monotonicity; kkt_tolerance=channel_kkt_tolerance)
        after_C = objective!(evaluation, problem, state, plan; config).loss
        channel_monotonicity = RX._nonincrease(
            before_C, after_C, nonincrease_tolerance)
    end
    audit_systems && S1._record_system_audit!(
        cache.base.base.channel, audit_reference)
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
    !cache.solve_claimed && !cache.base.solve_claimed &&
        cache.base.evaluation === nothing &&
        !cache.base.base.solve_claimed && cache.base.base.bit === nothing &&
        !cache.base.base.channel.solve_claimed &&
        !cache.base.base.channel.poisoned &&
        cache.base.base.channel.channel === nothing &&
        cache_record(cache).pattern_builds == 0 &&
        all(isempty, (cache.x, cache.r, cache.z, cache.p, cache.Ap)) &&
        pcg_record(cache).channel_blocks == 0 || throw(ArgumentError(
            "a receiver solve requires a fresh empty channel-PCG cache"))
    cache.solve_claimed = true
    cache.base.solve_claimed = true
    cache.base.base.solve_claimed = true
    cache.base.base.channel.solve_claimed = true
    evaluation = S6._evaluation!(cache.base, problem)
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
        algorithm=
            :majorized_jacobi_b_coupled_tolerance_certified_C_parity_admm_pseudo_huber_temporal_prior,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        bit_block=:gershgorin_majorized_closed_form_jacobi,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true, parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=:previous_direct_factor_pcg_with_sparse_cholesky_fallback,
        channel_pcg_cap=PCG_CAP,
        conditional_channel_minimization=true,
        conditional_channel_tolerance_certified=true,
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
       workspace_counters=workspace_record(cache),
       pcg_counters=pcg_record(cache))
end

end # module
