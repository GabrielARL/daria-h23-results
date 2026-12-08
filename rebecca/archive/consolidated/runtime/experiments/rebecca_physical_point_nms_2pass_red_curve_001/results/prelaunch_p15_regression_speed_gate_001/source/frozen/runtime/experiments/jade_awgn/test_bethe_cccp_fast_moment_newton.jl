#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_flat_schwarz_preconditioner.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_fast_moment_newton.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))

const B = BetheCCCP

function materialized_nested_covariance(h,check)
    copy(h.covariances[check])
end

function materialized_fast_covariance(h,graph,check)
    degree = length(graph.checks[check])
    result = zeros(degree,degree)
    B.materialize_flat_check_covariance!(result,h,graph,check)
end

function compare_fast_moment_newton(graph,lambda,base,diagonal;
                                    reference=nothing)
    edge_count = length(graph.edge_bits)
    current_dual = B.DualWorkspace(graph;bit_diagonal=diagonal)
    current_coordinate = B.CoordinateWorkspace(graph,lambda)
    current_gradient = zeros(edge_count)
    current_value = if reference === nothing
        B.analytic_dual_value_gradient!(current_gradient,lambda,base,graph,
                                        current_dual,current_coordinate)
    else
        B.analytic_centered_dual_value_gradient!(current_gradient,lambda,base,
            graph,current_dual,current_coordinate,reference)
    end
    nested = B.AnalyticDualHessianWorkspace(graph)
    @test B.update_analytic_dual_hessian!(nested,current_dual,graph,
                                          current_coordinate)

    fast_dual = B.DualWorkspace(graph;bit_diagonal=diagonal)
    fast_gradient = zeros(edge_count)
    cache = B.FastMomentNewtonWorkspace(graph)
    fast_result = if reference === nothing
        B.fast_moment_newton_direction!(cache,fast_gradient,lambda,base,
                                        fast_dual;deadline=Inf)
    else
        B.fast_centered_moment_newton_direction!(cache,fast_gradient,lambda,
            base,fast_dual,reference;deadline=Inf)
    end
    @test fast_result.status in (:converged,:iteration_limit)
    @test isapprox(fast_result.value,current_value;atol=5e-12,rtol=4e-13)
    @test isapprox(fast_gradient,current_gradient;atol=4e-12,rtol=4e-12)
    @test isapprox(cache.hessian.bit_variances,nested.bit_variances;
                   atol=2e-14,rtol=3e-13)
    @test isapprox(cache.hessian.shift,nested.shift;atol=2e-22,rtol=3e-13)
    @test cache.schwarz.check_weight == 1.0
    @test cache.schwarz.bit_weight == 8.0

    for check in eachindex(graph.checks)
        @test isapprox(materialized_fast_covariance(cache.hessian,graph,check),
                       materialized_nested_covariance(nested,check);
                       atol=5e-12,rtol=5e-11)
    end

    rng = MersenneTwister(441+edge_count)
    direction = randn(rng,edge_count)
    nested_product = similar(direction)
    fast_product = similar(direction)
    for shifted in (false,true)
        B.dual_hessian_product!(nested_product,direction,graph,nested;shifted)
        B.dual_hessian_product!(fast_product,direction,graph,cache.hessian;
                                shifted)
        @test isapprox(fast_product,nested_product;atol=8e-12,rtol=8e-12)
    end

    # Tighten the production forcing rule by scaling the same RHS.  Both PCG
    # methods then approximate the unique direction of the same shifted exact
    # Newton system closely despite using different preconditioners.
    linear_gradient = current_gradient .* 1e-10
    nested_vectors = [zeros(edge_count) for _ in 1:5]
    nested_linear = B.pcg_newton_direction!(nested_vectors[1],linear_gradient,
        graph,nested,nested_vectors[2],nested_vectors[3],nested_vectors[4],
        nested_vectors[5];deadline=Inf)
    fast_linear = B.flat_schwarz_pcg_newton_direction!(cache.pcg,
        linear_gradient,graph,cache.schwarz;deadline=Inf)
    @test nested_linear.status == :converged
    @test fast_linear.status == :converged
    relative_direction_error = norm(cache.pcg.direction-nested_vectors[1]) /
        max(norm(nested_vectors[1]),eps(Float64))
    @test relative_direction_error <= 3e-5
    B.dual_hessian_product!(fast_product,cache.pcg.direction,graph,
                            cache.hessian;shifted=true)
    @test norm(fast_product+linear_gradient) <=
        fast_linear.relative_tolerance*norm(linear_gradient)*(1+2e-12)
    cache,fast_dual,fast_gradient
