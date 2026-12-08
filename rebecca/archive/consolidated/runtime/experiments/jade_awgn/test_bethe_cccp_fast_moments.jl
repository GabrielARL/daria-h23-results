#!/usr/bin/env julia

using LinearAlgebra
using Random
using SHA
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
using .BetheCCCP

function enumerated_check(theta,parity;reference=nothing)
    degree = length(theta)
    patterns = even_patterns(degree)
    parity == -1 && (patterns[end,:] .*= -1)
    scores = vec(transpose(Float64.(theta))*Float64.(patterns))./2
    largest = maximum(scores)
    weights = exp.(scores .- largest)
    probabilities = weights./sum(weights)
    log_partition = largest+log(sum(weights))
    reference === nothing ||
        (log_partition -= dot(Float64.(reference),Float64.(theta))/2)
    means = Float64.(patterns)*probabilities
    covariance = Matrix{Float64}(undef,degree,degree)
    for column in 1:degree, row in 1:degree
        covariance[row,column] = sum(probabilities .* Float64.(patterns[row,:]) .*
            Float64.(patterns[column,:]))-means[row]*means[column]
    end
    (;log_partition,means,covariance)
end

function kernel_check(theta,parity;reference=nothing)
    degree = length(theta)
    graph = prepare_bethe_cccp([collect(1:degree)],degree;parity_signs=[parity])
    workspace = BetheCCCP.FastParityMomentWorkspace(graph)
    BetheCCCP.fast_parity_moments!(workspace,theta,graph;reference)
    covariance = zeros(degree,degree)
    BetheCCCP.materialize_fast_covariance!(covariance,workspace,graph,1)
    (;log_partition=workspace.check_log_partitions[1],
      means=copy(workspace.check_means),covariance,
      safe=workspace.structured[1])
end

@testset "safe product identities equal exhaustive parity moments" begin
    rng = MersenneTwister(0x52454245434341)
    safe_count = 0
    for degree in 2:8, parity in (-1,1), trial in 1:30
        theta = 0.25 .+ 3rand(rng,degree)
        for index in eachindex(theta)
            rand(rng,Bool) && (theta[index] = -theta[index])
        end
        reference = rand(rng,(-1.0,1.0),degree)
        for centered in (false,true)
            r = centered ? reference : nothing
            exact = enumerated_check(theta,parity;reference=r)
            fast = kernel_check(theta,parity;reference=r)
            safe_count += fast.safe
            @test isapprox(fast.log_partition,exact.log_partition;
                           atol=3e-13,rtol=3e-13)
            @test isapprox(fast.means,exact.means;atol=3e-13,rtol=3e-13)
            @test isapprox(fast.covariance,exact.covariance;
                           atol=2e-12,rtol=2e-12)
        end
    end
    @test safe_count > 0
end

@testset "unsafe checks use exact per-check log-semiring fallback" begin
    cases = (
        ([0.0,0.7,-1.1,0.2],1),
        ([1e-16,0.7,-1.1,0.2],-1),
        ([80.0,75.0,-70.0,65.0],1),
        ([1e16,1e16,1e16,1e16],-1),
        ([-1e16,1e16,1e16,1e16],1),
    )
    for (theta,parity) in cases
        reference = [isodd(i) ? 1.0 : -1.0 for i in eachindex(theta)]
        for r in (nothing,reference)
            exact = enumerated_check(theta,parity;reference=r)
            fast = kernel_check(theta,parity;reference=r)
            @test !fast.safe
            @test isapprox(fast.log_partition,exact.log_partition;
                           atol=4e-13,rtol=4e-15)
            @test isapprox(fast.means,exact.means;atol=4e-13,rtol=4e-13)
            @test isapprox(fast.covariance,exact.covariance;
                           atol=2e-12,rtol=2e-12)
        end
    end
end

@testset "mixed graph matches current analytic value gradient and covariance" begin
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
                               parity_signs=[1,-1,1])
    theta = [0.0,-0.7,1.2,-2.1,0.4,-0.8,1.7,-1.3,0.9,-1.1,0.6,-0.2]
    lambda = -theta./2
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    diagonal = [0.0,0.2,1.0,3.0,0.5,2.0]
    current_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    current_coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    current_gradient = zeros(length(lambda))
    current_value = BetheCCCP.analytic_dual_value_gradient!(current_gradient,lambda,
        base,graph,current_workspace,current_coordinate)
    current_hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
    @test BetheCCCP.update_analytic_dual_hessian!(current_hessian,current_workspace,
                                                   graph,current_coordinate)

    fast = BetheCCCP.FastParityMomentWorkspace(graph)
    fast_dual = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    fast_gradient = zeros(length(lambda))
    fast_value = BetheCCCP.fast_analytic_dual_value_gradient!(fast_gradient,lambda,
        base,graph,fast_dual,fast)
    @test isapprox(fast_value,current_value;atol=3e-12,rtol=3e-13)
    @test isapprox(fast_gradient,current_gradient;atol=3e-12,rtol=3e-12)
    @test isapprox(fast_dual.means,current_workspace.means;atol=3e-13,rtol=3e-13)
    @test isapprox(fast_dual.log_plus,current_workspace.log_plus;
                   atol=3e-13,rtol=3e-13)
    @test isapprox(fast_dual.log_minus,current_workspace.log_minus;
                   atol=3e-13,rtol=3e-13)
    for check in eachindex(graph.checks)
        degree = length(graph.checks[check])
        covariance = zeros(degree,degree)
        BetheCCCP.materialize_fast_covariance!(covariance,fast,graph,check)
        @test isapprox(covariance,current_hessian.covariances[check];
                       atol=3e-12,rtol=3e-11)
    end
    @test fast.fallback_checks == 1
    @test fast.safe_checks == 2

    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    current_centered_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    current_centered_gradient = zeros(length(lambda))
    evaluator = BetheCCCP.centered_dual_evaluator(graph,reference)
    current_centered_value = evaluator(current_centered_gradient,lambda,base,graph,
                                       current_centered_workspace)
    fast_centered_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    fast_centered_gradient = zeros(length(lambda))
    fast_centered_value = BetheCCCP.fast_analytic_centered_dual_value_gradient!(
        fast_centered_gradient,lambda,base,graph,fast_centered_workspace,fast,reference)
    @test isapprox(fast_centered_value,current_centered_value;
                   atol=3e-12,rtol=3e-13)
    @test isapprox(fast_centered_gradient,current_centered_gradient;
                   atol=3e-12,rtol=3e-12)
