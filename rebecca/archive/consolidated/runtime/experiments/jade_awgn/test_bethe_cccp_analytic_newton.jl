#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__, "bethe_cccp.jl"))
using .BetheCCCP

function analytic_state(lambda,base,graph,diagonal;reference=nothing)
    workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    gradient = zeros(length(lambda))
    value = reference === nothing ?
        analytic_dual_value_gradient!(gradient,lambda,base,graph,workspace,coordinate) :
        analytic_centered_dual_value_gradient!(gradient,lambda,base,graph,workspace,
                                               coordinate,reference)
    (;value,gradient,workspace,coordinate)
end

@testset "coordinate warm start preserves the exact analytic solution" begin
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
                               parity_signs=[1,-1,1])
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1,-0.2,0.3,-0.1]
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    diagonal = [0.0,0.2,1.0,3.0,0.5,2.0]
    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    evaluator = BetheCCCP.centered_dual_evaluator(graph,reference)
    plain_lambda,warm_lambda = copy(initial),copy(initial)
    plain_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    warm_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    plain = analytic_sp_newton_bound!(plain_lambda,base,graph,plain_workspace;
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        dual_evaluator=evaluator,analytic_reference=reference)
    warm = analytic_sp_newton_bound!(warm_lambda,base,graph,warm_workspace;
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        dual_evaluator=evaluator,analytic_reference=reference,
        warm_coordinate_sweeps=1)
    @test plain.status == warm.status == :converged
    @test warm.warm_coordinate_sweeps == 1
    @test warm.warm_coordinate_check_messages == length(initial)
    @test warm.warm_coordinate_root_iterations > 0
    @test isapprox(warm.value,plain.value;atol=2e-10,rtol=2e-12)
    @test isapprox(warm_lambda,plain_lambda;atol=2e-8,rtol=2e-8)
    @test isapprox(warm_workspace.means,plain_workspace.means;
                   atol=2e-10,rtol=2e-10)
    @test_throws ArgumentError analytic_sp_newton_bound!(copy(initial),base,graph,
        BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal);
        max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
        warm_coordinate_sweeps=9)
end

@testset "analytic parity dual equals pattern enumeration" begin
    rng = MersenneTwister(20261125)
    for degree in 2:8, parity in (-1,1), trial in 1:8
        graph = prepare_bethe_cccp([collect(1:degree)],degree;parity_signs=[parity])
        theta = trial == 1 ? zeros(degree) : trial == 2 ?
            [isodd(i) ? 80.0 : -70.0 for i in 1:degree] : 8randn(rng,degree)
        lambda = -theta./2
        base = randn(rng,degree)
        diagonal = trial % 2 == 0 ? rand(rng,degree) : zeros(degree)
        old_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        old_gradient = zeros(length(lambda))
        old_value = BetheCCCP.dual_value_gradient!(old_gradient,lambda,base,graph,
                                                   old_workspace)
        analytic = analytic_state(lambda,base,graph,diagonal)
        @test isapprox(analytic.value,old_value;atol=2e-11,rtol=2e-13)
        @test isapprox(analytic.gradient,old_gradient;atol=2e-12,rtol=2e-12)
        @test isapprox(analytic.workspace.check_means,old_workspace.check_means;
                       atol=2e-12,rtol=2e-12)

        reference = rand(rng,(-1.0,1.0),degree)
        centered_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        centered_gradient = zeros(length(lambda))
        centered = BetheCCCP.centered_dual_evaluator(graph,reference)
        centered_value = centered(centered_gradient,lambda,base,graph,centered_workspace)
        analytic_centered = analytic_state(lambda,base,graph,diagonal;reference)
        @test isapprox(analytic_centered.value,centered_value;atol=2e-11,rtol=2e-13)
        @test isapprox(analytic_centered.gradient,centered_gradient;
                       atol=2e-12,rtol=2e-12)
    end
end

