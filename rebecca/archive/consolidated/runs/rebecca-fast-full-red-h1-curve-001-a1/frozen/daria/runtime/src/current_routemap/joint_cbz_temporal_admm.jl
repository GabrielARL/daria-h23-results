module JointCBZTemporalADMM

# R3-PARITY-ADMM-TEMPORAL-001: the ROBUST-001 joint C,b,z core with one
# cross-symbol channel prior added to its objective.  For every adjacent pair of
# OFDM symbols (s, s+1) the prior penalizes the innovation of the fitted channel
# itself, on every active banded coefficient:
#
#   T(C) = sum_{s=1}^{S-1} p_s sum_{slot,k} |C[slot,k,s+1] - a_s C[slot,k,s]|^2
#
# with one complex transition gain a_s and one precision p_s per pair.  Both are
# derived from the pilot carriers alone (`derive_prior`); no coded bit, no word
# and no objective value enters them.  The registered objective is
#
#   J_T(C,b) = J_R(C,b) + T(C),
#
# where J_R is ROBUST-001's pseudo-Huber objective.  T is a positive
# semidefinite quadratic in C and does not depend on b, so: the bit block is
# ROBUST-001's, unchanged; the channel block is still an exact weighted
# least-squares solve, now one coupled system over all S symbols; the
# half-quadratic majorization and the non-increase argument are unchanged
# (T enters the surrogate additively); the conditional channel fit of a hard
# word remains strictly convex with a unique minimizer.  With every precision
# zero the term is absent and every operation dispatches to ROBUST-001's code,
# so the reduction is bitwise.

using LinearAlgebra
using SparseArrays
using Statistics

# One copy of the ROBUST-001 core: reuse `JointCBZRobustADMM` when the including
# scope already holds it (the registered runner includes ROBUST-001's runner
# first), otherwise include the frozen file here (the focused core tests).
const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZRobustADMM)
    const JR = _INCLUDING_SCOPE.JointCBZRobustADMM
else
    include(joinpath(@__DIR__, "joint_cbz_robust_admm.jl"))
    const JR = JointCBZRobustADMM
end
const JC = JR.JC
const Core = JR.Core

export TemporalPrior, TemporalConfig, zero_prior, active_prior, derive_prior,
       pilot_noise_variance, temporal_term, objective, surrogate, coupled_system,
       channel_update!, channel_kkt, step!, solve, profile, channel_movement

# ------------------------------------------------------------------ the prior

"""One transition gain and one precision for every adjacent pair of OFDM symbols."""
struct TemporalPrior
    gain::Vector{ComplexF64}
    precision::Vector{Float64}
    function TemporalPrior(gain, precision)
        length(gain) == length(precision) || throw(DimensionMismatch(
            "one gain and one precision per adjacent symbol pair are required"))
        all(isfinite, gain) || throw(ArgumentError("transition gains must be finite"))
        all(p -> isfinite(p) && p >= 0, precision) || throw(ArgumentError(
            "precisions must be finite and nonnegative"))
        new(ComplexF64.(gain), Float64.(precision))
    end
end

pair_count(problem) = max(length(problem.locals) - 1, 0)
zero_prior(problem) = TemporalPrior(zeros(ComplexF64, pair_count(problem)),
    zeros(Float64, pair_count(problem)))
active_prior(prior::TemporalPrior) = any(>(0), prior.precision)

"""ROBUST-001's configuration plus the prior."""
struct TemporalConfig
    robust::JR.RobustConfig
    prior::TemporalPrior
end

function _validate_prior(problem, prior::TemporalPrior)
    length(prior.precision) == pair_count(problem) || throw(DimensionMismatch(
        "the prior has $(length(prior.precision)) pairs; the problem has $(pair_count(problem))"))
    nothing
end

"""The ICI slot of the carrier itself (the diagonal of the banded response)."""
diagonal_slot(local_problem) = local_problem.ici_half_width + 1

"""
Variance of the pilot estimate's noise, per symbol, in the scaled units of C0:
N * noise_power / scale_s^2.  The full FFT of a block is unnormalized (a bin's
noise variance is N times the per-sample noise power), the pilot symbols have
unit modulus, the offset corrections are unit-modulus, and C0 is h0 / scale_s.
"""
function pilot_noise_variance(problem, noise_power::Real)
    isfinite(noise_power) && noise_power >= 0 || throw(ArgumentError(
        "the noise power must be finite and nonnegative"))
    N = size(problem.C0, 2)
    Float64[N * Float64(noise_power) / Float64(scale)^2 for scale in problem.scales]
