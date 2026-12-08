# Opt-in hot kernels for the exact analytic Newton--PCG solver.  This file is
# deliberately not included by bethe_cccp.jl: tests and diagnostics load it
# explicitly while the retained solver is being changed elsewhere.

"""
Edge-aligned storage for the exact analytic dual Hessian.

The common nonzero-field check covariance is represented as a diagonal plus
one signed rank-one term.  Every hot vector therefore has Tanner-edge length,
so a check is one contiguous range rather than a separately allocated Julia
object.  Dense matrices remain preallocated as an exact fallback for a check
containing a zero field or an unsafe Sherman--Morrison denominator.
"""
mutable struct FlatAnalyticDualHessianWorkspace
    bit_variances::Vector{Float64}
    bit_sums::Vector{Float64}
    covariance_diagonals::Vector{Float64}
    diagonal_corrections::Vector{Float64}
    rank_vectors::Vector{Float64}
    inverse_diagonals::Vector{Float64}
    scaled_vectors::Vector{Float64}
    rank_signs::Vector{Int8}
    structured::BitVector
    preconditioner_denominators::Vector{Float64}
    dense_preconditioner::BitVector
    dense_covariances::Vector{Matrix{Float64}}
    preconditioners::Vector{Cholesky{Float64,Matrix{Float64}}}
    shift::Float64
end

function FlatAnalyticDualHessianWorkspace(graph::BetheGraph)
    dimensions = diff(graph.edge_offsets)
    edge_count = length(graph.edge_bits)
    dense_covariances = [zeros(d,d) for d in dimensions]
    preconditioners = [cholesky(Matrix{Float64}(I,d,d)) for d in dimensions]
    FlatAnalyticDualHessianWorkspace(
        zeros(graph.n),zeros(graph.n),zeros(edge_count),zeros(edge_count),
        zeros(edge_count),zeros(edge_count),zeros(edge_count),
        ones(Int8,length(dimensions)),falses(length(dimensions)),
        ones(length(dimensions)),falses(length(dimensions)),
        dense_covariances,preconditioners,0.0)
end

"""Reusable vectors for one exact Newton--PCG linear solve."""
mutable struct FlatNewtonPCGWorkspace
    direction::Vector{Float64}
    residual::Vector{Float64}
    preconditioned::Vector{Float64}
    search::Vector{Float64}
    product::Vector{Float64}
end

function FlatNewtonPCGWorkspace(graph::BetheGraph)
    edge_count = length(graph.edge_bits)
    FlatNewtonPCGWorkspace(zeros(edge_count),zeros(edge_count),zeros(edge_count),
                           zeros(edge_count),zeros(edge_count))
end

struct FlatAnalyticKernelCache
    graph::BetheGraph
    hessian::FlatAnalyticDualHessianWorkspace
    pcg::FlatNewtonPCGWorkspace
end

FlatAnalyticKernelCache(graph::BetheGraph) = FlatAnalyticKernelCache(
    graph,FlatAnalyticDualHessianWorkspace(graph),FlatNewtonPCGWorkspace(graph))

@inline function _flat_check_last_edge(graph::BetheGraph,check::Int)
    graph.edge_offsets[check+1]-1
end

function _materialize_flat_check_covariance!(destination,
                                             h::FlatAnalyticDualHessianWorkspace,
                                             graph::BetheGraph,check::Int)
    first_edge = graph.edge_offsets[check]
    last_edge = _flat_check_last_edge(graph,check)
    degree = last_edge-first_edge+1
    size(destination) == (degree,degree) ||
        throw(DimensionMismatch("check covariance destination"))
    if h.structured[check]
        rank_sign = Int(h.rank_signs[check])
        @inbounds for column in 1:degree
            column_edge = first_edge+column-1
            column_rank = h.rank_vectors[column_edge]
            for row in 1:degree
                row_edge = first_edge+row-1
                destination[row,column] = rank_sign*
                    h.rank_vectors[row_edge]*column_rank
            end
            destination[column,column] += h.diagonal_corrections[column_edge]
        end
    else
        copyto!(destination,h.dense_covariances[check])
    end
    destination
end

