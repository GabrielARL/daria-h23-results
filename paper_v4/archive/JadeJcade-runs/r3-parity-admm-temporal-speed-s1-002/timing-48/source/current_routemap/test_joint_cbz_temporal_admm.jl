using JadeJcade
using LinearAlgebra
using Random
using Statistics
using Test

include(joinpath(@__DIR__, "joint_cbz_temporal_admm.jl"))

const JT = JointCBZTemporalADMM
const JR = JT.JR
const JC = JT.JC
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0
const DELTA = 0.926
const ROBUST = JR.RobustConfig(JC.Config(), DELTA)

# Three OFDM symbols of one frame-wide code, pilots inserted before encoding at
# the same carriers in every symbol, as in the measured p075 frames; the channel
# drifts in phase from symbol to symbol.
function frame_fixture(; symbols=3, seed=20261022, noise=0.03, drift=0.05, tap_drift=0.0)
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
    for s in 1:symbols
        range = 1+(s-1)*block:s*block
        x = transmitted[range]
        delayed = zeros(ComplexF64, length(x))
        delayed[3:end] .= x[1:end-2]
        received[range] = 0.92cis(0.17 + drift * (s - 1)) .* x .+
            (0.07 - 0.025im) * (1 + tap_drift * (s - 1)) .* delayed
    end
    received .+= noise .* randn(Xoshiro(seed + 1), ComplexF64, length(received))
    observations = CORE._frame_observations(modem, received, symbols)
    problem = CORE._joint_cz_problem(modem, code, layouts, observations; cfo=0.0)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    word = BitVector(CORE._encode(code, CORE._build_message(modem, code, framed)))
    CORE._syndrome_weight(code, word) == 0 || error("fixture word is not a codeword")
    (; modem, code, layouts, payload, problem, word, noise_power=noise^2)
end

function initial_point(problem)
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    x = clamp.(tanh.(llr ./ 2), -0.85, 0.85)
    b = (1 .- x) ./ 2
    C = problem.C0 .+ 0.01randn(Xoshiro(20261018), ComplexF64, size(problem.C0))
    C, b
end

numeric_fields(update, names=propertynames(update)) = Dict(
    name => getproperty(update, name) for name in names
    if !(name in (:solver, :coupled, :coupled_entries)) &&
       getproperty(update, name) isa Union{Real,Symbol,Nothing})

temporal_config(fixture; scale=1.0) = begin
    problem = fixture.problem
    derived = JT.derive_prior(problem; anchor_weight=ROBUST.jc.channel_anchor_weight,
        pilot_noise=JT.pilot_noise_variance(problem, fixture.noise_power))
    prior = JT.TemporalPrior(derived.prior.gain, scale .* derived.prior.precision)
    JT.TemporalConfig(ROBUST, prior)
end

@testset "The fixture has several symbols with shared pilot carriers" begin
    fixture = frame_fixture()
    problem = fixture.problem
    @test length(problem.locals) == 3
    @test size(problem.C0, 3) == 3
    @test all(lp.pilot_idx == first(problem.locals).pilot_idx for lp in problem.locals)
    @test length(first(problem.locals).pilot_idx) >= 4
    @test JT.pair_count(problem) == 2
    @test JT.diagonal_slot(first(problem.locals)) == 2
end