end

"""
The registered derivation of the prior from the pilot carriers of each adjacent
symbol pair, using only C0 (the pilot estimate), the shared pilot carriers, the
pilot-estimate noise variances `pilot_noise` (from the registered noise power,
`pilot_noise_variance`) and the registered per-symbol pilot variances:

- gain: the least-squares complex gain from C0_s to C0_{s+1} on the shared pilot
  carriers, a_s = sum conj(c) c' / sum |c|^2;
- raw: the mean squared residual of that regression, mean |c' - a_s c|^2;
- noise: the part of `raw` expected from the pilot-estimate noise alone,
  sigma_{s+1}^2 + |a_s|^2 sigma_s^2, with sigma^2 the pilot-estimate noise
  variances;
- floor: max(v_s, v_{s+1}) / anchor_weight, the anchor's own variance, so that
  per pair the coupling is never more certain than the pilot anchor;
- innovation: max(raw - noise, floor); precision: 1 / innovation.

Everything is in the scaled channel units of C0.  Nothing here depends on a
codeword, a bit state or any objective value.
"""
function derive_prior(problem; anchor_weight::Real, pilot_noise::AbstractVector{<:Real})
    isfinite(anchor_weight) && anchor_weight > 0 || throw(ArgumentError(
        "the anchor weight must be finite and positive"))
    S = length(problem.locals)
    length(pilot_noise) == S || throw(DimensionMismatch(
        "one pilot-noise variance per symbol is required"))
    all(v -> isfinite(v) && v >= 0, pilot_noise) || throw(ArgumentError(
        "pilot-noise variances must be finite and nonnegative"))
    gains = ComplexF64[]
    precisions = Float64[]
    records = NamedTuple[]
    for s in 1:S-1
        this, next = problem.locals[s], problem.locals[s + 1]
        slot = diagonal_slot(this)
        slot == diagonal_slot(next) || error("ICI half-width differs between symbols")
        shared = sort!(collect(intersect(Set(this.pilot_idx), Set(next.pilot_idx))))
        length(shared) >= 3 || error("fewer than three shared pilot carriers between symbols $s and $(s + 1)")
        c = ComplexF64[problem.C0[slot, k, s] for k in shared]
        c_next = ComplexF64[problem.C0[slot, k, s + 1] for k in shared]
        energy = sum(abs2, c)
        energy > 0 || error("zero pilot energy in symbol $s")
        gain = sum(conj(c[i]) * c_next[i] for i in eachindex(c)) / energy
        raw = mean(abs2(c_next[i] - gain * c[i]) for i in eachindex(c))
        v_this = Float64(problem.variances[s])
        v_next = Float64(problem.variances[s + 1])
        sigma_this = Float64(pilot_noise[s])
        sigma_next = Float64(pilot_noise[s + 1])
        noise = sigma_next + abs2(gain) * sigma_this
        floor = max(v_this, v_next) / Float64(anchor_weight)
        corrected = raw - noise
        innovation = max(corrected, floor)
        precision = 1.0 / innovation
        isfinite(gain) && isfinite(precision) && precision > 0 ||
            error("nonfinite prior for the pair ($s, $(s + 1))")
        push!(gains, gain)
        push!(precisions, precision)
        push!(records, (; pair=s, shared_pilots=length(shared), gain,
            gain_magnitude=abs(gain), gain_phase=angle(gain), raw,
            pilot_noise_this=sigma_this, pilot_noise_next=sigma_next, noise,
            corrected, floor, floor_active=corrected < floor, innovation, precision,
            anchor_precision_this=Float64(anchor_weight) / v_this,
            anchor_precision_next=Float64(anchor_weight) / v_next))
    end
    (; prior=TemporalPrior(gains, precisions), records)
end

# -------------------------------------------------------------- the objective

"""Pairs of linear indices (into C) coupled by the prior: (index in s, index in s+1) for every active coefficient present in both symbols."""
function coupled_indices(problem, s::Int)
    this, next = problem.locals[s], problem.locals[s + 1]
    response_count = size(problem.C0, 1)
    pairs = Tuple{Int,Int}[]
    linear = LinearIndices(problem.C0)
    next_active = Set(next.active)
    for carrier in this.active
        carrier in next_active || continue
        @inbounds for slot in 1:response_count
            this.neighbor_idx[slot, carrier] == 0 && continue
            next.neighbor_idx[slot, carrier] == 0 && continue
            push!(pairs, (linear[slot, carrier, s], linear[slot, carrier, s + 1]))
        end
    end
    pairs
