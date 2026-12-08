#!/usr/bin/env julia

using Test
include(joinpath(@__DIR__,"bethe_cccp.jl"))
using .BetheCCCP

function solve_pair(;diagonal,centered)
    graph=prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
        parity_signs=[1,-1,1])
    initial=[0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1,-0.2,0.3,-0.1]
    base=[-0.7,0.2,0.4,1.2,-0.3,0.8]
    reference=[1.0,-1.0,1.0,1.0,-1.0,1.0]
    evaluator=centered ? BetheCCCP.centered_dual_evaluator(graph,reference) :
        BetheCCCP.dual_value_gradient!
    newton_lambda=copy(initial)
    fast_lambda=copy(initial)
    newton_workspace=BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    fast_workspace=BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    newton=analytic_sp_newton_bound!(newton_lambda,base,graph,newton_workspace;
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        dual_evaluator=evaluator,analytic_reference=centered ? reference : nothing)
    cache=BetheCCCP.FastLBFGSWorkspace(graph,fast_lambda)
    fast=fast_lbfgs_bound!(fast_lambda,base,graph,fast_workspace;
        max_inner=200,history=10,gradient_tol=1e-10,deadline=time()+30,
        dual_evaluator=evaluator,analytic_reference=centered ? reference : nothing,
        fast_lbfgs_workspace=cache,kkt_tolerance=1e-9)
    (;graph,newton_lambda,fast_lambda,newton_workspace,fast_workspace,newton,fast)
end

@testset "exact fast L-BFGS reaches the analytic Newton solution" begin
    for diagonal in (zeros(6),[0.0,0.2,1.0,3.0,0.5,2.0]), centered in (false,true)
        result=solve_pair(;diagonal,centered)
        @test result.newton.status==result.fast.status==:converged
        @test result.fast.warm_coordinate_sweeps==1
        @test result.fast.warm_coordinate_check_messages==length(result.fast_lambda)
        @test result.fast.pattern_evaluations==1
        @test result.fast.gradient_norm<=1e-9
        @test result.fast.bp_calls==result.fast.minsum_calls==0
        @test result.fast.decoder_derivative_calls==0
        @test all(diff(getproperty.(result.fast.lbfgs_trace,:value)).<=1e-9)
        @test isapprox(result.fast.value,result.newton.value;atol=2e-9,rtol=2e-11)
        @test isapprox(result.fast_workspace.means,result.newton_workspace.means;
            atol=2e-8,rtol=2e-8)
    end
end

@testset "fast L-BFGS validates budgets and reuses its cache" begin
    graph=prepare_bethe_cccp([[1,2,3]],3)
    lambda=zeros(3)
    base=[-0.4,0.2,0.7]
    workspace=BetheCCCP.DualWorkspace(graph)
    cache=BetheCCCP.FastLBFGSWorkspace(graph,lambda)
    first=fast_lbfgs_bound!(lambda,base,graph,workspace;
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        fast_lbfgs_workspace=cache,kkt_tolerance=1e-9)
    @test first.status==:converged
    repeated=fast_lbfgs_bound!(lambda,base,graph,workspace;
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        fast_lbfgs_workspace=cache,kkt_tolerance=1e-9)
    @test repeated.status==:converged
    @test repeated.gradient_norm<=1e-9
    @test_throws ArgumentError fast_lbfgs_bound!(zeros(3),base,graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=5,
        gradient_tol=1e-10,deadline=time()+30)
    timed=fast_lbfgs_bound!(zeros(3),base,graph,BetheCCCP.DualWorkspace(graph);
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()-1)
    @test timed.status==:time_limit
end
