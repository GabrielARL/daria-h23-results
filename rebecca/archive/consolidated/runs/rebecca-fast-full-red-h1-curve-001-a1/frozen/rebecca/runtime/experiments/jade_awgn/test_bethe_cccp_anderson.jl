#!/usr/bin/env julia

using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__, "bethe_cccp.jl"))
using .BetheCCCP

function solve_newton(initial, base, graph, diagonal; reference=nothing)
    lambda = copy(initial)
    workspace = BetheCCCP.DualWorkspace(graph; bit_diagonal=diagonal)
    evaluator = reference === nothing ? BetheCCCP.dual_value_gradient! :
        BetheCCCP.centered_dual_evaluator(graph, reference)
    result = analytic_sp_newton_bound!(lambda, base, graph, workspace;
        max_inner=80, history=10, gradient_tol=1e-10, deadline=time() + 30,
        dual_evaluator=evaluator, analytic_reference=reference)
    (; lambda, workspace, result)
end

function solve_anderson(initial, base, graph, diagonal; reference=nothing,
                        maximum_backtracks=20, max_inner=400)
    lambda = copy(initial)
    workspace = BetheCCCP.DualWorkspace(graph; bit_diagonal=diagonal)
    evaluator = reference === nothing ? BetheCCCP.dual_value_gradient! :
        BetheCCCP.centered_dual_evaluator(graph, reference)
    cache = BetheCCCP.AndersonKKTWorkspace(graph, lambda)
    result = BetheCCCP.anderson_kkt_bound!(lambda, base, graph, workspace;
        max_inner, history=5, gradient_tol=1e-10, deadline=time() + 30,
        dual_evaluator=evaluator, analytic_reference=reference,
        anderson_workspace=cache, maximum_backtracks,
        kkt_tolerance=1e-7)
    (; lambda, workspace, result, cache)
end

@testset "frozen O(E) signed messages are exact and unclipped" begin
    rng = MersenneTwister(0x5beccaa)
    for degree in 2:10, parity in (-1, 1), trial in 1:12
        graph = prepare_bethe_cccp([collect(1:degree)], degree;
                                   parity_signs=[parity])
        theta = if trial == 1
            zeros(degree)
        elseif trial == 2
            [isodd(i) ? 1e16 + 2i : -(1e16 + 2i) for i in 1:degree]
        elseif trial == 3
            [isodd(i) ? 1000.0 : -900.0 for i in 1:degree]
        else
            12randn(rng, degree)
        end
        cache = BetheCCCP.AndersonKKTWorkspace(graph, -theta ./ 2)
        map = BetheCCCP.exact_kkt_map!(cache, theta, randn(rng, degree), graph,
                                       rand(rng, degree))
        tree_messages = coordinate_check_messages(theta, graph)
        @test isapprox(cache.messages, tree_messages; atol=4e-13, rtol=4e-13)
        @test isapprox([
            BetheCCCP._direct_frozen_check_message(theta, graph, 1, position)
            for position in 1:degree], tree_messages; atol=4e-13, rtol=4e-13)
        @test all(isfinite, cache.messages)
        @test map.check_messages == degree
        @test map.fallback_messages == 0
    end
end

@testset "exact quadratic KKT map has zero residual at the solved dual" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]], 6;
                               parity_signs=[1,-1,1])
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    diagonal = [0.0,0.2,1.0,3.0,0.5,2.0]
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1]
    newton = solve_newton(initial, base, graph, diagonal)
    @test newton.result.status == :converged
    theta = -2newton.lambda
    cache = BetheCCCP.AndersonKKTWorkspace(graph, newton.lambda)
    map = BetheCCCP.exact_kkt_map!(cache, theta, base, graph, diagonal)
    @test map.residual_norm <= 3e-9
end

@testset "depth-five Anderson matches analytic Newton" begin
    rng = MersenneTwister(20261125)
    graph = prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]], 6;
                               parity_signs=[1,-1,1])
    reference = [1.0,-1.0,1.0,1.0,-1.0,1.0]
    for trial in 1:8
        initial = 0.4randn(rng, length(graph.edge_bits))
        base = trial == 1 ? [80.0,-75.0,60.0,-55.0,40.0,-35.0] :
            2randn(rng, graph.n)
        diagonal = trial % 2 == 0 ? rand(rng, graph.n) .* 3 : zeros(graph.n)
        centered = isodd(trial)
        selected_reference = centered ? reference : nothing
        newton = solve_newton(initial, base, graph, diagonal;
                              reference=selected_reference)
        anderson = solve_anderson(initial, base, graph, diagonal;
                                  reference=selected_reference)
        @test newton.result.status == :converged
        @test anderson.result.status == :converged
        @test anderson.result.anderson_depth == 5
        @test anderson.result.kkt_residual <= 1e-7
        @test anderson.result.pattern_evaluations == 1
        @test anderson.result.materialized_at_lambda
        @test anderson.result.bp_calls == anderson.result.minsum_calls == 0
        @test anderson.result.decoder_derivative_calls ==
              anderson.result.fallback_outputs == 0
        @test isapprox(anderson.result.value, newton.result.value;
                       atol=2e-8, rtol=2e-10)
        @test isapprox(anderson.workspace.means, newton.workspace.means;
                       atol=2e-7, rtol=2e-7)
        @test all(step.value <= (index == 1 ? Inf :
                  anderson.result.anderson_trace[index-1].value) +
                  2e-12*(1+abs(step.value))
                  for (index,step) in enumerate(anderson.result.anderson_trace))
    end
end

@testset "coordinate fallback is exact, monotone, and clears history" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]], 6;
                               parity_signs=[1,-1,1])
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    diagonal = [0.0,0.2,1.0,3.0,0.5,2.0]
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1]
    forced = solve_anderson(initial, base, graph, diagonal;
                            maximum_backtracks=0, max_inner=2000)
    @test forced.result.status == :converged
    @test forced.result.coordinate_sweeps > 0
    @test forced.result.safeguard_rejections ==
          forced.result.coordinate_sweeps == forced.result.anderson_history_resets
    @test forced.result.kkt_residual <= 1e-7
    @test all(step.coordinate_fallback for step in forced.result.anderson_trace)
    values = getproperty.(forced.result.anderson_trace, :value)
    @test all(values[index] <= values[index-1] +
              2e-12*(1+abs(values[index-1])) for index in 2:length(values))
end

@testset "validation and timeout telemetry" begin
    graph = prepare_bethe_cccp([[1,2,3]], 3; parity_signs=[-1])
    lambda = zeros(3)
    workspace = BetheCCCP.DualWorkspace(graph)
    @test_throws ArgumentError BetheCCCP.anderson_kkt_bound!(copy(lambda),
        zeros(3), graph, workspace; max_inner=10, history=4,
        gradient_tol=1e-8, deadline=time()+1)
    timed = BetheCCCP.anderson_kkt_bound!(copy(lambda), zeros(3), graph,
        BetheCCCP.DualWorkspace(graph); max_inner=10, history=5,
        gradient_tol=1e-8, deadline=time()-1)
    @test timed.status == :time_limit
    @test timed.kkt_maps == 0
    @test timed.bp_calls == timed.minsum_calls == timed.fallback_outputs == 0
end

