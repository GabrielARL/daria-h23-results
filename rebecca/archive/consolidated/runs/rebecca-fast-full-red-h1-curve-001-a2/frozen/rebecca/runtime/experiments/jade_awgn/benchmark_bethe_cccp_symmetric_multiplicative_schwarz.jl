#!/usr/bin/env julia

using LinearAlgebra
using Printf
using Statistics

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,
    "bethe_cccp_symmetric_multiplicative_schwarz.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))
using .BetheCCCP

mutable struct TimedPCGWorkspace
    direction::Vector{Float64}
    residual::Vector{Float64}
    preconditioned::Vector{Float64}
    search::Vector{Float64}
    product::Vector{Float64}
end

TimedPCGWorkspace(dimension::Int) = TimedPCGWorkspace(
    zeros(dimension),zeros(dimension),zeros(dimension),zeros(dimension),
    zeros(dimension))

function pcg!(workspace::TimedPCGWorkspace,gradient,graph,operator)
    BetheCCCP.pcg_newton_direction!(workspace.direction,gradient,graph,operator,
        workspace.residual,workspace.preconditioned,workspace.search,
        workspace.product;deadline=Inf)
end

function measure_pcg(graph,operator,gradient;repetitions=7,internal_products=0)
    workspace = TimedPCGWorkspace(length(gradient))
    pcg!(workspace,gradient,graph,operator)
    samples = Float64[]
    outcomes = Any[]
    GC.gc(true)
    allocation = @allocated pcg!(workspace,gradient,graph,operator)
    for _ in 1:repetitions
        started = time_ns()
        result = pcg!(workspace,gradient,graph,operator)
        push!(samples,(time_ns()-started)/1e6)
        push!(outcomes,result)
    end
    result = outcomes[end]
    preconditioner_calls = result.status == :iteration_limit ?
        result.iterations+1 : result.iterations
    effective_products = result.products+internal_products*preconditioner_calls
    product = similar(gradient)
    BetheCCCP.dual_hessian_product!(product,workspace.direction,graph,operator;
                                    shifted=true)
    residual_norm = norm(product+gradient)
    (;result,median_ms=median(samples),minimum_ms=minimum(samples),allocation,
      effective_products,residual_norm,direction=copy(workspace.direction))
end

function report(label,measurement,gradient)
    result = measurement.result
    @printf("%-24s status=%-15s outer=%3d effective=%3d residual=%10.3e target=%10.3e median_ms=%10.3f min_ms=%10.3f alloc=%d\n",
        label,string(result.status),result.products,measurement.effective_products,
        measurement.residual_norm,result.relative_tolerance*norm(gradient),
        measurement.median_ms,measurement.minimum_ms,measurement.allocation)
end

function scenario(graph,lambda,base,diagonal,label;gradient_scale=1.0)
    dimension = length(graph.edge_bits)
    workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    gradient = zeros(dimension)
    analytic_dual_value_gradient!(gradient,lambda,base,graph,workspace,coordinate)
    gradient .*= gradient_scale
    hessian = BetheCCCP.FlatAnalyticDualHessianWorkspace(graph)
    BetheCCCP.update_flat_analytic_dual_hessian!(hessian,workspace,graph,coordinate) ||
        error("flat analytic Hessian failed")
    additive = BetheCCCP.FlatAnalyticAdditiveSchwarzWorkspace(graph,hessian)
    BetheCCCP.update_flat_additive_schwarz!(additive,graph) ||
        error("flat additive Schwarz failed")
    sweep = BetheCCCP.FlatAnalyticSymmetricSweepSchwarzWorkspace(graph,hessian)
    BetheCCCP.update_flat_symmetric_sweep_schwarz!(sweep,graph) ||
        error("flat symmetric sweep Schwarz failed")

    println("scenario=",label," gradient_scale=",gradient_scale)
    check = measure_pcg(graph,hessian,gradient)
    add = measure_pcg(graph,additive,gradient)
    swept = measure_pcg(graph,sweep,gradient)
    report("check only",check,gradient)
    report("equal additive",add,gradient)
    report("palindromic sweep",swept,gradient)
    compact = BetheCCCP.FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace(
        graph,hessian)
    BetheCCCP.update_flat_symmetric_multiplicative_schwarz!(compact,graph) ||
        error("flat compact symmetric multiplicative Schwarz failed")
    compact_measurement = measure_pcg(graph,compact,gradient;
                                      internal_products=2,repetitions=5)
    report("compact symmetric",compact_measurement,gradient)
    nothing
end

function main()
    BLAS.set_num_threads(1)
    checks,n = synthetic_protocol_checks()
    graph = prepare_bethe_cccp(checks,n)
    validate_synthetic_protocol_graph(graph)
    dimension = length(graph.edge_bits)
    lambda = [isodd(edge) ? -(0.4+mod(edge,101)/80) :
              0.4+mod(edge,101)/80 for edge in 1:dimension]
    diagonal = [0.05+0.5mod(bit,17)/16 for bit in 1:graph.n]
    ordinary_base = [0.2sin(bit/19)+0.1cos(bit/31) for bit in 1:graph.n]
    cancellation_base = zeros(graph.n)
    @inbounds for edge in eachindex(lambda)
        cancellation_base[graph.edge_bits[edge]] -= lambda[edge]
    end
    @inbounds for bit in eachindex(cancellation_base)
        cancellation_base[bit] += 0.05sin(bit/23)
    end
    @printf("bits=%d checks=%d edges=%d max_bit_degree=%d max_check_degree=%d\n",
            graph.n,length(graph.checks),dimension,maximum(graph.degrees),
            maximum(length,graph.checks))
    scenario(graph,lambda,ordinary_base,diagonal,
             "ordinary deterministic fields";gradient_scale=1e-4)
    scenario(graph,lambda,cancellation_base,diagonal,
             "shared-bit stress late tolerance";gradient_scale=1e-4)
end

main()

