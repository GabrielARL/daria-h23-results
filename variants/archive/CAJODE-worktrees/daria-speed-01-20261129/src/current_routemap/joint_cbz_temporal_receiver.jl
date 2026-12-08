module JointCBZTemporalReceiver

# R3-PARITY-ADMM-TEMPORAL-RECEIVER-001: the receiver operator for the
# TEMPORAL-001 objective J_T.  Everything but the bit block is TEMPORAL-001's:
# the pseudo-Huber fit in half-quadratic form, the coupled five-symbol channel
# block, the parity layer with its exact check-local projections and persistent
# scaled duals, the initialization and the CRC exit rule.
#
# The bit block replaces ROBUST-001's cyclic coordinate sweeps (closed at their
# 50-sweep / 1e-8 gate) by one majorized simultaneous update.  On the
# half-quadratic surrogate at fixed weights w, the signal part is the quadratic
#   Q_s(x) = Q_s(x0) + g'(x - x0) + 1/2 (x - x0)' K (x - x0),      x = 1 - 2b,
# whose matrix K = K_pos - 1/2 diag(vc) has a positive semidefinite part K_pos
# (the weighted received-signal rows) and a diagonal concave part from the
# expected QPSK variance.  Only the coupling of K_pos is majorized, by its
# Gershgorin diagonal D_i = sum_j |K_pos[i,j]| >= K_pos (D - K_pos is symmetric
# and diagonally dominant with a nonnegative diagonal); the diagonal concave
# part, the vertex penalty beta b(1-b) and the consensus quadratic stay exact
# per bit.  The separable surrogate is minimized in closed form, all bits at
# once (Jacobi), with the per-bit curvature
#   rho deg_i - 2 beta + h_i,   h_i = 4 D_i - 2 vc_i >= 0  (w_ev <= 1),
# so every bit subproblem is convex and
#   Q_w(b_new) <= Q_maj(b_new) <= Q_maj(b0) = Q_w(b0),  hence J_T(b_new) <= J_T(b0).
#
# With a known channel at the pilot estimate and unit expected-variance weight
# the coupling is absent, h_i = 0, and the update is S2's closed form
#   b_i = clamp((rho sum(z - u) - g_i - beta) / (rho deg_i - 2 beta), 0, 1),
# computed in S2's arithmetic order, with g_i = w_k llr_i: the bit-zero LLR of
# the observation scaled by its pseudo-Huber weight.  At delta = Inf every
# weight is one and g_i is the LLR itself, so the update is S2's; at the
# registered scale it is S2 on per-observation shrunk LLRs.  `decode_llr` runs
# the kernel on given LLRs with the parity layer alone.
#
# The certificates prove descent of the augmented objective at frozen duals
# across the bit and channel blocks.  The consensus step is ADMM's projection
# and dual update and is not a descent step; the one-step scheme's fixed
# points are the KKT points of the exact scheme.

using LinearAlgebra
using SparseArrays
using Statistics

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalADMM)
    const JT = _INCLUDING_SCOPE.JointCBZTemporalADMM
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_admm.jl"))
    const JT = JointCBZTemporalADMM
end
const JR = JT.JR
const JC = JT.JC
const Parity = JC.Parity
const Core = JC.Core

export majorizer, majorized_bit_block!, step!, solve, decode_llr, bit_update!

# ------------------------------------------------------------- the majorizer