end

"""T(C) and its per-pair values."""
function temporal_term(problem, C, prior::TemporalPrior)
    _validate_prior(problem, prior)
    size(C) == size(problem.C0) || throw(DimensionMismatch("channel shape differs"))
    pairs = Float64[]
    total = 0.0
    for s in 1:pair_count(problem)
        p = prior.precision[s]
        value = 0.0
        if p > 0
            a = prior.gain[s]
            @inbounds for (i, j) in coupled_indices(problem, s)
                value += p * abs2(C[j] - a * C[i])
            end
        end
        push!(pairs, value)
        total += value
    end
    (; value=total, pairs)
end

"""The registered objective J_T = J_R + T.  With every precision zero the value is ROBUST-001's, bitwise."""
function objective(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
                   config::TemporalConfig, augmented::Bool=true)
    base = JR.objective(problem, state, plan; config=config.robust, augmented)
    active_prior(config.prior) || return (; loss=base.loss,
        terms=merge(base.terms, (; temporal=0.0)))
    temporal = temporal_term(problem, state.C, config.prior).value
    (; loss=base.loss + temporal, terms=merge(base.terms, (; temporal)))
end

"""The half-quadratic surrogate at fixed weights, plus T."""
function surrogate(problem, state::JC.State, plan::JC.Plan, w::AbstractVector{<:Real};
                   config::TemporalConfig, augmented::Bool=true)
    base = JR.surrogate(problem, state, plan, w; config=config.robust, augmented)
    active_prior(config.prior) || return base
    base + temporal_term(problem, state.C, config.prior).value
end

# ------------------------------------------------------------- the C block

"""
The coupled weighted normal equations of all S symbols: ROBUST-001's per-symbol
systems on the block diagonal plus the prior's coupling blocks.  For each
coupled coefficient pair (c in s, c' in s+1) the prior adds
    [ p|a|^2   -p conj(a) ]
    [ -p a      p         ]
to the Hermitian normal matrix and nothing to the right-hand side.
"""
function coupled_system(problem, state::JC.State, w::AbstractVector{<:Real};
                        config::TemporalConfig)
    _validate_prior(problem, config.prior)
    S = length(problem.locals)
    systems = [JR.assemble_channel_system(problem, state, w, s, problem.locals[s];
                                          config=config.robust) for s in 1:S]
    offsets = zeros(Int, S + 1)
    for s in 1:S
        offsets[s + 1] = offsets[s] + systems[s].variable_count
    end
    variable_count = offsets[end]
    rows = Int[]
    columns = Int[]
    values = ComplexF64[]
    rhs = zeros(ComplexF64, variable_count)
    global_indices = Int[]
    local_of = Dict{Int,Int}()
    for s in 1:S
        system = systems[s]
        system.variable_count == 0 && continue
        r, c, v = findnz(system.normal)
        append!(rows, r .+ offsets[s])
        append!(columns, c .+ offsets[s])
        append!(values, v)
        rhs[offsets[s]+1:offsets[s + 1]] .= system.rhs
        for (local_id, global_index) in enumerate(system.global_indices)
            push!(global_indices, global_index)
            local_of[global_index] = offsets[s] + local_id
        end
    end
    coupled_entries = 0
    for s in 1:S-1
        p = config.prior.precision[s]
        p > 0 || continue
        a = config.prior.gain[s]
        for (i, j) in coupled_indices(problem, s)
            row_i = get(local_of, i, 0)
            row_j = get(local_of, j, 0)
            row_i > 0 && row_j > 0 || error("a coupled coefficient is not a solved variable")
            JC._add_entry!(rows, columns, values, row_i, row_i, p * abs2(a))
            JC._add_entry!(rows, columns, values, row_j, row_j, p)
            JC._add_entry!(rows, columns, values, row_i, row_j, -p * conj(a))
            JC._add_entry!(rows, columns, values, row_j, row_i, -p * a)
            coupled_entries += 1
        end
    end
    normal = sparse(rows, columns, values, variable_count, variable_count)
    (; normal, rhs, global_indices, variable_count, offsets,
       symbol_counts=[system.variable_count for system in systems], coupled_entries)
end

