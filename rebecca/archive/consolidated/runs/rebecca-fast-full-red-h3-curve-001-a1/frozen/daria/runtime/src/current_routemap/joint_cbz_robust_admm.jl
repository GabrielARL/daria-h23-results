module JointCBZRobustADMM

# R3-PARITY-ADMM-ROBUST-001: the RED-001 joint C,b,z core with its quadratic
# data fit replaced by a pseudo-Huber fit of each observation's standardized
# expected residual energy.  The fit is handled in half-quadratic form: one
# eliminated weight per observation, w_k = 1/sqrt(1+E_k/delta^2), so that the
# channel block stays a weighted least-squares solve and the bit block stays an
# exact cyclic coordinate minimization.  Every other term (anchor, smoothness,
# vertex penalty, consensus), the parity layer, the initialization and the
# stopping rule are RED-001's.  With `delta = Inf` every weight is exactly one
# and every operation is the same arithmetic, in the same order, as RED-001.
#
# Objective (minimized jointly over C, b, the replicas z and the weights w):
#   J(C,b) = sum_k 2 phi_delta(sqrt(E_k)) + anchor + smoothness + beta sum b(1-b)
#   2 phi_delta(r) = 2 delta^2 (sqrt(1 + r^2/delta^2) - 1) = min_w [ w r^2 + delta^2 (1-w)^2 / w ]
#   E_k = (1/sigma_s^2) ( |pred_k - y_k|^2 + w_ev sum_slot |C_slot|^2 var(symbol) )
# The minimizing weight is w* = 1/sqrt(1 + E/delta^2); the bracket is the
# half-quadratic surrogate Q(C,b,w).  At the weights w of its starting point,
# the C block minimizes Q exactly (a positive definite weighted least-squares
# solve) and the b block does not increase Q (every step is RED-001's exact
# minimizer of the one-dimensional restriction of Q over [0,1]; the block stops
# at the projected-KKT tolerance, a coordinatewise stationary point, not
# min_b Q).  Hence J never increases: J(new) <= Q_w(new) <= Q_w(old) = J(old).

using LinearAlgebra
using SparseArrays

include(joinpath(@__DIR__, "joint_cbz_coordinate_admm.jl"))

const JC = JointCBZCoordinateADMM
const Parity = JC.Parity
const Core = JC.Core

export RobustConfig, observation_energies!, weights, objective, surrogate,
       bit_workspace, bit_block!, channel_update!, channel_kkt, step!, solve,
       profile, even_polytope_violation, huber_weight, huber_fit, huber_dual

"""RED-001's frozen coefficients plus the pseudo-Huber scale on sqrt(E)."""
struct RobustConfig
    jc::JC.Config
    delta::Float64
    function RobustConfig(jc::JC.Config, delta::Real)
        JC._validate(jc)
        delta > 0 && !isnan(delta) || throw(ArgumentError(
            "the pseudo-Huber scale must be positive (Inf gives RED-001's fit)"))
        new(jc, Float64(delta))
    end
end
RobustConfig(; delta::Real=Inf, kwargs...) = RobustConfig(JC.Config(; kwargs...), delta)

# ---------------------------------------------------------------- the fit

@inline huber_weight(E::Real, delta::Real) =
    isinf(delta) ? 1.0 : 1.0 / sqrt(1.0 + Float64(E) / (Float64(delta)^2))
# 2 phi_delta(sqrt(E)) in the cancellation-free form 2E/(1+sqrt(1+E/delta^2)).
@inline huber_fit(E::Real, delta::Real) =
    isinf(delta) ? Float64(E) : 2.0 * Float64(E) / (1.0 + sqrt(1.0 + Float64(E) / (Float64(delta)^2)))
# 2 psi(w) = delta^2 (1-w)^2 / w, the conjugate part of the half-quadratic form.
@inline huber_dual(w::Real, delta::Real) =
    isinf(delta) ? 0.0 : Float64(delta)^2 * (1.0 - Float64(w))^2 / Float64(w)

rows_count(problem) = size(problem.y, 1) * size(problem.y, 2)