function materialize_flat_check_covariance!(destination,
                                            h::FlatAnalyticDualHessianWorkspace,
                                            graph::BetheGraph,check::Int)
    1 <= check < length(graph.edge_offsets) || throw(BoundsError(graph.checks,check))
    _materialize_flat_check_covariance!(destination,h,graph,check)
end

"""
Build the unchanged exact analytic Hessian and its block preconditioner.

Compared with `update_analytic_dual_hessian!`, the structured path neither
clears nor fills a dense covariance matrix.  Its leaf scratch, diagonal,
rank-one, and Sherman--Morrison arrays are contiguous Tanner-edge buffers.
"""
function update_flat_analytic_dual_hessian!(h::FlatAnalyticDualHessianWorkspace,
                                            workspace::DualWorkspace,
                                            graph::BetheGraph,
                                            coordinate::CoordinateWorkspace)
    @inbounds for bit in 1:graph.n
        variance = 4exp(workspace.log_plus[bit]+workspace.log_minus[bit])
        diagonal = workspace.bit_diagonal[bit]
        h.bit_variances[bit] = diagonal == 0 ? variance :
            variance/(1+diagonal*variance)
    end

    largest_diagonal = 0.0
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        degree = last_edge-first_edge+1
        parity = Int(graph.parity_signs[check])
        aggregate = coordinate.trees[check][1]
        h.structured[check] = false
        h.dense_preconditioner[check] = false

        for edge in first_edge:last_edge
            variance = stable_variance_from_mean(workspace.check_means[edge])
            h.covariance_diagonals[edge] = variance
            h.diagonal_corrections[edge] = variance
            h.rank_vectors[edge] = 0.0
        end

        if aggregate.zeros == 0
            S = aggregate_phi_sum(aggregate)
            signed_product = parity*Int(aggregate.sign)
            log_scale = log_check_scale_ratio(S,signed_product)
            h.rank_signs[check] = Int8(signed_product)
            h.structured[check] = true

            # inverse_diagonals and scaled_vectors are leaf scratch here.  The
            # preconditioner pass below overwrites both arrays in place.
            for edge in first_edge:last_edge
                theta = coordinate.theta[edge]
                h.inverse_diagonals[edge] = leaf_log_weight(theta,aggregate)
                h.scaled_vectors[edge] =
                    log_hyperbolic_sinc(exp(log_phi_abs(abs(theta))))
                log_magnitude = LOG_TWO-S/2+log_scale+
                    h.inverse_diagonals[edge]+h.scaled_vectors[edge]
                magnitude = exp(log_magnitude)
                isfinite(magnitude) || return false
                h.rank_vectors[edge] = copysign(magnitude,theta)
            end

            for edge in first_edge:last_edge
                log_weight = h.inverse_diagonals[edge]
                excluded = excluded_aggregate(coordinate,graph,edge)
                log_rest_weight = ((excluded.max_logphi-aggregate.max_logphi)+
                    log(excluded.scaled_sum/aggregate.scaled_sum))
                log_variance = 2LOG_TWO-S+2log_scale+log_weight+
                    log_rest_weight+h.scaled_vectors[edge]+
                    log_hyperbolic_sinc(aggregate_phi_sum(excluded))
                variance = clamp(exp(log_variance),0.0,1.0)
                isfinite(variance) || return false
                h.covariance_diagonals[edge] = variance
                correction = variance-signed_product*h.rank_vectors[edge]^2
                isfinite(correction) || return false
                h.diagonal_corrections[edge] = correction
            end
        else
            covariance = h.dense_covariances[check]
            fill!(covariance,0.0)
            for position in 1:degree
                covariance[position,position] =
                    h.covariance_diagonals[first_edge+position-1]
            end
            for first_position in 1:(degree-1)
                for second_position in (first_position+1):degree
                    first_index = first_edge+first_position-1
                    second_index = first_edge+second_position-1
                    cavity = excluded_pair_aggregate(coordinate,graph,check,
                        first_position,second_position)
                    value = 0.0
                    if cavity.zeros == 0
                        magnitude = exp(-aggregate_phi_sum(cavity))*
                            unconstrained_spin_variance(coordinate.theta[first_index])*
                            unconstrained_spin_variance(coordinate.theta[second_index])
                        value = copysign(magnitude,parity*Int(cavity.sign))
                    end
                    covariance[first_position,second_position] = value
                    covariance[second_position,first_position] = value
                end
            end
        end

        for edge in first_edge:last_edge
            largest_diagonal = max(largest_diagonal,
                h.covariance_diagonals[edge]+
                h.bit_variances[graph.edge_bits[edge]])
        end
    end

    h.shift = max(1e-12,1e-10*largest_diagonal)
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        if h.structured[check]
            denominator = 1.0
            rank_sign = Int(h.rank_signs[check])
            valid = true
            for edge in first_edge:last_edge
                diagonal = h.diagonal_corrections[edge]+
                    h.bit_variances[graph.edge_bits[edge]]+h.shift
                if !(isfinite(diagonal) && diagonal > 0)
                    valid = false
                    break
                end
                inverse_diagonal = inv(diagonal)
                h.inverse_diagonals[edge] = inverse_diagonal
                scaled = inverse_diagonal*h.rank_vectors[edge]
                h.scaled_vectors[edge] = scaled
                denominator += rank_sign*h.rank_vectors[edge]*scaled
            end
            if valid && isfinite(denominator) && denominator > 64eps(Float64)
                h.preconditioner_denominators[check] = denominator
                continue
            end
            h.dense_preconditioner[check] = true
        end

        block = h.preconditioners[check].factors
        _materialize_flat_check_covariance!(block,h,graph,check)
        position = 0
        for edge in first_edge:last_edge
            position += 1
            block[position,position] +=
                h.bit_variances[graph.edge_bits[edge]]+h.shift
        end
        factor = cholesky!(Symmetric(block,:L);check=false)
        isposdef(factor) || return false
        h.preconditioners[check] = factor
    end
    true