"""
Exact channel block: with an active prior, one coupled sparse Cholesky solve of
all S symbols; otherwise ROBUST-001's per-symbol solve, bitwise.
"""
function channel_update!(problem, state::JC.State, w::AbstractVector{<:Real};
                         config::TemporalConfig, kkt_tolerance::Real=1e-10,
                         force_coupled::Bool=false)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch("weights differ from the observations"))
    if !active_prior(config.prior) && !force_coupled
        update = JR.channel_update!(problem, state, w; config=config.robust, kkt_tolerance)
        return merge(update, (; coupled=false))
    end
    system = coupled_system(problem, state, w; config)
    system.variable_count == 0 && return (; solved_variables=0, maximum_absolute_kkt=0.0,
        maximum_relative_kkt=0.0, kkt_tolerance=Float64(kkt_tolerance),
        stationarity_passed=true, symbol_kkt=NamedTuple[],
        solver=:sparse_cholesky_weighted_normal_equations_coupled,
        conditional_exact=true, coupled=true)
    hermitian_normal = Hermitian(system.normal)
    factor = cholesky(hermitian_normal; check=true)
    solution = factor \ system.rhs
    residual = hermitian_normal * solution - system.rhs
    blocks = block_residuals(system, residual)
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
       conditional_exact=true, coupled=true, coupled_entries=system.coupled_entries)
end

"""
Per-symbol residual norms of the coupled system, in ROBUST-001's convention:
the relative residual of each symbol's block is its norm over max(1, the
block's right-hand-side norm), and the maximum over symbols is the reported
relative KKT residual.  The whole-system ratio is reported as well.
"""
function block_residuals(system, residual)
    maximum_relative_kkt = 0.0
    maximum_absolute_kkt = 0.0
    symbol_kkt = NamedTuple[]
    for s in eachindex(system.symbol_counts)
        system.symbol_counts[s] == 0 && continue
        block = system.offsets[s]+1:system.offsets[s + 1]
        block_residual = norm(@view residual[block])
        block_rhs = norm(@view system.rhs[block])
        relative = block_residual / max(1.0, block_rhs)
        isfinite(relative) || error("nonfinite coupled channel normal-equation residual")
        maximum_relative_kkt = max(maximum_relative_kkt, relative)
        maximum_absolute_kkt = max(maximum_absolute_kkt, block_residual)
        push!(symbol_kkt, (; symbol=s, variables=system.symbol_counts[s],
            absolute_residual=block_residual, relative_residual=relative, rhs_norm=block_rhs))
    end
    (; maximum_relative_kkt, maximum_absolute_kkt,
       system_relative_kkt=norm(residual) / max(1.0, norm(system.rhs)), symbol_kkt)
end

"""
Residual of the coupled normal equations at the current C and weights, without
solving.  It is the Wirtinger gradient of the surrogate with respect to conj(C)
(the real gradient is twice its real and imaginary parts); at w = w*(C) it is
that gradient of J_T, so a small relative value certifies stationarity of J_T.
"""
function channel_kkt(problem, state::JC.State, w::AbstractVector{<:Real};
                     config::TemporalConfig, force_coupled::Bool=false)
    if !active_prior(config.prior) && !force_coupled
        return JR.channel_kkt(problem, state, w; config=config.robust)
    end
    system = coupled_system(problem, state, w; config)
    system.variable_count == 0 && return (; maximum_relative_kkt=0.0, maximum_absolute_kkt=0.0)
    current = [state.C[index] for index in system.global_indices]
    residual = Hermitian(system.normal) * current - system.rhs
    blocks = block_residuals(system, residual)
    (; maximum_relative_kkt=blocks.maximum_relative_kkt,
       maximum_absolute_kkt=blocks.maximum_absolute_kkt,
       system_relative_kkt=blocks.system_relative_kkt)
end

# --------------------------------------------------------------- one update

