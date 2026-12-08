"""
Experimental expected-quadratic/channel-anchor/binary-attraction parity-polytope
receiver.

This module is a deliberately simplified Route-3 implementation.  Its
scientific objective contains the noise-weighted received-signal error, an
variance-scaled Frobenius anchor to the pilot-initialized channel, and the single
binary-attraction term `beta*sum(b_i*(1-b_i))`, plus expected QPSK symbol
variance with weight one. It reuses
the retained coordinate solver's shared soft bits, check-local replicas,
scaled dual variables, bounded majorized bit update, and exact parity-polytope
projection without modifying that frozen source.

The channel and soft symbols multiply one another, so the complete problem is
not jointly convex.  The `b -> C -> (z,u)` schedule below is consequently a
block-coordinate, nonconvex ADMM implementation; it is not covered by the
classical two-block convex ADMM convergence theorem.  Parity-polytope
feasibility also permits fractional endpoints and does not by itself certify a
binary codeword.
"""
module LeastSquaresParityADMM

using LinearAlgebra
using SparseArrays
import JadeJcade

# Prefer an already loaded frozen CAJODE facade.  The fallback makes this file
# directly includable in a focused test without changing CAJODE.jl.
const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :CoordinateADMM)
    const Coordinate = getfield(_INCLUDING_SCOPE, :CoordinateADMM)
elseif isdefined(_INCLUDING_SCOPE, :CAJODE)
    const Coordinate = getfield(_INCLUDING_SCOPE, :CAJODE).CoordinateADMM
elseif isdefined(Main, :CAJODE)
    const Coordinate = Main.CAJODE.CoordinateADMM
else
    include(joinpath(@__DIR__, "current_routemap",
        "joint_cbz_coordinate_admm.jl"))
    const Coordinate = JointCBZCoordinateADMM
end

const Core = JadeJcade.ReceiverCore
const Parity = Coordinate.Parity
const Plan = Coordinate.Plan
const State = Coordinate.State
const BitWorkspace = Coordinate.BitWorkspace
const DEFAULT_MAX_UPDATES = Coordinate.DEFAULT_MAX_UPDATES

const prepare = Coordinate.prepare
const initialize = Coordinate.initialize
const hard_word = Coordinate.hard_word
const syndrome_weight = Coordinate.syndrome_weight

export Config, Plan, State, BitWorkspace, Workspace, prepare_workspace,
       prepare, initialize, objective,
       augmented_objective,
       bit_workspace, coordinate_model, projected_coordinate_kkt,
       bit_sweep!, bit_block!, majorizer, bit_update!, majorized_bit_block!,
       channel_update!, consensus_update!, step!,
       solve, hard_word, syndrome_weight

"""
Coefficients of the simplified objective.

`lambda` multiplies each symbol's `sum(abs2, C_s - C0_s)/v_s`.
`expected_variance_weight` multiplies
the channel-weighted QPSK variance inside each observation term.
`beta` multiplies `b_i*(1-b_i)` for each
nonfixed bit. `rho` is the edge-wise scaled-ADMM consensus penalty in
probability-bit coordinates.
"""
Base.@kwdef struct Config
    lambda::Float64 = 4.0
    beta::Float64 = 0.8
    expected_variance_weight::Float64 = 1.0
    rho::Float64 = 3.0
end

"""
Solve-local scratch storage for the least-squares receiver.

The soft-symbol buffers are allocated once and refilled after every bit
change.  Sparse-assembly and bit-kernel buffers are allocated lazily on the
first bit update.  Symbols are never cached across a bit change, and public
`BitWorkspace` results own their sparse matrix and mutable vectors, so reuse
does not change the numerical schedule or alias one public result to the
next.  Internal updates may borrow the cached sparse matrix and vectors until
the next workspace refill.

A `Workspace` is solve-local and not thread-safe.  The problem topology must
remain unchanged after its lazy bit buffers have been prepared.
"""
mutable struct Workspace
    problem::Any
    symbols::Vector{Vector{ComplexF64}}
    active_carriers::Vector{Vector{Int}}
    row_bits::Vector{Int}
    row_coefficients::Vector{ComplexF64}
    matrix_rows::Vector{Int}
    matrix_columns::Vector{Int}
    matrix_values::Vector{Float64}
    sparse_last_touch::Vector{Int}
    sparse_row_pointer::Vector{Int}
    sparse_columns::Vector{Int}
    sparse_values::Vector{Float64}
    K::SparseMatrixCSC{Float64,Int}
    gradient_x::Vector{Float64}
    Kx::Vector{Float64}
    q::Vector{Float64}
    variance_concavity::Vector{Float64}
    diagonal::Vector{Float64}
    bit_prepared::Bool
end

function prepare_workspace(problem)
    buffers = Vector{Vector{ComplexF64}}(undef, length(problem.locals))
    @inbounds for symbol in eachindex(problem.locals)
        buffers[symbol] = Vector{ComplexF64}(
            undef, length(problem.locals[symbol].fixed_symbols))
    end
    Workspace(problem, buffers, Vector{Vector{Int}}(),
        Int[], ComplexF64[], Int[], Int[], Float64[],
        Int[], Int[], Int[], Float64[],
        spzeros(Float64, problem.nbits, problem.nbits),
        Float64[], Float64[], Float64[], Float64[], Float64[], false)
end

function _workspace(problem, workspace)
    work = workspace isa Workspace ? workspace : prepare_workspace(problem)
    work.problem === problem || throw(ArgumentError(
        "least-squares workspace belongs to another problem"))
    length(work.symbols) == length(problem.locals) ||
        throw(DimensionMismatch("symbol workspace count differs from the problem"))
    @inbounds for symbol in eachindex(problem.locals)
        length(work.symbols[symbol]) ==
            length(problem.locals[symbol].fixed_symbols) ||
            throw(DimensionMismatch(
                "symbol workspace length differs from the problem"))
    end
    if work.bit_prepared
        length(work.active_carriers) == length(problem.locals) ||
            throw(DimensionMismatch(
                "active-carrier workspace differs from the problem"))
        length(work.gradient_x) == length(work.Kx) == length(work.q) ==
            length(work.variance_concavity) == length(work.diagonal) ==
            problem.nbits ||
            throw(DimensionMismatch("bit workspace differs from the problem"))
        length(work.sparse_last_touch) == problem.nbits ||
            throw(DimensionMismatch(
                "sparse last-touch workspace differs from the problem"))
        length(work.sparse_row_pointer) == problem.nbits + 1 ||
            throw(DimensionMismatch(
                "sparse row-pointer workspace differs from the problem"))
        size(work.K) == (problem.nbits, problem.nbits) ||
            throw(DimensionMismatch(
                "cached sparse matrix differs from the problem"))
    end
    work
