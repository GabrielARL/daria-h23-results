#!/usr/bin/env julia

using LinearAlgebra
using Printf
using Random
using Statistics

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_flat_schwarz_preconditioner.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))

const B = BetheCCCP

function timed_pcg!(pcg,gradient,graph,operator;schwarz=false,repetitions=7)
    solve! = schwarz ? B.flat_schwarz_pcg_newton_direction! :
                       B.flat_pcg_newton_direction!
    solve!(pcg,gradient,graph,operator;deadline=Inf)
    GC.gc(true)
    allocation = @allocated solve!(pcg,gradient,graph,operator;deadline=Inf)
    samples = Float64[]
    outcomes = NamedTuple[]
    for _ in 1:repetitions
        started = time_ns()
        outcome = solve!(pcg,gradient,graph,operator;deadline=Inf)
        push!(samples,(time_ns()-started)/1e6)
        push!(outcomes,outcome)
    end
    (;median_ms=median(samples),minimum_ms=minimum(samples),allocation,
      result=outcomes[end],direction=copy(pcg.direction))
end

function benchmark_state(graph,lambda,base,diagonal,label;gradient_scale=1.0,
                         weight_ratios=(1.0,))
    edge_count = length(graph.edge_bits)
    workspace = B.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = B.CoordinateWorkspace(graph,lambda)
    gradient = zeros(edge_count)
    value = B._analytic_dual_value_gradient!(gradient,lambda,base,graph,
        workspace,coordinate,nothing)
    isfinite(value) || error("nonfinite analytic state")
    gradient .*= gradient_scale

    candidate = B.FlatAnalyticAdditiveSchwarzWorkspace(graph)
    B.update_flat_analytic_additive_schwarz!(candidate,workspace,graph,
                                             coordinate) ||
        error("flat Schwarz construction failed")
    check_pcg = B.FlatNewtonPCGWorkspace(graph)
    baseline = timed_pcg!(check_pcg,gradient,graph,candidate.hessian)
    product = similar(gradient)
    B.dual_hessian_product!(product,baseline.direction,graph,candidate.hessian;
                            shifted=true)
    baseline_residual = norm(product+gradient)

    @printf("scenario=%s gradient_inf=%.9e production_relative_tolerance=%.9e\n",
            label,maximum(abs,gradient),baseline.result.relative_tolerance)
    @printf("flat_check status=%s products=%d residual=%.9e target=%.9e median_ms=%.6f min_ms=%.6f allocated=%d\n",
            string(baseline.result.status),baseline.result.products,
            baseline_residual,baseline.result.relative_tolerance*norm(gradient),
            baseline.median_ms,baseline.minimum_ms,baseline.allocation)
    for ratio in weight_ratios
        candidate.check_weight = 1.0
        candidate.bit_weight = ratio
        schwarz_pcg = B.FlatNewtonPCGWorkspace(graph)
        schwarz = timed_pcg!(schwarz_pcg,gradient,graph,candidate;schwarz=true)
        B.dual_hessian_product!(product,schwarz.direction,graph,candidate.hessian;
                                shifted=true)
        schwarz_residual = norm(product+gradient)
        direction_difference = norm(schwarz.direction-baseline.direction)/
            max(norm(baseline.direction),eps())
        @printf("flat_schwarz ratio=%.6f status=%s products=%d residual=%.9e target=%.9e median_ms=%.6f min_ms=%.6f allocated=%d\n",
                ratio,string(schwarz.result.status),schwarz.result.products,
                schwarz_residual,schwarz.result.relative_tolerance*norm(gradient),
                schwarz.median_ms,schwarz.minimum_ms,schwarz.allocation)
        @printf("product_speedup=%.6f time_speedup=%.6f direction_relative_difference=%.9e\n",
                baseline.result.products/max(schwarz.result.products,1),
                baseline.median_ms/schwarz.median_ms,direction_difference)
    end
end

function main()
    BLAS.set_num_threads(1)
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    validate_synthetic_protocol_graph(graph)
    edge_count = length(graph.edge_bits)
    lambda = [0.35+0.015sin(edge/17) for edge in 1:edge_count]
    diagonal = [0.03+0.15mod(bit,19)/18 for bit in 1:graph.n]
    ordinary_base = [0.16sin(bit/23)+0.08cos(bit/37) for bit in 1:graph.n]

    # Cancellation strengthens the shared-bit cliques that check-only blocks
    # omit.  Scaling only the RHS emulates a late Newton solve while retaining
    # the exact Hessian at that iterate.  With max|g| near 1e-4, the production
    # forcing rule requests an approximately 1e-2 relative PCG residual.
    cancellation_base = zeros(graph.n)
    @inbounds for edge in eachindex(lambda)
        cancellation_base[graph.edge_bits[edge]] -= lambda[edge]
    end
    @inbounds for bit in eachindex(cancellation_base)
        cancellation_base[bit] += 0.03sin(bit/29)
    end

    @printf("bits=%d checks=%d edges=%d max_bit_degree=%d max_check_degree=%d\n",
            graph.n,length(graph.checks),edge_count,maximum(graph.degrees),
            maximum(length,graph.checks))
    benchmark_state(graph,lambda,ordinary_base,diagonal,"ordinary")
    benchmark_state(graph,lambda,cancellation_base,diagonal,
                    "shared-bit late-Newton";gradient_scale=1e-4,
                    weight_ratios=(1.0,2.0,4.0,8.0,16.0,32.0,64.0,128.0))
end

main()