@testset "analytic parity covariance equals enumerated covariance" begin
    rng = MersenneTwister(20261126)
    for degree in 2:8, parity in (-1,1), trial in 1:8
        graph = prepare_bethe_cccp([collect(1:degree)],degree;parity_signs=[parity])
        theta = trial == 1 ? zeros(degree) : trial == 2 ?
            collect(range(-24.0,24.0;length=degree)) : 5randn(rng,degree)
        lambda = -theta./2
        base = randn(rng,degree)
        diagonal = rand(rng,degree)
        old_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        old_gradient = zeros(length(lambda))
        BetheCCCP.dual_value_gradient!(old_gradient,lambda,base,graph,old_workspace)
        analytic = analytic_state(lambda,base,graph,diagonal)
        old_hessian = BetheCCCP.DualHessianWorkspace(graph)
        analytic_hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
        @test BetheCCCP.update_dual_hessian!(old_hessian,old_workspace,graph)
        @test BetheCCCP.update_analytic_dual_hessian!(analytic_hessian,
            analytic.workspace,graph,analytic.coordinate)
        @test isapprox(analytic_hessian.bit_variances,old_hessian.bit_variances;
                       atol=2e-13,rtol=2e-12)
        @test isapprox(only(analytic_hessian.covariances),only(old_hessian.covariances);
                       atol=2e-11,rtol=2e-10)
        direction = randn(rng,length(lambda))
        old_product = similar(direction)
        analytic_product = similar(direction)
        BetheCCCP.dual_hessian_product!(old_product,direction,graph,old_hessian)
        BetheCCCP.dual_hessian_product!(analytic_product,direction,graph,analytic_hessian)
        @test isapprox(analytic_product,old_product;atol=2e-10,rtol=2e-10)

        residual = randn(rng,length(lambda))
        old_preconditioned = similar(residual)
        analytic_preconditioned = similar(residual)
        BetheCCCP.apply_dual_preconditioner!(old_preconditioned,residual,graph,old_hessian)
        BetheCCCP.apply_dual_preconditioner!(analytic_preconditioned,residual,graph,
                                             analytic_hessian)
        # A 1e-10 diagonal shift intentionally leaves concentrated blocks very
        # ill-conditioned, so compare the two exact block solves by relative
        # forward error and validate the structured result by backward error.
        @test norm(analytic_preconditioned-old_preconditioned,Inf) <=
            1e-6*max(1.0,norm(old_preconditioned,Inf))
        block = copy(only(analytic_hessian.covariances))
        first_edge = graph.edge_offsets[1]
        for position in axes(block,1)
            block[position,position] += analytic_hessian.bit_variances[
                graph.edge_bits[first_edge+position-1]]+analytic_hessian.shift
        end
        preconditioner_residual = block*analytic_preconditioned-residual
        backward_scale = opnorm(block,Inf)*norm(analytic_preconditioned,Inf)+
            norm(residual,Inf)
        @test norm(preconditioner_residual,Inf) <= 2e-12*backward_scale
    end
end

@testset "saturated violated parity remains normalized and positive semidefinite" begin
    for degree in (2,6,8), parity in (-1,1)
        # Choose signs whose product is the opposite of the conditioned parity.
        theta = fill(1e16,degree)
        parity == 1 && (theta[1] = -1e16)
        graph = prepare_bethe_cccp([collect(1:degree)],degree;parity_signs=[parity])
        lambda = -theta./2
        base = zeros(degree)
        old_workspace = BetheCCCP.DualWorkspace(graph)
        old_gradient = zeros(degree)
        old_value = BetheCCCP.dual_value_gradient!(old_gradient,lambda,base,graph,
                                                   old_workspace)
        analytic = analytic_state(lambda,base,graph,zeros(degree))
        @test analytic.value == old_value
        @test isapprox(analytic.gradient,old_gradient;atol=2e-15,rtol=2e-15)
        @test isapprox(analytic.workspace.check_means,old_workspace.check_means;
                       atol=2e-15,rtol=2e-15)

        old_hessian = BetheCCCP.DualHessianWorkspace(graph)
        analytic_hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
        @test BetheCCCP.update_dual_hessian!(old_hessian,old_workspace,graph)
        @test BetheCCCP.update_analytic_dual_hessian!(analytic_hessian,
            analytic.workspace,graph,analytic.coordinate)
        @test isapprox(only(analytic_hessian.covariances),only(old_hessian.covariances);
                       atol=3e-15,rtol=3e-15)
        @test minimum(eigvals(Symmetric(only(analytic_hessian.covariances)))) >= -2e-15
    end
end

