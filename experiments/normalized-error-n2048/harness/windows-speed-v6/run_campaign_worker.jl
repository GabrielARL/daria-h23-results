#!/usr/bin/env julia

module RunDARIAMinimalSearchCampaignWorker

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML

include("receiver_adapter.jl")
const Adapter = DARIAMinimalSearchAdapter

const EXPECTED_CASES = 9_024
const CASES_PER_CHUNK = 188
const EXPECTED_CHUNKS = 48
const SCAFFOLD_ATTEMPTS = Dict(
    1 => "REBECCA-FAST-FULL-RED-CURVE-001",
    2 => "REBECCA-FAST-FULL-RED-H2-CURVE-001",
    3 => "REBECCA-FAST-FULL-RED-H3-CURVE-001",
)
const CONFIGURATIONS = ("n2048-p025", "n2048-p05", "n2048-p15")
const SNRS = Float64.(0:2:30)
const CAPTURES = 1:4
const FRAMES = 1:47
const ARTIFACTS = (
    "input.toml", "lfm_trace.bin", "trace.bin", "payload.bin",
    "decoder-bits.bin", "posterior.bin", "terminal-channel.bin",
    "result.toml",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))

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

function parse_finite(text, label)
    value = tryparse(Float64, text)
    value !== nothing && isfinite(value) || error("$label must be finite")
    value
end

function parse_positive_int(text, label)
    value = tryparse(Int, text)
    value !== nothing && value > 0 || error("$label must be a positive integer")
    value
end

function parse_args(args)
    single = Dict{String,String}()
    assignments = String[]
    index = 1
    while index <= length(args)
        option = args[index]
        startswith(option, "--") || error("expected --option, got $option")
        index < length(args) || error("missing value for $option")
        key = option[3:end]
        value = args[index + 1]
        if key == "config"
            push!(assignments, value)
        else
            key in (
                "campaign", "scaffold", "candidate-source", "source-sha256",
                "attempt-id", "ordinal-start", "ordinal-stop", "chunk-label",
                "worker-index", "time-limit", "outer-updates",
                "bit-kkt-tolerance", "bit-max-sweeps",
                "channel-kkt-tolerance", "rss-limit-mib",
            ) || error("unsupported option --$key")
            haskey(single, key) && error("duplicate option --$key")
            single[key] = value
        end
        index += 2
    end
    for key in (
        "campaign", "scaffold", "candidate-source", "source-sha256",
        "attempt-id", "ordinal-start", "ordinal-stop", "chunk-label",
        "worker-index",
    )
        haskey(single, key) || error("missing required --$key")
    end
    isempty(assignments) && error("provide at least one --config KEY=VALUE")
    config = Dict{Symbol,Float64}()
    for assignment in assignments
        fields = split(assignment, '='; limit=2)
        length(fields) == 2 || error("invalid --config $assignment")
        name = Symbol(strip(fields[1]))
        isempty(String(name)) && error("empty --config key")
        haskey(config, name) && error("duplicate --config key $name")
        config[name] = parse_finite(strip(fields[2]), "--config $name")
    end
    start = parse_positive_int(single["ordinal-start"], "--ordinal-start")
    stop = parse_positive_int(single["ordinal-stop"], "--ordinal-stop")
    1 <= start <= stop <= EXPECTED_CASES || error(
        "ordinal range must lie inside 1:$EXPECTED_CASES")
    mod(start - 1, CASES_PER_CHUNK) == 0 || error(
        "chunk start must lie on the registered $CASES_PER_CHUNK-case boundary")
    stop - start + 1 == CASES_PER_CHUNK || error(
        "chunk must contain exactly $CASES_PER_CHUNK cases")
    worker = parse_positive_int(single["worker-index"], "--worker-index")
    worker >= 1 || error("worker index must be positive")
    label = single["chunk-label"]
    occursin(r"^[a-z0-9][a-z0-9._-]*$", label) || error(
        "chunk label contains unsupported characters")
    expected_label = "ordinal-$(lpad(start, 4, '0'))-$(lpad(stop, 4, '0'))"
    label == expected_label || error(
        "chunk label must be canonical: $expected_label")
    source_sha256 = lowercase(single["source-sha256"])
    occursin(r"^[0-9a-f]{64}$", source_sha256) || error(
        "--source-sha256 must be a lowercase SHA-256")
    campaign = realpath(abspath(single["campaign"]))
    scaffold = realpath(abspath(single["scaffold"]))
    source = realpath(abspath(single["candidate-source"]))
    isfile(source) || error("candidate source is absent")
    sha_file(source) == source_sha256 || error("candidate source hash changed")
    (; campaign, scaffold, candidate_source=source, source_sha256,
       attempt_id=single["attempt-id"], ordinal_start=start,
       ordinal_stop=stop, chunk_label=label, worker,
       time_limit=parse_finite(get(single, "time-limit", "60"), "--time-limit"),
       outer_updates=parse_positive_int(
           get(single, "outer-updates", "50"), "--outer-updates"),
       bit_kkt_tolerance=parse_finite(
           get(single, "bit-kkt-tolerance", "1e-8"), "--bit-kkt-tolerance"),
       bit_max_sweeps=parse_positive_int(
           get(single, "bit-max-sweeps", "50"), "--bit-max-sweeps"),
       channel_kkt_tolerance=parse_finite(
           get(single, "channel-kkt-tolerance", "1e-10"),
           "--channel-kkt-tolerance"),
       rss_limit_mib=parse_positive_int(
           get(single, "rss-limit-mib", "4600"), "--rss-limit-mib"),
       config)
