#!/usr/bin/env julia

module RunDARIAMinimalSearchProfile

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML

include("receiver_adapter.jl")
const Adapter = DARIAMinimalSearchAdapter

const DEFAULT_CASES = joinpath(@__DIR__, "cases.toml")
const CONFIGURATIONS = Dict(
    "p025" => "n1024-p025",
    "p05" => "n1024-p05",
    "p15" => "n1024-p15",
)
const SCAFFOLD_ATTEMPTS = Dict(
    1 => "REBECCA-FAST-FULL-RED-CURVE-001",
    2 => "REBECCA-FAST-FULL-RED-H2-CURVE-001",
    3 => "REBECCA-FAST-FULL-RED-H3-CURVE-001",
)
const IDENTITY_FIELDS = (
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256",
)
const REGISTERED_CONFIG_KEYS = Set((
    :beta,
    :expected_variance_weight,
    :frequency_weight,
    :lambda,
    :noise_subtraction,
    :rho,
    :temporal_weight,
))

sha_file(path) = bytes2hex(open(SHA.sha256, path))
sha_text(text) = bytes2hex(SHA.sha256(codeunits(text)))

function sync_written_file(io, path)
    flush(io)
    status = if Sys.iswindows()
        ccall((:_commit, "msvcrt"), Cint, (Cint,), fd(io))
    else
        ccall(:fsync, Cint, (Cint,), fd(io))
    end
    status == 0 || error("durable file sync failed for $path")
end

