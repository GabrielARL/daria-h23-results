#!/usr/bin/env julia
using Test
using LinearAlgebra
using Random
include(joinpath(@__DIR__, "bethe_cccp.jl"))
using .BetheCCCP

@testset "fixed penalty keyword" begin
    graph = prepare_bethe_cccp([[1,2,3]], 3)
    result = decode_bethe_cccp([3.0,2.0,1.0], graph; penalty_beta=0.8)
    @test result.penalty_beta == 0.8
end

function enumerate_posterior(llr, graph)
    n = graph.n
    words = Vector{Vector{Float64}}()
    scores = Float64[]
    for word in 0:((1 << n) - 1)
        x = [((word >> (i - 1)) & 1) == 0 ? 1.0 : -1.0 for i in 1:n]
        all(c -> prod(x[c]) == 1, graph.checks) || continue
        push!(words, x)
        push!(scores, dot(llr, x) / 2)
    end
    probabilities = exp.(scores .- maximum(scores))
    probabilities ./= sum(probabilities)
    means = zeros(n)
    for (p, x) in zip(probabilities, words)
        means .+= p .* x
    end
    means
end

@testset "even-parity pattern support" begin
    for degree in 2:6
        patterns = even_patterns(degree)
        @test size(patterns) == (degree, 2^(degree-1))
        @test length(unique(eachcol(patterns))) == size(patterns, 2)
        @test all(prod(col) == 1 for col in eachcol(patterns))
        @test all(sum(patterns; dims=2) .== 0)
    end
    @test_throws ArgumentError even_patterns(1)
    @test_throws ArgumentError prepare_bethe_cccp([[1, 1]], 2)
    @test_throws ArgumentError prepare_bethe_cccp([[1, 3]], 2)
end

@testset "entropy dual analytical derivative" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    lambda = [0.12,-0.39,0.09,0.35,0.08,-0.16]
    base = [-0.6,0.8,0.4,-0.2,0.7]
    result = dual_value_gradient(lambda, base, graph)
    epsilon = 1e-5
    for edge in eachindex(lambda)
        plus = copy(lambda); plus[edge] += epsilon
        minus = copy(lambda); minus[edge] -= epsilon
        fd = (dual_value_gradient(plus, base, graph).value -
              dual_value_gradient(minus, base, graph).value) / (2epsilon)
        @test isapprox(result.gradient[edge], fd; atol=2e-10, rtol=1e-8)
    end
    @test maximum(abs, result.gradient) / 2 ≈
        belief_diagnostics(result.bit_probabilities, result.check_probabilities, graph).residual
end

@testset "fixed Bethe objective and convex upper bound" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.1,-0.4,0.2,0.7,-0.3]
    reference = [0.25 0.75; 0.6 0.4; 0.7 0.3; 0.1 0.9; 0.8 0.2]
    bits = [0.4 0.6; 0.5 0.5; 0.3 0.7; 0.45 0.55; 0.65 0.35]
    checks = [fill(0.25,4), [0.1,0.2,0.3,0.4]]
    ref_log = log.(reference)
    f = bethe_objective(llr, bits, checks, graph)
    q = upper_bound(llr, bits, checks, ref_log, graph)
    divergence = sum(graph.degrees[i] * sum(bits[i,:] .* log.(bits[i,:] ./ reference[i,:]))
                     for i in 1:graph.n)
    @test q >= f
    @test q-f ≈ divergence
    @test upper_bound(llr, reference, checks, ref_log, graph) ≈
          bethe_objective(llr, reference, checks, graph)
end

