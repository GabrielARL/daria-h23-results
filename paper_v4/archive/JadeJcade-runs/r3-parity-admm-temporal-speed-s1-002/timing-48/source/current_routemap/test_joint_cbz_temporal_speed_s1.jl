using JadeJcade
using LinearAlgebra
using Random
using SparseArrays
using Test

include(joinpath(@__DIR__, "joint_cbz_temporal_admm.jl"))
include(joinpath(@__DIR__, "joint_cbz_temporal_receiver.jl"))
include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s1.jl"))

const JT = JointCBZTemporalADMM
const RX = JointCBZTemporalReceiver
const S1 = JointCBZTemporalSpeedS1
const JR = JT.JR
const JC = JT.JC
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0
const DELTA = 0.926
const ROBUST = JR.RobustConfig(JC.Config(), DELTA)

@test S1.RX === RX
@test S1.JT === JT
@test S1.JR === JR
@test S1.JC === JC

# A generated three-symbol frame.  No measured capture is loaded by this test.
function frame_fixture(; symbols=3, seed=20261022, noise=0.08, drift=0.05,
                       tap_drift=0.0)
    modem = JadeJcade.Jade.Modulation(;
        nc=64, np=16, bw=TEST_FS / TEST_FC, bpc=2,
        pilot_placement=:before_encoding, pilot_ratio=0.0,
        inner_pilot_ratio=0.4, ldpc_scope=:frame,
        frame_duration_s=symbols * 80 / TEST_FS, frame_ofdm_symbols=symbols,
        frame_crc_bits=16, ldpc_k=60, ldpc_n=240, ldpc_npc=3,
        ldpc_method=:frame_sparse, bp_iterations=4,
        partial_fft_parts=4, partial_fft_nbands=1, mode=:joint_cz,
        partial_fft_combiner=:anchored, joint_cz_ici_half_width=1,
        residual_cfo_candidates=(0.0,), residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,),
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        expected_qpsk_variance_weight=1.0, sync=false)
    isvalid(modem, TEST_FC, TEST_FS) || error("invalid test modem")
    code = CORE._code(modem)
    layouts = CORE._frame_layouts(modem, TEST_FS)
    payload = rand(Xoshiro(seed), Bool, JadeJcade.framepayloadbits(modem, TEST_FS))
    transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
    received = similar(transmitted)
    block = CORE._blocklen(modem)
    for symbol in 1:symbols
        range = 1+(symbol-1)*block:symbol*block
        x = transmitted[range]
        delayed = zeros(ComplexF64, length(x))
        delayed[3:end] .= x[1:end-2]
        received[range] = 0.92cis(0.17 + drift * (symbol - 1)) .* x .+
            (0.07 - 0.025im) * (1 + tap_drift * (symbol - 1)) .* delayed
    end
    received .+= noise .* randn(Xoshiro(seed + 1), ComplexF64, length(received))
    observations = CORE._frame_observations(modem, received, symbols)
    problem = CORE._joint_cz_problem(modem, code, layouts, observations; cfo=0.0)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    word = BitVector(CORE._encode(code, CORE._build_message(modem, code, framed)))
    CORE._syndrome_weight(code, word) == 0 || error("fixture word is not a codeword")
    (; modem, code, problem, word, noise_power=noise^2)
end

function temporal_config(fixture)
    derived = JT.derive_prior(fixture.problem;
        anchor_weight=ROBUST.jc.channel_anchor_weight,
        pilot_noise=JT.pilot_noise_variance(fixture.problem, fixture.noise_power))
    JT.TemporalConfig(ROBUST, derived.prior)
end

function hard_initialization(problem)
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    b = Float64.(llr .< 0)
    b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    b
end

maximum_absolute(a, b) = maximum(abs.(a .- b); init=0.0)

function system_exact(candidate, reference)
    size(candidate.normal) == size(reference.normal) &&
        candidate.variable_count == reference.variable_count &&
        candidate.normal.colptr == reference.normal.colptr &&
        rowvals(candidate.normal) == rowvals(reference.normal) &&
        isequal(nonzeros(candidate.normal), nonzeros(reference.normal)) &&
        isequal(candidate.rhs, reference.rhs) &&
        candidate.global_indices == reference.global_indices &&
        candidate.offsets == reference.offsets &&
        candidate.symbol_counts == reference.symbol_counts &&
        candidate.coupled_entries == reference.coupled_entries
end

