module LagrangianConsensusTests

using Test, Random, LinearAlgebra, JunaCore

const J = JunaCore.Juna
const M = JunaCore.Modulations
const SOURCE = normpath(joinpath(@__DIR__, "..", "..", "JunaCore", "src",
                                 "juna", "lagrangian_consensus.jl"))

@testset "Lagrangian consensus implementation is available" begin
    @test isfile(SOURCE)
end
isdefined(J, :_jade_consensus_solve) || Base.include(J, SOURCE)

function fixture(; cwz=false, seed=20261002)
    constructor = cwz ? JunaCore.JunaJointCWZ.Modulation :
                        JunaCore.JunaReceiver6.Modulation
    m = constructor(; nc=64, np=16, bw=640/24000, bpc=2,
        ldpc_n=120, ldpc_k=30, ldpc_npc=3, ldpc_method=:frame_sparse,
        ldpc_scope=:block, pilot_placement=:before_encoding, pilot_ratio=0.0,
        inner_pilot_ratio=.4, partial_fft_parts=4, partial_fft_nbands=1,
        bp_iterations=12, receiver6_steps=5, receiver6_rounds=1,
        receiver6_cfo_candidates=(0.0,), receiver6_cfo_keep=1,
        receiver6_temperatures=(1.0,))
    code = J._code(m)
    layouts = [J._layout(m, 640.0)]
    payload = rand(Xoshiro(seed), Bool, M.bitspersymbol(m))
    tx = M.modulate(m, payload, 24000.0, 640.0)
    rng = Xoshiro(seed + 1)
    sample = collect(0:length(tx)-1)
    rx = tx .* cis.(0.004 .* sample) +
         0.025randn(rng, ComplexF64, length(tx))
    observations = J._frame_observations(m, rx, 1)
    problem = cwz ? J._cwz_problem(m, code, layouts, observations) :
                    J._receiver6_problem(m, code, layouts, observations)
    problem = merge(problem, (; variances=fill(.7, length(layouts))))
    message = J._build_message(m, code, payload)
    encoded = J._encode(code, message)
    truth = J._pm.(encoded)
    x = .35 .* truth + .08randn(rng, code.n)
    x[problem.fixed] .= J._pm.(problem.fixed_bits[problem.fixed])
    C = problem.C0 + .025randn(rng, ComplexF64, size(problem.C0))
    initial = cwz ? (C=C, x=x,
        theta=vcat(zeros(1, 1), reshape([.12, -.09, .07], 3, 1))) :
        (C=C, x=x)
    (; m, code, layouts, payload, tx, rx, observations, problem, truth, initial)
end

@testset "The weighted codeword block is the augmented-Lagrangian z block" begin
    # One even-parity check has four feasible bipolar words. Exhaustive
    # enumeration independently checks the sign and scale of the decoder field.
    words = [[a, b, a*b] for a in (-1.0, 1.0), b in (-1.0, 1.0)]
    x = [.25, -.6, .4]
    lambda = [.3, -.1, .2]
    rho = 1.7
    h = rho .* x .+ lambda
    augmented(z) = dot(lambda, x-z) + rho/2 * sum(abs2, x-z)
    scores = [J._jade_consensus_codeword_score(h, z, trues(3)) for z in words]
    @test argmin(augmented.(words)) == argmax(scores)
    @test 2h == J._jade_consensus_decoder_llrs(x, lambda, rho, trues(3))
end