end

function _prepare_bit_scratch!(workspace::Workspace, problem)
    workspace.bit_prepared && return workspace
    symbol_count = length(problem.locals)
    resize!(workspace.active_carriers, symbol_count)
    maximum_row_bits = 2 * size(problem.C0, 1)
    maximum_triplets = 0
    @inbounds for symbol in eachindex(problem.locals)
        # The retained builder emits Hessian contributions in ascending
        # observation-row order, irrespective of the order used to fill each
        # row.  Sorting here reproduces that order for direct row assembly.
        active = sort!(collect(Int, problem.locals[symbol].active))
        workspace.active_carriers[symbol] = active
        maximum_triplets += length(active) * maximum_row_bits^2
    end
    sizehint!(workspace.row_bits, maximum_row_bits)
    sizehint!(workspace.row_coefficients, maximum_row_bits)
    sizehint!(workspace.matrix_rows, maximum_triplets)
    sizehint!(workspace.matrix_columns, maximum_triplets)
    sizehint!(workspace.matrix_values, maximum_triplets)
    nbits = problem.nbits
    resize!(workspace.sparse_last_touch, nbits)
    resize!(workspace.sparse_row_pointer, nbits + 1)
    sizehint!(workspace.sparse_columns, maximum_triplets)
    sizehint!(workspace.sparse_values, maximum_triplets)
    resize!(workspace.gradient_x, nbits)
    resize!(workspace.Kx, nbits)
    resize!(workspace.q, nbits)
    resize!(workspace.variance_concavity, nbits)
    resize!(workspace.diagonal, nbits)
    workspace.bit_prepared = true
    workspace
end

function _refill_sparse_matrix!(workspace::Workspace, nbits::Int)
    triplet_count = length(workspace.matrix_rows)
    length(workspace.matrix_columns) == triplet_count ==
        length(workspace.matrix_values) ||
        throw(DimensionMismatch("sparse triplet buffers have different lengths"))
    resize!(workspace.sparse_columns, triplet_count)
    resize!(workspace.sparse_values, triplet_count)
    SparseArrays.sparse!(
        workspace.matrix_rows,
        workspace.matrix_columns,
        workspace.matrix_values,
        nbits,
        nbits,
        +,
        workspace.sparse_last_touch,
        workspace.sparse_row_pointer,
        workspace.sparse_columns,
        workspace.sparse_values,
        workspace.K.colptr,
        workspace.K.rowval,
        workspace.K.nzval)
    dropzeros!(workspace.K)
    workspace.K
end

function _validate(config::Config)
    isfinite(config.lambda) && config.lambda > 0 || throw(ArgumentError(
        "channel-anchor lambda must be finite and positive"))
    isfinite(config.beta) && config.beta >= 0 || throw(ArgumentError(
        "binary-attraction beta must be finite and nonnegative"))
    isfinite(config.expected_variance_weight) &&
        config.expected_variance_weight >= 0 || throw(ArgumentError(
            "expected-variance weight must be finite and nonnegative"))
    isfinite(config.rho) && config.rho > 0 || throw(ArgumentError(
        "consensus rho must be finite and positive"))
    config
end

function _validate_problem(problem)
    ndims(problem.y) == 2 || throw(DimensionMismatch(
        "the observation array must be two-dimensional"))
    ndims(problem.C0) == 3 || throw(DimensionMismatch(
        "the channel array must be three-dimensional"))
    symbol_count = length(problem.locals)
    size(problem.y, 2) == symbol_count == size(problem.C0, 3) ==
        length(problem.variances) || throw(DimensionMismatch(
            "the observation, channel, variance, and local-symbol counts differ"))
    size(problem.y, 1) == size(problem.C0, 2) || throw(DimensionMismatch(
        "the observation and channel carrier counts differ"))
    all(isfinite, problem.y) && all(isfinite, problem.C0) ||
        throw(ArgumentError("finite observations and channel anchor required"))
    all(value -> isfinite(value) && value > 0, problem.variances) ||
        throw(ArgumentError("observation variances must be finite and positive"))
    nothing
end

function _validate_state(problem, state::State, plan::Plan)
    _validate_problem(problem)
    size(state.C) == size(problem.C0) || throw(DimensionMismatch(
        "state channel shape differs from the problem"))
    length(state.b) == length(state.x) == problem.nbits ||
        throw(DimensionMismatch("state bit vectors differ from the problem"))
    plan.parity.nbits == problem.nbits || throw(DimensionMismatch(
        "parity plan differs from the problem"))
    all(isfinite, state.C) && all(isfinite, state.b) && all(isfinite, state.x) ||
        throw(ArgumentError("finite channel and bit state required"))
    all(value -> 0 <= value <= 1, state.b) || throw(ArgumentError(
        "soft bits must lie in [0,1]"))
    _validate_bit_mapping(problem, state)
    nothing
end

function _validate_bit_mapping(problem, state::State)
    length(state.b) == length(state.x) == problem.nbits ||
        throw(DimensionMismatch("state bit vectors differ from the problem"))
    @inbounds for bit in eachindex(state.b)
        abs(state.x[bit] - (1.0 - 2.0state.b[bit])) <= 1e-12 ||
            throw(ArgumentError("state must satisfy x = 1 - 2b"))
        if problem.fixed[bit]
            state.b[bit] == Float64(problem.fixed_bits[bit]) ||
                throw(ArgumentError(
                    "fixed pilot bits must equal their prescribed values"))
        end
    end
    nothing
end

@inline function _coordinate_config(config::Config)
    _validate(config)
    Coordinate.Config(expected_variance_weight=config.expected_variance_weight,
        channel_anchor_weight=1.0, channel_smoothness_weight=0.0,
        beta=config.beta, rho=config.rho)
