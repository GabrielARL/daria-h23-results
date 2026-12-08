#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_flat_schwarz_preconditioner.jl"))
include(joinpath(@__DIR__,"..","rebecca_analytic_flat_kernel_001",
                 "synthetic_protocol_graph.jl"))

const B = BetheCCCP

function flat_schwarz_state(graph;seed=11,zero_edge=0,structured=false)
    rng = MersenneTwister(seed)
    edge_count = length(graph.edge_bits)
    lambda = structured ? [0.25+0.01sin(edge) for edge in 1:edge_count] :
        0.4randn(rng,edge_count)
    zero_edge > 0 && (lambda[zero_edge] = 0.0)
    base = 0.3randn(rng,graph.n)
    diagonal = 0.02 .+ 0.08rand(rng,graph.n)
    workspace = B.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = B.CoordinateWorkspace(graph,lambda)
    gradient = zeros(edge_count)
    value = B._analytic_dual_value_gradient!(gradient,lambda,base,graph,
        workspace,coordinate,nothing)
    @assert isfinite(value)
    candidate = B.FlatAnalyticAdditiveSchwarzWorkspace(graph)
    @assert B.update_flat_analytic_additive_schwarz!(candidate,workspace,
                                                     graph,coordinate)
    (;rng,lambda,base,workspace,coordinate,gradient,candidate)
end

function dense_operator(graph,operator;preconditioner=false)
    dimension = length(graph.edge_bits)
    matrix = Matrix{Float64}(undef,dimension,dimension)
    basis = zeros(dimension)
    column = similar(basis)
    for index in 1:dimension
        fill!(basis,0.0)
        basis[index] = 1.0
        if preconditioner
            B.apply_dual_preconditioner!(column,basis,graph,operator)
        else
            B.dual_hessian_product!(column,basis,graph,operator;shifted=true)
        end
        copyto!(@view(matrix[:,index]),column)
    end
    matrix
end

function exact_bit_block_solution!(destination,residual,graph,candidate)
    h = candidate.hessian
    fill!(destination,0.0)
    for bit in 1:graph.n
        edges = findall(==(bit),graph.edge_bits)
        isempty(edges) && continue
        block = Matrix(Diagonal(h.covariance_diagonals[edges] .+ h.shift))
        block .+= h.bit_variances[bit]
        destination[edges] .= block\residual[edges]
    end
    destination
end

function repeated_candidate_calls!(product,preconditioned,direction,residual,
        graph,candidate,repetitions)
    for _ in 1:repetitions
        B.dual_hessian_product!(product,direction,graph,candidate;shifted=true)
        B.apply_dual_preconditioner!(preconditioned,residual,graph,candidate)
    end
    nothing
end

@testset "flat exact check-plus-bit additive Schwarz" begin
    graph = B.prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6],
                                  [1,2,5,6]],6;
                                 parity_signs=[1,-1,1,-1])
    for (trial,zero_edge) in ((1,0),(2,1),(3,0),(4,5))
        state = flat_schwarz_state(graph;seed=100+trial,zero_edge)
        candidate = state.candidate
        h = candidate.hessian

        A = dense_operator(graph,candidate)
        M_inverse = dense_operator(graph,candidate;preconditioner=true)
        @test isapprox(A,A';atol=3e-13,rtol=3e-13)
        @test isapprox(M_inverse,M_inverse';atol=3e-11,rtol=3e-11)
        @test minimum(eigvals(Symmetric(A))) > 0
        @test minimum(eigvals(Symmetric(M_inverse))) > 0

        residual = randn(state.rng,length(graph.edge_bits))
        check_solution = similar(residual)
        bit_solution = similar(residual)
        expected = similar(residual)
        actual = similar(residual)
        B.apply_dual_preconditioner!(check_solution,residual,graph,h)
        exact_bit_block_solution!(bit_solution,residual,graph,candidate)
        @. expected = candidate.check_weight*check_solution+
            candidate.bit_weight*bit_solution
        B.apply_dual_preconditioner!(actual,residual,graph,candidate)
        @test actual ≈ expected atol=2e-12 rtol=2e-12

        # The wrapper delegates to the unchanged exact global Hessian.
        direction = randn(state.rng,length(residual))
        baseline_product = similar(direction)
        candidate_product = similar(direction)
        B.dual_hessian_product!(baseline_product,direction,graph,h;shifted=true)
        B.dual_hessian_product!(candidate_product,direction,graph,candidate;
                                shifted=true)
        @test candidate_product == baseline_product

        pcg_baseline = B.FlatNewtonPCGWorkspace(graph)
        pcg_candidate = B.FlatNewtonPCGWorkspace(graph)
        baseline = B.flat_pcg_newton_direction!(pcg_baseline,state.gradient,
                                                graph,h;deadline=Inf)
        improved = B.flat_schwarz_pcg_newton_direction!(pcg_candidate,
            state.gradient,graph,candidate;deadline=Inf)
        @test baseline.status == improved.status == :converged
        @test norm(A*pcg_candidate.direction+state.gradient) <=
            improved.relative_tolerance*norm(state.gradient)*(1+2e-12)
        @test dot(state.gradient,pcg_candidate.direction) < 0
    end
end

@testset "protocol-scale flat Schwarz hot calls allocate zero bytes" begin
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    @test validate_synthetic_protocol_graph(graph)
    state = flat_schwarz_state(graph;seed=220,structured=true)
    @test all(state.candidate.hessian.structured)
    @test !any(state.candidate.hessian.dense_preconditioner)

    rng = state.rng
    direction = randn(rng,length(graph.edge_bits))
    residual = randn(rng,length(graph.edge_bits))
    product = similar(direction)
    preconditioned = similar(residual)
    for _ in 1:3
        repeated_candidate_calls!(product,preconditioned,direction,residual,
                                  graph,state.candidate,1)
    end
    @test @allocated(repeated_candidate_calls!(product,preconditioned,
        direction,residual,graph,state.candidate,10)) == 0
    B.update_flat_analytic_additive_schwarz!(state.candidate,state.workspace,
                                             graph,state.coordinate)
    @test @allocated(B.update_flat_analytic_additive_schwarz!(
        state.candidate,state.workspace,graph,state.coordinate)) == 0

    baseline = B.FlatNewtonPCGWorkspace(graph)
    candidate = B.FlatNewtonPCGWorkspace(graph)
    B.flat_pcg_newton_direction!(baseline,state.gradient,graph,
                                 state.candidate.hessian;deadline=Inf)
    B.flat_schwarz_pcg_newton_direction!(candidate,state.gradient,graph,
                                         state.candidate;deadline=Inf)
    baseline_result = B.flat_pcg_newton_direction!(baseline,state.gradient,
        graph,state.candidate.hessian;deadline=Inf)
    candidate_result = B.flat_schwarz_pcg_newton_direction!(candidate,
        state.gradient,graph,state.candidate;deadline=Inf)
    @test baseline_result.status in (:converged,:iteration_limit)
    @test candidate_result.status in (:converged,:iteration_limit)
end