@testset "Consensus gradients match finite differences for CZ and CWZ" begin
    for cwz in (false, true)
        f = fixture(; cwz, seed=20261010 + cwz)
        p = J._jade_consensus_physical_problem(f.problem)
        state = deepcopy(f.initial)
        lambda = zeros(f.code.n)
        lambda[.!p.fixed] .= .15randn(Xoshiro(100 + cwz), count(.!p.fixed))
        rho = 1.3
        result = J._jade_consensus_objective_gradient(p, state, f.truth, lambda, rho)
        free = findall(.!p.fixed)
        for bit in free[[1, min(7, length(free)), end]]
            plus, minus = copy(state.x), copy(state.x)
            plus[bit] += 1e-6
            minus[bit] -= 1e-6
            fd = (J._jade_consensus_objective_gradient(
                    p, merge(state, (; x=plus)), f.truth, lambda, rho).loss -
                  J._jade_consensus_objective_gradient(
                    p, merge(state, (; x=minus)), f.truth, lambda, rho).loss) / 2e-6
            @test fd ≈ result.gradient.x[bit] atol=3e-8 rtol=2e-5
        end
        d, k, s = 2, 20, 1
        for direction in (1.0, 1.0im)
            plus, minus = copy(state.C), copy(state.C)
            plus[d, k, s] += 1e-6direction
            minus[d, k, s] -= 1e-6direction
            fd = (J._jade_consensus_objective_gradient(
                    p, merge(state, (; C=plus)), f.truth, lambda, rho).loss -
                  J._jade_consensus_objective_gradient(
                    p, merge(state, (; C=minus)), f.truth, lambda, rho).loss) / 2e-6
            expected = 2real(conj(result.gradient.C[d, k, s]) * direction)
            @test fd ≈ expected atol=3e-8 rtol=2e-5
        end
        if cwz
            plus, minus = copy(state.theta), copy(state.theta)
            plus[3, 1] += 1e-6
            minus[3, 1] -= 1e-6
            fd = (J._jade_consensus_objective_gradient(
                    p, merge(state, (; theta=plus)), f.truth, lambda, rho).loss -
                  J._jade_consensus_objective_gradient(
                    p, merge(state, (; theta=minus)), f.truth, lambda, rho).loss) / 2e-6
            @test fd ≈ result.gradient.theta[3, 1] atol=3e-8 rtol=2e-5
        end
        @test result.terms.parity == result.terms.binary == 0.0
        @test f.problem.m.receiver6_parity_weight == 2.0
        @test f.problem.m.receiver6_binary_weight == .2
    end
end

@testset "Invalid proposals and invalid initialization are explicit" begin
    f = fixture(seed=20261020)
    free = findfirst(.!f.problem.fixed)
    invalid = copy(f.truth)
    invalid[free] *= -1
    @test J._syndrome_weight(f.code, invalid .< 0) > 0
    lambda0 = zeros(f.code.n)
    lambda0[findlast(.!f.problem.fixed)] = .25
    failed = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=1, inner_steps=0, z_initial=invalid,
        lambda_initial=lambda0)
    @test !failed.valid
    @test failed.status === :invalid_initial_codeword
    @test isempty(failed.trace.outer)
    @test failed.trace.final_lambda == lambda0

    invalid_oracle(m, code, llrs) =
        (; z=invalid, source=:forced_invalid, iterations=0)
    retained = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=1, inner_steps=0, z_initial=f.truth,
        codeword_oracle=invalid_oracle)
    @test retained.valid
    @test retained.z == f.truth
    @test !only(retained.trace.outer).proposal_valid
    @test !only(retained.trace.outer).proposal_accepted

    alternate = J._jade_consensus_reencoded_codeword(
        J._jade_consensus_physical_problem(f.problem), ones(f.code.n))
    @test alternate != f.truth
    lower_score_oracle(m, code, llrs) =
        (; z=alternate, source=:forced_lower_score, iterations=0)
    scoring_dual = zeros(f.code.n)
    scoring_dual[.!f.problem.fixed] .=
        f.truth[.!f.problem.fixed] .- f.initial.x[.!f.problem.fixed]
    scored = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=1, inner_steps=0, z_initial=f.truth,
        lambda_initial=scoring_dual, codeword_oracle=lower_score_oracle)
    record = only(scored.trace.outer)
    @test record.proposal_valid
    @test record.proposed_score < record.retained_score
    @test !record.proposal_accepted
    @test scored.z == f.truth
end

