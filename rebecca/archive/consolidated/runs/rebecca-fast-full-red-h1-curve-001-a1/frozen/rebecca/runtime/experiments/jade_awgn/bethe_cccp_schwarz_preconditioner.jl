# Included inside BetheCCCP after bethe_cccp_analytic_newton.jl.
#
# The shifted dual Hessian is the sum of exact check covariance cliques,
# exact shared-bit rank-one cliques, and a positive diagonal shift.  The
# retained check-block preconditioner solves exact principal check blocks but
# sees shared-bit coupling only on their diagonals.  This file adds an exact
# principal solve for every shared-bit block and combines the two inverse
# families with equal-weight additive Schwarz.  Only the PCG preconditioner is
# changed; the Hessian product and Newton objective are unchanged.

"""Allocation-stable exact check-plus-bit additive Schwarz preconditioner."""
mutable struct AnalyticAdditiveSchwarzWorkspace
    hessian::AnalyticDualHessianWorkspace
    bit_edge_offsets::Vector{Int}
    bit_edges::Vector{Int}
    bit_inverse_diagonals::Vector{Float64}
    bit_denominators::Vector{Float64}
    bit_coefficients::Vector{Float64}
    check_solution::Vector{Float64}
    shift::Float64
end

function _bit_edge_adjacency(graph::BetheGraph)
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

function AnalyticAdditiveSchwarzWorkspace(graph::BetheGraph,
                                           hessian::AnalyticDualHessianWorkspace)
    length(hessian.bit_variances) == graph.n ||
        throw(DimensionMismatch("Hessian belongs to another graph"))
    offsets,edges = _bit_edge_adjacency(graph)
    dimension = length(graph.edge_bits)
    AnalyticAdditiveSchwarzWorkspace(hessian,offsets,edges,zeros(dimension),
        ones(graph.n),zeros(graph.n),zeros(dimension),hessian.shift)
end

AnalyticAdditiveSchwarzWorkspace(graph::BetheGraph) =
    AnalyticAdditiveSchwarzWorkspace(graph,AnalyticDualHessianWorkspace(graph))

"""
Refresh the unchanged analytic Hessian and both exact Schwarz block families.

For bit `i`, its exact principal block is

    diag(C_ee + shift) + variance_i * 1 * 1'

because two distinct edges incident on the same bit belong to distinct checks.
The inverse below is the exact Sherman--Morrison solve of that block.
"""
function update_analytic_additive_schwarz!(p::AnalyticAdditiveSchwarzWorkspace,
                                            workspace::DualWorkspace,
                                            graph::BetheGraph,
                                            coordinate::CoordinateWorkspace)
    update_analytic_dual_hessian!(p.hessian,workspace,graph,coordinate) || return false
    p.shift = p.hessian.shift
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        covariance = p.hessian.covariances[check]
        for position in axes(covariance,1)
            edge = first_edge+position-1
            diagonal = covariance[position,position]+p.shift
            isfinite(diagonal) && diagonal > 0 || return false
            p.bit_inverse_diagonals[edge] = inv(diagonal)
        end
    end
    fill!(p.bit_denominators,1.0)
    @inbounds for edge in eachindex(graph.edge_bits)
        bit = graph.edge_bits[edge]
        p.bit_denominators[bit] +=
            p.hessian.bit_variances[bit]*p.bit_inverse_diagonals[edge]
    end
    @inbounds for denominator in p.bit_denominators
        isfinite(denominator) && denominator > 0 || return false
    end
    true
end

"""Refresh only the bit-block factors after `p.hessian` was already built."""
function update_analytic_additive_schwarz!(p::AnalyticAdditiveSchwarzWorkspace,
                                            graph::BetheGraph)
    p.shift = p.hessian.shift
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        covariance = p.hessian.covariances[check]
        for position in axes(covariance,1)
            edge = first_edge+position-1
            diagonal = covariance[position,position]+p.shift
            isfinite(diagonal) && diagonal > 0 || return false
            p.bit_inverse_diagonals[edge] = inv(diagonal)
        end
    end
    fill!(p.bit_denominators,1.0)
    @inbounds for edge in eachindex(graph.edge_bits)
        bit = graph.edge_bits[edge]
        p.bit_denominators[bit] +=
            p.hessian.bit_variances[bit]*p.bit_inverse_diagonals[edge]
    end
    @inbounds for denominator in p.bit_denominators
        isfinite(denominator) && denominator > 0 || return false
    end
    true
end

function apply_bit_block_preconditioner!(result,residual,graph::BetheGraph,
                                         p::AnalyticAdditiveSchwarzWorkspace)
    fill!(p.bit_coefficients,0.0)
    @inbounds for edge in eachindex(residual)
        bit = graph.edge_bits[edge]
        p.bit_coefficients[bit] += p.bit_inverse_diagonals[edge]*residual[edge]
    end
    @inbounds @simd for bit in 1:graph.n
        p.bit_coefficients[bit] *= p.hessian.bit_variances[bit]/
            p.bit_denominators[bit]
    end
    @inbounds @simd for edge in eachindex(residual)
        result[edge] = p.bit_inverse_diagonals[edge]*
            (residual[edge]-p.bit_coefficients[graph.edge_bits[edge]])
    end
    result
end

function dual_hessian_product!(result,direction,graph::BetheGraph,
                               p::AnalyticAdditiveSchwarzWorkspace;
                               shifted::Bool=false)
    dual_hessian_product!(result,direction,graph,p.hessian;shifted)
end

function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
                                    p::AnalyticAdditiveSchwarzWorkspace)
    apply_dual_preconditioner!(p.check_solution,residual,graph,p.hessian)
    apply_bit_block_preconditioner!(result,residual,graph,p)
    @inbounds @simd for edge in eachindex(result)
        result[edge] = 0.5*(result[edge]+p.check_solution[edge])
    end
    result
end
