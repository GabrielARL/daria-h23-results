# Opt-in exact preconditioners for the flat analytic Newton system.
#
# This file deliberately is not included by bethe_cccp.jl.  It changes only
# the linear preconditioner used by PCG; the Hessian, dual objective, Newton
# direction tolerance, and all outer acceptance oracles remain unchanged.

"""Exact principal bit-block solves for the flat analytic Hessian."""
mutable struct FlatAnalyticBitBlocks
    hessian::FlatAnalyticDualHessianWorkspace
    inverse_diagonals::Vector{Float64}
    denominators::Vector{Float64}
    coefficients::Vector{Float64}
end

function FlatAnalyticBitBlocks(graph::BetheGraph,
                               hessian::FlatAnalyticDualHessianWorkspace)
    length(hessian.bit_variances) == graph.n ||
        throw(DimensionMismatch("Hessian belongs to another graph"))
    edge_count = length(graph.edge_bits)
    FlatAnalyticBitBlocks(hessian,zeros(edge_count),ones(graph.n),zeros(graph.n))
end

"""
Refresh the exact bit-principal factors after the flat Hessian was built.

For bit `i`, the principal block is

    diag(check_variance[e] + shift) + bit_variance[i] * 1 * 1'

and is inverted by Sherman--Morrison.  Distinct edges of a bit necessarily
belong to distinct checks in a valid Tanner graph.
"""
function update_flat_bit_blocks!(blocks::FlatAnalyticBitBlocks,
                                 graph::BetheGraph)
    h = blocks.hessian
    @inbounds @simd for edge in eachindex(graph.edge_bits)
        diagonal = h.covariance_diagonals[edge]+h.shift
        isfinite(diagonal) && diagonal > 0 || return false
        blocks.inverse_diagonals[edge] = inv(diagonal)
    end
    fill!(blocks.denominators,1.0)
    @inbounds for edge in eachindex(graph.edge_bits)
        bit = graph.edge_bits[edge]
        blocks.denominators[bit] +=
            h.bit_variances[bit]*blocks.inverse_diagonals[edge]
    end
    @inbounds for denominator in blocks.denominators
        isfinite(denominator) && denominator > 0 || return false
    end
    true
end

function apply_flat_bit_blocks!(result,residual,graph::BetheGraph,
                                blocks::FlatAnalyticBitBlocks)
    fill!(blocks.coefficients,0.0)
    inverse_diagonals = blocks.inverse_diagonals
    edge_bits = graph.edge_bits
    @inbounds for edge in eachindex(residual)
        blocks.coefficients[edge_bits[edge]] +=
            inverse_diagonals[edge]*residual[edge]
    end
    @inbounds @simd for bit in 1:graph.n
        blocks.coefficients[bit] *= blocks.hessian.bit_variances[bit]/
            blocks.denominators[bit]
    end
    @inbounds @simd for edge in eachindex(residual)
        result[edge] = inverse_diagonals[edge]*
            (residual[edge]-blocks.coefficients[edge_bits[edge]])
    end
    result
end

"""Equal-weight exact additive check-plus-bit Schwarz preconditioner."""
mutable struct FlatAnalyticAdditiveSchwarzWorkspace
    blocks::FlatAnalyticBitBlocks
    check_solution::Vector{Float64}
end

function FlatAnalyticAdditiveSchwarzWorkspace(graph::BetheGraph,
        hessian::FlatAnalyticDualHessianWorkspace)
    FlatAnalyticAdditiveSchwarzWorkspace(
        FlatAnalyticBitBlocks(graph,hessian),zeros(length(graph.edge_bits)))
end

function update_flat_additive_schwarz!(p::FlatAnalyticAdditiveSchwarzWorkspace,
                                       graph::BetheGraph)
    update_flat_bit_blocks!(p.blocks,graph)
end

function dual_hessian_product!(result,direction,graph::BetheGraph,
                               p::FlatAnalyticAdditiveSchwarzWorkspace;
                               shifted::Bool=false)
    dual_hessian_product!(result,direction,graph,p.blocks.hessian;shifted)
end