end

@testset "fast moments drive the unchanged exact Newton system" begin
    graph = B.prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6],
                                  [1,2,5,6]],6;
                                 parity_signs=[1,-1,1,-1])
    lambda = [0.24,-0.31,0.47,-0.28,0.36,-0.19,0.52,-0.41,
              0.33,-0.27,0.44,-0.38,0.29,-0.46,0.21,-0.34]
    base = [-0.33,0.17,0.52,-0.28,0.41,-0.09]
    diagonal = [0.07,0.19,0.03,0.41,0.13,0.29]

    ordinary,_,_ = compare_fast_moment_newton(graph,lambda,base,diagonal)
    @test ordinary.moments.safe_checks == length(graph.checks)
    @test ordinary.moments.fallback_checks == 0

    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    centered,_,_ = compare_fast_moment_newton(graph,lambda,base,diagonal;
                                               reference)
    @test centered.moments.safe_checks == length(graph.checks)

    zero_lambda = copy(lambda)
    zero_lambda[1] = 0.0
    fallback,_,_ = compare_fast_moment_newton(graph,zero_lambda,base,diagonal)
    @test fallback.moments.fallback_checks >= 1
    @test !fallback.hessian.structured[1]

    fallback_centered,_,_ = compare_fast_moment_newton(graph,zero_lambda,base,
                                                        diagonal;reference)
    @test fallback_centered.moments.fallback_checks >= 1
end

function protocol_candidate_state()
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    validate_synthetic_protocol_graph(graph)
    edge_count = length(graph.edge_bits)
    lambda = [0.27+0.035sin(edge/19) for edge in 1:edge_count]
    base = [0.12sin(bit/23)-0.07cos(bit/41) for bit in 1:graph.n]
    diagonal = [0.025+0.11mod(bit,17)/16 for bit in 1:graph.n]
    dual = B.DualWorkspace(graph;bit_diagonal=diagonal)
    gradient = zeros(edge_count)
    cache = B.FastMomentNewtonWorkspace(graph)
    (;graph,lambda,base,dual,gradient,cache)
end

function repeated_fast_moment_newton!(state,repetitions)
    products = 0
    for _ in 1:repetitions
        result = B.fast_moment_newton_direction!(state.cache,state.gradient,
            state.lambda,state.base,state.dual;deadline=Inf)
        products += result.products
    end
    products
end

@testset "protocol-scale complete kernel is allocation free after warmup" begin
    state = protocol_candidate_state()
    for _ in 1:2
        B.fast_moment_newton_direction!(state.cache,state.gradient,state.lambda,
            state.base,state.dual;deadline=Inf)
        result = B.fast_moment_newton_direction!(state.cache,state.gradient,
            state.lambda,state.base,state.dual;deadline=Inf)
        @test result.status in (:converged,:iteration_limit)
    end
    @test state.cache.moments.safe_checks == length(state.graph.checks)
    @test state.cache.moments.fallback_checks == 0
    @test @allocated(repeated_fast_moment_newton!(state,1)) == 0
    @test @allocated(B.update_flat_analytic_dual_hessian_from_fast_moments!(
        state.cache.hessian,state.dual,state.cache.moments,state.graph)) == 0

    # The public update restores the preregistered fixed weighting even if a
    # caller changed the mutable lower-level Schwarz object between calls.
    state.cache.schwarz.check_weight = 3.0
    state.cache.schwarz.bit_weight = 5.0
    B.update_fast_moment_newton_hessian!(state.cache,state.dual)
    @test state.cache.schwarz.check_weight == 1.0
    @test state.cache.schwarz.bit_weight == 8.0
end
