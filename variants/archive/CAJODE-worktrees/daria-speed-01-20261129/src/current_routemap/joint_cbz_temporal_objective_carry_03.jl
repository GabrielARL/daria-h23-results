module JointCBZTemporalObjectiveCarry03

# DARIA-OBJECTIVE-CARRY-03
#
# Frozen card SHA-256:
# 5067bdb8b487a898f9656e07867630d0e5bcedf9dcc9927645c6810fd5fdfe82
#
# A completed SPEED-02 update already evaluates and records the full objective.
# Within one solve, no scientific state changes before the next bit block unless
# the opaque acceptance callback is invoked. Carry only that completed scalar
# into the next bit block through one lazily created typed output cell. Every
# other evaluation and diagnostic remains in the retained order. Standalone
# step! deliberately remains the SPEED-02 step.

using Statistics

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS6)
    const S6 = getfield(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS6)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s6.jl"))
    const S6 = JointCBZTemporalSpeedS6
end

const S5 = S6.S5
const S2 = S6.S2
const S1 = S6.S1
const RX = S6.RX
const JT = S6.JT
const JR = S6.JR
const JC = S6.JC
const Core = S6.Core
const Parity = S6.Parity

const EvaluationCache = S6.EvaluationCache
const SolveCache = S6.SolveCache
const cache_record = S6.cache_record
const workspace_record = S6.workspace_record
const evaluation_record = S6.evaluation_record
const cached_system = S6.cached_system
const pattern_matches = S6.pattern_matches
const audit_records = S6.audit_records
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
const channel_update! = S6.channel_update!

export RX, JT, JR, JC, EvaluationCache, SolveCache, cache_record,
       workspace_record, evaluation_record, cached_system, pattern_matches,
       audit_records, observation_energies!, weights!, base_objective!,
       robust_objective!, robust_surrogate!, temporal_term!, objective!,
       surrogate!, bit_workspace!, majorizer!, channel_update!, step!, solve

"""The retained bit block with only its already-known `before` scalar supplied."""
function _majorized_bit_block_with_before!(
        problem, state::JC.State, plan::JC.Plan,
        w::AbstractVector{<:Real}, cache::SolveCache,
        before::Float64; config::JT.TemporalConfig)
    evaluation = S6._evaluation!(cache, problem)
    robust = config.robust
    workspace = bit_workspace!(cache, problem, state, w; config=robust)
    surrogate_before = surrogate!(
        evaluation, problem, state, plan, w; config)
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
    surrogate_after = surrogate!(
        evaluation, problem, state, plan, w; config)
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

"""One SPEED-02 update with its start-of-bit objective supplied."""
function _step_with_start_objective!(
        problem, state::JC.State, plan::JC.Plan, cache::SolveCache,
        carried_before::Float64;
        config::JT.TemporalConfig,
        channel_kkt_tolerance::Real=1e-10,
        nonincrease_tolerance::Real=1e-10,
        audit_systems::Bool=false)
    evaluation = S6._evaluation!(cache, problem)
    attempt = state.steps + 1
    bit_weights = weights!(evaluation, problem, state, config.robust)
    bit = _majorized_bit_block_with_before!(problem, state, plan,
        bit_weights.w, cache, carried_before; config)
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

# The public one-update operation is deliberately the unmodified SPEED-02
# operation. It neither consumes nor creates scalar carry state.
function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               kwargs...)
    S6.step!(problem, state, plan, cache; kwargs...)
end

step!(problem, state::JC.State, cache::SolveCache;
      plan::JC.Plan=JC.prepare(problem), kwargs...) =
    S6.step!(problem, state, cache; plan, kwargs...)

@inline function _fixed_bits_valid(word, fixed, fixed_bits)
    @inbounds for bit in eachindex(fixed)
        fixed[bit] && word[bit] != fixed_bits[bit] && return false
    end
    true
end

"""Write the completed objective through a concrete typed-output barrier."""
Base.@noinline function _extract_completed_after_update!(
        destination::Base.RefValue{Float64}, update::T) where {T<:NamedTuple}
    destination[] = getfield(update, :after_update)::Float64
    nothing
end

"""SPEED-02 with allocation-neutral typed scalar carry between safe attempts."""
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
    evaluation = S6._evaluation!(cache, problem)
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
    have_carry::Bool = false
    carried_before::Float64 = 0.0
    carry_destination::Union{Nothing,Base.RefValue{Float64}} = nothing
    for iteration in 1:Int(iterations)
        update = try
            if have_carry
                _step_with_start_objective!(problem, state, plan, cache,
                    carried_before; config, channel_kkt_tolerance,
                    nonincrease_tolerance, audit_systems)
            else
                S6.step!(problem, state, plan, cache; config,
                    channel_kkt_tolerance, nonincrease_tolerance,
                    audit_systems)
            end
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
        callback_invoked = false
        if valid
            first_valid_iteration === nothing &&
                (first_valid_iteration = iteration)
            acceptance_checks += 1
            callback_invoked = true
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

        # Only a completed update can seed a carry. Every opaque callback
        # invocation invalidates it if another attempt will execute.
        if iteration < Int(iterations)
            if callback_invoked
                have_carry = false
            else
                if carry_destination === nothing
                    carry_destination = Ref{Float64}(0.0)
                end
                destination = carry_destination::Base.RefValue{Float64}
                _extract_completed_after_update!(destination, update)
                carried_before = destination[]
                have_carry = true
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
