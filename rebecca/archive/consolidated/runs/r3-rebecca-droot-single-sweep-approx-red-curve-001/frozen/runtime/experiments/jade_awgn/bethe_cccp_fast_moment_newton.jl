# Opt-in exact Newton kernel that consumes FastParityMomentWorkspace directly.
#
# Load after bethe_cccp_analytic_flat_kernels.jl and
# bethe_cccp_flat_schwarz_preconditioner.jl.  This candidate is deliberately
# not included by bethe_cccp.jl while it is being evaluated.

const FAST_MOMENT_NEWTON_CHECK_WEIGHT = 1.0
const FAST_MOMENT_NEWTON_BIT_WEIGHT = 8.0

"""
Reusable storage for one exact fast-moment Newton system.

The parity value, means, and covariance representation are computed once in
`moments`.  `hessian` consumes that representation directly.  The global
Newton operator is unchanged; only its PCG preconditioner is the fixed
bit:check = 8:1 additive Schwarz sum.  `pcg` owns every Krylov vector.
"""
struct FastMomentNewtonWorkspace
    graph::BetheGraph
    moments::FastParityMomentWorkspace
    hessian::FlatAnalyticDualHessianWorkspace
    schwarz::FlatAnalyticAdditiveSchwarzWorkspace
    pcg::FlatNewtonPCGWorkspace
end

function FastMomentNewtonWorkspace(graph::BetheGraph)
    hessian = FlatAnalyticDualHessianWorkspace(graph)
    schwarz = FlatAnalyticAdditiveSchwarzWorkspace(graph,hessian;
        check_weight=FAST_MOMENT_NEWTON_CHECK_WEIGHT,
        bit_weight=FAST_MOMENT_NEWTON_BIT_WEIGHT)
    FastMomentNewtonWorkspace(graph,FastParityMomentWorkspace(graph),hessian,
                              schwarz,FlatNewtonPCGWorkspace(graph))
end

@inline function _fast_moment_dense_value(moments::FastParityMomentWorkspace,
                                          check::Int,index::Int)
    moments.dense_covariance[moments.dense_offsets[check]+index-1]
end

"""
Build the exact flat analytic Hessian from moments already produced by
`fast_parity_moments!`.

No `CoordinateWorkspace` tree is rebuilt and no tanh, phi, sinh, or parity
partition expression is reevaluated.  Safe checks copy their exact
diagonal-plus-signed-rank-one representation.  Numerical-safety fallback
checks copy their already-computed dense exact covariance.
"""
function update_flat_analytic_dual_hessian_from_fast_moments!(
        h::FlatAnalyticDualHessianWorkspace,dual::DualWorkspace,
        moments::FastParityMomentWorkspace,graph::BetheGraph)
    length(h.bit_variances) == graph.n ||
        throw(DimensionMismatch("Hessian belongs to another graph"))
    length(moments.check_means) == length(graph.edge_bits) ||
        throw(DimensionMismatch("moment workspace belongs to another graph"))

    # This is the same implicit-bit response derivative used by the retained
    # analytic Hessian.  It is independent of the parity-factor arithmetic.
    @inbounds for bit in 1:graph.n
        variance = 4exp(dual.log_plus[bit]+dual.log_minus[bit])
        diagonal = dual.bit_diagonal[bit]
        h.bit_variances[bit] = diagonal == 0 ? variance :
            variance/(1+diagonal*variance)
    end

    largest_diagonal = 0.0
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        degree = last_edge-first_edge+1
        h.structured[check] = moments.structured[check]
        h.dense_preconditioner[check] = false
        h.rank_signs[check] = moments.covariance_rank_signs[check]

        if h.structured[check]
            for edge in first_edge:last_edge
                variance = stable_variance_from_mean(moments.check_means[edge])
                h.covariance_diagonals[edge] = variance
                h.diagonal_corrections[edge] =
                    moments.covariance_diagonal[edge]
                h.rank_vectors[edge] = moments.covariance_rank[edge]
                largest_diagonal = max(largest_diagonal,
                    variance+h.bit_variances[graph.edge_bits[edge]])
            end
        else
            covariance = h.dense_covariances[check]
            for index in 1:(degree*degree)
                covariance[index] = _fast_moment_dense_value(moments,check,index)
            end
            for position in 1:degree
                edge = first_edge+position-1
                variance = covariance[position,position]
                h.covariance_diagonals[edge] = variance
                h.diagonal_corrections[edge] = variance
                h.rank_vectors[edge] = 0.0
                largest_diagonal = max(largest_diagonal,
                    variance+h.bit_variances[graph.edge_bits[edge]])
            end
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

