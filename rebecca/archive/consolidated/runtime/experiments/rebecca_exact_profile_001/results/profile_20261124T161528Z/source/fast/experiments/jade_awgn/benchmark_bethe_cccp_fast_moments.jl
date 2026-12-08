#!/usr/bin/env julia

using Printf
using Statistics

include(joinpath(@__DIR__,"bethe_cccp.jl"))
using .BetheCCCP

function measured_ns(operation,repetitions)
    samples = Vector{Float64}(undef,repetitions)
    for repetition in 1:repetitions
        started = time_ns()
        operation()
        samples[repetition] = time_ns()-started
    end
    median(samples)
end

function main()
    # Same order of graph size as the conditioned authenticated anchor, while
    # remaining independent of receiver/acquisition setup for a focused kernel
    # benchmark.
    checks = Vector{Vector{Int}}(undef,7452)
    n = 10200
    for check in eachindex(checks)
        first = mod(4(check-1),n)+1
        variables = [first,mod(first+1702-1,n)+1,
                     mod(first+3401-1,n)+1,mod(first+5099-1,n)+1]
        check <= 6204 && push!(variables,mod(first+8501-1,n)+1)
        checks[check] = variables
    end
    graph = prepare_bethe_cccp(checks,n)
    theta = [isodd(edge) ? -(0.4+mod(edge,101)/80) : 0.4+mod(edge,101)/80
             for edge in eachindex(graph.edge_bits)]
    fast = BetheCCCP.FastParityMomentWorkspace(graph)
    legacy = BetheCCCP.FastParityMomentWorkspace(graph)
    lambda = -theta./2
    base = [0.2sin(bit/19)+0.1cos(bit/31) for bit in 1:graph.n]
    fast_dual = BetheCCCP.DualWorkspace(graph)
    current_dual = BetheCCCP.DualWorkspace(graph)
    fast_gradient = zeros(length(lambda))
    current_gradient = similar(fast_gradient)
    current_coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    BetheCCCP.fast_analytic_dual_value_gradient!(fast_gradient,lambda,base,graph,
                                                 fast_dual,fast)
    BetheCCCP.analytic_dual_value_gradient!(current_gradient,lambda,base,graph,
                                            current_dual,current_coordinate)
    repetitions = 31
    GC.gc(true)
    fast_ns = measured_ns(
        () -> BetheCCCP.fast_analytic_dual_value_gradient!(fast_gradient,lambda,
            base,graph,fast_dual,fast),repetitions)
    GC.gc(true)
    legacy_ns = measured_ns(() -> BetheCCCP.analytic_dual_value_gradient!(
        current_gradient,lambda,base,graph,current_dual,current_coordinate),repetitions)
    fast_alloc = @allocated BetheCCCP.fast_analytic_dual_value_gradient!(
        fast_gradient,lambda,base,graph,fast_dual,fast)
    legacy_alloc = @allocated BetheCCCP.analytic_dual_value_gradient!(current_gradient,
        lambda,base,graph,current_dual,current_coordinate)
    @printf("checks=%d edges=%d safe=%d fallback=%d\n",length(graph.checks),
            length(graph.edge_bits),fast.safe_checks,fast.fallback_checks)
    @printf("safe_product_full_dual_median_ms=%.6f allocations_bytes=%d\n",fast_ns/1e6,
            fast_alloc)
    @printf("current_analytic_full_dual_median_ms=%.6f allocations_bytes=%d\n",legacy_ns/1e6,
            legacy_alloc)
    @printf("kernel_speedup=%.6fx\n",legacy_ns/fast_ns)
end

main()