function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
                                    p::FlatAnalyticAdditiveSchwarzWorkspace)
    apply_dual_preconditioner!(p.check_solution,residual,graph,p.blocks.hessian)
    apply_flat_bit_blocks!(result,residual,graph,p.blocks)
    @inbounds @simd for edge in eachindex(result)
        result[edge] = 0.5*(result[edge]+p.check_solution[edge])
    end
    result
end

"""
Symmetric multiplicative check--bit--check Schwarz preconditioner.

Let `A` be the unchanged shifted Hessian, `C = check_relaxation*C0` with
`C0` the exact check-principal block inverse, and
`D = bit_relaxation*D0` with `D0` the exact bit-principal block inverse.  The
applied operator is

    B = C + (I-C*A) * D * (I-A*C).

It is exactly symmetric.  It is positive definite whenever both relaxation
parameters are positive: `C` is positive definite and the second term is
positive semidefinite because its right factor is the transpose of its left
factor.  This property does not rely on a stationary Schwarz sweep being a
contraction.
"""
mutable struct FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace
    blocks::FlatAnalyticBitBlocks
    check_relaxation::Float64
    bit_relaxation::Float64
    first_check::Vector{Float64}
    first_product::Vector{Float64}
    bit_rhs::Vector{Float64}
    bit_solution::Vector{Float64}
    bit_product::Vector{Float64}
    adjoint_check::Vector{Float64}
end

function FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace(
        graph::BetheGraph,hessian::FlatAnalyticDualHessianWorkspace;
        check_relaxation::Real=1.0,bit_relaxation::Real=1.0)
    check_relaxation = Float64(check_relaxation)
    bit_relaxation = Float64(bit_relaxation)
    isfinite(check_relaxation) && check_relaxation > 0 ||
        throw(ArgumentError("check relaxation must be finite and positive"))
    isfinite(bit_relaxation) && bit_relaxation > 0 ||
        throw(ArgumentError("bit relaxation must be finite and positive"))
    edge_count = length(graph.edge_bits)
    FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace(
        FlatAnalyticBitBlocks(graph,hessian),check_relaxation,bit_relaxation,
        zeros(edge_count),zeros(edge_count),zeros(edge_count),zeros(edge_count),
        zeros(edge_count),zeros(edge_count))
end

function update_flat_symmetric_multiplicative_schwarz!(
        p::FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace,
        graph::BetheGraph)
    update_flat_bit_blocks!(p.blocks,graph)
end

function dual_hessian_product!(result,direction,graph::BetheGraph,
        p::FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace;
        shifted::Bool=false)
    dual_hessian_product!(result,direction,graph,p.blocks.hessian;shifted)
end

function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
        p::FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace)
    h = p.blocks.hessian
    check_scale = p.check_relaxation
    bit_scale = p.bit_relaxation

    # C*r and (I-A*C)*r.
    apply_dual_preconditioner!(p.first_check,residual,graph,h)
    @inbounds @simd for edge in eachindex(residual)
        p.first_check[edge] *= check_scale
    end
    dual_hessian_product!(p.first_product,p.first_check,graph,h;shifted=true)
    @inbounds @simd for edge in eachindex(residual)
        p.bit_rhs[edge] = residual[edge]-p.first_product[edge]
    end

    # D*(I-A*C)*r.
    apply_flat_bit_blocks!(p.bit_solution,p.bit_rhs,graph,p.blocks)
    @inbounds @simd for edge in eachindex(residual)
        p.bit_solution[edge] *= bit_scale
    end

    # (I-C*A)*D*(I-A*C)*r, followed by the leading C*r term.
    dual_hessian_product!(p.bit_product,p.bit_solution,graph,h;shifted=true)
    apply_dual_preconditioner!(p.adjoint_check,p.bit_product,graph,h)
    @inbounds @simd for edge in eachindex(residual)
        result[edge] = p.first_check[edge]+p.bit_solution[edge]-
            check_scale*p.adjoint_check[edge]
    end
    result
end

function _sms_bit_adjacency(graph::BetheGraph)
    offsets = Vector{Int}(undef,graph.n+1)
    offsets[1] = 1
    @inbounds for bit in 1:graph.n
        offsets[bit+1] = offsets[bit]+graph.degrees[bit]
    end
    edges = Vector{Int}(undef,length(graph.edge_bits))
    cursor = copy(@view(offsets[1:graph.n]))
    @inbounds for edge in eachindex(graph.edge_bits)
        bit = graph.edge_bits[edge]
        edges[cursor[bit]] = edge
        cursor[bit] += 1
    end
    offsets,edges
