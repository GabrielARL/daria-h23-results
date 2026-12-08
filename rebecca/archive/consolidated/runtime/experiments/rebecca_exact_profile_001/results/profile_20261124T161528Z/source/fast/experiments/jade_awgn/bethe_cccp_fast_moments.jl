# Exact safe-region parity moments for the REBECCA analytic Newton path.
#
# This file is intentionally not included by bethe_cccp.jl yet.  It is a
# separately testable implementation candidate and must be included inside the
# BetheCCCP module (Base.include(BetheCCCP, path)).  It changes only arithmetic:
# the objective, conditioned parity support, and returned moments are unchanged.

const FAST_MOMENT_MIN_ABS_T = 0x1.0p-20
const FAST_MOMENT_MIN_D = 0x1.0p-18
const FAST_MOMENT_MIN_COMPLEMENT = 0x1.0p-30

"""
Reusable storage for exact parity-factor moments.

The hot-path outputs are flat arrays indexed by Tanner edge.  A safe check has
covariance

    Diagonal(covariance_diagonal[edges]) +
    covariance_rank_sign[c] * r * r'

where `r = covariance_rank[edges]`.  An unsafe check is represented by its
dense block in the flat `dense_covariance` buffer.  `dense_offsets` maps a
check to that buffer.  No output is clipped.
"""
mutable struct FastParityMomentWorkspace
    tanh_half::Vector{Float64}
    complements::Vector{Float64}
    check_log_partitions::Vector{Float64}
    check_means::Vector{Float64}
    covariance_diagonal::Vector{Float64}
    covariance_rank::Vector{Float64}
    covariance_rank_signs::Vector{Int8}
    structured::BitVector
    dense_offsets::Vector{Int}
    dense_covariance::Vector{Float64}
    coordinate::CoordinateWorkspace
    safe_checks::Int
    fallback_checks::Int
end

function FastParityMomentWorkspace(graph::BetheGraph)
    edges = length(graph.edge_bits)
    dense_offsets = Vector{Int}(undef,length(graph.checks)+1)
    dense_offsets[1] = 1
    @inbounds for check in eachindex(graph.checks)
        degree = length(graph.checks[check])
        dense_offsets[check+1] = dense_offsets[check]+degree*degree
    end
    FastParityMomentWorkspace(
        zeros(edges),zeros(edges),zeros(length(graph.checks)),zeros(edges),
        zeros(edges),zeros(edges),zeros(Int8,length(graph.checks)),
        falses(length(graph.checks)),dense_offsets,
        zeros(dense_offsets[end]-1),CoordinateWorkspace(graph,zeros(edges)),0,0)
end

@inline function _fast_softplus(a::Float64)
    max(a,0.0)+log1p(exp(-abs(a)))
end

function _reset_coordinate_check_from_theta!(coordinate::CoordinateWorkspace,
                                             graph::BetheGraph,check::Int,
                                             theta)
    first_edge = graph.edge_offsets[check]
    degree = length(graph.checks[check])
    tree = coordinate.trees[check]
    base = coordinate.tree_bases[check]
    @inbounds for position in 1:degree
        edge = first_edge+position-1
        value = Float64(theta[edge])
        coordinate.theta[edge] = value
        tree[base+position-1] = check_leaf(value)
    end
    @inbounds for node in (base-1):-1:1
        tree[node] = combine_check_aggregate(tree[2node],tree[2node+1])
    end
    nothing
end

@inline function _dense_index(workspace::FastParityMomentWorkspace,check::Int,
                              row::Int,column::Int,degree::Int)
    workspace.dense_offsets[check]+(column-1)*degree+(row-1)
end

function _clear_dense_check!(workspace::FastParityMomentWorkspace,
                             check::Int)
    first = workspace.dense_offsets[check]
    last = workspace.dense_offsets[check+1]-1
    fill!(@view(workspace.dense_covariance[first:last]),0.0)
    nothing
end