function save_toml(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        sync_written_file(io, path)
    end
end

function save_serialized(path, value)
    open(path, "w") do io
        serialize(io, value)
        sync_written_file(io, path)
    end
end

parse_bool(value::AbstractString) = lowercase(value) == "true" ? true :
    lowercase(value) == "false" ? false : error("invalid Boolean: $value")

function parse_finite(value, label)
    parsed = tryparse(Float64, value)
    parsed !== nothing && isfinite(parsed) || error("$label must be finite")
    parsed
end

function parse_positive_int(value, label)
    parsed = tryparse(Int, value)
    parsed !== nothing && parsed > 0 || error("$label must be a positive integer")
    parsed
end

function parse_args(args)
    single = Dict{String,String}()
    configs = String[]
    index = 1
    while index <= length(args)
        option = args[index]
        startswith(option, "--") || error("expected --option, got $option")
        index == length(args) && error("missing value for $option")
        key = option[3:end]
        value = args[index + 1]
        if key == "config"
            push!(configs, value)
        else
            key in (
                "campaign", "candidate-source", "source-sha256", "attempt-id",
                "profile", "cases", "out", "time-limit", "outer-updates",
                "bit-kkt-tolerance", "bit-max-sweeps",
                "channel-kkt-tolerance", "pilot", "capture", "snr-db",
                "frame", "repeats",
            ) || error("unsupported option --$key")
            haskey(single, key) && error("duplicate option --$key")
            single[key] = value
        end
        index += 2
    end
    required = ("campaign", "candidate-source", "source-sha256",
                "attempt-id", "out")
    all(haskey(single, key) for key in required) || error(
        "required: --campaign --candidate-source --source-sha256 " *
        "--attempt-id --out")
    isempty(configs) && error("provide at least one --config KEY=VALUE")

    config = Dict{Symbol,Float64}()
    for assignment in configs
        fields = split(assignment, '='; limit=2)
        length(fields) == 2 || error(
            "--config values must use KEY=VALUE: $assignment")
        key = Symbol(strip(fields[1]))
        isempty(String(key)) && error("empty --config key")
        haskey(config, key) && error("duplicate --config key $key")
        config[key] = parse_finite(strip(fields[2]), "--config $key")
    end
    Set(keys(config)) == REGISTERED_CONFIG_KEYS || error(
        "plain normalized-error config requires exactly seven registered " *
        "keys and must omit delta")

    source_sha256 = lowercase(single["source-sha256"])
    occursin(r"^[0-9a-f]{64}$", source_sha256) || error(
        "--source-sha256 must be a lowercase SHA-256")
    time_limit = parse_finite(get(single, "time-limit", "60"), "--time-limit")
    time_limit > 0 || error("--time-limit must be positive")
    outer_updates = parse_positive_int(
        get(single, "outer-updates", "50"), "--outer-updates")
    bit_kkt_tolerance = parse_finite(
        get(single, "bit-kkt-tolerance", "1e-8"), "--bit-kkt-tolerance")
    bit_kkt_tolerance >= 0 || error("--bit-kkt-tolerance must be nonnegative")
    bit_max_sweeps = parse_positive_int(
        get(single, "bit-max-sweeps", "50"), "--bit-max-sweeps")
    channel_kkt_tolerance = parse_finite(
        get(single, "channel-kkt-tolerance", "1e-10"),
        "--channel-kkt-tolerance")
    channel_kkt_tolerance >= 0 || error(
        "--channel-kkt-tolerance must be nonnegative")

    direct_keys = ("pilot", "capture", "snr-db", "frame")
    direct_count = count(key -> haskey(single, key), direct_keys)
    direct_count in (0, length(direct_keys)) || error(
        "direct selection requires --pilot --capture --snr-db --frame together")
    has_profile = haskey(single, "profile")
    has_profile != (direct_count == length(direct_keys)) || error(
        "choose exactly one of --profile or direct pilot/capture/SNR/frame")
    direct = if direct_count == 0
        nothing
    else
        pilot = single["pilot"]
        haskey(CONFIGURATIONS, pilot) || error(
            "--pilot must be one of $(join(sort(collect(keys(CONFIGURATIONS))), ", "))")
        capture = parse_positive_int(single["capture"], "--capture")
        capture in 1:4 || error("--capture must be 1, 2, 3, or 4")
        snr_db = parse_finite(single["snr-db"], "--snr-db")
        snr_db in 0.0:2.0:30.0 || error("--snr-db must be in 0:2:30")
        frame = parse_positive_int(single["frame"], "--frame")
        frame in 1:47 || error("--frame must be in 1:47")
        repeats = parse_positive_int(get(single, "repeats", "1"), "--repeats")
        (; pilot, capture, snr_db, frame, repeats)
    end
    direct === nothing && haskey(single, "repeats") && error(
        "--repeats is only valid with direct selection")

    campaign = realpath(abspath(single["campaign"]))
    candidate_source = realpath(abspath(single["candidate-source"]))
    cases = realpath(abspath(get(single, "cases", DEFAULT_CASES)))
    out = abspath(single["out"])
    isfile(candidate_source) || error("candidate source is not a file")
    isfile(cases) || error("cases registry is not a file")
    ispath(out) && error("refusing to replace existing output: $out")
    sha_file(candidate_source) == source_sha256 || error(
        "candidate source SHA does not match --source-sha256")
    isempty(strip(single["attempt-id"])) && error("--attempt-id must not be empty")
    profile = get(single, "profile", "direct")
    (; campaign, candidate_source, source_sha256,
       attempt_id=single["attempt-id"], profile, cases, out, time_limit,
       outer_updates, bit_kkt_tolerance, bit_max_sweeps,
       channel_kkt_tolerance, config, direct)
end

function verify_runtime()
    VERSION == v"1.12.6" || error("harness requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("harness requires one Julia thread")
    executable = realpath(joinpath(Sys.BINDIR, Base.julia_exename()))
    get(ENV, "DARIA_PORTABLE_RUN", "") == "1" || error(
        "portable harness must be launched by portable_runner.py")
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    )
        get(ENV, name, "") == "1" || error("$name must be 1")
    end
    get(ENV, "OMP_DYNAMIC", "") == "FALSE" || error(
        "OMP_DYNAMIC must be FALSE")
    get(ENV, "MKL_DYNAMIC", "") == "FALSE" || error(
        "MKL_DYNAMIC must be FALSE")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    executable
end

function source_identity(parsed)
    paths = Dict(
        "runner" => realpath(@__FILE__),
        "adapter" => realpath(joinpath(@__DIR__, "receiver_adapter.jl")),
        "cases" => parsed.cases,
        "candidate" => parsed.candidate_source,
    )
    Dict(name => Dict("path" => path, "sha256" => sha_file(path))
         for (name, path) in paths)
end

function verify_source_identity(expected)
    for (name, item) in expected
        path = String(item["path"])
        isfile(path) || error("$name source disappeared: $path")
        sha_file(path) == item["sha256"] || error("$name source changed: $path")
    end
    true
end

function normalized_config(config)
    Dict(String(key) => value for (key, value) in sort!(
        collect(config); by=pair -> String(first(pair))))
end

function direct_case(direct, hydrophone)
    snr = Int(direct.snr_db)
    case_id = "$(direct.pilot)-snr$(lpad(snr, 2, '0'))-" *
        "red$(direct.capture)-h$hydrophone-f$(lpad(direct.frame, 2, '0'))"
    Dict{String,Any}(
        "case_id" => case_id,
        "configuration" => CONFIGURATIONS[direct.pilot],
        "pilot_id" => direct.pilot,
        "capture" => direct.capture,
        "hydrophone" => hydrophone,
        "snr_db" => direct.snr_db,
        "frame" => direct.frame,
    )
end

function selected_cases(parsed, registry, hydrophone)
    Int(get(registry, "hydrophone", 0)) == hydrophone || error(
        "case registry hydrophone differs from the scaffold")
    all_cases = Dict(String(case["case_id"]) => case
                     for case in registry["cases"])
    if parsed.direct !== nothing
        case = direct_case(parsed.direct, hydrophone)
        return (profile=Dict{String,Any}(
                    "description" => "direct authenticated one-case run",
                    "repeats" => parsed.direct.repeats,
                    "require_deterministic_repeats" =>
                        parsed.direct.repeats > 1,
                    "max_warmed_seconds" => parsed.time_limit,
                    "max_warmed_allocated_bytes" => 6 * 1024^3,
                    "case_ids" => [case["case_id"]],
                ), cases=[case])
    end
    profiles = registry["profiles"]
    haskey(profiles, parsed.profile) || error(
        "unknown profile $(parsed.profile)")
    profile = profiles[parsed.profile]
    ids = String.(profile["case_ids"])
    length(unique(ids)) == length(ids) || error(
        "profile $(parsed.profile) repeats a case ID")
    cases = Dict{String,Any}[]
    for id in ids
        haskey(all_cases, id) || error("profile references unknown case $id")
        push!(cases, all_cases[id])
    end
    (; profile, cases)
end

function portable_old_daria_path(source, capture, hydrophone)
    root = get(ENV, "DARIA_REFERENCE_ROOT", "")
    isempty(root) && error(
        "DARIA_REFERENCE_ROOT is unset")
    portable = joinpath(root, "h$hydrophone", "red$capture.csv")
    isfile(portable) || error(
        "portable retained DARIA source is absent: $portable")
    realpath(portable)
end

function load_old_daria_tables(registry, captures)
    sources = registry["old_daria"]
    hydrophone = Int(registry["hydrophone"])
    result = Dict{Int,Any}()
    for capture in sort!(unique(Int.(captures)))
        key = "capture$capture"
        haskey(sources, key) || error("no retained DARIA source for Red $capture")
        source = sources[key]
        path = portable_old_daria_path(source, capture, hydrophone)
        expected_sha256 = String(source["sha256"])
        sha_file(path) == expected_sha256 || error(
            "retained DARIA frames file changed for Red $capture")
        lines = readlines(path)
        isempty(lines) && error("retained DARIA frames file is empty: $path")
        header = split(first(lines), ',')
        length(unique(header)) == length(header) || error(
            "duplicate retained DARIA CSV columns")
        rows = Dict{String,Tuple{Dict{String,String},String}}()
        for raw in Iterators.drop(lines, 1)
            fields = split(raw, ','; keepempty=true)
            length(fields) == length(header) || error(
                "malformed retained DARIA row in $path")
            row = Dict(header[index] => fields[index]
                       for index in eachindex(header))
            id = row["case_id"]
            haskey(rows, id) && error("duplicate retained DARIA case $id")
            rows[id] = (row, raw)
        end
        result[capture] = (;
            path,
            sha256=expected_sha256,
            attempt_id=String(source["attempt_id"]),
            rows,
        )
    end
    result
end

function expected_case_value(spec, key, parsed_value)
    haskey(spec, key) || return true
    spec[key] == parsed_value || error(
        "registered case expectation $key=$(spec[key]) differs from retained DARIA $parsed_value")
    true
end

function verify_old_daria_row(spec, case, table)
    case_id = String(spec["case_id"])
    haskey(table.rows, case_id) || error(
        "retained DARIA has no row for $case_id")
    row, raw = table.rows[case_id]
    row["attempt_id"] == table.attempt_id || error(
        "retained DARIA attempt identity changed at $case_id")
    row["receiver"] == "cajode" || error(
        "retained DARIA row is not the frozen CAJODE/DARIA receiver")
    row["case_id"] == case.case_id || error("retained DARIA case ID changed")
    parse(Int, row["fft_length"]) == 1024 || error("retained DARIA FFT changed")
    parse(Int, row["capture"]) == Int(spec["capture"]) || error(
        "retained DARIA capture changed")
    parse(Int, row["hydrophone"]) == Int(spec["hydrophone"]) || error(
        "retained DARIA hydrophone changed")
    parse(Int, row["frame"]) == Int(spec["frame"]) || error(
        "retained DARIA frame changed")
    parse(Float64, row["snr_db"]) == Float64(spec["snr_db"]) || error(
        "retained DARIA SNR changed")
    row["pilot_id"] == String(spec["pilot_id"]) || error(
        "retained DARIA pilot ratio changed")
    parse(Int, row["payload_seed"]) == Int(case.input_record["payload_seed"]) ||
        error("retained DARIA payload seed differs")
    parse(Int, row["noise_seed"]) == Int(case.input_record["noise_seed"]) ||
        error("retained DARIA noise seed differs")
    parse(Int, row["snapshot"]) == Int(case.input_record["snapshot"]) ||
        error("retained DARIA snapshot differs")
    for field in IDENTITY_FIELDS
        row[field] == String(case.input_record[field]) || error(
            "retained DARIA $field differs at $case_id")
    end
    parse_bool(row["acquisition_succeeded"]) || error(
        "retained DARIA acquisition failed at $case_id")
    parse_bool(row["returned_word"]) || error(
        "retained DARIA returned no word at $case_id")
    parse_bool(row["scored"]) || error(
        "retained DARIA row is unscored at $case_id")
    row["numerical_status"] == "passed" || error(
        "retained DARIA numerical status failed at $case_id")
    old = (;
        payload_errors=parse(Int, row["payload_errors"]),
        syndrome=parse(Int, row["syndrome"]),
        crc_valid=parse_bool(row["crc_valid"]),
        known_bits_valid=parse_bool(row["known_bits_valid"]),
        strict_packet_success=parse_bool(row["strict_packet_success"]),
        updates=parse(Int, row["updates"]),
        elapsed_seconds=parse(Float64, row["elapsed_seconds"]),
        returned_word_sha256=row["returned_word_sha256"],
    )
    old.known_bits_valid || error("retained DARIA fixed bits failed at $case_id")
    expected_case_value(spec, "old_daria_payload_errors", old.payload_errors)
    expected_case_value(spec, "old_daria_syndrome", old.syndrome)
    expected_case_value(spec, "old_daria_crc_valid", old.crc_valid)
    expected_case_value(spec, "old_daria_strict_packet_success",
                        old.strict_packet_success)
    (; old...,
       source_path=table.path,
       source_sha256=table.sha256,
       attempt_id=table.attempt_id,
       row_sha256=sha_text(raw),
       physical_hashes=Dict(field => row[field] for field in IDENTITY_FIELDS))
end

function old_daria_record(old)
    Dict{String,Any}(
        "attempt_id" => old.attempt_id,
        "source_path" => old.source_path,
        "source_sha256" => old.source_sha256,
        "row_sha256" => old.row_sha256,
        "payload_errors" => old.payload_errors,
        "syndrome" => old.syndrome,
        "crc_valid" => old.crc_valid,
        "known_bits_valid" => old.known_bits_valid,
        "strict_packet_success" => old.strict_packet_success,
        "updates" => old.updates,
        "elapsed_seconds" => old.elapsed_seconds,
        "returned_word_sha256" => old.returned_word_sha256,
        "physical_hashes" => old.physical_hashes,
    )
end

"""
The receiver's own front-end acquisition record for one reconstructed case.

It holds only what the two-chirp acquisition estimated from the received
packet (`timing_samples`, `time_scale`, `frequency_offset_hz`), the length of
that packet, and the configured frame geometry.  The injected noise power and
the transmitted payload are not part of it.
"""
function frontend_record(case, context)
    diagnostics = case.diagnostics
    geometry = context.geometry
    Bool(diagnostics.acquired) || error(
        "front-end record requested for a failed acquisition")
    Int(diagnostics.payload_samples) == Int(geometry.payload_samples) || error(
        "acquisition payload length differs from the frame geometry")
    Int(diagnostics.output_samples) == Int(geometry.packet_samples) || error(
        "acquisition output length differs from the frame geometry")
    (; input_samples=Int(diagnostics.input_samples),
       payload_start=Int(geometry.payload_start),
       payload_samples=Int(geometry.payload_samples),
       fs=Float64(geometry.fs),
       timing_samples=Float64(diagnostics.timing_samples),
       time_scale=Float64(diagnostics.time_scale),
       frequency_offset_hz=Float64(diagnostics.frequency_offset_hz))
end

function artifact_hashes(root, generic; excluded=("receipt.toml",))
    hashes = Dict{String,String}()
    for (directory, _, files) in walkdir(root), name in files
        relative = relpath(joinpath(directory, name), root)
        relative in excluded && continue
        hashes[relative] = generic.sha_file(joinpath(root, relative))
    end
    hashes
end

function deterministic_equal(left, right)
    for name in (:payload, :decoder_bits, :posterior, :terminal_channel,
                 :terminal_channel_llr, :status, :syndrome,
                 :known_bits_valid, :crc_valid, :numerical_valid,
                 :usable_output)
        getproperty(left, name) == getproperty(right, name) || error(
            "repeated candidate decode differs at $name")
    end
    left.trace.initialization_bits_sha256 ==
        right.trace.initialization_bits_sha256 || error(
            "repeated candidate decode differs at initialization")
    left.trace.selected_candidate == right.trace.selected_candidate || error(
        "repeated candidate decode differs at CFO selection")
    left.trace.updates == right.trace.updates || error(
        "repeated candidate decode differs in its scientific update trace")
    true
end

function write_repeat(case_root, repeat, outcome, timed, case, context,
                      generic, old)
    root = joinpath(case_root, "repeat-$repeat")
    mkpath(root)
    trace_path = joinpath(root, "trace.bin")
    payload_path = joinpath(root, "payload.bin")
    decoder_bits_path = joinpath(root, "decoder-bits.bin")
    posterior_path = joinpath(root, "posterior.bin")
    terminal_channel_path = joinpath(root, "terminal-channel.bin")
    save_serialized(trace_path, outcome.trace)
    save_serialized(payload_path, outcome.payload)
    save_serialized(decoder_bits_path, outcome.decoder_bits)
    save_serialized(posterior_path, outcome.posterior)
    save_serialized(terminal_channel_path, outcome.terminal_channel)

    # These artifacts are fsync-complete before any comparison with truth.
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
            "durable-word syndrome differs from returned diagnostics")
    independent_known_bits_valid == outcome.known_bits_valid ==
        durable_trace.independently_recomputed_known_bits_valid || error(
            "durable-word fixed-bit check differs from returned diagnostics")
    independent_crc_valid == outcome.crc_valid ==
        durable_trace.independently_recomputed_crc_valid || error(
            "durable-word CRC differs from returned diagnostics")

    # This is the first truth comparison.
    payload_returned = length(outcome.payload) == length(case.bits)
    payload_errors = payload_returned ?
        count(outcome.payload .!= case.bits) : -1
    candidate_strict = outcome.syndrome == 0 && outcome.known_bits_valid &&
        outcome.crc_valid
    performance_gate = payload_returned &&
        payload_errors <= old.payload_errors &&
        outcome.syndrome <= old.syndrome &&
        (!old.strict_packet_success || candidate_strict)
    correctness_gate = outcome.numerical_valid && outcome.usable_output &&
        outcome.known_bits_valid
    gate_passed = performance_gate && correctness_gate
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
        "decoder_bits_output_sha256" => generic.sha_bits(durable_word),
        "independently_recomputed_syndrome" => independent_syndrome,
        "independently_recomputed_known_bits_valid" =>
            independent_known_bits_valid,
        "independently_recomputed_crc_valid" => independent_crc_valid,
        "status" => string(outcome.status),
        "syndrome" => outcome.syndrome,
        "known_bits_valid" => outcome.known_bits_valid,
        "crc_valid" => outcome.crc_valid,
        "certificate_valid" => outcome.certificate_valid,
        "candidate_strict_packet_success" => candidate_strict,
        "numerical_valid" => outcome.numerical_valid,
        "usable_output" => outcome.usable_output,
        "correctness_gate_passed" => correctness_gate,
        "performance_gate_passed" => performance_gate,
        "old_daria_gate_passed" => gate_passed,
        "old_daria_payload_errors" => old.payload_errors,
        "old_daria_syndrome" => old.syndrome,
        "old_daria_strict_packet_success" => old.strict_packet_success,
        "decode_boundary_seconds" => timed.time,
        "solver_seconds" => Float64(outcome.trace.solve_seconds),
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "trace_sha256" => generic.sha_file(trace_path),
        "payload_artifact_sha256" => generic.sha_file(payload_path),
        "decoder_bits_artifact_sha256" =>
            generic.sha_file(decoder_bits_path),
        "posterior_artifact_sha256" => generic.sha_file(posterior_path),
        "terminal_channel_artifact_sha256" =>
            generic.sha_file(terminal_channel_path),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(root, "result.toml"), record)
    save_toml(joinpath(root, "completion.toml"), Dict{String,Any}(
        "schema_version" => 1,
        "case_id" => case.case_id,
        "repeat" => repeat,
        "status" => "complete",
        "atomic_complete" => true,
        "artifact_sha256" => Dict(
            name => generic.sha_file(joinpath(root, name))
            for name in (
                "trace.bin", "payload.bin", "decoder-bits.bin",
                "posterior.bin", "terminal-channel.bin", "result.toml")
        ),
        "finished_utc" => string(now(UTC)),
    ))
    record
