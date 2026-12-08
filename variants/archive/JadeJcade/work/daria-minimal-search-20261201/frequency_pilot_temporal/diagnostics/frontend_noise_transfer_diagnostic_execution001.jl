#!/usr/bin/env julia

module DARIAFrontendNoiseTransferDiagnostic

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML

const ATTEMPT_ID = "DARIA-FRONTEND-NOISE-TRANSFER-DIAGNOSTIC-001"
const CASE_ID = "p025-snr12-red1-h1-f42"

const CARD = joinpath(@__DIR__, "TRANSFER_DIAGNOSTIC_CARD_execution001.md")
const CARD_SHA256 =
    "071f5c973062a6fdf6ae363c764cc6e52d0070551d7b014e08e38ffba1042105"
const TRANSFER_HELPER = joinpath(
    @__DIR__, "frontend_noise_transfer_execution001.jl")
const TRANSFER_HELPER_SHA256 =
    "d00a9b3d53a8ad063c72b852d4e2eaa51e6c570d728a8f5eabfd9cc01fa62993"

const PREVIOUS_DRIVER = joinpath(
    @__DIR__, "frequency_endpoint_noise_diagnostic_execution001.jl")
const PREVIOUS_DRIVER_SHA256 =
    "207479301f8216d978115cbcb1d693311e04a6b33a1d9304c38b6852ff2c33d4"
const PREVIOUS_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-pilot-temporal-robust-frequency-major-red-h1-001/execution-001/" *
    "diagnostics/frequency-endpoint-noise-execution-001"
const PREVIOUS_PRECOMPARISON = joinpath(PREVIOUS_ROOT, "precomparison.toml")
const PREVIOUS_PRECOMPARISON_SHA256 =
    "e623e1e6784e7113cf8eb8baa08ba0c2490fe8c0137980e613747ac80f437aa5"
const PREVIOUS_COMPLETION = joinpath(PREVIOUS_ROOT, "completion.toml")
const PREVIOUS_COMPLETION_SHA256 =
    "e05b9c8930c6221b3fa42a3998eeff7a7f6ca992a89a56fa3d79c1f8b5f44dbc"
const EXPLORATORY_ROOT = joinpath(
    @__DIR__, "exploratory_lanczos_transfer")
const EXPLORATORY_README = joinpath(EXPLORATORY_ROOT, "README.md")
const EXPLORATORY_README_SHA256 =
    "561b19f52d6458e3ed13bfef20f531aa1e79520fdac8ed832d52cc164ba23a2a"
const EXPLORATORY_SOURCE = joinpath(
    EXPLORATORY_ROOT, "calculate_noise_transfer.py")
const EXPLORATORY_SOURCE_SHA256 =
    "f3d6e3e286bf005197c5541912300d476c555dc1e83f4656a27c10189cde220b"
const EXPLORATORY_OUTPUT = joinpath(EXPLORATORY_ROOT, "output.txt")
const EXPLORATORY_OUTPUT_SHA256 =
    "7e0a18ce519b808d4e03e2f2f5dfa3168306fbf2a2dbbf4ee2c6da47b5f35c82"

const CAMPAIGN =
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/" *
    "rebecca-fast-full-red-h1-curve-001-a3"
const FROZEN_FACADE = joinpath(
    CAMPAIGN, "frozen", "daria", "runtime", "src", "CAJODE.jl")
const FROZEN_FACADE_SHA256 =
    "c96c0baaff636420ca88503af1483165154a5cc5486271e2d78a69d192cb6993"
const FROZEN_FRONTEND = joinpath(
    CAMPAIGN, "frozen", "sonique", "research", "jade", "experiments",
    "two_lfm", "frontend.jl")
const FROZEN_FRONTEND_SHA256 =
    "8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49"
const FROZEN_TRACKING = joinpath(
    CAMPAIGN, "frozen", "sonique", "research", "jade", "experiments",
    "receiver_diagnostics", "tracking.jl")
const FROZEN_TRACKING_SHA256 =
    "40423742c02400d924d77e0a3adde41e3899bfa362ed486a155028b3cb751a01"
const FROZEN_CONFIG = joinpath(
    CAMPAIGN, "frozen", "sonique", "research", "jade", "experiments",
    "two_lfm", "configs", "n1024-p025.toml")
const FROZEN_CONFIG_SHA256 =
    "ba46b7633d32e10bbc2f9100f7c220fc06a65e42b77bbda4970809d8fac00c4f"
const FROZEN_JOINT_CZ = joinpath(
    CAMPAIGN, "frozen", "rebecca", "runtime", "src", "core",
    "joint_cz_projected_gradient.jl")
const FROZEN_JOINT_CZ_SHA256 =
    "8349fec77101292ef19d88f085358672bab8002bf9a3ca2f022a7f79875578ab"

const SCREEN =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-pilot-temporal-robust-frequency-major-red-h1-001/" *
    "execution-001/screen5"
