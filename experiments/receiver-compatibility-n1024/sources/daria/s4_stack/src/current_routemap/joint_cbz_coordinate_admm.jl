module JointCBZCoordinateADMM

using LinearAlgebra
using SparseArrays
import JadeJcade

# Reuse the preserved fbdf979 flat Tanner graph, persistent scaled-dual state,
# and exact check-local parity-polytope projection.  This file changes the
# C/b update operator; it is not a renamed copy of that retained experiment.
include(joinpath(@__DIR__, "..", "jade_red12", "joint_parity_admm.jl"))

const Core = JadeJcade.ReceiverCore
const Parity = JointParityADMM
const DEFAULT_MAX_UPDATES = 200

export Config, Plan, State, prepare, initialize, objective, bit_workspace,
       coordinate_model, projected_coordinate_kkt, bit_sweep!, bit_block!,
       channel_update!, consensus_update!, step!, solve, hard_word,
       syndrome_weight

"""Frozen coefficients for the user-authorized full joint C,b,z anchor."""
Base.@kwdef struct Config
    expected_variance_weight::Float64 = 1.0
    channel_anchor_weight::Float64 = 4.0
    channel_smoothness_weight::Float64 = 0.2
    beta::Float64 = 0.8
    rho::Float64 = 3.0
end

function _validate(config::Config)
    isfinite(config.expected_variance_weight) &&
        config.expected_variance_weight >= 0 || throw(ArgumentError(
        "expected-variance weight must be finite and nonnegative"))
    isfinite(config.channel_anchor_weight) &&
        config.channel_anchor_weight > 0 || throw(ArgumentError(
        "channel-anchor weight must be finite and positive"))
    isfinite(config.channel_smoothness_weight) &&
        config.channel_smoothness_weight >= 0 || throw(ArgumentError(
        "channel-smoothness weight must be finite and nonnegative"))
    isfinite(config.beta) && config.beta >= 0 || throw(ArgumentError(
        "binary vertex weight must be finite and nonnegative"))
    isfinite(config.rho) && config.rho > 0 || throw(ArgumentError(
        "consensus penalty must be finite and positive"))
    config
end

"""Flat parity plan plus the edge indices incident on each shared bit."""
struct Plan
    parity::Parity.ParityPlan
    variable_edges::Vector{Vector{Int}}
end

function prepare(checks, nbits::Integer)
    parity = Parity.prepare(checks, nbits)
    variable_edges = [Int[] for _ in 1:parity.nbits]
    @inbounds for edge in eachindex(parity.variables)
        push!(variable_edges[parity.variables[edge]], edge)
    end
    Plan(parity, variable_edges)
end

prepare(problem) = prepare(problem.code.check_vars, problem.nbits)

"""Mutable state. The check replicas and scaled duals persist in `parity`."""
mutable struct State
    C::Array{ComplexF64,3}
    b::Vector{Float64}
    x::Vector{Float64}
    parity::Parity.ParityState
    steps::Int
end

function _set_fixed!(b, x, problem)
    @inbounds for bit in eachindex(b)
        if problem.fixed[bit]
            b[bit] = Float64(problem.fixed_bits[bit])
        end
        x[bit] = 1.0 - 2.0b[bit]
    end
    nothing
end

function initialize(problem, initial_C, initial_b;
                    plan::Plan=prepare(problem))
    size(initial_C) == size(problem.C0) || throw(DimensionMismatch(
        "initial channel shape differs from the joint-CZ problem"))
    length(initial_b) == problem.nbits || throw(DimensionMismatch(
        "initial bit state differs from the joint-CZ problem"))
    all(isfinite, initial_C) && all(isfinite, initial_b) ||
        throw(ArgumentError("finite initial channel and bit state required"))
    all(value -> 0 <= value <= 1, initial_b) || throw(ArgumentError(
        "initial bit probabilities must lie in [0,1]"))
    plan.parity.nbits == problem.nbits || throw(DimensionMismatch(
        "parity plan differs from the joint-CZ problem"))
    C = ComplexF64.(initial_C)
    b = Float64.(initial_b)
    x = similar(b)
    _set_fixed!(b, x, problem)
    parity = Parity.initialize(plan.parity, x,
        problem.fixed, problem.fixed_bits)
    State(C, b, x, parity, 0)
