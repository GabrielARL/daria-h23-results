using JadeJcade
using LinearAlgebra
using Random
using Test

include(joinpath(@__DIR__, "joint_cbz_robust_admm.jl"))

const JR = JointCBZRobustADMM
const JC = JR.JC
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0
const RED_DELTA = 1.345

@testset "Half-quadratic identities of the pseudo-Huber fit" begin
    rng = Xoshiro(20261030)
    for _ in 1:400
        E = 10.0^(rand(rng) * 6 - 4)
        delta = 10.0^(rand(rng) * 2 - 1)
        w = JR.huber_weight(E, delta)
        @test 0 < w <= 1
        @test w ≈ 1 / sqrt(1 + E / delta^2)
        # The textbook form cancels for small E/delta^2; compare it in extended precision.
        direct = Float64(2big(delta)^2 * (sqrt(1 + big(E) / big(delta)^2) - 1))
        @test JR.huber_fit(E, delta) ≈ direct rtol=1e-12
        # The surrogate touches the fit at w* and lies above it elsewhere.
        @test w * E + JR.huber_dual(w, delta) ≈ JR.huber_fit(E, delta) rtol=1e-12
        for other in (0.05, 0.3, 0.7, 0.99, 1.0)
            @test other * E + JR.huber_dual(other, delta) >= JR.huber_fit(E, delta) - 1e-12 * (1 + E)
        end
        # Quadratic for small residuals, linear growth for large ones.
        @test JR.huber_fit(1e-6 * delta^2, delta) ≈ 1e-6 * delta^2 rtol=1e-6
    end
    @test JR.huber_weight(7.3, Inf) === 1.0
    @test JR.huber_fit(7.3, Inf) === 7.3
    @test JR.huber_dual(1.0, Inf) === 0.0
    @test_throws ArgumentError JR.RobustConfig(delta=0.0)
    @test_throws ArgumentError JR.RobustConfig(delta=-1.0)
    @test JR.RobustConfig(delta=Inf).delta == Inf
    @test JR.RobustConfig(delta=RED_DELTA).jc == JC.Config()
end

function small_fixture(; noise=0.001)
    modem = JadeJcade.Jade.Modulation(;
        nc=64, np=16, bw=TEST_FS / TEST_FC, bpc=2,
        ldpc_n=80, ldpc_k=20, ldpc_npc=3,
        ldpc_method=:frame_sparse, ldpc_scope=:block,
        pilot_placement=:outer_comb, pilot_ratio=0.25,
        inner_pilot_ratio=0.2, partial_fft_parts=4,
        partial_fft_nbands=1, bp_iterations=4, mode=:joint_cz,
        joint_cz_ici_half_width=1,
        residual_cfo_candidates=(0.0,), residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,),
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        expected_qpsk_variance_weight=1.0)
    code = CORE._code(modem)
    layout = CORE._layout(modem, TEST_FS)
    payload = rand(Xoshiro(20261016), Bool, JadeJcade.bitspersymbol(modem))
    transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
    delayed = zeros(ComplexF64, length(transmitted))
    delayed[3:end] .= transmitted[1:end-2]
    received = 0.92cis(0.17) .* transmitted .+ (0.07 - 0.025im) .* delayed .+
        noise * randn(Xoshiro(20261017), ComplexF64, length(transmitted))
    observations = CORE._frame_observations(modem, received, 1)
    problem = CORE._joint_cz_problem(modem, code, [layout], observations; cfo=0.0)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    word = BitVector(CORE._encode(code, CORE._build_message(modem, code, framed)))
    (; modem, code, payload, problem, word)
end

function initial_point(problem)
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    x = clamp.(tanh.(llr ./ 2), -0.85, 0.85)
    b = (1 .- x) ./ 2
    C = problem.C0 .+ 0.01randn(Xoshiro(20261018), ComplexF64, size(problem.C0))
    C, b
end

# The channel block's solver label is the one renamed field (weighted normal equations).
numeric_fields(update, names=propertynames(update)) = Dict(
    name => getproperty(update, name) for name in names
    if name != :solver && getproperty(update, name) isa Union{Real,Symbol,Nothing})