const CASE_ROOT = joinpath(SCREEN, "cases", CASE_ID)
const LFM_TRACE = joinpath(CASE_ROOT, "lfm_trace.bin")
const LFM_TRACE_SHA256 =
    "fde39d6e6628acbba8a7f1a5dd90bf383399fc05fb21796b60af3f1464040200"
const RECEIVER_TRACE = joinpath(CASE_ROOT, "repeat-1", "trace.bin")
const RECEIVER_TRACE_SHA256 =
    "06bfa3f10336322691b583591788dba6a7dde8aa2adbe0052d195f3267630491"

const INACTIVE_BINS = [1, 512, 513, 514]
const N = 1024
const CP = 512
const NSYMBOLS = 5
const FS = 9600.0
const CHIRP_SAMPLES = 480
const GUARD_SAMPLES = 480
const PAYLOAD_START = CHIRP_SAMPLES + GUARD_SAMPLES
const PAYLOAD_SAMPLES = NSYMBOLS * (N + CP)
const PACKET_SAMPLES = 2PAYLOAD_START + PAYLOAD_SAMPLES

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function require_hash(path, expected, label)
    isfile(path) || error("missing $label: $path")
    actual = sha_file(path)
    actual == expected || error(
        "$label SHA-256 mismatch: expected $expected, got $actual")
    actual
end

require_equal(actual, expected, label) = actual == expected ? actual :
    error("$label mismatch: expected $(repr(expected)), got $(repr(actual))")
require_true(value, label) = Bool(value) ? true : error("$label is false")

function parse_args(args)
    length(args) == 2 && args[1] == "--out-root" || error(
        "usage: frontend_noise_transfer_diagnostic.jl --out-root PATH")
    out_root = abspath(args[2])
    ispath(out_root) && error("refusing to reuse output root: $out_root")
    (; out_root)
end

function authenticate_new_sources()
    require_hash(CARD, CARD_SHA256, "registered transfer diagnostic card")
    require_hash(TRANSFER_HELPER, TRANSFER_HELPER_SHA256,
        "registered transfer helper")
    require_hash(PREVIOUS_DRIVER, PREVIOUS_DRIVER_SHA256,
        "preceding diagnostic driver")
    require_hash(PREVIOUS_PRECOMPARISON, PREVIOUS_PRECOMPARISON_SHA256,
        "preceding diagnostic precomparison")
    require_hash(PREVIOUS_COMPLETION, PREVIOUS_COMPLETION_SHA256,
        "preceding diagnostic completion")
    require_hash(EXPLORATORY_README, EXPLORATORY_README_SHA256,
        "post-hoc exploratory disclosure")
    require_hash(EXPLORATORY_SOURCE, EXPLORATORY_SOURCE_SHA256,
        "post-hoc exploratory calculation source")
    require_hash(EXPLORATORY_OUTPUT, EXPLORATORY_OUTPUT_SHA256,
        "post-hoc exploratory calculation output")
    require_hash(FROZEN_FACADE, FROZEN_FACADE_SHA256, "frozen facade")
    require_hash(FROZEN_FRONTEND, FROZEN_FRONTEND_SHA256,
        "frozen TwoLFM frontend")
    require_hash(FROZEN_TRACKING, FROZEN_TRACKING_SHA256,
        "frozen sinc implementation")
    require_hash(FROZEN_CONFIG, FROZEN_CONFIG_SHA256,
        "frozen p025 configuration")
    require_hash(FROZEN_JOINT_CZ, FROZEN_JOINT_CZ_SHA256,
        "frozen joint-CZ CP/FFT/CFO implementation")
    require_hash(LFM_TRACE, LFM_TRACE_SHA256,
        "authenticated LFM acquisition trace")
    require_hash(RECEIVER_TRACE, RECEIVER_TRACE_SHA256,
        "authenticated receiver trace")
    true
end

function authenticate_previous_output(previous)
    precomparison = TOML.parsefile(PREVIOUS_PRECOMPARISON)
    completion = TOML.parsefile(PREVIOUS_COMPLETION)
    dget = getfield(previous, :dget)
    require_equal(String(dget(precomparison, "status")),
        "precomparison_complete", "preceding precomparison status")
    require_equal(String(dget(precomparison, "attempt_id")),
        "DARIA-FREQUENCY-ENDPOINT-NOISE-DIAGNOSTIC-001",
        "preceding precomparison attempt")
    require_true(!Bool(dget(precomparison, "exact_noise_accessed")),
        "preceding precomparison exact-noise firewall")
    require_true(!Bool(dget(precomparison, "truth_accessed")),
        "preceding precomparison truth firewall")
    require_equal(String(dget(completion, "status")), "complete_valid",
        "preceding completion status")
    require_equal(String(dget(completion, "precomparison_sha256")),
        PREVIOUS_PRECOMPARISON_SHA256, "preceding completion link")
    part_b = dget(precomparison, "part_b_inactive_bin_estimator")
    require_equal(Int(dget(part_b, "N")), N, "preceding FFT length")
    require_equal(Int(dget(part_b, "symbol_count")), NSYMBOLS,
        "preceding symbol count")
    require_equal(Int(dget(part_b, "total_bin_count")),
        NSYMBOLS * length(INACTIVE_BINS), "preceding pooled bin count")
    inactive = [Int.(bins) for bins in dget(part_b, "inactive_indices")]
    require_equal(inactive, fill(copy(INACTIVE_BINS), NSYMBOLS),
        "preceding inactive-bin population")
    require_true(!Bool(dget(part_b, "trimming")),
        "preceding no-trimming rule")
    require_true(!Bool(dget(part_b, "edge_removal")),
        "preceding no-edge-removal rule")
    require_true(!Bool(dget(part_b, "fitted_coefficient")),
        "preceding no-fitted-coefficient rule")
    total_energy = Float64(dget(part_b, "total_energy"))
    isfinite(total_energy) && total_energy > 0.0 || error(
        "preceding inactive-bin numerator is invalid")
    (; precomparison, completion, part_b, total_energy,
       per_bin_energies=dget(part_b, "per_bin_energies"))