"""
ROBUST-001's update, w -> b -> w -> C -> z,u, with the registered objective
J_T in every non-increase check and the coupled channel block.  The bit block
is ROBUST-001's: T does not depend on b.
"""
function step!(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
               config::TemporalConfig, bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50, channel_kkt_tolerance::Real=1e-10)
    attempt = state.steps + 1
    bit_weights = JR.weights(problem, state, config.robust)
    before_b_evaluation = objective(problem, state, plan; config)
    before_b = before_b_evaluation.loss
    bit = JR.bit_block!(problem, state, plan, bit_weights.w; config=config.robust,
        tolerance=bit_kkt_tolerance, max_sweeps=bit_max_sweeps)
    after_b_evaluation = objective(problem, state, plan; config)
    after_b = after_b_evaluation.loss
    bit_monotonicity = JC._block_nonincrease(before_b, after_b)
    bit_trace = (; attempt, completed=false, completed_update=nothing,
        stopped_after=:bit_block, channel_ran=false, consensus_ran=false,
        before_b, after_b,
        before_b_terms=before_b_evaluation.terms,
        after_b_terms=after_b_evaluation.terms,
        bit_monotonicity_tolerance=bit_monotonicity.tolerance,
        bit_monotonicity_passed=bit_monotonicity.passed,
        bit_objective_change=bit_monotonicity.change,
        bit_sweeps=bit.sweeps_run,
        bit_sweep_budget=bit.sweeps_requested,
        bit_kkt_tolerance=bit.tolerance,
        bit_kkt_converged=bit.converged,
        bit_initial_kkt=bit.initial_kkt,
        bit_final_kkt=bit.final_kkt,
        bit_changed_coordinates=bit.total_changed_coordinates,
        bit_maximum_predicted_increase=bit.maximum_predicted_increase,
        bit_predicted_actual_discrepancy=bit.predicted_actual_discrepancy,
        bit_majorization_gap=bit.majorization_gap,
        bit_weight_mean=bit_weights.weight_mean, bit_weight_min=bit_weights.weight_min,
        bit_weights_below_half=bit_weights.weights_below_half)
    if !bit.converged || !bit_monotonicity.passed
        return merge(bit_trace, (;
            numerical_status=:failed,
            numerical_reason=JC._bit_failure_reason(bit, bit_monotonicity)))
    end

    channel_weights = JR.weights(problem, state, config.robust)
    before_C = after_b
    channel = channel_update!(problem, state, channel_weights.w; config,
        kkt_tolerance=channel_kkt_tolerance)
    after_C_evaluation = objective(problem, state, plan; config)
    after_C = after_C_evaluation.loss
    channel_monotonicity = JC._block_nonincrease(before_C, after_C)
    channel_trace = (; channel_ran=true, before_C, after_C,
        before_C_terms=after_b_evaluation.terms,
        after_C_terms=after_C_evaluation.terms,
        channel_monotonicity_tolerance=channel_monotonicity.tolerance,
        channel_monotonicity_passed=channel_monotonicity.passed,
        channel_objective_change=channel_monotonicity.change,
        channel_weight_mean=channel_weights.weight_mean,
        channel_weight_min=channel_weights.weight_min,
        channel_weights_below_half=channel_weights.weights_below_half,
        channel...)
    if !channel.stationarity_passed || !channel_monotonicity.passed
        return merge(bit_trace, channel_trace, (;
            stopped_after=:channel_block,
            numerical_status=:failed,
            numerical_reason=JC._channel_failure_reason(channel, channel_monotonicity)))
    end

    consensus = JC.consensus_update!(problem, state, plan; config=config.robust.jc)
    state.steps += 1
    after_update_evaluation = objective(problem, state, plan; config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed, numerical_reason=:complete_update_passed),
        consensus)
end

"""ROBUST-001's bounded joint solve with the temporal update."""
function solve(problem, initial_C, initial_b; plan::JC.Plan=JC.prepare(problem),
               config::TemporalConfig, iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               bit_kkt_tolerance::Real=1e-8, bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
               accept_word::Function=word -> false, early_stop_on_accepted::Bool=true)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    _validate_prior(problem, config.prior)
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
    for iteration in 1:Int(iterations)
        update = step!(problem, state, plan; config, bit_kkt_tolerance, bit_max_sweeps,
            channel_kkt_tolerance)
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
            accepted = Bool(accept_word(word))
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
    trace = (; algorithm=:cyclic_exact_b_sparse_exact_C_parity_admm_pseudo_huber_temporal_prior,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true, parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=active_prior(config.prior) ?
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
        bit_kkt_tolerance=Float64(bit_kkt_tolerance),
        bit_max_sweeps=Int(bit_max_sweeps),
        channel_kkt_tolerance=Float64(channel_kkt_tolerance),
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
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status, numerical_reason,
       numerical_failure_update, termination_reason, trace, hard_word_history)
end

# --------------------------------------------------------------- profiling

