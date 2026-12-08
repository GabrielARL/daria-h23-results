#!/usr/bin/env julia
using Test
using LinearAlgebra
using Random
include(joinpath(@__DIR__, "bethe_cccp.jl"))
using .BetheCCCP

@testset "optional Newton solver" begin
    graph = prepare_bethe_cccp([[1,2,3]], 3)
    result = decode_bethe_cccp([3.0,2.0,1.0], graph; inner_solver=:newton_cg,
                               penalty_beta=0.8)
    @test result.hard_bits == falses(3)
    @test result.cg_iterations > 0
    @test result.hessian_products > 0
end

# Status fixtures live in an independent module so they cannot replace the
# numerical implementation exercised by the derivative and decoder tests.
module NewtonStatusFixture
include(joinpath(@__DIR__, "bethe_cccp.jl"))
end

@eval NewtonStatusFixture.BetheCCCP begin
    const test_cg_mode = Ref(:normal)
    const test_fail_after = Ref(typemax(Int))
    const test_inner_calls = Ref(0)
    function pcg_newton_direction!(direction::Vector{Float64},gradient::Vector{Float64},
            graph::BetheGraph,h::DualHessianWorkspace,residual::Vector{Float64},
            preconditioned::Vector{Float64},search::Vector{Float64},product::Vector{Float64};deadline)
        if test_cg_mode[] != :normal
            @. direction = (test_cg_mode[] == :bad_cap ? 1 : -1)*gradient
            return (;status=:iteration_limit,iterations=200,products=200,
                residual_norm=norm(gradient),relative_tolerance=0.5)
        end
        invoke(pcg_newton_direction!,Tuple{Any,Any,Any,Any,Any,Any,Any,Any},
            direction,gradient,graph,h,residual,preconditioned,search,product;deadline)
    end
    function newton_cg_bound!(lambda::Vector{Float64},base_field::Vector{Float64},
            graph::BetheGraph,workspace::DualWorkspace;kwargs...)
        test_inner_calls[] += 1
        if test_inner_calls[] > test_fail_after[]
            gradient = zeros(length(lambda))
            value = dual_value_gradient!(gradient,lambda,base_field,graph,workspace)
            return (;status=:linear_solve_failed,iterations=0,evaluations=1,
                gradient_norm=maximum(abs,gradient),value,cg_iterations=0,
                hessian_products=0,newton_trace=NamedTuple[])
        end
        invoke(newton_cg_bound!,Tuple{Any,Any,Any,Any},lambda,base_field,graph,workspace;kwargs...)
    end
end

@testset "truncated direction acceptance and numerical failure output" begin
    fixture = NewtonStatusFixture.BetheCCCP
    graph = fixture.prepare_bethe_cccp([[1,2,3]],3)
    for mode in (:cap,:bad_cap)
        fixture.test_cg_mode[] = mode
        lambda = zeros(3)
        initial = fixture.dual_value_gradient(lambda,ones(3),graph).value
        result = fixture.newton_cg_bound!(lambda,ones(3),graph,
            fixture.DualWorkspace(graph);max_inner=1,history=10,
            gradient_tol=1e-8,deadline=time()+30)
        if mode == :cap
            @test result.status == :iteration_limit
            @test length(result.newton_trace) == 1
            @test result.newton_trace[1].cg_status == :iteration_limit
            @test result.newton_trace[1].status == :accepted
            @test result.value < initial
            @test result.cg_iterations == result.hessian_products == 200
        else
            @test result.status == :linear_solve_failed
            @test lambda == zeros(3)
        end
    end
    fixture.test_cg_mode[] = :normal
    fixture.test_inner_calls[] = 0
    fixture.test_fail_after[] = 1
    failure = fixture.decode_bethe_cccp([3.0,2.0,1.0],graph;
        inner_solver=:newton_cg,stop_on_valid=false,penalty_beta=0.8)
    @test failure.accepted_outer == 1
    @test failure.numerical_valid
    @test failure.has_nonuniform_accepted_state
    @test failure.status == :linear_solve_failed
    @test !failure.usable_output
    @test failure.hard_bits === nothing
end

function hessian_state(lambda, base, graph)
    workspace = BetheCCCP.DualWorkspace(graph)
    gradient = zeros(length(lambda))
    BetheCCCP.dual_value_gradient!(gradient, lambda, base, graph, workspace)
    hessian = BetheCCCP.DualHessianWorkspace(graph)
    @test BetheCCCP.update_dual_hessian!(hessian, workspace, graph)
    workspace, hessian
end