@testset "Duplicate reduction starts by assignment, exactly as sparse" begin
    sequences = (
        ComplexF64[1e16, 1.0, -1e16],
        ComplexF64[-0.0 - 0.0im],
        ComplexF64[-0.0 + 0.0im, 0.0 - 0.0im],
    )
    for contributions in sequences
        expected = only(nonzeros(sparse(fill(1, length(contributions)),
            fill(1, length(contributions)), contributions, 1, 1)))
        values = ComplexF64[42.0 + 7.0im]
        seen = falses(1)
        for value in contributions
            S1._accumulate!(values, seen, 1, value)
        end
        @test isequal(only(values), expected)
    end
end

@testset "The fixed cache reproduces both frozen sparse assembly layers bitwise" begin
    fixture = frame_fixture()
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    state = JC.initialize(problem, problem.C0, hard_initialization(problem); plan)
    w = JR.weights(problem, state, config.robust).w
    reference = JT.coupled_system(problem, state, w; config)
    counters = S1.CacheCounters()
    channel = S1.build_channel_cache(problem, state, w; config, counters)
    @test system_exact(S1.cached_system(channel), reference)
    @test S1.pattern_matches(channel)
    @test channel.factor.p == cholesky(Hermitian(reference.normal); check=true).p
    @test counters.pattern_builds == 1
    @test counters.symbolic_analysis_attempts == 1
    @test counters.symbolic_analyses == 1
    @test counters.numeric_factorization_attempts == 1
    @test counters.numeric_factorizations == 1
    @test counters.linear_solve_attempts == counters.linear_solves == 0

    # Change the bit state and weights.  The refill path, not the build path,
    # must still equal a fresh frozen two-level assembly bit for bit.
    @inbounds for bit in eachindex(state.b)
        if !problem.fixed[bit]
            state.b[bit] = clamp(0.93state.b[bit] + 0.035, 0.0, 1.0)
            state.x[bit] = 1.0 - 2.0state.b[bit]
        end
    end
    w2 = JR.weights(problem, state, config.robust).w
    reference2 = JT.coupled_system(problem, state, w2; config)
    candidate2 = S1.refill!(channel, problem, state, w2; config, counters)
    @test system_exact(candidate2, reference2)
    @test counters.numeric_refills == 1
    @test counters.postbuild_triplet_rebuilds == 0
    @test counters.postbuild_sparse_rebuilds == 0
    @test counters.postbuild_findnz_calls == 0
    @test counters.pattern_fallbacks == 0
end

@testset "Fresh numeric refactorization preserves the channel update" begin
    fixture = frame_fixture(; noise=0.11)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    b0 = hard_initialization(problem)
    reference_state = JC.initialize(problem, problem.C0, b0; plan)
    candidate_state = deepcopy(reference_state)
    w = JR.weights(problem, reference_state, config.robust).w
    reference_update = JT.channel_update!(problem, reference_state, w; config)
    cache = S1.SolveCache()
    candidate_update = S1.channel_update!(problem, candidate_state, w, cache; config)
    @test propertynames(candidate_update) == propertynames(reference_update)
    @test reference_update.stationarity_passed == candidate_update.stationarity_passed
    @test maximum_absolute(candidate_state.C, reference_state.C) <= 1e-12
    @test cache.counters.numeric_factorizations == 1
    @test cache.counters.numeric_factorization_attempts == 1
    @test cache.counters.linear_solve_attempts == cache.counters.linear_solves == 1

    # A second call exercises public cholesky! on the retained symbolic factor.
    @inbounds for bit in eachindex(reference_state.b)
        problem.fixed[bit] && continue
        value = clamp(0.85reference_state.b[bit] + 0.075, 0.0, 1.0)
        reference_state.b[bit] = value
        candidate_state.b[bit] = value
        reference_state.x[bit] = candidate_state.x[bit] = 1.0 - 2.0value
    end
    w2 = JR.weights(problem, reference_state, config.robust).w
    reference_update2 = JT.channel_update!(problem, reference_state, w2; config)
    candidate_update2 = S1.channel_update!(problem, candidate_state, w2, cache; config)
    @test reference_update2.stationarity_passed == candidate_update2.stationarity_passed
    @test maximum_absolute(candidate_state.C, reference_state.C) <= 1e-10
    record = S1.cache_record(cache)
    @test record.pattern_builds == record.symbolic_analyses == 1
    @test record.symbolic_analysis_attempts == record.symbolic_analysis_successes == 1
    @test record.numeric_factorization_attempts == 2
    @test record.numeric_factorizations == 2
    @test record.linear_solve_attempts == record.linear_solve_successes == 2
    @test record.numeric_refills == 1
    @test record.pattern_intact
    @test record.pattern_fallbacks == 0
end

