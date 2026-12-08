using Test, Random, LinearAlgebra
using JadeJcade

const CCCP_REVIEW_ROOT = get(ENV, "JADE_CCCP_REVIEW_ROOT", normpath(joinpath(@__DIR__, "..", "..")))
include(joinpath(CCCP_REVIEW_ROOT, "experiments", "jade_red12", "bethe_cccp_receiver.jl"))
using .BetheCCCPReceiver
const CR = BetheCCCPReceiver
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0

function small_receiver_problem()
    modem = JadeJcade.Jade.Modulation(;
        nc=64, np=16, bw=640/24_000, bpc=2,
        ldpc_n=120, ldpc_k=30, ldpc_npc=3, ldpc_method=:frame_sparse,
        ldpc_scope=:frame, frame_ofdm_symbols=2, frame_crc_bits=16,
        pilot_placement=:before_encoding, pilot_ratio=0.0,
        inner_pilot_ratio=0.4, partial_fft_parts=3, partial_fft_nbands=1,
        residual_cfo_candidates=(0.0,), residual_cfo_keep_count=1,
        sync=false)
    @assert isvalid(modem, TEST_FC, TEST_FS)
    payload = Bool[true, false]
    @assert bitspersymbol(modem) == length(payload)
    code = CORE._code(modem)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    word = CORE._encode(code, CORE._build_message(modem, code, framed))
    waveform = modulate(modem, payload, TEST_FC, TEST_FS)
    layouts = CORE._frame_layouts(modem, TEST_FS)
    observations = CORE._frame_observations(modem, waveform, length(layouts))
    native = CORE._joint_cz_problem(modem, code, layouts, observations)
    rng = MersenneTwister(20151016)
    C0 = zero(native.C0)
    for (t,p) in enumerate(native.locals), k in p.active, d in axes(C0,1)
        p.neighbor_idx[d,k] == 0 && continue
        C0[d,k,t] = d == p.ici_half_width+1 ? 1.0 : 0.08 + 0.03im
    end
    # Synthetic post-FFT observations exercise coupled bit/channel descent,
    # not a BER test. The transmitted word is returned only to the test.
    problem = merge(native, (; C0, y=0.5randn(rng, ComplexF64, size(native.y)),
        variances=fill(2.0, length(native.locals))))
    (; modem, payload, word, waveform, problem)
end

@testset "Full-word pilots, CRC and payload reconstruction" begin
    (;modem,payload,word,problem) = small_receiver_problem()
    conditioned = CR.condition_checks(problem.code.check_vars, problem.nbits,
        problem.fixed, problem.fixed_bits)
    state = (; means=1.0 .- 2.0 .* word[conditioned.free_indices])
    hard = CR.hard_record(problem, conditioned, state, length(payload))
    @test hard.bits == word
    @test hard.syndrome == 0
    @test hard.known_bits_valid
    @test hard.crc_valid
    recovered = zeros(length(payload))
    @test CORE._write_payload_metrics!(recovered, 1, modem, problem.code,
        hard.metrics, length(payload)) == length(payload)+1
    @test (recovered .> 0) == payload
    altered = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    altered[1] = !altered[1]
    wrong_word = CORE._encode(problem.code, CORE._build_message(modem, problem.code, altered))
    wrong = CR.hard_record(problem, conditioned,
        (;means=1.0 .- 2.0 .* wrong_word[conditioned.free_indices]), length(payload))
    @test wrong.syndrome == 0
    @test wrong.known_bits_valid
    @test !wrong.crc_valid
    @test all(hard.bits[problem.fixed] .== problem.fixed_bits[problem.fixed])
end

