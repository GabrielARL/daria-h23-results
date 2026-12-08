#!/usr/bin/env julia

using LinearAlgebra
using Printf
using Statistics

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_flat_schwarz_preconditioner.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_fast_moment_newton.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))

const B = BetheCCCP

mutable struct KernelOutcome
    value::Float64
    status::Symbol
    products::Int
    residual_norm::Float64
end

struct NestedIterationState
    graph::B.BetheGraph
    lambda::Vector{Float64}
    base::Vector{Float64}
    dual::B.DualWorkspace
    coordinate::B.CoordinateWorkspace
    gradient::Vector{Float64}
    hessian::B.AnalyticDualHessianWorkspace
    pcg::B.FlatNewtonPCGWorkspace
    outcome::KernelOutcome
    gradient_scale::Float64
end

struct FlatIterationState
    graph::B.BetheGraph
    lambda::Vector{Float64}
    base::Vector{Float64}
    dual::B.DualWorkspace
    coordinate::B.CoordinateWorkspace
    gradient::Vector{Float64}
    hessian::B.FlatAnalyticDualHessianWorkspace
    pcg::B.FlatNewtonPCGWorkspace
    outcome::KernelOutcome
    gradient_scale::Float64
end

struct FastIterationState
    graph::B.BetheGraph
    lambda::Vector{Float64}
    base::Vector{Float64}
    dual::B.DualWorkspace
    gradient::Vector{Float64}
    cache::B.FastMomentNewtonWorkspace
    outcome::KernelOutcome
    gradient_scale::Float64
end

function nested_iteration!(state::NestedIterationState)
    value = B._analytic_dual_value_gradient!(state.gradient,state.lambda,
        state.base,state.graph,state.dual,state.coordinate,nothing)
    state.gradient_scale == 1.0 ||
        (@. state.gradient *= state.gradient_scale)
    B.update_analytic_dual_hessian!(state.hessian,state.dual,state.graph,
                                    state.coordinate) || error("nested Hessian failed")
    linear = B.pcg_newton_direction!(state.pcg.direction,state.gradient,
        state.graph,state.hessian,state.pcg.residual,state.pcg.preconditioned,
        state.pcg.search,state.pcg.product;deadline=Inf)
    state.outcome.value = value
    state.outcome.status = linear.status
    state.outcome.products = linear.products
    state.outcome.residual_norm = linear.residual_norm
    linear.products
end

function flat_iteration!(state::FlatIterationState)
    value = B._analytic_dual_value_gradient!(state.gradient,state.lambda,
        state.base,state.graph,state.dual,state.coordinate,nothing)
    state.gradient_scale == 1.0 ||
        (@. state.gradient *= state.gradient_scale)
    B.update_flat_analytic_dual_hessian!(state.hessian,state.dual,state.graph,
                                         state.coordinate) ||
        error("flat Hessian failed")
    linear = B.flat_pcg_newton_direction!(state.pcg,state.gradient,state.graph,
                                          state.hessian;deadline=Inf)
    state.outcome.value = value
    state.outcome.status = linear.status
    state.outcome.products = linear.products
    state.outcome.residual_norm = linear.residual_norm
    linear.products
end

function fast_iteration!(state::FastIterationState)
    value = B.fast_analytic_dual_value_gradient!(state.gradient,state.lambda,
        state.base,state.graph,state.dual,state.cache.moments)
    B.update_fast_moment_newton_hessian!(state.cache,state.dual) ||
        error("fast-moment Hessian failed")
    state.gradient_scale == 1.0 ||
        (@. state.gradient *= state.gradient_scale)
    linear = B.flat_schwarz_pcg_newton_direction!(state.cache.pcg,
        state.gradient,state.graph,state.cache.schwarz;deadline=Inf)
    state.outcome.value = value
    state.outcome.status = linear.status
    state.outcome.products = linear.products
    state.outcome.residual_norm = linear.residual_norm
    linear.products
end

function measured_iterations!(iteration!,state;repetitions=11)
    iteration!(state)
    iteration!(state)
    GC.gc(true)
    allocation = @allocated iteration!(state)
    samples = Vector{Float64}(undef,repetitions)
    for repetition in 1:repetitions
        started = time_ns()
        iteration!(state)
        samples[repetition] = (time_ns()-started)/1e6
    end
    (;median_ms=median(samples),minimum_ms=minimum(samples),
      maximum_ms=maximum(samples),allocation)
end

function actual_linear_residual!(buffer,state::NestedIterationState)
    B.dual_hessian_product!(buffer,state.pcg.direction,state.graph,state.hessian;
                            shifted=true)
    @. buffer += state.gradient
    norm(buffer)
end

