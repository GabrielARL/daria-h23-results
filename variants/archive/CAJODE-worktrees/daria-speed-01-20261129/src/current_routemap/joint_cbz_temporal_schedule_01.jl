module JointCBZTemporalSchedule01

# DARIA-SCHEDULE-01
#
# Keep DARIA's objective, state, bit block, exact parity-polytope projection,
# scaled-dual update, and total code-side budget.  Change only the channel
# refresh cadence from [b -> C -> (z, phi)]^K to
# C -> [b -> (z, phi)]^k1 -> C -> [b -> (z, phi)]^k2.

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
const SolveCache = S5.SolveCache

export RX, JT, JR, JC, S5, SolveCache, split_budget, channel_block!,
       code_step!, solve

"""Split the registered code-side budget without changing its total."""
function split_budget(iterations::Integer)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    first = fld(Int(iterations), 2)
    (; k1=first, k2=Int(iterations) - first)
end

"""Run one exact DARIA channel minimization without touching `(z, phi)`."""
function channel_block!(problem, state::JC.State, plan::JC.Plan,
                        cache::SolveCache;
                        config::JT.TemporalConfig,
                        channel_index::Integer,
                        code_steps_before::Integer,
                        channel_kkt_tolerance::Real=1e-10,
                        nonincrease_tolerance::Real=1e-10,
                        audit_systems::Bool=false)
    weights = JR.weights(problem, state, config.robust)
    before = JT.objective(problem, state, plan; config).loss
    audit_reference = audit_systems ?
        JT.coupled_system(problem, state, weights.w; config) : nothing
    channel = S5.channel_update!(problem, state, weights.w, cache; config,
        kkt_tolerance=channel_kkt_tolerance)
    audit_systems && S1._record_system_audit!(cache.channel, audit_reference)
    after = JT.objective(problem, state, plan; config).loss
    monotonicity = RX._nonincrease(before, after, nonincrease_tolerance)
    passed = channel.stationarity_passed && monotonicity.passed
    (; event=:channel, channel_index=Int(channel_index),
       code_steps_before=Int(code_steps_before), completed=passed,
       channel_ran=true, consensus_ran=false, before_C=before, after_C=after,
       channel_monotonicity_tolerance=monotonicity.tolerance,
       channel_monotonicity_passed=monotonicity.passed,
       channel_objective_change=monotonicity.change,
       channel_weight_mean=weights.weight_mean,
       channel_weight_min=weights.weight_min,
       channel_weights_below_half=weights.weights_below_half,
       numerical_status=passed ? :passed : :failed,
       numerical_reason=passed ? :channel_block_passed :
           JC._channel_failure_reason(channel, monotonicity),
       channel...)
end

"""Run one DARIA bit update followed immediately by `(z, phi)` consensus."""
function code_step!(problem, state::JC.State, plan::JC.Plan,
                    cache::SolveCache;
                    config::JT.TemporalConfig,
                    phase::Integer,
                    phase_step::Integer,
                    nonincrease_tolerance::Real=1e-10)
    attempt = state.steps + 1
    weights = JR.weights(problem, state, config.robust)
    bit = S5.majorized_bit_block!(
        problem, state, plan, weights.w, cache; config)
    bit_monotonicity = RX._nonincrease(
        bit.before, bit.after, nonincrease_tolerance)
    surrogate_monotonicity = RX._nonincrease(
        bit.surrogate_before, bit.surrogate_after, nonincrease_tolerance)
    common = (; event=:code, phase=Int(phase), phase_step=Int(phase_step),
        attempt, completed=false, completed_update=nothing,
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
        bit_weight_mean=weights.weight_mean,
        bit_weight_min=weights.weight_min,
        bit_weights_below_half=weights.weights_below_half)
    passed = bit_monotonicity.passed && surrogate_monotonicity.passed
    if !passed
        return merge(common, (; numerical_status=:failed,
            numerical_reason=!bit_monotonicity.finite ?
                :bit_objective_nonfinite :
                !surrogate_monotonicity.passed ? :bit_surrogate_increase :
                :bit_objective_increase))
    end

    consensus = JC.consensus_update!(problem, state, plan;
        config=config.robust.jc)
    state.steps += 1
    after = JT.objective(problem, state, plan; config)
    merge(common, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_code_step, consensus_ran=true,
        after_update=after.loss, after_update_terms=after.terms,
        numerical_status=:passed,
        numerical_reason=:complete_code_step_passed), consensus)