# Retained log-semiring arithmetic, restricted to one unsafe check.  This is
# the per-check fallback used for zero/near-zero tanh fields, saturated tanh
# fields, or a parity denominator too close to zero for product arithmetic.
function _logsemiring_check_moments!(workspace::FastParityMomentWorkspace,
                                     graph::BetheGraph,check::Int,theta,
                                     reference)
    _reset_coordinate_check_from_theta!(workspace.coordinate,graph,check,theta)
    coordinate = workspace.coordinate
    first_edge = graph.edge_offsets[check]
    degree = length(graph.checks[check])
    parity = Int(graph.parity_signs[check])
    aggregate = coordinate.trees[check][1]
    workspace.check_log_partitions[check] = reference === nothing ?
        raw_check_log_partition(coordinate,graph,check) :
        centered_check_log_partition(coordinate,graph,check,reference)
    @inbounds for position in 1:degree
        edge = first_edge+position-1
        value = if aggregate.zeros == 0
            normalized_check_mean(coordinate.theta[edge],aggregate,parity)
        else
            message = coordinate_check_message(coordinate,graph,edge)
            coordinate.edge_messages[edge] = message
            tanh((coordinate.theta[edge]+message)/2)
        end
        workspace.check_means[edge] = value
        workspace.covariance_diagonal[edge] = 0.0
        workspace.covariance_rank[edge] = 0.0
    end
    workspace.covariance_rank_signs[check] = 0
    workspace.structured[check] = false
    _clear_dense_check!(workspace,check)

    @inbounds for position in 1:degree
        edge = first_edge+position-1
        mean = workspace.check_means[edge]
        workspace.dense_covariance[_dense_index(workspace,check,position,
                                                position,degree)] =
            stable_variance_from_mean(mean)
    end
    if aggregate.zeros == 0
        S = aggregate_phi_sum(aggregate)
        signed_product = parity*Int(aggregate.sign)
        log_scale = log_check_scale_ratio(S,signed_product)
        # Scratch is confined to the edge-flat primary buffers.  These values
        # are overwritten before this routine returns.
        @inbounds for position in 1:degree
            edge = first_edge+position-1
            field = coordinate.theta[edge]
            log_weight = leaf_log_weight(field,aggregate)
            sinc = log_hyperbolic_sinc(exp(log_phi_abs(abs(field))))
            log_magnitude = LOG_TWO-S/2+log_scale+log_weight+sinc
            magnitude = exp(log_magnitude)
            workspace.covariance_rank[edge] = copysign(magnitude,field)
            workspace.covariance_diagonal[edge] = log_weight
            coordinate.edge_messages[edge] = sinc
        end
        @inbounds for first_position in 1:(degree-1)
            first_index = first_edge+first_position-1
            for second_position in (first_position+1):degree
                second_index = first_edge+second_position-1
                value = signed_product*workspace.covariance_rank[first_index]*
                    workspace.covariance_rank[second_index]
                workspace.dense_covariance[_dense_index(workspace,check,
                    first_position,second_position,degree)] = value
                workspace.dense_covariance[_dense_index(workspace,check,
                    second_position,first_position,degree)] = value
            end
        end
        @inbounds for position in 1:degree
            edge = first_edge+position-1
            log_weight = workspace.covariance_diagonal[edge]
            excluded = excluded_aggregate(coordinate,graph,edge)
            log_rest_weight = (excluded.max_logphi-aggregate.max_logphi)+
                log(excluded.scaled_sum/aggregate.scaled_sum)
            log_variance = 2LOG_TWO-S+2log_scale+log_weight+log_rest_weight+
                coordinate.edge_messages[edge]+
                log_hyperbolic_sinc(aggregate_phi_sum(excluded))
            workspace.dense_covariance[_dense_index(workspace,check,position,
                position,degree)] = exp(log_variance)
            workspace.covariance_diagonal[edge] = 0.0
            workspace.covariance_rank[edge] = 0.0
        end
    else
        @inbounds for first_position in 1:(degree-1)
            first_edge_index = first_edge+first_position-1
            for second_position in (first_position+1):degree
                second_edge_index = first_edge+second_position-1
                cavity = excluded_pair_aggregate(coordinate,graph,check,
                                                 first_position,second_position)
                value = 0.0
                if cavity.zeros == 0
                    magnitude = exp(-aggregate_phi_sum(cavity))*
                        unconstrained_spin_variance(coordinate.theta[first_edge_index])*
                        unconstrained_spin_variance(coordinate.theta[second_edge_index])
                    value = copysign(magnitude,parity*Int(cavity.sign))
                end
                workspace.dense_covariance[_dense_index(workspace,check,
                    first_position,second_position,degree)] = value
                workspace.dense_covariance[_dense_index(workspace,check,
                    second_position,first_position,degree)] = value
            end
        end
    end
    nothing