function actual_linear_residual!(buffer,state::FlatIterationState)
    B.dual_hessian_product!(buffer,state.pcg.direction,state.graph,state.hessian;
                            shifted=true)
    @. buffer += state.gradient
    norm(buffer)
end


function actual_linear_residual!(buffer,state::FastIterationState)
    B.dual_hessian_product!(buffer,state.cache.pcg.direction,state.graph,
                            state.cache.hessian;shifted=true)
    @. buffer += state.gradient
    norm(buffer)
end

function benchmark_scenario(graph,lambda,base,diagonal,label,gradient_scale)
    edge_count = length(graph.edge_bits)
    nested = NestedIterationState(graph,copy(lambda),copy(base),
        B.DualWorkspace(graph;bit_diagonal=diagonal),
        B.CoordinateWorkspace(graph,lambda),zeros(edge_count),
        B.AnalyticDualHessianWorkspace(graph),B.FlatNewtonPCGWorkspace(graph),
        KernelOutcome(NaN,:unset,0,NaN),gradient_scale)
    flat = FlatIterationState(graph,copy(lambda),copy(base),
        B.DualWorkspace(graph;bit_diagonal=diagonal),
        B.CoordinateWorkspace(graph,lambda),zeros(edge_count),
        B.FlatAnalyticDualHessianWorkspace(graph),B.FlatNewtonPCGWorkspace(graph),
        KernelOutcome(NaN,:unset,0,NaN),gradient_scale)
    fast = FastIterationState(graph,copy(lambda),copy(base),
        B.DualWorkspace(graph;bit_diagonal=diagonal),zeros(edge_count),
        B.FastMomentNewtonWorkspace(graph),KernelOutcome(NaN,:unset,0,NaN),
        gradient_scale)

    nested_measurement = measured_iterations!(nested_iteration!,nested)
    flat_measurement = measured_iterations!(flat_iteration!,flat)
    fast_measurement = measured_iterations!(fast_iteration!,fast)

    @assert nested.outcome.status in (:converged,:iteration_limit)
    @assert flat.outcome.status in (:converged,:iteration_limit)
    @assert fast.outcome.status in (:converged,:iteration_limit)
    @assert isapprox(flat.outcome.value,nested.outcome.value;atol=1e-9,rtol=5e-13)
    @assert isapprox(fast.outcome.value,nested.outcome.value;atol=1e-9,rtol=5e-13)
    @assert isapprox(flat.gradient,nested.gradient;atol=5e-12,rtol=5e-12)
    @assert isapprox(fast.gradient,nested.gradient;atol=5e-12,rtol=5e-12)

    residual = zeros(edge_count)
    nested_residual = actual_linear_residual!(residual,nested)
    flat_residual = actual_linear_residual!(residual,flat)
    fast_residual = actual_linear_residual!(residual,fast)

    @printf("scenario=%s gradient_scale=%.1e gradient_inf=%.9e\n",label,
        gradient_scale,maximum(abs,nested.gradient))
    @printf("safe_checks=%d fallback_checks=%d bit_check_weight=%.1f:%.1f\n",
        fast.cache.moments.safe_checks,fast.cache.moments.fallback_checks,
        fast.cache.schwarz.bit_weight,fast.cache.schwarz.check_weight)
    for (label,state,measurement,residual_norm) in (
            ("analytic_nested",nested,nested_measurement,nested_residual),
            ("analytic_flat_only",flat,flat_measurement,flat_residual),
            ("fast_moment_schwarz_8_1",fast,fast_measurement,fast_residual))
        @printf("kernel=%s status=%s products=%d reported_residual=%.9e actual_residual=%.9e median_ms=%.6f min_ms=%.6f max_ms=%.6f allocated=%d\n",
            label,string(state.outcome.status),state.outcome.products,
            state.outcome.residual_norm,residual_norm,measurement.median_ms,
            measurement.minimum_ms,measurement.maximum_ms,
            measurement.allocation)
    end
    @printf("speedup_vs_nested=%.6f speedup_vs_flat_only=%.6f\n",
        nested_measurement.median_ms/fast_measurement.median_ms,
        flat_measurement.median_ms/fast_measurement.median_ms)
end

function main()
    BLAS.set_num_threads(1)
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    validate_synthetic_protocol_graph(graph)
    edge_count = length(graph.edge_bits)
    lambda = [0.27+0.035sin(edge/19) for edge in 1:edge_count]
    diagonal = [0.025+0.11mod(bit,17)/16 for bit in 1:graph.n]
    ordinary_base = [0.12sin(bit/23)-0.07cos(bit/41) for bit in 1:graph.n]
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
    benchmark_scenario(graph,lambda,ordinary_base,diagonal,"ordinary",1.0)
    benchmark_scenario(graph,lambda,cancellation_base,diagonal,
                       "late_newton_rhs_stress",1e-4)
end

main()