@testset "exact Hessian products, symmetry and positive semidefiniteness" begin
    rng = MersenneTwister(20261015)
    graphs = [prepare_bethe_cccp([[1,2,3],[3,4,5]], 5),
              prepare_bethe_cccp([[1,2,3,4,5,6],[2,4,6,7,8,9]], 9),
              prepare_bethe_cccp([[1,2],[2,3],[3,1]], 3)]
    for graph in graphs, scale in (0.2, 2.0, 12.0)
        dimension = length(graph.edge_bits)
        lambda = scale .* randn(rng, dimension)
        base = scale .* randn(rng, graph.n)
        u, v = randn(rng, dimension), randn(rng, dimension)
        hu = BetheCCCP.dual_hessian_product(lambda, base, u, graph)
        hv = BetheCCCP.dual_hessian_product(lambda, base, v, graph)
        epsilon = 2e-5
        fd = (dual_value_gradient(lambda .+ epsilon .* v, base, graph).gradient .-
              dual_value_gradient(lambda .- epsilon .* v, base, graph).gradient) ./ (2epsilon)
        @test isapprox(hv, fd; atol=2e-8, rtol=2e-7)
        @test isapprox(dot(u,hv), dot(v,hu); atol=2e-12, rtol=2e-12)
        @test dot(v,hv) >= -1e-12
        w, h = hessian_state(lambda, base, graph)
        dense = zeros(dimension, dimension)
        for e in 1:dimension, f in 1:dimension
            graph.edge_bits[e] == graph.edge_bits[f] || continue
            dense[e,f] += 4exp(w.log_plus[graph.edge_bits[e]] +
                               w.log_minus[graph.edge_bits[e]])
        end
        for c in eachindex(graph.checks)
            range = graph.edge_offsets[c]:(graph.edge_offsets[c+1]-1)
            probs = @view w.probabilities[graph.probability_offsets[c]:(graph.probability_offsets[c+1]-1)]
            patterns = Float64.(graph.patterns[c])
            centered = patterns .- patterns * probs
            dense[range,range] .+= centered * Diagonal(probs) * transpose(centered)
        end
        @test isapprox(hv, dense*v; atol=2e-12, rtol=2e-12)
        @test isapprox(h.shift, max(1e-12, 1e-10maximum(diag(dense))); atol=1e-24)
        shifted = similar(v)
        BetheCCCP.dual_hessian_product!(shifted, v, graph, h; shifted=true)
        @test isapprox(shifted, hv+h.shift*v; atol=2e-14, rtol=2e-14)
        # The preconditioner drops only the shared-bit cross-check entries.
        preconditioned = similar(v)
        BetheCCCP.apply_dual_preconditioner!(preconditioned,v,graph,h)
        for c in eachindex(graph.checks)
            range = graph.edge_offsets[c]:(graph.edge_offsets[c+1]-1)
            block = dense[range,range] + h.shift*I
            z = preconditioned[range]
            backward_error = norm(block*z-v[range],Inf) /
                (opnorm(block,Inf)*norm(z,Inf)+norm(v[range],Inf))
            @test backward_error <= 2e-14
            # An absolute residual is not a meaningful stability condition
            # for concentrated probabilities with a nearly singular block.
            if cond(block) < 1e6
                @test isapprox(block*z,v[range];atol=1e-9,rtol=1e-9)
            end
        end
    end
end

@testset "stable concentrated probabilities" begin
    graph = prepare_bethe_cccp([[1,2,3,4,5,6]], 6)
    lambda = zeros(6)
    base = fill(25.0,6)
    w,h = hessian_state(lambda,base,graph)
    @test all(w.means .== 1.0)
    @test all(h.bit_variances .> 0)
    @test all(isapprox(v,4exp(-50.0);rtol=1e-14) for v in h.bit_variances)
    @test h.covariances[1] ≈ Matrix{Float64}(I,6,6)
    extreme_lambda = [500.0,-400.0,300.0,-200.0,100.0,50.0]
    w,h = hessian_state(extreme_lambda,base,graph)
    @test all(isfinite,h.bit_variances)
    @test all(isfinite,h.covariances[1])
    @test all(h.bit_variances .>= 0)
    @test minimum(eigvals(Symmetric(h.covariances[1]))) >= -1e-12
    product = BetheCCCP.dual_hessian_product(extreme_lambda,base,ones(6),graph)
    @test all(isfinite,product)
    @test sum(product) >= -1e-12
end

function inner_result(method, lambda, base, graph; kwargs...)
    w = BetheCCCP.DualWorkspace(graph)
    method(lambda,base,graph,w;max_inner=1000,history=10,
        gradient_tol=1e-10,deadline=time()+30.0,kwargs...)
end

@testset "convex inner solution and original objective line search" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]],6)
    base = [-0.7,0.2,0.4,1.2,-0.3,0.8]
    initial = [0.2,-0.3,0.1,0.0,0.1,-0.1,-0.2,0.4,0.1]
    lbf_lambda, newton_lambda = copy(initial), copy(initial)
    lbf = inner_result(BetheCCCP.lbfgs_bound!,lbf_lambda,base,graph)
    newton = inner_result(BetheCCCP.newton_cg_bound!,newton_lambda,base,graph)
    @test lbf.status == newton.status == :converged
    @test newton.gradient_norm <= 1e-10
    @test isapprox(newton.value,lbf.value;atol=2e-10)
    @test isapprox(dual_value_gradient(newton_lambda,base,graph).means,
                   dual_value_gradient(lbf_lambda,base,graph).means;atol=1e-9)
    @test newton.iterations <= 80
    @test newton.cg_iterations <= 200newton.iterations
    @test newton.hessian_products == newton.cg_iterations
    @test all(t.status == :accepted for t in newton.newton_trace)
    values = [dual_value_gradient(initial,base,graph).value;
              [t.value for t in newton.newton_trace]]
    @test all(diff(values) .<= 2e-13)
    @test all(t.linear_tolerance <= 0.5 for t in newton.newton_trace)
    @test newton.value == dual_value_gradient(newton_lambda,base,graph).value