end

function load_modules(previous)
    authenticate_new_sources()
    if !isdefined(Main, :CAJODE)
        Base.include(Main, FROZEN_FACADE)
    end
    if !isdefined(@__MODULE__, :TwoLFM)
        Base.include(@__MODULE__, FROZEN_FRONTEND)
    end
    if !isdefined(@__MODULE__, :FrontendNoiseTransfer)
        Base.include(@__MODULE__, TRANSFER_HELPER)
    end
    facade = Base.invokelatest(getfield, Main, :CAJODE)
    temporal = Base.invokelatest(getfield, facade, :TemporalObjective)
    frontend = Base.invokelatest(getfield, @__MODULE__, :TwoLFM)
    helper = Base.invokelatest(getfield, @__MODULE__, :FrontendNoiseTransfer)
    core = Base.invokelatest(getfield, temporal, :Core)
    previous_jadejcade = Base.invokelatest(getfield, previous, :JadeJcade)
    core === Base.invokelatest(getfield, previous_jadejcade, :ReceiverCore) ||
        error("frozen receiver-core module identity mismatch")
    require_true(isdefined(temporal, :derive_prior),
        "historical temporal derive_prior availability")
    require_true(isdefined(frontend, :correct),
        "frozen frontend correction availability")
    require_true(isdefined(helper, :TransferGeometry),
        "transfer-helper geometry availability")
    for name in (:Modulation, :_frame_observations, :_joint_cz_full_fft)
        require_true(isdefined(core, name),
            "frozen receiver-core $(String(name)) availability")
    end
    (; facade, temporal, frontend, helper, core)
end