@testset "Automatic initialization uses only receiver evidence" begin
    f = fixture(seed=20261025)
    automatic = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=0, inner_steps=0)
    @test automatic.valid
    @test automatic.trace.initialization.source in
          (:conditional_minsum, :systematic_reencode)
    @test automatic.trace.initialization.source !== :provided
    @test J._syndrome_weight(f.code, automatic.z .< 0) == 0

    # This valid word is reconstructed from deliberately all-positive physical
    # evidence and the fixed coded pilots; no transmitted payload enters it.
    signal_only = J._jade_consensus_reencoded_codeword(
        J._jade_consensus_physical_problem(f.problem), ones(f.code.n))
    @test signal_only != f.truth
    wrong_start = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=1, inner_steps=1, z_initial=signal_only)
    @test wrong_start.valid
    @test wrong_start.trace.initialization.source === :provided
end

@testset "Physical update controls do not silently unfreeze parameters" begin
    f = fixture(seed=20261030)
    m = f.problem.m
    m.receiver6_update_response = false
    m.receiver6_update_bits = true
    bits_only = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=1, inner_steps=2, z_initial=f.truth)
    @test bits_only.state.C == f.initial.C
    @test norm(bits_only.state.x-f.initial.x) > 0

    m.receiver6_update_response = true
    m.receiver6_update_bits = false
    response_only = J._jade_consensus_solve(f.problem, f.initial;
        rho=1.0, outer_steps=1, inner_steps=2, z_initial=f.truth)
    expected_x = copy(f.initial.x)
    expected_x[f.problem.fixed] .= J._pm.(f.problem.fixed_bits[f.problem.fixed])
    @test response_only.state.x == expected_x
    @test norm(response_only.state.C-f.initial.C) > 0

    w = fixture(; cwz=true, seed=20261031)
    w.problem.m.receiver6_update_response = false
    w.problem.m.receiver6_update_bits = false
    w.problem.m.cwz_update_weights = false
    frozen = J._jade_consensus_solve(w.problem, w.initial;
        rho=1.0, outer_steps=1, inner_steps=2, z_initial=w.truth)
    expected_theta = copy(w.initial.theta)
    expected_theta[1, :] .= 0.0
    @test frozen.state.C == w.initial.C
    @test frozen.state.x == w.initial.x
    @test frozen.state.theta == expected_theta
end

@testset "Distorted CZ and CWZ problems return finite valid bounded states" begin
    for cwz in (false, true)
        f = fixture(; cwz, seed=20261040 + cwz)
        result = J._jade_consensus_solve(f.problem, f.initial;
            rho=1.0, outer_steps=2, inner_steps=3, z_initial=f.truth)
        @test result.valid
        @test result.status === :outer_limit_reached
        @test length(result.trace.outer) == 2
        @test all(isfinite, result.state.C)
        @test all(isfinite, result.state.x)
        @test all(abs.(result.state.x) .<= 1)
        @test result.state.x[f.problem.fixed] ==
              J._pm.(f.problem.fixed_bits[f.problem.fixed])
        @test J._syndrome_weight(f.code, result.z .< 0) == 0
        @test all(r -> isfinite(r.augmented_after_physical) &&
                       isfinite(r.primal_rms) && isfinite(r.dual_rms) &&
                       isfinite(r.projected_gradient_rms_after_physical_pre_code) &&
                       isfinite(r.projected_gradient_rms_after_code_pre_dual),
                  result.trace.outer)
        @test all(r -> r.decoder_certificate_evaluated,
                  result.trace.outer)
        @test isfinite(result.trace.final_projected_gradient_rms_post_dual)
        @test !result.trace.exact_subproblem_claimed
        @test !result.trace.convergence_claimed
        cwz && @test all(isfinite, result.state.theta)
    end
end

@testset "Arguments and dual support are checked" begin
    f = fixture(seed=20261050)
    @test_throws ArgumentError J._jade_consensus_solve(
        f.problem, f.initial; rho=0.0)
    @test_throws ArgumentError J._jade_consensus_solve(
        f.problem, f.initial; outer_steps=-1)
    @test_throws DimensionMismatch J._jade_consensus_solve(
        f.problem, f.initial; lambda_initial=zeros(f.code.n-1))
    bad = zeros(f.code.n)
    bad[findfirst(f.problem.fixed)] = 1.0
    @test_throws ArgumentError J._jade_consensus_solve(
        f.problem, f.initial; lambda_initial=bad)
end

end # module