end

@inline function _row_index(N::Int, symbol::Int, carrier::Int)
    (symbol - 1) * N + carrier
end

"""
Evaluate the registered objective and, optionally, its frozen-scaled-dual
augmented term.  The CRC is intentionally absent: it is an acceptance test,
not a numerical term.
"""
function objective(problem, state::State, plan::Plan=prepare(problem);
                   config::Config=Config(), augmented::Bool=true)
    _validate(config)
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
        symbols = Core._joint_cz_symbols(local_problem, state.x)
        # Keep the physical likelihood unnormalized so beta*sum(b*(1-b))
        # has the same per-bit scale as the registered AWGN objective.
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
                    local_problem.neighbor_idx[right_offset + response_slot] > 0 ||
                    continue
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
    (; loss=physical + expected_variance + anchor + smoothness + binary +
        consensus, terms)
end

"""Sparse frozen-channel bit quadratic and its incrementally maintained Kx."""
mutable struct BitWorkspace
    K::SparseMatrixCSC{Float64,Int}
    q::Vector{Float64}
    Kx::Vector{Float64}
    variance_concavity::Vector{Float64}
end

function _combine_bits!(bits::Vector{Int}, coefficients::Vector{ComplexF64})
    length(bits) == length(coefficients) ||
        throw(DimensionMismatch("row bit and coefficient counts differ"))
    length(bits) <= 1 && return nothing
    order = sortperm(bits)
    sorted_bits = bits[order]
    sorted_coefficients = coefficients[order]
    empty!(bits)
    empty!(coefficients)
    for index in eachindex(sorted_bits)
        bit = sorted_bits[index]
        coefficient = sorted_coefficients[index]
        if !isempty(bits) && last(bits) == bit
            coefficients[end] += coefficient
        else
            push!(bits, bit)
            push!(coefficients, coefficient)
        end
    end
    nothing
end

function bit_workspace(problem, state::State;
                       config::Config=Config())
    _validate(config)
    N = size(problem.y, 1)
    symbol_count = size(problem.y, 2)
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
            row = _row_index(N, symbol, carrier)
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
                    variance_concavity[i_bit] += 2.0 * scale *
                        config.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(row_bits[row], j_bit)
                    push!(row_coefficients[row], im * response / root_two)
                    variance_concavity[j_bit] += 2.0 * scale *
                        config.expected_variance_weight * abs2(response)
                end
            end
            residual[row] = prediction - problem.y[carrier, symbol]
            row_weight[row] = scale
        end
    end

    matrix_rows = Int[]
    matrix_columns = Int[]
    matrix_values = Float64[]
    gradient_x = zeros(Float64, problem.nbits)
    for row in eachindex(row_bits)
        bits = row_bits[row]
        coefficients = row_coefficients[row]
        _combine_bits!(bits, coefficients)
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
    # beta is kept outside this signal quadratic.  For the expected-residual
    # term, variance contributes -variance_concavity/2 to the x-Hessian.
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
    BitWorkspace(K, q, Kx, variance_concavity)
end