end

function warm_unscored_case(staging, spec, parsed, worker, modules, paper,
                            campaign_record, reference, entries, contexts,
                            captures, generic, sources)
    configuration = String(spec["configuration"])
    context = get!(contexts, configuration) do
        worker.configuration_context(
            parsed.campaign, campaign_record, modules, paper, configuration)
    end
    capture_id = Int(spec["capture"])
    capture = get!(captures, (configuration, capture_id)) do
        worker.capture_context(
            campaign_record, modules, paper, context, capture_id)
    end
    case = worker.reconstruct_frame(
        modules, paper, context, capture, reference,
        Float64(spec["snr_db"]), Int(spec["frame"]))
    case.case_id == String(spec["case_id"]) || error(
        "warm-up reconstructed the wrong authenticated case")
    root = joinpath(staging, "unscored-compilation-warmup")
    mkpath(root)
    save_toml(joinpath(root, "input.toml"), merge(
        copy(case.input_record), Dict{String,Any}(
            "kind" => "authenticated compilation warm-up",
            "truth_scored" => false,
            "scientific_gate" => false,
            "candidate_source_sha256" => parsed.source_sha256,
            "candidate_config" => normalized_config(parsed.config))))
    save_serialized(joinpath(root, "lfm_trace.bin"), case.diagnostics)
    receiver_profile = Adapter.ReceiverProfile(
        attempt_id=parsed.attempt_id,
        source_sha256=parsed.source_sha256,
        config=parsed.config,
        outer_updates=parsed.outer_updates,
        bit_kkt_tolerance=parsed.bit_kkt_tolerance,
        bit_max_sweeps=parsed.bit_max_sweeps,
        channel_kkt_tolerance=parsed.channel_kkt_tolerance,
    )
    waveform = copy(case.waveform)
    before = copy(waveform)
    outcome = timed = nothing
    failure = ""
    try
        GC.gc(true)
        timed = @timed Base.invokelatest(
            Adapter.decode_prepared,
            modules.candidate.CAJODE.CoordinateADMM,
            parsed.candidate_source,
            context.plan,
            waveform;
            profile=receiver_profile,
            noise_power=case.noise_power,
            time_limit=parsed.time_limit,
            frontend=frontend_record(case, context),
        )
        outcome = timed.value
        waveform == before || error("warm-up modified authenticated input")
        for (name, value) in (
            "trace.bin" => outcome.trace,
            "payload.bin" => outcome.payload,
            "decoder-bits.bin" => outcome.decoder_bits,
            "posterior.bin" => outcome.posterior,
            "terminal-channel.bin" => outcome.terminal_channel,
        )
            save_serialized(joinpath(root, name), value)
        end
    catch error_value
        failure = sprint(showerror, error_value, catch_backtrace())
    end
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "persistent plan retained unscored warm-up state")
    generic.verify_frozen(parsed.campaign, entries)
    verify_source_identity(sources)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "kind" => "authenticated compilation warm-up",
        "case_id" => case.case_id,
        "truth_scored" => false,
        "scientific_gate" => false,
        "returned" => outcome !== nothing,
        "failure" => failure,
        "decode_boundary_seconds" => timed === nothing ? -1.0 : timed.time,
        "solver_seconds" => timed === nothing ? -1.0 :
            Float64(outcome.trace.solve_seconds),
        "compile_seconds" => timed === nothing ? -1.0 : timed.compile_time,
        "allocated_bytes" => timed === nothing ? -1 : timed.bytes,
        "artifact_sha256" => artifact_hashes(
            root, generic; excluded=("receipt.toml",)),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(root, "receipt.toml"), receipt)
    receipt