@testset "Lockstep updates audit the same candidate pre-channel system" begin
    fixture = frame_fixture(; noise=0.12)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    b0 = hard_initialization(problem)
    reference_state = JC.initialize(problem, problem.C0, b0; plan)
    candidate_state = deepcopy(reference_state)
    cache = S1.SolveCache()
    for update in 1:6
        reference = RX.step!(problem, reference_state, plan; config)
        candidate = S1.step!(problem, candidate_state, plan, cache;
            config, audit_systems=true)
        @test propertynames(candidate) == propertynames(reference)
        @test candidate.completed == reference.completed
        @test candidate.numerical_status == reference.numerical_status
        @test candidate.stopped_after == reference.stopped_after
        @test maximum_absolute(candidate_state.C, reference_state.C) <= 1e-10
        @test maximum_absolute(candidate_state.b, reference_state.b) <= 1e-10
        @test maximum_absolute(candidate_state.x, reference_state.x) <= 1e-10
        @test maximum_absolute(candidate_state.parity.q, reference_state.parity.q) <= 1e-10
        @test maximum_absolute(candidate_state.parity.z, reference_state.parity.z) <= 1e-10
        @test maximum_absolute(candidate_state.parity.dual,
            reference_state.parity.dual) <= 1e-10
        @test JC.hard_word(problem, candidate_state) == JC.hard_word(problem, reference_state)
        @test length(cache.audit_records) == update
        @test cache.audit_records[end].passed
        candidate.completed || break
    end
    @test all(record -> record.nzval_bitwise_equal && record.rhs_bitwise_equal &&
        record.permutation_equal && record.finite, cache.audit_records)
    @test cache.counters.audit_assemblies == length(cache.audit_records)
    @test cache.counters.numeric_factorizations == length(cache.audit_records)
    @test cache.counters.numeric_factorization_attempts == length(cache.audit_records)
    @test cache.counters.linear_solve_attempts == length(cache.audit_records)
    @test cache.counters.linear_solves == length(cache.audit_records)
    @test cache.counters.symbolic_analyses == 1
end

@testset "The bounded receiver keeps all discrete behavior and a fresh per-solve cache" begin
    fixture = frame_fixture(; noise=0.12)
    problem, truth = fixture.problem, fixture.word
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    b0 = hard_initialization(problem)
    reference = RX.solve(problem, problem.C0, b0; plan, config, iterations=20,
        accept_word=word -> word == truth)
    cache = S1.SolveCache()
    candidate = S1.solve(problem, problem.C0, b0; plan, config, iterations=20,
        accept_word=word -> word == truth, cache, audit_systems=true)
    @test candidate.word == reference.word
    @test candidate.hard_word_history == reference.hard_word_history
    @test candidate.syndrome == reference.syndrome
    @test candidate.known_bits_valid == reference.known_bits_valid
    @test candidate.accepted == reference.accepted
    @test candidate.numerical_status == reference.numerical_status
    @test candidate.numerical_reason == reference.numerical_reason
    @test candidate.termination_reason == reference.termination_reason
    @test candidate.trace.iterations_run == reference.trace.iterations_run
    @test candidate.trace.update_attempts == reference.trace.update_attempts
    @test candidate.trace.first_valid_iteration == reference.trace.first_valid_iteration
    @test candidate.trace.first_accepted_iteration == reference.trace.first_accepted_iteration
    @test maximum_absolute(candidate.state.C, reference.state.C) <= 1e-10
    @test maximum_absolute(candidate.state.b, reference.state.b) <= 1e-10
    @test maximum_absolute(candidate.state.x, reference.state.x) <= 1e-10
    @test maximum_absolute(candidate.state.parity.q, reference.state.parity.q) <= 1e-10
    @test maximum_absolute(candidate.state.parity.z, reference.state.parity.z) <= 1e-10
    @test maximum_absolute(candidate.state.parity.dual, reference.state.parity.dual) <= 1e-10
    @test candidate.cache_counters.pattern_builds == 1
    @test candidate.cache_counters.symbolic_analyses == 1
    @test candidate.cache_counters.numeric_factorizations == candidate.trace.iterations_run
    @test candidate.cache_counters.numeric_factorization_attempts ==
        candidate.trace.iterations_run
    @test candidate.cache_counters.linear_solve_attempts == candidate.trace.iterations_run
    @test candidate.cache_counters.linear_solve_successes == candidate.trace.iterations_run
    @test candidate.cache_counters.numeric_refills == candidate.trace.iterations_run - 1
    @test candidate.cache_counters.system_audits == candidate.trace.iterations_run
    @test candidate.cache_counters.system_audits_passed
    @test candidate.cache_counters.pattern_fallbacks == 0
    @test candidate.cache_counters.solve_claimed
    @test !candidate.cache_counters.poisoned
    @test_throws ArgumentError S1.solve(problem, problem.C0, b0; plan, config,
        iterations=2, cache)
