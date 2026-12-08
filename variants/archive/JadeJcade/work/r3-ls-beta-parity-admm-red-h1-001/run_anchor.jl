#!/usr/bin/env julia

module RunLSParityADMMRedH1Anchor

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML

include("receiver_adapter.jl")
const Adapter = LSParityADMMRedH1Adapter

const EXPECTED_CASE_ID = "p05-snr30-red1-h1-f23"
const CONFIGURATION = "n1024-p05"
const CAPTURE = 1
const SNR_DB = 30.0
const FRAME = 23
const REPEATS = 2
const MAX_WARMED_SECONDS = 60.0
const MAX_WARMED_ALLOCATED_BYTES = 6 * 1024^3
const MAX_ANCHOR_PAYLOAD_ERRORS = 1
const TARGET_ANCHOR_SYNDROME = 0
const BASELINE_FINAL_INTEGRALITY_RMS = 0.20286037914096364
const PINNED_JULIA =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function source_identity(ls_source)
    run_anchor_source = realpath(@__FILE__)
    wrapper_source = realpath(joinpath(@__DIR__, "run_anchor_with_time.sh"))
    receiver_adapter_source = realpath(joinpath(@__DIR__, "receiver_adapter.jl"))
    experiment_card_source = realpath(joinpath(@__DIR__, "EXPERIMENT_CARD.md"))
    least_squares_source = realpath(abspath(ls_source))
    (;
        run_anchor_source,
        run_anchor_source_sha256=sha_file(run_anchor_source),
        wrapper_source,
        wrapper_source_sha256=sha_file(wrapper_source),
        receiver_adapter_source,
        receiver_adapter_source_sha256=sha_file(receiver_adapter_source),
        experiment_card_source,
        experiment_card_source_sha256=sha_file(experiment_card_source),
        least_squares_source,
        least_squares_source_sha256=sha_file(least_squares_source),
    )
end

function source_fields(identity)
    Dict{String,Any}(
        "runner_source" => identity.run_anchor_source,
        "runner_source_sha256" => identity.run_anchor_source_sha256,
        "wrapper_source" => identity.wrapper_source,
        "wrapper_source_sha256" => identity.wrapper_source_sha256,
        "measured_command_wrapper_sha256" => identity.wrapper_source_sha256,
        "adapter_source" => identity.receiver_adapter_source,
        "adapter_source_sha256" => identity.receiver_adapter_source_sha256,
        "experiment_card" => identity.experiment_card_source,
        "experiment_card_sha256" => identity.experiment_card_source_sha256,
        "run_anchor_source" => identity.run_anchor_source,
        "run_anchor_source_sha256" => identity.run_anchor_source_sha256,
        "receiver_adapter_source" => identity.receiver_adapter_source,
        "receiver_adapter_source_sha256" =>
            identity.receiver_adapter_source_sha256,
        "experiment_card_source" => identity.experiment_card_source,
        "experiment_card_source_sha256" =>
            identity.experiment_card_source_sha256,
        "least_squares_source" => identity.least_squares_source,
        "least_squares_source_sha256" =>
            identity.least_squares_source_sha256,
    )
end

function gnu_time_max_rss_kib(text)
    matched = match(
        r"(?m)^\s*Maximum resident set size \(kbytes\):\s*(\d+)\s*$",
        text)
    matched === nothing && error(
        "GNU time -v output has no maximum-resident-set-size field")
    value = tryparse(Int, only(matched.captures))
    value !== nothing && value >= 0 || error(
        "GNU time -v maximum resident set size is invalid")
    value
end

function verify_source_identity(expected)
    actual = source_identity(expected.least_squares_source)
    actual == expected || error(
        "anchor, adapter, experiment card, or least-squares source changed " *
        "during the anchor")
    actual
end