function validated_frontend_metadata(previous, raw, modules)
    dget = getfield(previous, :dget)
    require_equal(String(raw.case_hashes["lfm_trace.bin"]),
        LFM_TRACE_SHA256, "receipt-authenticated LFM trace")
    require_equal(String(raw.repeat_hashes["trace.bin"]),
        RECEIVER_TRACE_SHA256, "receipt-authenticated receiver trace")

    lfm_trace = Base.invokelatest(getfield(previous, :deserialize_file),
        LFM_TRACE)
    require_true(Bool(lfm_trace.acquired), "retained LFM acquisition")
    require_equal(Int(lfm_trace.input_samples), 10024,
        "retained frontend input length")
    require_equal(Int(lfm_trace.payload_samples), PAYLOAD_SAMPLES,
        "retained frontend payload length")
    require_equal(Int(lfm_trace.output_samples), PACKET_SAMPLES,
        "retained frontend output length")
    require_equal(Int(lfm_trace.lfm_samples), 2CHIRP_SAMPLES,
        "retained LFM sample count")
    require_equal(Int(lfm_trace.guard_samples), 2GUARD_SAMPLES,
        "retained LFM guard count")
    require_equal(Int(lfm_trace.nominal_lfm_spacing_samples),
        PACKET_SAMPLES - CHIRP_SAMPLES, "retained LFM spacing")
    require_equal(Float64(lfm_trace.carrier_frequency_hz), 25000.0,
        "retained carrier frequency")
    require_true(!Bool(lfm_trace.cp_used),
        "LFM estimator did not use cyclic prefix")
    require_true(Bool(lfm_trace.data_pilots_used),
        "retained pilot-guard use")

    for field in (:timing_samples, :time_scale, :frequency_offset_hz)
        isfinite(Float64(getproperty(lfm_trace, field))) || error(
            "nonfinite retained frontend parameter $field")
    end
    Float64(lfm_trace.time_scale) > 0.0 || error(
        "retained frontend time scale is nonpositive")

    config = TOML.parsefile(FROZEN_CONFIG)
    campaign = dget(config, "campaign")
    modem = dget(config, "modem")
    lfm = dget(config, "lfm")
    require_equal(Float64(dget(campaign, "modem_fs")), FS,
        "frozen modem sample rate")
    require_equal(Int(dget(modem, "nc")), N, "frozen FFT length")
    require_equal(Int(dget(modem, "np")), CP, "frozen cyclic prefix")
    require_equal(Int(dget(modem, "frame_ofdm_symbols")), NSYMBOLS,
        "frozen frame symbols")
    partial_fft_parts = Int(dget(modem, "partial_fft_parts"))
    require_equal(partial_fft_parts, 4, "frozen partial-FFT branches")
    require_equal(Int(dget(lfm, "chirp_samples")), CHIRP_SAMPLES,
        "frozen LFM chirp length")
    require_equal(Int(dget(lfm, "guard_samples")), GUARD_SAMPLES,
        "frozen LFM guard length")

    acquisition_candidates = raw.trace.acquisition_candidates
    selected = [candidate for candidate in acquisition_candidates
        if Bool(candidate.selected)]
    require_equal(length(selected), 1,
        "retained selected residual-CFO candidate count")
    residual_cfo = Float64(only(selected).cfo_subcarriers)
    isfinite(residual_cfo) && abs(residual_cfo) < N / 2 || error(
        "retained residual CFO is invalid")
    require_equal(Int(raw.trace.selected_candidate), Int(only(selected).index),
        "retained selected residual-CFO index")

    geometry = Base.invokelatest(getfield(modules.frontend, :Geometry);
        fs=FS,
        chirp_samples=CHIRP_SAMPLES,
        guard_samples=GUARD_SAMPLES,
        payload_samples=PAYLOAD_SAMPLES,
        packet_samples=PACKET_SAMPLES,
        bandwidth=Float64(dget(lfm, "bandwidth_fraction")))
    require_equal(Int(geometry.payload_start), PAYLOAD_START,
        "frozen frontend payload offset")
    require_equal(Int(geometry.payload_samples), PAYLOAD_SAMPLES,
        "frozen frontend geometry payload")
    require_equal(Int(geometry.packet_samples), PACKET_SAMPLES,
        "frozen frontend geometry packet")

    (; lfm_trace, config, geometry, residual_cfo, partial_fft_parts,
       input_length=Int(lfm_trace.input_samples),
       timing_samples=Float64(lfm_trace.timing_samples),
       time_scale=Float64(lfm_trace.time_scale),
       frequency_offset_hz=Float64(lfm_trace.frequency_offset_hz),
       selected_candidate_index=Int(only(selected).index),
       acquisition_candidates)
end

function transfer_geometry(modules, metadata)
    constructor = getfield(modules.helper, :TransferGeometry)
    Base.invokelatest(constructor;
        input_length=metadata.input_length,
        output_samples=PACKET_SAMPLES,
        payload_start=PAYLOAD_START,
        payload_samples=PAYLOAD_SAMPLES,
        N=N,
        cp=CP,
        symbols=NSYMBOLS,
        fs=FS,
        timing_samples=metadata.timing_samples,
        time_scale=metadata.time_scale,
        frequency_offset_hz=metadata.frequency_offset_hz,
        residual_cfo=metadata.residual_cfo,
        inactive_bins=copy(INACTIVE_BINS))
end

function frozen_callbacks(modules, metadata)
    tracker = getfield(modules.frontend, :TrackingDiagnostics)
    sinc_sample = getfield(tracker, :_sinc_sample)
    correct = getfield(modules.frontend, :correct)
    frozen_sinc = (values, coordinate) ->
        Base.invokelatest(sinc_sample, values, coordinate)
    parameters = [
        metadata.timing_samples,
        (metadata.time_scale - 1.0) * metadata.geometry.tail_start,
        metadata.frequency_offset_hz,
    ]
    modulation = Base.invokelatest(getfield(modules.core, :Modulation);
        nc=UInt16(N), np=UInt16(CP),
        partial_fft_parts=metadata.partial_fft_parts)
    require_equal(Int(modulation.nc), N,
        "frozen-forward modulation FFT length")
    require_equal(Int(modulation.np), CP,
        "frozen-forward modulation cyclic prefix")
    require_equal(Int(modulation.partial_fft_parts),
        metadata.partial_fft_parts,
        "frozen-forward modulation partial-FFT branches")
    frame_observations = getfield(modules.core, :_frame_observations)
    joint_cz_full_fft = getfield(modules.core, :_joint_cz_full_fft)
    frozen_forward = function(values)
        length(values) == metadata.input_length || error(
            "frozen-forward input length mismatch")
        corrected = Base.invokelatest(correct, values, metadata.geometry,
            parameters)
        length(corrected) == PACKET_SAMPLES || error(
            "frozen frontend output length mismatch")
        observations = Base.invokelatest(frame_observations, modulation,
            corrected, NSYMBOLS)
        length(observations) == NSYMBOLS || error(
            "frozen OFDM observation count mismatch")
        selected = ComplexF64[]
        sizehint!(selected, NSYMBOLS * length(INACTIVE_BINS))
        for symbol in 1:NSYMBOLS
            full_fft = Base.invokelatest(joint_cz_full_fft, modulation,
                observations[symbol], symbol, metadata.residual_cfo)
            append!(selected, full_fft[INACTIVE_BINS])
        end
        selected
    end
    (; frozen_sinc, frozen_forward, parameters,
       modulation_record=(;
           nc=Int(modulation.nc),
           np=Int(modulation.np),
           partial_fft_parts=Int(modulation.partial_fft_parts),
           frame_observations="ReceiverCore._frame_observations",
           full_fft="ReceiverCore._joint_cz_full_fft"))
