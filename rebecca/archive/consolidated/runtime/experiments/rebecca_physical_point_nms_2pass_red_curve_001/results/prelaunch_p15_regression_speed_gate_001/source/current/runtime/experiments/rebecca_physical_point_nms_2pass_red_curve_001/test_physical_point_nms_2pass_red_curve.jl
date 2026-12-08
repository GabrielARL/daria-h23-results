#!/usr/bin/env julia

using Random
using Test
using TOML
using JadeJcade

include("receiver_extension.jl")

const RX = PhysicalPointNMS2PassRedCurveReceiver
const CORE = RX.Core
const P15 = CORE.P15
const FPC = CORE.PB.Reference.FixedPathChannel
const RC = JadeJcade.ReceiverCore

const REBECCA_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const CONFIG_ROOT = joinpath(REBECCA_ROOT, "runs",
    "r3-rebecca-droot-single-sweep-approx-red-curve-001-a2", "frozen",
    "sonique", "research", "jade", "experiments", "two_lfm", "configs")

const EXPECTED = Dict(
    "n1024-p025" => (configuration=:p025, payload=2_284, pilots=25, fixed=250),
    "n1024-p05" => (configuration=:p05, payload=2_024, pilots=51, fixed=510),
    "n1024-p15" => (configuration=:p15, payload=1_004, pilots=153, fixed=1_530),
)

function configured_receiver(configuration)
    parsed = TOML.parsefile(joinpath(CONFIG_ROOT, "$configuration.toml"))
    modem_config = parsed["modem"]
    option_names = Dict("jade_ici_half_width" => "joint_cz_ici_half_width")
    symbol_options = Set((
        "sync_profile", "compatibility_profile", "ldpc_method",
        "pilot_placement", "ldpc_scope", "partial_fft_combiner",
        "baseline_likelihood", "joint_cz_algorithm", "candidate_selection",
        "decoding_route",
    ))
    tuple_options = Set((
        "residual_cfo_candidates", "relaxed_bit_initialization_temperatures",
    ))
    fields = Set(fieldnames(RC.Modulation))
    options = Dict{Symbol,Any}()
    for (raw_key, raw_value) in modem_config
        key = get(option_names, String(raw_key), String(raw_key))
        symbol = Symbol(key)
        symbol in fields || error("unmapped modem option: $raw_key")
        options[symbol] = if key in symbol_options
            Symbol(raw_value)
        elseif key in tuple_options && raw_value isa AbstractVector
            Tuple(raw_value)
        else
            raw_value
        end
    end
    receiver = JadeJcade.Jade.Modulation(; options...)
    receiver.code = RC._code(receiver)
    campaign = parsed["campaign"]
    receiver, Int(campaign["payload_bits"]),
        Float64(campaign["modem_fc"]), Float64(campaign["modem_fs"])
end

function test_trace(result, expected)
    trace = result.trace
    audit = trace.audit
    @test trace.attempt_id == CORE.ATTEMPT_ID
    @test trace.source_attempt_id == CORE.SOURCE_ATTEMPT_ID
    @test trace.registered_configuration == expected.configuration
    @test trace.registered_payload_bits == expected.payload
    @test trace.registered_pilots_per_symbol == expected.pilots
    @test trace.registered_fixed_coordinate_count == expected.fixed
    @test trace.geometry_generalization == :registered_p025_p05_p15
    @test trace.residual_cfo_subcarriers == 0.0
    @test trace.cfo_candidate_count == 1
    @test trace.campaign_launch_authorized === true
    @test trace.bp_calls == 0
    @test trace.minsum_calls == 0
    @test trace.decoder_derivative_calls == 0
    @test trace.point_channel_updates == 2
    @test trace.gaussian_channel_updates == 2
    @test trace.point_likelihood_passes == 2
    @test trace.message_state_initializations == 1
    @test trace.message_rebases == 1
    @test trace.normalized_minsum_sweeps == 6
    @test trace.coded_cavity_refits == 1
    @test trace.fallback_calls == 0
    @test audit.first_pass_sweeps == 3
    @test audit.second_pass_sweeps == 3
    @test audit.decision_directed_refits == 1
    @test audit.certificate_evaluations == 6
    @test audit.sum_product_sweeps == 0
    @test audit.covariance_aware_llr_evaluations == 0
    @test audit.channel_gradient_steps == 0
    @test audit.cccp_updates == 0
    @test audit.droot_updates == 0
    @test audit.decoder_entrypoint_calls == 0
    @test trace.covariance_used_in_likelihood === false
    @test trace.truth_dependent_selection === false
    @test trace.no_external_decoder === true
    @test trace.no_decoder_derivative === true
    @test trace.no_fallback_output === true
end

function clean_waveform(receiver, payload, fc, fs, seed)
    bits = rand(MersenneTwister(seed), Bool, payload)
    waveform = JadeJcade.modulate(receiver, bits, fc, fs)
    bits, waveform
end

