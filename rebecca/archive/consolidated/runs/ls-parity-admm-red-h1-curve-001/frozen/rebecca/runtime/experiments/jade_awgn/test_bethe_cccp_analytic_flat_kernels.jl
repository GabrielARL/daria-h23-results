using Test
using Random
using LinearAlgebra

include("bethe_cccp.jl")
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))

const B = BetheCCCP

function repeated_hessian_products!(result,direction,graph,hessian,repetitions)
    for _ in 1:repetitions
        B.dual_hessian_product!(result,direction,graph,hessian;shifted=true)
    end
    nothing
end

function repeated_preconditioners!(result,residual,graph,hessian,repetitions)
    for _ in 1:repetitions
        B.apply_dual_preconditioner!(result,residual,graph,hessian)
    end
    nothing
end

function analytic_state(graph; seed=17, zero_edge=0, structured_fields=false)
    rng = MersenneTwister(seed)
    edge_count = length(graph.edge_bits)
    lambda = if structured_fields
        [0.2+0.01sin(edge) for edge in 1:edge_count]
    else
        values = 0.15 .+ 0.12randn(rng,edge_count)
        @inbounds for edge in eachindex(values)
            abs(values[edge]) < 0.01 && (values[edge] += 0.037)
        end
        values
    end
    zero_edge > 0 && (lambda[zero_edge] = 0.0)
    base_field = 0.2randn(rng,graph.n)
    bit_diagonal = 0.03 .+ 0.02rand(rng,graph.n)
    workspace = B.DualWorkspace(graph;bit_diagonal)
    coordinate = B.CoordinateWorkspace(graph,lambda)
    gradient = zeros(edge_count)
    value = B._analytic_dual_value_gradient!(gradient,lambda,base_field,
        graph,workspace,coordinate,nothing)
    @assert isfinite(value)
    (;rng,lambda,base_field,workspace,coordinate,gradient,value)
end

function compare_nested_and_flat(graph,state)
    nested = B.AnalyticDualHessianWorkspace(graph)
    flat = B.FlatAnalyticDualHessianWorkspace(graph)
    @test B.update_analytic_dual_hessian!(nested,state.workspace,graph,
                                          state.coordinate)
    @test B.update_flat_analytic_dual_hessian!(flat,state.workspace,graph,
                                               state.coordinate)
    @test flat.bit_variances == nested.bit_variances
    @test flat.shift == nested.shift
    @test flat.structured == nested.structured

    for check in eachindex(graph.checks)
        degree = length(graph.checks[check])
        materialized = zeros(degree,degree)
        B.materialize_flat_check_covariance!(materialized,flat,graph,check)
        @test materialized ≈ nested.covariances[check] atol=4e-15 rtol=4e-14
    end

    direction = randn(state.rng,length(graph.edge_bits))
    nested_product = similar(direction)
    flat_product = similar(direction)
    for shifted in (false,true)
        B.dual_hessian_product!(nested_product,direction,graph,nested;shifted)
        B.dual_hessian_product!(flat_product,direction,graph,flat;shifted)
        @test flat_product ≈ nested_product atol=2e-13 rtol=2e-13
    end

    residual = randn(state.rng,length(direction))
    nested_preconditioned = similar(residual)
    flat_preconditioned = similar(residual)
    B.apply_dual_preconditioner!(nested_preconditioned,residual,graph,nested)
    B.apply_dual_preconditioner!(flat_preconditioned,residual,graph,flat)
    @test flat_preconditioned ≈ nested_preconditioned atol=3e-12 rtol=3e-12

    nested_vectors = [zeros(length(direction)) for _ in 1:5]
    flat_pcg = B.FlatNewtonPCGWorkspace(graph)
    nested_result = B.pcg_newton_direction!(nested_vectors[1],state.gradient,
        graph,nested,nested_vectors[2],nested_vectors[3],nested_vectors[4],
        nested_vectors[5];deadline=Inf)
    flat_result = B.flat_pcg_newton_direction!(flat_pcg,state.gradient,graph,flat;
                                               deadline=Inf)
    @test flat_result.status == nested_result.status
    @test flat_result.iterations == nested_result.iterations
    @test flat_result.products == nested_result.products
    @test flat_pcg.direction ≈ nested_vectors[1] atol=2e-10 rtol=2e-10
    nothing
end

@testset "flat analytic kernels preserve the exact Newton system" begin
    graph = B.prepare_bethe_cccp([[1,2,3],[2,3,4,5],[1,4,5],[1,2,4,6]],6)
    compare_nested_and_flat(graph,analytic_state(graph))

    # theta=-2lambda is exactly zero on the first edge, forcing the retained
    # dense covariance fallback for that check.
    dense_state = analytic_state(graph;seed=23,zero_edge=1)
    compare_nested_and_flat(graph,dense_state)
end

@testset "protocol-scale synthetic structure and allocation-free hot calls" begin
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    @test validate_synthetic_protocol_graph(graph)
    # Moderate deterministic nonzero fields exercise the rank-one structured
    # hot path without invoking its exact numerical-safety fallback.
    state = analytic_state(graph;seed=31,structured_fields=true)
    nested = B.AnalyticDualHessianWorkspace(graph)
    flat = B.FlatAnalyticDualHessianWorkspace(graph)
    @test B.update_analytic_dual_hessian!(nested,state.workspace,graph,
                                          state.coordinate)
    @test B.update_flat_analytic_dual_hessian!(flat,state.workspace,graph,
                                               state.coordinate)
    @test all(flat.structured)
    @test !any(flat.dense_preconditioner)

    direction = randn(state.rng,length(graph.edge_bits))
    result = similar(direction)
    residual = randn(state.rng,length(direction))
    preconditioned = similar(residual)
    for _ in 1:3
        B.dual_hessian_product!(result,direction,graph,flat;shifted=true)
        B.apply_dual_preconditioner!(preconditioned,residual,graph,flat)
    end
    repeated_hessian_products!(result,direction,graph,flat,1)
    repeated_preconditioners!(preconditioned,residual,graph,flat,1)
    hessian_allocations = @allocated repeated_hessian_products!(
        result,direction,graph,flat,10)
    preconditioner_allocations = @allocated repeated_preconditioners!(
        preconditioned,residual,graph,flat,10)
    @test hessian_allocations == 0
    @test preconditioner_allocations == 0

    nested_result = similar(result)
    B.dual_hessian_product!(nested_result,direction,graph,nested;shifted=true)
    @test result ≈ nested_result atol=2e-12 rtol=2e-12
end

