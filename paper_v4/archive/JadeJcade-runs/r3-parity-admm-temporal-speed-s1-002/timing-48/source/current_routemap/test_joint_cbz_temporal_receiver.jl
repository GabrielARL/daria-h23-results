using JadeJcade
using LinearAlgebra
using Random
using SparseArrays
using Statistics
using Test
using SHA

include(joinpath(@__DIR__, "joint_cbz_temporal_admm.jl"))
include(joinpath(@__DIR__, "joint_cbz_temporal_receiver.jl"))
include(joinpath(@__DIR__, "parity_admm_direct_awgn.jl"))
const S2 = include(joinpath(@__DIR__, "parity_admm_decoder_flat.jl"))

const JT = JointCBZTemporalADMM
const RX = JointCBZTemporalReceiver
const JR = JT.JR
const JC = JT.JC
const CORE = JadeJcade.ReceiverCore
const DIRECT = ParityADMMDirectAWGN
const BASE = DIRECT.BASE
const TEST_FC = 24_000.0
const TEST_FS = 640.0
const DELTA = 0.926
const ROBUST = JR.RobustConfig(JC.Config(), DELTA)
const RUNS = "/home/gabiel/Documents/GitHub/JadeJcade-runs"
const S2_FRAMES = joinpath(RUNS, "r3-parity-admm-speed-s2-001", "evaluation-24", "frames.csv")
const S2_FRAMES_SHA256 = "d64aedcd7bd648c55a3e402cf808583ec7d944e6f8fc7ca0d19a3d2f6929b8cd"

sha_file(path) = bytes2hex(open(sha256, path))

@test RX.JT === JT

@testset "The S2 reference files are the retained ones" begin
    @test sha_file(joinpath(@__DIR__, "parity_admm_decoder.jl")) ==
        "fa6c107e0ce3fb5f0c697be73e2283b02f28f875aceaa837ec218b5c0e340609"
    @test sha_file(joinpath(@__DIR__, "parity_admm_decoder_flat.jl")) ==
        "bf8e2c764bfa6b630b73bb34f10989a2c73d323c699e02729b71647a6add530a"
    @test sha_file(joinpath(@__DIR__, "parity_admm_awgn.jl")) ==
        "7d34bad56c326fa52354976c39cf2ca09cf302da32920e704b5e0831f7cd030b"
    @test sha_file(joinpath(@__DIR__, "parity_admm_direct_awgn.jl")) ==
        "e7507bba8773ce14eb9ba36b22059b670570ef6a6e8dfcf5aadd4f22967a5081"
    @test BASE.ADMM_RHO == 3.0 && BASE.PENALIZED_ALPHA == 0.8 && DIRECT.DIRECT_ITERATIONS == 200
end

# Three OFDM symbols of one frame-wide code (as in test_joint_cbz_temporal_admm.jl).
function frame_fixture(; symbols=3, seed=20261022, noise=0.03, drift=0.05, tap_drift=0.0,
                       tap=0.07 - 0.025im)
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
            tap * (1 + tap_drift * (s - 1)) .* delayed
    end
    received .+= noise .* randn(Xoshiro(seed + 1), ComplexF64, length(received))
    observations = CORE._frame_observations(modem, received, symbols)
    problem = CORE._joint_cz_problem(modem, code, layouts, observations; cfo=0.0)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    word = BitVector(CORE._encode(code, CORE._build_message(modem, code, framed)))
    CORE._syndrome_weight(code, word) == 0 || error("fixture word is not a codeword")
    (; modem, code, layouts, payload, problem, word, noise_power=noise^2)
end

temporal_config(fixture) = begin
    problem = fixture.problem
    derived = JT.derive_prior(problem; anchor_weight=ROBUST.jc.channel_anchor_weight,
        pilot_noise=JT.pilot_noise_variance(problem, fixture.noise_power))
    JT.TemporalConfig(ROBUST, derived.prior)
end

function hard_initialization(problem)
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    b = Float64.(llr .< 0)
    b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    b
end

function perturbed_state(problem, plan; seed=20261018)
    x = clamp.(tanh.(CORE._joint_cz_channel_llrs(problem,
        CORE._joint_cz_initial_state(problem, zeros(problem.nbits))) ./ 2), -0.85, 0.85)
    b = (1 .- x) ./ 2
    C = problem.C0 .+ 0.05randn(Xoshiro(seed), ComplexF64, size(problem.C0))
    JC.initialize(problem, C, b; plan)