@testset "Prior derivation: pilots only, registered rule" begin
    fixture = frame_fixture()
    problem = fixture.problem
    pilot_noise = JT.pilot_noise_variance(problem, fixture.noise_power)
    @test pilot_noise ≈ size(problem.C0, 2) .* fixture.noise_power ./ problem.scales .^ 2
    derived = JT.derive_prior(problem; anchor_weight=4.0, pilot_noise)
    prior = derived.prior
    @test length(prior.gain) == length(prior.precision) == 2
    @test length(derived.records) == 2
    @test all(isfinite, prior.gain) && all(p -> isfinite(p) && p > 0, prior.precision)
    @test JT.active_prior(prior)
    for (s, record) in enumerate(derived.records)
        # Hand recomputation of the registered rule from C0 and the shared pilots.
        shared = sort(collect(intersect(Set(problem.locals[s].pilot_idx),
                                        Set(problem.locals[s + 1].pilot_idx))))
        c = [problem.C0[2, k, s] for k in shared]
        c_next = [problem.C0[2, k, s + 1] for k in shared]
        gain = sum(conj.(c) .* c_next) / sum(abs2, c)
        raw = mean(abs2.(c_next .- gain .* c))
        noise = pilot_noise[s + 1] + abs2(gain) * pilot_noise[s]
        floor = max(problem.variances[s], problem.variances[s + 1]) / 4.0
        innovation = max(raw - noise, floor)
        @test record.gain ≈ gain rtol=1e-12
        @test record.raw ≈ raw rtol=1e-12
        @test record.noise ≈ noise rtol=1e-12
        @test record.pilot_noise_this == pilot_noise[s] && record.pilot_noise_next == pilot_noise[s + 1]
        @test record.floor ≈ floor rtol=1e-12
        @test record.innovation ≈ innovation rtol=1e-12
        @test prior.precision[s] ≈ 1 / innovation rtol=1e-12
        @test record.floor_active == (raw - noise < floor)
        @test record.shared_pilots == length(shared)
        # Never more certain than the anchor in either symbol.
        @test prior.precision[s] <= 4.0 / max(problem.variances[s], problem.variances[s + 1]) * (1 + 1e-12)
        # The simulated drift is a pure phase rotation of about 0.05 rad per symbol.
        @test abs(record.gain_phase - 0.05) < 0.05
        @test 0.8 < record.gain_magnitude < 1.1
    end
    # The prior depends on C0, the pilot carriers and the pilot variances only:
    # perturbing the observations at data carriers (which leave C0 untouched) changes nothing.
    y2 = copy(problem.y)
    for (s, lp) in enumerate(problem.locals), k in lp.data_idx
        y2[k, s] += 0.3 + 0.2im
    end
    altered = merge(problem, (; y=y2))
    @test JT.derive_prior(altered; anchor_weight=4.0, pilot_noise).prior.gain == prior.gain
    @test JT.derive_prior(altered; anchor_weight=4.0, pilot_noise).prior.precision == prior.precision
    # A stronger anchor weight only lowers the floor, never the raw statistics.
    weaker_floor = JT.derive_prior(problem; anchor_weight=8.0, pilot_noise)
    @test all(r.raw == q.raw && r.noise == q.noise for (r, q) in zip(derived.records, weaker_floor.records))
    @test all(r.floor == 2q.floor for (r, q) in zip(derived.records, weaker_floor.records))
    # A common phase rotation is absorbed by the gain: on this fixture the measured
    # innovation is at the noise level and the floor is active on every pair.
    @test all(r.floor_active for r in derived.records)
    @test all(abs(r.corrected) < 3 * r.noise for r in derived.records)
    # A frequency-selective change between symbols is not absorbed: the innovation is
    # measured, the floor is inactive, and a larger change gives a larger innovation.
    selective = frame_fixture(; tap_drift=3.0)
    selective_noise = JT.pilot_noise_variance(selective.problem, selective.noise_power)
    measured = JT.derive_prior(selective.problem; anchor_weight=4.0, pilot_noise=selective_noise)
    @test any(!r.floor_active for r in measured.records)
    @test all(r.innovation == max(r.corrected, r.floor) for r in measured.records)
    @test all(r.precision == 1 / (r.floor_active ? r.floor : r.corrected) for r in measured.records)
    @test all(m.corrected > d.corrected for (m, d) in zip(measured.records, derived.records))
    larger = JT.derive_prior(frame_fixture(; tap_drift=6.0).problem; anchor_weight=4.0,
        pilot_noise=selective_noise)
    @test all(l.corrected > m.corrected for (l, m) in zip(larger.records, measured.records))
    @test all(m.precision < derived.records[i].precision for (i, m) in enumerate(measured.records))
    @test_throws ArgumentError JT.derive_prior(problem; anchor_weight=0.0, pilot_noise)
    @test_throws DimensionMismatch JT.derive_prior(problem; anchor_weight=4.0, pilot_noise=pilot_noise[1:1])
    @test_throws ArgumentError JT.derive_prior(problem; anchor_weight=4.0, pilot_noise=-pilot_noise)
    @test_throws ArgumentError JT.pilot_noise_variance(problem, -1.0)
    @test_throws DimensionMismatch JT.TemporalPrior([1.0 + 0im], [1.0, 2.0])
    @test_throws ArgumentError JT.TemporalPrior([1.0 + 0im], [-1.0])
    @test !JT.active_prior(JT.zero_prior(problem))