end

function run_case(staging, spec, repeats, deterministic_required, parsed,
                  profile, worker, modules, paper, campaign_record, reference,
                  entries, contexts, captures, tables, generic, sources)
    configuration = String(spec["configuration"])
    context = get!(contexts, configuration) do
        worker.configuration_context(
            parsed.campaign, campaign_record, modules, paper, configuration)
    end
    context.pilot == String(spec["pilot_id"]) || error(
        "prepared pilot ratio differs for $(spec["case_id"])")
    capture_id = Int(spec["capture"])
    capture = get!(captures, (configuration, capture_id)) do
        worker.capture_context(
            campaign_record, modules, paper, context, capture_id)
    end
    case = worker.reconstruct_frame(
        modules, paper, context, capture, reference,
        Float64(spec["snr_db"]), Int(spec["frame"]))
    case.case_id == String(spec["case_id"]) || error(
        "reconstructed case identity changed: $(case.case_id)")
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "prepared plan retained dynamic state")
    old = verify_old_daria_row(spec, case, tables[capture_id])

    case_root = joinpath(staging, "cases", case.case_id)
    mkpath(case_root)
    input_record = merge(copy(case.input_record), Dict{String,Any}(
        "attempt_id" => parsed.attempt_id,
        "candidate_source" => parsed.candidate_source,
        "candidate_source_sha256" => parsed.source_sha256,
        "candidate_config" => normalized_config(parsed.config),
        "outer_updates" => parsed.outer_updates,
        "bit_kkt_tolerance" => parsed.bit_kkt_tolerance,
        "bit_max_sweeps" => parsed.bit_max_sweeps,
        "channel_kkt_tolerance" => parsed.channel_kkt_tolerance,
        "repeats" => repeats,
        "truth_scored_before_decode" => false,
        "old_daria" => old_daria_record(old),
    ))
    save_toml(joinpath(case_root, "input.toml"), input_record)
    save_serialized(joinpath(case_root, "lfm_trace.bin"),
        case.diagnostics)

    receiver_profile = Adapter.ReceiverProfile(
        attempt_id=parsed.attempt_id,
        source_sha256=parsed.source_sha256,
        config=parsed.config,
        outer_updates=parsed.outer_updates,
        bit_kkt_tolerance=parsed.bit_kkt_tolerance,
        bit_max_sweeps=parsed.bit_max_sweeps,
        channel_kkt_tolerance=parsed.channel_kkt_tolerance,
    )
    coordinate = modules.candidate.CAJODE.CoordinateADMM
    outcomes = Any[]
    records = Dict{String,Any}[]
    for repeat in 1:repeats
        waveform = copy(case.waveform)
        before = copy(waveform)
        GC.gc(true)
        timed = @timed Base.invokelatest(
            Adapter.decode_prepared,
            coordinate,
            parsed.candidate_source,
            context.plan,
            waveform;
            profile=receiver_profile,
            noise_power=case.noise_power,
            time_limit=parsed.time_limit,
            frontend=frontend_record(case, context),
        )
        waveform == before || error(
            "candidate changed authenticated input at $(case.case_id)")
        outcome = timed.value
        isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
            "candidate retained dynamic plan state at $(case.case_id)")
        push!(outcomes, outcome)
        push!(records, write_repeat(
            case_root, repeat, outcome, timed, case, context, generic, old))
    end
    if deterministic_required
        repeats >= 2 || error("deterministic profile requires at least two repeats")
        for repeat in 2:repeats
            deterministic_equal(outcomes[1], outcomes[repeat])
        end
    end
    warmed_index = repeats >= 2 ? repeats : 1
    warmed = records[warmed_index]
    # The scientific resource bound applies to the solver.  Keep the outer
    # boundary and compilation measurements for diagnosis, but do not mistake
    # Julia startup/dispatch compilation for solver time.
    resource_gate = Float64(warmed["solver_seconds"]) <=
        Float64(profile["max_warmed_seconds"]) &&
        Int(warmed["allocated_bytes"]) <=
            Int(profile["max_warmed_allocated_bytes"])
    # Anchor and screen select only for execution integrity.  Old-DARIA error,
    # syndrome, and strict-success comparisons remain durable diagnostics but
    # cannot stop this hydrophone-transfer campaign.
    integrity_gate = all(Bool(record["correctness_gate_passed"])
                         for record in records) && resource_gate
    old_daria_diagnostic_passed = all(
        Bool(record["old_daria_gate_passed"]) for record in records)
    generic.verify_frozen(parsed.campaign, entries)
    verify_source_identity(sources)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "status" => integrity_gate ? "complete_passed" : "complete_rejected",
        "attempt_id" => parsed.attempt_id,
        "profile" => parsed.profile,
        "case_id" => case.case_id,
        "authenticated_identity" => true,
        "old_daria_reference_authentic" => true,
        "old_daria" => old_daria_record(old),
        "repeats" => repeats,
        "deterministic_output" => deterministic_required,
        "truth_scored_only_after_raw_output_durable" => true,
        "payload_errors" => [record["payload_errors"] for record in records],
        "syndrome" => [record["syndrome"] for record in records],
        "crc_valid" => [record["crc_valid"] for record in records],
        "known_bits_valid" =>
            [record["known_bits_valid"] for record in records],
        "decode_boundary_seconds" =>
            [record["decode_boundary_seconds"] for record in records],
        "solver_seconds" => [record["solver_seconds"] for record in records],
        "compile_seconds" => [record["compile_seconds"] for record in records],
        "allocated_bytes" => [record["allocated_bytes"] for record in records],
        "old_daria_gate_passed" => old_daria_diagnostic_passed,
        "old_daria_performance_diagnostic_only" => true,
        "integrity_gate_passed" => integrity_gate,
        "resource_gate_passed" => resource_gate,
        "case_gate_passed" => integrity_gate,
        "campaign_launch_authorized" => false,
        "artifact_sha256" => artifact_hashes(case_root, generic),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(case_root, "receipt.toml"), receipt)
    receipt