function explicit_partial_fft_atom(nfft, nparts, branch, observed_carrier,
                                   source_carrier, delay_samples, doppler_bins)
    base, extra = divrem(nfft, nparts)
    lo = 1 + (branch - 1) * base + min(branch - 1, extra)
    hi = lo + base - 1 + (branch <= extra ? 1 : 0)
    raw_bin = source_carrier - 1
    signed_bin = raw_bin <= nfft ÷ 2 ? raw_bin : raw_bin - nfft
    offset = source_carrier - observed_carrier + doppler_bins
    delay_phase = exp(-2im * pi * signed_bin * delay_samples / nfft)
    response_sum = sum(
        exp(2im * pi * offset * sample / nfft) for sample in lo-1:hi-1)
    ComplexF64(delay_phase * response_sum / nfft)
end

@testset "registered geometry-generalized point-NMS receiver" begin
    @testset "all 12 delay-Doppler response sums" begin
        for delay in CORE.PB.DEFAULT_DELAYS,
                doppler in CORE.PB.DEFAULT_DOPPLERS
            expected = explicit_partial_fft_atom(
                1024, 4, 2, 513, 512, delay, doppler)
            observed = FPC.partial_fft_atom(
                1024, 4, 2, 513, 512, delay, doppler)
            @test observed ≈ expected atol=1e-15 rtol=1e-14
        end
    end

    @test_throws ArgumentError CORE._registered_spec(1_000)
    RX.clear_physical_point_nms_2pass_red_curve_cache!()

    for (index, configuration) in enumerate((
            "n1024-p025", "n1024-p05", "n1024-p15"))
        expected = EXPECTED[configuration]
        @testset "$configuration geometry, clean decode, reset, and cache" begin
            receiver, payload, fc, fs = configured_receiver(configuration)
            @test payload == expected.payload

            plan = RX.prepare_physical_point_nms_2pass(
                receiver, payload, fc, fs)
            @test plan.payload_length == expected.payload
            @test length(plan.layouts) == P15.OFDM_SYMBOLS
            @test all(layout -> length(layout.pilot_idx) == expected.pilots,
                plan.layouts)
            @test count(plan.physical.fixed) == expected.fixed
            @test plan.code.n == P15.CODED_BITS
            @test length(plan.physical.observations) == P15.ACTIVE_OBSERVATIONS
            @test length(plan.code.check_vars) == P15.PARITY_CHECKS
            @test sum(length, plan.code.check_vars; init=0) == P15.TANNER_EDGES
            @test size(plan.unscaled_atoms) == (12, 3, P15.ACTIVE_OBSERVATIONS)
            @test plan.modem.residual_cfo_candidates == (0.0,)
            @test plan.modem.residual_cfo_keep_count == 1
            @test isempty(CORE.dynamic_scrub_issues(plan))

            bits, waveform = clean_waveform(
                receiver, payload, fc, fs, 91_000 + index)
            before = copy(waveform)
            first = RX.decode_physical_point_nms_2pass(
                plan, waveform; time_limit=120.0)
            @test waveform == before
            @test first.numerical_valid
            @test first.usable_output
            @test length(first.payload) == payload
            @test first.payload == bits
            @test first.syndrome == 0
            @test first.known_bits_valid
            @test first.crc_valid === true
            @test first.certificate_valid
            test_trace(first, expected)
            @test isempty(CORE.dynamic_scrub_issues(plan))

            second = RX.decode_physical_point_nms_2pass(
                plan, waveform; time_limit=120.0)
            @test second.payload == first.payload
            @test second.decoder_bits == first.decoder_bits
            @test second.posterior == first.posterior
            @test second.terminal_channel_mean == first.terminal_channel_mean
            @test second.terminal_channel_llr == first.terminal_channel_llr
            @test second.messages.q.data == first.messages.q.data
            @test second.messages.r.data == first.messages.r.data
            @test second.trace.syndrome_history == first.trace.syndrome_history
            @test second.trace.certificate_history == first.trace.certificate_history
            test_trace(second, expected)
            @test isempty(CORE.dynamic_scrub_issues(plan))

            cached_first = RX.prepare_physical_point_nms_2pass_red_curve(
                receiver, payload, fc, fs)
            cached_second = RX.prepare_physical_point_nms_2pass_red_curve(
                receiver, payload, fc, fs)
            @test cached_first === cached_second
            campaign_result = RX.decode_physical_point_nms_2pass_red_curve(
                receiver, waveform, payload, fc, fs; time_limit=120.0)
            @test campaign_result.payload == bits
            test_trace(campaign_result, expected)
            @test isempty(CORE.dynamic_scrub_issues(cached_first))
        end
    end

    snapshot = RX.physical_point_nms_2pass_red_curve_cache_snapshot()
    @test snapshot.configurations == [:p025, :p05, :p15]
    @test snapshot.preparations == Dict(:p025 => 1, :p05 => 1, :p15 => 1)
    RX.clear_physical_point_nms_2pass_red_curve_cache!()
    @test isempty(
        RX.physical_point_nms_2pass_red_curve_cache_snapshot().configurations)
end
