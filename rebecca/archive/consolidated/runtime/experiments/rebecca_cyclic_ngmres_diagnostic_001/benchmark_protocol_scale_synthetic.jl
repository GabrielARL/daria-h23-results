#!/usr/bin/env julia

using Printf
using Random
using Statistics

const RUNTIME_ROOT=normpath(joinpath(@__DIR__,"..",".."))
include(joinpath(RUNTIME_ROOT,"experiments","jade_awgn","bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(RUNTIME_ROOT,"experiments","jade_awgn",
    "bethe_cccp_cyclic_ngmres.jl"))
using .BetheCCCP

function protocol_scale_synthetic_problem()
    n=10200
    checks=Vector{Vector{Int}}(undef,7452)
    for check in eachindex(checks)
        first=mod(4(check-1),n)+1
        variables=[first,mod(first+1702-1,n)+1,
            mod(first+3401-1,n)+1,mod(first+5099-1,n)+1]
        check<=6204 && push!(variables,mod(first+8501-1,n)+1)
        checks[check]=variables
    end
    graph=prepare_bethe_cccp(checks,n;
        parity_signs=[isodd(check) ? 1 : -1 for check in eachindex(checks)])
    rng=MersenneTwister(20261126)
    base=4randn(rng,n)
    diagonal=5rand(rng,n)
    initial=2randn(rng,length(graph.edge_bits))
    (;graph,base,diagonal,initial)
end

function median_seconds(operation,repetitions)
    samples=Vector{Float64}(undef,repetitions)
    for repetition in 1:repetitions
        started=time_ns()
        operation()
        samples[repetition]=(time_ns()-started)/1e9
    end
    median(samples)
end

function main()
    Threads.nthreads()==1 || error("diagnostic requires one Julia thread")
    problem=protocol_scale_synthetic_problem()
    graph=problem.graph
    edges=length(graph.edge_bits)
    lambda=copy(problem.initial)
    coordinate=BetheCCCP.CoordinateWorkspace(graph,lambda)
    dual=BetheCCCP.DualWorkspace(graph;bit_diagonal=problem.diagonal)
    moments=BetheCCCP.FastParityMomentWorkspace(graph)
    gradient=zeros(edges)

    # Compile each measured kernel.
    BetheCCCP.reset_coordinate_workspace!(coordinate,graph,lambda)
    BetheCCCP.coordinate_sweep!(lambda,problem.base,graph,problem.diagonal,
        coordinate;deadline=Inf)
    BetheCCCP.fast_analytic_dual_value_gradient!(gradient,lambda,problem.base,
        graph,dual,moments)
    BetheCCCP.dual_value_gradient!(gradient,lambda,problem.base,graph,dual)

    sweep_times=Float64[]
    for _ in 1:21
        copyto!(lambda,problem.initial)
        BetheCCCP.reset_coordinate_workspace!(coordinate,graph,lambda)
        started=time_ns()
        BetheCCCP.coordinate_sweep!(lambda,problem.base,graph,
            problem.diagonal,coordinate;deadline=Inf)
        push!(sweep_times,(time_ns()-started)/1e9)
    end
    copyto!(lambda,problem.initial)
    BetheCCCP.reset_coordinate_workspace!(coordinate,graph,lambda)
    sweep_allocated=@allocated BetheCCCP.coordinate_sweep!(lambda,problem.base,
        graph,problem.diagonal,coordinate;deadline=Inf)

    copyto!(lambda,problem.initial)
    fast_eval_seconds=median_seconds(()->
        BetheCCCP.fast_analytic_dual_value_gradient!(gradient,lambda,
            problem.base,graph,dual,moments),31)
    fast_eval_allocated=@allocated BetheCCCP.fast_analytic_dual_value_gradient!(
        gradient,lambda,problem.base,graph,dual,moments)
    pattern_eval_seconds=median_seconds(()->
        BetheCCCP.dual_value_gradient!(gradient,lambda,problem.base,graph,dual),11)
    pattern_eval_allocated=@allocated BetheCCCP.dual_value_gradient!(gradient,
        lambda,problem.base,graph,dual)

    coordinate_lambda=copy(problem.initial)
    coordinate_dual=BetheCCCP.DualWorkspace(graph;bit_diagonal=problem.diagonal)
    coordinate_sp_bound!(coordinate_lambda,problem.base,graph,coordinate_dual;
        max_inner=1,history=10,gradient_tol=1e-8,deadline=time()+30)
    copyto!(coordinate_lambda,problem.initial)
    coordinate_measurement=@timed coordinate_sp_bound!(coordinate_lambda,
        problem.base,graph,coordinate_dual;max_inner=200,history=10,
        gradient_tol=1e-8,deadline=time()+30)

    ngmres_lambda=copy(problem.initial)
    ngmres_dual=BetheCCCP.DualWorkspace(graph;bit_diagonal=problem.diagonal)
    ngmres_cache=BetheCCCP.CyclicNGMRESWorkspace(graph,ngmres_lambda)
    BetheCCCP.cyclic_ngmres_bound!(ngmres_lambda,problem.base,graph,ngmres_dual;
        max_inner=1,history=5,gradient_tol=1e-8,deadline=time()+30,
        cyclic_ngmres_workspace=ngmres_cache)
    copyto!(ngmres_lambda,problem.initial)
    ngmres_measurement=@timed BetheCCCP.cyclic_ngmres_bound!(ngmres_lambda,
        problem.base,graph,ngmres_dual;max_inner=200,history=5,
        gradient_tol=1e-8,deadline=time()+30,
        cyclic_ngmres_workspace=ngmres_cache)

    coordinate_result=coordinate_measurement.value
    ngmres_result=ngmres_measurement.value
    @printf("graph_bits=%d checks=%d edges=%d\n",graph.n,length(graph.checks),edges)
    @printf("coordinate_sweep_median_ms=%.6f allocated_bytes=%d\n",
        1e3median(sweep_times),sweep_allocated)
    @printf("fast_exact_dual_eval_median_ms=%.6f allocated_bytes=%d\n",
        1e3fast_eval_seconds,fast_eval_allocated)
    @printf("pattern_oracle_eval_median_ms=%.6f allocated_bytes=%d\n",
        1e3pattern_eval_seconds,pattern_eval_allocated)
    @printf("coordinate_200_status=%s sweeps=%d residual=%.12g seconds=%.6f allocated_bytes=%d\n",
        coordinate_result.status,coordinate_result.iterations,
        coordinate_result.gradient_norm,coordinate_measurement.time,
        coordinate_measurement.bytes)
    @printf("ngmres_status=%s sweeps=%d residual=%.12g seconds=%.6f allocated_bytes=%d accepted=%d resets=%d pattern_safeguards=%d\n",
        ngmres_result.status,ngmres_result.iterations,ngmres_result.gradient_norm,
        ngmres_measurement.time,ngmres_measurement.bytes,
        ngmres_result.ngmres_accepted,ngmres_result.ngmres_history_resets,
        ngmres_result.coordinate_pattern_safeguards)
end

main()