"""Exact scalar quadratic model at the current cyclic-sweep coordinate."""
function coordinate_model(workspace::BitWorkspace, problem, state::State,
                          plan::Plan, bit::Integer;
                          config::Config=Config())
    _validate(config)
    index = Int(bit)
    1 <= index <= problem.nbits || throw(BoundsError(state.b, index))
    b = state.b[index]
    signal_gradient = -2.0 * (workspace.q[index] + workspace.Kx[index])
    signal_curvature = 4.0 * workspace.K[index, index]
    consensus_gradient = 0.0
    @inbounds for edge in plan.variable_edges[index]
        consensus_gradient += config.rho *
            (b - state.parity.z[edge] + state.parity.dual[edge])
    end
    gradient = signal_gradient + config.beta * (1.0 - 2.0b) +
        consensus_gradient
    curvature = signal_curvature - 2.0config.beta +
        config.rho * length(plan.variable_edges[index])
    (; gradient, curvature, signal_gradient, signal_curvature,
       expected_variance_concavity=workspace.variance_concavity[index],
       binary_concavity=config.beta, consensus_gradient)
end

"""
Projected-coordinate KKT residual for the frozen C,z,u bit subproblem.

The projected residual is `b - clamp(b-gradient,0,1)`.  It is zero exactly
when the box-constrained first-order condition holds.  The raw KKT violation
retains gradient units and is reported as a second audit diagnostic.
"""
function projected_coordinate_kkt(workspace::BitWorkspace, problem,
                                  state::State, plan::Plan=prepare(problem);
                                  config::Config=Config())
    _validate(config)
    projected_squared = 0.0
    maximum_projected = 0.0
    maximum_violation = 0.0
    worst_bit = 0
    free_count = 0
    bound_tolerance = 64eps(Float64)
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        free_count += 1
        gradient = coordinate_model(
            workspace, problem, state, plan, bit; config).gradient
        value = state.b[bit]
        projected = value - clamp(value - gradient, 0.0, 1.0)
        projected_magnitude = abs(projected)
        violation = if value <= bound_tolerance
            max(0.0, -gradient)
        elseif value >= 1.0 - bound_tolerance
            max(0.0, gradient)
        else
            abs(gradient)
        end
        projected_squared += projected_magnitude^2
        if projected_magnitude > maximum_projected
            maximum_projected = projected_magnitude
            worst_bit = bit
        end
        maximum_violation = max(maximum_violation, violation)
    end
    (; maximum_projected_residual=maximum_projected,
       projected_residual_rms=free_count == 0 ? 0.0 :
           sqrt(projected_squared / free_count),
       maximum_kkt_violation=maximum_violation,
       worst_bit, free_coordinates=free_count)
end

@inline function _quadratic_change(gradient, curvature, delta)
    gradient * delta + 0.5 * curvature * delta^2
end

function _coordinate_minimizer(current, gradient, curvature)
    tolerance = 128eps(Float64) * max(1.0, abs(gradient), abs(curvature))
    if curvature > tolerance
        return clamp(current - gradient / curvature, 0.0, 1.0)
    end
    left_delta = -current
    right_delta = 1.0 - current
    left_change = _quadratic_change(gradient, curvature, left_delta)
    right_change = _quadratic_change(gradient, curvature, right_delta)
    if min(left_change, right_change) >= -tolerance
        return current
    end
    left_change <= right_change ? 0.0 : 1.0
end

"""
One deterministic cyclic Gauss-Seidel sweep of exact clipped b-coordinate
minimizers.  `workspace.Kx` is updated incrementally after every bit.
"""
function bit_sweep!(problem, state::State, plan::Plan=prepare(problem);
                    config::Config=Config(), workspace=nothing)
    _validate(config)
    work = workspace isa BitWorkspace ? workspace :
        bit_workspace(problem, state; config)
    maximum_predicted_increase = 0.0
    predicted_objective_change = 0.0
    changed = 0
    for bit in eachindex(state.b)
        if problem.fixed[bit]
            state.b[bit] = Float64(problem.fixed_bits[bit])
            state.x[bit] = 1.0 - 2.0state.b[bit]
            continue
        end
        model = coordinate_model(work, problem, state, plan, bit; config)
        old = state.b[bit]
        new = _coordinate_minimizer(old, model.gradient, model.curvature)
        delta = new - old
        predicted_change = _quadratic_change(
            model.gradient, model.curvature, delta)
        maximum_predicted_increase = max(maximum_predicted_increase,
            predicted_change)
        predicted_objective_change += predicted_change
        iszero(delta) && continue
        state.b[bit] = new
        delta_x = -2.0delta
        state.x[bit] += delta_x
        @inbounds for pointer in nzrange(work.K, bit)
            row = work.K.rowval[pointer]
            work.Kx[row] += work.K.nzval[pointer] * delta_x
        end
        changed += 1
    end
    (; workspace=work, changed_coordinates=changed,
       maximum_predicted_increase, predicted_objective_change)
