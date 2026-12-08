#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__, "bethe_cccp.jl"))
using .BetheCCCP

function enumerated_check_means(theta, graph)
    lambda = -theta ./ 2
    workspace = BetheCCCP.DualWorkspace(graph)
    gradient = zeros(length(lambda))
    BetheCCCP.dual_value_gradient!(gradient,lambda,zeros(graph.n),graph,workspace)
    copy(workspace.check_means)
end

@testset "signed analytic check kernel" begin
    rng = MersenneTwister(20261124)
    for degree in 2:8, parity_sign in (-1,1), trial in 1:20
        graph = prepare_bethe_cccp([collect(1:degree)],degree;
                                   parity_signs=[parity_sign])
        theta = 8 .* randn(rng,degree)
        messages = coordinate_check_messages(theta,graph)
        analytic = tanh.((theta .+ messages)./2)
        enumerated = enumerated_check_means(theta,graph)
        @test isapprox(analytic,enumerated;atol=2e-13,rtol=2e-13)
    end

    for theta in ([0.0,2.0,-3.0,4.0],
                  [100.0,-100.0,80.0,-70.0],
                  [1000.0,900.0,-800.0,700.0],
                  [1e-300,-2e-300,3.0,-4.0])
        for parity_sign in (-1,1)
            graph = prepare_bethe_cccp([collect(1:length(theta))],length(theta);
                                       parity_signs=[parity_sign])
            messages = coordinate_check_messages(theta,graph)
            @test all(isfinite,messages)
            analytic = tanh.((theta .+ messages)./2)
            enumerated = enumerated_check_means(theta,graph)
            @test isapprox(analytic,enumerated;atol=4e-13,rtol=4e-13)
        end
    end
end

@testset "one exact bit sweep does not raise the old convex dual" begin
    rng = MersenneTwister(20261125)
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
                               parity_signs=[1,-1,1])
    for diagonal in (zeros(6),[0.0,0.2,1.0,3.0,0.5,2.0]), trial in 1:20
        base = randn(rng,6)
        initial = randn(rng,length(graph.edge_bits))
        before = dual_value_gradient(initial,base,graph;bit_diagonal=diagonal).value
        lambda = copy(initial)
        workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        result = coordinate_sp_bound!(lambda,base,graph,workspace;
            max_inner=1,history=10,gradient_tol=1e-14,deadline=time()+30)
        after = dual_value_gradient(lambda,base,graph;bit_diagonal=diagonal).value
        @test result.status in (:converged,:iteration_limit)
        @test after <= before + 2e-12*(1+abs(before))
    end
end

@testset "coordinate and Newton solve the same tangent problem" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]],6;
                               parity_signs=[1,-1,1])
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1]
    for diagonal in (zeros(6),[0.0,0.2,1.0,3.0,0.5,2.0])
        newton_lambda = copy(initial)
        coordinate_lambda = copy(initial)
        newton_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        coordinate_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        newton = BetheCCCP.newton_cg_bound!(newton_lambda,base,graph,newton_workspace;
            max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30)
        coordinate = coordinate_sp_bound!(coordinate_lambda,base,graph,
            coordinate_workspace;max_inner=2000,history=10,
            gradient_tol=1e-10,deadline=time()+30)
        newton_state = dual_value_gradient(newton_lambda,base,graph;
            bit_diagonal=diagonal)
        coordinate_state = dual_value_gradient(coordinate_lambda,base,graph;
            bit_diagonal=diagonal)
        @test newton.status == coordinate.status == :converged
        @test maximum(abs,coordinate_state.gradient) <= 1e-10
        @test isapprox(coordinate_state.value,newton_state.value;atol=2e-10,rtol=2e-12)
        @test isapprox(coordinate_state.means,newton_state.means;atol=2e-9,rtol=2e-9)
        diagnostics = belief_diagnostics(
            coordinate_state.bit_probabilities,
            coordinate_state.check_probabilities,graph)
        @test isapprox(maximum(abs,coordinate_state.gradient),
                       2*diagnostics.residual;atol=3e-15,rtol=3e-9)
        @test coordinate.coordinate_sweeps > 0
        @test coordinate.cg_iterations == coordinate.hessian_products == 0
    end
end

@testset "centered coordinate and Newton solve the same tangent problem" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]],6;
                               parity_signs=[1,-1,1])
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1]
    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    evaluator = BetheCCCP.centered_dual_evaluator(graph,reference)
    for diagonal in (zeros(6),[0.0,0.2,1.0,3.0,0.5,2.0])
        newton_lambda = copy(initial)
        coordinate_lambda = copy(initial)
        newton_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        coordinate_workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
        newton = BetheCCCP.newton_cg_bound!(newton_lambda,base,graph,newton_workspace;
            max_inner=80,history=10,gradient_tol=1e-10,deadline=time()+30,
            dual_evaluator=evaluator)
        coordinate = coordinate_sp_bound!(coordinate_lambda,base,graph,
            coordinate_workspace;max_inner=2000,history=10,
            gradient_tol=1e-10,deadline=time()+30,dual_evaluator=evaluator)
        newton_gradient = zeros(length(initial))
        coordinate_gradient = zeros(length(initial))
        newton_value = evaluator(newton_gradient,newton_lambda,base,graph,newton_workspace)
        coordinate_value = evaluator(coordinate_gradient,coordinate_lambda,base,graph,
                                     coordinate_workspace)
        @test newton.status == coordinate.status == :converged
        @test maximum(abs,coordinate_gradient) <= 1e-10
        @test isapprox(coordinate_value,newton_value;atol=2e-10,rtol=2e-12)
        @test isapprox(coordinate_workspace.means,newton_workspace.means;
                       atol=2e-9,rtol=2e-9)
    end
end

@testset "whole known-channel decoder preserves objective and hard word" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]],6)
    llr = [3.0,2.0,-1.0,-2.0,4.0,1.0]
    for beta in (0.0,0.8)
        old = decode_bethe_cccp(llr,graph;inner_solver=:newton_cg,
            max_inner=80,acceptance_mode=:feasible_decrease,
            penalty_beta=beta,store_states=true)
        fast = decode_bethe_cccp(llr,graph;inner_solver=:coordinate_sp,
            max_inner=2000,acceptance_mode=:feasible_decrease,
            penalty_beta=beta,store_states=true)
        @test old.usable_output && fast.usable_output
        @test fast.hard_bits == old.hard_bits
        @test abs(fast.objective-old.objective) <=
            1e-7*(1+abs(old.objective))
        @test all(t.accepted for t in fast.trace)
        @test all(t.residual <= 1e-7 for t in fast.trace)
        @test fast.bp_calls == fast.minsum_calls == 0
    end
end

@testset "coordinate option validation" begin
    graph = prepare_bethe_cccp([[1,2,3]],3)
    @test_throws ArgumentError coordinate_check_messages([0.0,Inf,1.0],graph)
    @test_throws ArgumentError BetheCCCP.coordinate_bit_root(0.0,2,-1.0)
    @test_throws ArgumentError coordinate_sp_bound!(zeros(3),ones(3),graph,
        BetheCCCP.DualWorkspace(graph);max_inner=-1,history=10,
        gradient_tol=1e-8,deadline=time()+30)
end