end

function normalized_config(config)
    Dict(String(name) => value for (name, value) in
         sort!(collect(config); by=pair -> String(first(pair))))
end

function verify_runtime()
    VERSION == v"1.12.6" || error("campaign requires Julia 1.12.6")
    Threads.nthreads() == parse(Int, get(ENV, "JULIA_NUM_THREADS", "0")) ||
        error("compute thread count differs from launcher")
    get(ENV, "DARIA_PORTABLE_RUN", "") == "1" || error(
        "portable campaign worker must be launched by portable_runner.py")
    for name in (
        "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    )
        get(ENV, name, "") == "1" || error("$name must be 1")
    end
    get(ENV, "OMP_DYNAMIC", "") == "FALSE" || error("OMP_DYNAMIC must be FALSE")
    get(ENV, "MKL_DYNAMIC", "") == "FALSE" || error("MKL_DYNAMIC must be FALSE")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
end

function decode_ordinal(ordinal)
    remainder = ordinal - 1
    frame = mod(remainder, 47) + 1
    remainder = div(remainder, 47)
    snr_index = mod(remainder, 16) + 1
    remainder = div(remainder, 16)
    capture = mod(remainder, 4) + 1
    configuration_index = div(remainder, 4) + 1
    configuration_index in eachindex(CONFIGURATIONS) || error("invalid ordinal")
    (; ordinal, frame, snr_index, snr=SNRS[snr_index], capture,
       configuration_index,
       configuration=CONFIGURATIONS[configuration_index])
end

function case_directory(campaign, pilot, capture, hydrophone, snr, frame)
    joinpath(campaign, "cases", pilot, "red$capture", "h$hydrophone",
        "s$(lpad(Int(round(snr)), 2, '0'))", "f$(lpad(frame, 2, '0'))")
end

function completion_valid(root, case_id)
    completion_path = joinpath(root, "completion.toml")
    isfile(completion_path) || return false
    completion = try TOML.parsefile(completion_path) catch; return false end
    get(completion, "atomic_complete", false) === true || return false
    get(completion, "case_id", "") == case_id || return false
    hashes = get(completion, "artifact_sha256", Dict{String,Any}())
    Set(String.(keys(hashes))) == Set(ARTIFACTS) || return false
    all(isfile(joinpath(root, name)) && sha_file(joinpath(root, name)) == hash
        for (name, hash) in hashes) || return false
    input = try TOML.parsefile(joinpath(root, "input.toml")) catch; return false end
    result = try TOML.parsefile(joinpath(root, "result.toml")) catch; return false end
    get(input, "case_id", "") == case_id || return false
    get(input, "reference_match", false) === true || return false
    get(result, "case_id", "") == case_id || return false
    true
end

function rss_mib()
    # Sys.maxrss() is available on Windows and Linux.  A peak-RSS bound is
    # conservative: after the limit is crossed, the current chunk resumes in
    # a fresh process while all completed atomic cases remain valid.
    Sys.maxrss() / 1024^2
end

function validate_manifest(parsed)
    path = joinpath(parsed.campaign, "campaign.toml")
    manifest = TOML.parsefile(path)
    manifest["schema_version"] == 1 || error("unsupported campaign schema")
    manifest["status"] == "prepared" || error("campaign is not prepared")
    manifest["attempt_id"] == parsed.attempt_id || error("attempt ID changed")
    hydrophone = Int(manifest["population"]["hydrophone"])
    hydrophone in keys(SCAFFOLD_ATTEMPTS) || error(
        "unsupported campaign hydrophone $hydrophone")
    realpath(manifest["scaffold"]["path"]) == parsed.scaffold || error("scaffold path changed")
    realpath(manifest["candidate"]["path"]) == parsed.candidate_source || error(
        "candidate path changed")
    manifest["candidate"]["sha256"] == parsed.source_sha256 || error(
        "candidate hash changed")
    manifest["candidate"]["config"] == normalized_config(parsed.config) || error(
        "candidate Config changed")
    manifest["candidate"]["outer_updates"] == parsed.outer_updates || error(
        "outer-update schedule changed")
    manifest["candidate"]["time_limit_seconds"] == parsed.time_limit || error(
        "post-return time-limit classification changed")
    manifest["candidate"]["bit_kkt_tolerance"] == parsed.bit_kkt_tolerance ||
        error("bit KKT tolerance changed")
    manifest["candidate"]["bit_max_sweeps"] == parsed.bit_max_sweeps || error(
        "bit sweep budget changed")
    manifest["candidate"]["channel_kkt_tolerance"] ==
        parsed.channel_kkt_tolerance || error("channel KKT tolerance changed")
    execution = manifest["execution"]
    execution["cases_per_chunk"] == CASES_PER_CHUNK || error(
        "registered chunk size changed")
    manifest["windows_port"]["profile"] == "windows-speed-v6" || error(
        "expected Windows offline execution profile")
    memory = manifest["windows_port"]
    memory["case_lanes"] == Threads.nthreads() == parse(Int, get(ENV, "DARIA_CASE_LANES", "0")) ||
        error("case lanes differ from the prepared execution profile")
    memory["kernel_threads"] == parse(Int, get(ENV, "DARIA_KERNEL_THREADS", "0")) == 1 ||
        error("case-parallel workers require serial inner kernels")
    expected_threads = parsed.ordinal_start == 1 ? memory["smoke_compute_threads"] : memory["compute_threads"]
    parse(Int, first(split(expected_threads, ','))) == Threads.nthreads() ||
        error("compute threads differ from the prepared execution profile")
    memory["heap_hint_mib"] * 1024^2 == Base.JLOptions().heap_size_hint ||
        error("heap hint differs from the prepared memory profile")
    memory["gc_every_cases"] == parse(Int, get(ENV, "DARIA_GC_EVERY_CASES", "0")) ||
        error("collection interval differs from the prepared memory profile")
    memory["gc_threads"] == get(ENV, "JULIA_NUM_GC_THREADS", "") ||
        error("GC threads differ from the prepared memory profile")
    Threads.nthreads(:interactive) == 0 || error("interactive thread pool must be disabled")
    execution["initial_workers"] == execution["maximum_workers"] || error(
        "worker count differs from the prepared Windows profile")
    execution["maximum_workers"] >= 1 || error("invalid worker count")
    execution["second_worker_min_available_mib"] == 0 || error(
        "registered worker threshold changed")
    parsed.worker <= execution["maximum_workers"] || error(
        "worker index exceeds the registered physical-core policy")
    execution["expected_chunks"] == EXPECTED_CHUNKS || error(
        "registered chunk count changed")
    execution["chunks_per_pilot_capture"] == 4 || error(
        "registered chunk alignment changed")
    manifest["screen"]["campaign_launch_authorized"] === true || error(
        "screen receipt did not authorize campaign launch")
    manifest["anchor"]["anchor_gate_passed"] === true || error(
        "anchor receipt did not authorize the screen")
    for gate in ("anchor", "screen")
        receipt = realpath(String(manifest[gate]["path"]))
        sha_file(receipt) == manifest[gate]["sha256"] || error(
            "$gate completion receipt changed")
    end
    scaffold_manifest = joinpath(parsed.scaffold, "campaign.toml")
    sha_file(scaffold_manifest) ==
        manifest["scaffold"]["campaign_toml_sha256"] || error(
            "scaffold campaign manifest changed")
    sha_file(parsed.candidate_source) == parsed.source_sha256 || error(
        "candidate source changed")
    sha_file(@__FILE__) == manifest["harness"]["campaign_worker_sha256"] || error(
        "campaign worker changed")
    adapter = realpath(joinpath(@__DIR__, "receiver_adapter.jl"))
    sha_file(adapter) == manifest["harness"]["adapter_sha256"] || error(
        "candidate adapter changed")
    cases = realpath(joinpath(@__DIR__, "cases.toml"))
    sha_file(cases) == manifest["harness"]["cases_sha256"] || error(
        "registered case definitions changed")
    (; manifest, path, adapter, hydrophone)
end

function save_raw(generic, staging, outcome)
    values = if outcome === nothing
        (
            "trace.bin" => nothing,
            "payload.bin" => nothing,
            "decoder-bits.bin" => nothing,
            "posterior.bin" => nothing,
            "terminal-channel.bin" => nothing,
        )
    else
        (
            "trace.bin" => outcome.trace,
            "payload.bin" => outcome.payload,
            "decoder-bits.bin" => outcome.decoder_bits,
            "posterior.bin" => outcome.posterior,
            "terminal-channel.bin" => outcome.terminal_channel,
        )
    end
    for (name, value) in values
        save_serialized(joinpath(staging, name), value)
    end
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

function write_case(parsed, ordinal, worker, modules, context, case, final_path,
                    generic, profile)
    parent = dirname(final_path)
    mkpath(parent)
    staging = joinpath(parent,
        ".staging-$(basename(final_path))-$(parsed.chunk_label)-p$(getpid())-$(time_ns())")
    ispath(staging) && error("staging path collision")
    mkpath(staging)
    input = merge(copy(case.input_record), Dict{String,Any}(
        "campaign_attempt_id" => parsed.attempt_id,
        "candidate_source" => parsed.candidate_source,
        "candidate_source_sha256" => parsed.source_sha256,
        "candidate_config" => normalized_config(parsed.config),
        "ordinal" => ordinal,
        "chunk_label" => parsed.chunk_label,
        "worker_index" => parsed.worker,
        "truth_scored_before_decode" => false,
    ))
    save_toml(joinpath(staging, "input.toml"), input)
    save_serialized(joinpath(staging, "lfm_trace.bin"), case.diagnostics)

    outcome = timed = nothing
    failure = ""
    audit_failure = ""
    waveform = copy(case.waveform)
    before = copy(waveform)
    try
        # Do not force a full-heap collection before every frame.  The solver
        # owns reusable workspaces, Julia's generational collector handles
        # transient allocations, and bounded-RSS worker restarts cap growth.
        timed = @timed Base.invokelatest(
            Adapter.decode_prepared,
            modules.candidate.CAJODE.CoordinateADMM,
            parsed.candidate_source,
            context.plan,
            waveform;
            profile,
            noise_power=case.noise_power,
            time_limit=parsed.time_limit,
            frontend=frontend_record(case, context),
        )
        outcome = timed.value
    catch error_value
        failure = sprint(showerror, error_value, catch_backtrace())
    end
    waveform == before || error("candidate modified authenticated waveform")
    # All receiver outputs are fsync-complete before any payload truth access.
    save_raw(generic, staging, outcome)

    audit_passed = false
    durable_payload = durable_word = durable_trace = nothing
    if outcome !== nothing
        try
            durable_payload = open(deserialize, joinpath(staging, "payload.bin"))
            durable_word = BitVector(open(deserialize,
                joinpath(staging, "decoder-bits.bin")))
            durable_trace = open(deserialize, joinpath(staging, "trace.bin"))
            durable_word == BitVector(durable_trace.returned_decoder_bits) ||
                error("durable word differs from trace")
            syndrome = Adapter.JadeJcade.ReceiverCore._syndrome_weight(
                context.code, durable_word)
            fixed_mask = BitVector(durable_trace.returned_fixed_mask)
            fixed_bits = BitVector(durable_trace.returned_fixed_bits)
            fixed_valid = all(durable_word[fixed_mask] .== fixed_bits[fixed_mask])
            crc_valid = Adapter._crc_valid(context.plan, durable_word)
            syndrome == outcome.syndrome ==
                durable_trace.independently_recomputed_syndrome || error(
                    "durable syndrome differs")
            fixed_valid == outcome.known_bits_valid ==
                durable_trace.independently_recomputed_known_bits_valid ||
                error("durable fixed-bit check differs")
            crc_valid == outcome.crc_valid ==
                durable_trace.independently_recomputed_crc_valid || error(
                    "durable CRC check differs")
            durable_trace.registered_mechanism_verified === true || error(
                "registered mechanism was not verified")
            isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
                "prepared plan retained frame state")
            audit_passed = true
        catch error_value
            audit_failure = sprint(showerror, error_value, catch_backtrace())
        end
    else
        isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
            "prepared plan retained state after receiver exception")
    end

    execution_succeeded = outcome !== nothing
    numerical_valid = execution_succeeded && outcome.numerical_valid
    usable_output = execution_succeeded && outcome.usable_output
    payload_returned = durable_payload !== nothing &&
        length(durable_payload) == length(case.bits)
    # This is the first payload truth comparison.
    payload_errors = payload_returned ?
        count(durable_payload .!= case.bits) : -1
    syndrome = execution_succeeded ? Int(outcome.syndrome) : -1
    known_bits_valid = execution_succeeded && outcome.known_bits_valid
    crc_valid = execution_succeeded && outcome.crc_valid
    ber_eligible = execution_succeeded && audit_passed && numerical_valid &&
        usable_output && payload_returned && known_bits_valid
    strict = ber_eligible && payload_errors == 0 && syndrome == 0 &&
        known_bits_valid && crc_valid
    updates_completed = execution_succeeded ?
        Int(outcome.trace.registered_updates_completed) : -1
    update_attempts = execution_succeeded ?
        Int(outcome.trace.registered_updates_attempted) : -1
    schedule_complete = execution_succeeded &&
        Bool(outcome.trace.registered_schedule_complete)
    numerical_status = execution_succeeded ?
        string(outcome.trace.numerical_status) : "exception"
    endpoint_kind = !execution_succeeded ? "absent" :
        schedule_complete ? "completed_fixed_schedule" :
        "numerical_failure_partial_state"
    status = !execution_succeeded ? "decoder_exception" :
        !audit_passed ? "audit_failed" :
        ber_eligible ? "decoded_usable" : "decoded_ineligible"
    result = Dict{String,Any}(
        "schema_version" => 1,
        "case_id" => case.case_id,
        "ordinal" => ordinal,
        "campaign_attempt_id" => parsed.attempt_id,
        "status" => status,
        "failure" => failure,
        "audit_failure" => audit_failure,
        "execution_succeeded" => execution_succeeded,
        "audit_passed" => audit_passed,
        "numerical_valid" => numerical_valid,
        "usable_output" => usable_output,
        "payload_returned" => payload_returned,
        "ber_eligible" => ber_eligible,
        "strict_packet_success" => strict,
        "endpoint_kind" => endpoint_kind,
        "fixed_schedule_complete" => schedule_complete,
        "iterations_run" => updates_completed,
        "update_attempts" => update_attempts,
        "numerical_status" => numerical_status,
        "payload_errors" => payload_errors,
        "decoded_bits" => payload_returned ? length(case.bits) : 0,
        "syndrome" => syndrome,
        "known_bits_valid" => known_bits_valid,
        "crc_valid" => crc_valid,
        "decode_boundary_seconds" => timed === nothing ? -1.0 : timed.time,
        "solver_seconds" => timed === nothing ? -1.0 :
            Float64(outcome.trace.solve_seconds),
        "allocated_bytes" => timed === nothing ? -1 : timed.bytes,
        "allocation_counter_scope" => "process-wide during this case; overlapping concurrent intervals",
        "compile_seconds" => timed === nothing ? -1.0 : timed.compile_time,
        "raw_output_durable_before_truth_scoring" => true,
        "crc_not_used_as_ber_filter" => true,
        "payload_output_sha256" => payload_returned ?
            generic.sha_bits(durable_payload) : "",
        "decoder_bits_sha256" => durable_word === nothing ? "" :
            generic.sha_bits(durable_word),
        "graph_sha256" => context.graph.parity_sha256,
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(staging, "result.toml"), result)
    hashes = Dict(name => generic.sha_file(joinpath(staging, name))
                  for name in ARTIFACTS)
    save_toml(joinpath(staging, "completion.toml"), Dict{String,Any}(
        "schema_version" => 1,
        "case_id" => case.case_id,
        "ordinal" => ordinal,
        "status" => status,
        "atomic_complete" => true,
        "ber_eligible" => ber_eligible,
        "artifact_sha256" => hashes,
        "finished_utc" => string(now(UTC)),
    ))
    ispath(final_path) && error("case path appeared during execution")
    mv(staging, final_path)
    completion_valid(final_path, case.case_id) || error(
        "atomic case verification failed")
    result