@testset "tree posterior, feasible accepted states, monotone fixed cost" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.6,-0.4,0.7,0.3,-0.5]
    # The exact-posterior mathematical check asks for tighter dual accuracy
    # than the frozen long-code profile; it is not an AWGN profile change.
    result = decode_bethe_cccp(llr, graph; stop_on_valid=false,
                               store_states=true, gradient_tol=1e-12)
    @test result.usable_output
    @test result.status == :stationary
    @test result.converged
    @test maximum(abs.(result.means - enumerate_posterior(llr, graph))) < 2e-6
    @test all(t.accepted for t in result.trace)
    @test all(t.residual <= 1e-7 for t in result.trace)
    @test all(diff([t.objective for t in result.trace]) .<= 1e-9)
    @test all(t.upper_bound <= t.prior_upper_bound+1e-9 for t in result.trace)
    @test all(t.objective <= t.upper_bound+1e-9 for t in result.trace)
    @test all(t.normalization_error <= 1e-12 for t in result.trace)
    @test all(t.min_probability >= 0 for t in result.trace)
    @test result.bp_calls == result.minsum_calls == 0
    @test length(result.states) == result.accepted_outer + 1
end

@testset "production-tolerance objective guard" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    result = decode_bethe_cccp([0.6,-0.4,0.7,0.3,-0.5], graph;
                               stop_on_valid=false)
    accepted = [t for t in result.trace if t.accepted]
    @test all(diff([t.objective for t in accepted]) .<= 1e-9)
    @test all(t.residual <= 1e-7 for t in accepted)
    if result.status == :nonmonotone
        @test !result.usable_output
        @test result.hard_bits === nothing
        @test !last(result.trace).accepted
    else
        @test result.status == :stationary
        @test result.stationarity_residual <= 1e-8
    end
    @info "Production-tolerance tree diagnostic" status=result.status accepted_outer=result.accepted_outer last_probability_residual=last(result.trace).residual
end

@testset "codeword symmetry and per-frame reset" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.6,-0.4,0.7,0.3,-0.5]
    word = [-1.0,1.0,-1.0,1.0,-1.0]
    @test all(prod(word[c]) == 1 for c in graph.checks)
    first = decode_bethe_cccp(llr, graph; stop_on_valid=false, gradient_tol=1e-12)
    transformed = decode_bethe_cccp(llr .* word, graph; stop_on_valid=false, gradient_tol=1e-12)
    repeated = decode_bethe_cccp(llr, graph; stop_on_valid=false, gradient_tol=1e-12)
    @test first.usable_output && transformed.usable_output && repeated.usable_output
    @test maximum(abs.(transformed.means - first.means .* word)) < 2e-7
    @test transformed.objective ≈ first.objective
    @test repeated.means == first.means
    @test repeated.multipliers == first.multipliers
    @test repeated.hard_bits == first.hard_bits
    rng = MersenneTwister(20261015)
    for _ in 1:3
        a, b, d = rand(rng, [-1.0,1.0], 3)
        random_word = [a,b,a*b,d,a*b*d]
        random_result = decode_bethe_cccp(llr .* random_word, graph;
                                           stop_on_valid=false, gradient_tol=1e-12)
        @test random_result.usable_output
        @test maximum(abs.(random_result.means - first.means .* random_word)) < 2e-7
    end
end

@testset "failed budget is not a decoded uniform word" begin
    graph = prepare_bethe_cccp([[1,2,3]], 3)
    for kwargs in ((max_inner=0,), (max_outer=0,), (time_limit=1e-12,))
        result = decode_bethe_cccp([1.0,-2.0,0.5], graph; kwargs...)
        @test !result.usable_output
        @test !result.converged
        @test result.hard_bits === nothing
        @test !result.has_nonuniform_accepted_state
        @test result.accepted_outer == 0
    end
    uniform = decode_bethe_cccp(zeros(3), graph)
    @test uniform.hard_bits === nothing
    @test !uniform.usable_output
    @test !uniform.has_nonuniform_accepted_state
    @test_throws ArgumentError decode_bethe_cccp([NaN,0,0],graph)
    @test_throws DimensionMismatch decode_bethe_cccp([1.0,2],graph)
end

@testset "large fields retain stable tangent log probabilities" begin
    graph = prepare_bethe_cccp([[1,2,3]], 3)
    result = dual_value_gradient([100.0,-90.0,80.0], [200.0,-180.0,160.0], graph)
    @test isfinite(result.value)
    @test all(isfinite, result.log_probabilities)
    @test all(isfinite, result.gradient)
    @test maximum(abs.(sum(result.bit_probabilities;dims=2) .- 1)) < 1e-12