end

"""
Repeat exact cyclic coordinate sweeps until the projected KKT tolerance or
the pre-registered sweep budget is reached.  C,z,u stay frozen throughout.
"""
function bit_block!(problem, state::State, plan::Plan=prepare(problem);
                    config::Config=Config(), tolerance::Real=1e-8,
                    max_sweeps::Integer=50)
    _validate(config)
    isfinite(tolerance) && tolerance >= 0 || throw(ArgumentError(
        "bit KKT tolerance must be finite and nonnegative"))
    max_sweeps >= 0 || throw(ArgumentError(
        "bit sweep budget must be nonnegative"))
    workspace = bit_workspace(problem, state; config)
    before = objective(problem, state, plan; config).loss
    predicted_history = Float64[before]
    initial_kkt = projected_coordinate_kkt(
        workspace, problem, state, plan; config)
    current_kkt = initial_kkt
    sweeps_run = 0
    total_changed_coordinates = 0
    maximum_predicted_increase = 0.0
    converged = current_kkt.maximum_projected_residual <= tolerance
    while !converged && sweeps_run < Int(max_sweeps)
        sweep = bit_sweep!(problem, state, plan;
            config, workspace)
        sweeps_run += 1
        total_changed_coordinates += sweep.changed_coordinates
        maximum_predicted_increase = max(maximum_predicted_increase,
            sweep.maximum_predicted_increase)
        push!(predicted_history, last(predicted_history) +
            sweep.predicted_objective_change)
        current_kkt = projected_coordinate_kkt(
            workspace, problem, state, plan; config)
        converged = current_kkt.maximum_projected_residual <= tolerance
    end
    after = objective(problem, state, plan; config).loss
    (; workspace, before, after, sweeps_run,
       sweeps_requested=Int(max_sweeps), tolerance=Float64(tolerance),
       converged, initial_kkt, final_kkt=current_kkt,
       total_changed_coordinates, maximum_predicted_increase,
       predicted_objective_history=predicted_history,
       predicted_actual_discrepancy=last(predicted_history) - after)
end

function _add_entry!(rows, columns, values, row::Int, column::Int,
                     value::Number)
    push!(rows, row)
    push!(columns, column)
    push!(values, ComplexF64(value))
    nothing
end