end

@testset "original outer guards, penalty and L-BFGS default" begin
    graph = prepare_bethe_cccp([[1,2,3],[3,4,5],[5,6,1]],6)
    llr = [3.0,2.0,-1.0,-2.0,4.0,1.0]
    for beta in (0.0,0.8)
        result = decode_bethe_cccp(llr,graph;inner_solver=:newton_cg,
            acceptance_mode=:feasible_decrease,penalty_beta=beta,store_states=true)
        @test result.usable_output
        @test result.status == :parity_valid
        @test result.hard_bits == BitVector([false,true,true,true,false,false])
        @test result.bp_calls == result.minsum_calls == 0
        @test result.cg_iterations > 0
        @test result.hessian_products > 0
        @test all(t.accepted for t in result.trace)
        @test all(t.residual <= 1e-7 for t in result.trace)
        @test all(t.normalization_error <= 1e-12 for t in result.trace)
        @test all(t.min_probability >= 0 for t in result.trace)
        @test all(diff([t.objective for t in result.trace]) .<= 1e-8)
        @test all(t.upper_bound <= t.prior_upper_bound+1e-8 for t in result.trace)
        @test all(t.objective <= t.upper_bound+1e-8 for t in result.trace)
        @test result.objective ≈ bethe_objective(llr,result.bit_probabilities,
            result.check_probabilities,graph;penalty_beta=beta)
    end
    default = decode_bethe_cccp(llr,graph;penalty_beta=0.8,store_states=true)
    explicit = decode_bethe_cccp(llr,graph;inner_solver=:lbfgs,
        penalty_beta=0.8,store_states=true)
    @test default.means == explicit.means
    @test default.multipliers == explicit.multipliers
    @test default.states == explicit.states
    @test default.objective == explicit.objective
    @test default.cg_iterations == default.hessian_products == 0
    @test all(t.cg_iterations == t.hessian_products == 0 for t in default.trace)
end

@testset "invalid options and bounded failures" begin
    graph = prepare_bethe_cccp([[1,2,3]],3)
    @test_throws ArgumentError decode_bethe_cccp(ones(3),graph;inner_solver=:unknown)
    @test_throws DimensionMismatch BetheCCCP.dual_hessian_product(zeros(2),zeros(3),ones(3),graph)
    @test_throws DimensionMismatch BetheCCCP.dual_hessian_product(zeros(3),zeros(2),ones(3),graph)
    @test_throws ArgumentError BetheCCCP.dual_hessian_product([NaN,0,0],zeros(3),ones(3),graph)
    @test_throws ArgumentError BetheCCCP.dual_hessian_product(zeros(3),[Inf,0,0],ones(3),graph)
    @test_throws ArgumentError BetheCCCP.dual_hessian_product(zeros(3),zeros(3),[Inf,0,0],graph)
    for kwargs in ((max_inner=-1,), (history=0,), (gradient_tol=0.0,),
                   (gradient_tol=Inf,), (deadline=NaN,), (acceptance_gradient_limit=-1.0,))
        defaults = (;max_inner=80,history=10,gradient_tol=1e-8,deadline=time()+30)
        @test_throws ArgumentError BetheCCCP.newton_cg_bound!(zeros(3),ones(3),graph,
            BetheCCCP.DualWorkspace(graph);merge(defaults,kwargs)...)
    end
    for kwargs in ((max_inner=0,), (time_limit=1e-12,))
        result = decode_bethe_cccp([1.0,-2.0,0.5],graph;inner_solver=:newton_cg,kwargs...)
        @test !result.usable_output
        @test result.hard_bits === nothing
        @test result.accepted_outer == 0
    end
    lambda = [0.2,-0.1,0.3]
    original = copy(lambda)
    expired = BetheCCCP.newton_cg_bound!(lambda,ones(3),graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=10,
        gradient_tol=1e-8,deadline=time()-1)
    @test expired.status == :time_limit
    @test expired.iterations == expired.cg_iterations == expired.hessian_products == 0
    @test lambda == original
    nonfinite = BetheCCCP.newton_cg_bound!(zeros(3),[NaN,0,0],graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=10,
        gradient_tol=1e-8,deadline=time()+30)
    @test nonfinite.status == :nonfinite
    callback_count = Ref(0)
    callback = w -> begin
        callback_count[] += 1
        true
    end
    accepted = BetheCCCP.newton_cg_bound!(zeros(3),ones(3),graph,
        BetheCCCP.DualWorkspace(graph);max_inner=80,history=10,
        gradient_tol=1e-8,deadline=time()+30,accept_candidate=callback,
        acceptance_gradient_limit=2.0)
    @test accepted.status == :sufficient_decrease
    @test callback_count[] == 1
    @test accepted.iterations == accepted.cg_iterations == 0
end