@testset "Five coupled bit/channel updates" begin
    (;modem,payload,problem) = small_receiver_problem()
    audit = CORE._SolverDecoderAudit(;strategy=:bethe_cccp)
    modem.decoder_audit = audit
    # Compile the actual physical/channel solver before the timed toy check.
    warm = solve_problem(problem, length(payload); max_outer=1)
    @test warm.numerical_valid
    @test warm.trace.accepted_outer == 1
    outcome = solve_problem(problem, length(payload); max_outer=5, deadline=time()+15)
    @test outcome.numerical_valid
    @test outcome.usable_output
    @test outcome.status in (:outer_limit, :certified_exit)
    @test outcome.trace.accepted_outer == 5
    @test length(outcome.trace.records) == 5
    @test all(record -> record.accepted, outcome.trace.records)
    @test outcome.trace.final_objective <= outcome.trace.initial_objective
    previous = outcome.trace.initial_objective
    for record in outcome.trace.records
        tolerance = 1e-8 * (1+abs(previous))
        @test record.objective_before <= previous+tolerance
        @test record.objective_after <= record.objective_before+tolerance
        @test record.bit.residual <= 1e-7
        @test record.bit.objective <= record.bit.prior_objective+tolerance
        @test record.bit.upper_bound <= record.bit.prior_upper_bound+tolerance
        @test record.channel.accepted
        @test record.channel.after <= record.channel.before+tolerance
        previous = record.objective_after
    end
    @test outcome.trace.response_rms_change > 0
    @test outcome.known_bits_valid
    @test all(isfinite, outcome.C)
    @test audit.bp_calls == 0
    @test all(iszero, values(CORE._joint_cz_decoder_message_work(audit)))
    @test outcome.trace.bp_calls == outcome.trace.minsum_calls ==
        outcome.trace.decoder_derivative_calls == 0
    @test outcome.trace.multiplier_initializations == 1
    @test outcome.trace.multiplier_resets == 0
    # No true payload or transmitted word is supplied to solve_problem.
    @test !hasproperty(problem, :payload)
    @test !hasproperty(problem, :word)
    @test !hasproperty(problem, :true_bits)
    @test !hasproperty(problem, :true_channel)
end

@testset "Pure REBECCA objective is explicit and keeps the legacy default" begin
    (;payload,problem) = small_receiver_problem()
    legacy = solve_problem(problem, length(payload); max_outer=1)
    pure = solve_problem(problem, length(payload); max_outer=1,
        centered_dual=true, penalty_beta=0.0,
        attempt_id="RUN-REBECCA-RED-ANCHOR-01")
    @test legacy.trace.penalty_beta == 0.8
    @test legacy.trace.attempt_id == "R3-BETHE-CCCP-RED-001"
    @test !legacy.trace.centered_dual
    @test pure.trace.penalty_beta == 0.0
    @test pure.trace.attempt_id == "RUN-REBECCA-RED-ANCHOR-01"
    @test pure.trace.centered_dual
    @test pure.trace.bp_calls == pure.trace.minsum_calls ==
        pure.trace.decoder_derivative_calls == 0
    @test pure.numerical_valid
    @test pure.trace.accepted_outer == 1
    @test only(pure.trace.records).accepted
    @test only(pure.trace.records).bit.residual <= 1e-7
    @test pure.trace.final_objective <= pure.trace.initial_objective +
        1e-10 * (1 + abs(pure.trace.initial_objective))
    @test_throws ArgumentError solve_problem(problem, length(payload);
        max_outer=1, penalty_beta=-1.0)
    @test_throws ArgumentError solve_problem(problem, length(payload);
        max_outer=1, penalty_beta=NaN)
    @test_throws ArgumentError solve_problem(problem, length(payload);
        max_outer=1, attempt_id="")
end

@testset "exact warm-start REBECCA keeps the pure objective" begin
    (;payload,problem) = small_receiver_problem()
    outcome = solve_problem(problem,length(payload);max_outer=1,
        centered_dual=true,penalty_beta=0.0,
        belief_solver=:analytic_sp_newton,analytic_warm_sweeps=1,
        attempt_id="R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002")
    @test outcome.numerical_valid
    @test outcome.trace.accepted_outer == 1
    @test outcome.trace.penalty_beta == 0.0
    @test outcome.trace.analytic_warm_sweeps == 1
    @test only(outcome.trace.records).bit.warm_coordinate_sweeps == 1
    @test only(outcome.trace.records).bit.residual <= 1e-7
    @test outcome.trace.bp_calls == outcome.trace.minsum_calls == 0
end

@testset "exact Anderson REBECCA keeps the pure objective and audit" begin
    (;payload,problem) = small_receiver_problem()
    outcome = solve_problem(problem,length(payload);max_outer=1,
        centered_dual=true,penalty_beta=0.0,
        belief_solver=:anderson_kkt,belief_inner_limit=80,
        attempt_id="R3-REBECCA-KKT-AA-SPEED-001")
    @test outcome.numerical_valid
    @test outcome.trace.accepted_outer == 1
    @test outcome.trace.penalty_beta == 0.0
    @test outcome.trace.inner_solver == :anderson_kkt
    bit = only(outcome.trace.records).bit
    @test bit.kkt_maps > 0
    @test bit.residual <= 1e-7
    @test bit.product_check_messages > 0
    @test bit.direct_check_fallbacks == 0
    @test outcome.trace.bp_calls == outcome.trace.minsum_calls == 0
end