end

@testset "hard-decision convention and parity exit are not stationarity" begin
    graph = prepare_bethe_cccp([[1,2,3]], 3)
    positive = decode_bethe_cccp([3.0,2.0,1.0], graph)
    negative = decode_bethe_cccp([-3.0,-2.0,1.0], graph)
    @test positive.hard_bits == BitVector([false,false,false])
    @test negative.hard_bits == BitVector([true,true,false])
    @test positive.status == negative.status == :parity_valid
    @test !positive.converged && !negative.converged
    @test positive.accepted_outer > 0 && negative.accepted_outer > 0
end

@testset "incomplete inner solve requires feasible decreasing beliefs" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.6,-0.4,0.7,0.3,-0.5]
    # Tiny target is only a deterministic test fixture; production stays 1e-8.
    limits = (;max_outer=1, max_inner=100, gradient_tol=1e-30, stop_on_valid=false)
    strict = decode_bethe_cccp(llr, graph; limits...)
    candidate = decode_bethe_cccp(llr, graph; limits...,
        acceptance_mode=:feasible_decrease, store_states=true)
    @test strict.status == :inner_limit
    @test strict.accepted_outer == 0
    @test !strict.usable_output
    @test candidate.accepted_outer == 1
    @test candidate.usable_output
    @test candidate.status == :outer_limit
    @test !candidate.converged
    @test last(candidate.trace).inner_status == :sufficient_decrease
    @test last(candidate.trace).gradient_norm > 1e-30
    @test candidate.inner_iterations < strict.inner_iterations
    @test candidate.residual <= 1e-7
    @test candidate.objective < strict.objective
    @test last(candidate.trace).upper_bound < last(candidate.trace).prior_upper_bound
    @test candidate.bp_calls == candidate.minsum_calls == 0
    repeated = decode_bethe_cccp(llr, graph; limits..., acceptance_mode=:feasible_decrease)
    @test repeated.means == candidate.means
    @test repeated.multipliers == candidate.multipliers
    @test_throws ArgumentError decode_bethe_cccp(llr, graph; acceptance_mode=:unknown)
    for kwargs in ((max_inner=0,), (time_limit=1e-12,))
        failed = decode_bethe_cccp(llr, graph; kwargs..., acceptance_mode=:feasible_decrease)
        @test !failed.usable_output
        @test failed.hard_bits === nothing
        @test !failed.converged
        @test failed.accepted_outer == 0
    end
end

@testset "acceptance guards remain independent of inner status" begin
    good = (;finite=true, min_probability=0.01, max_probability=0.99,
        normalization_error=1e-15, residual=3.8e-8)
    guards(diag, f=-3.0, q=-2.5) = BetheCCCP.outer_acceptance(diag, f, q, -2.0, -2.0, 1e-7)
    @test guards(good) == (feasible=true, decreases=true)
    @test !guards(merge(good,(residual=1.1e-7,))).feasible
    @test !guards(merge(good,(normalization_error=1e-8,))).feasible
    @test !guards(merge(good,(min_probability=-1e-15,))).feasible
    @test !guards(merge(good,(finite=false,))).feasible
    @test !guards(good,-1.0,-0.5).decreases
    @test !guards(good,-3.0,-1.0).decreases
    @test !guards(good,-2.1,-2.5).decreases
    @test !guards(good,NaN,-2.5).decreases
    @test !BetheCCCP.stationary_inner(7.7e-8, 0.0, 1e-8)
    @test !BetheCCCP.stationary_inner(1e-9, 0.1, 1e-8)
    @test BetheCCCP.stationary_inner(1e-9, 1e-9, 1e-8)
end