end

function warm_configuration(parsed, worker, modules, paper, scaffold_record,
                            reference, context, generic, profile)
    capture = worker.capture_context(scaffold_record, modules, paper, context, 1)
    case = worker.reconstruct_frame(
        modules, paper, context, capture, reference, 30.0, 23)
    # A disk receipt cannot warm the JIT of a newly restarted process.
    root = joinpath(parsed.campaign, "chunks", "$(parsed.chunk_label)-warmups",
        context.pilot, "process-$(getpid())-$(time_ns())")
    receipt_path = joinpath(root, "receipt.toml")
    if isfile(receipt_path)
        receipt = TOML.parsefile(receipt_path)
        for name in ("trace.bin", "payload.bin")
            isfile(joinpath(root, name)) || error("incomplete warm-up artifact")
            sha_file(joinpath(root, name)) == receipt["$(replace(name, ".bin" => ""))_sha256"] ||
                error("warm-up artifact hash changed")
        end
        return
    end
    ispath(root) && error("incomplete warm-up directory: $root")
    parent = dirname(root)
    mkpath(parent)
    staging = root * ".staging-$(getpid())-$(time_ns())"
    mkpath(staging)
    outcome = timed = nothing
    failure = ""
    waveform = copy(case.waveform)
    before = copy(waveform)
    try
        GC.gc(true)
        timed = @timed Base.invokelatest(
            Adapter.decode_prepared,
            modules.candidate.CAJODE.CoordinateADMM,
            parsed.candidate_source,
            context.plan,
            waveform;
            profile,
            noise_power=case.noise_power,
            time_limit=parsed.time_limit,
            frontend=frontend_record(case, context),
        )
        outcome = timed.value
    catch error_value
        failure = sprint(showerror, error_value, catch_backtrace())
    end
    waveform == before || error("warm-up modified authenticated waveform")
    save_serialized(joinpath(staging, "trace.bin"),
        outcome === nothing ? nothing : outcome.trace)
    save_serialized(joinpath(staging, "payload.bin"),
        outcome === nothing ? nothing : outcome.payload)
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "prepared plan retained warm-up state")
    save_toml(joinpath(staging, "receipt.toml"), Dict{String,Any}(
        "kind" => "authenticated compilation warm-up",
        "case_id" => case.case_id,
        "truth_scored" => false,
        "scientific_gate" => false,
        "returned" => outcome !== nothing,
        "failure" => failure,
        "decode_boundary_seconds" => timed === nothing ? -1.0 : timed.time,
        "solver_seconds" => timed === nothing ? -1.0 :
            Float64(outcome.trace.solve_seconds),
        "trace_sha256" => generic.sha_file(joinpath(staging, "trace.bin")),
        "payload_sha256" => generic.sha_file(joinpath(staging, "payload.bin")),
        "finished_utc" => string(now(UTC)),
    ))
    mv(staging, root)