end

@testset "The majorizer: Gershgorin diagonal, positive semidefinite, zero without coupling" begin
    fixture = frame_fixture(; noise=0.12)
    problem = fixture.problem
    plan = JC.prepare(problem)
    free = .!problem.fixed
    # At the pilot estimate the channel is diagonal: no coupling, h identically zero.
    state = JC.initialize(problem, problem.C0, hard_initialization(problem); plan)
    w = JR.weights(problem, state, ROBUST).w
    ws = JR.bit_workspace(problem, state, w; config=ROBUST)
    m = RX.majorizer(ws.K, ws.variance_concavity, problem.fixed)
    @test all(iszero, m.h[free])
    @test m.zeroed_curvatures == count(free)
    Kpos = Matrix(ws.K) + 0.5 * Diagonal(ws.variance_concavity)
    @test minimum(eigvals(Symmetric(Diagonal(m.D) - Kpos))) >= -1e-12
    # With a perturbed (coupled) channel: positive curvature, D - K_pos positive semidefinite,
    # D equal to the row sums of |K_pos| by hand.
    coupled = perturbed_state(problem, plan)
    w2 = JR.weights(problem, coupled, ROBUST).w
    ws2 = JR.bit_workspace(problem, coupled, w2; config=ROBUST)
    m2 = RX.majorizer(ws2.K, ws2.variance_concavity, problem.fixed)
    Kpos2 = Matrix(ws2.K) + 0.5 * Diagonal(ws2.variance_concavity)
    @test maximum(m2.h[free]) > 0
    @test all(m2.h[free] .>= 0)
    @test minimum(eigvals(Symmetric(Diagonal(m2.D) - Kpos2))) >= -1e-10 * maximum(m2.D)
    # The off-diagonal sums are the Gershgorin excess over the positive diagonal.
    @test all(isapprox(m2.off_diagonal[i], hand_off, rtol=1e-12, atol=1e-14)
              for (i, hand_off) in enumerate(vec(sum(abs, Kpos2 - Diagonal(Kpos2); dims=2))) if free[i])
    hand = vec(sum(abs, Kpos2; dims=2))
    @test all(isapprox(m2.D[i], hand[i]; rtol=1e-12, atol=1e-14) for i in 1:problem.nbits if free[i])
    @test all(isapprox(m2.h[i], 4m2.D[i] - 2ws2.variance_concavity[i]; rtol=1e-12, atol=1e-12)
              for i in 1:problem.nbits if free[i] && m2.h[i] > 0)
    # A variance weight above one makes the per-bit curvature negative and is refused.
    heavy = JR.RobustConfig(JC.Config(expected_variance_weight=1.5), DELTA)
    ws3 = JR.bit_workspace(problem, state, JR.weights(problem, state, heavy).w; config=heavy)
    @test_throws ErrorException RX.majorizer(ws3.K, ws3.variance_concavity, problem.fixed)
    @test_throws DimensionMismatch RX.majorizer(ws.K, ws.variance_concavity[1:3], problem.fixed)
end

@testset "The kernel with zero curvature is S2's bit update, bitwise" begin
    rng = Xoshiro(20261017)
    modem_s, code_s = BASE.code_and_graph(; n=240, k=120)
    plan = JC.prepare(code_s.check_vars, code_s.n)
    n = code_s.n
    # The consensus sums run over the same edges in the same order as S2's flat plan.
    flat = S2.prepare_flat(code_s.check_vars, code_s.n)
    for bit in 1:n
        s2_edges = flat.variable_edge_indices[flat.variable_offsets[bit]:flat.variable_offsets[bit + 1]-1]
        @test plan.variable_edges[bit] == s2_edges
    end
    @test plan.parity.variables == flat.edge_bits
    llr = 6.0 .* randn(rng, n)
    b0 = Float64.(llr .< 0)
    parity = JC.Parity.initialize(plan.parity, 1.0 .- 2.0 .* b0, falses(n), falses(n))
    # A few consensus updates so z and the duals are nonzero.
    for _ in 1:3
        JC.Parity.consensus_update!(plan.parity, parity, 1.0 .- 2.0 .* b0, falses(n), falses(n); rho=3.0)
    end
    b = similar(b0)
    RX.bit_update!(b, b0, llr, zeros(n), plan, parity, falses(n), falses(n); rho=3.0, beta=0.8)
    # S2's loop, verbatim arithmetic (parity_admm_decoder_flat.jl, lines 237-250).
    expected = similar(b0)
    for bit in 1:n
        consensus = 0.0
        for edge in plan.variable_edges[bit]
            consensus += parity.z[edge] - parity.dual[edge]
        end
        degree = length(plan.variable_edges[bit])
        denominator = 3.0 * degree - 2 * 0.8
        expected[bit] = clamp((3.0 * consensus - llr[bit] - 0.8) / denominator, 0.0, 1.0)
    end
    @test b == expected
    # Fixed bits keep their values; a nonconvex subproblem is refused.
    fixed = falses(n); fixed[1:5] .= true
    fixed_bits = falses(n); fixed_bits[2] = true
    RX.bit_update!(b, b0, llr, zeros(n), plan, parity, fixed, fixed_bits; rho=3.0, beta=0.8)
    @test b[1:5] == Float64.(fixed_bits[1:5])
    @test_throws ErrorException RX.bit_update!(b, b0, llr, zeros(n), plan, parity, falses(n), falses(n);
        rho=0.1, beta=0.8)
