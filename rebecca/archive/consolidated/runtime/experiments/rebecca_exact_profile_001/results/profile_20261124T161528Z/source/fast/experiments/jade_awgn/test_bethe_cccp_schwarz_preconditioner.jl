#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_schwarz_preconditioner.jl"))
using .BetheCCCP

function analytic_hessian_state(graph,lambda,base,diagonal)
    workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    gradient = zeros(length(lambda))
    analytic_dual_value_gradient!(gradient,lambda,base,graph,workspace,coordinate)
    hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
    @test BetheCCCP.update_analytic_dual_hessian!(hessian,workspace,graph,coordinate)
    schwarz = BetheCCCP.AnalyticAdditiveSchwarzWorkspace(graph,hessian)
    @test BetheCCCP.update_analytic_additive_schwarz!(schwarz,graph)
    (;workspace,coordinate,gradient,hessian,schwarz)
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

function fixed_tolerance_pcg!(direction,rhs,graph,operator;
                              relative_tolerance=1e-11,max_iterations=500)
    fill!(direction,0.0)
    residual = copy(rhs)
    preconditioned = similar(rhs)
    search = similar(rhs)
    product = similar(rhs)
    BetheCCCP.apply_dual_preconditioner!(preconditioned,residual,graph,operator)
    copyto!(search,preconditioned)
    rz = dot(residual,preconditioned)
    target = relative_tolerance*norm(rhs)
    for iteration in 1:max_iterations
        BetheCCCP.dual_hessian_product!(product,search,graph,operator;shifted=true)
        alpha = rz/dot(search,product)
        @. direction += alpha*search
        @. residual -= alpha*product
        norm(residual) <= target && return (;iterations=iteration,residual=norm(residual))
        BetheCCCP.apply_dual_preconditioner!(preconditioned,residual,graph,operator)
        next_rz = dot(residual,preconditioned)
        @. search = preconditioned+(next_rz/rz)*search
        rz = next_rz
    end
    (;iterations=max_iterations,residual=norm(residual))
end

@testset "exact check-plus-bit additive Schwarz operator" begin
    rng = MersenneTwister(2026112401)
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6],[1,2,5,6]],6;
                               parity_signs=[1,-1,1,-1])
    for trial in 1:12
        lambda = trial == 1 ? zeros(length(graph.edge_bits)) : 2randn(rng,length(graph.edge_bits))
        base = randn(rng,graph.n)
        diagonal = trial % 3 == 0 ? zeros(graph.n) : 2rand(rng,graph.n)
        state = analytic_hessian_state(graph,lambda,base,diagonal)
        A = dense_operator(graph,state.hessian)
        B = dense_operator(graph,state.schwarz;preconditioner=true)
        @test isapprox(A,A';atol=2e-13,rtol=2e-13)
        @test isapprox(B,B';atol=2e-10,rtol=2e-10)
        @test minimum(eigvals(Symmetric(A))) > 0
        @test minimum(eigvals(Symmetric(B))) > 0
        allocation_result = similar(state.gradient)
        BetheCCCP.apply_dual_preconditioner!(allocation_result,state.gradient,graph,
                                             state.schwarz)
        @test @allocated(BetheCCCP.apply_dual_preconditioner!(allocation_result,
            state.gradient,graph,state.schwarz)) == 0

        direction = randn(rng,size(A,1))
        product = similar(direction)
        BetheCCCP.dual_hessian_product!(product,direction,graph,state.schwarz;shifted=true)
        @test isapprox(product,A*direction;atol=2e-11,rtol=2e-11)

        rhs = randn(rng,size(A,1))
        bit_solution = similar(rhs)
        BetheCCCP.apply_bit_block_preconditioner!(bit_solution,rhs,graph,state.schwarz)
        for bit in 1:graph.n
            edges = state.schwarz.bit_edges[
                state.schwarz.bit_edge_offsets[bit]:(state.schwarz.bit_edge_offsets[bit+1]-1)]
            isempty(edges) && continue
            local_block = zeros(length(edges),length(edges))
            for (row,edge) in enumerate(edges)
                check = searchsortedlast(graph.edge_offsets,edge)
                check == length(graph.edge_offsets) && (check -= 1)
                position = edge-graph.edge_offsets[check]+1
                local_block[row,row] = state.hessian.covariances[check][position,position]+
                    state.hessian.shift
            end
            local_block .+= state.hessian.bit_variances[bit]
            @test isapprox(bit_solution[edges],local_block\rhs[edges];atol=2e-9,rtol=2e-9)
        end

        solution = zeros(length(rhs))
        pcg = fixed_tolerance_pcg!(solution,rhs,graph,state.schwarz)
        direct = A\rhs
        @test pcg.residual <= 1.1e-11*norm(rhs)
        @test isapprox(solution,direct;atol=2e-7,rtol=2e-8)
    end
end

@testset "candidate PCG reaches the retained inexact-Newton residual" begin
    rng = MersenneTwister(2026112402)
    graph = prepare_bethe_cccp([[1,2,3,4,5],[3,4,5,6,7],[1,2,6,7,8],
                                [1,3,5,7,8],[2,4,6,7,8]],8)
    for trial in 1:24
        lambda = 1.5randn(rng,length(graph.edge_bits))
        base = randn(rng,graph.n)
        diagonal = rand(rng,graph.n)
        state = analytic_hessian_state(graph,lambda,base,diagonal)
        gradient = copy(state.gradient)
        baseline_direction = zeros(length(gradient))
        candidate_direction = similar(baseline_direction)
        baseline_arrays = [similar(gradient) for _ in 1:4]
        candidate_arrays = [similar(gradient) for _ in 1:4]
        baseline = BetheCCCP.pcg_newton_direction!(baseline_direction,gradient,graph,
            state.hessian,baseline_arrays...;deadline=time()+30)
        candidate = BetheCCCP.pcg_newton_direction!(candidate_direction,gradient,graph,
            state.schwarz,candidate_arrays...;deadline=time()+30)
        @test baseline.status == candidate.status == :converged
        @test candidate.residual_norm <= candidate.relative_tolerance*norm(gradient)*(1+1e-12)
        A = dense_operator(graph,state.hessian)
        direct = -(A\gradient)
        @test norm(A*candidate_direction+gradient) <=
            candidate.relative_tolerance*norm(gradient)*(1+1e-12)
        @test dot(gradient,candidate_direction) < 0
        @test norm(candidate_direction-direct) <=
            2candidate.relative_tolerance*norm(direct)
    end
end