"""
Solve the exact sparse normal equations for C with b fixed.  Each OFDM symbol
is independent; the banded response coefficients within one symbol are
coupled by the received-signal rows and frequency-smoothness term.
"""
function channel_update!(problem, state::State;
                         config::Config=Config(),
                         kkt_tolerance::Real=1e-10)
    _validate(config)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    response_count = size(state.C, 1)
    N = size(state.C, 2)
    maximum_relative_kkt = 0.0
    maximum_absolute_kkt = 0.0
    solved_variables = 0
    symbol_kkt = NamedTuple[]
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols(local_problem, state.x)
        scale = 1.0 / problem.variances[symbol]
        id = zeros(Int, response_count, N)
        global_indices = Int[]
        for carrier in local_problem.active
            @inbounds for response_slot in axes(state.C, 1)
                local_problem.neighbor_idx[response_slot, carrier] == 0 &&
                    continue
                id[response_slot, carrier] = length(global_indices) + 1
                push!(global_indices, LinearIndices(state.C)[
                    response_slot, carrier, symbol])
            end
        end
        variable_count = length(global_indices)
        variable_count == 0 && continue
        rows = Int[]
        columns = Int[]
        values = ComplexF64[]
        rhs = zeros(ComplexF64, variable_count)

        # Expected received-signal residual and symbol-uncertainty diagonal.
        for carrier in local_problem.active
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
                rhs[left_id] += scale * conj(left_symbol) *
                    problem.y[carrier, symbol]
                for b_index in eachindex(local_ids)
                    _add_entry!(rows, columns, values, left_id,
                        local_ids[b_index], scale * conj(left_symbol) *
                        local_symbols[b_index])
                end
            end
            @inbounds for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                variance = Core._joint_cz_expected_qpsk_variance(
                    symbols[neighbor])
                _add_entry!(rows, columns, values,
                    id[response_slot, carrier], id[response_slot, carrier],
                    scale * config.expected_variance_weight * variance)
            end
        end

        # Pilot-response anchor.
        for (local_id, global_index) in enumerate(global_indices)
            weight = scale * config.channel_anchor_weight
            _add_entry!(rows, columns, values, local_id, local_id, weight)
            rhs[local_id] += weight * problem.C0[global_index]
        end

        # Smooth the correction C-C0 along adjacent active carriers.
        smooth_weight = scale * config.channel_smoothness_weight
        if smooth_weight > 0
            @inbounds for (left_slot, right_slot) in local_problem.smooth_edges
                left = local_problem.active[left_slot]
                right = local_problem.active[right_slot]
                for response_slot in axes(state.C, 1)
                    left_id = id[response_slot, left]
                    right_id = id[response_slot, right]
                    left_id > 0 && right_id > 0 || continue
                    _add_entry!(rows, columns, values,
                        left_id, left_id, smooth_weight)
                    _add_entry!(rows, columns, values,
                        right_id, right_id, smooth_weight)
                    _add_entry!(rows, columns, values,
                        left_id, right_id, -smooth_weight)
                    _add_entry!(rows, columns, values,
                        right_id, left_id, -smooth_weight)
                    delta0 = problem.C0[global_indices[right_id]] -
                        problem.C0[global_indices[left_id]]
                    rhs[left_id] -= smooth_weight * delta0
                    rhs[right_id] += smooth_weight * delta0
                end
            end
        end

        normal = sparse(rows, columns, values,
            variable_count, variable_count)
        hermitian_normal = Hermitian(normal)
        factor = cholesky(hermitian_normal; check=true)
        solution = factor \ rhs
        # Sparse Cholesky solves can leave a visible residual on the ill-
        # conditioned high-SNR blocks even though the factorization is valid.
        # Refine with the same factor before applying the strict KKT gate; this
        # preserves the pinned tolerance and does not change well-conditioned
        # solutions.
        for _ in 1:3
            residual = hermitian_normal * solution - rhs
            correction = factor \ residual
            solution .-= correction
            norm(residual) <= max(1.0, norm(rhs)) * kkt_tolerance && break
        end
        residual = hermitian_normal * solution - rhs
        absolute_kkt = norm(residual)
        rhs_norm = norm(rhs)
        relative_kkt = absolute_kkt / max(1.0, rhs_norm)
        isfinite(relative_kkt) || error(
            "nonfinite channel normal-equation residual")
        maximum_relative_kkt = max(maximum_relative_kkt, relative_kkt)
        maximum_absolute_kkt = max(maximum_absolute_kkt, absolute_kkt)
        solved_variables += variable_count
        push!(symbol_kkt, (; symbol, variables=variable_count,
            absolute_residual=absolute_kkt,
            relative_residual=relative_kkt, rhs_norm))
        @inbounds for (local_id, global_index) in enumerate(global_indices)
            state.C[global_index] = solution[local_id]
        end
    end
    (; solved_variables, maximum_absolute_kkt, maximum_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt,
       solver=:sparse_cholesky_normal_equations,
       conditional_exact=true)