end


module FastReconstructionBackend end

function load_fast_reconstruction(paper,generic,manifest)
    bundle=joinpath(@__DIR__,"fast_frontend")
    for (name,expected) in manifest["fast_frontend_sources"]
        sha_file(joinpath(bundle,name))==expected || error("optimized reconstruction source changed: $name")
    end
    Core.eval(FastReconstructionBackend,:(const FrozenLFM=$(paper.lfm)))
    Core.eval(FastReconstructionBackend,:(const Generic=$generic))
    Base.include(FastReconstructionBackend,joinpath(bundle,"reconstruction_fast.jl"))
    Base.invokelatest(getfield,FastReconstructionBackend,:DARIAFastReconstruction)
end

function run_cases_parallel(parsed, manifest, scaffold_record, worker, generic,
                            entries, reference, modules, paper)
    lanes = Int(manifest["windows_port"]["case_lanes"])
    first_spec, last_spec = decode_ordinal(parsed.ordinal_start), decode_ordinal(parsed.ordinal_stop)
    first_spec.configuration == last_spec.configuration && first_spec.capture == last_spec.capture ||
        error("parallel chunk must stay within one configuration and capture")
    contexts = [worker.configuration_context(parsed.scaffold, scaffold_record,
                    modules, paper, first_spec.configuration) for _ in 1:lanes]
    # Each lane owns a separately prepared modem, audit, lock, and decoder plan.
    profile = Adapter.ReceiverProfile(attempt_id=parsed.attempt_id,
        source_sha256=parsed.source_sha256, config=parsed.config,
        outer_updates=parsed.outer_updates, bit_kkt_tolerance=parsed.bit_kkt_tolerance,
        bit_max_sweeps=parsed.bit_max_sweeps, channel_kkt_tolerance=parsed.channel_kkt_tolerance)
    stop_file = get(ENV, "DARIA_STOP_FILE", "")
    stopped() = !isempty(stop_file) && isfile(stop_file)
    stopped() && return 76
    warm_configuration(parsed, worker, modules, paper, scaffold_record, reference,
                       contexts[1], generic, profile)
    capture = worker.capture_context(scaffold_record, modules, paper, contexts[1], first_spec.capture)
    hydrophone = Int(manifest["population"]["hydrophone"])
    fast=load_fast_reconstruction(paper,generic,manifest)
    frame_cache=Base.invokelatest(fast.FrameCache,contexts[1],capture)
    # Encoder calls remain serial; replay rows and independent frequency searches
    # use eight lanes. Each SNR retains its own authenticated noisy input.
    jobs = Any[]
    skipped = 0
    for ordinal in parsed.ordinal_start:parsed.ordinal_stop
        stopped() && return 76
        spec = decode_ordinal(ordinal)
        case_id = generic.case_identifier(contexts[1].pilot, spec.capture, spec.snr, spec.frame, hydrophone)
        final_path = case_directory(parsed.campaign, contexts[1].pilot, spec.capture,
                                    hydrophone, spec.snr, spec.frame)
        if ispath(final_path)
            completion_valid(final_path, case_id) || error("invalid existing atomic result: $final_path")
            skipped += 1
            continue
        end
        case = Base.invokelatest(fast.reconstruct_frame,modules,paper,contexts[1],capture,reference,spec.snr,spec.frame;cache=frame_cache)
        case.case_id == case_id || error("reconstructed case identity changed")
        push!(jobs, (; ordinal, case, final_path))
    end
    capture = frame_cache = nothing
    GC.gc(true)
    println("case parallelism ready: lanes=$lanes queued=$(length(jobs)) skipped=$skipped live_heap_mib=$(round(Base.gc_live_bytes()/1024^2;digits=1))")
    flush(stdout)
    next_job = Threads.Atomic{Int}(0)
    halt = Threads.Atomic{Bool}(false)
    output_lock = ReentrantLock()
    results = Any[nothing for _ in jobs]
    Threads.@threads :static for lane in 1:lanes
        context = contexts[lane]
        while !halt[]
            if stopped()
                halt[] = true
                break
            end
            index = Threads.atomic_add!(next_job, 1) + 1
            index > length(jobs) && break
            job = jobs[index]
            result = write_case(parsed, job.ordinal, worker, modules, context, job.case,
                                job.final_path, generic, profile)
            results[index] = (; ordinal=job.ordinal, status=String(result["status"]))
            lock(output_lock) do
                println("chunk=$(parsed.chunk_label) worker=$(parsed.worker) lane=$lane thread=$(Threads.threadid()) ordinal=$(job.ordinal) case=$(job.case.case_id) status=$(result["status"])")
                flush(stdout)
            end
            jobs[index] = nothing
            job = result = nothing
            if rss_mib() > parsed.rss_limit_mib
                halt[] = true
            end
        end
    end
    for (name,expected) in manifest["fast_frontend_sources"]
        sha_file(joinpath(@__DIR__,"fast_frontend",name))==expected || error("optimized reconstruction source changed during chunk: $name")
    end
    generic.verify_frozen(parsed.scaffold, entries)
    sha_file(parsed.candidate_source) == parsed.source_sha256 || error("candidate source changed during chunk")
    finished = filter(!isnothing, results)
    completed = length(finished)
    if completed < length(jobs)
        if stopped()
            println("paused after $completed concurrent cases; atomic cases retained")
            return 76
        end
        ordinal = maximum(item.ordinal for item in finished)
        save_toml(joinpath(parsed.campaign, "chunks", "$(parsed.chunk_label)-restart-$(lpad(ordinal,4,'0')).toml"),
            Dict("status"=>"bounded_worker_restart_requested", "chunk_label"=>parsed.chunk_label,
                 "last_completed_ordinal"=>ordinal, "rss_mib"=>rss_mib(),
                 "rss_limit_mib"=>parsed.rss_limit_mib, "atomic_cases_preserved"=>true,
                 "finished_utc"=>string(now(UTC))))
        println("bounded restart requested after $completed concurrent cases rss_mib=$(rss_mib())")
        return 75
    end
    statuses = Dict{String,Int}()
    for item in finished
        statuses[item.status] = get(statuses, item.status, 0) + 1
    end
    chunk_path = joinpath(parsed.campaign, "chunks", "$(parsed.chunk_label).toml")
    ispath(chunk_path) && error("chunk receipt already exists")
    staging = chunk_path * ".staging-$(getpid())-$(time_ns())"
    save_toml(staging, Dict{String,Any}("schema_version"=>1, "status"=>"finished",
        "attempt_id"=>parsed.attempt_id, "chunk_label"=>parsed.chunk_label,
        "ordinal_start"=>parsed.ordinal_start, "ordinal_stop"=>parsed.ordinal_stop,
        "worker_index"=>parsed.worker, "completed_new"=>completed, "skipped_valid"=>skipped,
        "case_lanes"=>lanes, "kernel_threads"=>1, "status_counts"=>statuses,
        "source_identity_verified_after_chunk"=>true, "scaffold_verified_after_chunk"=>true,
        "finished_utc"=>string(now(UTC))))
    mv(staging, chunk_path)
    println("chunk $(parsed.chunk_label) finished: new=$completed skipped=$skipped lanes=$lanes")
    0