@testset "Observation energies sum to RED-001's fit" begin
    fixture = small_fixture()
    problem = fixture.problem
    plan = JC.prepare(problem)
    C, b = initial_point(problem)
    state = JC.initialize(problem, C, b; plan)
    E = JR.observation_energies!(zeros(JR.rows_count(problem)), problem, state.C, state.x, 1.0)
    base = JC.objective(problem, state, plan)
    @test sum(E) ≈ base.terms.physical + base.terms.expected_variance rtol=1e-12
    active = JR.active_rows(problem)
    @test count(active) == sum(length(lp.active) for lp in problem.locals)
    @test all(iszero, E[.!active])
    # At a hard word the expected-variance part vanishes and E is the squared residual alone.
    hard = JC.initialize(problem, problem.C0, Float64.(fixture.word); plan)
    E_hard = JR.observation_energies!(zeros(JR.rows_count(problem)), problem, hard.C, hard.x, 1.0)
    base_hard = JC.objective(problem, hard, plan)
    # At a hard word |s|^2 = 1 up to rounding, so the variance term is zero to about 1e-11.
    @test abs(base_hard.terms.expected_variance) <= 1e-9
    @test sum(E_hard) ≈ base_hard.terms.physical + base_hard.terms.expected_variance rtol=1e-12
    # Weights: unit at delta = Inf, below one otherwise, with the registered statistics.
    unit = JR.weights(problem, state, JR.RobustConfig(delta=Inf))
    @test all(==(1.0), unit.w) && unit.weight_mean == 1.0 && unit.weights_below_half == 0
    robust = JR.weights(problem, state, JR.RobustConfig(delta=RED_DELTA))
    @test all(0 .< robust.w .<= 1)
    @test robust.weight_min <= robust.weight_mean <= 1
    @test robust.active_observations == count(active)
end

@testset "Reduction: delta = Inf reproduces RED-001 bitwise" begin
    fixture = small_fixture()
    problem = fixture.problem
    C, b = initial_point(problem)
    config = JR.RobustConfig(delta=Inf)
    plan = JC.prepare(problem)
    # The objective and its terms.
    state = JC.initialize(problem, C, b; plan)
    mine = JR.objective(problem, state, plan; config)
    theirs = JC.objective(problem, state, plan)
    @test mine.loss === theirs.loss
    @test mine.terms.physical === theirs.terms.physical
    @test mine.terms.robust_fit === theirs.terms.physical + theirs.terms.expected_variance
    # The complete joint solve.
    for accept in (word -> false, word -> true), iterations in (1, 6)
        reference = JC.solve(problem, C, b; plan, iterations, accept_word=accept)
        candidate = JR.solve(problem, C, b; plan, config, iterations, accept_word=accept)
        @test candidate.word == reference.word
        @test candidate.syndrome == reference.syndrome
        @test candidate.accepted == reference.accepted
        @test candidate.termination_reason == reference.termination_reason
        @test candidate.state.C == reference.state.C
        @test candidate.state.b == reference.state.b
        @test candidate.state.x == reference.state.x
        @test candidate.state.parity.z == reference.state.parity.z
        @test candidate.state.parity.dual == reference.state.parity.dual
        @test candidate.state.steps == reference.state.steps
        @test length(candidate.trace.updates) == length(reference.trace.updates)
        for (m, t) in zip(candidate.trace.updates, reference.trace.updates)
            @test numeric_fields(m, propertynames(t)) == numeric_fields(t)
        end
        @test length(candidate.hard_word_history) == candidate.trace.iterations_run
    end
end

@testset "Profile at delta = Inf equals RED-001's channel fit bitwise" begin
    fixture = small_fixture()
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = JR.RobustConfig(delta=Inf)
    reference = JC.initialize(problem, problem.C0, Float64.(fixture.word); plan)
    update = JC.channel_update!(problem, reference; kkt_tolerance=1e-10)
    reference_loss = JC.objective(problem, reference, plan).loss
    for start in (problem.C0, problem.C0 .+ 0.1randn(Xoshiro(1), ComplexF64, size(problem.C0)))
        p = JR.profile(problem, plan, fixture.word, config; start_C=start)
        @test p.iterations == 1
        @test p.converged && p.stationarity_passed
        @test p.state.C == reference.C
        @test p.after.loss === reference_loss
        @test p.reevaluation_passed && p.zero_terms_passed && p.nonincrease_passed
        @test p.weight_mean == 1.0
    end
    @test update.stationarity_passed
end

@testset "Robust profile: unique fixed point, monotone, stationary, exact reevaluation" begin
    fixture = small_fixture(; noise=0.05)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = JR.RobustConfig(delta=RED_DELTA)
    from_C0 = JR.profile(problem, plan, fixture.word, config)
    perturbed = problem.C0 .+ 0.2randn(Xoshiro(2), ComplexF64, size(problem.C0))
    from_perturbed = JR.profile(problem, plan, fixture.word, config; start_C=perturbed)
    for p in (from_C0, from_perturbed)
        @test p.converged && p.stationarity_passed
        @test p.maximum_relative_kkt <= 1e-10
        @test p.nonincrease_passed && p.reevaluation_passed && p.zero_terms_passed
        @test p.iterations >= 1
        # The reported loss equals a direct recomputation of sum 2 phi + anchor + smoothness.
        stats = JR.weights(problem, p.state, config)
        direct = sum(JR.huber_fit(stats.E[r], RED_DELTA) for r in eachindex(stats.E) if stats.active[r])
        @test p.robust_fit ≈ direct rtol=1e-12
        @test p.after.loss ≈ direct + p.anchor + p.smoothness rtol=1e-12
        @test p.robust_fit <= p.quadratic_fit
        @test p.weight_min < 1
    end
    scale = max(1.0, norm(from_C0.state.C))
    @test norm(from_C0.state.C - from_perturbed.state.C) <= 1e-7 * scale
    @test abs(from_C0.after.loss - from_perturbed.after.loss) <= 1e-9 * max(1.0, abs(from_C0.after.loss))
    # The robust minimizer differs from the quadratic one when the weights are not all one.
    quadratic = JR.profile(problem, plan, fixture.word, JR.RobustConfig(delta=Inf))
    @test from_C0.state.C != quadratic.state.C
    @test from_C0.after.loss < quadratic.after.loss