"""Mask of the channel coefficients the objective uses (active carrier and present response slot)."""
function active_coefficient_mask(problem)
    mask = falses(size(problem.C0))
    for (symbol, local_problem) in enumerate(problem.locals), carrier in local_problem.active,
            response_slot in axes(problem.C0, 1)
        local_problem.neighbor_idx[response_slot, carrier] == 0 && continue
        mask[response_slot, carrier, symbol] = true
    end
    mask
end

"""Rows (observations) that carry a received sample: (symbol-1)*N + carrier."""
function active_rows(problem)
    N = size(problem.y, 1)
    mask = falses(rows_count(problem))
    for (symbol, local_problem) in enumerate(problem.locals), carrier in local_problem.active
        mask[JC._row_index(N, symbol, carrier)] = true
    end
    mask
end

"""
Standardized expected residual energy of every observation, in RED-001's
scaling: E_k = scale_s (|pred_k - y_k|^2 + w_ev sum |C|^2 var(symbol)).
Inactive rows are zero.
"""
function observation_energies!(E::Vector{Float64}, problem, C, x, expected_variance_weight::Real)
    length(E) == rows_count(problem) || throw(DimensionMismatch(
        "energy vector differs from the observation count"))
    size(C) == size(problem.C0) || throw(DimensionMismatch("channel shape differs"))
    fill!(E, 0.0)
    N = size(problem.y, 1)
    w_ev = Float64(expected_variance_weight)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols(local_problem, x)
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
                (abs2(prediction - problem.y[carrier, symbol]) + variance_term)
        end
    end
    E
end

"""The eliminated weights w_k = 1/sqrt(1+E_k/delta^2) at the current state, with their statistics."""
function weights(problem, state::JC.State, config::RobustConfig)
    E = observation_energies!(zeros(rows_count(problem)), problem, state.C, state.x,
        config.jc.expected_variance_weight)
    w = ones(length(E))
    active = active_rows(problem)
    total = 0.0
    minimum_weight = 1.0
    below_half = 0
    count_active = 0
    @inbounds for row in eachindex(E)
        active[row] || continue
        w[row] = huber_weight(E[row], config.delta)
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

"""
The registered objective: RED-001's terms with the quadratic fit replaced by
the pseudo-Huber fit.  With `delta = Inf` the loss is RED-001's, bitwise.
"""
function objective(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
                   config::RobustConfig, augmented::Bool=true)
    base = JC.objective(problem, state, plan; config=config.jc, augmented)
    terms = base.terms
    quadratic_fit = terms.physical + terms.expected_variance
    stats = weights(problem, state, config)
    robust_fit = quadratic_fit
    if !isinf(config.delta)
        robust_fit = 0.0
        @inbounds for row in eachindex(stats.E)
            stats.active[row] || continue
            robust_fit += huber_fit(stats.E[row], config.delta)
        end
    end
    loss = robust_fit + terms.anchor + terms.smoothness + terms.binary + terms.consensus
    (; loss, terms=merge(terms, (; robust_fit, quadratic_fit, delta=config.delta,
        weight_mean=stats.weight_mean, weight_min=stats.weight_min,
        weights_below_half=stats.weights_below_half)))
end

"""The half-quadratic surrogate Q(C,b,w) at fixed weights `w` (test and audit use)."""
function surrogate(problem, state::JC.State, plan::JC.Plan, w::AbstractVector{<:Real};
                   config::RobustConfig, augmented::Bool=true)
    base = JC.objective(problem, state, plan; config=config.jc, augmented)
    stats = weights(problem, state, config)
    fit = 0.0
    @inbounds for row in eachindex(stats.E)
        stats.active[row] || continue
        fit += w[row] * stats.E[row] + huber_dual(w[row], config.delta)
    end
    fit + base.terms.anchor + base.terms.smoothness + base.terms.binary + base.terms.consensus
end

# ---------------------------------------------------------------- the b block