function verify_runtime()
    VERSION == v"1.12.6" || error("anchor requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("anchor requires one Julia thread")
    executable = realpath(joinpath(Sys.BINDIR, Base.julia_exename()))
    executable == realpath(PINNED_JULIA) || error(
        "anchor requires the pinned Julia executable $PINNED_JULIA")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    executable
end

function parse_args(args)
    length(args) in (6, 8) || error(
        "usage: run_anchor.jl --campaign ROOT --ls-source FILE --out OUTPUT " *
        "[--time-limit SECONDS]")
    iseven(length(args)) || error("arguments must be --key value pairs")
    values = Dict{String,String}()
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected --option")
        key = args[index][3:end]
        key in ("campaign", "ls-source", "out", "time-limit") ||
            error("unsupported option --$key")
        haskey(values, key) && error("duplicate option --$key")
        values[key] = args[index + 1]
    end
    all(haskey(values, key) for key in ("campaign", "ls-source", "out")) ||
        error("--campaign, --ls-source, and --out are required")
    time_limit = tryparse(Float64, get(values, "time-limit", "60"))
    time_limit !== nothing && isfinite(time_limit) && time_limit > 0 ||
        error("--time-limit must be finite and positive")
    (; campaign=realpath(abspath(values["campaign"])),
       ls_source=realpath(abspath(values["ls-source"])),
       out=abspath(values["out"]),
       time_limit)
end

function artifact_hashes(root, generic)
    hashes = Dict{String,String}()
    for (directory, _, files) in walkdir(root), name in files
        relative = relpath(joinpath(directory, name), root)
        relative == "receipt.toml" && continue
        hashes[relative] = generic.sha_file(joinpath(root, relative))
    end
    hashes
end

function save_toml_durable(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 ||
            error("fsync failed for $path")
    end
end

function copy_file_durable(source, destination)
    isfile(source) || error("missing source file: $source")
    ispath(destination) && error("refusing to replace $destination")
    open(source, "r") do input
        open(destination, "w") do output
            write(output, read(input))
            flush(output)
            ccall(:fsync, Cint, (Cint,), fd(output)) == 0 ||
                error("fsync failed for $destination")
        end
    end
    sha_file(destination) == sha_file(source) || error(
        "durable copy hash mismatch for $destination")
    destination
end

function fsync_directory(path)
    directory = realpath(path)
    descriptor = ccall(:open, Cint, (Cstring, Cint), directory, 0)
    descriptor >= 0 || error("could not open directory for fsync: $directory")
    try
        ccall(:fsync, Cint, (Cint,), descriptor) == 0 ||
            error("fsync failed for directory $directory")
    finally
        ccall(:close, Cint, (Cint,), descriptor)
    end
    nothing
end

function parse_finalize_args(args)
    length(args) == 6 || error(
        "usage: run_anchor.jl --finalize-timed-anchor BODY " *
        "--time-v FILE --out OUTPUT")
    values = Dict{String,String}()
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected --option")
        key = args[index][3:end]
        key in ("finalize-timed-anchor", "time-v", "out") ||
            error("unsupported finalization option --$key")
        haskey(values, key) && error("duplicate finalization option --$key")
        values[key] = args[index + 1]
    end
    all(haskey(values, key)
        for key in ("finalize-timed-anchor", "time-v", "out")) ||
        error("timed-anchor finalization requires body, time-v, and out")
    body = realpath(abspath(values["finalize-timed-anchor"]))
    time_v = realpath(abspath(values["time-v"]))
    out = abspath(values["out"])
    isdir(body) || error("timed anchor body is not a directory: $body")
    isfile(time_v) || error("GNU time output is not a file: $time_v")
    ispath(out) && error("refusing to replace timed anchor output: $out")
    realpath(dirname(body)) == realpath(dirname(out)) || error(
        "timed body and final output must share a directory for atomic rename")
    (; body, time_v, out)
end

function identity_from_record(record)
    (;
        run_anchor_source=String(record["run_anchor_source"]),
        run_anchor_source_sha256=String(record["run_anchor_source_sha256"]),
        wrapper_source=String(record["wrapper_source"]),
        wrapper_source_sha256=String(record["wrapper_source_sha256"]),
        receiver_adapter_source=String(record["receiver_adapter_source"]),
        receiver_adapter_source_sha256=
            String(record["receiver_adapter_source_sha256"]),
        experiment_card_source=String(record["experiment_card_source"]),
        experiment_card_source_sha256=
            String(record["experiment_card_source_sha256"]),
        least_squares_source=String(record["least_squares_source"]),
        least_squares_source_sha256=
            String(record["least_squares_source_sha256"]),
    )
end

function verify_recorded_source_fields(record, expected, label)
    for (key, value) in source_fields(expected)
        haskey(record, key) || error("$label is missing source field $key")
        record[key] == value || error("$label source field $key changed")
    end
    true
end

function finalize_timed_anchor(args)
    parsed = parse_finalize_args(args)
    julia_executable = verify_runtime()
    input_path = joinpath(parsed.body, "input.toml")
    receipt_path = joinpath(parsed.body, "receipt.toml")
    isfile(input_path) || error("timed anchor body has no input.toml")
    isfile(receipt_path) || error("timed anchor body has no receipt.toml")
    input = TOML.parsefile(input_path)
    receipt = TOML.parsefile(receipt_path)
    receipt["status"] in ("complete_passed", "complete_rejected") || error(
        "cannot finalize a nonterminal anchor")
    receipt["attempt_id"] == Adapter.ATTEMPT_ID || error(
        "timed anchor attempt identity changed")
    get(receipt, "timed_anchor_finalized", false) === false || error(
        "timed anchor body is already finalized")

    expected = identity_from_record(input)
    identity_from_record(receipt) == expected || error(
        "input and receipt source identities disagree")
    verify_recorded_source_fields(input, expected, "input")
    verify_recorded_source_fields(receipt, expected, "receipt")
    verify_source_identity(expected)
    expected.least_squares_source_sha256 ==
        Adapter.EXPECTED_LS_SOURCE_SHA256 || error(
        "timed anchor used an unregistered least-squares source")
    String(input["julia_executable"]) == julia_executable || error(
        "timed anchor input records another Julia executable")
    String(receipt["julia_executable"]) == julia_executable || error(
        "timed anchor receipt records another Julia executable")

    time_text = read(parsed.time_v, String)
    isempty(time_text) && error("GNU time -v output is empty")
    occursin("Command being timed:", time_text) || error(
        "file is not GNU time -v output")
    occursin(expected.run_anchor_source, time_text) || error(
        "GNU time command does not name the pinned anchor runner")
    occursin(PINNED_JULIA, time_text) || error(
        "GNU time command does not name the pinned Julia executable")
    occursin("--time-limit 60", time_text) || error(
        "GNU time command does not preserve the 60-second post-return gate")
    occursin(r"(?m)^\s*Exit status: 0\s*$", time_text) || error(
        "GNU time did not record exit status 0")
    max_rss_kib = gnu_time_max_rss_kib(time_text)
    time_destination = joinpath(parsed.body, "resource-usage.time-v.txt")
    copy_file_durable(parsed.time_v, time_destination)

    receipt["timed_anchor_finalized"] = true
    receipt["timing_tool"] = "/usr/bin/time -v"
    receipt["gnu_time_v_path"] = basename(time_destination)
    receipt["gnu_time_v_sha256"] = sha_file(time_destination)
    receipt["gnu_time_v_bytes"] = filesize(time_destination)
    receipt["gnu_time_v_exit_status"] = 0
    receipt["measured_time_artifact"] = basename(time_destination)
    receipt["measured_time_artifact_sha256"] = sha_file(time_destination)
    receipt["measured_time_max_rss_kib"] = max_rss_kib
    receipt["measured_time_max_rss_bytes"] = max_rss_kib * 1024
    receipt["max_rss_kib"] = max_rss_kib
    receipt["max_rss_bytes"] = max_rss_kib * 1024
    receipt["measured_time_exit_status"] = 0
    receipt["campaign_launch_authorized"] = false
    receipt["artifact_sha256"] = artifact_hashes(parsed.body, @__MODULE__)
    receipt["timed_anchor_finalized_utc"] = string(now(UTC))
    save_toml_durable(receipt_path, receipt)
    fsync_directory(parsed.body)
    mv(parsed.body, parsed.out)
    fsync_directory(dirname(parsed.out))
    println("authenticated timed double-run anchor finalized: $(parsed.out)")
    println("GNU time -v sha256=$(receipt["gnu_time_v_sha256"])")
    0
end

function deterministic_equal(left, right)
    for name in (:payload, :decoder_bits, :posterior,
                 :terminal_channel, :terminal_channel_llr,
                 :status, :syndrome, :known_bits_valid, :crc_valid,
                 :numerical_valid, :usable_output)
        getproperty(left, name) == getproperty(right, name) || error(
            "repeated least-squares decode differs at $name")
    end
    left.trace.initialization_bits_sha256 ==
        right.trace.initialization_bits_sha256 || error(
            "repeated least-squares decode differs at initialization")
    left.trace.selected_candidate == right.trace.selected_candidate || error(
        "repeated least-squares decode differs at CFO selection")
    left.trace.updates == right.trace.updates || error(
        "repeated least-squares decode differs in its scientific update trace")
    for name in (:iterations_run, :termination_reason, :numerical_status,
                 :final_primal_rms, :final_dual_rms,
                 :final_integrality_rms, :final_integrality_max)
        getproperty(left.trace, name) == getproperty(right.trace, name) || error(
            "repeated least-squares decode trace differs at $name")
    end
    true
end

function write_repeat(staging, repeat, outcome, timed, case, context, generic)
    root = joinpath(staging, "repeat-$repeat")
    mkpath(root)
    trace_path = joinpath(root, "trace.bin")
    payload_path = joinpath(root, "payload.bin")
    decoder_bits_path = joinpath(root, "decoder-bits.bin")
    generic.save_serialized(trace_path, outcome.trace)
    generic.save_serialized(payload_path, outcome.payload)
    generic.save_serialized(decoder_bits_path, outcome.decoder_bits)

    # Read back the durable hard word and trace, then independently recompute
    # every discrete diagnostic before the first comparison with payload truth.
    durable_word = BitVector(open(deserialize, decoder_bits_path))
    durable_trace = open(deserialize, trace_path)
    durable_word == BitVector(durable_trace.returned_decoder_bits) || error(
        "durable hard word differs from the durable trace")
    independent_syndrome = Adapter.JadeJcade.ReceiverCore._syndrome_weight(
        context.code, durable_word)
    fixed_mask = BitVector(durable_trace.returned_fixed_mask)
    fixed_bits = BitVector(durable_trace.returned_fixed_bits)
    length(durable_word) == length(fixed_mask) == length(fixed_bits) || error(
        "durable fixed-coordinate record has the wrong length")
    independent_known_bits_valid = all(
        durable_word[fixed_mask] .== fixed_bits[fixed_mask])
    independent_crc_valid = Adapter._crc_valid(context.plan, durable_word)
    independent_syndrome == outcome.syndrome ==
        durable_trace.independently_recomputed_syndrome || error(
        "durable-word syndrome differs from the returned diagnostics")
    independent_known_bits_valid == outcome.known_bits_valid ==
        durable_trace.independently_recomputed_known_bits_valid || error(
        "durable-word fixed-bit check differs from the returned diagnostics")
    independent_crc_valid == outcome.crc_valid ==
        durable_trace.independently_recomputed_crc_valid || error(
        "durable-word CRC differs from the returned diagnostics")

    # Raw payload, full hard word, and trace are fsync-complete before this
    # first truth comparison.
    payload_returned = length(outcome.payload) == length(case.bits)
    payload_errors = payload_returned ?
        count(outcome.payload .!= case.bits) : -1
    record = Dict{String,Any}(
        "case_id" => case.case_id,
        "repeat" => repeat,
        "truth_scored" => true,
        "raw_output_durable_before_truth_scoring" => true,
        "payload_returned" => payload_returned,
        "payload_errors" => payload_errors,
        "decoded_bits" => payload_returned ? length(case.bits) : 0,
        "payload_output_sha256" => payload_returned ?
            generic.sha_bits(outcome.payload) : "",
        "decoder_bits_output_sha256" =>
            generic.sha_bits(durable_word),
        "independently_recomputed_syndrome" => independent_syndrome,
        "independently_recomputed_known_bits_valid" =>
            independent_known_bits_valid,
        "independently_recomputed_crc_valid" => independent_crc_valid,
        "status" => string(outcome.status),
        "syndrome" => outcome.syndrome,
        "known_bits_valid" => outcome.known_bits_valid,
        "crc_valid" => outcome.crc_valid,
        "certificate_valid" => outcome.certificate_valid,
        "numerical_valid" => outcome.numerical_valid,
        "usable_output" => outcome.usable_output,
        "decode_seconds" => timed.time,
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "trace_sha256" => generic.sha_file(trace_path),
        "payload_artifact_sha256" => generic.sha_file(payload_path),
        "decoder_bits_artifact_sha256" =>
            generic.sha_file(decoder_bits_path),
        "finished_utc" => string(now(UTC)),
    )
    generic.save_toml(joinpath(root, "result.toml"), record)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "case_id" => case.case_id,
        "repeat" => repeat,
        "status" => "complete",
        "atomic_complete" => true,
        "artifact_sha256" => Dict(
            name => generic.sha_file(joinpath(root, name))
            for name in (
                "trace.bin", "payload.bin", "decoder-bits.bin", "result.toml")
        ),
        "finished_utc" => string(now(UTC)),
    )
    generic.save_toml(joinpath(root, "completion.toml"), completion)
    record
end

function run_loaded(parsed, campaign_record, entries, reference,
                    worker, modules, paper, sources, julia_executable)
    generic = worker.Generic
    context = worker.configuration_context(
        parsed.campaign, campaign_record, modules, paper, CONFIGURATION)
    context.pilot == "p05" || error("anchor did not prepare p05")
    capture = worker.capture_context(
        campaign_record, modules, paper, context, CAPTURE)
    case = worker.reconstruct_frame(
        modules, paper, context, capture, reference, SNR_DB, FRAME)
    case.case_id == EXPECTED_CASE_ID || error(
        "anchor identity changed: $(case.case_id)")
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "newly prepared plan retained dynamic state")

    staging = parsed.out * ".staging-$(getpid())-$(time_ns())"
    ispath(staging) && error("anchor staging path exists: $staging")
    mkpath(staging)
    generic.save_toml(joinpath(staging, "input.toml"), merge(
        copy(case.input_record), source_fields(sources), Dict{String,Any}(
            "anchor_only" => true,
            "configuration" => CONFIGURATION,
            "repeats" => REPEATS,
            "julia_executable" => julia_executable,
            "julia_version" => string(VERSION),
            "outer_updates" => Adapter.OUTER_UPDATES,
            "lambda" => Adapter.LAMBDA,
            "beta" => Adapter.BETA,
            "rho" => Adapter.RHO,
            "initialization" =>
                "hard conditional channel LLR, then fixed-bit overwrite",
            "truth_scored_before_decode" => false,
        )))
    generic.save_serialized(joinpath(staging, "lfm_trace.bin"),
        case.diagnostics)

    coordinate = modules.candidate.CAJODE.CoordinateADMM
    outcomes = Any[]
    times = Float64[]
    allocations = Int[]
    records = Dict{String,Any}[]
    try
        for repeat in 1:REPEATS
            waveform = copy(case.waveform)
            before = copy(waveform)
            GC.gc(true)
            timed = @timed Base.invokelatest(
                Adapter.decode_prepared,
                coordinate,
                parsed.ls_source,
                context.plan,
                waveform;
                noise_power=case.noise_power,
                time_limit=parsed.time_limit,
            )
            waveform == before || error(
                "anchor repeat $repeat changed its authenticated input")
            outcome = timed.value
            isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
                "anchor repeat $repeat retained dynamic plan state")
            push!(outcomes, outcome)
            push!(times, timed.time)
            push!(allocations, timed.bytes)
            push!(records, write_repeat(
                staging, repeat, outcome, timed, case, context, generic))
        end
        deterministic_equal(outcomes[1], outcomes[2])
        all(outcome -> outcome.numerical_valid, outcomes) || error(
            "double-run anchor was not numerically valid")
        outcomes[end].usable_output || error(
            "warmed double-run anchor was not usable")
        all(record -> record["payload_returned"], records) || error(
            "double-run anchor did not return both payloads")
        times[end] < MAX_WARMED_SECONDS || error(
            "warmed anchor exceeded the 60-second gate: $(times[end])")
        allocations[end] <= MAX_WARMED_ALLOCATED_BYTES || error(
            "warmed anchor exceeded the 6-GiB allocation gate: $(allocations[end])")
        outcomes[end].trace.iterations_run == Adapter.OUTER_UPDATES || error(
            "warmed anchor did not run all 50 outer updates")
        payload_errors = [record["payload_errors"] for record in records]
        syndromes = [record["syndrome"] for record in records]
        known_bits_valid = [record["known_bits_valid"] for record in records]
        final_integrality_rms = Float64[
            outcome.trace.final_integrality_rms for outcome in outcomes]
        final_integrality_max = Float64[
            outcome.trace.final_integrality_max for outcome in outcomes]
        anchor_gate_passed = all(payload_errors .<=
            MAX_ANCHOR_PAYLOAD_ERRORS) && all(syndromes .==
            TARGET_ANCHOR_SYNDROME) && all(known_bits_valid)
        integrality_improved = all(final_integrality_rms .<
            BASELINE_FINAL_INTEGRALITY_RMS)
        generic.verify_frozen(parsed.campaign, entries)
        verify_source_identity(sources)
        receipt = merge(source_fields(sources), Dict{String,Any}(
            "schema_version" => 1,
            "status" => anchor_gate_passed ?
                "complete_passed" : "complete_rejected",
            "attempt_id" => Adapter.ATTEMPT_ID,
            "case_id" => case.case_id,
            "authenticated_identity" => true,
            "configuration" => CONFIGURATION,
            "capture" => CAPTURE,
            "hydrophone" => 1,
            "snr_db" => SNR_DB,
            "frame" => FRAME,
            "repeats" => REPEATS,
            "deterministic_output" => true,
            "truth_scored_only_after_raw_output_durable" => true,
            "julia_executable" => julia_executable,
            "julia_version" => string(VERSION),
            "outer_updates" => Adapter.OUTER_UPDATES,
            "lambda" => Adapter.LAMBDA,
            "beta" => Adapter.BETA,
            "rho" => Adapter.RHO,
            "decode_seconds" => times,
            "allocated_bytes" => allocations,
            "warmed_time_gate_seconds" => MAX_WARMED_SECONDS,
            "warmed_allocation_gate_bytes" => MAX_WARMED_ALLOCATED_BYTES,
            "warmed_time_gate_passed" => true,
            "warmed_allocation_gate_passed" => true,
            "anchor_gate_passed" => anchor_gate_passed,
            "anchor_max_payload_errors" => MAX_ANCHOR_PAYLOAD_ERRORS,
            "anchor_target_syndrome" => TARGET_ANCHOR_SYNDROME,
            "baseline_final_integrality_rms" =>
                BASELINE_FINAL_INTEGRALITY_RMS,
            "integrality_improved" => integrality_improved,
            "preflight_eligible" => false,
            "campaign_launch_authorized" => false,
            "payload_errors" => payload_errors,
            "syndrome" => syndromes,
            "known_bits_valid" => known_bits_valid,
            "crc_valid" => [record["crc_valid"] for record in records],
            "final_integrality_rms" => final_integrality_rms,
            "final_integrality_max" => final_integrality_max,
            "source_lock_sha256" =>
                campaign_record["provenance"]["frozen_lock_sha256"],
            "artifact_sha256" => artifact_hashes(staging, generic),
            "finished_utc" => string(now(UTC)),
        ))
        generic.save_toml(joinpath(staging, "receipt.toml"), receipt)
        ispath(parsed.out) && error("refusing to replace anchor output: $(parsed.out)")
        mv(staging, parsed.out)
        println("authenticated double-run anchor complete: $(parsed.out)")
        println("case=$(case.case_id) payload_errors=$(receipt["payload_errors"]) " *
                "syndrome=$(receipt["syndrome"]) " *
                "anchor_gate_passed=$(receipt["anchor_gate_passed"]) " *
                "seconds=$(receipt["decode_seconds"])")
        receipt
    catch
        if isdir(staging)
            generic.save_toml(joinpath(staging, "failure.toml"), Dict(
                "status" => "failed",
                "case_id" => case.case_id,
                "finished_utc" => string(now(UTC)),
            ))
        end
        rethrow()
    end