end

function consensus_update!(problem, state::State, plan::Plan=prepare(problem);
                           config::Config=Config())
    _validate(config)
    diagnostics = Parity.consensus_update!(plan.parity, state.parity, state.x,
        problem.fixed, problem.fixed_bits; rho=config.rho)
    maximum_abs_b_minus_z = 0.0
    @inbounds for edge in eachindex(plan.parity.variables)
        bit = plan.parity.variables[edge]
        maximum_abs_b_minus_z = max(maximum_abs_b_minus_z,
            abs(state.b[bit] - state.parity.z[edge]))
    end
    merge(diagnostics, (; maximum_abs_b_minus_z))
end

function hard_word(problem, state::State)
    word = BitVector(state.b .>= 0.5)
    word[problem.fixed] .= problem.fixed_bits[problem.fixed]
    word
end

function syndrome_weight(plan::Plan, word)
    length(word) == plan.parity.nbits || throw(DimensionMismatch(
        "hard word differs from the parity plan"))
    syndrome = 0
    @inbounds for check in 1:length(plan.parity.offsets)-1
        parity = false
        for edge in plan.parity.offsets[check]:plan.parity.offsets[check + 1]-1
            parity = xor(parity, word[plan.parity.variables[edge]])
        end
        syndrome += parity
    end
    syndrome
end

@inline function _block_nonincrease(before::Real, after::Real)
    tolerance = 1e-10 * max(1.0, abs(Float64(before)))
    finite = isfinite(before) && isfinite(after)
    (; passed=finite && after <= before + tolerance,
       finite, tolerance, change=Float64(after - before))
end

function _bit_failure_reason(bit, monotonicity)
    !monotonicity.finite && return :bit_objective_nonfinite
    !bit.converged && !monotonicity.passed &&
        return :bit_kkt_and_monotonicity_not_met
    !bit.converged && return :bit_projected_kkt_not_met
    :bit_objective_increase
end

function _channel_failure_reason(channel, monotonicity)
    !monotonicity.finite && return :channel_objective_nonfinite
    !channel.stationarity_passed && !monotonicity.passed &&
        return :channel_kkt_and_monotonicity_not_met
    !channel.stationarity_passed && return :channel_relative_kkt_not_met
    :channel_objective_increase
end

"""
Run the registered blocks in order, stopping at the first failed numerical
gate. `state.steps` counts only updates that reach the persistent z/u update;
`attempt` identifies an incomplete numerical attempt in the returned trace.
"""
function step!(problem, state::State, plan::Plan=prepare(problem);
               config::Config=Config(),
               bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10)
    attempt = state.steps + 1
    before_b_evaluation = objective(problem, state, plan; config)
    before_b = before_b_evaluation.loss
    bit = bit_block!(problem, state, plan; config,
        tolerance=bit_kkt_tolerance, max_sweeps=bit_max_sweeps)
    after_b_evaluation = objective(problem, state, plan; config)
    after_b = after_b_evaluation.loss
    bit_monotonicity = _block_nonincrease(before_b, after_b)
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
        bit_predicted_actual_discrepancy=bit.predicted_actual_discrepancy)
    if !bit.converged || !bit_monotonicity.passed
        return merge(bit_trace, (;
            numerical_status=:failed,
            numerical_reason=_bit_failure_reason(bit, bit_monotonicity)))
    end

    before_C = after_b
    channel = channel_update!(problem, state;
        config, kkt_tolerance=channel_kkt_tolerance)
    after_C_evaluation = objective(problem, state, plan; config)
    after_C = after_C_evaluation.loss
    channel_monotonicity = _block_nonincrease(before_C, after_C)
    channel_trace = (; channel_ran=true, before_C, after_C,
        before_C_terms=after_b_evaluation.terms,
        after_C_terms=after_C_evaluation.terms,
        channel_monotonicity_tolerance=channel_monotonicity.tolerance,
        channel_monotonicity_passed=channel_monotonicity.passed,
        channel_objective_change=channel_monotonicity.change,
        channel...)
    if !channel.stationarity_passed || !channel_monotonicity.passed
        return merge(bit_trace, channel_trace, (;
            stopped_after=:channel_block,
            numerical_status=:failed,
            numerical_reason=_channel_failure_reason(
                channel, channel_monotonicity)))
    end

    consensus = consensus_update!(problem, state, plan; config)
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