end

@testset "The known-channel decode reproduces S2 on a small code" begin
    modem_s, code_s = BASE.code_and_graph(; n=240, k=120)
    plan_jc = JC.prepare(code_s.check_vars, code_s.n)
    plan_flat = S2.prepare_flat(code_s.check_vars, code_s.n)
    accept = DIRECT.crc_acceptor(code_s)
    for f in 1:8
        frame = DIRECT.heldout_frame(code_s, 30_000_000 + f, 40_000_000 + f)
        mine = RX.decode_llr(plan_jc, frame.llr; rho=3.0, beta=0.8, iterations=200, accept_word=accept)
        theirs = S2.decode_flat(plan_flat, frame.llr; rho=3.0, alpha=0.8, iterations=200,
            early_stop_on_accepted=true, accept_word=accept, record_history=false)
        @test mine.word == theirs.word
        @test mine.iterations_run == theirs.iterations_run
        @test mine.accepted == theirs.accepted
        @test mine.first_valid_iteration == theirs.first_valid_iteration
        @test maximum(abs.(mine.relaxed .- theirs.relaxed)) <= 1e-9
        @test mine.bp_calls == 0 && mine.minsum_calls == 0
    end
end

@testset "AWGN reduction: the S2 held-out 24 frames, same words at the same update counts" begin
    @test sha_file(S2_FRAMES) == S2_FRAMES_SHA256
    lines = readlines(S2_FRAMES)
    header = split(lines[1], ',')
    column(name) = findfirst(==(name), header)
    rows = [split(line, ',') for line in lines[2:end]]
    s2 = Dict(parse(Int, row[column("frame")]) => row for row in rows
              if row[column("receiver")] == "direct_s2_flat_no_history")
    @test length(s2) == 24
    modem, code = BASE.code_and_graph()
    plan = JC.prepare(code.check_vars, code.n)
    accept = DIRECT.crc_acceptor(code)
    for frame in 1:24
        held = DIRECT.heldout_frame(code, DIRECT.EVALUATION_PAYLOAD_SEED + frame,
            DIRECT.EVALUATION_NOISE_SEED + frame)
        row = s2[frame]
        @test held.word_sha256 == row[column("word_sha256")]
        @test held.llr_sha256 == row[column("llr_sha256")]
        mine = RX.decode_llr(plan, held.llr; rho=BASE.ADMM_RHO, beta=BASE.PENALIZED_ALPHA,
            iterations=DIRECT.DIRECT_ITERATIONS, accept_word=accept)
        @test mine.accepted && mine.word == held.word
        @test mine.iterations_run == parse(Int, row[column("updates")])
        @test mine.first_valid_iteration == parse(Int, row[column("first_valid_iteration")])
        @test BASE.sha256_values(mine.word) == row[column("hard_word_sha256")]
    end
end