"""Refresh the fixed 8:1 Schwarz blocks from already-computed fast moments."""
function update_fast_moment_newton_hessian!(cache::FastMomentNewtonWorkspace,
                                            dual::DualWorkspace)
    cache.schwarz.check_weight = FAST_MOMENT_NEWTON_CHECK_WEIGHT
    cache.schwarz.bit_weight = FAST_MOMENT_NEWTON_BIT_WEIGHT
    update_flat_analytic_dual_hessian_from_fast_moments!(cache.hessian,dual,
        cache.moments,cache.graph) || return false
    update_flat_analytic_additive_schwarz!(cache.schwarz,cache.graph)
end

@inline function _failed_fast_moment_newton_result(value::Float64,status::Symbol)
    (;value,status,iterations=0,products=0,residual_norm=Inf,
      relative_tolerance=NaN,safe_checks=0,fallback_checks=0)
end

@inline function _fast_moment_newton_result(value::Float64,linear,
                                             moments::FastParityMomentWorkspace)
    (;value,status=linear.status,iterations=linear.iterations,
      products=linear.products,residual_norm=linear.residual_norm,
      relative_tolerance=linear.relative_tolerance,
      safe_checks=moments.safe_checks,fallback_checks=moments.fallback_checks)
end

function _finish_fast_moment_newton_direction!(cache::FastMomentNewtonWorkspace,
                                               gradient,dual,value::Float64,
                                               deadline)
    if !isfinite(value) || !all(isfinite,gradient)
        return _failed_fast_moment_newton_result(value,:nonfinite)
    end
    update_fast_moment_newton_hessian!(cache,dual) ||
        return _failed_fast_moment_newton_result(value,:linear_solve_failed)
    linear = flat_schwarz_pcg_newton_direction!(cache.pcg,gradient,cache.graph,
                                                cache.schwarz;deadline)
    _fast_moment_newton_result(value,linear,cache.moments)
end

"""
Evaluate the ordinary exact dual, assemble its exact Hessian directly from
those moments, and compute one Newton--PCG direction.  The direction is stored
in `cache.pcg.direction`.
"""
function fast_moment_newton_direction!(cache::FastMomentNewtonWorkspace,
                                       gradient,lambda,base_field,
                                       dual::DualWorkspace;deadline=Inf)
    value = fast_analytic_dual_value_gradient!(gradient,lambda,base_field,
        cache.graph,dual,cache.moments)
    _finish_fast_moment_newton_direction!(cache,gradient,dual,value,deadline)
end

"""
Centered-arithmetic form of `fast_moment_newton_direction!`.  Centering changes
only the numerical representation of the same dual; the Newton system remains
the exact one represented by the returned fast moments.
"""
function fast_centered_moment_newton_direction!(
        cache::FastMomentNewtonWorkspace,gradient,lambda,base_field,
        dual::DualWorkspace,reference;deadline=Inf)
    value = fast_analytic_centered_dual_value_gradient!(gradient,lambda,
        base_field,cache.graph,dual,cache.moments,reference)
    _finish_fast_moment_newton_direction!(cache,gradient,dual,value,deadline)
end