end

"""
Allocation-stable symmetric successive-subspace Schwarz workspace.

This is the literal multiplicative Schwarz construction.  Each check and bit
principal block is solved in place.  The palindromic order

    checks 1:C, bits 1:N, bits N-1:1, checks C:1

makes the error propagator `F'*F` in the Hessian inner product.  Thus the
induced inverse operator is symmetric positive definite.  Unlike the compact
two-family formula above, its residual updates exploit Tanner sparsity and do
not call a full Hessian product inside the preconditioner.
"""
mutable struct FlatAnalyticSymmetricSweepSchwarzWorkspace
    blocks::FlatAnalyticBitBlocks
    bit_edge_offsets::Vector{Int}
    bit_edges::Vector{Int}
    edge_checks::Vector{Int}
    edge_positions::Vector{Int}
    residual_work::Vector{Float64}
    correction::Vector{Float64}
end

function FlatAnalyticSymmetricSweepSchwarzWorkspace(
        graph::BetheGraph,hessian::FlatAnalyticDualHessianWorkspace)
    bit_edge_offsets,bit_edges = _sms_bit_adjacency(graph)
    edge_count = length(graph.edge_bits)
    edge_checks = Vector{Int}(undef,edge_count)
    edge_positions = Vector{Int}(undef,edge_count)
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        for edge in first_edge:last_edge
            edge_checks[edge] = check
            edge_positions[edge] = edge-first_edge+1
        end
    end
    FlatAnalyticSymmetricSweepSchwarzWorkspace(
        FlatAnalyticBitBlocks(graph,hessian),bit_edge_offsets,bit_edges,
        edge_checks,edge_positions,zeros(edge_count),zeros(edge_count))
end

function update_flat_symmetric_sweep_schwarz!(
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace,graph::BetheGraph)
    update_flat_bit_blocks!(p.blocks,graph)
end

function dual_hessian_product!(result,direction,graph::BetheGraph,
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace;shifted::Bool=false)
    dual_hessian_product!(result,direction,graph,p.blocks.hessian;shifted)
end

@inline function _solve_flat_check_block!(p::FlatAnalyticSymmetricSweepSchwarzWorkspace,
                                           graph::BetheGraph,check::Int)
    h = p.blocks.hessian
    first_edge = graph.edge_offsets[check]
    last_edge = graph.edge_offsets[check+1]-1
    if h.structured[check] && !h.dense_preconditioner[check]
        projection = 0.0
        @inbounds for edge in first_edge:last_edge
            value = h.inverse_diagonals[edge]*p.residual_work[edge]
            p.correction[edge] = value
            projection += h.rank_vectors[edge]*value
        end
        coefficient = Int(h.rank_signs[check])*projection/
            h.preconditioner_denominators[check]
        @inbounds for edge in first_edge:last_edge
            p.correction[edge] -= coefficient*h.scaled_vectors[edge]
        end
    else
        range = first_edge:last_edge
        copyto!(@view(p.correction[range]),@view(p.residual_work[range]))
        ldiv!(h.preconditioners[check],@view(p.correction[range]))
    end
    nothing
end

@inline function _update_residual_from_check!(
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace,graph::BetheGraph,
        check::Int)
    h = p.blocks.hessian
    first_edge = graph.edge_offsets[check]
    last_edge = graph.edge_offsets[check+1]-1
    if h.structured[check]
        rank_dot = 0.0
        @inbounds for edge in first_edge:last_edge
            rank_dot += h.rank_vectors[edge]*p.correction[edge]
        end
        rank_sign = Int(h.rank_signs[check])
        @inbounds for edge in first_edge:last_edge
            p.residual_work[edge] -=
                h.diagonal_corrections[edge]*p.correction[edge]+
                rank_sign*h.rank_vectors[edge]*rank_dot
        end
    else
        covariance = h.dense_covariances[check]
        @inbounds for column in axes(covariance,2)
            source = p.correction[first_edge+column-1]
            for row in axes(covariance,1)
                p.residual_work[first_edge+row-1] -= covariance[row,column]*source
            end
        end
    end
    @inbounds for edge in first_edge:last_edge
        p.residual_work[edge] -= h.shift*p.correction[edge]
        bit = graph.edge_bits[edge]
        contribution = h.bit_variances[bit]*p.correction[edge]
        for cursor in p.bit_edge_offsets[bit]:(p.bit_edge_offsets[bit+1]-1)
            p.residual_work[p.bit_edges[cursor]] -= contribution
        end
    end
    nothing