@testset "The bit block on the surrogate: non-increase, majorization gap, exact zero-coupling step" begin
    fixture = frame_fixture(; noise=0.12)
    problem = fixture.problem
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    # Coupled channel: the surrogate and J_T never increase, the gap is nonnegative.
    state = perturbed_state(problem, plan)
    w = JR.weights(problem, state, ROBUST).w
    block = RX.majorized_bit_block!(problem, state, plan, w; config)
    @test block.surrogate_after <= block.surrogate_before + 1e-10 * max(1.0, abs(block.surrogate_before))
    @test block.after <= block.before + 1e-10 * max(1.0, abs(block.before))
    @test block.majorization_gap >= -1e-9 * max(1.0, abs(block.after))
    @test block.curvature_max > 0
    @test block.changed_coordinates > 0
    @test all(0 .<= state.b .<= 1) && state.x == 1 .- 2 .* state.b
    @test all(state.b[problem.fixed] .== Float64.(problem.fixed_bits[problem.fixed]))
    # A second application from the same point moves less: the surrogate's fixed point.
    second = RX.majorized_bit_block!(problem, state, plan, JR.weights(problem, state, ROBUST).w; config)
    @test second.after <= block.after + 1e-10 * max(1.0, abs(block.after))
    # Without coupling (channel at C0) the step is the exact minimizer of every bit's
    # subproblem: a cyclic sweep from the result changes nothing.
    flat = JC.initialize(problem, problem.C0, hard_initialization(problem); plan)
    wf = JR.weights(problem, flat, ROBUST).w
    RX.majorized_bit_block!(problem, flat, plan, wf; config)
    sweep = JC.bit_sweep!(problem, flat, plan; config=ROBUST.jc,
        workspace=JR.bit_workspace(problem, flat, wf; config=ROBUST))
    @test sweep.changed_coordinates == 0
end

@testset "Through the joint objective at C0: the signal gradient is the LLR scaled by the weight" begin
    fixture = frame_fixture(; noise=0.12)
    problem = fixture.problem
    plan = JC.prepare(problem)
    free = .!problem.fixed
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    b0 = hard_initialization(problem)
    state = JC.initialize(problem, problem.C0, b0; plan)
    # delta = Inf: every weight is one, the gradient in b is the bit-zero LLR and the block is S2's update.
    quadratic = JR.RobustConfig(JC.Config(), Inf)
    wq = JR.weights(problem, state, quadratic).w
    @test all(==(1.0), wq)
    wsq = JR.bit_workspace(problem, state, wq; config=quadratic)
    gq = -2.0 .* (wsq.q .+ wsq.Kx)
    @test all(isapprox(gq[i], llr[i]; rtol=1e-9, atol=1e-9) for i in 1:problem.nbits if free[i])
    mq = RX.majorizer(wsq.K, wsq.variance_concavity, problem.fixed)
    @test all(iszero, mq.h[free])
    b_quadratic = similar(b0)
    RX.bit_update!(b_quadratic, b0, gq, mq.h, plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=3.0, beta=0.8)
    expected = similar(b0)
    for bit in 1:problem.nbits
        if problem.fixed[bit]
            expected[bit] = Float64(problem.fixed_bits[bit]); continue
        end
        consensus = sum(state.parity.z[e] - state.parity.dual[e] for e in plan.variable_edges[bit])
        expected[bit] = clamp((3.0 * consensus - gq[bit] - 0.8) / (3.0 * length(plan.variable_edges[bit]) - 2 * 0.8), 0.0, 1.0)
    end
    @test b_quadratic == expected
    # delta = 0.926: the gradient in b is the LLR scaled by its observation's pseudo-Huber weight.
    wr = JR.weights(problem, state, ROBUST)
    @test wr.weight_min < 1
    wsr = JR.bit_workspace(problem, state, wr.w; config=ROBUST)
    gr = -2.0 .* (wsr.q .+ wsr.Kx)
    bitmap = Dict{Int,Int}()
    for (s, lp) in enumerate(problem.locals), carrier in lp.active, slot in 1:3
        nb = lp.neighbor_idx[slot, carrier]; nb == 0 && continue
        tone = lp.symbol_slots[nb]; tone == 0 && continue
        nb == carrier || continue
        for component in 1:2
            bit = lp.bit_indices[component, tone]
            bit > 0 && (bitmap[bit] = JC._row_index(size(problem.y, 1), s, carrier))
        end
    end
    @test all(isapprox(gr[i], wr.w[bitmap[i]] * gq[i]; rtol=1e-12, atol=1e-12)
              for i in 1:problem.nbits if free[i])
end

