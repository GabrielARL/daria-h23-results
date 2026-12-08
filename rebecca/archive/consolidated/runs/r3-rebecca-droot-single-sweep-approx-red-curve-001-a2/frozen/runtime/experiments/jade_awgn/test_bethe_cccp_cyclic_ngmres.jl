#!/usr/bin/env julia

using Random
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_cyclic_ngmres.jl"))
using .BetheCCCP

function solve_newton(initial,base,graph,diagonal;reference=nothing)
    lambda=copy(initial)
    workspace=BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    evaluator=reference===nothing ? BetheCCCP.dual_value_gradient! :
        BetheCCCP.centered_dual_evaluator(graph,reference)
    result=analytic_sp_newton_bound!(lambda,base,graph,workspace;
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        dual_evaluator=evaluator,analytic_reference=reference)
    (;lambda,workspace,result)
end

function solve_ngmres(initial,base,graph,diagonal;reference=nothing,
                      max_inner=2000,deadline=time()+30)
    lambda=copy(initial)
    workspace=BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    evaluator=reference===nothing ? BetheCCCP.dual_value_gradient! :
        BetheCCCP.centered_dual_evaluator(graph,reference)
    cache=BetheCCCP.CyclicNGMRESWorkspace(graph,lambda)
    result=BetheCCCP.cyclic_ngmres_bound!(lambda,base,graph,workspace;
        max_inner,history=5,gradient_tol=1e-10,deadline,
        dual_evaluator=evaluator,analytic_reference=reference,
        cyclic_ngmres_workspace=cache,kkt_tolerance=1e-9)
    (;lambda,workspace,result,cache)
end

function synthetic_graph_96()
    checks=[vcat([1+mod(check+offset,48) for offset in (0,7,19)],
                 [49+mod(check+offset,48) for offset in (0,11,23)])
            for check in 0:47]
    prepare_bethe_cccp(checks,96;
        parity_signs=[isodd(check) ? 1 : -1 for check in 1:48])
end

@testset "cyclic N-GMRES matches analytic Newton exactly" begin
    rng=MersenneTwister(20261126)
    graph=prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
        parity_signs=[1,-1,1])
    reference=[1.0,-1.0,1.0,1.0,-1.0,1.0]
    for trial in 1:8, centered in (false,true)
        base=trial==1 ? [80.0,-75.0,60.0,-55.0,40.0,-35.0] :
            4randn(rng,graph.n)
        diagonal=isodd(trial) ? zeros(graph.n) : 5rand(rng,graph.n)
        initial=2randn(rng,length(graph.edge_bits))
        selected_reference=centered ? reference : nothing
        oracle=solve_newton(initial,base,graph,diagonal;
            reference=selected_reference)
        candidate=solve_ngmres(initial,base,graph,diagonal;
            reference=selected_reference)
        @test oracle.result.status==:converged
        @test candidate.result.status==:converged
        @test candidate.result.gradient_norm<=1e-9
        @test candidate.result.pattern_evaluations==1
        @test candidate.result.materialized_at_lambda
        @test candidate.result.coordinate_sweeps==candidate.result.iterations
        @test candidate.result.ngmres_attempts==candidate.result.iterations
        @test candidate.result.bp_calls==candidate.result.minsum_calls==0
        @test candidate.result.decoder_derivative_calls==
              candidate.result.fallback_outputs==0
        @test isapprox(candidate.result.value,oracle.result.value;
            atol=2e-8,rtol=2e-10)
        @test isapprox(candidate.workspace.means,oracle.workspace.means;
            atol=2e-7,rtol=2e-7)
        values=getproperty.(candidate.result.ngmres_trace,:value)
        @test all(values[index]<=values[index-1]+
            2e-12*(1+abs(values[index-1])) for index in 2:length(values))
    end
end

@testset "fixed synthetic tangent reduces complete coordinate sweeps" begin
    graph=synthetic_graph_96()
    rng=MersenneTwister(20261126)
    base=4randn(rng,graph.n)
    diagonal=5rand(rng,graph.n)
    initial=2randn(rng,length(graph.edge_bits))

    coordinate_lambda=copy(initial)
    coordinate_workspace=BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate=coordinate_sp_bound!(coordinate_lambda,base,graph,
        coordinate_workspace;max_inner=2000,history=10,gradient_tol=1e-8,
        deadline=time()+30)

    ngmres_lambda=copy(initial)
    ngmres_workspace=BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    ngmres=BetheCCCP.cyclic_ngmres_bound!(ngmres_lambda,base,graph,
        ngmres_workspace;max_inner=2000,history=5,gradient_tol=1e-8,
        deadline=time()+30,cyclic_ngmres_workspace=
            BetheCCCP.CyclicNGMRESWorkspace(graph,ngmres_lambda))

    @test coordinate.status==ngmres.status==:converged
    @test ngmres.iterations<coordinate.iterations
    @test ngmres.gradient_norm<=1e-8
    @test isapprox(ngmres.value,coordinate.value;atol=2e-8,rtol=2e-10)
    @test isapprox(ngmres_workspace.means,coordinate_workspace.means;
        atol=2e-7,rtol=2e-7)
end

@testset "cyclic N-GMRES validation, cache reuse, and timeout" begin
    graph=prepare_bethe_cccp([[1,2,3]],3;parity_signs=[-1])
    base=[-0.4,0.2,0.7]
    lambda=zeros(3)
    cache=BetheCCCP.CyclicNGMRESWorkspace(graph,lambda)
    first=BetheCCCP.cyclic_ngmres_bound!(lambda,base,graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=5,
        gradient_tol=1e-10,deadline=time()+30,
        cyclic_ngmres_workspace=cache,kkt_tolerance=1e-9)
    @test first.status==:converged
    repeated=BetheCCCP.cyclic_ngmres_bound!(lambda,base,graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=5,
        gradient_tol=1e-10,deadline=time()+30,
        cyclic_ngmres_workspace=cache,kkt_tolerance=1e-9)
    @test repeated.status==:converged
    @test repeated.gradient_norm<=1e-9
    @test_throws ArgumentError BetheCCCP.cyclic_ngmres_bound!(zeros(3),base,
        graph,BetheCCCP.DualWorkspace(graph);max_inner=80,history=4,
        gradient_tol=1e-10,deadline=time()+30)
    timed=BetheCCCP.cyclic_ngmres_bound!(zeros(3),base,graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=5,
        gradient_tol=1e-10,deadline=time()-1)
    @test timed.status==:time_limit
    @test timed.coordinate_sweeps==0
    @test timed.bp_calls==timed.minsum_calls==timed.fallback_outputs==0
end