end

@inline function _correct_check!(result,
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace,graph::BetheGraph,
        check::Int)
    _solve_flat_check_block!(p,graph,check)
    first_edge = graph.edge_offsets[check]
    last_edge = graph.edge_offsets[check+1]-1
    @inbounds @simd for edge in first_edge:last_edge
        result[edge] += p.correction[edge]
    end
    _update_residual_from_check!(p,graph,check)
end

@inline function _solve_flat_bit_block!(p::FlatAnalyticSymmetricSweepSchwarzWorkspace,
                                         graph::BetheGraph,bit::Int)
    first_cursor = p.bit_edge_offsets[bit]
    last_cursor = p.bit_edge_offsets[bit+1]-1
    weighted_sum = 0.0
    @inbounds for cursor in first_cursor:last_cursor
        edge = p.bit_edges[cursor]
        weighted_sum += p.blocks.inverse_diagonals[edge]*p.residual_work[edge]
    end
    coefficient = p.blocks.hessian.bit_variances[bit]*weighted_sum/
        p.blocks.denominators[bit]
    @inbounds for cursor in first_cursor:last_cursor
        edge = p.bit_edges[cursor]
        p.correction[edge] = p.blocks.inverse_diagonals[edge]*
            (p.residual_work[edge]-coefficient)
    end
    nothing
end

@inline function _update_residual_from_bit!(
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace,graph::BetheGraph,
        bit::Int)
    h = p.blocks.hessian
    first_cursor = p.bit_edge_offsets[bit]
    last_cursor = p.bit_edge_offsets[bit+1]-1
    correction_sum = 0.0
    @inbounds for cursor in first_cursor:last_cursor
        correction_sum += p.correction[p.bit_edges[cursor]]
    end
    bit_contribution = h.bit_variances[bit]*correction_sum
    @inbounds for cursor in first_cursor:last_cursor
        edge = p.bit_edges[cursor]
        source = p.correction[edge]
        p.residual_work[edge] -= bit_contribution+h.shift*source
        check = p.edge_checks[edge]
        first_edge = graph.edge_offsets[check]
        last_edge = graph.edge_offsets[check+1]-1
        if h.structured[check]
            rank_contribution = Int(h.rank_signs[check])*
                h.rank_vectors[edge]*source
            for target in first_edge:last_edge
                p.residual_work[target] -= h.rank_vectors[target]*rank_contribution
            end
            p.residual_work[edge] -= h.diagonal_corrections[edge]*source
        else
            covariance = h.dense_covariances[check]
            column = p.edge_positions[edge]
            for row in axes(covariance,1)
                p.residual_work[first_edge+row-1] -= covariance[row,column]*source
            end
        end
    end
    nothing
end

@inline function _correct_bit!(result,
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace,graph::BetheGraph,
        bit::Int)
    p.bit_edge_offsets[bit] == p.bit_edge_offsets[bit+1] && return nothing
    _solve_flat_bit_block!(p,graph,bit)
    @inbounds for cursor in p.bit_edge_offsets[bit]:(p.bit_edge_offsets[bit+1]-1)
        edge = p.bit_edges[cursor]
        result[edge] += p.correction[edge]
    end
    _update_residual_from_bit!(p,graph,bit)
end

function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
        p::FlatAnalyticSymmetricSweepSchwarzWorkspace)
    fill!(result,0.0)
    copyto!(p.residual_work,residual)
    @inbounds for check in eachindex(graph.checks)
        _correct_check!(result,p,graph,check)
    end
    @inbounds for bit in 1:graph.n
        _correct_bit!(result,p,graph,bit)
    end
    @inbounds for bit in (graph.n-1):-1:1
        _correct_bit!(result,p,graph,bit)
    end
    @inbounds for check in reverse(eachindex(graph.checks))
        _correct_check!(result,p,graph,check)
    end
    result
end

