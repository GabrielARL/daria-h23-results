#!/usr/bin/env julia

using Printf
using Random
using Statistics

const RUNTIME_ROOT=normpath(joinpath(@__DIR__,"..",".."))
include(joinpath(RUNTIME_ROOT,"experiments","jade_awgn","bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(RUNTIME_ROOT,"experiments","jade_awgn",
    "bethe_cccp_cyclic_ngmres.jl"))
using .BetheCCCP

function synthetic_problem()
    checks=[vcat([1+mod(check+offset,48) for offset in (0,7,19)],
                 [49+mod(check+offset,48) for offset in (0,11,23)])
            for check in 0:47]
    graph=prepare_bethe_cccp(checks,96;
        parity_signs=[isodd(check) ? 1 : -1 for check in 1:48])
    rng=MersenneTwister(20261126)
    base=4randn(rng,graph.n)
    diagonal=5rand(rng,graph.n)
    initial=2randn(rng,length(graph.edge_bits))
    (;graph,base,diagonal,initial)
end

function solve_coordinate(problem)
    lambda=copy(problem.initial)
    workspace=BetheCCCP.DualWorkspace(problem.graph;
        bit_diagonal=problem.diagonal)
    result=coordinate_sp_bound!(lambda,problem.base,problem.graph,workspace;
        max_inner=2000,history=10,gradient_tol=1e-8,deadline=time()+30)
    (;lambda,workspace,result)
end

function solve_ngmres(problem,cache)
    lambda=copy(problem.initial)
    workspace=BetheCCCP.DualWorkspace(problem.graph;
        bit_diagonal=problem.diagonal)
    result=BetheCCCP.cyclic_ngmres_bound!(lambda,problem.base,problem.graph,
        workspace;max_inner=2000,history=5,gradient_tol=1e-8,
        deadline=time()+30,cyclic_ngmres_workspace=cache)
    (;lambda,workspace,result)
end

function timed_call(operation)
    started=time_ns()
    result=operation()
    elapsed=(time_ns()-started)/1e9
    (;elapsed,result)
end

function main()
    Threads.nthreads()==1 || error("benchmark requires one Julia thread")
    problem=synthetic_problem()
    cache=BetheCCCP.CyclicNGMRESWorkspace(problem.graph,problem.initial)
    # Full warm-up for both arms before alternating measured order.
    solve_coordinate(problem)
    solve_ngmres(problem,cache)
    coordinate_times=Float64[]
    ngmres_times=Float64[]
    coordinate_result=nothing
    ngmres_result=nothing
    for pair in 1:31
        order=isodd(pair) ? (:coordinate,:ngmres) : (:ngmres,:coordinate)
        for arm in order
            if arm==:coordinate
                measured=timed_call(()->solve_coordinate(problem))
                push!(coordinate_times,measured.elapsed)
                coordinate_result=measured.result
            else
                measured=timed_call(()->solve_ngmres(problem,cache))
                push!(ngmres_times,measured.elapsed)
                ngmres_result=measured.result
            end
        end
    end
    coordinate=coordinate_result.result
    ngmres=ngmres_result.result
    coordinate.status==ngmres.status==:converged || error("solver did not converge")
    isapprox(coordinate.value,ngmres.value;atol=2e-8,rtol=2e-10) ||
        error("dual optima disagree")
    maximum(abs,coordinate_result.workspace.means-
        ngmres_result.workspace.means)<=2e-7 || error("bit means disagree")
    coordinate_median=median(coordinate_times)
    ngmres_median=median(ngmres_times)
    @printf("graph_bits=%d checks=%d edges=%d\n",problem.graph.n,
        length(problem.graph.checks),length(problem.graph.edge_bits))
    @printf("coordinate_status=%s sweeps=%d residual=%.12g median_ms=%.6f\n",
        coordinate.status,coordinate.iterations,coordinate.gradient_norm,
        1e3coordinate_median)
    @printf("ngmres_status=%s sweeps=%d residual=%.12g median_ms=%.6f accepted=%d resets=%d\n",
        ngmres.status,ngmres.iterations,ngmres.gradient_norm,1e3ngmres_median,
        ngmres.ngmres_accepted,ngmres.ngmres_history_resets)
    @printf("sweep_reduction=%.6fx warmed_speedup=%.6fx\n",
        coordinate.iterations/ngmres.iterations,coordinate_median/ngmres_median)
end

main()
