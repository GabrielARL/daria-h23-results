using Test

include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_speed_s6.jl"))

const S6 = JointCBZTemporalSpeedS6
const S5 = S6.S5

function speed_s6_fixture()
    nbits = 6
    carriers = 3

    function local_problem()
        (; active=collect(1:carriers),
           fixed_symbols=zeros(ComplexF64, carriers),
           data_idx=collect(1:carriers),
           bit_indices=[1 3 5; 2 4 6],
           inner_mask=falses(nbits),
           inner_bits=falses(nbits),
           neighbor_idx=[1 2 3; 2 3 1],
           symbol_slots=collect(1:carriers),
           smooth_edges=[(1, 2), (2, 3)])
    end

    C0 = Array{ComplexF64}(undef, 2, carriers, 2)
    C0[:, :, 1] .= ComplexF64[
        0.8+0.2im  -0.3+0.7im   0.5-0.1im;
        0.1-0.4im   0.6+0.3im  -0.2+0.9im
    ]
    C0[:, :, 2] .= ComplexF64[
        0.7+0.1im  -0.2+0.6im   0.4-0.2im;
        0.2-0.3im   0.5+0.4im  -0.1+0.8im
    ]
    y = ComplexF64[
         0.2-0.1im   0.3+0.2im;
        -0.7+0.4im  -0.5+0.1im;
         0.5+0.6im   0.4+0.7im
    ]
    checks = [[1, 2, 3, 4], [3, 4, 5, 6]]
    fixed = trues(nbits)
    fixed_bits = BitVector([false, true, false, true, false, true])
    problem = (; y, C0, nbits, variances=[1.3, 1.1],
        locals=[local_problem(), local_problem()], fixed, fixed_bits,
        code=(; check_vars=checks))
    jc = S6.JC.Config(expected_variance_weight=0.8,
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        beta=0.8, rho=3.0)
    robust = S6.JR.RobustConfig(jc, 0.9)
    prior = S6.JT.TemporalPrior(
        ComplexF64[0.9+0.1im], Float64[0.25])
    config = S6.JT.TemporalConfig(robust, prior)
    initial_b = Float64.(fixed_bits)
    plan = S6.JC.prepare(checks, nbits)
    (; problem, initial_C=copy(C0), initial_b, config, plan)
end

@testset "DARIA-SPEED-02 cached evaluation is exact" begin
    fixture = speed_s6_fixture()
    (; problem, initial_C, initial_b, config, plan) = fixture
    state = S6.JC.initialize(problem, initial_C, initial_b; plan)
    cache = S6.EvaluationCache(problem)

    reference_weights = S6.JR.weights(problem, state, config.robust)
    candidate_weights = S6.weights!(cache, problem, state, config.robust)
    @test isequal(candidate_weights, reference_weights)
    weights_identity = cache.weights
    energies_identity = cache.energies
    symbol_identities = objectid.(cache.symbols)
    fixed_weights = copy(candidate_weights.w)

    reference_base = S6.JC.objective(
        problem, state, plan; config=config.robust.jc)
    candidate_base = S6.base_objective!(
        cache, problem, state, plan; config=config.robust.jc)
    @test isequal(candidate_base, reference_base)

    reference_robust = S6.JR.objective(
        problem, state, plan; config=config.robust)
    candidate_robust = S6.robust_objective!(
        cache, problem, state, plan; config=config.robust)
    @test isequal(candidate_robust, reference_robust)

    reference_surrogate = S6.JR.surrogate(
        problem, state, plan, fixed_weights; config=config.robust)
    candidate_surrogate = S6.robust_surrogate!(
        cache, problem, state, plan, cache.weights; config=config.robust)
    @test isequal(candidate_surrogate, reference_surrogate)
    @test isequal(cache.weights, fixed_weights)

    reference_temporal = S6.JT.temporal_term(
        problem, state.C, config.prior)
    candidate_temporal = S6.temporal_term!(
        cache, problem, state.C, config.prior)
    @test isequal(candidate_temporal, reference_temporal)

    reference_objective = S6.JT.objective(
        problem, state, plan; config)
    candidate_objective = S6.objective!(cache, problem, state, plan; config)
    @test isequal(candidate_objective, reference_objective)
    reference_temporal_surrogate = S6.JT.surrogate(
        problem, state, plan, fixed_weights; config)
    candidate_temporal_surrogate = S6.surrogate!(
        cache, problem, state, plan, cache.weights; config)
    @test isequal(candidate_temporal_surrogate,
        reference_temporal_surrogate)

    S6.weights!(cache, problem, state, config.robust)
    @test cache.weights === weights_identity
    @test cache.energies === energies_identity
    @test objectid.(cache.symbols) == symbol_identities
    @test cache.weight_refills == 2
    @test cache.diagnostic_weight_refills == 4
end

@testset "DARIA-SPEED-02 solve is bitwise SPEED-S5" begin
    fixture = speed_s6_fixture()
    (; problem, initial_C, initial_b, config, plan) = fixture
    common = (; plan, config, iterations=2,
        channel_kkt_tolerance=1e-8,
        nonincrease_tolerance=1e-10,
        accept_word=word -> false,
        early_stop_on_accepted=false,
        audit_systems=false)
    reference = S5.solve(problem, initial_C, initial_b; common...)
    candidate_cache = S6.SolveCache()
    candidate = S6.solve(problem, initial_C, initial_b;
        common..., cache=candidate_cache)

    @test isequal(candidate.state.C, reference.state.C)
    @test isequal(candidate.state.b, reference.state.b)
    @test isequal(candidate.state.x, reference.state.x)
    @test isequal(candidate.state.parity.z, reference.state.parity.z)
    @test isequal(candidate.state.parity.dual,
        reference.state.parity.dual)
    @test isequal(candidate.word, reference.word)
    @test isequal(candidate.hard_word_history,
        reference.hard_word_history)
    @test isequal(candidate.trace, reference.trace)
    @test isequal(candidate.cache_counters, reference.cache_counters)
    @test isequal(candidate.workspace_counters,
        reference.workspace_counters)
    @test S6.evaluation_record(candidate_cache).channel_buffer_resizes == 1
end