end

@inline function _product_region_safe(t::Float64,complement::Float64)
    isfinite(t) && abs(t) >= FAST_MOMENT_MIN_ABS_T &&
        complement >= FAST_MOMENT_MIN_COMPLEMENT
end

"""
Compute exact log partitions, means, and covariances for every conditioned
parity check.

`theta[e]` is the variable-to-check LLR (`theta = -2lambda`).  The fast path
uses the identities

    Z_p = prod(2cosh(theta_i/2)) * (1 + p*prod(t_i)) / 2,
    m_i = (t_i + q/t_i)/(1+q),
    Cov_ij = q/(1+q)^2 * ((1-t_i^2)/t_i)*((1-t_j^2)/t_j),

where `t_i=tanh(theta_i/2)` and `q=p*prod(t_i)`.  Checks leave this path near
zero or saturated `t_i`, or when `1+q` is unsafe.  They then use the retained
log-semiring implementation.  No clipping is applied in the product path.
"""
function fast_parity_moments!(workspace::FastParityMomentWorkspace,theta,
                              graph::BetheGraph;reference=nothing)
    length(theta) == length(graph.edge_bits) || throw(DimensionMismatch("theta length"))
    reference === nothing || length(reference) == graph.n ||
        throw(DimensionMismatch("reference length"))
    workspace.safe_checks = 0
    workspace.fallback_checks = 0
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        degree = length(graph.checks[check])
        product = 1.0
        leading = 0.0
        safe = true
        for position in 1:degree
            edge = first_edge+position-1
            field = Float64(theta[edge])
            isfinite(field) || throw(ArgumentError("theta must be finite"))
            half = field/2
            t = tanh(half)
            complement = (1-t)*(1+t)
            workspace.tanh_half[edge] = t
            workspace.complements[edge] = complement
            product *= t
            if reference === nothing
                leading += logtwo_cosh(half)
            else
                r = reference[graph.edge_bits[edge]]
                (r == 1 || r == -1) ||
                    throw(ArgumentError("reference entries must be +/-1"))
                leading += _fast_softplus(-Float64(r)*field)
            end
            safe &= _product_region_safe(t,complement)
        end
        q = Int(graph.parity_signs[check])*product
        denominator = 1+q
        safe &= isfinite(product) && isfinite(denominator) &&
            denominator >= FAST_MOMENT_MIN_D
        if !safe
            workspace.fallback_checks += 1
            _logsemiring_check_moments!(workspace,graph,check,theta,reference)
            continue
        end

        workspace.safe_checks += 1
        workspace.structured[check] = true
        workspace.covariance_rank_signs[check] = q > 0 ? Int8(1) : Int8(-1)
        workspace.check_log_partitions[check] = leading-LOG_TWO+log1p(q)
        rank_scale = sqrt(abs(q))/denominator
        rank_sign = Int(workspace.covariance_rank_signs[check])
        for position in 1:degree
            edge = first_edge+position-1
            t = workspace.tanh_half[edge]
            complement = workspace.complements[edge]
            mean = (t+q/t)/denominator
            rank = rank_scale*(complement/t)
            variance = (1-mean)*(1+mean)
            workspace.check_means[edge] = mean
            workspace.covariance_rank[edge] = rank
            workspace.covariance_diagonal[edge] = variance-rank_sign*rank*rank
        end
    end
    workspace
end

"""Force the retained log-semiring path for every check (benchmark oracle)."""
function logsemiring_parity_moments!(workspace::FastParityMomentWorkspace,theta,
                                     graph::BetheGraph;reference=nothing)
    length(theta) == length(graph.edge_bits) || throw(DimensionMismatch("theta length"))
    reference === nothing || length(reference) == graph.n ||
        throw(DimensionMismatch("reference length"))
    workspace.safe_checks = 0
    workspace.fallback_checks = length(graph.checks)
    @inbounds for check in eachindex(graph.checks)
        _logsemiring_check_moments!(workspace,graph,check,theta,reference)
    end
    workspace
end

