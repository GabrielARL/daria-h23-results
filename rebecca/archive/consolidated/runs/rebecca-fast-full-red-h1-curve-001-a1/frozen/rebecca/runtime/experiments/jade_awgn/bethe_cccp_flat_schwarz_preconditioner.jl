# Opt-in exact bit-plus-check additive Schwarz preconditioner for the flat
# analytic Hessian kernels.  This file deliberately is not included by
# bethe_cccp.jl while the candidate is being evaluated.
#
# The global Newton system is unchanged.  Each check block and each shared-bit
# block is an exact principal block of that system; their inverse actions are
# averaged to form a symmetric positive-definite additive Schwarz
# preconditioner for PCG.

"""Allocation-stable exact check-plus-bit Schwarz preconditioner for flat kernels."""
mutable struct FlatAnalyticAdditiveSchwarzWorkspace
    hessian::FlatAnalyticDualHessianWorkspace
    bit_inverse_diagonals::Vector{Float64}
    bit_denominators::Vector{Float64}
    bit_coefficients::Vector{Float64}
    shift::Float64
    check_weight::Float64
    bit_weight::Float64
end

function FlatAnalyticAdditiveSchwarzWorkspace(
        graph::BetheGraph,hessian::FlatAnalyticDualHessianWorkspace;
        check_weight::Real=1.0,bit_weight::Real=1.0)
    length(hessian.bit_variances) == graph.n ||
        throw(DimensionMismatch("Hessian belongs to another graph"))
    isfinite(check_weight) && check_weight > 0 &&
        isfinite(bit_weight) && bit_weight > 0 ||
        throw(ArgumentError("Schwarz weights must be finite and positive"))
    edge_count = length(graph.edge_bits)
    FlatAnalyticAdditiveSchwarzWorkspace(hessian,zeros(edge_count),
        ones(graph.n),zeros(graph.n),hessian.shift,
        Float64(check_weight),Float64(bit_weight))
end

FlatAnalyticAdditiveSchwarzWorkspace(graph::BetheGraph;kwargs...) =
    FlatAnalyticAdditiveSchwarzWorkspace(
        graph,FlatAnalyticDualHessianWorkspace(graph);kwargs...)

"""
Refresh the bit-block factors after the flat analytic Hessian was built.

For every bit `i`, the exact principal block on its incident edges is

    diag(check_variance_e + shift) + bit_variance_i * 1 * 1'.

The stored factors implement its exact Sherman--Morrison inverse.  Isolated
bits have no multiplier edges and therefore need no block solve.
"""
function update_flat_analytic_additive_schwarz!(
        p::FlatAnalyticAdditiveSchwarzWorkspace,graph::BetheGraph)
    h = p.hessian
    p.shift = h.shift
    @inbounds for edge in eachindex(graph.edge_bits)
        diagonal = h.covariance_diagonals[edge]+p.shift
        isfinite(diagonal) && diagonal > 0 || return false
        p.bit_inverse_diagonals[edge] = inv(diagonal)
    end
    fill!(p.bit_denominators,1.0)
    @inbounds for edge in eachindex(graph.edge_bits)
        bit = graph.edge_bits[edge]
        p.bit_denominators[bit] +=
            h.bit_variances[bit]*p.bit_inverse_diagonals[edge]
    end
    @inbounds for denominator in p.bit_denominators
        isfinite(denominator) && denominator > 0 || return false
    end
    true
end

"""Refresh the unchanged flat Hessian and both exact Schwarz block families."""
function update_flat_analytic_additive_schwarz!(
        p::FlatAnalyticAdditiveSchwarzWorkspace,workspace::DualWorkspace,
        graph::BetheGraph,coordinate::CoordinateWorkspace)
    update_flat_analytic_dual_hessian!(p.hessian,workspace,graph,coordinate) ||
        return false
    update_flat_analytic_additive_schwarz!(p,graph)
end

"""Apply the exact inverse of every shared-bit principal block."""
function apply_flat_bit_block_preconditioner!(result,residual,
        graph::BetheGraph,p::FlatAnalyticAdditiveSchwarzWorkspace)
    fill!(p.bit_coefficients,0.0)
    @inbounds for edge in eachindex(residual)
        bit = graph.edge_bits[edge]
        p.bit_coefficients[bit] +=
            p.bit_inverse_diagonals[edge]*residual[edge]
    end
    h = p.hessian
    @inbounds @simd for bit in 1:graph.n
        p.bit_coefficients[bit] *=
            h.bit_variances[bit]/p.bit_denominators[bit]
    end
    @inbounds @simd for edge in eachindex(residual)
        result[edge] = p.bit_inverse_diagonals[edge]*
            (residual[edge]-p.bit_coefficients[graph.edge_bits[edge]])
    end
    result
end

# Keep the exact flat Hessian-vector product.  Only its preconditioner differs.
function dual_hessian_product!(result,direction,graph::BetheGraph,
        p::FlatAnalyticAdditiveSchwarzWorkspace;shifted::Bool=false)
    dual_hessian_product!(result,direction,graph,p.hessian;shifted)
end

"""
Apply equal-weight additive Schwarz.

Both component inverse operators are symmetric positive definite, hence their
positive weighted sum remains a valid PCG preconditioner.  The factor 1/2 does
not change the preconditioned spectrum; it keeps the inverse scale comparable
with the retained check-only operator.
"""
function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
        p::FlatAnalyticAdditiveSchwarzWorkspace)
    # Fuse the first edge pass of the check solve with the bit-block reduction.
    # This removes two full Tanner-edge passes compared with calling the two
    # inverse families independently and then averaging their vectors.
    fill!(p.bit_coefficients,0.0)
    h = p.hessian
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        if h.structured[check] && !h.dense_preconditioner[check]
            projection = 0.0
            for edge in first_edge:last_edge
                residual_edge = residual[edge]
                value = h.inverse_diagonals[edge]*residual_edge
                result[edge] = value
                projection += h.rank_vectors[edge]*value
                bit = graph.edge_bits[edge]
                p.bit_coefficients[bit] +=
                    p.bit_inverse_diagonals[edge]*residual_edge
            end
            coefficient = Int(h.rank_signs[check])*projection/
                h.preconditioner_denominators[check]
            for edge in first_edge:last_edge
                result[edge] -= coefficient*h.scaled_vectors[edge]
            end
        else
            for edge in first_edge:last_edge
                residual_edge = residual[edge]
                result[edge] = residual_edge
                bit = graph.edge_bits[edge]
                p.bit_coefficients[bit] +=
                    p.bit_inverse_diagonals[edge]*residual_edge
            end
            range = first_edge:last_edge
            ldiv!(h.preconditioners[check],@view(result[range]))
        end
    end
    @inbounds @simd for bit in 1:graph.n
        p.bit_coefficients[bit] *=
            h.bit_variances[bit]/p.bit_denominators[bit]
    end
    @inbounds @simd for edge in eachindex(result)
        bit_solution = p.bit_inverse_diagonals[edge]*
            (residual[edge]-p.bit_coefficients[graph.edge_bits[edge]])
        result[edge] = p.check_weight*result[edge]+p.bit_weight*bit_solution
    end
    result
end

function flat_schwarz_pcg_newton_direction!(pcg::FlatNewtonPCGWorkspace,
        gradient,graph::BetheGraph,p::FlatAnalyticAdditiveSchwarzWorkspace;
        deadline=Inf)
    pcg_newton_direction!(pcg.direction,gradient,graph,p,pcg.residual,
        pcg.preconditioned,pcg.search,pcg.product;deadline)
end