"""
Run a bounded number of joint updates. `accept_word` may implement CRC, but is
called only after a complete numerical update and never enters the objective.
"""
function solve(problem, initial_C, initial_b;
               plan::Plan=prepare(problem), config::Config=Config(),
               iterations::Integer=DEFAULT_MAX_UPDATES,
               bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true)
    _validate(config)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    state = initialize(problem, initial_C, initial_b; plan)
    traces = NamedTuple[]
    accepted = false
    first_accepted_iteration = nothing
    acceptance_checks = 0
    numerical_status = :passed
    numerical_reason = :all_completed_updates_passed
    numerical_failure_update = nothing
    termination_reason = :iteration_budget_exhausted
    for iteration in 1:Int(iterations)
        update = step!(problem, state, plan; config,
            bit_kkt_tolerance, bit_max_sweeps, channel_kkt_tolerance)
        push!(traces, update)
        if !update.completed
            numerical_status = :failed
            numerical_reason = update.numerical_reason
            numerical_failure_update = iteration
            termination_reason = :numerical_failure
            accepted = false
            # CRC/acceptance is downstream of a complete b/C/z/u update and
            # is never consulted for an incomplete numerical attempt.
            break
        end
        word = hard_word(problem, state)
        valid = syndrome_weight(plan, word) == 0 &&
            all(word[problem.fixed] .== problem.fixed_bits[problem.fixed])
        if valid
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
    word = hard_word(problem, state)
    syndrome = syndrome_weight(plan, word)
    known_bits_valid = all(word[problem.fixed] .==
        problem.fixed_bits[problem.fixed])
    last_consensus = nothing
    for update in Iterators.reverse(traces)
        if update.consensus_ran
            last_consensus = update
            break
        end
    end
    final_consensus_available = last_consensus !== nothing
    final_consensus_update = final_consensus_available ?
        last_consensus.completed_update : nothing
    final_primal_rms = final_consensus_available ?
        last_consensus.primal_rms : nothing
    final_dual_rms = final_consensus_available ?
        last_consensus.dual_rms : nothing
    final_integrality_rms = final_consensus_available ?
        last_consensus.integrality_rms : nothing
    final_integrality_max = final_consensus_available ?
        last_consensus.integrality_max : nothing
    final_maximum_abs_b_minus_z = final_consensus_available ?
        last_consensus.maximum_abs_b_minus_z : nothing
    trace = (; algorithm=:cyclic_exact_b_sparse_exact_C_parity_admm,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true,
        parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=:sparse_cholesky_normal_equations,
        conditional_channel_minimization=true,
        expected_variance_weight=config.expected_variance_weight,
        channel_anchor_weight=config.channel_anchor_weight,
        channel_smoothness_weight=config.channel_smoothness_weight,
        beta=config.beta, rho=config.rho,
        bit_kkt_tolerance=Float64(bit_kkt_tolerance),
        bit_max_sweeps=Int(bit_max_sweeps),
        channel_kkt_tolerance=Float64(channel_kkt_tolerance),
        crc_role=:post_update_acceptance_only,
        acceptance_checks,
        final_consensus_available, final_consensus_update,
        final_primal_rms, final_dual_rms,
        final_integrality_rms, final_integrality_max,
        final_maximum_abs_b_minus_z,
        numerical_status, numerical_reason, numerical_failure_update,
        termination_reason,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted,
       numerical_status, numerical_reason, numerical_failure_update,
       termination_reason, trace)
end

end # module