@testset "fixed quadratic penalty and its tangent" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.1,-0.4,0.2,0.7,-0.3]
    reference = [0.25 0.75; 0.6 0.4; 0.7 0.3; 0.1 0.9; 0.8 0.2]
    bits = [0.4 0.6; 0.5 0.5; 0.3 0.7; 0.45 0.55; 0.65 0.35]
    checks = [fill(0.25,4), [0.1,0.2,0.3,0.4]]
    beta = 0.8
    logs = log.(reference)
    f0 = bethe_objective(llr, bits, checks, graph)
    f = bethe_objective(llr, bits, checks, graph; penalty_beta=beta)
    q0 = upper_bound(llr, bits, checks, logs, graph)
    q = upper_bound(llr, bits, checks, logs, graph; penalty_beta=beta)
    expected_penalty = beta * sum(bits[:, 2] .* (1 .- bits[:, 2]))
    @test f-f0 ≈ expected_penalty
    @test bethe_objective(llr, bits, checks, graph; penalty_beta=0) == f0
    @test upper_bound(llr, bits, checks, logs, graph; penalty_beta=0) == q0
    @test upper_bound(llr, reference, checks, logs, graph; penalty_beta=beta) ≈
          bethe_objective(llr, reference, checks, graph; penalty_beta=beta)
    @test (q-f)-(q0-f0) ≈ beta * sum((bits[:,2] .- reference[:,2]).^2)
    @test q >= f
    step = 1e-5
    for i in 1:graph.n
        plus = copy(bits); minus = copy(bits)
        plus[i,2] += step; plus[i,1] -= step
        minus[i,2] -= step; minus[i,1] += step
        penalty_at(b) = bethe_objective(llr,b,checks,graph;penalty_beta=beta) -
                        bethe_objective(llr,b,checks,graph)
        fd = (penalty_at(plus) - penalty_at(minus)) / (2step)
        @test isapprox(fd, beta*(1-2bits[i,2]); atol=1e-10, rtol=1e-8)
        bound_at(b) = upper_bound(llr,b,checks,logs,graph;penalty_beta=beta)
        bound_fd = (bound_at(plus) - bound_at(minus)) / (2step)
        expected = llr[i] + log(bits[i,2]/bits[i,1]) +
                   graph.degrees[i]*(logs[i,1]-logs[i,2]) + beta*(1-2reference[i,2])
        @test isapprox(bound_fd, expected; atol=1e-8, rtol=1e-8)
    end
    lambda = [0.12,-0.39,0.09,0.35,0.08,-0.16]
    base = llr ./ 2 .+ graph.degrees .* (logs[:,1] .- logs[:,2]) ./ 2 .+
           beta .* (1 .- 2reference[:,2]) ./ 2
    dual = dual_value_gradient(lambda, base, graph)
    for edge in eachindex(lambda)
        plus = copy(lambda); minus = copy(lambda)
        plus[edge] += step; minus[edge] -= step
        fd = (dual_value_gradient(plus,base,graph).value -
              dual_value_gradient(minus,base,graph).value) / (2step)
        @test isapprox(dual.gradient[edge], fd; atol=2e-10, rtol=1e-8)
    end
end

@testset "penalty validation and hard-codeword ranking" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.6,-0.4,0.7,0.3,-0.5]
    bits = fill(0.5,5,2)
    checks = [fill(0.25,4),fill(0.25,4)]
    for beta in (-1.0, NaN, Inf, -Inf, big"1e400")
        @test_throws ArgumentError decode_bethe_cccp(llr,graph;penalty_beta=beta)
        @test_throws ArgumentError bethe_objective(llr,bits,checks,graph;penalty_beta=beta)
        @test_throws ArgumentError upper_bound(llr,bits,checks,log.(bits),graph;penalty_beta=beta)
    end
    # Exhaust every valid hard word, not only the all-zero codeword.
    for integer in 0:31
        word = [iszero((integer >> (i-1)) & 1) ? 1.0 : -1.0 for i in 1:5]
        all(c->prod(word[c])==1,graph.checks) || continue
        hard_bits = hcat((1 .+ word)./2, (1 .- word)./2)
        hard_checks = [[all(pattern .== word[check]) ? 1.0 : 0.0
                        for pattern in eachcol(patterns)]
                       for (check,patterns) in zip(graph.checks,graph.patterns)]
        base = bethe_objective(llr,hard_bits,hard_checks,graph)
        @test bethe_objective(llr,hard_bits,hard_checks,graph;penalty_beta=0.8) == base
        @test base == -dot(llr,word)/2
    end