end

function verify_sources_after(previous, scaffold, raw, cache_bundle,
                              source_sha)
    require_hash(@__FILE__, source_sha, "transfer driver after execution")
    authenticate_new_sources()
    Base.invokelatest(getfield(previous, :verify_sources_after),
        scaffold, raw, cache_bundle, PREVIOUS_DRIVER_SHA256)
    true
end

function run_loaded(parsed, previous, scaffold, raw, cache_bundle,
                    prior_output, modules, source_sha)
    dget = getfield(previous, :dget)
    tomlify = getfield(previous, :tomlify)
    atomic_toml = getfield(previous, :atomic_toml)
    problem = Base.invokelatest(getfield(previous, :problem_from_cache),
        cache_bundle.cache)
    require_equal(size(problem.y, 1), N, "cached problem FFT length")
    require_equal(length(problem.locals), NSYMBOLS,
        "cached problem symbol count")

    metadata = validated_frontend_metadata(previous, raw, modules)
    geometry = transfer_geometry(modules, metadata)
    callbacks = frozen_callbacks(modules, metadata)
    full_ffts = [copy(local_problem.full_fft)
        for local_problem in problem.locals]
    transfer_report = getfield(modules.helper, :transfer_report)
    report = Base.invokelatest(transfer_report, geometry, full_ffts,
        copy(problem.scales);
        frozen_sinc=callbacks.frozen_sinc,
        frozen_forward=callbacks.frozen_forward)
    require_true(Bool(report.passed),
        "registered deterministic-transfer checks")

    estimate = report.estimate
    helper_numerator = Float64(estimate.numerator)
    numerator = prior_output.total_energy
    numerator_tolerance = 64eps(Float64) * max(1.0, abs(numerator))
    abs(helper_numerator - numerator) <= numerator_tolerance || error(
        "transfer helper changed the registered 20-bin numerator")
    row_gains = Float64.(estimate.row_gains)
    require_equal(length(row_gains), NSYMBOLS * length(INACTIVE_BINS),
        "registered transfer row-gain count")
    all(value -> isfinite(value) && value > 0.0, row_gains) || error(
        "registered transfer row gains are invalid")
    G = Float64(estimate.total_gain)
    isfinite(G) && G > 0.0 || error("registered transfer G is invalid")
    abs(G - sum(row_gains)) <= 64eps(Float64) * max(1.0, abs(G)) ||
        error("registered transfer G differs from the row-gain sum")
    noise_input_estimate = numerator / G
    helper_noise_estimate = Float64(estimate.input_noise_estimate)
    abs(helper_noise_estimate - noise_input_estimate) <=
        64eps(Float64) * max(1.0, abs(noise_input_estimate)) || error(
        "helper transfer estimate differs from the pinned-numerator value")
    pilot_noise = N * noise_input_estimate ./ abs2.(problem.scales)
    helper_pilot_noise = Float64.(estimate.pilot_noise)
    length(helper_pilot_noise) == NSYMBOLS || error(
        "helper pilot-noise vector has the wrong length")
    all(index -> abs(helper_pilot_noise[index] - pilot_noise[index]) <=
        64eps(Float64) * max(1.0, abs(pilot_noise[index])),
        eachindex(pilot_noise)) || error(
        "helper pilot-noise vector differs from registered formula")

    derive_prior = getfield(modules.temporal, :derive_prior)
    estimated_prior = Base.invokelatest(derive_prior, problem;
        anchor_weight=4.0, pilot_noise=pilot_noise)
    estimated_prior_record = Base.invokelatest(
        getfield(previous, :temporal_prior_record), estimated_prior,
        pilot_noise, "frontend_transfer_normalized")
    floor_active = Bool[Bool(record.floor_active)
        for record in estimated_prior.records]

    receiver_allowlist = Dict{String,Any}(
        "lfm_trace_fields_accessed" => [
            "acquired", "timing_samples", "time_scale",
            "frequency_offset_hz", "input_samples", "payload_samples",
            "output_samples", "lfm_samples", "guard_samples",
            "nominal_lfm_spacing_samples", "carrier_frequency_hz",
            "cp_used", "data_pilots_used",
        ],
        "receiver_trace_fields_accessed" => [
            "selected_candidate", "acquisition_candidates",
        ],
        "cache_problem_fields_accessed" => [
            "locals.full_fft", "scales", "variances", "C0", "y",
            "fixed", "fixed_bits", "nbits", "code.check_vars",
        ],
        "preceding_precomparison_fields_accessed" => [
            "part_b_inactive_bin_estimator.inactive_indices",
            "part_b_inactive_bin_estimator.total_energy",
            "part_b_inactive_bin_estimator.per_bin_energies",
        ],
        "candidate_input_toml_parsed" => false,
        "cache_input_record_accessed" => false,
        "cache_truth_accessed" => false,
        "candidate_result_truth_fields_accessed" => false,
        "receiver_trace_exact_replay_noise_power_accessed" => false,
    )

    precomparison = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "precomparison_complete",
        "diagnostic_not_receiver_candidate" => true,
        "receiver_input_authorized" => false,
        "truth_accessed" => false,
        "exact_noise_accessed" => false,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "bit_updates_executed" => 0,
        "consensus_updates_executed" => 0,
        "dual_updates_executed" => 0,
        "outer_updates_executed" => 0,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "transfer_helper_sha256" => TRANSFER_HELPER_SHA256,
        "preceding_driver_sha256" => PREVIOUS_DRIVER_SHA256,
        "preceding_precomparison_sha256" =>
            PREVIOUS_PRECOMPARISON_SHA256,
        "preceding_completion_sha256" => PREVIOUS_COMPLETION_SHA256,
        "exploratory_source_sha256" => EXPLORATORY_SOURCE_SHA256,
        "exploratory_output_sha256" => EXPLORATORY_OUTPUT_SHA256,
        "confirmation_not_blind_prediction" => true,
        "posthoc_exploratory_disclosure" => Dict(
            "classification" =>
                "post_hoc_exploratory_not_preregistered_not_blind",
            "performed_before_this_card" => true,
            "same_frame_exact_noise_value_already_known" => true,
            "approximate_pooled_gain_already_seen" => 0.5149095,
            "approximate_inactive_bin_mean_gains_already_seen" =>
                [1.000079, 0.353042, 0.352604, 0.353912],
            "used_to_fit_a_multiplier" => false,
            "used_to_change_bins_or_numerator" => false,
            "used_as_a_numeric_assertion_or_target" => false,
            "readme_path" => realpath(EXPLORATORY_README),
            "readme_sha256" => EXPLORATORY_README_SHA256,
            "source_path" => realpath(EXPLORATORY_SOURCE),
            "source_sha256" => EXPLORATORY_SOURCE_SHA256,
            "output_path" => realpath(EXPLORATORY_OUTPUT),
            "output_sha256" => EXPLORATORY_OUTPUT_SHA256,
        ),
        "lfm_trace_sha256" => LFM_TRACE_SHA256,
        "receiver_trace_sha256" => RECEIVER_TRACE_SHA256,
        "cache_sha256" => cache_bundle.cache_sha256,
        "receiver_observable_field_allowlist" => receiver_allowlist,
        "frontend_parameters" => Dict(
            "input_samples" => metadata.input_length,
            "output_samples" => PACKET_SAMPLES,
            "payload_start" => PAYLOAD_START,
            "payload_samples" => PAYLOAD_SAMPLES,
            "N" => N,
            "cp" => CP,
            "symbols" => NSYMBOLS,
            "fs" => FS,
            "timing_samples" => metadata.timing_samples,
            "time_scale" => metadata.time_scale,
            "time_scale_ppm" => (metadata.time_scale - 1.0) * 1e6,
            "frequency_offset_hz" => metadata.frequency_offset_hz,
            "residual_cfo_subcarriers" => metadata.residual_cfo,
            "selected_candidate_index" =>
                metadata.selected_candidate_index,
            "inactive_bins" => copy(INACTIVE_BINS),
            "frozen_correct_parameters" => callbacks.parameters,
            "frozen_ofdm_path" => tomlify(callbacks.modulation_record),
            "frozen_joint_cz_source_sha256" => FROZEN_JOINT_CZ_SHA256,
        ),
        "registered_transfer" => Dict(
            "definition" => "same_20_bin_energy_over_exact_frontend_fft_row_energy",
            "inactive_bins" => copy(INACTIVE_BINS),
            "row_order" => "symbol_major_inactive_bin_minor",
            "row_gains" => row_gains,
            "G" => G,
            "numerator" => numerator,
            "helper_numerator" => helper_numerator,
            "numerator_difference" => helper_numerator - numerator,
            "noise_input_estimate" => noise_input_estimate,
            "pilot_noise" => pilot_noise,
            "scales" => Float64.(problem.scales),
            "prior" => estimated_prior_record,
            "floor_active" => floor_active,
            "no_clipping" => true,
            "no_fitted_multiplier" => true,
            "no_gain_floor" => true,
            "no_gain_dependent_bin_selection" => true,
        ),
        "implementation_checks" => tomlify(report.checks),
        "helper_report" => tomlify(report),
        "interpretation_limits" => Dict(
            "conditional_on_receiver_selected_frontend_parameters" => true,
            "confirmation_not_blind_prediction" => true,
            "same_frame_exact_noise_value_was_already_known" => true,
            "no_numeric_target_from_exploratory_values" => true,
            "unconditional_unbiasedness_established" => false,
            "signal_leakage_or_ici_bias_excluded" => false,
            "pass_establishes_parity_recovery" => false,
            "successor_receiver_authorized" => false,
        ),
        "finished_utc" => string(now(UTC)),
    )

    precomparison_path = joinpath(parsed.out_root, "precomparison.toml")
    Base.invokelatest(atomic_toml, precomparison_path,
        Base.invokelatest(tomlify, precomparison))
    precomparison_sha = sha_file(precomparison_path)
    precompletion_path = joinpath(
        parsed.out_root, "precomparison_completion.toml")
    precompletion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "precomparison_complete",
        "truth_accessed" => false,
        "exact_noise_accessed" => false,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "bit_updates_executed" => 0,
        "consensus_updates_executed" => 0,
        "dual_updates_executed" => 0,
        "outer_updates_executed" => 0,
        "precomparison_path" => realpath(precomparison_path),
        "precomparison_sha256" => precomparison_sha,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "transfer_helper_sha256" => TRANSFER_HELPER_SHA256,
        "finished_utc" => string(now(UTC)),
    )
    Base.invokelatest(atomic_toml, precompletion_path, precompletion)
    precompletion_sha = sha_file(precompletion_path)
    require_hash(precomparison_path, precomparison_sha,
        "durable transfer precomparison before calibration")
    require_hash(precompletion_path, precompletion_sha,
        "durable transfer precomparison completion before calibration")

    # First access to exact injected-noise or truth-bearing input fields.
    candidate_input = TOML.parsefile(raw.input_path)
    cache_input_record = dget(cache_bundle.cache, "input_record")
    exact_noise_power = Float64(dget(candidate_input, "noise_power"))
    require_equal(Float64(dget(cache_input_record, "noise_power")),
        exact_noise_power, "same-case exact injected noise")
    isfinite(exact_noise_power) && exact_noise_power > 0.0 || error(
        "exact injected noise power is invalid")
    for field in getfield(previous, :IDENTITY_FIELDS)
        require_equal(String(dget(candidate_input, field)),
            String(dget(cache_input_record, field)),
            "post-firewall same-case identity $field")
    end

    R_corrected = noise_input_estimate / exact_noise_power
    exact_pilot_noise = N * exact_noise_power ./ abs2.(problem.scales)
    per_symbol_ratios = pilot_noise ./ exact_pilot_noise
    ratio_tolerance = 128eps(Float64) * max(1.0, abs(R_corrected))
    all(value -> isfinite(value) &&
        abs(value - R_corrected) <= ratio_tolerance,
        per_symbol_ratios) || error(
        "per-symbol pilot-noise ratios differ from corrected R")
    exact_prior = Base.invokelatest(derive_prior, problem;
        anchor_weight=4.0, pilot_noise=exact_pilot_noise)
    exact_prior_record = Base.invokelatest(
        getfield(previous, :temporal_prior_record), exact_prior,
        exact_pilot_noise, "offline_exact_noise_calibration_only")
    gate_passed = 0.5 <= R_corrected <= 2.0 && !all(floor_active)

    verify_sources_after(previous, scaffold, raw, cache_bundle, source_sha)
    require_hash(precomparison_path, precomparison_sha,
        "transfer precomparison after calibration")
    require_hash(precompletion_path, precompletion_sha,
        "transfer precompletion after calibration")

    summary = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "complete_valid",
        "diagnostic_not_receiver_candidate" => true,
        "receiver_input_authorized" => false,
        "truth_accessed" => false,
        "exact_noise_accessed_for_offline_calibration_only" => true,
        "truth_or_exact_noise_accessed_only_after_precomparison_durable" =>
            true,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "bit_updates_executed" => 0,
        "consensus_updates_executed" => 0,
        "dual_updates_executed" => 0,
        "outer_updates_executed" => 0,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "transfer_helper_sha256" => TRANSFER_HELPER_SHA256,
        "precomparison_path" => realpath(precomparison_path),
        "precomparison_sha256" => precomparison_sha,
        "precomparison_completion_path" => realpath(precompletion_path),
        "precomparison_completion_sha256" => precompletion_sha,
        "calibration" => Dict(
            "exact_noise_power" => exact_noise_power,
            "noise_input_estimate" => noise_input_estimate,
            "R_corrected" => R_corrected,
            "R_required_interval" => [0.5, 2.0],
            "R_in_required_interval" => 0.5 <= R_corrected <= 2.0,
            "estimated_pilot_noise" => pilot_noise,
            "exact_pilot_noise" => exact_pilot_noise,
            "per_symbol_estimated_to_exact_ratios" =>
                per_symbol_ratios,
            "all_per_symbol_ratios_equal_R" => true,
            "ratio_identity_tolerance" => ratio_tolerance,
            "estimated_floor_active" => floor_active,
            "not_all_estimated_floors_active" => !all(floor_active),
            "estimated_prior" => estimated_prior_record,
            "exact_noise_prior" => exact_prior_record,
            "gate_definition" =>
                "R_corrected in [0.5,2.0] and not all estimated-prior floors active",
            "gate_passed" => gate_passed,
        ),
        "interpretation" => Dict(
            "conditional_transform_checks_passed" => true,
            "confirmation_not_blind_prediction" => true,
            "same_frame_exact_noise_value_was_already_known" => true,
            "no_numeric_target_from_exploratory_values" => true,
            "unconditional_unbiasedness_established" => false,
            "signal_leakage_or_ici_bias_excluded" => false,
            "pass_establishes_parity_recovery" => false,
            "successor_receiver_authorized" => false,
        ),
        "finished_utc" => string(now(UTC)),
    )
    summary_path = joinpath(parsed.out_root, "summary.toml")
    Base.invokelatest(atomic_toml, summary_path,
        Base.invokelatest(tomlify, summary))
    summary_sha = sha_file(summary_path)

    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "complete_valid",
        "source_path" => realpath(@__FILE__),
        "source_sha256" => source_sha,
        "card_path" => realpath(CARD),
        "card_sha256" => CARD_SHA256,
        "transfer_helper_path" => realpath(TRANSFER_HELPER),
        "transfer_helper_sha256" => TRANSFER_HELPER_SHA256,
        "preceding_driver_sha256" => PREVIOUS_DRIVER_SHA256,
        "preceding_precomparison_sha256" =>
            PREVIOUS_PRECOMPARISON_SHA256,
        "preceding_completion_sha256" => PREVIOUS_COMPLETION_SHA256,
        "exploratory_readme_sha256" => EXPLORATORY_README_SHA256,
        "exploratory_source_sha256" => EXPLORATORY_SOURCE_SHA256,
        "exploratory_output_sha256" => EXPLORATORY_OUTPUT_SHA256,
        "confirmation_not_blind_prediction" => true,
        "frozen_joint_cz_source_sha256" => FROZEN_JOINT_CZ_SHA256,
        "lfm_trace_sha256" => LFM_TRACE_SHA256,
        "receiver_trace_sha256" => RECEIVER_TRACE_SHA256,
        "precomparison_sha256" => precomparison_sha,
        "precomparison_completion_sha256" => precompletion_sha,
        "summary_path" => realpath(summary_path),
        "summary_sha256" => summary_sha,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "bit_updates_executed" => 0,
        "consensus_updates_executed" => 0,
        "dual_updates_executed" => 0,
        "outer_updates_executed" => 0,
        "all_implementation_checks_passed" => true,
        "calibration_gate_passed" => gate_passed,
        "successor_receiver_authorized" => false,
        "finished_utc" => string(now(UTC)),
    )
    completion_path = joinpath(parsed.out_root, "completion.toml")
    Base.invokelatest(atomic_toml, completion_path, completion)
    println("$ATTEMPT_ID complete_valid")
    println("calibration_gate_passed=$gate_passed")
    println("R_corrected=$R_corrected")
    println("precomparison=$precomparison_path sha256=$precomparison_sha")
    println("summary=$summary_path sha256=$summary_sha")
    println("completion=$completion_path sha256=$(sha_file(completion_path))")
    0