"""
The Gershgorin diagonal of the positive semidefinite part of the bit matrix,
and the resulting per-bit surrogate curvature in b.  `K` and `vc` come from
`JR.bit_workspace` (K carries -vc/2 on its diagonal).
"""
function majorizer(K::SparseMatrixCSC{Float64,Int}, vc::AbstractVector{<:Real}, fixed)
    n = size(K, 1)
    size(K, 2) == n == length(vc) == length(fixed) || throw(DimensionMismatch(
        "bit matrix, variance concavity and fixed mask differ"))
    # The stored diagonal of K may be absent (an exact zero dropped from the
    # sparse structure, as on a known channel at unit variance weight), so the
    # positive diagonal K_pos[i,i] = K[i,i] + vc_i/2 is formed for every bit
    # from the stored value, zero if absent.
    off_diagonal = zeros(Float64, n)
    stored_diagonal = zeros(Float64, n)
    rows = rowvals(K)
    values = nonzeros(K)
    @inbounds for column in 1:n
        for pointer in nzrange(K, column)
            row = rows[pointer]
            value = values[pointer]
            if row == column
                stored_diagonal[column] = value
            else
                off_diagonal[column] += abs(value)
            end
        end
    end
    D = zeros(Float64, n)
    diagonal_pos = zeros(Float64, n)
    @inbounds for bit in 1:n
        diagonal_pos[bit] = stored_diagonal[bit] + 0.5 * vc[bit]
        D[bit] = off_diagonal[bit] + abs(diagonal_pos[bit])
    end
    # h_i = 4 (D_i - vc_i/2) is nonnegative in exact arithmetic when the
    # expected-variance weight is at most one (D_i >= K_pos[i,i] = sum of the
    # bit's weighted signal energies >= vc_i/2).  A value within rounding of
    # zero is a residue of an algebraically zero curvature (a bit without
    # coupling, as on a known channel) and is set to exactly zero; a value
    # below that tolerance is a genuine negative curvature and is refused.
    h = zeros(Float64, n)
    zeroed = 0
    @inbounds for bit in 1:n
        fixed[bit] && continue
        raw = 4.0 * D[bit] - 2.0 * vc[bit]
        tolerance = 64 * eps(Float64) * (4.0 * D[bit] + 2.0 * vc[bit])
        isfinite(raw) || error("nonfinite majorized bit curvature at bit $bit")
        raw < -tolerance && error("the majorized bit curvature is negative at bit $bit: " *
            "the expected-variance weight exceeds one")
        zeroed += raw <= tolerance
        h[bit] = raw <= tolerance ? 0.0 : raw
    end
    # D - K_pos is positive semidefinite by construction (Gershgorin); it is not
    # a run-time check.
    (; D, h, diagonal_pos, zeroed_curvatures=zeroed, off_diagonal)
end

"""
One simultaneous closed-form update of every free bit on the separable
surrogate: `g` is the gradient of the signal surrogate in b at `b0`, `h` the
majorized curvature, and the consensus sum runs over the bit's edges in the
parity plan's order.  With `h` identically zero this is S2's bit update in S2's
arithmetic order.
"""
function bit_update!(b::AbstractVector{Float64}, b0::AbstractVector{<:Real},
                     g::AbstractVector{<:Real}, h::AbstractVector{<:Real},
                     plan::JC.Plan, parity::Parity.ParityState, fixed, fixed_bits;
                     rho::Real, beta::Real)
    n = length(b)
    n == length(b0) == length(g) == length(h) == length(fixed) == length(fixed_bits) ||
        throw(DimensionMismatch("bit update vectors differ"))
    rho64 = Float64(rho)
    beta64 = Float64(beta)
    changed = 0
    clipped = 0
    @inbounds for bit in 1:n
        if fixed[bit]
            b[bit] = Float64(fixed_bits[bit])
            continue
        end
        consensus = 0.0
        edges = plan.variable_edges[bit]
        for edge in edges
            consensus += parity.z[edge] - parity.dual[edge]
        end
        degree = length(edges)
        denominator = rho64 * degree - 2beta64 + h[bit]
        denominator > 0 || error("nonconvex bit subproblem at bit $bit")
        unclipped = (rho64 * consensus - g[bit] - beta64 + h[bit] * b0[bit]) / denominator
        value = clamp(unclipped, 0.0, 1.0)
        clipped += value != unclipped
        changed += value != b0[bit]
        b[bit] = value
    end
    (; changed_coordinates=changed, clipped_coordinates=clipped)
end

"""
The majorized bit block of the receiver on the half-quadratic surrogate at the
weights `w`: one Jacobi update of every free bit.  `before` and `after` are
the registered objective J_T; the surrogate values certify the majorization.
"""
function majorized_bit_block!(problem, state::JC.State, plan::JC.Plan,
                              w::AbstractVector{<:Real}; config::JT.TemporalConfig)
    robust = config.robust
    workspace = JR.bit_workspace(problem, state, w; config=robust)
    before = JT.objective(problem, state, plan; config).loss
    surrogate_before = JT.surrogate(problem, state, plan, w; config)
    major = majorizer(workspace.K, workspace.variance_concavity, problem.fixed)
    gradient_x = workspace.q .+ workspace.Kx
    g = -2.0 .* gradient_x
    b0 = copy(state.b)
    update = bit_update!(state.b, b0, g, major.h, plan, state.parity,
        problem.fixed, problem.fixed_bits; rho=robust.jc.rho, beta=robust.jc.beta)
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
    end
    surrogate_after = JT.surrogate(problem, state, plan, w; config)
    after = JT.objective(problem, state, plan; config).loss
    free = count(!, problem.fixed)
    (; before, after, surrogate_before, surrogate_after,
       surrogate_change=surrogate_after - surrogate_before,
       majorization_gap=surrogate_after - after,
       curvature_max=free == 0 ? 0.0 : maximum(major.h[.!problem.fixed]),
       curvature_mean=free == 0 ? 0.0 : mean(major.h[.!problem.fixed]),
       curvature_zeroed=major.zeroed_curvatures,
       update.changed_coordinates, update.clipped_coordinates)