@testset "pivot and centered check partitions retain isolated O(1) terms" begin
    reference = [1.0,1.0]
    for magnitude in (1e12,1e15,1e16), parity in (-1,1)
        theta = parity == -1 ? [magnitude,magnitude] : [magnitude,-magnitude]
        graph = prepare_bethe_cccp([[1,2]],2;parity_signs=[parity])
        lambda = -theta./2
        # Cancelling lambda in the bit fields leaves an O(1) total, exposing a
        # lost log(2) that a relative tolerance at the O(magnitude) scale masks.
        base = -lambda
        old_workspace = BetheCCCP.DualWorkspace(graph)
        old_gradient = zeros(2)
        old_value = BetheCCCP.dual_value_gradient!(old_gradient,lambda,base,graph,
                                                   old_workspace)
        analytic = analytic_state(lambda,base,graph,zeros(2))
        @test isapprox(analytic.value,old_value;atol=4e-15,rtol=4e-15)
        @test isapprox(analytic.gradient,old_gradient;atol=4e-15,rtol=4e-15)

        centered_workspace = BetheCCCP.DualWorkspace(graph)
        centered_gradient = zeros(2)
        centered = BetheCCCP.centered_dual_evaluator(graph,reference)
        centered_value = centered(centered_gradient,lambda,base,graph,centered_workspace)
        analytic_centered = analytic_state(lambda,base,graph,zeros(2);reference)
        @test isapprox(analytic_centered.value,centered_value;atol=4e-15,rtol=4e-15)
        @test isapprox(analytic_centered.gradient,centered_gradient;
                       atol=4e-15,rtol=4e-15)
    end
end

@testset "unequal saturated fields use normalized one-flip weights" begin
    for degree in (6,10)
        theta = [1e16+2(i-1) for i in 1:degree]
        graph = prepare_bethe_cccp([collect(1:degree)],degree;parity_signs=[-1])
        lambda = -theta./2
        base = -lambda
        reference = ones(degree)
        reference[1] = -1
        analytic = analytic_state(lambda,base,graph,zeros(degree);reference)

        weights = exp.(-2 .* (0:(degree-1)))
        probabilities = weights./sum(weights)
        expected_means = 1 .- 2probabilities
        expected_covariance = -4 .* (probabilities*probabilities')
        for position in 1:degree
            expected_covariance[position,position] =
                4probabilities[position]*(1-probabilities[position])
        end
        expected_value = degree*log(2.0)+log(sum(weights))
        @test isapprox(analytic.value,expected_value;atol=4e-15,rtol=4e-15)
        @test isapprox(analytic.workspace.check_means,expected_means;
                       atol=5e-16,rtol=5e-16)
        @test isapprox(analytic.gradient,-expected_means;atol=5e-16,rtol=5e-16)

        hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
        @test BetheCCCP.update_analytic_dual_hessian!(hessian,analytic.workspace,
                                                       graph,analytic.coordinate)
        @test isapprox(only(hessian.covariances),expected_covariance;
                       atol=8e-16,rtol=8e-16)
        @test minimum(eigvals(Symmetric(only(hessian.covariances)))) >= -2e-15
    end
end

@testset "analytic and retained Newton have the same solution" begin
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
                               parity_signs=[1,-1,1])
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1,-0.2,0.3,-0.1]
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    for diagonal in (zeros(6),[0.0,0.2,1.0,3.0,0.5,2.0]), centered in (false,true)
        old_lambda,fast_lambda = copy(initial),copy(initial)
        old_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        fast_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        evaluator = centered ? BetheCCCP.centered_dual_evaluator(graph,reference) :
            BetheCCCP.dual_value_gradient!
        old = BetheCCCP.newton_cg_bound!(old_lambda,base,graph,old_workspace;
            max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
            dual_evaluator=evaluator)
        fast = analytic_sp_newton_bound!(fast_lambda,base,graph,fast_workspace;
            max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
            dual_evaluator=evaluator,analytic_reference=centered ? reference : nothing)
        @test old.status == fast.status == :converged
        @test old.iterations == fast.iterations
        @test old.cg_iterations == fast.cg_iterations
        @test isapprox(fast.value,old.value;atol=2e-10,rtol=2e-12)
        @test isapprox(fast_workspace.means,old_workspace.means;atol=2e-10,rtol=2e-10)
        @test fast.pattern_evaluations == 1
        @test fast.analytic_evaluations == old.evaluations
    end
end
