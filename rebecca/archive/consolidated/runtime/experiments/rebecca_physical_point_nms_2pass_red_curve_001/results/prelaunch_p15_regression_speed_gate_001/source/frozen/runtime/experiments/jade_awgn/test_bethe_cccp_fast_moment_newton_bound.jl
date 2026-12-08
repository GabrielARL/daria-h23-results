#!/usr/bin/env julia

using LinearAlgebra
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_flat_schwarz_preconditioner.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_fast_moment_newton.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_fast_moment_newton_bound.jl"))

const B = BetheCCCP

function solve_pair(graph,initial_lambda,base,diagonal;
                    reference=nothing,warm_sweeps=0,max_inner=80)
    baseline_lambda = copy(initial_lambda)
    fast_lambda = copy(initial_lambda)
    baseline_workspace = B.DualWorkspace(graph;bit_diagonal=diagonal)
    fast_workspace = B.DualWorkspace(graph;bit_diagonal=diagonal)
    baseline_cache = B.AnalyticSolverCache(graph,baseline_lambda)
    fast_cache = B.FastMomentNewtonBoundWorkspace(graph)
    dual_evaluator = reference === nothing ? B.dual_value_gradient! :
        B.centered_dual_evaluator(graph,reference)

    baseline = B.analytic_sp_newton_bound!(baseline_lambda,base,graph,
        baseline_workspace;max_inner,history=10,gradient_tol=1e-8,
        deadline=Inf,accept_candidate=nothing,acceptance_gradient_limit=0.0,
        dual_evaluator,analytic_reference=reference,
        analytic_cache=baseline_cache,warm_coordinate_sweeps=warm_sweeps)
    fast = B.fast_moment_newton_bound!(fast_lambda,base,graph,fast_workspace;
        max_inner,history=10,gradient_tol=1e-8,deadline=Inf,
        accept_candidate=nothing,acceptance_gradient_limit=0.0,
        dual_evaluator,analytic_reference=reference,
        fast_moment_cache=fast_cache,warm_coordinate_sweeps=warm_sweeps)
    (;baseline_lambda,fast_lambda,baseline_workspace,fast_workspace,
      baseline_cache,fast_cache,baseline,fast)
end

function assert_equivalent_bound(pair)
    @test pair.baseline.status == :converged
    @test pair.fast.status == :converged
    @test pair.fast.materialized_at_lambda
    @test pair.baseline.materialized_at_lambda
    @test pair.fast.gradient_norm <= 1e-8
    @test isapprox(pair.fast_lambda,pair.baseline_lambda;
                   atol=3e-8,rtol=3e-8)
    @test isapprox(pair.fast.value,pair.baseline.value;
                   atol=3e-10,rtol=3e-11)
    @test isapprox(pair.fast.final_gradient,pair.baseline.final_gradient;
                   atol=3e-8,rtol=3e-8)
    @test isapprox(pair.fast_workspace.means,pair.baseline_workspace.means;
                   atol=3e-8,rtol=3e-8)
    @test isapprox(pair.fast_workspace.log_plus,
                   pair.baseline_workspace.log_plus;
                   atol=4e-8,rtol=4e-8)
    @test isapprox(pair.fast_workspace.log_minus,
                   pair.baseline_workspace.log_minus;
                   atol=4e-8,rtol=4e-8)
    @test isapprox(pair.fast_workspace.probabilities,
                   pair.baseline_workspace.probabilities;
                   atol=4e-8,rtol=4e-8)
    @test all(entry -> entry.status == :accepted && entry.step > 0,
              pair.fast.newton_trace)
    @test all(diff([entry.value for entry in pair.fast.newton_trace]) .<=
              2e-12)
end

@testset "full fast-moment bound matches retained analytic Newton" begin
    graph = B.prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6],
                                  [1,2,5,6]],6;
                                 parity_signs=[1,-1,1,-1])
    lambda = [0.24,-0.31,0.47,-0.28,0.36,-0.19,0.52,-0.41,
              0.33,-0.27,0.44,-0.38,0.29,-0.46,0.21,-0.34]
    base = [-0.33,0.17,0.52,-0.28,0.41,-0.09]
    diagonal = [0.07,0.19,0.03,0.41,0.13,0.29]

    ordinary = solve_pair(graph,lambda,base,diagonal)
    assert_equivalent_bound(ordinary)
    @test ordinary.fast.fast_moment_safe_checks > 0

    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    centered = solve_pair(graph,lambda,base,diagonal;reference,warm_sweeps=1)
    assert_equivalent_bound(centered)

    zero_lambda = copy(lambda)
    zero_lambda[1] = 0.0
    fallback = solve_pair(graph,zero_lambda,base,diagonal;reference)
    assert_equivalent_bound(fallback)
    @test fallback.fast.fast_moment_fallback_checks >= 1
end

@testset "one Armijo-accepted Newton step retains the multiplier vector" begin
    graph = B.prepare_bethe_cccp([[1,2,3],[2,3,4],[1,3,4]],4)
    lambda = [0.31,-0.27,0.43,-0.19,0.36,-0.24,0.41,-0.33,0.22]
    original_lambda = copy(lambda)
    base = [-0.42,0.18,0.37,-0.23]
    diagonal = [0.08,0.17,0.26,0.11]
    workspace = B.DualWorkspace(graph;bit_diagonal=diagonal)
    cache = B.FastMomentNewtonBoundWorkspace(graph)
    initial_gradient = similar(lambda)
    initial_value = B.fast_analytic_dual_value_gradient!(initial_gradient,
        lambda,base,graph,workspace,cache.kernel.moments)

    first = B.fast_moment_newton_bound!(lambda,base,graph,workspace;
        max_inner=1,history=10,gradient_tol=1e-8,deadline=Inf,
        fast_moment_cache=cache)
    first_value = first.value
    first_lambda = copy(lambda)
    @test first.status == :iteration_limit
    @test first.iterations == 1
    @test length(first.newton_trace) == 1
    @test first.newton_trace[1].status == :accepted
    @test first.newton_trace[1].step > 0
    @test first_value < initial_value
    @test first_lambda != original_lambda

    second = B.fast_moment_newton_bound!(lambda,base,graph,workspace;
        max_inner=1,history=10,gradient_tol=1e-8,deadline=Inf,
        fast_moment_cache=cache)
    @test second.status in (:iteration_limit,:converged)
    @test second.value <= first_value+8eps(Float64)*(1+abs(first_value))
    @test lambda != first_lambda
end
