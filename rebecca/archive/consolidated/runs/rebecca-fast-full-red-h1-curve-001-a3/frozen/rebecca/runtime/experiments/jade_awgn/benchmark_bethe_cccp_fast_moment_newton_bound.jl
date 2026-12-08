#!/usr/bin/env julia

using LinearAlgebra
using Printf
using Statistics

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_flat_schwarz_preconditioner.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_fast_moment_newton.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_fast_moment_newton_bound.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))

const B = BetheCCCP

mutable struct BoundOutcome
    status::Symbol
    iterations::Int
    evaluations::Int
    products::Int
    value::Float64
    gradient_norm::Float64
    backtracks::Int
end

struct NestedBoundState
    graph::B.BetheGraph
    initial_lambda::Vector{Float64}
    lambda::Vector{Float64}
    base::Vector{Float64}
    workspace::B.DualWorkspace
    cache::B.AnalyticSolverCache
    outcome::BoundOutcome
end

struct FastBoundState
    graph::B.BetheGraph
    initial_lambda::Vector{Float64}
    lambda::Vector{Float64}
    base::Vector{Float64}
    workspace::B.DualWorkspace
    cache::B.FastMomentNewtonBoundWorkspace
    outcome::BoundOutcome
end

function nested_bound!(state::NestedBoundState)
    copyto!(state.lambda,state.initial_lambda)
    # The production cache assumes persistent multipliers.  The benchmark
    # intentionally replays the same initial multiplier vector every sample.
    B.reset_coordinate_workspace!(state.cache.coordinate,state.graph,
                                  state.lambda) || error("coordinate reset failed")
    result = B.analytic_sp_newton_bound!(state.lambda,state.base,state.graph,
        state.workspace;max_inner=80,history=10,gradient_tol=1e-8,
        deadline=Inf,accept_candidate=nothing,acceptance_gradient_limit=0.0,
        analytic_cache=state.cache,warm_coordinate_sweeps=1)
    state.outcome.status = result.status
    state.outcome.iterations = result.iterations
    state.outcome.evaluations = result.evaluations
    state.outcome.products = result.hessian_products
    state.outcome.value = result.value
    state.outcome.gradient_norm = result.gradient_norm
    state.outcome.backtracks = sum(entry -> entry.step < 1.0,
                                   result.newton_trace)
    result.iterations
end

function fast_bound!(state::FastBoundState)
    copyto!(state.lambda,state.initial_lambda)
    result = B.fast_moment_newton_bound!(state.lambda,state.base,state.graph,
        state.workspace;max_inner=80,history=10,gradient_tol=1e-8,
        deadline=Inf,accept_candidate=nothing,acceptance_gradient_limit=0.0,
        fast_moment_cache=state.cache,warm_coordinate_sweeps=1)
    state.outcome.status = result.status
    state.outcome.iterations = result.iterations
    state.outcome.evaluations = result.evaluations
    state.outcome.products = result.hessian_products
    state.outcome.value = result.value
    state.outcome.gradient_norm = result.gradient_norm
    state.outcome.backtracks = result.line_search_backtracks
    result.iterations
end

function timed_call!(call!,state)
    started = time_ns()
    call!(state)
    (time_ns()-started)/1e6
end

function main()
    BLAS.set_num_threads(1)
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    validate_synthetic_protocol_graph(graph)
    edge_count = length(graph.edge_bits)
    initial_lambda = [0.35+0.015sin(edge/17) for edge in 1:edge_count]
    base = [0.16sin(bit/23)+0.08cos(bit/37) for bit in 1:graph.n]
    diagonal = [0.03+0.15mod(bit,19)/18 for bit in 1:graph.n]

    nested_lambda = copy(initial_lambda)
    fast_lambda = copy(initial_lambda)
    nested = NestedBoundState(graph,initial_lambda,nested_lambda,base,
        B.DualWorkspace(graph;bit_diagonal=diagonal),
        B.AnalyticSolverCache(graph,nested_lambda),
        BoundOutcome(:unset,0,0,0,NaN,NaN,0))
    fast = FastBoundState(graph,initial_lambda,fast_lambda,base,
        B.DualWorkspace(graph;bit_diagonal=diagonal),
        B.FastMomentNewtonBoundWorkspace(graph),
        BoundOutcome(:unset,0,0,0,NaN,NaN,0))

    # Compile and populate every reusable buffer before measurement.
    nested_bound!(nested)
    fast_bound!(fast)
    nested_bound!(nested)
    fast_bound!(fast)
    @assert nested.outcome.status == :converged
    @assert fast.outcome.status == :converged
    @assert isapprox(fast.lambda,nested.lambda;atol=4e-8,rtol=4e-8)
    @assert isapprox(fast.outcome.value,nested.outcome.value;
                     atol=2e-8,rtol=2e-11)

    GC.gc(true)
    nested_allocated = @allocated nested_bound!(nested)
    fast_allocated = @allocated fast_bound!(fast)

    repetitions = 8
    nested_times = Vector{Float64}(undef,repetitions)
    fast_times = Vector{Float64}(undef,repetitions)
    for repetition in 1:repetitions
        if isodd(repetition)
            nested_times[repetition] = timed_call!(nested_bound!,nested)
            fast_times[repetition] = timed_call!(fast_bound!,fast)
        else
            fast_times[repetition] = timed_call!(fast_bound!,fast)
            nested_times[repetition] = timed_call!(nested_bound!,nested)
        end
    end

    @assert nested.outcome.status == :converged
    @assert fast.outcome.status == :converged
    @assert isapprox(fast.lambda,nested.lambda;atol=4e-8,rtol=4e-8)
    @assert isapprox(fast.outcome.value,nested.outcome.value;
                     atol=2e-8,rtol=2e-11)

    @printf("bits=%d checks=%d edges=%d max_bit_degree=%d max_check_degree=%d warm_sweeps=1 gradient_tol=1e-8\n",
        graph.n,length(graph.checks),edge_count,maximum(graph.degrees),
        maximum(length,graph.checks))
    @printf("solver=analytic_nested status=%s iterations=%d evaluations=%d products=%d gradient_inf=%.9e value=%.12e median_ms=%.6f min_ms=%.6f max_ms=%.6f allocated=%d\n",
        string(nested.outcome.status),nested.outcome.iterations,
        nested.outcome.evaluations,nested.outcome.products,
        nested.outcome.gradient_norm,nested.outcome.value,median(nested_times),
        minimum(nested_times),maximum(nested_times),nested_allocated)
    @printf("solver=fast_moment_schwarz_8_1 status=%s iterations=%d evaluations=%d products=%d gradient_inf=%.9e value=%.12e backtracks=%d safe_checks=%d fallback_checks=%d median_ms=%.6f min_ms=%.6f max_ms=%.6f allocated=%d\n",
        string(fast.outcome.status),fast.outcome.iterations,
        fast.outcome.evaluations,fast.outcome.products,
        fast.outcome.gradient_norm,fast.outcome.value,fast.outcome.backtracks,
        fast.cache.kernel.moments.safe_checks,
        fast.cache.kernel.moments.fallback_checks,median(fast_times),
        minimum(fast_times),maximum(fast_times),fast_allocated)
    @printf("full_bound_speedup=%.6f allocation_ratio=%.6f lambda_max_difference=%.9e value_difference=%.9e\n",
        median(nested_times)/median(fast_times),
        nested_allocated/max(fast_allocated,1),
        maximum(abs,fast.lambda-nested.lambda),
        abs(fast.outcome.value-nested.outcome.value))
end

main()
