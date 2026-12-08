module DRootSingleSweepApprox

using LinearAlgebra
using SparseArrays

include(joinpath(@__DIR__, "..", "jade_awgn", "bethe_cccp.jl"))
include(joinpath(@__DIR__, "..", "jade_red12", "bethe_cccp_conditioning.jl"))
include(joinpath(@__DIR__, "..", "jade_red12", "bethe_cccp_physical.jl"))

const BC = BetheCCCP
const Conditioning = BetheCCCPConditioning
const Physical = BetheCCCPPhysical

export ATTEMPT_ID, DRootSweepState, DRootJointWorkspace,
       initialize_droot_state, initialize_conditioned_droot_state,
       initialize_droot_joint_workspace, prepare_droot_field!,
       droot_coordinate_sweep!, droot_outer_update!,
       droot_joint_outer_update!, tangent_consistency_residual!

const ATTEMPT_ID = "R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001"

"""Persistent state for the one-sweep Route-3 approximation."""
mutable struct DRootSweepState
    graph::BC.BetheGraph
    belief_llr::Vector{Float64}
    next_belief_llr::Vector{Float64}
    means::Vector{Float64}
    next_means::Vector{Float64}
    multipliers::Vector{Float64}
    coordinate::BC.CoordinateWorkspace
    physical_llr::Vector{Float64}
    base_field::Vector{Float64}
    curvature_diagonal::Vector{Float64}
    km::Vector{Float64}
    completed_sweeps::Int
    multiplier_initializations::Int
    multiplier_resets::Int
end

function initialize_droot_state(graph::BC.BetheGraph;
                                belief_llr=zeros(graph.n),
                                multipliers=zeros(length(graph.edge_bits)))
    length(belief_llr) == graph.n || throw(DimensionMismatch("belief LLR length"))
    length(multipliers) == length(graph.edge_bits) ||
        throw(DimensionMismatch("multiplier length"))
    beliefs = Float64.(belief_llr)
    lambda = Float64.(multipliers)
    all(isfinite, beliefs) && all(isfinite, lambda) ||
        throw(ArgumentError("finite initial state required"))
    means = tanh.(beliefs ./ 2)
    DRootSweepState(graph, beliefs, similar(beliefs), means, similar(means),
        lambda, BC.CoordinateWorkspace(graph, lambda), zeros(graph.n),
        zeros(graph.n), zeros(graph.n), zeros(graph.n), 0, 1, 0)
end

function initialize_conditioned_droot_state(conditioned::Conditioning.ConditionedChecks;
                                            kwargs...)
    isempty(conditioned.checks) &&
        throw(ArgumentError("at least one conditioned check is required"))
    graph = BC.prepare_bethe_cccp(conditioned.checks,
        length(conditioned.free_indices); parity_signs=conditioned.check_signs)
    initialize_droot_state(graph; kwargs...)
end

@inline function _validate_energy_dimensions(state::DRootSweepState, q, K)
    length(q) == state.graph.n || throw(DimensionMismatch("physical linear field"))
    size(K) == (state.graph.n, state.graph.n) ||
        throw(DimensionMismatch("physical coupling matrix"))
    nothing
end

function _absolute_row_sums!(result, K::SparseMatrixCSC)
    fill!(result, 0.0)
    rows = rowvals(K)
    values = nonzeros(K)
    @inbounds for column in axes(K, 2), position in nzrange(K, column)
        result[rows[position]] += abs(values[position])
    end
    result
end

function _absolute_row_sums!(result, K::AbstractMatrix)
    @inbounds for row in axes(K, 1)
        total = 0.0
        for column in axes(K, 2)
            total += abs(K[row, column])
        end
        result[row] = total
    end
    result
end

"""
Build the retained CCCP tangent field without allocating a new state vector.

The returned base field obeys
`2h_i = L_i^t + d_i B_i^t + 2D_ii m_i^t`, where
`L^t = -2q - 2K*m^t`.
"""
function prepare_droot_field!(state::DRootSweepState, q, K)
    _validate_energy_dimensions(state, q, K)
    all(isfinite, q) || throw(ArgumentError("finite physical field required"))
    _absolute_row_sums!(state.curvature_diagonal, K)
    mul!(state.km, K, state.means)
    @inbounds for bit in 1:state.graph.n
        physical = -2Float64(q[bit]) - 2state.km[bit]
        state.physical_llr[bit] = physical
        state.base_field[bit] = physical/2 +
            state.graph.degrees[bit]*state.belief_llr[bit]/2 +
            state.curvature_diagonal[bit]*state.means[bit]
    end
    all(isfinite, state.base_field) ||
        throw(ArgumentError("nonfinite D-root tangent field"))
    state.base_field
end

