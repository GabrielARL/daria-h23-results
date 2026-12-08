#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,
    "bethe_cccp_symmetric_multiplicative_schwarz.jl"))
using .BetheCCCP

function analytic_flat_state(graph,lambda,base,diagonal)
    workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    gradient = zeros(length(lambda))
    analytic_dual_value_gradient!(gradient,lambda,base,graph,workspace,coordinate)
    hessian = BetheCCCP.FlatAnalyticDualHessianWorkspace(graph)
    @test BetheCCCP.update_flat_analytic_dual_hessian!(
        hessian,workspace,graph,coordinate)
    additive = BetheCCCP.FlatAnalyticAdditiveSchwarzWorkspace(graph,hessian)
    symmetric = BetheCCCP.FlatAnalyticSymmetricMultiplicativeSchwarzWorkspace(
        graph,hessian)
    @test BetheCCCP.update_flat_additive_schwarz!(additive,graph)
    @test BetheCCCP.update_flat_symmetric_multiplicative_schwarz!(symmetric,graph)
    (;workspace,coordinate,gradient,hessian,additive,symmetric)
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
            BetheCCCP.apply_dual_preconditioner!(column,basis,graph,operator)
        else
            BetheCCCP.dual_hessian_product!(column,basis,graph,operator;shifted=true)
        end
        copyto!(@view(matrix[:,index]),column)
    end
    matrix
end

@testset "symmetric multiplicative Schwarz is the exact SPD formula" begin
    rng = MersenneTwister(2026112501)
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6],
                                [1,2,5,6]],6;parity_signs=[1,-1,1,-1])
    for trial in 1:16
        lambda = trial == 1 ? zeros(length(graph.edge_bits)) :
            2randn(rng,length(graph.edge_bits))
        base = randn(rng,graph.n)
        diagonal = trial % 3 == 0 ? zeros(graph.n) : 2rand(rng,graph.n)
        state = analytic_flat_state(graph,lambda,base,diagonal)
        A = dense_operator(graph,state.hessian)
        C = dense_operator(graph,state.hessian;preconditioner=true)

        bit_blocks = state.symmetric.blocks
        dimension = size(A,1)
        D = Matrix{Float64}(undef,dimension,dimension)
        basis = zeros(dimension)
        column = similar(basis)
        for index in 1:dimension
            fill!(basis,0.0)
            basis[index] = 1.0
            BetheCCCP.apply_flat_bit_blocks!(column,basis,graph,bit_blocks)
            copyto!(@view(D[:,index]),column)
        end

        B = dense_operator(graph,state.symmetric;preconditioner=true)
        expected = C+(I-C*A)*D*(I-A*C)
        @test isapprox(A,A';atol=2e-13,rtol=2e-13)
        @test isapprox(B,B';atol=3e-10,rtol=3e-10)
        @test isapprox(B,expected;atol=3e-10,rtol=3e-10)
        @test minimum(eigvals(Symmetric(A))) > 0
        @test minimum(eigvals(Symmetric(C))) > 0
        @test minimum(eigvals(Symmetric(D))) > 0
        @test minimum(eigvals(Symmetric(B))) > 0

        residual = randn(rng,dimension)
        result = similar(residual)
        BetheCCCP.apply_dual_preconditioner!(result,residual,graph,state.symmetric)
        @test @allocated(BetheCCCP.apply_dual_preconditioner!(
            result,residual,graph,state.symmetric)) == 0
        @test dot(residual,result) > 0

        additive = dense_operator(graph,state.additive;preconditioner=true)
        @test additive ≈ 0.5(C+D) atol=2e-12 rtol=2e-12
    end
end

@testset "palindromic local Schwarz sweep is symmetric positive definite" begin
    rng = MersenneTwister(2026112502)
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6],
                                [1,2,5,6]],6;parity_signs=[1,-1,1,-1])
    for trial in 1:12
        lambda = trial == 1 ? zeros(length(graph.edge_bits)) :
            2randn(rng,length(graph.edge_bits))
        base = randn(rng,graph.n)
        diagonal = trial % 3 == 0 ? zeros(graph.n) : 2rand(rng,graph.n)
        state = analytic_flat_state(graph,lambda,base,diagonal)
        sweep = BetheCCCP.FlatAnalyticSymmetricSweepSchwarzWorkspace(
            graph,state.hessian)
        @test BetheCCCP.update_flat_symmetric_sweep_schwarz!(sweep,graph)
        A = dense_operator(graph,state.hessian)
        B = dense_operator(graph,sweep;preconditioner=true)
        @test isapprox(B,B';atol=2e-9,rtol=2e-9)
        @test minimum(eigvals(Symmetric(B))) > 0

        residual = randn(rng,size(A,1))
        result = similar(residual)
        BetheCCCP.apply_dual_preconditioner!(result,residual,graph,sweep)
        @test @allocated(BetheCCCP.apply_dual_preconditioner!(
            result,residual,graph,sweep)) == 0
        @test dot(residual,result) > 0

        # The preconditioner may change the linear convergence rate, but it
        # must not change the shifted Hessian passed to PCG.
        direction = randn(rng,size(A,1))
        product = similar(direction)
        BetheCCCP.dual_hessian_product!(product,direction,graph,sweep;shifted=true)
        @test product ≈ A*direction atol=2e-11 rtol=2e-11
    end
end