end

function main_loaded(parsed, previous, scaffold, raw, cache_bundle,
                     prior_output, source_sha)
    modules = load_modules(previous)
    Base.invokelatest(run_loaded, parsed, previous, scaffold, raw,
        cache_bundle, prior_output, modules, source_sha)
end

function main(args=ARGS)
    parsed = parse_args(args)
    source_sha = sha_file(@__FILE__)
    authenticate_new_sources()
    if !isdefined(@__MODULE__, :DARIAFrequencyEndpointNoiseDiagnostic)
        Base.include(@__MODULE__, PREVIOUS_DRIVER)
    end
    previous = Base.invokelatest(getfield, @__MODULE__,
        :DARIAFrequencyEndpointNoiseDiagnostic)
    Base.invokelatest(getfield(previous, :verify_runtime))
    prior_output = Base.invokelatest(authenticate_previous_output, previous)
    scaffold = Base.invokelatest(getfield(previous, :authenticate_scaffold))
    raw = Base.invokelatest(getfield(previous, :authenticate_raw_candidate))
    cache_bundle = Base.invokelatest(
        getfield(previous, :authenticate_problem_cache), raw)
    Base.invokelatest(main_loaded, parsed, previous, scaffold, raw,
        cache_bundle, prior_output, source_sha)
end

end # module DARIAFrontendNoiseTransferDiagnostic

if abspath(PROGRAM_FILE) == @__FILE__
    exit(DARIAFrontendNoiseTransferDiagnostic.main())
end
