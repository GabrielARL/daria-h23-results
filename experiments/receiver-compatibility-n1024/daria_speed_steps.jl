# The parity/dual update changes only the consensus term. Reuse the physical,
# robust and temporal terms just evaluated after the channel update. The scalar
# reduction and final additions retain the native objective's order.
function _consensus_evaluation(problem::WorkspaceProblem, state::JC.State, plan::JC.Plan,
                               previous; config::JT.TemporalConfig)
    consensus = 0.0
    @inbounds for edge in eachindex(plan.parity.variables)
        bit = plan.parity.variables[edge]
        residual = state.b[bit] - state.parity.z[edge] + state.parity.dual[edge]
        consensus += 0.5 * config.robust.jc.rho * residual^2
    end
    terms = merge(previous.terms, (; consensus))
    base = terms.robust_fit + terms.anchor + terms.smoothness + terms.binary + consensus
    (; loss=JT.active_prior(config.prior) ? base + terms.temporal : base, terms)
end

# Adapted from the retained SPEED-S2 step. Update order, failure handling and
# every returned trace field are unchanged.
function S2.step!(problem::WorkspaceProblem, state::JC.State, plan::JC.Plan, cache::S2.SolveCache;
               config::JT.TemporalConfig, channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               audit_systems::Bool=false)
    attempt = state.steps + 1
    bit_weights = _solve_weights!(problem, state, config.robust)
    bit = S2.majorized_bit_block!(problem, state, plan, bit_weights.w, cache; config)
    bit_monotonicity = S2.RX._nonincrease(bit.before, bit.after, nonincrease_tolerance)
    surrogate_monotonicity = S2.RX._nonincrease(bit.surrogate_before,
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

    # The bit block's final objective just filled energies at this state.
    channel_weights = _solve_weights!(problem, state, config.robust; energy_ready=true)
    before_C = bit.after
    audit_reference = audit_systems ?
        JT.coupled_system(problem, state, channel_weights.w; config) : nothing
    channel = S2.channel_update!(problem, state, channel_weights.w, cache; config,
        kkt_tolerance=channel_kkt_tolerance)
    audit_systems && S2.S1._record_system_audit!(cache.channel, audit_reference)
    channel_evaluation = JT.objective(problem, state, plan; config)
    after_C = channel_evaluation.loss
    channel_monotonicity = S2.RX._nonincrease(before_C, after_C, nonincrease_tolerance)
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
    after_update_evaluation = _consensus_evaluation(problem, state, plan, channel_evaluation; config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed, numerical_reason=:complete_update_passed),
        consensus)
end
