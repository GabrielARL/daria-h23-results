# Compare complete fresh decodes with the immediately preceding implementation.
# Each namespace prepares its own typed plan, but both consume identical samples.
module BeforeIrisDecodeSpeed
include(joinpath(@__DIR__, "..", "provenance", "baseline_before_iris_speed",
    "src", "SingleCarrierReceivers.jl"))
end
const IRIS_SPEED_BEFORE = BeforeIrisDecodeSpeed.SingleCarrierReceivers
const IRIS_SPEED_CURRENT = SingleCarrierReceivers

function iris_speed_fixture_pair(;taps=3, snr_db=18.0, full=false)
    current = IRIS_SPEED_CURRENT
    before = IRIS_SPEED_BEFORE
    plan = full ? current.prepare() : current.prepare(current.SCConfig(
        code_n=512, code_k=128, code_degree=4, blocks=2,
        pilot_symbols=max(8, taps+2), taps=taps))
    reference_plan = full ? before.prepare() : before.prepare(before.SCConfig(
        code_n=512, code_k=128, code_degree=4, blocks=2,
        pilot_symbols=max(8, taps+2), taps=taps))
    payload = bitrand(MersenneTwister(full ? 4 : 1210+taps), current.payload_length(plan))
    frame = current.encode(plan, payload)
    reference_frame = before.encode(reference_plan, payload)
    @test isequal(frame.codeword, reference_frame.codeword)
    @test isequal(frame.samples, reference_frame.samples)
    h = repeat(ComplexF64[.92+.12im, .20-.08im, .07+.04im, .02im, .01][1:taps],
        1, plan.config.blocks)
    for block in 1:plan.config.blocks
        h[:,block] .*= cis(.04*(block-1))*(1+.015*(block-1))
    end
    simulation = current.simulate(plan, frame, h; snr_db, seed=full ? 10004 : 12107+taps)
    received_hash = bytes2hex(sha256(reinterpret(UInt8, simulation.samples)))
    observation = current.prepare_observation(plan, simulation.samples)
    reference_observation = before.prepare_observation(reference_plan, simulation.samples)
    @test isequal(observation.problem.y, reference_observation.problem.y)
    @test isequal(observation.problem.C0, reference_observation.problem.C0)
    @test isequal(observation.problem.variances, reference_observation.problem.variances)
    @test bytes2hex(sha256(reinterpret(UInt8, simulation.samples))) == received_hash
    full && @test received_hash == "bd8ac101331502d1490fde178d9406394d00bf01365abf3e87c308311cb6f1de"
    (;plan, payload, simulation, observation, reference_observation, received_hash)
end

function iris_speed_compare_decode(actual, expected)
    # These fields include every selected result, certificate, audit counter,
    # physical and normalized channel hypothesis, and final soft decision.
    @test keys(actual) == keys(expected)
    for field in keys(expected)
        field in (:trace, :state) && continue
        @test isequal(getproperty(actual, field), getproperty(expected, field))
    end
    @test keys(actual.trace) == keys(expected.trace)
    for field in keys(expected.trace)
        field in (:rounds, :messages) && continue
        @test isequal(getproperty(actual.trace, field), getproperty(expected.trace, field))
    end
    @test length(actual.trace.rounds) == length(expected.trace.rounds)
    for (round, reference_round) in zip(actual.trace.rounds, expected.trace.rounds)
        @test keys(round) == keys(reference_round)
        for field in keys(reference_round)
            # This includes every BP-pass vector, fold response, fit trace,
            # objective history, line-search step and round-selection input.
            @test isequal(getproperty(round, field), getproperty(reference_round, field))
        end
    end
    messages = actual.trace.messages
    reference_messages = expected.trace.messages
    @test fieldnames(typeof(messages)) == fieldnames(typeof(reference_messages))
    for field in fieldnames(typeof(reference_messages))
        if field in (:q, :r)
            @test isequal(getproperty(messages, field).data, getproperty(reference_messages, field).data)
            @test isequal(getproperty(messages, field).offsets, getproperty(reference_messages, field).offsets)
        else
            @test isequal(getproperty(messages, field), getproperty(reference_messages, field))
        end
    end
    @test fieldnames(typeof(actual.state)) == fieldnames(typeof(expected.state))
    for field in fieldnames(typeof(expected.state))
        field == :parity && continue
        @test isequal(getproperty(actual.state, field), getproperty(expected.state, field))
    end
    @test fieldnames(typeof(actual.state.parity)) == fieldnames(typeof(expected.state.parity))
    for field in fieldnames(typeof(expected.state.parity))
        @test isequal(getproperty(actual.state.parity, field), getproperty(expected.state.parity, field))
    end
    nothing
end

function iris_speed_compare_initial_soft(fixture)
    actual = IRIS_SPEED_CURRENT._iris_initial_soft(fixture.observation)
    expected = IRIS_SPEED_BEFORE.iris_soft_symbols(fixture.reference_observation,
        zeros(fixture.plan.code.n))
    @test length(actual) == length(expected)
    for (soft, reference_soft) in zip(actual, expected), field in fieldnames(typeof(reference_soft))
        @test isequal(getproperty(soft, field), getproperty(reference_soft, field))
    end
end

function iris_speed_decode_pair(fixture;early_stop,feedback_updates=3)
    before_y = copy(fixture.observation.problem.y)
    before_C0 = copy(fixture.observation.problem.C0)
    expected = IRIS_SPEED_BEFORE.decode_iris_bp(fixture.reference_observation;
        early_stop, feedback_updates)
    actual = IRIS_SPEED_CURRENT.decode_iris_bp(fixture.observation;
        early_stop, feedback_updates)
    iris_speed_compare_decode(actual, expected)
    @test isequal(fixture.observation.problem.y, before_y)
    @test isequal(fixture.observation.problem.C0, before_C0)
    @test isequal(fixture.reference_observation.problem.y, before_y)
    @test isequal(fixture.reference_observation.problem.C0, before_C0)
    @test bytes2hex(sha256(reinterpret(UInt8, fixture.simulation.samples))) == fixture.received_hash
    @test actual.audit.decoder_iterations <= 32
    @test all(round -> 1 <= round.iterations <= 8, actual.trace.rounds)
    @test actual.audit.message_initializations == 1
    @test actual.audit.message_replacements == actual.audit.feedback_updates
    !early_stop && @test actual.audit.feedback_updates == feedback_updates
    actual
end

@testset "IRIS speed: complete small-frame trajectories match immediate baseline" begin
    for taps in (1,2,3,5), snr_db in (-3.0,18.0)
        @testset "taps=$taps SNR=$snr_db dB" begin
            fixture = iris_speed_fixture_pair(;taps,snr_db)
            iris_speed_compare_initial_soft(fixture)
            iris_speed_decode_pair(fixture;early_stop=false)
        end
    end
end

@testset "IRIS speed: full p05 frame, early stop and all three refits" begin
    fixture = iris_speed_fixture_pair(;full=true,snr_db=25.0)
    @test fixture.plan.code.n == 10200
    @test length(fixture.payload) == 2024
    iris_speed_compare_initial_soft(fixture)
    for early_stop in (true,false)
        @testset "early_stop=$early_stop" begin
            decoded = iris_speed_decode_pair(fixture;early_stop)
            @test decoded.accepted
            @test decoded.payload == fixture.payload
        end
    end
    # A zero-refit request also exercises the lazy path when early stopping is
    # disabled; its outputs and all audit counters must match the old decoder.
    decoded = iris_speed_decode_pair(fixture;early_stop=false,feedback_updates=0)
    @test decoded.accepted
    @test decoded.audit.channel_fits == 0
end
