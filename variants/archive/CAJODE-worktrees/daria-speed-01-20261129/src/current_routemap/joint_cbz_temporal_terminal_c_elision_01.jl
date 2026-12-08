module JointCBZTemporalTerminalCElision01

# DARIA-TERMINAL-C-ELISION-01
#
# Keep DARIA-SPEED-02 unchanged until a successful bit block already produces
# the same strict word certificate used by the retained post-update stopping
# rule.  On that terminal accepted update, consensus still runs, but the
# channel block is not observable by any later bit update and is elided.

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

export RX, JT, JR, JC, EvaluationCache, SolveCache, cache_record,
       workspace_record, evaluation_record, step!, solve

const cache_record = S6.cache_record
const workspace_record = S6.workspace_record
const evaluation_record = S6.evaluation_record

@inline function _fixed_bits_valid(word, fixed, fixed_bits)
    @inbounds for bit in eachindex(fixed)
        fixed[bit] && word[bit] != fixed_bits[bit] && return false
    end
    true
end

@inline _exception_text(err) = first(sprint(showerror, err), 4000)

"""One SPEED-02 update with a strict, terminal-only pre-channel checkpoint."""
function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               config::JT.TemporalConfig,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               audit_systems::Bool=false)
    evaluation = S6._evaluation!(cache, problem)
    attempt = state.steps + 1
    bit_weights = S6.weights!(evaluation, problem, state, config.robust)
    bit = S6.majorized_bit_block!(
        problem, state, plan, bit_weights.w, cache; config)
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
        return merge(bit_trace, (;
            terminal_channel_elided=false,
            final_channel_stationarity_available=false,
            pre_channel_word_valid=false,
            pre_channel_acceptance_checked=false,
            pre_channel_accepted=false,
            pre_channel_acceptance_exception=nothing,
            numerical_status=:failed,
            numerical_reason=!bit_monotonicity.finite ?
                :bit_objective_nonfinite :
                !surrogate_monotonicity.passed ? :bit_surrogate_increase :
                :bit_objective_increase))
    end

    # C and consensus cannot change this word.  Evaluate the registered strict
    # predicate once; a false result falls through to the unchanged SPEED-02
    # tail.  An exception also falls through so the retained full state is
    # produced before solve() reports the same acceptance failure.
    pre_channel_word = JC.hard_word(problem, state)
    pre_channel_word_valid =
        JC.syndrome_weight(plan, pre_channel_word) == 0 &&
        _fixed_bits_valid(
            pre_channel_word, problem.fixed, problem.fixed_bits)
    pre_channel_acceptance_checked =
        early_stop_on_accepted && pre_channel_word_valid
    pre_channel_accepted = false
    pre_channel_acceptance_exception = nothing
    if pre_channel_acceptance_checked
        try
            pre_channel_accepted = Bool(accept_word(pre_channel_word))
        catch err
            pre_channel_acceptance_exception = _exception_text(err)
        end
    end
    checkpoint = (; pre_channel_word_valid,
        pre_channel_acceptance_checked, pre_channel_accepted,
        pre_channel_acceptance_exception)

    if pre_channel_accepted &&
            pre_channel_acceptance_exception === nothing
        consensus = JC.consensus_update!(problem, state, plan;
            config=config.robust.jc)
        state.steps += 1
        return merge(bit_trace, checkpoint, (;
            step=state.steps, completed=true,
            completed_update=state.steps,
            stopped_after=:terminal_channel_elision,
            channel_ran=false, consensus_ran=true,
            terminal_channel_elided=true,
            final_channel_stationarity_available=false,
            after_update=nothing,
            after_update_terms=nothing,
            after_update_objective_available=false,
            numerical_status=:passed,
            numerical_reason=:terminal_channel_elision_passed), consensus)
    end

    channel_weights = S6.weights!(
        evaluation, problem, state, config.robust)
    before_C = bit.after
    audit_reference = audit_systems ?
        JT.coupled_system(problem, state, channel_weights.w; config) : nothing
    channel = S6.channel_update!(problem, state, channel_weights.w, cache;
        config, kkt_tolerance=channel_kkt_tolerance)
    audit_systems && S1._record_system_audit!(
        cache.base.channel, audit_reference)
    after_C = S6.objective!(evaluation, problem, state, plan; config).loss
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
        return merge(bit_trace, checkpoint, channel_trace, (;
            terminal_channel_elided=false,
            final_channel_stationarity_available=true,
            stopped_after=:channel_block, numerical_status=:failed,
            numerical_reason=JC._channel_failure_reason(
                channel, channel_monotonicity)))
    end

    consensus = JC.consensus_update!(problem, state, plan;
        config=config.robust.jc)
    state.steps += 1
    after_update_evaluation = S6.objective!(
        evaluation, problem, state, plan; config)
    merge(bit_trace, checkpoint, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        terminal_channel_elided=false,
        final_channel_stationarity_available=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        after_update_objective_available=true,
        numerical_status=:passed,
        numerical_reason=:complete_update_passed), consensus)
end

step!(problem, state::JC.State, cache::SolveCache;
      plan::JC.Plan=JC.prepare(problem), kwargs...) =
    step!(problem, state, plan, cache; kwargs...)

"""SPEED-02 with only the accepted iteration's terminal channel block elided."""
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
            "a receiver solve requires a fresh empty terminal-elision cache"))
    cache.solve_claimed = true
    cache.base.solve_claimed = true
    cache.base.channel.solve_claimed = true
    S6._evaluation!(cache, problem)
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
                channel_kkt_tolerance, nonincrease_tolerance,
                accept_word, early_stop_on_accepted, audit_systems)
        catch err
            record = RX._exception_record(state.steps + 1, err)
            exception = record.exception
            merge(record, (; terminal_channel_elided=false,
                final_channel_stationarity_available=false,
                pre_channel_word_valid=false,
                pre_channel_acceptance_checked=false,
                pre_channel_accepted=false,
                pre_channel_acceptance_exception=nothing))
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
            if update.pre_channel_acceptance_checked
                if update.pre_channel_acceptance_exception !== nothing
                    exception = update.pre_channel_acceptance_exception
                    numerical_status = :failed
                    numerical_reason = :acceptance_exception
                    numerical_failure_update = iteration
                    termination_reason = :numerical_failure
                    accepted = false
                else
                    accepted = update.pre_channel_accepted
                end
            else
                accepted = try
                    Bool(accept_word(word))
                catch err
                    exception = _exception_text(err)
                    numerical_status = :failed
                    numerical_reason = :acceptance_exception
                    numerical_failure_update = iteration
                    termination_reason = :numerical_failure
                    false
                end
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
    terminal_channel_elisions = count(
        update -> update.terminal_channel_elided, traces)
    channel_blocks_run = count(update -> update.channel_ran, traces)
    final_channel_stationarity_available =
        !isempty(traces) && last(traces).final_channel_stationarity_available
    final_after_update_objective_available = !isempty(traces) &&
        get(last(traces), :after_update_objective_available, false)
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
        conditional_channel_minimization=terminal_channel_elisions == 0,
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
        crc_role=terminal_channel_elisions == 0 ?
            :post_update_acceptance_only :
            :strict_post_bit_terminal_channel_elision,
        terminal_channel_elision_policy=
            :strict_post_bit_check_only_when_early_stop_enabled,
        terminal_channel_elisions, channel_blocks_run,
        terminal_channel_elided=terminal_channel_elisions == 1,
        final_channel_stationarity_available,
        final_after_update_objective_available,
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