end

@testset "The pilot-noise proxy equals the empirical pilot-estimate noise" begin
    # Noisy minus clean pilot responses over many noise draws: variance N * noise_power
    # (unnormalized FFT, unit-modulus pilots), to within sampling error.
    clean = frame_fixture(; noise=0.0)
    problem_clean = clean.problem
    h0_clean = [lp.h0[lp.active_slots[k]] for lp in problem_clean.locals for k in lp.pilot_idx]
    modem, code, layouts = clean.modem, clean.code, clean.layouts
    transmitted = JadeJcade.modulate(modem, clean.payload, TEST_FC, TEST_FS)
    block = CORE._blocklen(modem)
    received_clean = similar(transmitted)
    for s in 1:3
        range = 1+(s-1)*block:s*block
        x = transmitted[range]
        delayed = zeros(ComplexF64, length(x)); delayed[3:end] .= x[1:end-2]
        received_clean[range] = 0.92cis(0.17 + 0.05(s - 1)) .* x .+ (0.07 - 0.025im) .* delayed
    end
    sigma = 0.05
    total = 0.0
    count = 0
    for trial in 1:60
        noisy = received_clean .+ sigma .* randn(Xoshiro(500 + trial), ComplexF64, length(received_clean))
        observations = CORE._frame_observations(modem, noisy, 3)
        problem = CORE._joint_cz_problem(modem, code, layouts, observations; cfo=0.0)
        h0 = [lp.h0[lp.active_slots[k]] for lp in problem.locals for k in lp.pilot_idx]
        total += sum(abs2, h0 .- h0_clean)
        count += length(h0)
    end
    empirical = total / count
    @test abs(empirical / (size(problem_clean.C0, 2) * sigma^2) - 1) < 0.1
    scaled = JT.pilot_noise_variance(problem_clean, sigma^2)
    @test all(scaled .* problem_clean.scales .^ 2 .≈ size(problem_clean.C0, 2) * sigma^2)
end

@testset "Reduction: a zero prior reproduces ROBUST-001 bitwise" begin
    fixture = frame_fixture()
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = JT.TemporalConfig(ROBUST, JT.zero_prior(problem))
    C, b = initial_point(problem)
    state = JC.initialize(problem, C, b; plan)
    mine = JT.objective(problem, state, plan; config)
    theirs = JR.objective(problem, state, plan; config=ROBUST)
    @test mine.loss === theirs.loss
    @test mine.terms.temporal === 0.0
    @test mine.terms.robust_fit === theirs.terms.robust_fit
    w = JR.weights(problem, state, ROBUST).w
    @test JT.surrogate(problem, state, plan, w; config) === JR.surrogate(problem, state, plan, w; config=ROBUST)
    # The profile, from C0 and from a perturbed start.
    for start in (problem.C0, problem.C0 .+ 0.1randn(Xoshiro(1), ComplexF64, size(problem.C0)))
        p = JT.profile(problem, plan, fixture.word, config; start_C=start)
        q = JR.profile(problem, plan, fixture.word, ROBUST; start_C=start)
        @test p.state.C == q.state.C
        @test p.after.loss === q.after.loss
        @test p.iterations == q.iterations
        @test p.history == q.history
        @test p.temporal === 0.0 && !p.coupled
    end
    # The complete joint solve.
    for accept in (word -> false, word -> true), iterations in (1, 4)
        reference = JR.solve(problem, C, b; plan, config=ROBUST, iterations, accept_word=accept)
        candidate = JT.solve(problem, C, b; plan, config, iterations, accept_word=accept)
        @test candidate.word == reference.word
        @test candidate.syndrome == reference.syndrome
        @test candidate.accepted == reference.accepted
        @test candidate.termination_reason == reference.termination_reason
        @test candidate.state.C == reference.state.C
        @test candidate.state.b == reference.state.b
        @test candidate.state.parity.z == reference.state.parity.z
        @test candidate.state.parity.dual == reference.state.parity.dual
        @test length(candidate.trace.updates) == length(reference.trace.updates)
        for (m, t) in zip(candidate.trace.updates, reference.trace.updates)
            @test numeric_fields(m, propertynames(t)) == numeric_fields(t)
        end
        @test candidate.hard_word_history == reference.hard_word_history
    end