end

function run_loaded(parsed, campaign_record, worker, modules, paper,
                    entries, reference, registry, selection, sources,
                    julia_executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    cases = selection.cases
    profile = selection.profile
    repeats = Int(profile["repeats"])
    deterministic_required = Bool(profile["require_deterministic_repeats"])
    tables = load_old_daria_tables(
        registry, [Int(spec["capture"]) for spec in cases])
    registered_ids = String[String(spec["case_id"]) for spec in cases]

    mkpath(dirname(parsed.out))
    staging = parsed.out * ".staging-$(getpid())-$(time_ns())"
    ispath(staging) && error("staging path exists: $staging")
    mkpath(staging)
    save_toml(joinpath(staging, "manifest.toml"), Dict{String,Any}(
        "schema_version" => 1,
        "status" => "running",
        "attempt_id" => parsed.attempt_id,
        "profile" => parsed.profile,
        "description" => String(profile["description"]),
        "registered_case_ids" => registered_ids,
        "stop_after_first_failed_case" => parsed.profile == "screen5",
        "performance_diagnostic_only" => true,
        "candidate_source" => parsed.candidate_source,
        "candidate_source_sha256" => parsed.source_sha256,
        "candidate_config" => normalized_config(parsed.config),
        "outer_updates" => parsed.outer_updates,
        "bit_kkt_tolerance" => parsed.bit_kkt_tolerance,
        "bit_max_sweeps" => parsed.bit_max_sweeps,
        "channel_kkt_tolerance" => parsed.channel_kkt_tolerance,
        "campaign_scaffold" => parsed.campaign,
        "campaign_scaffold_attempt_id" => campaign_record["attempt_id"],
        "hydrophone" => Int(campaign_record["population"]["hydrophone"]),
        "frozen_source_lock_sha256" =>
            campaign_record["provenance"]["frozen_lock_sha256"],
        "reference_index_sha256" =>
            campaign_record["provenance"]["reference_index_sha256"],
        "julia_executable" => julia_executable,
        "julia_version" => string(VERSION),
        "threads" => Dict("julia" => Threads.nthreads(), "blas" => 1,
                          "fftw" => 1),
        "sources" => sources,
        "started_utc" => string(now(UTC)),
    ))

    contexts = Dict{String,Any}()
    captures = Dict{Tuple{String,Int},Any}()
    receipts = Dict{String,Any}[]
    stopped_after_case = ""
    try
        warmup = parsed.profile == "screen5" ? warm_unscored_case(
            staging, first(cases), parsed, worker, modules, paper,
            campaign_record, reference, entries, contexts, captures,
            generic, sources) : nothing
        for spec in cases
            receipt = run_case(
                staging, spec, repeats, deterministic_required, parsed,
                profile, worker, modules, paper, campaign_record, reference,
                entries, contexts, captures, tables, generic, sources)
            push!(receipts, receipt)
            if parsed.profile == "screen5" &&
                    !Bool(receipt["case_gate_passed"])
                stopped_after_case = String(spec["case_id"])
                break
            end
        end
        verify_source_identity(sources)
        generic.verify_frozen(parsed.campaign, entries)
        for table in values(tables)
            sha_file(table.path) == table.sha256 || error(
                "retained DARIA frames file changed during the run")
        end
        completed_ids = String[String(receipt["case_id"])
                               for receipt in receipts]
        remaining_ids = registered_ids[length(completed_ids) + 1:end]
        profile_gate = length(receipts) == length(cases) &&
            all(Bool(receipt["case_gate_passed"]) for receipt in receipts)
        old_daria_diagnostic_passed = length(receipts) == length(cases) &&
            all(Bool(receipt["old_daria_gate_passed"])
                for receipt in receipts)
        status = profile_gate ? "complete_passed" : "complete_rejected"
        completion = Dict{String,Any}(
            "schema_version" => 1,
            "status" => status,
            "attempt_id" => parsed.attempt_id,
            "profile" => parsed.profile,
            "hydrophone" => Int(campaign_record["population"]["hydrophone"]),
            "registered_case_ids" => registered_ids,
            "completed_case_ids" => completed_ids,
            "not_run_after_registered_stop" => remaining_ids,
            "stopped_after_case" => stopped_after_case,
            "stop_after_first_failed_case" => parsed.profile == "screen5",
            "old_daria_reference_authentic" => true,
            "profile_gate_passed" => profile_gate,
            "performance_diagnostic_only" => true,
            "old_daria_performance_diagnostic_passed" =>
                old_daria_diagnostic_passed,
            "screen_eligible" => parsed.profile == "anchor" && profile_gate,
            "campaign_launch_eligible" =>
                parsed.profile == "screen5" && profile_gate,
            "campaign_launch_authorized" =>
                parsed.profile == "screen5" && profile_gate,
            "unscored_compilation_warmup_returned" =>
                warmup === nothing ? false : Bool(warmup["returned"]),
            "candidate_source" => parsed.candidate_source,
            "candidate_source_sha256" => parsed.source_sha256,
            "candidate_config" => normalized_config(parsed.config),
            "source_identity_verified_after_run" => true,
            "frozen_scaffold_verified_after_run" => true,
            "case_receipt_sha256" => Dict(
                id => generic.sha_file(joinpath(
                    staging, "cases", id, "receipt.toml"))
                for id in completed_ids),
            "artifact_sha256" => artifact_hashes(
                staging, generic; excluded=("completion.toml",)),
            "finished_utc" => string(now(UTC)),
        )
        save_toml(joinpath(staging, "completion.toml"), completion)
        ispath(parsed.out) && error("refusing to replace output: $(parsed.out)")
        mv(staging, parsed.out)
        println("authenticated $(parsed.profile) profile $status: $(parsed.out)")
        println("completed=$(join(completed_ids, ','))")
        isempty(remaining_ids) || println(
            "not_run_after_registered_stop=$(join(remaining_ids, ','))")
        profile_gate ? 0 : 2
    catch error_value
        if isdir(staging)
            save_toml(joinpath(staging, "failure.toml"), Dict(
                "status" => "failed",
                "attempt_id" => parsed.attempt_id,
                "profile" => parsed.profile,
                "error" => sprint(showerror, error_value, catch_backtrace()),
                "finished_utc" => string(now(UTC)),
            ))
        end
        rethrow()
    end
end

function main_loaded(parsed, campaign_record, worker, registry, selection,
                     sources, julia_executable)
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
    Base.invokelatest(run_loaded, parsed, campaign_record, worker, modules,
        paper, entries, reference, registry, selection, sources,
        julia_executable)
end

function main(args=ARGS)
    parsed = parse_args(args)
    julia_executable = verify_runtime()
    campaign_record = TOML.parsefile(joinpath(parsed.campaign, "campaign.toml"))
    data_root = get(ENV, "DARIA_DATA_ROOT", "")
    isempty(data_root) && error("DARIA_DATA_ROOT is unset")
    isdir(data_root) || error("DARIA_DATA_ROOT is not a directory: $data_root")
    campaign_record["paths"]["data_root"] = realpath(data_root)
    hydrophone = Int(campaign_record["population"]["hydrophone"])
    haskey(SCAFFOLD_ATTEMPTS, hydrophone) || error(
        "unsupported scaffold hydrophone $hydrophone")
    campaign_record["attempt_id"] == SCAFFOLD_ATTEMPTS[hydrophone] || error(
        "scaffold attempt identity differs for hydrophone $hydrophone")
    registry = TOML.parsefile(parsed.cases)
    Int(registry["schema_version"]) == 1 || error(
        "unsupported cases registry schema")
    selection = selected_cases(parsed, registry, hydrophone)
    sources = source_identity(parsed)
    sources["candidate"]["sha256"] == parsed.source_sha256 || error(
        "candidate source identity differs from CLI")

    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "harness must use the frozen campaign environment")
    frozen_worker = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"], "experiments",
        "rebecca_fast_full_red_curve_001", "run_worker.jl")
    Base.include(@__MODULE__, frozen_worker)
    worker = Base.invokelatest(
        getfield, @__MODULE__, :RunRebeccaFastFullRedCurveWorker)
    Base.invokelatest(main_loaded, parsed, campaign_record, worker,
        registry, selection, sources, julia_executable)
end

end # module RunDARIAMinimalSearchProfile

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunDARIAMinimalSearchProfile.main())
end