end

@testset "A changed pattern configuration refuses without fallback" begin
    fixture = frame_fixture()
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    state = JC.initialize(problem, problem.C0, hard_initialization(problem); plan)
    w = JR.weights(problem, state, config.robust).w
    cache = S1.SolveCache()
    S1.channel_update!(problem, state, w, cache; config)
    changed_prior = JT.TemporalPrior(config.prior.gain, 1.01 .* config.prior.precision)
    changed = JT.TemporalConfig(config.robust, changed_prior)
    @test_throws ErrorException S1.refill!(cache, problem, state, w; config=changed)
    @test cache.counters.pattern_mismatches == 1
    @test cache.counters.pattern_fallbacks == 0

    # Structural metadata is guarded by independent snapshots as well as by
    # the CSC pattern check.  A caller-visible metadata mutation cannot be
    # accepted as a refill of the frozen system.
    metadata_cache = S1.SolveCache()
    metadata_state = JC.initialize(problem, problem.C0,
        hard_initialization(problem); plan)
    S1.channel_update!(problem, metadata_state, w, metadata_cache; config)
    expected_first = metadata_cache.channel.expected_global_indices[1]
    metadata_cache.channel.global_indices[1] += 1
    @test metadata_cache.channel.expected_global_indices[1] == expected_first
    @test_throws ErrorException S1.refill!(metadata_cache, problem,
        metadata_state, w; config)
    @test metadata_cache.counters.pattern_mismatches == 1
end

@testset "Factorization and bounded-solve exceptions never publish a channel update" begin
    fixture = frame_fixture(; noise=0.12)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    b0 = hard_initialization(problem)
    initial_C = copy(problem.C0)

    # The channel entry point accepts a supplied half-quadratic weight vector.
    # Deliberately negative weights make the actual cached matrix non-PD and
    # exercise public sparse Cholesky without adding a production test hook.
    state = JC.initialize(problem, initial_C, b0; plan)
    cache = S1.SolveCache()
    error = try
        S1.channel_update!(problem, state,
            fill(-1.0e12, JR.rows_count(problem)), cache; config)
        nothing
    catch caught
        caught
    end
    @test error isa PosDefException
    @test occursin("positive definite", lowercase(sprint(showerror, error)))
    @test isequal(state.C, initial_C)
    @test state.steps == 0 && state.parity.total_updates == 0
    @test cache.channel === nothing
    @test cache.poisoned
    @test cache.counters.pattern_builds == 1
    @test cache.counters.symbolic_analysis_attempts == 1
    @test cache.counters.symbolic_analyses == 0
    @test cache.counters.numeric_factorization_attempts == 1
    @test cache.counters.numeric_factorizations == 0
    @test cache.counters.linear_solve_attempts == cache.counters.linear_solves == 0

    # A failed first factor cannot be retried through either entry point.  The
    # attempt/success evidence must remain unchanged on the refused calls.
    failed_counts = S1.cache_record(cache)
    @test_throws ErrorException S1.channel_update!(problem, state,
        JR.weights(problem, state, config.robust).w, cache; config)
    @test S1.cache_record(cache) == failed_counts
    @test_throws ArgumentError S1.solve(problem, initial_C, b0; plan, config,
        iterations=1, cache)

    # The bounded solve's unchanged exception contract is checked separately:
    # an invalid bit curvature throws before C, is retained as one incomplete
    # attempt, and cannot expose a partial channel solution.
    nonconvex = JT.TemporalConfig(
        JR.RobustConfig(JC.Config(beta=1.0e3), DELTA), config.prior)
    failed_solve_cache = S1.SolveCache()
    result = S1.solve(problem, initial_C, b0; plan, config=nonconvex,
        iterations=3, cache=failed_solve_cache)
    @test result.numerical_status == :failed
    @test result.numerical_reason == :exception
    @test result.termination_reason == :numerical_failure
    @test result.trace.update_attempts == 1
    @test result.trace.iterations_run == 0
    @test result.numerical_failure_update == 1
    attempt = only(result.trace.updates)
    @test !attempt.completed && attempt.completed_update === nothing
    @test attempt.stopped_after == :exception
    @test !attempt.channel_ran && !attempt.consensus_ran
    @test occursin("nonconvex bit subproblem", result.trace.exception)
    @test isequal(result.state.C, initial_C)
    @test result.state.parity.total_updates == 0
    @test isempty(result.hard_word_history)
    @test result.cache_counters.solve_claimed
    @test_throws ArgumentError S1.solve(problem, initial_C, b0; plan,
        config, iterations=1, cache=failed_solve_cache)
end