@testset "The receiver: certified updates, the truth on the fixture, the trace" begin
    fixture = frame_fixture(; noise=0.12)
    problem, truth = fixture.problem, fixture.word
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    b0 = hard_initialization(problem)
    result = RX.solve(problem, problem.C0, b0; plan, config, iterations=50,
        accept_word=word -> word == truth)
    @test result.numerical_status == :passed
    @test result.accepted && result.word == truth
    @test result.trace.first_valid_iteration == result.trace.first_accepted_iteration
    @test result.trace.bit_block == :gershgorin_majorized_closed_form_jacobi
    @test result.trace.channel_solver == :sparse_cholesky_weighted_normal_equations_coupled
    @test result.trace.decoder_calls == 0 && result.trace.bp_calls == 0
    @test length(result.hard_word_history) == result.trace.iterations_run
    for u in result.trace.updates
        @test u.completed && u.bit_monotonicity_passed && u.bit_surrogate_monotonicity_passed
        @test u.stationarity_passed && u.channel_monotonicity_passed && u.coupled
        @test u.bit_majorization_gap >= -1e-9 * max(1.0, abs(u.after_b))
        @test u.after_update_terms.temporal >= 0
    end
    parity = plan.parity
    for check in 1:length(parity.offsets)-1
        segment = parity.offsets[check]:parity.offsets[check + 1]-1
        @test JR.even_polytope_violation(result.state.parity.z[segment]) <= 1e-10
    end
    # A longer, noisier run from a perturbed start still certifies every update.
    noisy = frame_fixture(; noise=0.25, seed=20261030)
    plan2 = JC.prepare(noisy.problem)
    config2 = temporal_config(noisy)
    start = perturbed_state(noisy.problem, plan2; seed=5)
    long = RX.solve(noisy.problem, start.C, start.b; plan=plan2, config=config2, iterations=12,
        accept_word=word -> false)
    @test long.numerical_status == :passed && long.trace.iterations_run == 12
    # Descent is certified across the bit and channel blocks at frozen duals; the
    # consensus step is not a descent step and is not asserted.
    @test all(u -> u.after_C <= u.before_b + 1e-10 * max(1.0, abs(u.before_b)), long.trace.updates)
    @test long.trace.nonincrease_relative_tolerance == 1e-10
    @test long.trace.exception === nothing
    @test_throws ArgumentError RX.solve(problem, problem.C0, b0; plan, config, iterations=0)
end

@testset "An exception inside the solve returns the partial trace as a numerical failure" begin
    fixture = frame_fixture(; noise=0.12)
    problem, truth = fixture.problem, fixture.word
    plan = JC.prepare(problem)
    config = temporal_config(fixture)
    b0 = hard_initialization(problem)
    # A nonconvex bit subproblem (beta above rho deg / 2) makes the bit update throw at the first attempt.
    nonconvex = JT.TemporalConfig(JR.RobustConfig(JC.Config(beta=1e3), DELTA), config.prior)
    broken = RX.solve(problem, problem.C0, b0; plan, config=nonconvex, iterations=5,
        accept_word=word -> word == truth)
    @test broken.numerical_status == :failed && broken.numerical_reason == :exception
    @test broken.termination_reason == :numerical_failure && broken.numerical_failure_update == 1
    @test broken.trace.iterations_run == 0 && broken.trace.update_attempts == 1
    attempt = only(broken.trace.updates)
    @test attempt.stopped_after == :exception && !attempt.completed && !attempt.consensus_ran
    @test isnan(attempt.before_b) && attempt.numerical_reason == :exception
    @test occursin("nonconvex bit subproblem", broken.trace.exception)
    @test !broken.accepted && isempty(broken.hard_word_history)
    @test broken.state.parity.total_updates == 0
    # An acceptance predicate that throws ends the solve after the completed update and keeps it.
    thrower = RX.solve(problem, problem.C0, b0; plan, config, iterations=50,
        accept_word=word -> error("predicate failed"))
    @test thrower.numerical_status == :failed && thrower.numerical_reason == :acceptance_exception
    @test thrower.termination_reason == :numerical_failure
    @test thrower.trace.iterations_run >= 1 && all(u -> u.completed, thrower.trace.updates)
    @test thrower.trace.update_attempts == thrower.trace.iterations_run == length(thrower.hard_word_history)
    @test thrower.numerical_failure_update == thrower.trace.first_valid_iteration
    @test thrower.trace.acceptance_checks == 1 && !thrower.accepted
    @test occursin("predicate failed", thrower.trace.exception)
end