end

# --------------------------------------------------------------- one update

@inline function _nonincrease(before::Real, after::Real, relative_tolerance::Real=1e-10)
    tolerance = Float64(relative_tolerance) * max(1.0, abs(Float64(before)))
    finite = isfinite(before) && isfinite(after)
    (; passed=finite && after <= before + tolerance, finite, tolerance,
       change=Float64(after - before))
end

"""
The record of an update attempt that threw: an uncompleted update with the
exception text, so that the solve returns its partial trace and state instead
of losing them.  Every numerical field the harness reads is present and NaN.
"""
function _exception_record(attempt::Integer, err)
    message = first(sprint(showerror, err), 4000)
    (; attempt=Int(attempt), completed=false, completed_update=nothing,
       stopped_after=:exception, channel_ran=false, consensus_ran=false,
       before_b=NaN, after_b=NaN, bit_surrogate_before=NaN, bit_surrogate_after=NaN,
       bit_surrogate_change=NaN, bit_surrogate_monotonicity_passed=false,
       bit_monotonicity_tolerance=NaN, bit_monotonicity_passed=false,
       bit_objective_change=NaN, bit_majorization_gap=NaN,
       bit_curvature_max=NaN, bit_curvature_mean=NaN, bit_curvature_zeroed=0,
       bit_changed_coordinates=0, bit_clipped_coordinates=0,
       bit_weight_mean=NaN, bit_weight_min=NaN, bit_weights_below_half=0,
       numerical_status=:failed, numerical_reason=:exception, exception=message)
end

"""
One receiver update: w -> majorized b -> w -> coupled C -> z,u.  The bit
block is certified by the non-increase of its surrogate and of the augmented
objective at frozen duals; the channel block by its coupled KKT residual and
the same non-increase; the consensus step is ADMM's and is not certified.
"""
function step!(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
               config::JT.TemporalConfig, channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10)
    attempt = state.steps + 1
    bit_weights = JR.weights(problem, state, config.robust)
    bit = majorized_bit_block!(problem, state, plan, bit_weights.w; config)
    bit_monotonicity = _nonincrease(bit.before, bit.after, nonincrease_tolerance)
    surrogate_monotonicity = _nonincrease(bit.surrogate_before, bit.surrogate_after,
        nonincrease_tolerance)
    bit_trace = (; attempt, completed=false, completed_update=nothing,
        stopped_after=:bit_block, channel_ran=false, consensus_ran=false,
        before_b=bit.before, after_b=bit.after,
        bit_surrogate_before=bit.surrogate_before, bit_surrogate_after=bit.surrogate_after,
        bit_surrogate_change=bit.surrogate_change,
        bit_surrogate_monotonicity_passed=surrogate_monotonicity.passed,
        bit_monotonicity_tolerance=bit_monotonicity.tolerance,
        bit_monotonicity_passed=bit_monotonicity.passed,
        bit_objective_change=bit_monotonicity.change,
        bit_majorization_gap=bit.majorization_gap,
        bit_curvature_max=bit.curvature_max, bit_curvature_mean=bit.curvature_mean,
        bit_curvature_zeroed=bit.curvature_zeroed,
        bit_changed_coordinates=bit.changed_coordinates,
        bit_clipped_coordinates=bit.clipped_coordinates,
        bit_weight_mean=bit_weights.weight_mean, bit_weight_min=bit_weights.weight_min,
        bit_weights_below_half=bit_weights.weights_below_half)
    bit_ok = bit_monotonicity.passed && surrogate_monotonicity.passed
    if !bit_ok
        return merge(bit_trace, (; numerical_status=:failed,
            numerical_reason=!bit_monotonicity.finite ? :bit_objective_nonfinite :
                !surrogate_monotonicity.passed ? :bit_surrogate_increase : :bit_objective_increase))
    end

    channel_weights = JR.weights(problem, state, config.robust)
    before_C = bit.after
    channel = JT.channel_update!(problem, state, channel_weights.w; config,
        kkt_tolerance=channel_kkt_tolerance)
    after_C = JT.objective(problem, state, plan; config).loss
    channel_monotonicity = _nonincrease(before_C, after_C, nonincrease_tolerance)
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