end

function dual_hessian_product!(result,direction,graph::BetheGraph,
                               h::FlatAnalyticDualHessianWorkspace;
                               shifted::Bool=false)
    fill!(h.bit_sums,0.0)
    edge_bits = graph.edge_bits
    @inbounds for edge in eachindex(direction)
        h.bit_sums[edge_bits[edge]] += direction[edge]
    end
    @inbounds for edge in eachindex(direction)
        bit = edge_bits[edge]
        result[edge] = h.bit_variances[bit]*h.bit_sums[bit]
        shifted && (result[edge] += h.shift*direction[edge])
    end
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        if h.structured[check]
            rank_dot = 0.0
            for edge in first_edge:last_edge
                rank_dot += h.rank_vectors[edge]*direction[edge]
            end
            rank_sign = Int(h.rank_signs[check])
            for edge in first_edge:last_edge
                result[edge] += h.diagonal_corrections[edge]*direction[edge]+
                    rank_sign*h.rank_vectors[edge]*rank_dot
            end
        else
            covariance = h.dense_covariances[check]
            for column in axes(covariance,2)
                source = direction[first_edge+column-1]
                for row in axes(covariance,1)
                    result[first_edge+row-1] += covariance[row,column]*source
                end
            end
        end
    end
    result
end

function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
                                    h::FlatAnalyticDualHessianWorkspace)
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        if h.structured[check] && !h.dense_preconditioner[check]
            projection = 0.0
            for edge in first_edge:last_edge
                value = h.inverse_diagonals[edge]*residual[edge]
                result[edge] = value
                projection += h.rank_vectors[edge]*value
            end
            coefficient = Int(h.rank_signs[check])*projection/
                h.preconditioner_denominators[check]
            for edge in first_edge:last_edge
                result[edge] -= coefficient*h.scaled_vectors[edge]
            end
        else
            range = first_edge:last_edge
            copyto!(@view(result[range]),@view(residual[range]))
            ldiv!(h.preconditioners[check],@view(result[range]))
        end
    end
    result
end

function flat_pcg_newton_direction!(pcg::FlatNewtonPCGWorkspace,gradient,
                                    graph::BetheGraph,
                                    h::FlatAnalyticDualHessianWorkspace;
                                    deadline=Inf)
    pcg_newton_direction!(pcg.direction,gradient,graph,h,pcg.residual,
        pcg.preconditioned,pcg.search,pcg.product;deadline)
end

function flat_pcg_newton_direction!(cache::FlatAnalyticKernelCache,gradient;
                                    deadline=Inf)
    flat_pcg_newton_direction!(cache.pcg,gradient,cache.graph,cache.hessian;
                               deadline)
end