end

function main_loaded(parsed, campaign_record, worker, sources, julia_executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    entries = generic.source_lock_entries(parsed.campaign, campaign_record)
    generic.verify_frozen(parsed.campaign, entries)
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    generic.sha_file(reference_path) ==
        campaign_record["provenance"]["reference_index_sha256"] || error(
            "reference index changed")
    reference = generic.load_reference(reference_path)
    runtime = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"])
    modules = worker.load_modules(runtime, campaign_record["decoder"])
    sonique = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = generic.load_support_latest(sonique)
    Base.invokelatest(run_loaded, parsed, campaign_record, entries,
        reference, worker, modules, paper, sources, julia_executable)
    0
end

function main(args=ARGS)
    if !isempty(args) && args[1] == "--finalize-timed-anchor"
        return finalize_timed_anchor(args)
    end
    parsed = parse_args(args)
    julia_executable = verify_runtime()
    ispath(parsed.out) && error(
        "refusing to replace existing anchor output: $(parsed.out)")
    Adapter.sha_file(parsed.ls_source) ==
        Adapter.EXPECTED_LS_SOURCE_SHA256 || error(
            "least-squares source hash changed")
    sources = source_identity(parsed.ls_source)

    campaign_record = TOML.parsefile(joinpath(parsed.campaign, "campaign.toml"))
    campaign_record["attempt_id"] == "REBECCA-FAST-FULL-RED-CURVE-001" ||
        error("anchor requires the authenticated H1 fast-full campaign")
    Int(campaign_record["population"]["hydrophone"]) == 1 || error(
        "anchor requires hydrophone 1")
    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "anchor must use the frozen campaign environment")

    frozen_worker = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"], "experiments",
        "rebecca_fast_full_red_curve_001", "run_worker.jl")
    Base.include(@__MODULE__, frozen_worker)
    worker = Base.invokelatest(
        getfield, @__MODULE__, :RunRebeccaFastFullRedCurveWorker)
    Base.invokelatest(main_loaded, parsed, campaign_record, worker,
        sources, julia_executable)
end

end # module RunLSParityADMMRedH1Anchor

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunLSParityADMMRedH1Anchor.main())
end