end

@testset "Weighted blocks: exact for the surrogate, non-increasing for the robust objective" begin
    fixture = small_fixture(; noise=0.05)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = JR.RobustConfig(delta=RED_DELTA)
    C, b = initial_point(problem)
    state = JC.initialize(problem, C, b; plan)
    # The bit surrogate's coordinate gradient equals a finite difference of Q at fixed w.
    stats = JR.weights(problem, state, config)
    workspace = JR.bit_workspace(problem, state, stats.w; config)
    free = findall(!, problem.fixed)
    rng = Xoshiro(3)
    for bit in free[randperm(rng, length(free))[1:6]]
        model = JC.coordinate_model(workspace, problem, state, plan, bit; config=config.jc)
        h = 1e-6
        original = state.b[bit]
        plus = deepcopy(state); plus.b[bit] = original + h; plus.x[bit] = 1 - 2plus.b[bit]
        minus = deepcopy(state); minus.b[bit] = original - h; minus.x[bit] = 1 - 2minus.b[bit]
        numeric = (JR.surrogate(problem, plus, plan, stats.w; config) -
                   JR.surrogate(problem, minus, plan, stats.w; config)) / 2h
        @test model.gradient ≈ numeric atol=1e-5 * max(1.0, abs(model.gradient))
    end
    # The bit block follows the surrogate's exact model: its predicted history matches Q_w,
    # never rises, and J sits below Q_w by the non-negative majorization gap.
    block = JR.bit_block!(problem, deepcopy(state), plan, stats.w; config)
    @test abs(block.predicted_actual_discrepancy) <= 2e-9 * max(1, abs(block.after))
    @test all(diff(block.predicted_objective_history) .<= 5e-12)
    @test block.majorization_gap >= -1e-9 * max(1, abs(block.after))
    @test block.after <= block.before + 1e-10 * max(1, abs(block.before))
    unit = JR.bit_block!(problem, deepcopy(state), plan, ones(length(stats.w));
        config=JR.RobustConfig(delta=Inf))
    @test unit.majorization_gap == 0
    # One robust update: certified blocks, robust objective non-increasing at every block.
    update = JR.step!(problem, state, plan; config)
    @test update.completed
    @test update.bit_kkt_converged && update.bit_monotonicity_passed
    @test update.stationarity_passed && update.channel_monotonicity_passed
    @test update.after_b <= update.before_b + 1e-10 * max(1.0, abs(update.before_b))
    @test update.after_C <= update.before_C + 1e-10 * max(1.0, abs(update.before_C))
    @test 0 < update.bit_weight_min <= update.bit_weight_mean <= 1
    @test update.after_update_terms.delta == RED_DELTA
    # Surrogate majorization at the state after the channel block.
    after = JR.weights(problem, state, config)
    @test JR.surrogate(problem, state, plan, after.w; config) ≈
        JR.objective(problem, state, plan; config).loss rtol=1e-12
    @test JR.surrogate(problem, state, plan, fill(0.6, length(after.w)); config) >=
        JR.objective(problem, state, plan; config).loss - 1e-9
end

@testset "Robust solve with the registered coefficients runs and keeps RED-001's invariants" begin
    fixture = small_fixture(; noise=0.05)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = JR.RobustConfig(delta=RED_DELTA)
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    b = Float64.(llr .< 0)
    b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    result = JR.solve(problem, problem.C0, b; plan, config, iterations=4, accept_word=w -> false)
    @test result.numerical_status == :passed
    @test result.trace.iterations_run == 4
    @test length(result.hard_word_history) == 4
    @test result.trace.delta == RED_DELTA
    @test result.trace.data_fit == :pseudo_huber_of_expected_residual_energy
    @test result.state.parity.total_updates == result.state.steps == 4
    @test all(u -> u.fixed_bits_valid, result.trace.updates)
    @test all(u -> u.completed && u.bit_kkt_converged && u.bit_monotonicity_passed &&
                   u.channel_monotonicity_passed && u.stationarity_passed, result.trace.updates)
    parity = plan.parity
    for check in 1:length(parity.offsets)-1
        segment = parity.offsets[check]:parity.offsets[check + 1]-1
        @test JR.even_polytope_violation(result.state.parity.z[segment]) <= 1e-10
    end
    @test all(isfinite, result.state.C) && all(isfinite, result.state.b)
end