"""RED-001's sparse bit quadratic with each observation's row weight multiplied by w_k."""
function bit_workspace(problem, state::JC.State, w::AbstractVector{<:Real};
                       config::RobustConfig)
    N = size(problem.y, 1)
    symbol_count = size(problem.y, 2)
    length(w) == N * symbol_count || throw(DimensionMismatch("weights differ from the observations"))
    residual = zeros(ComplexF64, N * symbol_count)
    row_weight = zeros(Float64, N * symbol_count)
    row_bits = [Int[] for _ in eachindex(residual)]
    row_coefficients = [ComplexF64[] for _ in eachindex(residual)]
    variance_concavity = zeros(Float64, problem.nbits)
    root_two = sqrt(2.0)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols(local_problem, state.x)
        scale = 1.0 / problem.variances[symbol]
        @inbounds for carrier in local_problem.active
            row = JC._row_index(N, symbol, carrier)
            weight = scale * w[row]
            prediction = zero(ComplexF64)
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
                    push!(row_bits[row], i_bit)
                    push!(row_coefficients[row], response / root_two)
                    variance_concavity[i_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(row_bits[row], j_bit)
                    push!(row_coefficients[row], im * response / root_two)
                    variance_concavity[j_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
            end
            residual[row] = prediction - problem.y[carrier, symbol]
            row_weight[row] = weight
        end
    end

    matrix_rows = Int[]
    matrix_columns = Int[]
    matrix_values = Float64[]
    gradient_x = zeros(Float64, problem.nbits)
    for row in eachindex(row_bits)
        bits = row_bits[row]
        coefficients = row_coefficients[row]
        JC._combine_bits!(bits, coefficients)
        weight = row_weight[row]
        @inbounds for left_position in eachindex(bits)
            left_bit = bits[left_position]
            left_coefficient = coefficients[left_position]
            gradient_x[left_bit] += 2.0 * weight *
                real(conj(left_coefficient) * residual[row])
            for right_position in eachindex(bits)
                push!(matrix_rows, left_bit)
                push!(matrix_columns, bits[right_position])
                push!(matrix_values, 2.0 * weight * real(
                    conj(left_coefficient) * coefficients[right_position]))
            end
        end
    end
    @inbounds for bit in eachindex(variance_concavity)
        problem.fixed[bit] && continue
        push!(matrix_rows, bit)
        push!(matrix_columns, bit)
        push!(matrix_values, -0.5 * variance_concavity[bit])
        gradient_x[bit] -=
            0.5 * variance_concavity[bit] * state.x[bit]
    end
    K = sparse(matrix_rows, matrix_columns, matrix_values,
        problem.nbits, problem.nbits)
    dropzeros!(K)
    Kx = K * state.x
    q = gradient_x - Kx
    JC.BitWorkspace(K, q, Kx, variance_concavity)
end

"""
RED-001's bit block on the half-quadratic surrogate at the weights `w` of the
block's starting point: exact cyclic coordinate minimizers to the projected KKT
tolerance.  `before` and `after` are the registered (robust) objective J.  The
predicted history and `predicted_actual_discrepancy` are of the surrogate Q_w,
whose exact quadratic model the sweeps follow; with `delta = Inf`, Q_w = J and
both are computed exactly as RED-001 computes them.  `majorization_gap` is
Q_w(new) - J(new) >= 0, the slack of the half-quadratic bound.
"""
function bit_block!(problem, state::JC.State, plan::JC.Plan, w::AbstractVector{<:Real};
                    config::RobustConfig, tolerance::Real=1e-8, max_sweeps::Integer=50)
    isfinite(tolerance) && tolerance >= 0 || throw(ArgumentError(
        "bit KKT tolerance must be finite and nonnegative"))
    max_sweeps >= 0 || throw(ArgumentError("bit sweep budget must be nonnegative"))
    workspace = bit_workspace(problem, state, w; config)
    before = objective(problem, state, plan; config).loss
    model_before = isinf(config.delta) ? before : surrogate(problem, state, plan, w; config)
    predicted_history = Float64[model_before]
    initial_kkt = JC.projected_coordinate_kkt(workspace, problem, state, plan; config=config.jc)
    current_kkt = initial_kkt
    sweeps_run = 0
    total_changed_coordinates = 0
    maximum_predicted_increase = 0.0
    converged = current_kkt.maximum_projected_residual <= tolerance
    while !converged && sweeps_run < Int(max_sweeps)
        sweep = JC.bit_sweep!(problem, state, plan; config=config.jc, workspace)
        sweeps_run += 1
        total_changed_coordinates += sweep.changed_coordinates
        maximum_predicted_increase = max(maximum_predicted_increase,
            sweep.maximum_predicted_increase)
        push!(predicted_history, last(predicted_history) + sweep.predicted_objective_change)
        current_kkt = JC.projected_coordinate_kkt(workspace, problem, state, plan; config=config.jc)
        converged = current_kkt.maximum_projected_residual <= tolerance
    end
    after = objective(problem, state, plan; config).loss
    model_after = isinf(config.delta) ? after : surrogate(problem, state, plan, w; config)
    (; workspace, before, after, sweeps_run,
       sweeps_requested=Int(max_sweeps), tolerance=Float64(tolerance),
       converged, initial_kkt, final_kkt=current_kkt,
       total_changed_coordinates, maximum_predicted_increase,
       predicted_objective_history=predicted_history,
       predicted_actual_discrepancy=last(predicted_history) - model_after,
       majorization_gap=model_after - after)
end

# ---------------------------------------------------------------- the C block

"""
Assemble one OFDM symbol's weighted normal equations: RED-001's assembly with
the received-signal rows and the symbol-uncertainty diagonal multiplied by w_k;
anchor and smoothness unchanged.  The push order is RED-001's, so with unit
weights the sparse matrix and right-hand side are bitwise RED-001's.
"""
function assemble_channel_system(problem, state::JC.State, w::AbstractVector{<:Real},
                                 symbol::Int, local_problem; config::RobustConfig)
    response_count = size(state.C, 1)
    N = size(state.C, 2)
    symbols = Core._joint_cz_symbols(local_problem, state.x)
    scale = 1.0 / problem.variances[symbol]
    id = zeros(Int, response_count, N)
    global_indices = Int[]
    for carrier in local_problem.active
        @inbounds for response_slot in axes(state.C, 1)
            local_problem.neighbor_idx[response_slot, carrier] == 0 && continue
            id[response_slot, carrier] = length(global_indices) + 1
            push!(global_indices, LinearIndices(state.C)[response_slot, carrier, symbol])
        end
    end
    variable_count = length(global_indices)
    rows = Int[]
    columns = Int[]
    values = ComplexF64[]
    rhs = zeros(ComplexF64, variable_count)
    variable_count == 0 && return (; normal=spzeros(ComplexF64, 0, 0), rhs, global_indices, variable_count)

    for carrier in local_problem.active
        weight = scale * w[JC._row_index(N, symbol, carrier)]
        local_ids = Int[]
        local_symbols = ComplexF64[]
        @inbounds for response_slot in axes(state.C, 1)
            neighbor = local_problem.neighbor_idx[response_slot, carrier]
            neighbor == 0 && continue
            push!(local_ids, id[response_slot, carrier])
            push!(local_symbols, symbols[neighbor])
        end
        for a_index in eachindex(local_ids)
            left_id = local_ids[a_index]
            left_symbol = local_symbols[a_index]
            rhs[left_id] += weight * conj(left_symbol) * problem.y[carrier, symbol]
            for b_index in eachindex(local_ids)
                JC._add_entry!(rows, columns, values, left_id, local_ids[b_index],
                    weight * conj(left_symbol) * local_symbols[b_index])
            end
        end
        @inbounds for response_slot in axes(state.C, 1)
            neighbor = local_problem.neighbor_idx[response_slot, carrier]
            neighbor == 0 && continue
            tone = local_problem.symbol_slots[neighbor]
            tone == 0 && continue
            variance = Core._joint_cz_expected_qpsk_variance(symbols[neighbor])
            JC._add_entry!(rows, columns, values,
                id[response_slot, carrier], id[response_slot, carrier],
                weight * config.jc.expected_variance_weight * variance)
        end
    end

    for (local_id, global_index) in enumerate(global_indices)
        anchor_weight = scale * config.jc.channel_anchor_weight
        JC._add_entry!(rows, columns, values, local_id, local_id, anchor_weight)
        rhs[local_id] += anchor_weight * problem.C0[global_index]
    end

    smooth_weight = scale * config.jc.channel_smoothness_weight
    if smooth_weight > 0
        @inbounds for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for response_slot in axes(state.C, 1)
                left_id = id[response_slot, left]
                right_id = id[response_slot, right]
                left_id > 0 && right_id > 0 || continue
                JC._add_entry!(rows, columns, values, left_id, left_id, smooth_weight)
                JC._add_entry!(rows, columns, values, right_id, right_id, smooth_weight)
                JC._add_entry!(rows, columns, values, left_id, right_id, -smooth_weight)
                JC._add_entry!(rows, columns, values, right_id, left_id, -smooth_weight)
                delta0 = problem.C0[global_indices[right_id]] - problem.C0[global_indices[left_id]]
                rhs[left_id] -= smooth_weight * delta0
                rhs[right_id] += smooth_weight * delta0
            end
        end
    end
    normal = sparse(rows, columns, values, variable_count, variable_count)
    (; normal, rhs, global_indices, variable_count)
end

"""Exact weighted least-squares channel block (RED-001's solve with the weights `w`)."""
function channel_update!(problem, state::JC.State, w::AbstractVector{<:Real};
                         config::RobustConfig, kkt_tolerance::Real=1e-10)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    length(w) == rows_count(problem) || throw(DimensionMismatch("weights differ from the observations"))
    maximum_relative_kkt = 0.0
    maximum_absolute_kkt = 0.0
    solved_variables = 0
    symbol_kkt = NamedTuple[]
    for (symbol, local_problem) in enumerate(problem.locals)
        system = assemble_channel_system(problem, state, w, symbol, local_problem; config)
        system.variable_count == 0 && continue
        hermitian_normal = Hermitian(system.normal)
        factor = cholesky(hermitian_normal; check=true)
        solution = factor \ system.rhs
        residual = hermitian_normal * solution - system.rhs
        absolute_kkt = norm(residual)
        rhs_norm = norm(system.rhs)
        relative_kkt = absolute_kkt / max(1.0, rhs_norm)
        isfinite(relative_kkt) || error("nonfinite channel normal-equation residual")
        maximum_relative_kkt = max(maximum_relative_kkt, relative_kkt)
        maximum_absolute_kkt = max(maximum_absolute_kkt, absolute_kkt)
        solved_variables += system.variable_count
        push!(symbol_kkt, (; symbol, variables=system.variable_count,
            absolute_residual=absolute_kkt, relative_residual=relative_kkt, rhs_norm))
        @inbounds for (local_id, global_index) in enumerate(system.global_indices)
            state.C[global_index] = solution[local_id]
        end
    end
    (; solved_variables, maximum_absolute_kkt, maximum_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt, solver=:sparse_cholesky_weighted_normal_equations,
       conditional_exact=true)
end

"""
Normal-equation residual of the current C at the weights `w`, without solving.
With w = w*(C) this is the gradient of the robust objective with respect to C,
so a small relative value certifies stationarity of the robust fit itself.
"""
function channel_kkt(problem, state::JC.State, w::AbstractVector{<:Real}; config::RobustConfig)
    maximum_relative_kkt = 0.0
    maximum_absolute_kkt = 0.0
    for (symbol, local_problem) in enumerate(problem.locals)
        system = assemble_channel_system(problem, state, w, symbol, local_problem; config)
        system.variable_count == 0 && continue
        current = [state.C[index] for index in system.global_indices]
        residual = Hermitian(system.normal) * current - system.rhs
        absolute_kkt = norm(residual)
        relative_kkt = absolute_kkt / max(1.0, norm(system.rhs))
        isfinite(relative_kkt) || error("nonfinite channel normal-equation residual")
        maximum_relative_kkt = max(maximum_relative_kkt, relative_kkt)
        maximum_absolute_kkt = max(maximum_absolute_kkt, absolute_kkt)
    end
    (; maximum_relative_kkt, maximum_absolute_kkt)
end

# ---------------------------------------------------------------- one update

"""
RED-001's update with the weights recomputed at the start of the b block and
again at the start of the C block: w -> b -> w -> C -> z,u.  The non-increase
checks compare the registered robust objective.
"""
function step!(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
               config::RobustConfig, bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50, channel_kkt_tolerance::Real=1e-10)
    attempt = state.steps + 1
    bit_weights = weights(problem, state, config)
    before_b_evaluation = objective(problem, state, plan; config)
    before_b = before_b_evaluation.loss
    bit = bit_block!(problem, state, plan, bit_weights.w; config,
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

    channel_weights = weights(problem, state, config)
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

    consensus = JC.consensus_update!(problem, state, plan; config=config.jc)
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

"""RED-001's bounded joint solve with the robust update and a hard-word history."""
function solve(problem, initial_C, initial_b; plan::JC.Plan=JC.prepare(problem),
               config::RobustConfig, iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               bit_kkt_tolerance::Real=1e-8, bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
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
    trace = (; algorithm=:cyclic_exact_b_sparse_exact_C_parity_admm_pseudo_huber_half_quadratic,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true, parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=:sparse_cholesky_weighted_normal_equations,
        conditional_channel_minimization=true,
        data_fit=:pseudo_huber_of_expected_residual_energy,
        half_quadratic_weights=:one_per_observation_recomputed_before_each_block,
        delta=config.delta,
        expected_variance_weight=config.jc.expected_variance_weight,
        channel_anchor_weight=config.jc.channel_anchor_weight,
        channel_smoothness_weight=config.jc.channel_smoothness_weight,
        beta=config.jc.beta, rho=config.jc.rho,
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

# ---------------------------------------------------------------- profiling

"""
Independent conditional channel fit of a hard word under the robust objective:
alternate the exact weighted least-squares C block and the weight update
(half-quadratic / iteratively reweighted least squares) until the normal
equation residual at the current weights, which is the gradient of the robust
objective in C, is at most `tolerance` relative.  The objective is strictly
convex in C, so the fixed point is its unique minimizer and the start does not
change it.  With `delta = Inf` one solve from any start reproduces RED-001's
profile bitwise.
"""
function profile(problem, plan::JC.Plan, word, config::RobustConfig;
                 start_C=problem.C0, tolerance::Real=1e-10, max_iterations::Integer=1000,
                 nonincrease_relative_tolerance::Real=1e-10)
    length(word) == problem.nbits || error("profiled word length differs")
    all(word[problem.fixed] .== problem.fixed_bits[problem.fixed]) ||
        error("profiled word violates fixed coordinates")
    JC.syndrome_weight(plan, word) == 0 || error("profiled word violates parity checks")
    state = JC.initialize(problem, start_C, Float64.(word); plan)
    # The solve acts only on the active coefficients; the others stay C0's so that
    # the profiled channel does not depend on the start.
    inactive = .!active_coefficient_mask(problem)
    state.C[inactive] .= problem.C0[inactive]
    all(iszero, state.parity.dual) || error("profile dual did not start at zero")
    all(state.parity.z[edge] == state.b[plan.parity.variables[edge]]
        for edge in eachindex(plan.parity.variables)) ||
        error("profile replicas do not equal the parity-valid hard word")
    before = objective(problem, state, plan; config)
    history = Float64[before.loss]
    current = weights(problem, state, config)
    iterations = 0
    converged = false
    kkt = (; maximum_relative_kkt=NaN, maximum_absolute_kkt=NaN)
    last_update = nothing
    while iterations < Int(max_iterations)
        last_update = channel_update!(problem, state, current.w; config, kkt_tolerance=tolerance)
        iterations += 1
        current = weights(problem, state, config)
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
       anchor=after.terms.anchor, smoothness=after.terms.smoothness)
end

# ---------------------------------------------------------------- audit helper

"""Largest violation of membership in the even-parity polytope (box and the most violated odd-set inequality)."""
function even_polytope_violation(values::AbstractVector{<:Real})
    box = maximum(v -> max(-v, v - 1.0, 0.0), values)
    degree = length(values)
    degree == 1 && return max(box, abs(values[1]))
    inside = values .> 0.5
    if iseven(count(inside))
        nearest = argmin(abs.(values .- 0.5))
        inside[nearest] = !inside[nearest]
    end
    lhs = sum(inside[i] ? values[i] : -values[i] for i in 1:degree)
    max(box, lhs - (count(inside) - 1))
end

end # module