@testset "exact fast L-BFGS REBECCA keeps the pure objective and audit" begin
    (;payload,problem) = small_receiver_problem()
    outcome = solve_problem(problem,length(payload);max_outer=1,
        centered_dual=true,penalty_beta=0.0,
        belief_solver=:fast_lbfgs,belief_inner_limit=80,
        analytic_warm_sweeps=1,
        attempt_id="R3-REBECCA-FAST-LBFGS-SPEED-001")
    @test outcome.numerical_valid
    @test outcome.trace.accepted_outer == 1
    @test outcome.trace.penalty_beta == 0.0
    @test outcome.trace.inner_solver == :fast_lbfgs
    bit = only(outcome.trace.records).bit
    @test bit.warm_coordinate_sweeps == 1
    @test bit.residual <= 1e-7
    @test bit.lbfgs_stored_pairs > 0
    @test outcome.trace.bp_calls == outcome.trace.minsum_calls == 0
end

@testset "An unchanged uniform state is not a decoded output" begin
    (;modem,payload,problem) = small_receiver_problem()
    audit = CORE._SolverDecoderAudit(;strategy=:bethe_cccp)
    modem.decoder_audit = audit
    # Keep the actual graph, pilots and framing, but remove all signal evidence.
    # Every free-bit mean and parity-conditioned local mean remains zero.
    zero_problem = merge(problem, (;C0=zero(problem.C0), y=zero(problem.y)))
    outcome = solve_problem(zero_problem, length(payload); max_outer=1)
    @test outcome.numerical_valid
    @test outcome.trace.accepted_outer == 1
    @test only(outcome.trace.records).accepted
    @test !only(outcome.trace.records).bit.has_nonuniform_state
    @test all(iszero, outcome.state.means)
    @test !outcome.trace.has_nonuniform_state
    @test outcome.status == :uniform_initialization
    @test !outcome.usable_output
    @test outcome.metrics === nothing
    @test outcome.trace.final_objective == outcome.trace.initial_objective
    @test outcome.C == zero_problem.C0
    @test audit.bp_calls == 0
    @test all(iszero, values(CORE._joint_cz_decoder_message_work(audit)))
end

@testset "Timeout has no usable payload or hidden fallback" begin
    (;modem,payload,problem) = small_receiver_problem()
    audit = CORE._SolverDecoderAudit(;strategy=:bethe_cccp)
    modem.decoder_audit = audit
    outcome = solve_problem(problem, length(payload); max_outer=5, deadline=time()-1)
    @test outcome.status == :time_limit
    @test !outcome.numerical_valid
    @test !outcome.usable_output
    @test outcome.metrics === nothing
    @test outcome.trace.accepted_outer == 0
    @test isempty(outcome.trace.records)
    @test outcome.trace.final_objective == outcome.trace.initial_objective
    @test outcome.C == problem.C0
    @test audit.bp_calls == 0
    @test all(iszero, values(CORE._joint_cz_decoder_message_work(audit)))
end

@testset "Wrapper rejects unsupported inputs without a decoder" begin
    (;modem,payload,waveform) = small_receiver_problem()
    @test_throws ArgumentError decode_cccp(modem, waveform, length(payload),
        TEST_FC, TEST_FS; time_limit=0)
    @test_throws ArgumentError decode_cccp(modem, waveform, length(payload),
        TEST_FC, TEST_FS; time_limit=NaN)
    @test_throws ArgumentError decode_cccp(modem, ComplexF64[NaN], length(payload),
        TEST_FC, TEST_FS)
    @test_throws ArgumentError decode_cccp(modem, waveform[1:10], length(payload),
        TEST_FC, TEST_FS)
    sync_modem = deepcopy(modem)
    sync_modem.sync = true
    @test_throws ArgumentError decode_cccp(sync_modem, waveform, length(payload),
        TEST_FC, TEST_FS)
    adapter_modem = deepcopy(modem)
    adapter_modem.decoder_feedback_adapter = (args...) -> error("decoder must not be called")
    @test_throws ArgumentError decode_cccp(adapter_modem, waveform, length(payload),
        TEST_FC, TEST_FS)
    timed_out = decode_cccp(modem, waveform, length(payload), TEST_FC, TEST_FS;
        time_limit=1e-9)
    @test timed_out.status == :time_limit
    @test !timed_out.usable_output
    @test timed_out.payload === nothing
    @test timed_out.trace.decoder_audit.bp_calls == 0
    @test all(iszero, values(timed_out.trace.decoder_audit.work))
    pure_timeout = decode_rebecca(modem, waveform, length(payload), TEST_FC, TEST_FS;
        time_limit=1e-9)
    @test pure_timeout.status == :time_limit
    @test pure_timeout.trace.attempt_id == "RUN-REBECCA-RED-ANCHOR-01"
    @test pure_timeout.trace.penalty_beta == 0.0
    @test pure_timeout.trace.centered_dual
    @test pure_timeout.trace.decoder_audit.bp_calls == 0
end