end

function main_loaded(parsed, manifest_record, scaffold_record, worker)
    generic = Base.invokelatest(getfield, worker, :Generic)
    entries = generic.source_lock_entries(parsed.scaffold, scaffold_record)
    generic.verify_frozen(parsed.scaffold, entries)
    reference_path = joinpath(parsed.scaffold,
        scaffold_record["paths"]["reference_index"])
    generic.sha_file(reference_path) ==
        scaffold_record["provenance"]["reference_index_sha256"] || error(
            "reference index changed")
    reference = generic.load_reference(reference_path)
    runtime = joinpath(parsed.scaffold,
        scaffold_record["paths"]["frozen_runtime"])
    modules = worker.load_modules(runtime, scaffold_record["decoder"])
    paper = generic.load_support_latest(joinpath(parsed.scaffold,
        scaffold_record["paths"]["frozen_sonique"]))
    Base.invokelatest(run_cases_parallel, parsed, manifest_record, scaffold_record,
        worker, generic, entries, reference, modules, paper)
end

function main(args=ARGS)
    parsed = parse_args(args)
    verify_runtime()
    validation = validate_manifest(parsed)
    println("memory profile=windows-speed-v6 heap_hint_mib=4800 automatic_gc=true case_lanes=8 kernel_threads=1 " *
            "compute_threads=$(Threads.nthreads()) interactive_threads=0 gc_threads=1,0; loading frozen runtime")
    flush(stdout)
    scaffold_record = TOML.parsefile(joinpath(parsed.scaffold, "campaign.toml"))
    data_root = get(ENV, "DARIA_DATA_ROOT", "")
    isempty(data_root) && error("DARIA_DATA_ROOT is unset")
    isdir(data_root) || error("DARIA_DATA_ROOT is not a directory: $data_root")
    scaffold_record["paths"]["data_root"] = realpath(data_root)
    hydrophone = Int(scaffold_record["population"]["hydrophone"])
    hydrophone == validation.hydrophone || error(
        "campaign and scaffold hydrophones differ")
    haskey(SCAFFOLD_ATTEMPTS, hydrophone) || error(
        "unsupported scaffold hydrophone $hydrophone")
    scaffold_record["attempt_id"] == SCAFFOLD_ATTEMPTS[hydrophone] || error(
        "scaffold attempt identity differs for hydrophone $hydrophone")
    environment = joinpath(parsed.scaffold,
        scaffold_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "worker must use the frozen scaffold environment")
    frozen_worker = joinpath(parsed.scaffold,
        scaffold_record["paths"]["frozen_runtime"], "experiments",
        "rebecca_fast_full_red_curve_001", "run_worker.jl")
    Base.include(@__MODULE__, frozen_worker)
    worker = Base.invokelatest(
        getfield, @__MODULE__, :RunRebeccaFastFullRedCurveWorker)
    Base.invokelatest(main_loaded, parsed, validation.manifest,
        scaffold_record, worker)
end

end # module RunDARIAMinimalSearchCampaignWorker

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunDARIAMinimalSearchCampaignWorker.main())
end