"""
The bounded receiver: TEMPORAL-001's solve with the majorized bit block.  An
exception thrown inside an update or by the acceptance predicate ends the
solve as a numerical failure (`:exception` or `:acceptance_exception`) with the
partial trace, the hard-word history and the state intact.
"""
function solve(problem, initial_C, initial_b; plan::JC.Plan=JC.prepare(problem),
               config::JT.TemporalConfig, iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               channel_kkt_tolerance::Real=1e-10, nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false, early_stop_on_accepted::Bool=true)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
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
            step!(problem, state, plan; config, channel_kkt_tolerance, nonincrease_tolerance)
        catch err
            record = _exception_record(state.steps + 1, err)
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
            all(word[problem.fixed] .== problem.fixed_bits[problem.fixed])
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
    known_bits_valid = all(word[problem.fixed] .== problem.fixed_bits[problem.fixed])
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
        prior_gain=copy(config.prior.gain), prior_precision=copy(config.prior.precision),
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
        final_maximum_abs_b_minus_z=available ? last_consensus.maximum_abs_b_minus_z : nothing,
        numerical_status, numerical_reason, numerical_failure_update, termination_reason,
        exception,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status, numerical_reason,
       numerical_failure_update, termination_reason, trace, hard_word_history)
end

# --------------------------------------------------------- the known channel

"""
The same bit update on log-likelihood ratios with a known unit channel: the
signal gradient in b is the bit-zero LLR, the majorized curvature is zero, and
the parity layer is the receiver's.  This is the S2 experiment's update rule,
run through the receiver's kernel, for the AWGN reduction check.  The initial
hard decision is checked before any update, as S2 does.
"""
function decode_llr(plan::JC.Plan, llr::AbstractVector{<:Real};
                    rho::Real=3.0, beta::Real=0.8, iterations::Integer=200,
                    fixed::AbstractVector{Bool}=falses(plan.parity.nbits),
                    fixed_bits::AbstractVector{Bool}=falses(plan.parity.nbits),
                    accept_word::Function=word -> true)
    n = plan.parity.nbits
    length(llr) == n && all(isfinite, llr) || throw(ArgumentError(
        "one finite bit-zero log-likelihood ratio is required per code bit"))
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    g = Float64.(llr)
    h = zeros(Float64, n)
    b = Float64.(g .< 0)
    @inbounds for bit in 1:n
        fixed[bit] && (b[bit] = Float64(fixed_bits[bit]))
    end
    x = 1.0 .- 2.0 .* b
    parity = Parity.initialize(plan.parity, x, fixed, fixed_bits)
    hard = BitVector(b .>= 0.5)
    hard[fixed] .= fixed_bits[fixed]
    valid(word) = JC.syndrome_weight(plan, word) == 0 && all(word[fixed] .== fixed_bits[fixed])
    first_valid_iteration = valid(hard) ? 0 : nothing
    accepted = first_valid_iteration === 0 && Bool(accept_word(hard))
    first_accepted_iteration = accepted ? 0 : nothing
    iterations_run = 0
    b0 = similar(b)
    if !accepted
        for iteration in 1:Int(iterations)
            iterations_run = iteration
            copyto!(b0, b)
            bit_update!(b, b0, g, h, plan, parity, fixed, fixed_bits; rho, beta)
            @inbounds for bit in 1:n
                x[bit] = 1.0 - 2.0 * b[bit]
            end
            Parity.consensus_update!(plan.parity, parity, x, fixed, fixed_bits; rho)
            @inbounds for bit in 1:n
                hard[bit] = b[bit] >= 0.5
                fixed[bit] && (hard[bit] = fixed_bits[bit])
            end
            if valid(hard)
                first_valid_iteration === nothing && (first_valid_iteration = iteration)
                if Bool(accept_word(hard))
                    accepted = true
                    first_accepted_iteration = iteration
                    break
                end
            end
        end
    end
    (; word=copy(hard), relaxed=b, accepted, first_valid_iteration, first_accepted_iteration,
       iterations_run, syndrome=JC.syndrome_weight(plan, hard),
       consensus_updates=parity.total_updates, bp_calls=0, minsum_calls=0)
end

end # module