function _fast_analytic_dual_value_gradient!(gradient,lambda,base_field,
                                              graph::BetheGraph,
                                              dual::DualWorkspace,
                                              moments::FastParityMomentWorkspace,
                                              reference)
    length(lambda) == length(graph.edge_bits) ||
        throw(DimensionMismatch("multiplier length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    length(gradient) == length(lambda) || throw(DimensionMismatch("gradient length"))
    copyto!(dual.fields,base_field)
    @inbounds for edge in eachindex(lambda)
        multiplier = Float64(lambda[edge])
        isfinite(multiplier) || begin
            fill!(gradient,NaN)
            return Inf
        end
        dual.fields[graph.edge_bits[edge]] += multiplier
        # Reuse the retained coordinate theta vector as the flat input buffer.
        # Unsafe checks refresh only their own log-semiring tree from it.
        moments.coordinate.theta[edge] = -2multiplier
    end
    value = 0.0
    @inbounds for bit in 1:graph.n
        field = dual.fields[bit]
        diagonal = dual.bit_diagonal[bit]
        isfinite(field) || begin
            fill!(gradient,NaN)
            return Inf
        end
        response = diagonal == 0 ? (z=field,mean=tanh(field)) :
            quadratic_bit_response(field,diagonal)
        normalizer = logtwo_cosh(response.z)
        dual.means[bit] = response.mean
        dual.log_plus[bit] = response.z-normalizer
        dual.log_minus[bit] = -response.z-normalizer
        if reference === nothing
            value += normalizer+(diagonal/2)*response.mean^2
        else
            r = reference[bit]
            (r == 1 || r == -1) ||
                throw(ArgumentError("reference entries must be +/-1"))
            a = -2Float64(r)*response.z
            opposite_probability = a >= 0 ? inv(1+exp(-a)) : exp(a)/(1+exp(a))
            value += _fast_softplus(a)+
                (diagonal*opposite_probability)*(2opposite_probability)
        end
    end
    fast_parity_moments!(moments,moments.coordinate.theta,graph;reference)
    @inbounds for check in eachindex(graph.checks)
        value += moments.check_log_partitions[check]
        first_edge = graph.edge_offsets[check]
        degree = length(graph.checks[check])
        for position in 1:degree
            edge = first_edge+position-1
            check_mean = moments.check_means[edge]
            dual.check_means[edge] = check_mean
            gradient[edge] = dual.means[graph.edge_bits[edge]]-check_mean
        end
    end
    value
end

"""Ordinary exact dual value/gradient using the safe product moment kernel."""
function fast_analytic_dual_value_gradient!(gradient,lambda,base_field,
                                             graph::BetheGraph,
                                             dual::DualWorkspace,
                                             moments::FastParityMomentWorkspace)
    _fast_analytic_dual_value_gradient!(gradient,lambda,base_field,graph,dual,
                                        moments,nothing)
end

"""Centered exact dual value/gradient using the safe product moment kernel."""
function fast_analytic_centered_dual_value_gradient!(gradient,lambda,base_field,
                                                      graph::BetheGraph,
                                                      dual::DualWorkspace,
                                                      moments::FastParityMomentWorkspace,
                                                      reference)
    _fast_analytic_dual_value_gradient!(gradient,lambda,base_field,graph,dual,
                                        moments,reference)
end

"""Materialize one exact covariance block into a caller-owned matrix."""
function materialize_fast_covariance!(destination::AbstractMatrix,
                                      workspace::FastParityMomentWorkspace,
                                      graph::BetheGraph,check::Int)
    degree = length(graph.checks[check])
    size(destination) == (degree,degree) ||
        throw(DimensionMismatch("covariance destination size"))
    first_edge = graph.edge_offsets[check]
    if workspace.structured[check]
        sign = Int(workspace.covariance_rank_signs[check])
        @inbounds for column in 1:degree, row in 1:degree
            row_edge = first_edge+row-1
            column_edge = first_edge+column-1
            value = sign*workspace.covariance_rank[row_edge]*
                workspace.covariance_rank[column_edge]
            row == column && (value += workspace.covariance_diagonal[row_edge])
            destination[row,column] = value
        end
    else
        @inbounds for column in 1:degree, row in 1:degree
            destination[row,column] = workspace.dense_covariance[
                _dense_index(workspace,check,row,column,degree)]
        end
    end
    destination
end