end

@testset "zero penalty preserves decoder states" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5]], 5)
    llr = [0.6,-0.4,0.7,0.3,-0.5]
    for mode in (:strict, :feasible_decrease)
        kwargs = (;max_outer=3, stop_on_valid=false, store_states=true, acceptance_mode=mode)
        original = decode_bethe_cccp(llr,graph;kwargs...)
        explicit = decode_bethe_cccp(llr,graph;kwargs...,penalty_beta=0.0)
        @test original.states == explicit.states
        @test original.means == explicit.means
        @test original.multipliers == explicit.multipliers
        @test original.objective == explicit.objective
        @test original.inner_iterations == explicit.inner_iterations
        @test original.status == explicit.status
        @test original.hard_bits == explicit.hard_bits
        @test original.penalty_value == explicit.penalty_value == 0.0
    end
end

@testset "positive-penalty toy descent, tangent KKT residual and symmetry" begin
    graph = prepare_bethe_cccp([[1,2,3], [3,4,5], [5,6,1]], 6)
    llr = 2 .* [.18,.54,1.30,-.21,.70,-.68] ./ .3
    beta = 0.8
    kwargs = (;penalty_beta=beta, store_states=true, acceptance_mode=:feasible_decrease)
    result = decode_bethe_cccp(llr,graph;kwargs...)
    @test result.usable_output
    @test result.hard_bits == BitVector([false,false,false,true,true,true])
    @test result.accepted_outer >= 2
    @test all(t.accepted for t in result.trace)
    @test all(t.residual <= 1e-7 for t in result.trace)
    @test all(t.normalization_error <= 1e-12 for t in result.trace)
    @test all(t.min_probability >= 0 for t in result.trace)
    @test all(diff([t.objective for t in result.trace]) .<= 1e-9)
    @test all(t.upper_bound <= t.prior_upper_bound+1e-9 for t in result.trace)
    @test all(t.objective <= t.upper_bound+1e-9 for t in result.trace)
    @test all(t.objective ≈ t.bethe_value+t.penalty_value for t in result.trace)
    @test result.bp_calls == result.minsum_calls == 0
    @test result.objective ≈ result.bethe_value + result.penalty_value
    for index in 2:length(result.states)
        old = result.states[index-1]
        state = result.states[index]
        old_log = log.(old.bit_probabilities)
        new_log = log.(state.bit_probabilities)
        base = llr./2 .+ graph.degrees .* (old_log[:,1].-old_log[:,2])./2 .+
               beta .* (1 .- 2old.bit_probabilities[:,2])./2
        reconstructed = dual_value_gradient(state.multipliers,base,graph)
        @test reconstructed.bit_probabilities ≈ state.bit_probabilities
        expected_kkt = maximum(abs.(graph.degrees .* ((new_log[:,1].-new_log[:,2]) .-
            (old_log[:,1].-old_log[:,2]))./2 .+
            beta .* (old.bit_probabilities[:,2].-state.bit_probabilities[:,2])))
        @test result.trace[index].stationarity_residual ≈ expected_kkt
        @test result.trace[index].objective ≈ bethe_objective(llr,state.bit_probabilities,
            state.check_probabilities,graph;penalty_beta=beta)
    end
    word = [1.0,1.0,1.0,-1.0,-1.0,-1.0]
    transformed = decode_bethe_cccp(llr.*word,graph;kwargs...)
    @test transformed.usable_output
    @test transformed.means ≈ result.means .* word atol=2e-7
    @test transformed.objective ≈ result.objective
    @test transformed.penalty_value ≈ result.penalty_value
end