"""
Perform exactly one cyclic D-root sweep and persist every equality multiplier.

No exact-tangent feasibility or objective-decrease decision is made here.
"""
function droot_coordinate_sweep!(state::DRootSweepState; deadline=Inf)
    graph = state.graph
    coordinate = state.coordinate
    root_iterations = 0
    check_messages = 0
    max_theta_change = 0.0
    @inbounds for bit in 1:graph.n
        if bit % 256 == 0 && time() >= deadline
            return (; completed=false, root_iterations, check_messages,
                max_theta_change, committed=false)
        end
        edges = coordinate.bit_edges[bit]
        sum_messages = 0.0
        for edge in edges
            message = BC.coordinate_check_message(coordinate, graph, edge)
            coordinate.edge_messages[edge] = message
            sum_messages += message
            check_messages += 1
        end
        root = BC.coordinate_bit_root(
            2state.base_field[bit] + sum_messages,
            length(edges), state.curvature_diagonal[bit])
        root_iterations += root.iterations
        belief = root.belief
        state.next_belief_llr[bit] = belief
        state.next_means[bit] = tanh(belief/2)
        for edge in edges
            message = coordinate.edge_messages[edge]
            theta = belief - message
            max_theta_change = max(max_theta_change,
                abs(theta-coordinate.theta[edge]))
            state.multipliers[edge] = -theta/2
            BC.update_coordinate_edge!(coordinate, edge, theta)
        end
    end
    state.belief_llr, state.next_belief_llr =
        state.next_belief_llr, state.belief_llr
    state.means, state.next_means = state.next_means, state.means
    state.completed_sweeps += 1
    (; completed=true, root_iterations, check_messages, max_theta_change,
       committed=true)
end

"""Build one physical tangent, perform one sweep, and commit its bit state."""
function droot_outer_update!(state::DRootSweepState, q, K; deadline=Inf)
    prepare_droot_field!(state, q, K)
    sweep = droot_coordinate_sweep!(state; deadline)
    merge(sweep, (; outer_update=state.completed_sweeps,
        multiplier_initializations=state.multiplier_initializations,
        multiplier_resets=state.multiplier_resets))
end

"""
Diagnostic only: measure the final marginal disagreement for the most recent
tangent.  The one-sweep schedule never uses this value as an acceptance gate.
"""
function tangent_consistency_residual!(state::DRootSweepState)
    diagnostic = BC.coordinate_gradient_norm!(state.multipliers,
        state.base_field, state.graph, state.curvature_diagonal,
        state.coordinate)
    diagnostic.residual
end

mutable struct DRootJointWorkspace{T}
    conditioned::Conditioning.ConditionedChecks
    sweep::DRootSweepState
    C::T
    fixed_means::Vector{Float64}
    full_means::Vector{Float64}
    outer_updates::Int
end

function initialize_droot_joint_workspace(problem,
        conditioned::Conditioning.ConditionedChecks)
    length(conditioned.free_indices) > 0 ||
        throw(ArgumentError("joint approximation requires free bits"))
    conditioned.n == problem.nbits || throw(DimensionMismatch("conditioned bit count"))
    sweep = initialize_conditioned_droot_state(conditioned)
    fixed_means = 1.0 .- 2.0 .* conditioned.fixed_bits
    full_means = copy(fixed_means)
    DRootJointWorkspace(conditioned, sweep, copy(problem.C0), fixed_means,
        full_means, 0)
end

function initialize_droot_joint_workspace(problem)
    conditioned = Conditioning.condition_checks(problem.code.check_vars,
        problem.nbits, problem.fixed, problem.fixed_bits)
    initialize_droot_joint_workspace(problem, conditioned)
end

function _reconstruct_means!(workspace::DRootJointWorkspace)
    copyto!(workspace.full_means, workspace.fixed_means)
    @inbounds for free in eachindex(workspace.conditioned.free_indices)
        workspace.full_means[workspace.conditioned.free_indices[free]] =
            workspace.sweep.means[free]
    end
    workspace.full_means
end

"""
Execute one approximate joint update: fixed-noise independent-QPSK field,
one D-root sweep, then one analytical channel step.

The bit sweep is intentionally not rolled back or accepted by an exact Bethe
bound.  A failed channel line search terminates the caller's schedule.
"""
function droot_joint_outer_update!(workspace::DRootJointWorkspace, problem;
                                   deadline=Inf)
    time() >= deadline && return (; completed=false, status=:time_limit,
        sweep=nothing, channel=nothing, outer_update=workspace.outer_updates)
    energy = Physical.bit_quadratic(problem, workspace.C,
        workspace.conditioned.free_indices, workspace.fixed_means)
    sweep = droot_outer_update!(workspace.sweep, energy.q, energy.K; deadline)
    sweep.completed || return (; completed=false, status=:time_limit,
        sweep, channel=nothing, outer_update=workspace.outer_updates)
    means = _reconstruct_means!(workspace)
    channel = Physical.channel_step(problem, workspace.C, means; deadline)
    channel.accepted || return (; completed=false, status=channel.status,
        sweep, channel, outer_update=workspace.outer_updates)
    workspace.C = channel.C
    workspace.outer_updates += 1
    (; completed=true, status=:updated, sweep, channel,
       outer_update=workspace.outer_updates,
       physical_likelihood="independent-symbol expected squared error; fixed noise variance",
       covariance_model="independent QPSK symbol beliefs",
       exact_inner_consistency_required=false,
       monotone_bethe_bound_required=false,
       audited_decoder_calls=0)
end

end # module