end

@inline function _fixed_bits_valid(word, fixed, fixed_bits)
    @inbounds for bit in eachindex(fixed)
        fixed[bit] && word[bit] != fixed_bits[bit] && return false
    end
    true
end

@inline _exception_text(err) = first(sprint(showerror, err), 4000)

"""Solve DARIA with exactly two scheduled channel refreshes.

`iterations == k1 + k2` is mandatory so this experiment changes channel
cadence without silently changing the code-side update budget.
"""
function solve(problem, initial_C, initial_b;
               plan::JC.Plan=JC.prepare(problem),
               config::JT.TemporalConfig,
               iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               k1::Integer=split_budget(iterations).k1,
               k2::Integer=split_budget(iterations).k2,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               cache::SolveCache=SolveCache(),
               audit_systems::Bool=false)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    k1 >= 0 && k2 >= 0 || throw(ArgumentError(
        "phase lengths must be nonnegative"))
    Int(k1) + Int(k2) == Int(iterations) || throw(ArgumentError(
        "k1 + k2 must equal the registered code-side iteration budget"))
    !cache.solve_claimed && cache.bit === nothing &&
        !cache.channel.solve_claimed && !cache.channel.poisoned &&
        cache.channel.channel === nothing &&
        S5.cache_record(cache).pattern_builds == 0 || throw(ArgumentError(
            "a receiver solve requires a fresh empty schedule cache"))
    cache.solve_claimed = true
    cache.channel.solve_claimed = true

    state = JC.initialize(problem, initial_C, initial_b; plan)
    code_traces = NamedTuple[]
    channel_traces = NamedTuple[]
    schedule_events = NamedTuple[]
    hard_word_history = BitVector[]
    accepted = false
    first_accepted_iteration = nothing
    first_valid_iteration = nothing
    acceptance_checks = 0
    numerical_status = :passed
    numerical_reason = :all_scheduled_blocks_passed
    numerical_failure_update = nothing
    numerical_failure_event = nothing
    termination_reason = :iteration_budget_exhausted
    exception = nothing

    event_index = 0
    for (kind, phase, phase_length) in
            ((:channel, 1, 1), (:code, 1, Int(k1)),
             (:channel, 2, 1), (:code, 2, Int(k2)))
        stopped = false
        for phase_step in 1:phase_length
            event_index += 1
            if kind === :channel
                record = try
                    channel_block!(problem, state, plan, cache; config,
                        channel_index=phase,
                        code_steps_before=state.steps,
                        channel_kkt_tolerance, nonincrease_tolerance,
                        audit_systems)
                catch err
                    exception = _exception_text(err)
                    (; event=:channel, channel_index=phase,
                       code_steps_before=state.steps, completed=false,
                       channel_ran=true, consensus_ran=false,
                       numerical_status=:failed,
                       numerical_reason=:channel_exception,
                       exception)
                end
                push!(channel_traces, record)
                push!(schedule_events, merge((; event_index), record))
                if !record.completed
                    numerical_status = :failed
                    numerical_reason = record.numerical_reason
                    numerical_failure_update = state.steps + 1
                    numerical_failure_event = event_index
                    termination_reason = :numerical_failure
                    accepted = false
                    stopped = true
                    break
                end
                continue
            end

            record = try
                code_step!(problem, state, plan, cache; config, phase,
                    phase_step, nonincrease_tolerance)
            catch err
                exception = _exception_text(err)
                merge(RX._exception_record(state.steps + 1, err),
                    (; event=:code, phase, phase_step, channel_ran=false))
            end
            push!(code_traces, record)
            push!(schedule_events, merge((; event_index), record))
            if !record.completed
                numerical_status = :failed
                numerical_reason = record.numerical_reason
                numerical_failure_update = state.steps + 1
                numerical_failure_event = event_index
                termination_reason = :numerical_failure
                accepted = false
                stopped = true
                break
            end

            word = JC.hard_word(problem, state)
            push!(hard_word_history, copy(word))
            valid = JC.syndrome_weight(plan, word) == 0 &&
                _fixed_bits_valid(word, problem.fixed, problem.fixed_bits)
            if valid
                first_valid_iteration === nothing &&
                    (first_valid_iteration = state.steps)
                acceptance_checks += 1
                accepted = try
                    Bool(accept_word(word))
                catch err
                    exception = _exception_text(err)
                    numerical_status = :failed
                    numerical_reason = :acceptance_exception
                    numerical_failure_update = state.steps
                    numerical_failure_event = event_index
                    termination_reason = :numerical_failure
                    false
                end
                numerical_status == :failed && (stopped = true; break)
            else
                accepted = false
            end
            if accepted
                first_accepted_iteration === nothing &&
                    (first_accepted_iteration = state.steps)
                if early_stop_on_accepted
                    termination_reason = :crc_accepted
                    stopped = true
                    break
                end
            end
        end
        stopped && break
    end

    word = JC.hard_word(problem, state)
    syndrome = JC.syndrome_weight(plan, word)
    known_bits_valid = _fixed_bits_valid(
        word, problem.fixed, problem.fixed_bits)
    last_consensus = isempty(code_traces) ? nothing :
        findlast(update -> get(update, :consensus_ran, false), code_traces)
    available = last_consensus !== nothing
    last_update = available ? code_traces[last_consensus] : nothing
    channel_blocks_run = count(
        update -> get(update, :completed, false), channel_traces)
    trace = (;
        algorithm=:two_channel_refresh_majorized_b_parity_admm,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        schedule=:C_then_k1_b_z_phi_then_C_then_k2_b_z_phi,
        k1=Int(k1), k2=Int(k2),
        iterations_requested=Int(iterations),
        iterations_run=state.steps,
        update_attempts=length(code_traces),
        channel_blocks_requested=2,
        channel_blocks_run,
        channel_refresh_after_code_steps=(0, Int(k1)),
        persistent_parity_state=true,
        parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=JT.active_prior(config.prior) ?
            :sparse_cholesky_weighted_normal_equations_coupled :
            :sparse_cholesky_weighted_normal_equations,
        conditional_channel_minimization=true,
        data_fit=:pseudo_huber_of_expected_residual_energy,
        half_quadratic_weights=
            :one_per_observation_recomputed_before_each_scheduled_block,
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
        crc_role=:post_code_step_acceptance_only,
        acceptance_checks, first_valid_iteration,
        final_consensus_available=available,
        final_consensus_update=available ?
            last_update.completed_update : nothing,
        final_primal_rms=available ? last_update.primal_rms : nothing,
        final_dual_rms=available ? last_update.dual_rms : nothing,
        final_integrality_rms=available ?
            last_update.integrality_rms : nothing,
        final_integrality_max=available ?
            last_update.integrality_max : nothing,
        final_maximum_abs_b_minus_z=available ?
            last_update.maximum_abs_b_minus_z : nothing,
        numerical_status, numerical_reason, numerical_failure_update,
        numerical_failure_event, termination_reason, exception,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted,
        updates=code_traces, channel_updates=channel_traces,
        schedule_events)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status,
       numerical_reason, numerical_failure_update, termination_reason, trace,
       hard_word_history, cache_counters=S5.cache_record(cache),
       workspace_counters=S5.workspace_record(cache))
end

end # module
