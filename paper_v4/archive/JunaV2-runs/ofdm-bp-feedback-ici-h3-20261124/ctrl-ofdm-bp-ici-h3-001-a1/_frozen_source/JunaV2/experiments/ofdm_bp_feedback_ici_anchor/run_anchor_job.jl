#!/usr/bin/env julia

module OFDMBPFeedbackICIAnchorJob

using Dates, FFTW, LinearAlgebra, Random, Statistics

include(joinpath(@__DIR__, "..", "ofdm_bp_feedback", "run.jl"))

module Red234Acquisition
include(joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red234.jl"))
end

const A = OFDMBPFeedbackExperiment
const R = A.R
const M = A.M
const J = A.J
const Acquisition = Red234Acquisition.TwoLFM

const ATTEMPT_ID = "CTRL-OFDM-BP-ICI-001-A1"
const CONTINUATION_ID = "CTRL-OFDM-BP-ICI-001"
const SOURCE_ATTEMPT_ID = "CTRL-OFDM-BP-CE-002-A1"
const RECEIVERS = ("standard", "standard_bp32", "fixed_ici_bp32", "ofdm_bp_feedback_ici")
const HASH_COLUMNS = A.HASH_COLUMNS
const CONFIGURATION_SHA256 = "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba"
const BASE_SOURCE_COMMIT = A.BASE_SOURCE_COMMIT
const FRAMES = collect(1:47)
const SNRS = [16.0, 30.0]
const CAPTURE = 2
const HYDROPHONE = 1
const PILOT_ID = "p05"
const REFERENCE_SHA256 = Dict(
    "frames.csv" => "cafb1647283e3d8546b07d9c42e9ff96ccb783e2b055334b7343d56c905464b8",
    "paired.csv" => "97c4d7cc0e9c88f62c97e648b60338c03ba99db506f0b739113904799885ed87",
    "manifest.json" => "5280f09acfaeed24f21e5a36999b68c6c40f2decd91d9cca62323da3376dad1d",
    "validation.json" => "e8770a1a8e4a76bb7b94f92e1a4803a296f70ea2993d9940bc0972757a8e3799",
    "anchor_gate.json" => "552495569fd6f32b2e12724bbc6b86a16db5a7d3f3e99cf6568317424acd02c7",
    "completion.json" => "8c324ea319b5c945a2b67392a888a1bdb6ed0eac9516eea2fe9124fcb548ae91",
    "input_gate.json" => "d953df632f820d5c082b7fd250c71784b7ef2fe537113bc346246f4f67bee99f",
    "round0_gate.json" => "089f0164bc08d93bb2c405b4bf8f10d65e952749454c8d986e7217e6cded7b72",
    "aggregate.csv" => "efb51737dbeb4d29dfe53da05eb4c212bd2bff61fe1f5f178b757329a84fe681",
)

parse_bool(text::AbstractString) = text == "true" ? true : text == "false" ? false :
    error("invalid Boolean $text")
parse_optional_bool(text::AbstractString) = isempty(text) ? nothing : parse_bool(text)
parse_optional_int(text::AbstractString) = isempty(text) ? nothing : parse(Int, text)

function parse_arguments(args)
    length(args) == 5 || error(
        "usage: run_anchor_job.jl CONFIG DATA_DIR OUTPUT CE002_REFERENCE_ROOT TEST_LOG")
    (; config_path=abspath(args[1]), data_dir=abspath(args[2]), output=abspath(args[3]),
       reference_root=abspath(args[4]), implementation_test_log=abspath(args[5]))
end

function checked_reference(arguments)
    isdir(arguments.reference_root) || error("missing CE-002 reference root")
    entries = NamedTuple[]
    for name in sort!(collect(keys(REFERENCE_SHA256)))
        path = joinpath(arguments.reference_root, name)
        isfile(path) || error("missing CE-002 reference $name")
        digest = R.sha_file(path)
        digest == REFERENCE_SHA256[name] || error("CE-002 reference $name differs")
        push!(entries, (; path, sha256=digest, archive="reference/ce002/$name"))
    end
    entries
end

function reference_maps(reference_root)
    frames = A.read_csv(joinpath(reference_root, "frames.csv"))
    pairs = A.read_csv(joinpath(reference_root, "paired.csv"))
    controls = Dict{Tuple{Int,Float64,String},Dict{String,String}}()
    for row in frames
        receiver = row["receiver"]
        receiver in ("standard", "standard_bp32") || continue
        parse(Int, row["capture"]) == CAPTURE || continue
        parse(Int, row["hydrophone"]) == HYDROPHONE || continue
        frame, snr = parse(Int, row["frame"]), parse(Float64, row["snr_db"])
        frame in FRAMES && snr in SNRS || continue
        key = (frame, snr, receiver)
        haskey(controls, key) && error("duplicate CE-002 control row $key")
        controls[key] = row
    end
    expected_controls = Set((frame, snr, receiver) for frame in FRAMES for snr in SNRS
                            for receiver in ("standard", "standard_bp32"))
    Set(keys(controls)) == expected_controls || error("CE-002 controls do not cover the anchor")

    pair_map = Dict{Tuple{Int,Float64},Dict{String,String}}()
    for row in pairs
        parse(Int, row["capture"]) == CAPTURE || continue
        parse(Int, row["hydrophone"]) == HYDROPHONE || continue
        frame, snr = parse(Int, row["frame"]), parse(Float64, row["snr_db"])
        frame in FRAMES && snr in SNRS || continue
        key = (frame, snr)
        haskey(pair_map, key) && error("duplicate CE-002 paired row $key")
        pair_map[key] = row
    end
    Set(keys(pair_map)) == Set((frame, snr) for frame in FRAMES for snr in SNRS) ||
        error("CE-002 paired rows do not cover the anchor")

    bp8_errors = sum(parse(Int, row["bit_errors"]) for ((_, _, receiver), row) in controls
                     if receiver == "standard")
    bp32_errors = sum(parse(Int, row["bit_errors"]) for ((_, _, receiver), row) in controls
                      if receiver == "standard_bp32")
    bp8_exact = count(parse_bool(row["frame_success"])
                      for ((_, _, receiver), row) in controls if receiver == "standard")
    bp32_exact = count(parse_bool(row["frame_success"])
                       for ((_, _, receiver), row) in controls if receiver == "standard_bp32")
    (bp8_errors, bp8_exact, bp32_errors, bp32_exact) == (16831, 22, 14307, 27) ||
        error("CE-002 authenticated control totals differ")
    controls, pair_map
end

function control_result(receiver_name, row, pair)
    prefix = receiver_name == "standard" ? "standard" : "standard_bp32"
    errors = parse(Int, row["bit_errors"])
    exact = parse_bool(row["frame_success"])
    syndrome = parse_optional_int(pair[prefix * "_decoder_syndrome"])
    valid = parse_optional_bool(pair[prefix * "_decoder_valid"])
    fixed = parse_optional_bool(pair[prefix * "_fixed_known_coordinate_valid"])
    crc = parse_optional_bool(pair[prefix * "_crc_valid"])
    strict = parse_bool(pair[prefix * "_strict"])
    (; bit_errors=errors, frame_success=exact, decoded_bits=parse(Int, row["decoded_bits"]),
       decode_seconds=parse(Float64, row["decode_seconds"]), cfo=parse(Float64, row["cfo"]),
       decoder_calls=parse(Int, pair[prefix * "_decoder_calls"]),
       decoder_iterations=parse(Int, pair[prefix * "_decoder_iterations"]),
       selected_round=0, selected_reason="authenticated_ce002_import", syndrome, valid, fixed,
       crc, strict, raw_bit_errors=errors, raw_exact=exact, raw_syndrome=syndrome,
       raw_valid=valid, raw_fixed=fixed, raw_crc=crc, raw_strict=strict,
       round0_bit_errors=errors, round0_exact=exact, feedback_updates=0,
       fit_updates=0, metrics=nothing, raw_metrics=nothing, round0_metrics=nothing,
       imported=true, source_trace=row["receiver_trace"],
       source_trace_sha256=row["receiver_trace_sha256"], trace=nothing)
end

function property_or(value, name::Symbol, fallback)
    hasproperty(value, name) ? getproperty(value, name) : fallback
end

function round_record(rounds, round_number)
    selected = [record for record in rounds
                if Int(property_or(record, :round, -1)) == Int(round_number)]
    length(selected) == 1 || error("candidate lacks a unique record for round $round_number")
    only(selected)
end

function decode_candidate(receiver, bits, waveform, settings, parameters, mode::Symbol)
    receiver.sync && error("the paired replay expects corrected samples and sync=false")
    receiver.receiver_trace = NamedTuple[]
    code, layouts = J._code(receiver), J._frame_layouts(receiver, settings.fs)
    observations = J._frame_observations(receiver, waveform, length(layouts))
    started = time_ns()
    candidate = if mode === :fixed
        J._ofdm_bp_feedback_ici_fixed_candidate(receiver, code, layouts, observations;
            payload_nbits=length(bits), parameters)
    elseif mode === :persistent
        J._ofdm_bp_feedback_ici_candidate(receiver, code, layouts, observations;
            payload_nbits=length(bits), parameters)
    else
        error("unsupported candidate mode $mode")
    end
    elapsed = (time_ns() - started) / 1e9
    selected_lpost = candidate.selected_lpost_metric
    raw_lpost = candidate.raw_lpost_metric
    round0_lpost = candidate.round0_lpost_metric
    selected_metrics = A.payload_metrics(receiver, code, selected_lpost, length(bits))
    raw_metrics = A.payload_metrics(receiver, code, raw_lpost, length(bits))
    round0_payload_metrics = round0_lpost === nothing ? nothing :
        A.payload_metrics(receiver, code, round0_lpost, length(bits))
    bit_errors = count((selected_metrics .> 0) .!= bits)
    raw_errors = count((raw_metrics .> 0) .!= bits)
    round0_errors = round0_payload_metrics === nothing ? nothing :
        count((round0_payload_metrics .> 0) .!= bits)
    decoder_calls = Int(candidate.decoder_calls)
    decoder_iterations = A.total_iterations(candidate.decoder_iterations)
    decoder_iterations <= 32 || error("$mode candidate exceeded 32 decoder iterations")
    mode === :fixed && decoder_calls != 1 && error("fixed ICI arm must make one decoder call")
    mode === :persistent && decoder_calls > 4 && error("persistent ICI arm exceeded four calls")

    rounds = candidate.rounds
    selected_round = Int(property_or(candidate, :selected_round,
        property_or(last(rounds), :round, length(rounds) - 1)))
    selected = round_record(rounds, selected_round)
    raw = last(rounds)
    round0 = first(rounds)
    selected_crc = A.metric_crc_valid(receiver, code, selected_lpost, length(bits))
    raw_crc = A.metric_crc_valid(receiver, code, raw_lpost, length(bits))
    isequal(property_or(selected, :crc, nothing), selected_crc) ||
        error("$mode selected CRC diagnostic differs")
    isequal(property_or(raw, :crc, nothing), raw_crc) ||
        error("$mode raw CRC diagnostic differs")
    selected_reason = string(property_or(candidate, :selected_reason,
        mode === :fixed ? :fixed_response : :registered_guard))
    feedback_updates = mode === :fixed ? 0 :
        count(record -> Int(property_or(record, :round, 0)) > 0, rounds)
    fit_traces = hasproperty(candidate, :fit_traces) ? candidate.fit_traces :
        [property_or(record, :fit_traces, Any[]) for record in rounds
         if !isempty(property_or(record, :fit_traces, Any[]))]
    fit_updates = count(record -> !isempty(property_or(record, :fit_traces, Any[])), rounds)
    trace = (; receiver=mode === :fixed ? "fixed_ici_bp32" : "ofdm_bp_feedback_ici",
        attempt_id=ATTEMPT_ID, continuation_id=CONTINUATION_ID,
        output="registered_guarded_output", selected_round, selected_reason,
        decoder_calls, decoder_iterations, decoder_budget=32, feedback_updates,
        fit_updates, selected_crc_valid=selected_crc,
        raw_crc_valid=raw_crc, selected_decoder_syndrome=Int(property_or(selected, :syndrome, -1)),
        selected_decoder_valid=Bool(property_or(selected, :valid, false)),
        selected_fixed_known_coordinate_valid=Bool(property_or(selected, :fixed, false)),
        selected_strict=Bool(property_or(selected, :strict, false)),
        guarded_decoder_syndrome=Int(property_or(selected, :syndrome, -1)),
        guarded_decoder_valid=Bool(property_or(selected, :valid, false)),
        guarded_fixed_known_coordinate_valid=Bool(property_or(selected, :fixed, false)),
        guarded_crc_valid=selected_crc,
        guarded_strict=Bool(property_or(selected, :strict, false)),
        raw_decoder_syndrome=Int(property_or(raw, :syndrome, -1)),
        raw_decoder_valid=Bool(property_or(raw, :valid, false)),
        raw_fixed_known_coordinate_valid=Bool(property_or(raw, :fixed, false)),
        raw_strict=Bool(property_or(raw, :strict, false)),
        likelihood=string(property_or(candidate, :likelihood, :three_diagonal_ici)),
        parameters=A.compact_trace(property_or(candidate, :parameters, parameters)),
        initial_scales=A.compact_trace(property_or(candidate, :initial_scales, Float64[])),
        pilot_mse=A.compact_trace(property_or(candidate, :pilot_mse, Float64[])),
        round0_responses=A.compact_trace(property_or(candidate, :round0_responses, ComplexF64[])),
        raw_responses=A.compact_trace(property_or(candidate, :raw_responses, ComplexF64[])),
        fit_traces=A.compact_trace(fit_traces), rounds=A.compact_trace(rounds))
    (; bit_errors, frame_success=bit_errors == 0, decoded_bits=length(bits),
       decode_seconds=elapsed, cfo=0.0, decoder_calls, decoder_iterations,
       selected_round, selected_reason,
       syndrome=Int(property_or(selected, :syndrome, -1)),
       valid=Bool(property_or(selected, :valid, false)),
       fixed=Bool(property_or(selected, :fixed, false)), crc=selected_crc,
       strict=Bool(property_or(selected, :strict, false)), raw_bit_errors=raw_errors,
       raw_exact=raw_errors == 0, raw_syndrome=Int(property_or(raw, :syndrome, -1)),
       raw_valid=Bool(property_or(raw, :valid, false)),
       raw_fixed=Bool(property_or(raw, :fixed, false)), raw_crc,
       raw_strict=Bool(property_or(raw, :strict, false)),
       round0_bit_errors=round0_errors,
       round0_exact=round0_errors === nothing ? nothing : round0_errors == 0,
       feedback_updates, fit_updates, metrics=selected_metrics,
       raw_metrics, round0_metrics=round0_payload_metrics, imported=false,
       source_trace=nothing, source_trace_sha256=nothing, trace,
       round0_lpost_metric=round0_lpost,
       round0_channel_metrics=copy(candidate.round0_metrics),
       round0_applied_channel_information=copy(property_or(round0, :applied, Float64[])),
       round0_decoder_syndrome=Int(property_or(round0, :syndrome, -1)),
       round0_decoder_valid=Bool(property_or(round0, :valid, false)),
       round0_fixed_known_coordinate_valid=Bool(property_or(round0, :fixed, false)),
       round0_crc_valid=property_or(round0, :crc, nothing),
       round0_strict=Bool(property_or(round0, :strict, false)))
end

function imported_trace(receiver_name, result)
    (; receiver=receiver_name, attempt_id=ATTEMPT_ID, continuation_id=CONTINUATION_ID,
       output="authenticated_ce002_import", source_attempt_id=SOURCE_ATTEMPT_ID,
       source_frames_sha256=REFERENCE_SHA256["frames.csv"],
       source_trace=result.source_trace, source_trace_sha256=result.source_trace_sha256,
       decoder_calls=result.decoder_calls, decoder_iterations=result.decoder_iterations,
       decoder_syndrome=result.syndrome, decoder_valid=result.valid,
       fixed_known_coordinate_valid=result.fixed, crc_valid=result.crc,
       strict=result.strict, guarded_decoder_syndrome=result.syndrome,
       guarded_decoder_valid=result.valid,
       guarded_fixed_known_coordinate_valid=result.fixed,
       guarded_crc_valid=result.crc, guarded_strict=result.strict,
       raw_decoder_syndrome=result.raw_syndrome, raw_decoder_valid=result.raw_valid,
       raw_fixed_known_coordinate_valid=result.raw_fixed,
       raw_crc_valid=result.raw_crc, raw_strict=result.raw_strict)
end

function arm_row(context, receiver_name, result, receiver_trace, receiver_trace_sha256)
    (; capture=CAPTURE, hydrophone=HYDROPHONE, pilot_id=PILOT_ID, snr_db=context.snr,
       frame=context.frame, receiver=receiver_name,
       evidence_source=result.imported ? "authenticated_ce002_import" : "new_anchor_execution",
       payload_bits=length(context.bits), payload_sha256=context.payload_sha256,
       transmitted_sha256=context.transmitted_sha256,
       replayed_sha256=context.replayed_sha256, noise_sha256=context.noise_sha256,
       received_sha256=context.received_sha256, corrected_sha256=context.corrected_sha256,
       acquired=true, acquisition_trace=context.trace_file,
       acquisition_trace_sha256=context.trace_sha256, receiver_trace,
       receiver_trace_sha256, status="decoded", bit_errors=result.bit_errors,
       decoded_bits=result.decoded_bits, frame_success=result.frame_success,
       decode_seconds=result.decode_seconds, cfo=result.cfo,
       decoder_calls=result.decoder_calls, decoder_iterations=result.decoder_iterations,
       selected_round=result.selected_round, selected_reason=result.selected_reason,
       decoder_syndrome=result.syndrome, decoder_valid=result.valid,
       fixed_known_coordinate_valid=result.fixed, crc_valid=result.crc,
       strict=result.strict, guarded_bit_errors=result.bit_errors,
       guarded_exact=result.frame_success, guarded_decoder_syndrome=result.syndrome,
       guarded_decoder_valid=result.valid,
       guarded_fixed_known_coordinate_valid=result.fixed,
       guarded_crc_valid=result.crc, guarded_strict=result.strict,
       raw_bit_errors=result.raw_bit_errors,
       raw_exact=result.raw_exact, raw_decoder_syndrome=result.raw_syndrome,
       raw_decoder_valid=result.raw_valid,
       raw_fixed_known_coordinate_valid=result.raw_fixed, raw_crc_valid=result.raw_crc,
       raw_strict=result.raw_strict, round0_bit_errors=result.round0_bit_errors,
       round0_exact=result.round0_exact, feedback_updates=result.feedback_updates,
       fit_updates=result.fit_updates)
end

function paired_row(context, results)
    (; capture=CAPTURE, hydrophone=HYDROPHONE, pilot_id=PILOT_ID, snr_db=context.snr,
       frame=context.frame, payload_sha256=context.payload_sha256,
       transmitted_sha256=context.transmitted_sha256,
       replayed_sha256=context.replayed_sha256, noise_sha256=context.noise_sha256,
       received_sha256=context.received_sha256, corrected_sha256=context.corrected_sha256,
       all_sample_hashes_match=true,
       standard_bit_errors=results["standard"].bit_errors,
       standard_exact=results["standard"].frame_success,
       standard_bp32_bit_errors=results["standard_bp32"].bit_errors,
       standard_bp32_exact=results["standard_bp32"].frame_success,
       fixed_ici_bp32_bit_errors=results["fixed_ici_bp32"].bit_errors,
       fixed_ici_bp32_exact=results["fixed_ici_bp32"].frame_success,
       fixed_ici_bp32_guarded_bit_errors=results["fixed_ici_bp32"].bit_errors,
       fixed_ici_bp32_guarded_exact=results["fixed_ici_bp32"].frame_success,
       fixed_ici_bp32_raw_bit_errors=results["fixed_ici_bp32"].raw_bit_errors,
       fixed_ici_bp32_raw_exact=results["fixed_ici_bp32"].raw_exact,
       ofdm_bp_feedback_ici_bit_errors=results["ofdm_bp_feedback_ici"].bit_errors,
       ofdm_bp_feedback_ici_exact=results["ofdm_bp_feedback_ici"].frame_success,
       feedback_guarded_bit_errors=results["ofdm_bp_feedback_ici"].bit_errors,
       feedback_guarded_exact=results["ofdm_bp_feedback_ici"].frame_success,
       feedback_raw_bit_errors=results["ofdm_bp_feedback_ici"].raw_bit_errors,
       feedback_raw_exact=results["ofdm_bp_feedback_ici"].raw_exact,
       feedback_round0_bit_errors=results["ofdm_bp_feedback_ici"].round0_bit_errors,
       feedback_round0_exact=results["ofdm_bp_feedback_ici"].round0_exact,
       fixed_decoder_iterations=results["fixed_ici_bp32"].decoder_iterations,
       feedback_decoder_iterations=results["ofdm_bp_feedback_ici"].decoder_iterations,
       feedback_selected_round=results["ofdm_bp_feedback_ici"].selected_round,
       feedback_selected_reason=results["ofdm_bp_feedback_ici"].selected_reason)
end

function aggregate_records(records)
    rows = NamedTuple[]
    for snr in SNRS, receiver in RECEIVERS
        group = [row for row in records if row.snr_db == snr && row.receiver == receiver]
        total_bits = sum(row.payload_bits for row in group)
        bit_errors = sum(row.bit_errors for row in group)
        exact_frames = count(row.frame_success for row in group)
        times = Float64[row.decode_seconds for row in group]
        push!(rows, (; capture=CAPTURE, hydrophone=HYDROPHONE, pilot_id=PILOT_ID,
            snr_db=snr, receiver, frames=length(group), total_bits, bit_errors,
            ber=bit_errors / total_bits, exact_frames, psr=exact_frames / length(group),
            decode_seconds_mean=mean(times), decode_seconds_median=median(times),
            decode_seconds_max=maximum(times)))
    end
    rows
end

function source_entries(repository)
    paths = (
        (joinpath(@__DIR__, "run_anchor_job.jl"),
            "source/ofdm_bp_feedback_ici_anchor/run_anchor_job.jl"),
        (joinpath(@__DIR__, "run_anchor.sh"),
            "source/ofdm_bp_feedback_ici_anchor/run_anchor.sh"),
        (joinpath(@__DIR__, "validate_job.py"),
            "source/ofdm_bp_feedback_ici_anchor/validate_job.py"),
        (joinpath(@__DIR__, "validate_anchor.py"),
            "source/ofdm_bp_feedback_ici_anchor/validate_anchor.py"),
        (joinpath(@__DIR__, "Project.toml"),
            "source/ofdm_bp_feedback_ici_anchor/Project.toml"),
        (joinpath(@__DIR__, "experiment_card.md"),
            "source/ofdm_bp_feedback_ici_anchor/experiment_card.md"),
        (joinpath(repository, "JunaTest", "test", "ofdm_bp_feedback_ici.jl"),
            "source/JunaTest/test/ofdm_bp_feedback_ici.jl"),
        (joinpath(repository, "JunaTest", "test", "suites.toml"),
            "source/JunaTest/test/suites.toml"),
        (joinpath(@__DIR__, "..", "ofdm_bp_feedback", "run.jl"),
            "source/ofdm_bp_feedback/run.jl"),
        (joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red234.jl"),
            "source/ofdm_bp_feedback_conformance/frontend_red234.jl"),
        (joinpath(@__DIR__, "..", "receiver_diagnostics", "tracking.jl"),
            "source/receiver_diagnostics/tracking.jl"),
    )
    [(; path=abspath(path), sha256=R.sha_file(path), archive) for (path, archive) in paths]
end

function run_experiment(arguments)
    VERSION == v"1.12.6" || error("the frozen anchor requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("the frozen anchor requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    repository = realpath(joinpath(@__DIR__, "..", ".."))
    settings = R.read_configuration(arguments.config_path)
    settings.configuration_sha256 == CONFIGURATION_SHA256 || error("configuration differs")
    settings.frames == 47 || error("configuration must retain 47 frames")
    settings.fs == 9600.0 && settings.fc == 25000.0 || error("waveform geometry differs")
    Int(settings.modem["nc"]) == 1024 || error("the anchor requires N=1024")
    Int(settings.modem["ldpc_k"]) == 2550 && Int(settings.modem["ldpc_n"]) == 10200 ||
        error("the anchor requires the frozen rate-1/4 code")
    Int(settings.modem["bp_iterations"]) == 8 || error("round 0 must use eight iterations")
    source = R.source_evidence()
    source.commit == BASE_SOURCE_COMMIT || error("base source commit differs")
    own = source_entries(repository)
    references = checked_reference(arguments)
    isfile(arguments.implementation_test_log) || error("missing implementation-test log")
    implementation_test = (; path=arguments.implementation_test_log,
        sha256=R.sha_file(arguments.implementation_test_log),
        archive="implementation/targeted_test.log")
    controls, reference_pairs = reference_maps(arguments.reference_root)
    inputs = R.check_inputs(arguments.data_dir)
    selected_input = inputs[CAPTURE]
    selected_input.capture == CAPTURE || error("Red-2 input differs")

    receivers = A.make_receivers(settings)
    fixed_receiver = R.JunaCore.JunaStandard.Modulation(;
        R.constructor_options(settings.modem)...)
    isvalid(fixed_receiver, settings.fc, settings.fs) || error("invalid fixed ICI geometry")
    fixed_receiver.bp_iterations == 8 || error("fixed ICI setup must enter with BP8")
    parameters = J._ofdm_bp_feedback_ici_parameters()
    warm_bits = rand(MersenneTwister(settings.seed), Bool, settings.nbits)
    warm_tx = M.modulate(receivers.standard, warm_bits, settings.fc, settings.fs)
    receivers.standard_bp32.code = receivers.standard.code
    receivers.feedback.code = receivers.standard.code
    fixed_receiver.code = receivers.standard.code
    M.modulate(receivers.standard_bp32, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("fixed ICI arm changes the waveform")
    M.modulate(receivers.feedback, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("persistent ICI arm changes the waveform")
    M.modulate(fixed_receiver, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("fixed ICI arm changes the waveform")
    lfm = settings.config["lfm"]
    geometry = Acquisition.Geometry(; fs=settings.fs,
        chirp_samples=Int(lfm["chirp_samples"]), guard_samples=Int(lfm["guard_samples"]),
        bandwidth=Float64(lfm["bandwidth_fraction"]))
    warm_packet = Acquisition.wrap(warm_tx, geometry)
    warm_acquired = Acquisition.acquire(
        [zeros(ComplexF64, 40); warm_packet; zeros(ComplexF64, 256)], geometry;
        fc=settings.fc)
    warm_acquired.diagnostics.acquired || error("clean acquisition failed")
    warm_standard = A.decode_standard(
        receivers.standard, warm_bits, warm_acquired.waveform, settings)
    warm_standard.outcome.frame_success || error("clean Standard BP8 warmup failed")
    warm_fixed = decode_candidate(fixed_receiver, warm_bits,
        warm_acquired.waveform, settings, parameters, :fixed)
    warm_fixed.frame_success || error("clean fixed ICI warmup failed")
    warm_feedback = decode_candidate(receivers.feedback, warm_bits,
        warm_acquired.waveform, settings, parameters, :persistent)
    warm_feedback.frame_success || error("clean persistent ICI warmup failed")
    A.check_round0_equivalence(warm_standard, warm_feedback, "in clean warmup")

    capture_data = R.capture_data(selected_input.path)
    capture = R.capture_from_dict(capture_data; receiver=HYDROPHONE, name="red_2")
    channel_samples = length(R.channel_input(warm_packet, capture.fs, settings.fs))
    schedule = R.snapshots(capture, channel_samples, settings.frames)
    length(schedule.starts) == 47 && allunique(schedule.starts) ||
        error("snapshot schedule differs")

    environment = R.environment_evidence()
    output = R.make_output(arguments.output)
    R.archive_files(output, source.files)
    R.archive_files(output, environment.files)
    R.archive_files(output, own)
    R.archive_files(output, references)
    R.archive_files(output, [implementation_test])
    cp(arguments.config_path, joinpath(output, "config.toml"))
    expected_contexts = length(FRAMES) * length(SNRS)
    expected_rows = expected_contexts * length(RECEIVERS)
    manifest = (; schema_version=1, study="ofdm_bp_feedback_ici_anchor",
        attempt_id=ATTEMPT_ID, continuation_id=CONTINUATION_ID,
        execution_revision="archive-dedup-001",
        predecessor_partial_root=joinpath(dirname(arguments.output),
            "ctrl-ofdm-bp-ici-001-a1-red2-h1-p05-s16-s30"),
        source_attempt_id=SOURCE_ATTEMPT_ID, created_utc=string(now(UTC)),
        machine=gethostname(), evidence_class="exposed_anchor_development_evidence",
        parameter_tuning=false, residual_carrier_offset_search=false,
        payload_error_selection=false, source, experiment_source=own, environment,
        inputs, selected_input, reference_evidence=references,
        implementation_gate=(; status="pass",
            suite="ofdm-bp-feedback-ici", evidence=implementation_test,
            command="julia --startup-file=no --threads=1 --project=frozen-environment JunaTest/test/runtests.jl ofdm-bp-feedback-ici"),
        configuration_evidence=(; path=arguments.config_path,
            sha256=settings.configuration_sha256, archive="config.toml"),
        matrix=(; capture=CAPTURE, hydrophone=HYDROPHONE, pilot_id=PILOT_ID,
            frame_indices=FRAMES, snr_db=SNRS, receivers=collect(RECEIVERS),
            contexts=expected_contexts, frame_rows=expected_rows),
        arms=(; standard=(; source="authenticated CE-002 import", bp_iterations=8),
            standard_bp32=(; source="authenticated CE-002 import", bp_iterations=32),
            fixed_ici_bp32=(; source="new execution", decoder_calls=1,
                bp_iterations_total_max=32, release_diagnostic_only=true),
            ofdm_bp_feedback_ici=(; source="new execution", decoder_calls_max=4,
                bp_iterations_per_call=8, bp_iterations_total_max=32,
                reported_output="registered non-payload guard", parameters)),
        pairing=(; hash_columns=collect(HASH_COLUMNS),
            controls_imported_after_hash_and_provenance_check=true,
            corrected_samples_reacquired_and_compared=true),
        acquisition=(; implementation="shared_arrival_red234",
            uses_payload_decisions=false, uses_decoder_feedback=false,
            data_pilots_used=false), command=copy(ARGS))
    R.write_json(joinpath(output, "manifest.json"), manifest)

    records = NamedTuple[]
    pairs = NamedTuple[]
    round0_checked = 0
    reference_hashes_checked = 0
    open(joinpath(output, "frames.csv"), "w") do frame_io
        open(joinpath(output, "paired.csv"), "w") do pair_io
            for frame in FRAMES
                payload_seed = settings.seed + 100_000 * CAPTURE + frame
                noise_seed = settings.seed + 10_000_000 + 100_000 * CAPTURE +
                    1000 * HYDROPHONE + frame
                bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
                payload = M.modulate(receivers.standard, bits, settings.fc, settings.fs)
                M.modulate(receivers.standard_bp32, bits, settings.fc, settings.fs) == payload ||
                    error("imported BP32 geometry changes frame $frame waveform")
                M.modulate(receivers.feedback, bits, settings.fc, settings.fs) == payload ||
                    error("persistent arm changes frame $frame waveform")
                M.modulate(fixed_receiver, bits, settings.fc, settings.fs) == payload ||
                    error("fixed arm changes frame $frame waveform")
                tx = Acquisition.wrap(payload, geometry)
                input = R.channel_input(tx, capture.fs, settings.fs)
                guarded = R.apply_capture(capture, input; snapshot=schedule.starts[frame])
                clean = R.modem_output(guarded, capture.fs, settings.fs)
                power = mean(abs2, clean)
                power > 0 && isfinite(power) || error("invalid replay energy")
                unit = randn(MersenneTwister(noise_seed), ComplexF64, length(clean))
                for snr in SNRS
                    noise = sqrt(power / 10^(snr / 10)) * unit
                    received = clean + noise
                    acquired = Acquisition.acquire(received, geometry; fc=settings.fc)
                    acquired.diagnostics.acquired || error("acquisition failed at frame $frame, $snr dB")
                    trace_file = "traces/f$(frame)_s$(Int(snr))_lfm.json"
                    R.write_json(joinpath(output, trace_file), acquired.diagnostics)
                    context = (; frame, snr, bits,
                        payload_sha256=R.sha_payload(bits), transmitted_sha256=R.sha_signal(tx),
                        replayed_sha256=R.sha_signal(clean), noise_sha256=R.sha_signal(noise),
                        received_sha256=R.sha_signal(received),
                        corrected_sha256=R.sha_signal(acquired.waveform), trace_file,
                        trace_sha256=R.sha_file(joinpath(output, trace_file)))
                    reference_pair = reference_pairs[(frame, snr)]
                    for column in HASH_COLUMNS
                        actual = string(getproperty(context, Symbol(column)))
                        expected = reference_pair[column]
                        actual == expected || error("$column differs from CE-002 at frame $frame, $snr dB")
                        reference_hashes_checked += 1
                    end
                    standard = A.decode_standard(
                        receivers.standard, bits, acquired.waveform, settings)
                    imported_standard = control_result(
                        "standard", controls[(frame, snr, "standard")], reference_pair)
                    standard.outcome.bit_errors == imported_standard.bit_errors &&
                        standard.outcome.frame_success == imported_standard.frame_success ||
                        error("recomputed Standard BP8 differs from CE-002 at frame $frame, $snr dB")
                    fixed = decode_candidate(fixed_receiver, bits,
                        acquired.waveform, settings, parameters, :fixed)
                    feedback = decode_candidate(receivers.feedback, bits,
                        acquired.waveform, settings, parameters, :persistent)
                    A.check_round0_equivalence(
                        standard, feedback, "at frame $frame, $snr dB")
                    round0_checked += 1
                    results = Dict{String,Any}(
                        "standard" => imported_standard,
                        "standard_bp32" => control_result("standard_bp32",
                            controls[(frame, snr, "standard_bp32")], reference_pair),
                        "fixed_ici_bp32" => fixed,
                        "ofdm_bp_feedback_ici" => feedback,
                    )
                    for receiver_name in RECEIVERS
                        result = results[receiver_name]
                        receiver_trace = "traces/f$(frame)_s$(Int(snr))_$(receiver_name).json"
                        trace = result.imported ? imported_trace(receiver_name, result) : result.trace
                        R.write_json(joinpath(output, receiver_trace), trace)
                        row = arm_row(context, receiver_name, result, receiver_trace,
                            R.sha_file(joinpath(output, receiver_trace)))
                        isempty(records) && R.write_row(frame_io, keys(row))
                        R.write_row(frame_io, values(row))
                        push!(records, row)
                    end
                    pair = paired_row(context, results)
                    isempty(pairs) && R.write_row(pair_io, keys(pair))
                    R.write_row(pair_io, values(pair))
                    push!(pairs, pair)
                    flush(frame_io)
                    flush(pair_io)
                end
            end
        end
    end
    length(records) == expected_rows || error("incomplete receiver row matrix")
    length(pairs) == expected_contexts || error("incomplete paired matrix")
    reference_hashes_checked == expected_contexts * length(HASH_COLUMNS) ||
        error("reference hash comparison count differs")
    round0_checked == expected_contexts || error("round-zero comparison count differs")
    input_gate = (; schema_version=1, status="pass", reference_attempt=SOURCE_ATTEMPT_ID,
        reference_frames_sha256=REFERENCE_SHA256["frames.csv"],
        reference_paired_sha256=REFERENCE_SHA256["paired.csv"],
        contexts=expected_contexts, hash_columns=collect(HASH_COLUMNS),
        hashes_compared=reference_hashes_checked, mismatch_count=0)
    R.write_json(joinpath(output, "input_gate.json"), input_gate)
    round0_gate = (; schema_version=1, status="pass", reference_arm="standard",
        candidate_arm="ofdm_bp_feedback_ici", exact=true,
        contexts_checked=round0_checked,
        comparisons=collect(("channel_metrics", "applied_decoder_input", "posterior_metric",
            "payload_metric", "decoder_syndrome", "decoder_valid",
            "fixed_known_coordinates", "crc", "strict")))
    R.write_json(joinpath(output, "round0_gate.json"), round0_gate)
    aggregates = aggregate_records(records)
    open(joinpath(output, "aggregate.csv"), "w") do io
        R.write_row(io, keys(first(aggregates)))
        foreach(row -> R.write_row(io, values(row)), aggregates)
    end
    for entry in [source.files; environment.files; own; references; inputs; [implementation_test]]
        R.sha_file(entry.path) == entry.sha256 || error("source or input changed: $(entry.path)")
    end
    completion = (; schema_version=1, status="complete", attempt_id=ATTEMPT_ID,
        continuation_id=CONTINUATION_ID, finished_utc=string(now(UTC)),
        contexts=expected_contexts, frame_rows=expected_rows,
        aggregate_rows=length(aggregates), acquisition_failures=0, decode_errors=0,
        reference_hash_mismatches=0, round0_mismatches=0,
        manifest_sha256=R.sha_file(joinpath(output, "manifest.json")),
        input_gate_sha256=R.sha_file(joinpath(output, "input_gate.json")),
        round0_gate_sha256=R.sha_file(joinpath(output, "round0_gate.json")),
        frames_sha256=R.sha_file(joinpath(output, "frames.csv")),
        paired_sha256=R.sha_file(joinpath(output, "paired.csv")),
        aggregate_sha256=R.sha_file(joinpath(output, "aggregate.csv")))
    R.write_json(joinpath(output, "completion.json"), completion)
    python = get(ENV, "PYTHON", "python3")
    Base.run(`$python $(joinpath(@__DIR__, "validate_job.py")) $output $(arguments.reference_root)`)
    println("Completed exposed ICI anchor development job: $output")
    output
end

function main(args=ARGS)
    run_experiment(parse_arguments(args))
end

end # module OFDMBPFeedbackICIAnchorJob

if abspath(PROGRAM_FILE) == @__FILE__
    OFDMBPFeedbackICIAnchorJob.main()
end