end

@testset "The coupled solve at zero precision equals the per-symbol solve numerically" begin
    fixture = frame_fixture()
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = JT.TemporalConfig(ROBUST, JT.zero_prior(problem))
    C, b = initial_point(problem)
    per_symbol = JC.initialize(problem, C, b; plan)
    coupled = JC.initialize(problem, C, b; plan)
    w = JR.weights(problem, per_symbol, ROBUST).w
    reference = JR.channel_update!(problem, per_symbol, w; config=ROBUST)
    update = JT.channel_update!(problem, coupled, w; config, force_coupled=true)
    @test update.coupled && update.coupled_entries == 0
    @test update.solved_variables == reference.solved_variables
    @test update.stationarity_passed
    @test norm(coupled.C - per_symbol.C) <= 1e-12 * max(1.0, norm(per_symbol.C))
    kkt = JT.channel_kkt(problem, coupled, w; config, force_coupled=true)
    @test kkt.maximum_relative_kkt <= 1e-10
end

@testset "The temporal term and the coupling blocks are consistent with the objective" begin
    fixture = frame_fixture(; noise=0.05)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    prior = config.prior
    C, b = initial_point(problem)
    state = JC.initialize(problem, C, b; plan)
    # The term by hand.
    direct = 0.0
    for s in 1:2
        for (i, j) in JT.coupled_indices(problem, s)
            direct += prior.precision[s] * abs2(state.C[j] - prior.gain[s] * state.C[i])
        end
    end
    term = JT.temporal_term(problem, state.C, prior)
    @test term.value ≈ direct rtol=1e-12
    @test sum(term.pairs) ≈ term.value rtol=1e-12
    @test length(JT.coupled_indices(problem, 1)) == count(JR.active_coefficient_mask(problem)[:, :, 1])
    # Objective = robust objective + term.
    full = JT.objective(problem, state, plan; config)
    base = JR.objective(problem, state, plan; config=ROBUST)
    @test full.loss ≈ base.loss + term.value rtol=1e-12
    @test full.terms.temporal ≈ term.value rtol=1e-12
    # Coupled normal equations: residual N c - rhs is the gradient of the surrogate Q_w in conj(C),
    # so d Q / d Re(c_g) = 2 Re(residual_g) and d Q / d Im(c_g) = 2 Im(residual_g).
    w = JR.weights(problem, state, ROBUST).w
    system = JT.coupled_system(problem, state, w; config)
    @test system.coupled_entries == length(JT.coupled_indices(problem, 1)) + length(JT.coupled_indices(problem, 2))
    # Hermitian to rounding (ROBUST-001's own per-symbol matrices carry ~1e-14 asymmetry
    # from the accumulation order; the solver reads the upper triangle).
    @test norm(system.normal - system.normal') <= 1e-12 * norm(system.normal)
    @test maximum(abs(imag(system.normal[i, i])) for i in 1:system.variable_count) <= 1e-12
    current = [state.C[g] for g in system.global_indices]
    residual = Hermitian(system.normal) * current - system.rhs
    rng = Xoshiro(7)
    h = 1e-6
    for local_id in randperm(rng, system.variable_count)[1:12]
        g = system.global_indices[local_id]
        for (direction, part) in ((1.0, real), (1.0im, imag))
            plus = deepcopy(state); plus.C[g] += h * direction
            minus = deepcopy(state); minus.C[g] -= h * direction
            numeric = (JT.surrogate(problem, plus, plan, w; config) -
                       JT.surrogate(problem, minus, plan, w; config)) / 2h
            @test numeric ≈ 2part(residual[local_id]) atol=1e-5 * max(1.0, abs(numeric))
        end
    end
    # The solve zeroes that residual.
    update = JT.channel_update!(problem, state, w; config)
    @test update.coupled && update.stationarity_passed
    @test JT.channel_kkt(problem, state, w; config).maximum_relative_kkt <= 1e-10
end

@testset "Profile under the prior: unique fixed point, stationary, monotone, above the robust profile" begin
    fixture = frame_fixture(; noise=0.05)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    from_C0 = JT.profile(problem, plan, fixture.word, config)
    perturbed = problem.C0 .+ 0.2randn(Xoshiro(2), ComplexF64, size(problem.C0))
    from_perturbed = JT.profile(problem, plan, fixture.word, config; start_C=perturbed)
    for p in (from_C0, from_perturbed)
        @test p.coupled
        @test p.converged && p.stationarity_passed
        @test p.maximum_relative_kkt <= 1e-10
        @test p.nonincrease_passed && p.reevaluation_passed && p.zero_terms_passed
        @test p.temporal > 0
        @test p.after.loss ≈ p.robust_fit + p.anchor + p.smoothness + p.temporal rtol=1e-12
    end
    scale = max(1.0, norm(from_C0.state.C))
    @test norm(from_C0.state.C - from_perturbed.state.C) <= 1e-7 * scale
    @test abs(from_C0.after.loss - from_perturbed.after.loss) <= 1e-9 * max(1.0, abs(from_C0.after.loss))
    # J_T(C*_T) >= J_R(C*_R): the prior's minimizer cannot beat the robust minimizer on J_R.
    robust = JR.profile(problem, plan, fixture.word, ROBUST)
    @test from_C0.after.loss >= robust.after.loss - 1e-9 * max(1.0, abs(robust.after.loss))
    @test from_C0.robust_fit + from_C0.anchor + from_C0.smoothness >= robust.after.loss - 1e-9 * max(1.0, abs(robust.after.loss))
    # A stronger prior shrinks the innovation of the fitted channel.
    strong = JT.profile(problem, plan, fixture.word, temporal_config(fixture; scale=100.0))
    innovation(p, cfg) = JT.temporal_term(problem, p.state.C, JT.TemporalPrior(cfg.prior.gain, ones(2))).value
    @test innovation(strong, config) < innovation(from_C0, config) < innovation(robust, config)
    movement = JT.channel_movement(problem, from_C0.state.C)
    @test length(movement.per_symbol) == 3 && movement.total ≈ norm(movement.per_symbol)
    @test JT.channel_movement(problem, problem.C0).total == 0
end

@testset "Joint updates under the prior certify both blocks and never increase J_T" begin
    fixture = frame_fixture(; noise=0.05)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    C, b = initial_point(problem)
    state = JC.initialize(problem, C, b; plan)
    update = JT.step!(problem, state, plan; config)
    @test update.completed
    @test update.bit_kkt_converged && update.bit_monotonicity_passed
    @test update.stationarity_passed && update.channel_monotonicity_passed
    @test update.coupled
    @test update.after_b <= update.before_b + 1e-10 * max(1.0, abs(update.before_b))
    @test update.after_C <= update.before_C + 1e-10 * max(1.0, abs(update.before_C))
    @test update.after_update_terms.temporal > 0
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    b0 = Float64.(llr .< 0)
    b0[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    result = JT.solve(problem, problem.C0, b0; plan, config, iterations=3, accept_word=w -> false)
    @test result.numerical_status == :passed
    @test result.trace.iterations_run == 3
    @test result.trace.channel_prior == :cross_symbol_innovation_on_C
    @test result.trace.prior_precision == config.prior.precision
    @test all(u -> u.completed && u.bit_kkt_converged && u.channel_monotonicity_passed &&
                   u.stationarity_passed, result.trace.updates)
    parity = plan.parity
    for check in 1:length(parity.offsets)-1
        segment = parity.offsets[check]:parity.offsets[check + 1]-1
        @test JR.even_polytope_violation(result.state.parity.z[segment]) <= 1e-10
    end
end
