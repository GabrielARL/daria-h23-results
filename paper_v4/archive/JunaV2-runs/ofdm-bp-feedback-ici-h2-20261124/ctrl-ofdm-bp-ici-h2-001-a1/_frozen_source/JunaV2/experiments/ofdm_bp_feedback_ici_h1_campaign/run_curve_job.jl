#!/usr/bin/env julia

module OFDMBPFeedbackICIH1CurveJob

using Dates, FFTW, LinearAlgebra, Random, Statistics

include(joinpath(@__DIR__, "..", "ofdm_bp_feedback_ici_anchor", "run_anchor_job.jl"))

module Red1Acquisition
include(joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red1.jl"))
end

const I = OFDMBPFeedbackICIAnchorJob
const A = I.A
const R = I.R
const M = I.M
const J = I.J
const Red234Acquisition = I.Red234Acquisition

const ATTEMPT_ID = "CTRL-OFDM-BP-ICI-H1-001-A1"
const SOURCE_ATTEMPT_ID = "CTRL-OFDM-BP-ICI-001-A1"
const RECEIVERS = ("standard", "standard_bp32", "ofdm_bp_feedback_ici")
const HASH_COLUMNS = A.HASH_COLUMNS
const FRAMES = collect(1:47)
const FULL_SNRS = Float64.(collect(0:2:30))
const CONFIGURATION_SHA256 = Dict(
    "p025" => "6f1d9c3579c17c377a8372cc6f58c1509765fe49fb95d020fc3f6cf7eb66a3da",
    "p05" => "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba",
    "p15" => "c4620bce5a9a5913d5e7ca32e1f88c9eebfed9343a87af7a7eb118f44973e976",
)
const CORE_SHA256 = "99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b"
const COMMON_SHA256 = "e19c242157070d88e1b64e841ac718a57f2b2759c40a97271244919780d19ba3"
const RED1_FRONTEND_SHA256 = "d0a6ab51affe5c35731eeffc2a32dab46436f36597d94c9c1ab0f60d6d15d522"
const RED234_FRONTEND_SHA256 = "db295a170df6bd3f20e2d676d879030f2b3d2383514b03df018c62abe237471e"

job_id(arguments) = "n1024-$(arguments.pilot_id)-red$(arguments.capture)-h1"

function parse_arguments(args)
    length(args) >= 6 || error(
        "usage: run_curve_job.jl CONFIG DATA_DIR OUTPUT PILOT CAPTURE 1 " *
        "--frames=1:47 --snrs=0:2:30 " *
        "--receivers=standard,standard_bp32,ofdm_bp_feedback_ici --source-lock=FILE")
    config_path, data_dir, output, pilot_id = args[1:4]
    capture, hydrophone = parse(Int, args[5]), parse(Int, args[6])
    options = Dict{String,String}()
    for argument in args[7:end]
        startswith(argument, "--") && occursin('=', argument) || error("invalid option $argument")
        key, value = split(argument, '='; limit=2)
        haskey(options, key) && error("duplicate option $key")
        options[key] = value
    end
    required = ("--frames", "--snrs", "--receivers", "--source-lock")
    all(haskey(options, key) for key in required) ||
        error("missing one of $(join(required, ", "))")
    isempty(setdiff(keys(options), required)) || error("unknown command-line option")
    frames = A.parse_integer_selector(options["--frames"])
    snrs = A.parse_snr_selector(options["--snrs"])
    receivers = Tuple(strip.(split(options["--receivers"], ',')))
    (; config_path=abspath(config_path), data_dir=abspath(data_dir), output=abspath(output),
       pilot_id, capture, hydrophone, frames, snrs, receivers,
       source_lock=abspath(options["--source-lock"]))
end

function planned_snrs(pilot_id, capture)
    if pilot_id == "p05" && capture == 2
        return [snr for snr in FULL_SNRS if snr != 16.0 && snr != 30.0]
    end
    copy(FULL_SNRS)
end

function check_protocol(arguments, settings)
    haskey(CONFIGURATION_SHA256, arguments.pilot_id) ||
        error("pilot ID is outside p025, p05 and p15")
    settings.configuration_sha256 == CONFIGURATION_SHA256[arguments.pilot_id] ||
        error("configuration hash differs for $(arguments.pilot_id)")
    arguments.capture in 1:4 || error("capture must be Red 1 through Red 4")
    arguments.hydrophone == 1 || error("the campaign is restricted to hydrophone 1")
    arguments.frames == FRAMES || error("the curve requires frames 1 through 47")
    arguments.snrs == planned_snrs(arguments.pilot_id, arguments.capture) ||
        error("SNR selector differs from the frozen fresh-work plan")
    arguments.receivers == RECEIVERS || error("receiver order differs")
    isfile(arguments.source_lock) || error("missing source-lock manifest")
    settings.frames == 47 || error("configuration frame count differs")
    settings.fs == 9600.0 && settings.fc == 25000.0 || error("waveform geometry differs")
    Int(settings.modem["nc"]) == 1024 || error("the campaign requires N=1024")
    Int(settings.modem["ldpc_k"]) == 2550 && Int(settings.modem["ldpc_n"]) == 10200 ||
        error("the campaign requires the rate-1/4 frame code")
    Int(settings.modem["bp_iterations"]) == 8 || error("round zero must use BP8")
    settings.modem["ldpc_scope"] == "frame" || error("LDPC scope differs")
    settings.modem["pilot_placement"] == "before_encoding" ||
        error("pilot placement differs")
    settings.modem["sync"] === false || error("known-frame-start replay differs")
    settings.campaign["timing"] == "known_frame_start" || error("timing convention differs")
end

function acquisition_geometry(capture, settings)
    lfm = settings.config["lfm"]
    options = (; fs=settings.fs, chirp_samples=Int(lfm["chirp_samples"]),
        guard_samples=Int(lfm["guard_samples"]),
        bandwidth=Float64(lfm["bandwidth_fraction"]))
    capture == 1 ? Red1Acquisition.TwoLFM.Geometry(; options...) :
        Red234Acquisition.TwoLFM.Geometry(; options...)
end

wrap_packet(capture, payload, geometry) = capture == 1 ?
    Red1Acquisition.TwoLFM.wrap(payload, geometry) :
    Red234Acquisition.TwoLFM.wrap(payload, geometry)

acquire_packet(capture, received, geometry, fc) = capture == 1 ?
    Red1Acquisition.TwoLFM.acquire(received, geometry; fc) :
    Red234Acquisition.TwoLFM.acquire(received, geometry; fc)

function standard_result(decoded)
    outcome = decoded.outcome
    (; bit_errors=outcome.bit_errors, frame_success=outcome.frame_success,
       decoded_bits=outcome.decoded_bits, decode_seconds=outcome.decode_seconds,
       cfo=outcome.cfo, decoder_calls=decoded.decoder_calls,
       decoder_iterations=decoded.decoder_iterations, selected_round=0,
       selected_reason="single_pass", syndrome=decoded.decoder_syndrome,
       valid=decoded.decoder_valid, fixed=decoded.fixed_known_coordinate_valid,
       crc=decoded.crc_valid, strict=decoded.strict, raw_bit_errors=outcome.bit_errors,
       raw_exact=outcome.frame_success, round0_bit_errors=outcome.bit_errors,
       round0_exact=outcome.frame_success, feedback_updates=0, fit_updates=0,
       trace=A.compact_trace(decoded.trace))
end

function arm_row(context, receiver_name, result, receiver_trace, receiver_trace_sha256)
    (; capture=context.capture, hydrophone=context.hydrophone,
       pilot_id=context.pilot_id, snr_db=context.snr, frame=context.frame,
       receiver=receiver_name, evidence_source="new_curve_execution", acquired=true,
       status="decoded", payload_bits=length(context.bits),
       payload_sha256=context.payload_sha256,
       transmitted_sha256=context.transmitted_sha256,
       replayed_sha256=context.replayed_sha256, noise_sha256=context.noise_sha256,
       received_sha256=context.received_sha256,
       corrected_sha256=context.corrected_sha256,
       acquisition_trace=context.trace_file,
       acquisition_trace_sha256=context.trace_sha256,
       receiver_trace, receiver_trace_sha256, bit_errors=result.bit_errors,
       decoded_bits=result.decoded_bits, frame_success=result.frame_success,
       decode_seconds=result.decode_seconds, cfo=result.cfo,
       decoder_calls=result.decoder_calls, decoder_iterations=result.decoder_iterations,
       selected_round=result.selected_round, selected_reason=result.selected_reason,
       decoder_syndrome=result.syndrome, decoder_valid=result.valid,
       fixed_known_coordinate_valid=result.fixed, crc_valid=result.crc,
       strict=result.strict, raw_bit_errors=result.raw_bit_errors,
       raw_exact=result.raw_exact, round0_bit_errors=result.round0_bit_errors,
       round0_exact=result.round0_exact, feedback_updates=result.feedback_updates,
       fit_updates=result.fit_updates)
end

function failure_arm_row(context, receiver_name)
    (; capture=context.capture, hydrophone=context.hydrophone,
       pilot_id=context.pilot_id, snr_db=context.snr, frame=context.frame,
       receiver=receiver_name, evidence_source="new_curve_execution", acquired=false,
       status="acquisition_failed", payload_bits=length(context.bits),
       payload_sha256=context.payload_sha256,
       transmitted_sha256=context.transmitted_sha256,
       replayed_sha256=context.replayed_sha256, noise_sha256=context.noise_sha256,
       received_sha256=context.received_sha256, corrected_sha256=nothing,
       acquisition_trace=context.trace_file,
       acquisition_trace_sha256=context.trace_sha256,
       receiver_trace=nothing, receiver_trace_sha256=nothing,
       bit_errors=nothing, decoded_bits=0, frame_success=false,
       decode_seconds=nothing, cfo=nothing, decoder_calls=0, decoder_iterations=0,
       selected_round=nothing, selected_reason="acquisition_failed",
       decoder_syndrome=nothing, decoder_valid=nothing,
       fixed_known_coordinate_valid=nothing, crc_valid=nothing, strict=false,
       raw_bit_errors=nothing, raw_exact=false, round0_bit_errors=nothing,
       round0_exact=false, feedback_updates=0, fit_updates=0)
end

function paired_row(context, results)
    acquired = context.acquired.diagnostics.acquired
    get_result(name, property) = acquired ? getproperty(results[name], property) : nothing
    (; capture=context.capture, hydrophone=context.hydrophone,
       pilot_id=context.pilot_id, snr_db=context.snr, frame=context.frame, acquired,
       payload_sha256=context.payload_sha256,
       transmitted_sha256=context.transmitted_sha256,
       replayed_sha256=context.replayed_sha256, noise_sha256=context.noise_sha256,
       received_sha256=context.received_sha256,
       corrected_sha256=context.corrected_sha256, all_sample_hashes_match=true,
       standard_bit_errors=get_result("standard", :bit_errors),
       standard_exact=something(get_result("standard", :frame_success), false),
       standard_bp32_bit_errors=get_result("standard_bp32", :bit_errors),
       standard_bp32_exact=something(get_result("standard_bp32", :frame_success), false),
       ofdm_bp_feedback_ici_bit_errors=get_result("ofdm_bp_feedback_ici", :bit_errors),
       ofdm_bp_feedback_ici_exact=something(
           get_result("ofdm_bp_feedback_ici", :frame_success), false),
       feedback_raw_bit_errors=get_result("ofdm_bp_feedback_ici", :raw_bit_errors),
       feedback_raw_exact=something(get_result("ofdm_bp_feedback_ici", :raw_exact), false),
       feedback_round0_bit_errors=get_result("ofdm_bp_feedback_ici", :round0_bit_errors),
       feedback_round0_exact=something(get_result("ofdm_bp_feedback_ici", :round0_exact), false),
       standard_decoder_iterations=something(
           get_result("standard", :decoder_iterations), 0),
       standard_bp32_decoder_iterations=something(
           get_result("standard_bp32", :decoder_iterations), 0),
       feedback_decoder_iterations=something(
           get_result("ofdm_bp_feedback_ici", :decoder_iterations), 0),
       feedback_selected_round=get_result("ofdm_bp_feedback_ici", :selected_round),
       feedback_selected_reason=acquired ?
           results["ofdm_bp_feedback_ici"].selected_reason : "acquisition_failed")
end

function aggregate_records(records, snrs)
    rows = NamedTuple[]
    for snr in snrs, receiver in RECEIVERS
        group = [row for row in records if row.snr_db == snr && row.receiver == receiver]
        scheduled_bits = sum(row.payload_bits for row in group)
        decoded_bits = sum(row.decoded_bits for row in group)
        bit_errors = sum(something(row.bit_errors, 0) for row in group)
        exact_frames = count(row.frame_success for row in group)
        times = Float64[row.decode_seconds for row in group if row.decode_seconds !== nothing]
        push!(rows, (; capture=first(group).capture, hydrophone=first(group).hydrophone,
            pilot_id=first(group).pilot_id, snr_db=snr, receiver,
            frames=length(group), acquired_frames=count(row.acquired for row in group),
            decoded_frames=count(row.status == "decoded" for row in group),
            scheduled_bits, decoded_bits, bit_errors,
            decoded_ber=decoded_bits == 0 ? nothing : bit_errors / decoded_bits,
            ber_lower=bit_errors / scheduled_bits,
            ber_upper=(bit_errors + scheduled_bits - decoded_bits) / scheduled_bits,
            exact_frames, psr=exact_frames / length(group),
            decode_seconds_mean=isempty(times) ? nothing : mean(times),
            decode_seconds_median=isempty(times) ? nothing : median(times),
            decode_seconds_max=isempty(times) ? nothing : maximum(times)))
    end
    rows
end

function own_source_entries(repository)
    pairs = (
        (joinpath(@__DIR__, "run_curve_job.jl"),
            "experiments/ofdm_bp_feedback_ici_h1_campaign/run_curve_job.jl"),
        (joinpath(@__DIR__, "validate_job.py"),
            "experiments/ofdm_bp_feedback_ici_h1_campaign/validate_job.py"),
        (joinpath(@__DIR__, "Project.toml"),
            "experiments/ofdm_bp_feedback_ici_h1_campaign/Project.toml"),
        (joinpath(repository, "JunaCore", "src", "juna", "ofdm_bp_feedback_ici.jl"),
            "JunaCore/src/juna/ofdm_bp_feedback_ici.jl"),
        (joinpath(repository, "JunaCore", "src", "juna", "common.jl"),
            "JunaCore/src/juna/common.jl"),
        (joinpath(@__DIR__, "..", "ofdm_bp_feedback_ici_anchor", "run_anchor_job.jl"),
            "experiments/ofdm_bp_feedback_ici_anchor/run_anchor_job.jl"),
        (joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red1.jl"),
            "experiments/ofdm_bp_feedback_conformance/frontend_red1.jl"),
        (joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red234.jl"),
            "experiments/ofdm_bp_feedback_conformance/frontend_red234.jl"),
    )
    [(; path=abspath(path), relative, sha256=R.sha_file(path)) for (path, relative) in pairs]
end

function run_experiment(arguments)
    VERSION == v"1.12.6" || error("the frozen campaign requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("the frozen campaign requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    repository = realpath(joinpath(@__DIR__, "..", ".."))
    R.sha_file(joinpath(repository, "JunaCore", "src", "juna", "ofdm_bp_feedback_ici.jl")) ==
        CORE_SHA256 || error("ICI receiver implementation differs")
    R.sha_file(joinpath(repository, "JunaCore", "src", "juna", "common.jl")) ==
        COMMON_SHA256 || error("shared decoder implementation differs")
    R.sha_file(joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red1.jl")) ==
        RED1_FRONTEND_SHA256 || error("Red-1 front end differs")
    R.sha_file(joinpath(@__DIR__, "..", "ofdm_bp_feedback_conformance", "frontend_red234.jl")) ==
        RED234_FRONTEND_SHA256 || error("Red-2--4 front end differs")
    settings = R.read_configuration(arguments.config_path)
    check_protocol(arguments, settings)
    lock_sha256 = R.sha_file(arguments.source_lock)
    inputs = R.check_inputs(arguments.data_dir)
    selected_input = inputs[arguments.capture]
    receivers = A.make_receivers(settings)
    receivers.standard_bp32.code = receivers.standard.code
    receivers.feedback.code = receivers.standard.code
    parameters = J._ofdm_bp_feedback_ici_parameters()
    geometry = acquisition_geometry(arguments.capture, settings)

    warm_bits = rand(MersenneTwister(settings.seed), Bool, settings.nbits)
    warm_tx = M.modulate(receivers.standard, warm_bits, settings.fc, settings.fs)
    M.modulate(receivers.standard_bp32, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("Standard BP32 changes the waveform")
    M.modulate(receivers.feedback, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("IRIS-BP changes the waveform")
    warm_packet = wrap_packet(arguments.capture, warm_tx, geometry)
    warm_acquired = acquire_packet(arguments.capture,
        [zeros(ComplexF64, 40); warm_packet; zeros(ComplexF64, 256)],
        geometry, settings.fc)
    warm_acquired.diagnostics.acquired || error("clean acquisition warmup failed")
    warm_standard = A.decode_standard(
        receivers.standard, warm_bits, warm_acquired.waveform, settings)
    warm_standard.outcome.frame_success || error("Standard BP8 warmup failed")
    warm_bp32 = A.decode_standard(
        receivers.standard_bp32, warm_bits, warm_acquired.waveform, settings)
    warm_bp32.outcome.frame_success || error("Standard BP32 warmup failed")
    warm_feedback = I.decode_candidate(receivers.feedback, warm_bits,
        warm_acquired.waveform, settings, parameters, :persistent)
    warm_feedback.frame_success || error("IRIS-BP warmup failed")
    A.check_round0_equivalence(warm_standard, warm_feedback, "in clean warmup")

    capture_data = R.capture_data(selected_input.path)
    capture = R.capture_from_dict(capture_data; receiver=arguments.hydrophone,
        name="red_$(arguments.capture)")
    channel_samples = length(R.channel_input(warm_packet, capture.fs, settings.fs))
    schedule = R.snapshots(capture, channel_samples, settings.frames)
    length(schedule.starts) == 47 && allunique(schedule.starts) ||
        error("snapshot schedule differs")

    source = R.source_evidence()
    environment = R.environment_evidence()
    own = own_source_entries(repository)
    output = R.make_output(arguments.output)
    cp(arguments.config_path, joinpath(output, "config.toml"))
    expected_contexts = length(arguments.frames) * length(arguments.snrs)
    expected_rows = expected_contexts * length(RECEIVERS)
    manifest = (; schema_version=1, study="ofdm_bp_feedback_ici_h1_campaign_curve",
        attempt_id=ATTEMPT_ID, source_attempt_id=SOURCE_ATTEMPT_ID,
        job_id=job_id(arguments), created_utc=string(now(UTC)), machine=gethostname(),
        evidence_class="descriptive_repeat_after_failed_benefit_anchor",
        anchor_benefit_gate="failed", user_reopened=true, outcome_gate=false,
        parameter_tuning=false, source, experiment_source=own, environment,
        source_lock=(; path=arguments.source_lock, sha256=lock_sha256), inputs,
        selected_input, configuration_evidence=(; pilot_id=arguments.pilot_id,
            source_path=arguments.config_path, sha256=settings.configuration_sha256,
            archive="config.toml"),
        implementation=(; core_sha256=CORE_SHA256, common_sha256=COMMON_SHA256,
            red1_frontend_sha256=RED1_FRONTEND_SHA256,
            red234_frontend_sha256=RED234_FRONTEND_SHA256,
            source_attempt_id=SOURCE_ATTEMPT_ID),
        matrix=(; pilot_id=arguments.pilot_id, capture=arguments.capture,
            hydrophone=arguments.hydrophone, frame_indices=arguments.frames,
            snr_db=arguments.snrs, receivers=collect(RECEIVERS),
            contexts=expected_contexts, frame_rows=expected_rows),
        arms=(; standard=(; decoder_calls_max=1, decoder_iterations_total_max=8),
            standard_bp32=(; decoder_calls_max=1, decoder_iterations_total_max=32),
            ofdm_bp_feedback_ici=(; decoder_calls_max=4,
                decoder_iterations_total_max=32, parameters)),
        pairing=(; hash_columns=collect(HASH_COLUMNS),
            receivers_process_the_same_corrected_samples=true,
            round0_exact_against="standard"),
        acquisition=(; implementation=arguments.capture == 1 ?
                "frontend_red1.jl" : "frontend_red234.jl",
            uses_payload_decisions=false, uses_decoder_feedback=false,
            failure_policy="common failure; no receiver is evaluated"),
        command=copy(ARGS))
    R.write_json(joinpath(output, "manifest.json"), manifest)

    records = NamedTuple[]
    pairs = NamedTuple[]
    round0_checked = 0
    round0_skipped = 0
    acquisition_failures = 0
    open(joinpath(output, "frames.csv"), "w") do frame_io
        open(joinpath(output, "paired.csv"), "w") do pair_io
            for frame in arguments.frames
                payload_seed = settings.seed + 100_000 * arguments.capture + frame
                noise_seed = settings.seed + 10_000_000 + 100_000 * arguments.capture +
                    1000 * arguments.hydrophone + frame
                bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
                payload = M.modulate(receivers.standard, bits, settings.fc, settings.fs)
                M.modulate(receivers.standard_bp32, bits, settings.fc, settings.fs) == payload ||
                    error("BP32 waveform differs at frame $frame")
                M.modulate(receivers.feedback, bits, settings.fc, settings.fs) == payload ||
                    error("IRIS-BP waveform differs at frame $frame")
                tx = wrap_packet(arguments.capture, payload, geometry)
                input = R.channel_input(tx, capture.fs, settings.fs)
                guarded = R.apply_capture(capture, input; snapshot=schedule.starts[frame])
                clean = R.modem_output(guarded, capture.fs, settings.fs)
                power = mean(abs2, clean)
                power > 0 && isfinite(power) || error("invalid replay energy")
                unit = randn(MersenneTwister(noise_seed), ComplexF64, length(clean))
                payload_sha256 = R.sha_payload(bits)
                transmitted_sha256 = R.sha_signal(tx)
                replayed_sha256 = R.sha_signal(clean)
                for snr in arguments.snrs
                    noise = sqrt(power / 10^(snr / 10)) * unit
                    received = clean + noise
                    acquired = acquire_packet(
                        arguments.capture, received, geometry, settings.fc)
                    trace_file = "traces/f$(frame)_s$(Int(snr))_lfm.json"
                    R.write_json(joinpath(output, trace_file), acquired.diagnostics)
                    corrected_sha256 = acquired.diagnostics.acquired ?
                        R.sha_signal(acquired.waveform) : nothing
                    context = (; capture=arguments.capture,
                        hydrophone=arguments.hydrophone, pilot_id=arguments.pilot_id,
                        frame, snr, bits, acquired, payload_sha256, transmitted_sha256,
                        replayed_sha256, noise_sha256=R.sha_signal(noise),
                        received_sha256=R.sha_signal(received), corrected_sha256,
                        trace_file,
                        trace_sha256=R.sha_file(joinpath(output, trace_file)))
                    results = Dict{String,Any}()
                    context_rows = NamedTuple[]
                    if !acquired.diagnostics.acquired
                        acquisition_failures += 1
                        round0_skipped += 1
                        for receiver_name in RECEIVERS
                            row = failure_arm_row(context, receiver_name)
                            isempty(records) && R.write_row(frame_io, keys(row))
                            R.write_row(frame_io, values(row))
                            push!(records, row)
                            push!(context_rows, row)
                        end
                    else
                        standard_decoded = A.decode_standard(
                            receivers.standard, bits, acquired.waveform, settings)
                        bp32_decoded = A.decode_standard(
                            receivers.standard_bp32, bits, acquired.waveform, settings)
                        feedback = I.decode_candidate(receivers.feedback, bits,
                            acquired.waveform, settings, parameters, :persistent)
                        A.check_round0_equivalence(
                            standard_decoded, feedback, "at frame $frame, $snr dB")
                        round0_checked += 1
                        results["standard"] = standard_result(standard_decoded)
                        results["standard_bp32"] = standard_result(bp32_decoded)
                        results["ofdm_bp_feedback_ici"] = feedback
                        for receiver_name in RECEIVERS
                            result = results[receiver_name]
                            receiver_trace =
                                "traces/f$(frame)_s$(Int(snr))_$(receiver_name).json"
                            R.write_json(joinpath(output, receiver_trace), result.trace)
                            row = arm_row(context, receiver_name, result, receiver_trace,
                                R.sha_file(joinpath(output, receiver_trace)))
                            isempty(records) && R.write_row(frame_io, keys(row))
                            R.write_row(frame_io, values(row))
                            push!(records, row)
                            push!(context_rows, row)
                        end
                    end
                    for row in context_rows, column in HASH_COLUMNS
                        getproperty(row, Symbol(column)) ==
                            getproperty(context, Symbol(column)) ||
                            error("$column differs between receiver arms")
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
    input_gate = (; schema_version=1, status="pass", contexts=expected_contexts,
        receiver_rows=expected_rows, hash_columns=collect(HASH_COLUMNS), mismatch_count=0)
    round0_gate = (; schema_version=1, status="pass", reference_arm="standard",
        candidate_arm="ofdm_bp_feedback_ici", exact=true,
        contexts_checked=round0_checked, contexts_skipped=round0_skipped,
        mismatch_count=0)
    R.write_json(joinpath(output, "input_gate.json"), input_gate)
    R.write_json(joinpath(output, "round0_gate.json"), round0_gate)
    aggregates = aggregate_records(records, arguments.snrs)
    open(joinpath(output, "aggregate.csv"), "w") do io
        R.write_row(io, keys(first(aggregates)))
        foreach(row -> R.write_row(io, values(row)), aggregates)
    end
    R.sha_file(arguments.source_lock) == lock_sha256 || error("source lock changed during job")
    for entry in own
        R.sha_file(entry.path) == entry.sha256 || error("source changed during job: $(entry.path)")
    end
    for entry in inputs
        R.sha_file(entry.path) == entry.sha256 || error("capture changed during job")
    end
    R.sha_file(arguments.config_path) == settings.configuration_sha256 ||
        error("configuration changed during job")
    completion = (; schema_version=1, status="complete", attempt_id=ATTEMPT_ID,
        job_id=job_id(arguments), finished_utc=string(now(UTC)),
        contexts=expected_contexts, frame_rows=expected_rows,
        paired_rows=expected_contexts, aggregate_rows=length(aggregates),
        acquisition_failures, decode_errors=0, pairing_mismatches=0,
        round0_mismatches=0,
        manifest_sha256=R.sha_file(joinpath(output, "manifest.json")),
        input_gate_sha256=R.sha_file(joinpath(output, "input_gate.json")),
        round0_gate_sha256=R.sha_file(joinpath(output, "round0_gate.json")),
        frames_sha256=R.sha_file(joinpath(output, "frames.csv")),
        paired_sha256=R.sha_file(joinpath(output, "paired.csv")),
        aggregate_sha256=R.sha_file(joinpath(output, "aggregate.csv")))
    R.write_json(joinpath(output, "completion.json"), completion)
    python = get(ENV, "PYTHON", "python3")
    Base.run(`$python $(joinpath(@__DIR__, "validate_job.py")) $output`)
    receipt = (; schema_version=1, status="job_complete", attempt_id=ATTEMPT_ID,
        job_id=job_id(arguments), pilot_id=arguments.pilot_id,
        capture=arguments.capture, hydrophone=arguments.hydrophone,
        snr_db=arguments.snrs, contexts=expected_contexts,
        frame_rows=expected_rows, acquisition_failures,
        completion_sha256=R.sha_file(joinpath(output, "completion.json")),
        validation_sha256=R.sha_file(joinpath(output, "validation.json")))
    R.write_json(joinpath(output, "receipt.json"), receipt)
    A.write_sha256s(output)
    println("Completed IRIS-BP H1 curve: $(arguments.output)")
    output
end

function main(args=ARGS)
    run_experiment(parse_arguments(args))
end

end # module OFDMBPFeedbackICIH1CurveJob

if abspath(PROGRAM_FILE) == @__FILE__
    OFDMBPFeedbackICIH1CurveJob.main()
end