end

"""
Evaluate the requested least-squares objective.  With `augmented=true`, also
include the frozen-scaled-dual consensus quadratic:

    sum_s ||C_s*x_s(b)-y_s||_K^2/v_s
      + expected_variance_weight*sum_skr |C_rks|^2*V(x_neighbor)/v_s
      + sum_s lambda*sum(abs2, C_s-C0_s)/v_s
      + beta*sum_i b_i*(1-b_i)
      + rho/2*sum_edges(b_i-z_e+u_e)^2.

The last term is omitted when `augmented=false`.  The constant
`-rho/2*sum(abs2,u)` from the scaled augmented Lagrangian is intentionally
omitted, as it does not affect either primal block.
"""
function _objective_validated(problem, state::State, plan::Plan,
                              config::Config, augmented::Bool,
                              workspace::Workspace)
    physical = 0.0
    expected_variance = 0.0
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            workspace.symbols[symbol], local_problem, state.x)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                prediction += state.C[response_slot, carrier, symbol] *
                    symbols[neighbor]
                if local_problem.symbol_slots[neighbor] > 0
                    expected_variance += inverse_variance *
                        config.expected_variance_weight *
                        abs2(state.C[response_slot, carrier, symbol]) *
                        Core._joint_cz_expected_qpsk_variance(symbols[neighbor])
                end
            end
            physical += inverse_variance * abs2(
                prediction - problem.y[carrier, symbol])
        end
    end

    # This is the literal full-array Frobenius anchor from the requested
    # objective.  Padding entries are therefore part of the objective too.
    anchor_normalized = 0.0
    @inbounds for symbol in axes(state.C, 3)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in axes(state.C, 2), slot in axes(state.C, 1)
            anchor_normalized += inverse_variance * abs2(
                state.C[slot, carrier, symbol] -
                problem.C0[slot, carrier, symbol])
        end
    end
    anchor = config.lambda * anchor_normalized

    binary = 0.0
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        value = state.b[bit]
        binary += config.beta * value * (1.0 - value)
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
    terms = (; physical, anchor, binary, consensus, expected_variance,
        smoothness=0.0,
        scaled_dual_constant_omitted=augmented,
        full_array_anchor=true)
    (; loss=physical + expected_variance + anchor + binary + consensus, terms)
end

function objective(problem, state::State, plan::Plan=prepare(problem);
                   config::Config=Config(), augmented::Bool=false,
                   workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    work = _workspace(problem, workspace)
    _objective_validated(problem, state, plan, config, augmented, work)
end

"""Evaluate the frozen-`z,u` augmented objective used by the ADMM blocks."""
function augmented_objective(problem, state::State,
                             plan::Plan=prepare(problem);
                             config::Config=Config(), workspace=nothing)
    objective(problem, state, plan; config, augmented=true, workspace)
end

# The signal part of the bit block is exactly the retained expected quadratic
# with its binary term enabled. The
# anchor is constant while C is frozen, so these wrappers reuse the tested
# coordinate machinery.
@inline function _combine_bits_noalloc!(bits::Vector{Int},
                                        coefficients::Vector{ComplexF64})
    count = length(bits)
    count == length(coefficients) || throw(DimensionMismatch(
        "row bit and coefficient counts differ"))
    # Stable insertion sort reproduces the retained sortperm order.  A banded
    # row has at most twice the channel response count, so this small quadratic
    # sort is cheaper than allocating a permutation for every carrier.
    @inbounds for index in 2:count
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
    count <= 1 && return nothing
    write_index = 1
    @inbounds for read_index in 2:count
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

function _bit_workspace_validated!(problem, state::State,
                                   workspace::Workspace;
                                   config::Config=Config(),
                                   borrow_buffers::Bool)
    _prepare_bit_scratch!(workspace, problem)
    fill!(workspace.gradient_x, 0.0)
    fill!(workspace.variance_concavity, 0.0)
    empty!(workspace.matrix_rows)
    empty!(workspace.matrix_columns)
    empty!(workspace.matrix_values)
    root_two = sqrt(2.0)

    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            workspace.symbols[symbol], local_problem, state.x)
        weight = 1.0 / Float64(problem.variances[symbol])
        for carrier in workspace.active_carriers[symbol]
            empty!(workspace.row_bits)
            empty!(workspace.row_coefficients)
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
                    push!(workspace.row_bits, i_bit)
                    push!(workspace.row_coefficients, response / root_two)
                    workspace.variance_concavity[i_bit] += 2.0 * weight *
                        config.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(workspace.row_bits, j_bit)
                    push!(workspace.row_coefficients, im * response / root_two)
                    workspace.variance_concavity[j_bit] += 2.0 * weight *
                        config.expected_variance_weight * abs2(response)
                end
            end
            _combine_bits_noalloc!(
                workspace.row_bits, workspace.row_coefficients)
            residual = prediction - problem.y[carrier, symbol]
            for left_position in eachindex(workspace.row_bits)
                left_bit = workspace.row_bits[left_position]
                left_coefficient = workspace.row_coefficients[left_position]
                workspace.gradient_x[left_bit] += 2.0 * weight *
                    real(conj(left_coefficient) * residual)
                for right_position in eachindex(workspace.row_bits)
                    push!(workspace.matrix_rows, left_bit)
                    push!(workspace.matrix_columns,
                        workspace.row_bits[right_position])
                    push!(workspace.matrix_values, 2.0 * weight * real(
                        conj(left_coefficient) *
                        workspace.row_coefficients[right_position]))
                end
            end
        end
    end

    @inbounds for bit in eachindex(workspace.variance_concavity)
        problem.fixed[bit] && continue
        push!(workspace.matrix_rows, bit)
        push!(workspace.matrix_columns, bit)
        push!(workspace.matrix_values, -0.5 * workspace.variance_concavity[bit])
        workspace.gradient_x[bit] -=
            0.5 * workspace.variance_concavity[bit] * state.x[bit]
    end
    cached_K = _refill_sparse_matrix!(workspace, problem.nbits)
    K = borrow_buffers ? cached_K : copy(cached_K)
    Kx = borrow_buffers ? workspace.Kx : similar(workspace.Kx)
    q = borrow_buffers ? workspace.q : similar(workspace.q)
    variance_concavity = borrow_buffers ? workspace.variance_concavity :
        copy(workspace.variance_concavity)
    mul!(Kx, K, state.x)
    @inbounds for bit in eachindex(q)
        q[bit] = workspace.gradient_x[bit] - Kx[bit]
        workspace.diagonal[bit] = K[bit, bit]
    end
    BitWorkspace(K, q, Kx, variance_concavity)