end

@testset "authenticated anchor graph deterministic nonzero state" begin
    include(joinpath(@__DIR__,"..","rebecca_fast_exact_01",
                     "run_paired_benchmark.jl"))
    protocol = RunRebeccaFastPairedBenchmark
    options = (;out="",evidence=joinpath(protocol.PACKAGE_ROOT,"evidence","terminal"),
               baseline=protocol.DEFAULT_BASELINE_ROOT,pairs=2,contention=true)
    frozen = protocol.load_frozen_case(options)
    code = protocol.JadeJcade.ReceiverCore._code(frozen.modem)
    flat_graph = reduce(vcat,[[length(check);check] for check in code.check_vars])
    graph_hash = bytes2hex(SHA.sha256(join(Int.(vec(flat_graph)),",")))
    @test graph_hash == "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
    # The hash authenticates the complete source graph.  Raw degree-one checks
    # are unit-propagated before REBECCA constructs its conditioned graph, so
    # this arithmetic test keeps every directly representable source check.
    source_checks = filter(check -> length(check) >= 2,code.check_vars)
    graph = prepare_bethe_cccp(source_checks,code.n)
    theta = Vector{Float64}(undef,length(graph.edge_bits))
    for edge in eachindex(theta)
        magnitude = 0.35+1.65*(mod(104729edge,997)/996)
        theta[edge] = isodd(mod(8191edge,17)) ? -magnitude : magnitude
    end
    lambda = -theta./2
    current_workspace = BetheCCCP.DualWorkspace(graph)
    current_coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    current_gradient = zeros(length(lambda))
    base = zeros(graph.n)
    current_value = BetheCCCP.analytic_dual_value_gradient!(current_gradient,lambda,
        base,graph,current_workspace,current_coordinate)
    current_hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
    @test BetheCCCP.update_analytic_dual_hessian!(current_hessian,current_workspace,
                                                   graph,current_coordinate)
    fast = BetheCCCP.FastParityMomentWorkspace(graph)
    fast_dual = BetheCCCP.DualWorkspace(graph)
    fast_gradient = zeros(length(lambda))
    fast_value = BetheCCCP.fast_analytic_dual_value_gradient!(fast_gradient,lambda,
        base,graph,fast_dual,fast)
    @test isapprox(fast_value,current_value;
                   atol=2e-9,rtol=3e-13)
    @test isapprox(fast_gradient,current_gradient;
                   atol=3e-12,rtol=3e-12)
    reference = [isodd(bit) ? -1.0 : 1.0 for bit in 1:graph.n]
    current_centered_workspace = BetheCCCP.DualWorkspace(graph)
    current_centered_gradient = similar(current_gradient)
    centered = BetheCCCP.centered_dual_evaluator(graph,reference)
    current_centered_value = centered(current_centered_gradient,lambda,base,graph,
                                      current_centered_workspace)
    fast_centered_workspace = BetheCCCP.DualWorkspace(graph)
    fast_centered_gradient = similar(current_gradient)
    fast_centered_value = BetheCCCP.fast_analytic_centered_dual_value_gradient!(
        fast_centered_gradient,lambda,base,graph,fast_centered_workspace,fast,reference)
    @test isapprox(fast_centered_value,current_centered_value;
                   atol=2e-9,rtol=3e-13)
    @test isapprox(fast_centered_gradient,current_centered_gradient;
                   atol=3e-12,rtol=3e-12)
    @test fast.safe_checks+fast.fallback_checks == length(graph.checks)
    @test fast.safe_checks >= 99*length(graph.checks)÷100
    covariance = zeros(maximum(length,graph.checks),maximum(length,graph.checks))
    for check in 1:211:length(graph.checks)
        degree = length(graph.checks[check])
        block = @view covariance[1:degree,1:degree]
        BetheCCCP.materialize_fast_covariance!(block,fast,graph,check)
        @test isapprox(block,current_hessian.covariances[check];
                       atol=3e-12,rtol=3e-11)
    end
    BetheCCCP.fast_analytic_dual_value_gradient!(fast_gradient,lambda,base,graph,
                                                 fast_dual,fast)
    @test @allocated(BetheCCCP.fast_analytic_dual_value_gradient!(fast_gradient,
        lambda,base,graph,fast_dual,fast)) == 0
end