"""
Independent conditional channel fit of a hard word under J_T: ROBUST-001's
half-quadratic alternation with the coupled channel block, to a relative
coupled-normal-equation residual of at most `tolerance`.  J_T is strictly
convex in C (J_R's channel Hessian plus the positive semidefinite T), so the
fixed point is its unique minimizer and the start does not change it.  With
every precision zero the profile is ROBUST-001's, bitwise.
"""
function profile(problem, plan::JC.Plan, word, config::TemporalConfig;
                 start_C=problem.C0, tolerance::Real=1e-10, max_iterations::Integer=1000,
                 nonincrease_relative_tolerance::Real=1e-10)
    _validate_prior(problem, config.prior)
    length(word) == problem.nbits || error("profiled word length differs")
    all(word[problem.fixed] .== problem.fixed_bits[problem.fixed]) ||
        error("profiled word violates fixed coordinates")
    JC.syndrome_weight(plan, word) == 0 || error("profiled word violates parity checks")
    state = JC.initialize(problem, start_C, Float64.(word); plan)
    inactive = .!JR.active_coefficient_mask(problem)
    state.C[inactive] .= problem.C0[inactive]
    all(iszero, state.parity.dual) || error("profile dual did not start at zero")
    all(state.parity.z[edge] == state.b[plan.parity.variables[edge]]
        for edge in eachindex(plan.parity.variables)) ||
        error("profile replicas do not equal the parity-valid hard word")
    before = objective(problem, state, plan; config)
    history = Float64[before.loss]
    current = JR.weights(problem, state, config.robust)
    iterations = 0
    converged = false
    kkt = (; maximum_relative_kkt=NaN, maximum_absolute_kkt=NaN)
    last_update = nothing
    while iterations < Int(max_iterations)
        last_update = channel_update!(problem, state, current.w; config, kkt_tolerance=tolerance)
        iterations += 1
        current = JR.weights(problem, state, config.robust)
        push!(history, objective(problem, state, plan; config).loss)
        kkt = channel_kkt(problem, state, current.w; config)
        if kkt.maximum_relative_kkt <= tolerance
            converged = true
            break
        end
    end
    after = objective(problem, state, plan; config)
    repeated = objective(problem, state, plan; config)
    finite = all(isfinite, state.C) && all(isfinite, history) && isfinite(after.loss) &&
        isfinite(kkt.maximum_relative_kkt) && all(isfinite, current.w)
    reproduction_error = abs(repeated.loss - after.loss)
    zero_scale = max(1.0, abs(after.loss))
    zero_terms = maximum(abs, (after.terms.expected_variance, after.terms.binary,
        after.terms.consensus))
    monotone = all(history[i + 1] <= history[i] + nonincrease_relative_tolerance *
                   max(1.0, abs(history[i])) for i in 1:length(history)-1)
    (; state, before, after, repeated, history, iterations, converged,
       maximum_relative_kkt=kkt.maximum_relative_kkt,
       maximum_absolute_kkt=kkt.maximum_absolute_kkt,
       last_solve_relative_kkt=last_update === nothing ? NaN : last_update.maximum_relative_kkt,
       finite, reproduction_error,
       reevaluation_passed=reproduction_error <= 8eps(Float64) * zero_scale,
       zero_terms, zero_terms_passed=zero_terms <= 1e-10 * zero_scale,
       nonincrease_passed=finite && monotone,
       stationarity_passed=converged && kkt.maximum_relative_kkt <= tolerance,
       weight_mean=current.weight_mean, weight_min=current.weight_min,
       weights_below_half=current.weights_below_half,
       robust_fit=after.terms.robust_fit, quadratic_fit=after.terms.quadratic_fit,
       anchor=after.terms.anchor, smoothness=after.terms.smoothness,
       temporal=after.terms.temporal,
       coupled=last_update !== nothing && get(last_update, :coupled, false))
end

# ------------------------------------------------------------ diagnostics

"""How far a fitted channel moved from C0, in total and per symbol, over the active coefficients."""
function channel_movement(problem, C)
    mask = JR.active_coefficient_mask(problem)
    S = length(problem.locals)
    per_symbol = Float64[]
    reference = Float64[]
    for s in 1:S
        moved = 0.0
        base = 0.0
        @inbounds for carrier in axes(C, 2), slot in axes(C, 1)
            mask[slot, carrier, s] || continue
            moved += abs2(C[slot, carrier, s] - problem.C0[slot, carrier, s])
            base += abs2(problem.C0[slot, carrier, s])
        end
        push!(per_symbol, sqrt(moved))
        push!(reference, sqrt(base))
    end
    (; total=sqrt(sum(abs2, per_symbol)), per_symbol, C0_norm_per_symbol=reference)
end

end # module