end

function bit_workspace(problem, state::State; config::Config=Config(),
                       workspace=nothing)
    _validate(config)
    _validate_problem(problem)
    _validate_bit_mapping(problem, state)
    work = _workspace(problem, workspace)
    _bit_workspace_validated!(
        problem, state, work; config, borrow_buffers=false)
end

function coordinate_model(workspace::BitWorkspace, problem, state::State,
                          plan::Plan, bit::Integer;
                          config::Config=Config())
    _validate_bit_mapping(problem, state)
    Coordinate.coordinate_model(workspace, problem, state, plan, bit;
        config=_coordinate_config(config))
end

function projected_coordinate_kkt(workspace::BitWorkspace, problem,
                                  state::State,
                                  plan::Plan=prepare(problem);
                                  config::Config=Config())
    _validate_bit_mapping(problem, state)
    Coordinate.projected_coordinate_kkt(workspace, problem, state, plan;
        config=_coordinate_config(config))
end

function bit_sweep!(problem, state::State, plan::Plan=prepare(problem);
                    config::Config=Config(), workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    if workspace isa BitWorkspace
        diagonal = Vector{Float64}(undef, problem.nbits)
        @inbounds for bit in eachindex(diagonal)
            diagonal[bit] = workspace.K[bit, bit]
        end
        return _ls_bit_sweep!(
            workspace, problem, state, plan, config.rho, config.beta,
            diagonal)
    end
    work = _workspace(problem, workspace)
    bit_work = _bit_workspace_validated!(
        problem, state, work; config, borrow_buffers=false)
    _ls_bit_sweep!(
        bit_work, problem, state, plan, config.rho, config.beta,
        work.diagonal)
end

@inline function _ls_coordinate_gradient_curvature(
        bit_work::BitWorkspace, state::State, plan::Plan, bit::Int,
        rho::Float64, beta::Float64, diagonal::Vector{Float64})
    # Preserve the retained coordinate model's accumulation order exactly.
    b = state.b[bit]
    signal_gradient = -2.0 * (bit_work.q[bit] + bit_work.Kx[bit])
    signal_curvature = 4.0 * diagonal[bit]
    consensus_gradient = 0.0
    @inbounds for edge in plan.variable_edges[bit]
        consensus_gradient += rho * (b - state.parity.z[edge] +
            state.parity.dual[edge])
    end
    gradient = signal_gradient + beta * (1.0 - 2.0b) +
        consensus_gradient
    curvature = signal_curvature - 2.0 * beta +
        rho * length(plan.variable_edges[bit])
    gradient, curvature
end

function _ls_projected_coordinate_kkt(bit_work::BitWorkspace, problem,
                                      state::State, plan::Plan,
                                      rho::Float64, beta::Float64,
                                      diagonal::Vector{Float64})
    projected_squared = 0.0
    maximum_projected = 0.0
    maximum_violation = 0.0
    worst_bit = 0
    free_count = 0
    bound_tolerance = 64eps(Float64)
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        free_count += 1
        gradient, _ = _ls_coordinate_gradient_curvature(
            bit_work, state, plan, bit, rho, beta, diagonal)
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

function _ls_bit_sweep!(bit_work::BitWorkspace, problem, state::State,
                        plan::Plan, rho::Float64, beta::Float64,
                        diagonal::Vector{Float64})
    maximum_predicted_increase = 0.0
    predicted_objective_change = 0.0
    changed = 0
    @inbounds for bit in eachindex(state.b)
        if problem.fixed[bit]
            state.b[bit] = Float64(problem.fixed_bits[bit])
            state.x[bit] = 1.0 - 2.0state.b[bit]
            continue
        end
        gradient, curvature = _ls_coordinate_gradient_curvature(
            bit_work, state, plan, bit, rho, beta, diagonal)
        old = state.b[bit]
        new = Coordinate._coordinate_minimizer(old, gradient, curvature)
        delta = new - old
        predicted_change = Coordinate._quadratic_change(
            gradient, curvature, delta)
        maximum_predicted_increase = max(maximum_predicted_increase,
            predicted_change)
        predicted_objective_change += predicted_change
        iszero(delta) && continue
        state.b[bit] = new
        delta_x = -2.0delta
        state.x[bit] += delta_x
        for pointer in nzrange(bit_work.K, bit)
            row = bit_work.K.rowval[pointer]
            bit_work.Kx[row] += bit_work.K.nzval[pointer] * delta_x
        end
        changed += 1
    end
    (; workspace=bit_work, changed_coordinates=changed,
       maximum_predicted_increase, predicted_objective_change)
end

@inline function _validate_bit_block_settings(tolerance::Real,
                                              max_sweeps::Integer)
    isfinite(tolerance) && tolerance >= 0 || throw(ArgumentError(
        "bit KKT tolerance must be finite and nonnegative"))
    max_sweeps >= 0 || throw(ArgumentError(
        "bit sweep budget must be nonnegative"))
    nothing
end

@inline function _validate_channel_tolerance(tolerance::Real)
    isfinite(tolerance) && tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    nothing
end

"""
Solve the frozen-`C,z,u` box-constrained quadratic bit block to its projected
KKT tolerance.  The coordinate order and scalar minimizer match the retained
solver.  The exact least-squares objective is evaluated before and after the
block, while the intermediate history accumulates the same exact quadratic
coordinate changes.
"""
function bit_block!(problem, state::State, plan::Plan=prepare(problem);
                    config::Config=Config(), tolerance::Real=1e-8,
                    max_sweeps::Integer=50, workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    _validate_bit_block_settings(tolerance, max_sweeps)
    work = _workspace(problem, workspace)
    _bit_block_validated!(problem, state, plan, config,
        tolerance, max_sweeps, work, false)
end

function _bit_block_validated!(problem, state::State, plan::Plan,
                               config::Config, tolerance::Real,
                               max_sweeps::Integer,
                               workspace::Workspace,
                               borrow_buffers::Bool)
    _bit_block_validated!(problem, state, plan, config, tolerance,
        max_sweeps, workspace, borrow_buffers, Val(true))
end

function _bit_block_validated!(problem, state::State, plan::Plan,
                               config::Config, tolerance::Real,
                               max_sweeps::Integer,
                               workspace::Workspace,
                               borrow_buffers::Bool,
                               ::Val{RECORD_HISTORY}) where RECORD_HISTORY
    bit_work = _bit_workspace_validated!(
        problem, state, workspace; config, borrow_buffers)
    before_evaluation = _objective_validated(
        problem, state, plan, config, true, workspace)
    before = before_evaluation.loss
    predicted_total = before
    predicted_history = RECORD_HISTORY ? Float64[before] : nothing
    RECORD_HISTORY && sizehint!(
        predicted_history, min(Int(max_sweeps), 1023) + 1)
    initial_kkt = _ls_projected_coordinate_kkt(
        bit_work, problem, state, plan, config.rho, config.beta,
        workspace.diagonal)
    current_kkt = initial_kkt
    sweeps_run = 0
    total_changed_coordinates = 0
    maximum_predicted_increase = 0.0
    converged = current_kkt.maximum_projected_residual <= tolerance
    while !converged && sweeps_run < Int(max_sweeps)
        sweep = _ls_bit_sweep!(bit_work, problem, state, plan,
            config.rho, config.beta, workspace.diagonal)
        sweeps_run += 1
        total_changed_coordinates += sweep.changed_coordinates
        maximum_predicted_increase = max(maximum_predicted_increase,
            sweep.maximum_predicted_increase)
        predicted_total += sweep.predicted_objective_change
        RECORD_HISTORY && push!(predicted_history, predicted_total)
        current_kkt = _ls_projected_coordinate_kkt(
            bit_work, problem, state, plan, config.rho, config.beta,
            workspace.diagonal)
        converged = current_kkt.maximum_projected_residual <= tolerance
    end
    after_evaluation = _objective_validated(
        problem, state, plan, config, true, workspace)
    after = after_evaluation.loss
    (; workspace=bit_work, before, after, sweeps_run,
       sweeps_requested=Int(max_sweeps), tolerance=Float64(tolerance),
       converged, initial_kkt, final_kkt=current_kkt,
       total_changed_coordinates, maximum_predicted_increase,
       predicted_objective_history=predicted_history,
       predicted_actual_discrepancy=predicted_total - after,
       before_terms=before_evaluation.terms,
       after_terms=after_evaluation.terms)
end

"""
Gershgorin majorant transferred from the retained temporal receiver.
The stored K includes -vc/2 on its diagonal. D majorizes K_pos, so
diag(4D-2vc) majorizes the signal Hessian in b. No objective term changes.
"""
function majorizer(K::SparseMatrixCSC{Float64,Int}, vc::AbstractVector{<:Real}, fixed)
    n = size(K, 1)
    size(K, 2) == n == length(vc) == length(fixed) ||
        throw(DimensionMismatch("majorizer dimensions differ"))
    off_diagonal = zeros(Float64, n)
    stored_diagonal = zeros(Float64, n)
    @inbounds for column in 1:n
        for pointer in nzrange(K, column)
            row = rowvals(K)[pointer]
            value = nonzeros(K)[pointer]
            isfinite(value) || error("nonfinite bit matrix")
            if row == column
                stored_diagonal[column] = value
            else
                off_diagonal[column] += abs(value)
            end
        end
    end
    D = zeros(Float64, n)
    diagonal_pos = zeros(Float64, n)
    h = zeros(Float64, n)
    zeroed = 0
    @inbounds for bit in 1:n
        isfinite(vc[bit]) && vc[bit] >= 0 || error("invalid variance curvature")
        diagonal_pos[bit] = stored_diagonal[bit] + 0.5 * vc[bit]
        D[bit] = off_diagonal[bit] + abs(diagonal_pos[bit])
        fixed[bit] && continue
        raw = 4.0 * D[bit] - 2.0 * vc[bit]
        tolerance = 64 * eps(Float64) * (4.0 * D[bit] + 2.0 * vc[bit])
        isfinite(raw) || error("nonfinite majorized bit curvature at bit $bit")
        raw < -tolerance && error("negative majorized curvature at bit $bit")
        zeroed += raw <= tolerance
        h[bit] = raw <= tolerance ? 0.0 : raw
    end
    (; D, h, diagonal_pos, zeroed_curvatures=zeroed, off_diagonal)
end

"""One simultaneous surrogate minimization, with unchanged z and u."""
function bit_update!(b::AbstractVector{Float64}, b0::AbstractVector{<:Real},
                     g::AbstractVector{<:Real}, h::AbstractVector{<:Real},
                     plan::Plan, parity::Parity.ParityState, fixed, fixed_bits;
                     rho::Real, beta::Real)
    n = length(b)
    n == length(b0) == length(g) == length(h) == length(fixed) == length(fixed_bits) ||
        throw(DimensionMismatch("bit update vectors differ"))
    rho64, beta64 = Float64(rho), Float64(beta)
    isfinite(rho64) && rho64 > 0 && isfinite(beta64) && beta64 >= 0 ||
        throw(ArgumentError("invalid surrogate coefficients"))
    changed = 0
    clipped = 0
    @inbounds for bit in 1:n
        if fixed[bit]
            b[bit] = Float64(fixed_bits[bit])
            continue
        end
        isfinite(b0[bit]) && isfinite(g[bit]) && isfinite(h[bit]) && h[bit] >= 0 ||
            error("nonfinite or invalid bit surrogate at bit $bit")
        consensus = 0.0
        edges = plan.variable_edges[bit]
        for edge in edges
            consensus += parity.z[edge] - parity.dual[edge]
        end
        denominator = rho64 * length(edges) - 2beta64 + h[bit]
        isfinite(denominator) && denominator > 0 ||
            error("nonpositive or nonfinite bit denominator at bit $bit")
        unclipped = (rho64 * consensus - g[bit] - beta64 + h[bit] * b0[bit]) / denominator
        isfinite(unclipped) || error("nonfinite bit proposal at bit $bit")
        value = clamp(unclipped, 0.0, 1.0)
        clipped += value != unclipped
        changed += value != b0[bit]
        b[bit] = value
    end
    (; changed_coordinates=changed, clipped_coordinates=clipped)
end

function majorized_bit_block!(problem, state::State, plan::Plan=prepare(problem);
                              config::Config=Config(), tolerance::Real=1e-8,
                              workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    _validate_bit_block_settings(tolerance, 0)
    _majorized_bit_block_validated!(problem, state, plan, config,
        tolerance, _workspace(problem, workspace))
end

function _majorized_bit_block_validated!(problem, state::State, plan::Plan,
                                        config::Config, tolerance::Real,
                                        work::Workspace)
    config.expected_variance_weight <= 1 || throw(ArgumentError(
        "majorized operator requires expected variance weight at most one"))
    bit_work = _bit_workspace_validated!(problem, state, work;
        config, borrow_buffers=true)
    before_evaluation = _objective_validated(problem, state, plan, config, true, work)
    initial_kkt = _ls_projected_coordinate_kkt(bit_work, problem, state, plan,
        config.rho, config.beta, work.diagonal)
    b0 = copy(state.b)
    gradient = -2.0 .* (bit_work.q .+ bit_work.Kx)
    curvature = majorizer(bit_work.K, work.variance_concavity, problem.fixed)
    changed = bit_update!(state.b, b0, gradient, curvature.h, plan, state.parity,
        problem.fixed, problem.fixed_bits; rho=config.rho, beta=config.beta)
    surrogate_change = 0.0
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
        problem.fixed[bit] && continue
        delta = state.b[bit] - b0[bit]
        surrogate_change += gradient[bit] * delta + 0.5 * curvature.h[bit] * delta^2
        surrogate_change += config.beta *
            (state.b[bit] * (1.0 - state.b[bit]) - b0[bit] * (1.0 - b0[bit]))
        for edge in plan.variable_edges[bit]
            old_residual = b0[bit] - state.parity.z[edge] + state.parity.dual[edge]
            new_residual = state.b[bit] - state.parity.z[edge] + state.parity.dual[edge]
            surrogate_change += 0.5 * config.rho * (new_residual^2 - old_residual^2)
        end
    end
    mul!(bit_work.Kx, bit_work.K, state.x)
    final_kkt = _ls_projected_coordinate_kkt(bit_work, problem, state, plan,
        config.rho, config.beta, work.diagonal)
    after_evaluation = _objective_validated(problem, state, plan, config, true, work)
    before, after = before_evaluation.loss, after_evaluation.loss
    surrogate_after = before + surrogate_change
    surrogate_descent = _block_nonincrease(before, surrogate_after)
    majorization = _block_nonincrease(surrogate_after, after)
    actual_descent = _block_nonincrease(before, after)
    certificate_passed = surrogate_descent.passed && majorization.passed && actual_descent.passed
    (; before, after, surrogate_after, surrogate_descent, majorization,
       actual_descent, certificate_passed, initial_kkt, final_kkt,
       converged=final_kkt.maximum_projected_residual <= tolerance,
       tolerance=Float64(tolerance), total_changed_coordinates=changed.changed_coordinates,
       clipped_coordinates=changed.clipped_coordinates,
       before_terms=before_evaluation.terms, after_terms=after_evaluation.terms,
       conditional_bit_minimization=false, bit_kkt_gate=false, bit_updates=1)
end

"""
Return the exact ridge solution for one received row.

This allocation-friendly reference helper is retained for tests; the channel
block evaluates the same closed form directly in its preallocated loops:

    argmin_c (|x^T c-y|^2 + lambda*||c-c0||^2)/variance.

The result is

    c0 + conj(x)*(y-x^T*c0)/(||x||^2 + lambda).
"""
function _ridge_row_solution(x, y, c0, variance::Real, lambda::Real)
    length(x) == length(c0) || throw(DimensionMismatch(
        "row symbols and channel anchor differ"))
    all(isfinite, x) && all(isfinite, c0) && isfinite(y) ||
        throw(ArgumentError("finite row data required"))
    isfinite(variance) && variance > 0 || throw(ArgumentError(
        "row variance must be finite and positive"))
    isfinite(lambda) && lambda > 0 || throw(ArgumentError(
        "row anchor lambda must be finite and positive"))
    anchor_prediction = zero(ComplexF64)
    symbol_energy = 0.0
    @inbounds for index in eachindex(x, c0)
        symbol_value = ComplexF64(x[index])
        anchor_prediction += symbol_value * ComplexF64(c0[index])
        symbol_energy += abs2(symbol_value)
    end
    correction = (ComplexF64(y) - anchor_prediction) /
        (symbol_energy + Float64(lambda))
    solution = Vector{ComplexF64}(undef, length(x))
    @inbounds for index in eachindex(x, c0)
        solution[index] = ComplexF64(c0[index]) +
            conj(ComplexF64(x[index])) * correction
    end
    solution
end

function _ridge_row_solution(x::Number, y::Number, c0::Number,
                             variance::Real, lambda::Real)
    only(_ridge_row_solution(ComplexF64[x], y, ComplexF64[c0],
        variance, lambda))
end

"""
Minimize the complete channel block exactly with the soft bits fixed.

Every stored coefficient is first reset to `C0`, which is the minimizer for
inactive padding under the literal full-array Frobenius anchor. For a valid
row, the expected-symbol variance supplies a diagonal addition to the channel
normal matrix. The remaining data-fit matrix has rank one, so the exact
diagonal-plus-rank-one solution uses the reusable symbol buffers. No sparse
factorization is needed because this objective contains neither frequency
smoothness nor cross-symbol temporal coupling.
"""
function channel_update!(problem, state::State;
                         config::Config=Config(),
                         kkt_tolerance::Real=1e-10,
                         workspace=nothing)
    _validate(config)
    _validate_problem(problem)
    size(state.C) == size(problem.C0) || throw(DimensionMismatch(
        "state channel shape differs from the problem"))
    _validate_bit_mapping(problem, state)
    _validate_channel_tolerance(kkt_tolerance)
    work = _workspace(problem, workspace)
    _channel_update_validated!(problem, state, config,
        kkt_tolerance, work)
end

function _channel_update_validated!(problem, state::State,
                                    config::Config,
                                    kkt_tolerance::Real,
                                    workspace::Workspace)
    copyto!(state.C, problem.C0)
    solved_variables = 0
    maximum_absolute_kkt = 0.0
    maximum_relative_kkt = 0.0
    symbol_kkt = NamedTuple[]

    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            workspace.symbols[symbol], local_problem, state.x)
        variance = Float64(problem.variances[symbol])
        symbol_residual_squared = 0.0
        symbol_rhs_squared = 0.0
        symbol_variables = 0

        for carrier in local_problem.active
            anchor_prediction = zero(ComplexF64)
            symbol_energy = 0.0
            row_variables = 0
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                row_symbol = symbols[neighbor]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(row_symbol) : 0.0
                diagonal = config.lambda +
                    config.expected_variance_weight * symbol_variance
                base = config.lambda / diagonal *
                    problem.C0[response_slot, carrier, symbol]
                anchor_prediction += row_symbol * base
                symbol_energy += abs2(row_symbol) / diagonal
                row_variables += 1
            end
            row_variables == 0 && continue
            observation = problem.y[carrier, symbol]
            correction = (observation - anchor_prediction) /
                (1.0 + symbol_energy)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                row_symbol = symbols[neighbor]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(row_symbol) : 0.0
                diagonal = config.lambda +
                    config.expected_variance_weight * symbol_variance
                state.C[response_slot, carrier, symbol] =
                    (config.lambda *
                        problem.C0[response_slot, carrier, symbol] +
                        conj(row_symbol) * correction) / diagonal
            end

            prediction = anchor_prediction + symbol_energy * correction
            row_residual = prediction - observation
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                row_symbol = symbols[neighbor]
                anchor = problem.C0[response_slot, carrier, symbol]
                solution = state.C[response_slot, carrier, symbol]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(row_symbol) : 0.0
                normal_residual = conj(row_symbol) * row_residual /
                    variance + config.lambda * (solution - anchor) / variance +
                    config.expected_variance_weight * symbol_variance *
                        solution / variance
                rhs = conj(row_symbol) * observation / variance +
                    config.lambda * anchor / variance
                symbol_residual_squared += abs2(normal_residual)
                symbol_rhs_squared += abs2(rhs)
            end
            symbol_variables += row_variables
        end

        absolute_kkt = sqrt(symbol_residual_squared)
        rhs_norm = sqrt(symbol_rhs_squared)
        relative_kkt = absolute_kkt / max(1.0, rhs_norm)
        isfinite(relative_kkt) || error(
            "nonfinite channel normal-equation residual")
        maximum_absolute_kkt = max(maximum_absolute_kkt, absolute_kkt)
        maximum_relative_kkt = max(maximum_relative_kkt, relative_kkt)
        solved_variables += symbol_variables
        push!(symbol_kkt, (; symbol, variables=symbol_variables,
            absolute_residual=absolute_kkt,
            relative_residual=relative_kkt, rhs_norm))
    end

    (; solved_variables, maximum_absolute_kkt, maximum_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt, solver=:rowwise_closed_form_ridge,
       conditional_exact=true, full_array_anchor=true)
end

function consensus_update!(problem, state::State,
                           plan::Plan=prepare(problem);
                           config::Config=Config())
    _validate(config)
    _validate_state(problem, state, plan)
    _consensus_update_validated!(problem, state, plan, config)
end

function _consensus_update_validated!(problem, state::State, plan::Plan,
                                      config::Config)
    Coordinate.consensus_update!(problem, state, plan;
        config=_coordinate_config(config))
end

function _consensus_term(state::State, plan::Plan, config::Config)
    consensus = 0.0
    @inbounds for edge in eachindex(plan.parity.variables)
        bit = plan.parity.variables[edge]
        residual = state.b[bit] - state.parity.z[edge] +
            state.parity.dual[edge]
        consensus += 0.5 * config.rho * residual^2
    end
    consensus
end

function _with_current_consensus(evaluation, state::State, plan::Plan,
                                 config::Config)
    consensus = _consensus_term(state, plan, config)
    terms = merge(evaluation.terms, (; consensus))
    (; loss=terms.physical + terms.expected_variance + terms.anchor +
        terms.binary + consensus, terms)
end

@inline function _block_nonincrease(before::Real, after::Real)
    tolerance = 1e-10 * max(1.0, abs(Float64(before)))
    finite = isfinite(before) && isfinite(after)
    (; passed=finite && after <= before + tolerance,
       finite, tolerance, change=Float64(after - before))
end

function _bit_failure_reason(bit, monotonicity)
    !monotonicity.finite && return :bit_objective_nonfinite
    !bit.surrogate_descent.passed && return :bit_surrogate_increase
    !bit.majorization.passed && return :bit_majorization_violation
    :bit_objective_increase
end

function _channel_failure_reason(channel, monotonicity)
    !monotonicity.finite && return :channel_objective_nonfinite
    !channel.stationarity_passed && !monotonicity.passed &&
        return :channel_kkt_and_monotonicity_not_met
    !channel.stationarity_passed && return :channel_relative_kkt_not_met
    :channel_objective_increase
end

function _fixed_bits_valid(problem, word)
    @inbounds for bit in eachindex(word)
        if problem.fixed[bit] && word[bit] != problem.fixed_bits[bit]
            return false
        end
    end
    true
end


function _hard_word_owned(problem, state::State)
    word = falses(problem.nbits)
    @inbounds for bit in eachindex(word)
        word[bit] = problem.fixed[bit] ? problem.fixed_bits[bit] :
            state.b[bit] >= 0.5
    end
    word
end

"""
Perform one experimental block-coordinate ADMM update in the order
`b -> C -> (z,u)`.  The bit block is one simultaneous majorized update;
only the channel block is conditionally exact to its supplied tolerance.
The legacy cyclic settings are recorded for compatibility but do not govern
this bit operator. This does not make the joint bilinear
problem convex and does not supply a global convergence guarantee.
"""
function step!(problem, state::State, plan::Plan=prepare(problem);
               config::Config=Config(),
               bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
               workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    _validate_bit_block_settings(bit_kkt_tolerance, bit_max_sweeps)
    _validate_channel_tolerance(channel_kkt_tolerance)
    work = _workspace(problem, workspace)
    _step_validated!(problem, state, plan, config, bit_kkt_tolerance,
        bit_max_sweeps, channel_kkt_tolerance, work)
end

function _step_validated!(problem, state::State, plan::Plan,
                          config::Config,
                          bit_kkt_tolerance::Real,
                          bit_max_sweeps::Integer,
                          channel_kkt_tolerance::Real,
                          work::Workspace)
    attempt = state.steps + 1

    bit = _majorized_bit_block_validated!(problem, state, plan, config,
        bit_kkt_tolerance, work)
    before_b = bit.before
    after_b = bit.after
    bit_monotonicity = _block_nonincrease(before_b, after_b)
    bit_trace = (; attempt, completed=false, completed_update=nothing,
        stopped_after=:bit_block, channel_ran=false, consensus_ran=false,
        before_b, after_b,
        before_b_terms=bit.before_terms,
        after_b_terms=bit.after_terms,
        bit_monotonicity_tolerance=bit_monotonicity.tolerance,
        bit_monotonicity_passed=bit_monotonicity.passed,
        bit_objective_change=bit_monotonicity.change,
        bit_operator=:simultaneous_gershgorin_majorized,
        bit_updates=1, bit_sweeps=0, bit_sweep_budget=0,
        conditional_bit_minimization=false, bit_kkt_gate=false,
        bit_kkt_tolerance=bit.tolerance,
        bit_kkt_converged=bit.converged,
        bit_initial_kkt=bit.initial_kkt,
        bit_final_kkt=bit.final_kkt,
        bit_changed_coordinates=bit.total_changed_coordinates,
        bit_surrogate_after=bit.surrogate_after,
        bit_surrogate_descent=bit.surrogate_descent,
        bit_majorization=bit.majorization,
        bit_certificate_passed=bit.certificate_passed,
        bit_majorant_gap=bit.surrogate_after - bit.after)
    if !bit.certificate_passed || !bit_monotonicity.passed
        return merge(bit_trace, (;
            numerical_status=:failed,
            numerical_reason=_bit_failure_reason(bit, bit_monotonicity)))
    end

    before_C = after_b
    channel = _channel_update_validated!(problem, state, config,
        channel_kkt_tolerance, work)
    after_C_evaluation = _objective_validated(
        problem, state, plan, config, true, work)
    after_C = after_C_evaluation.loss
    channel_monotonicity = _block_nonincrease(before_C, after_C)
    channel_trace = (; channel_ran=true, before_C, after_C,
        before_C_terms=bit.after_terms,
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

    consensus = _consensus_update_validated!(problem, state, plan, config)
    state.steps += 1
    after_update_evaluation = _with_current_consensus(
        after_C_evaluation, state, plan, config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed, numerical_reason=:complete_update_passed),
        consensus)
end

"""
Run a bounded number of experimental least-squares parity-ADMM updates.

`accept_word` is consulted only after a complete update whose thresholded word
has zero syndrome and valid fixed coordinates.  Such acceptance is separate
from continuous ADMM feasibility, convergence, stationarity, or proof that the
relaxed endpoint is binary.
"""
function solve(problem, initial_C, initial_b;
               plan::Plan=prepare(problem), config::Config=Config(),
               iterations::Integer=DEFAULT_MAX_UPDATES,
               bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               workspace=nothing)
    _validate(config)
    _validate_problem(problem)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    _validate_bit_block_settings(bit_kkt_tolerance, bit_max_sweeps)
    _validate_channel_tolerance(channel_kkt_tolerance)
    state = initialize(problem, initial_C, initial_b; plan)
    work = _workspace(problem, workspace)
    traces = NamedTuple[]
    sizehint!(traces, min(Int(iterations), 1024))
    accepted = false
    first_accepted_iteration = nothing
    acceptance_checks = 0
    numerical_status = :passed
    numerical_reason = :all_completed_updates_passed
    numerical_failure_update = nothing
    termination_reason = :iteration_budget_exhausted

    for iteration in 1:Int(iterations)
        update = _step_validated!(problem, state, plan, config,
            bit_kkt_tolerance, bit_max_sweeps,
            channel_kkt_tolerance, work)
        push!(traces, update)
        if !update.completed
            numerical_status = :failed
            numerical_reason = update.numerical_reason
            numerical_failure_update = iteration
            termination_reason = :numerical_failure
            accepted = false
            break
        end
        word = _hard_word_owned(problem, state)
        valid = syndrome_weight(plan, word) == 0 &&
            _fixed_bits_valid(problem, word)
        candidate_accepted = false
        if valid
            acceptance_checks += 1
            candidate_accepted = Bool(accept_word(word))
        end
        if candidate_accepted
            accepted = true
            first_accepted_iteration === nothing &&
                (first_accepted_iteration = iteration)
            if early_stop_on_accepted
                termination_reason = :crc_accepted
                break
            end
        end
    end

    word = _hard_word_owned(problem, state)
    syndrome = syndrome_weight(plan, word)
    known_bits_valid = _fixed_bits_valid(problem, word)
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

    trace = (;
        algorithm=:expected_quadratic_majorized_parity_admm,
        formulation=:experimental_route3_majorized_bit_operator,
        convergence_class=:nonconvex_block_coordinate_admm,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true,
        parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=:rowwise_closed_form_ridge,
        conditional_channel_minimization=true,
        bit_operator=:simultaneous_gershgorin_majorized,
        conditional_bit_minimization=false, bit_kkt_gate=false,
        bit_updates_per_outer=1,
        full_array_anchor=true,
        variance_scaled_anchor=true,
        lambda=config.lambda, beta=config.beta, rho=config.rho,
        expected_variance_weight=config.expected_variance_weight,
        channel_smoothness_weight=0.0,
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

end # module LeastSquaresParityADMM
