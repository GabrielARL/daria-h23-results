#!/usr/bin/env julia

module RunPhysicalPointNMS2PassRedCurveP15Gate

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using Statistics
using TOML
using JadeJcade

# Reuse the retained runner only for its authenticated replay, durable I/O,
# timing, and detailed two-pass mechanism inspectors.  The receiver loaded and
# called below is the geometry-generalized campaign receiver in this directory.
include(joinpath(@__DIR__, "..",
    "rebecca_physical_point_nms_2pass_p15_001", "run_p15_speed.jl"))
const Retained = RunPhysicalPointNMS2PassP15Speed
const H = Retained.H

const ATTEMPT_ID = "R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001"
const SOURCE_ATTEMPT_ID = Retained.ATTEMPT_ID
const CASE_ID = H.CASE_ID
const PAYLOAD_BITS = H.PAYLOAD_BITS
const WARMUP_CALLS = 2
const TIMED_CALLS = 5
const TIME_LIMIT_SECONDS = 5.0
const REQUIRED_CPU = 2
const STRICT_SECONDS_PER_1000_BITS = 0.1
const STRICT_FRAME_SECONDS = STRICT_SECONDS_PER_1000_BITS * PAYLOAD_BITS / 1000

const EXPECTED_PAYLOAD_ERRORS = 17
const EXPECTED_SYNDROME = 221
const EXPECTED_PAYLOAD_SHA256 =
    "f0093d713e098e0c67e1c0ba23837c2aa85e3b9545048e8d1122c7ac4614d81f"
const EXPECTED_HARD_WORD_SHA256 =
    "b238e0109a61daabf2f4ae83c5366f731e7cc1652d38c1242d9d5331f635cf6d"
const EXPECTED_WAVEFORM_ARTIFACT_SHA256 =
    "ca1936608710838cdca6e597050884dac6a0e9a3510a2ee2160d7c285f3a1462"
const EXPECTED_TRUTH_ARTIFACT_SHA256 =
    "944fa91e3de94daef67145b4dd7443550dc0e4f683ff387402651ebbbf245252"
const EXPECTED_TRUTH_SHA256 =
    "1d5555f0c3ae4fdff03aa7b46524c182302ebc688a3412d9995ecd556146022e"

const PACKAGE_ROOT = H.PACKAGE_ROOT
const RUNTIME_ROOT = H.RUNTIME_ROOT
const FROZEN_ROOT = H.FROZEN_ROOT
const FROZEN_RUNTIME = H.FROZEN_RUNTIME
const FROZEN_LOCK = H.FROZEN_LOCK
const REFERENCE_INDEX = H.REFERENCE_INDEX
const EXPERIMENT_ROOT = @__DIR__
const SOURCE_LIST = joinpath(EXPERIMENT_ROOT, "source_list.txt")
const RECEIVER_RELATIVE = joinpath("experiments",
    "rebecca_physical_point_nms_2pass_red_curve_001", "receiver_extension.jl")
const RETAINED_ROOT = joinpath(RUNTIME_ROOT, "experiments",
    "rebecca_physical_point_nms_2pass_p15_001", "results",
    "terminal_20261125T033541Z")
const RETAINED_WAVEFORM = joinpath(RETAINED_ROOT, "input", "acquired_samples.bin")
const RETAINED_TRUTH = joinpath(RETAINED_ROOT, "scoring", "transmitted_bits.bin")
const RETAINED_COMPLETION = joinpath(RETAINED_ROOT, "completion.toml")
const RETAINED_RESULT = joinpath(RETAINED_ROOT, "result.toml")

sha_file(path) = H.sha_file(path)
sha_bits(bits) = H.sha_bits(bits)
save_toml(path, value) = H.save_toml(path, value)
save_serialized(path, value) = H.save_serialized(path, value)

function parse_arguments(args)
    length(args) == 2 && args[1] == "--out" || error(
        "usage: run_p15_regression_speed_gate.jl --out OUTPUT_DIRECTORY")
    isempty(args[2]) && error("--out must not be empty")
    (; out=abspath(args[2]))
end

function deserialize_file(path)
    open(path, "r") do io
        deserialize(io)
    end
end

function _runtime_file(relative)
    isabspath(relative) && error("source-list path must be runtime-relative: $relative")
    path = normpath(joinpath(RUNTIME_ROOT, relative))
    inside = relpath(path, RUNTIME_ROOT)
    (inside == "." || startswith(inside, "..")) && error(
        "source-list path escapes runtime: $relative")
    isfile(path) && !islink(path) || error("source dependency is absent: $relative")
    path
end

function _source_list_files()
    files = String[]
    for raw in eachline(SOURCE_LIST)
        relative = strip(first(split(raw, '#'; limit=2)))
        isempty(relative) || push!(files, _runtime_file(relative))
    end
    files
end

"""Complete mutable closure: all live src/**/*.jl plus every direct include."""
function local_source_files()
    files = String[
        joinpath(RUNTIME_ROOT, "Project.toml"),
        joinpath(RUNTIME_ROOT, "Manifest.toml"),
        @__FILE__,
        joinpath(EXPERIMENT_ROOT, "launch_staged_two_worker.sh"),
        joinpath(RUNTIME_ROOT, "experiments",
            "rebecca_physical_point_nms_2pass_p15_001", "run_p15_speed.jl"),
        joinpath(RUNTIME_ROOT, "experiments",
            "rebecca_physical_basis_gaussian_sp_p15_xfer_001", "run_p15_xfer.jl"),
    ]
    append!(files, _source_list_files())
    src = joinpath(RUNTIME_ROOT, "src")
    isdir(src) || error("live runtime src directory is absent")
    for (directory, _, names) in walkdir(src), name in names
        endswith(name, ".jl") && push!(files, joinpath(directory, name))
    end
    unique!(sort!(files))
    all(path -> isfile(path) && !islink(path), files) || error(
        "source closure contains a missing file or symlink")
    files
end

function runtime_source_hashes(files)
    result = Dict{String,String}()
    for path in files
        relative = relpath(path, RUNTIME_ROOT)
        (relative == "." || startswith(relative, "..")) && error(
            "speed-gate source is outside runtime: $path")
        haskey(result, relative) && error("duplicate source path: $relative")
        result[relative] = sha_file(path)
    end
    result
end

function require_loaded_runtime_matches_live(files)
    checked = 0
    for live in files
        relative = relpath(live, RUNTIME_ROOT)
        if relative in ("Project.toml", "Manifest.toml") ||
                (startswith(relative, "src$(Base.Filesystem.path_separator)") &&
                 endswith(relative, ".jl"))
            frozen = joinpath(FROZEN_RUNTIME, relative)
            isfile(frozen) || error("loaded frozen runtime omits $relative")
            sha_file(live) == sha_file(frozen) || error(
                "live source differs from the A2-frozen source loaded by the gate: $relative")
            checked += 1
        end
    end
    checked > 2 || error("no live runtime source files were checked")
    checked
end

function verify_retained_artifacts()
    for path in (RETAINED_COMPLETION, RETAINED_RESULT,
                 RETAINED_WAVEFORM, RETAINED_TRUTH)
        isfile(path) && !islink(path) || error("retained p15 artifact is absent: $path")
    end
    completion = TOML.parsefile(RETAINED_COMPLETION)
    completion["attempt_id"] == SOURCE_ATTEMPT_ID || error(
        "retained completion attempt changed")
    completion["case_id"] == CASE_ID && completion["status"] == "completed" ||
        error("retained p15 completion is not terminal")
    completion["source_unchanged"] === true &&
        completion["scientific_gate_passed"] === true &&
        completion["speed_gate_passed"] === true || error(
        "retained p15 completion gates are not all true")
    artifacts = completion["artifact_hashes"]
    artifacts["input/acquired_samples.bin"] == EXPECTED_WAVEFORM_ARTIFACT_SHA256 ||
        error("retained completion records a different waveform artifact")
    artifacts["scoring/transmitted_bits.bin"] == EXPECTED_TRUTH_ARTIFACT_SHA256 ||
        error("retained completion records a different truth artifact")
    sha_file(RETAINED_WAVEFORM) == EXPECTED_WAVEFORM_ARTIFACT_SHA256 ||
        error("retained waveform artifact changed")
    sha_file(RETAINED_TRUTH) == EXPECTED_TRUTH_ARTIFACT_SHA256 ||
        error("retained truth artifact changed")

    result = TOML.parsefile(RETAINED_RESULT)
    result["attempt_id"] == SOURCE_ATTEMPT_ID && result["case_id"] == CASE_ID ||
        error("retained p15 result identity changed")
    Int.(result["payload_errors_per_call"]) == fill(EXPECTED_PAYLOAD_ERRORS, 5) ||
        error("retained p15 error-count receipt changed")
    Int.(result["syndrome_per_call"]) == fill(EXPECTED_SYNDROME, 5) ||
        error("retained p15 syndrome receipt changed")
    Bool.(result["certificate_valid_per_call"]) == fill(false, 5) ||
        error("retained p15 certificate receipt changed")
    (; completion, result,
       hashes=Dict(
           "completion_sha256" => sha_file(RETAINED_COMPLETION),
           "result_sha256" => sha_file(RETAINED_RESULT),
           "waveform_artifact_sha256" => sha_file(RETAINED_WAVEFORM),
           "truth_artifact_sha256" => sha_file(RETAINED_TRUTH)))
end

function load_receiver(current_archive)
    container = Module(:PhysicalPointNMS2PassRedCurveGateReceiver)
    Base.include(container, joinpath(current_archive, "runtime", RECEIVER_RELATIVE))
    receiver = Base.invokelatest(getfield, container,
        :PhysicalPointNMS2PassRedCurveReceiver)
    prepare = Base.invokelatest(getfield, receiver,
        :prepare_physical_point_nms_2pass)
    decode = Base.invokelatest(getfield, receiver,
        :decode_physical_point_nms_2pass)
    core = Base.invokelatest(getfield, receiver, :Core)
    (; receiver, prepare, decode, core)
end

function require_environment()
    topology = H.require_environment()
    topology.allowed_cpu == REQUIRED_CPU &&
        topology.cpus_allowed_list == string(REQUIRED_CPU) || error(
        "speed gate must be pinned to logical CPU $REQUIRED_CPU")
    topology
end

function _append_check!(issues, condition, message)
    condition || push!(issues, message)
    nothing
end

"""Use the retained detailed inspector, then enforce the campaign wrapper trace."""
function inspect_generic_outcome(outcome, core, plan)
    trace = Retained._required_property(outcome, :trace)
    audit = Retained._required_property(trace, :audit)
    retained_trace = merge(trace, (;
        attempt_id=Retained.ATTEMPT_ID,
        source_attempt_id=Retained.RECEIVER_SOURCE_ATTEMPT_ID))
    retained_view = merge(outcome, (; trace=retained_trace))
    base = Retained.inspect_outcome(retained_view)
    numerical_issues = copy(base.numerical_issues)
    integrity_issues = copy(base.integrity_issues)

    _append_check!(integrity_issues, string(trace.attempt_id) == ATTEMPT_ID,
        "campaign trace attempt ID changed")
    _append_check!(integrity_issues,
        string(trace.source_attempt_id) == SOURCE_ATTEMPT_ID,
        "campaign trace source-attempt ID changed")
    _append_check!(integrity_issues,
        trace.geometry_generalization === :registered_p025_p05_p15,
        "geometry-generalization identity changed")
    _append_check!(integrity_issues,
        trace.registered_configuration === :p15,
        "registered configuration is not p15")
    _append_check!(integrity_issues,
        trace.registered_payload_bits == PAYLOAD_BITS,
        "registered payload count changed")
    _append_check!(integrity_issues,
        trace.registered_pilots_per_symbol == 153,
        "registered p15 pilot count changed")
    _append_check!(integrity_issues,
        trace.registered_fixed_coordinate_count == 1530,
        "registered p15 fixed-coordinate count changed")
    _append_check!(integrity_issues,
        trace.campaign_launch_authorized === true,
        "campaign trace is not launch-authorized")
    _append_check!(integrity_issues,
        trace.authorization_scope === :descriptive_red_population_transfer,
        "campaign authorization scope changed")
    for name in (:bp_calls, :minsum_calls, :decoder_derivative_calls)
        _append_check!(integrity_issues,
            hasproperty(trace, name) && getproperty(trace, name) == 0,
            "external-work trace counter `$name` is not zero")
    end
    for (name, expected) in (
        (:point_channel_updates, 2),
        (:gaussian_channel_updates, 2),
        (:point_likelihood_passes, 2),
        (:message_state_initializations, 1),
        (:message_rebases, 1),
        (:normalized_minsum_sweeps, 6),
        (:coded_cavity_refits, 1),
        (:fallback_calls, 0),
    )
        _append_check!(integrity_issues,
            hasproperty(trace, name) && getproperty(trace, name) == expected,
            "campaign trace counter `$name` changed")
    end
    _append_check!(integrity_issues,
        audit.first_pass_sweeps == 3 && audit.second_pass_sweeps == 3,
        "three-plus-three NMS schedule changed")
    append!(integrity_issues, Base.invokelatest(core.dynamic_scrub_issues, plan))
    (; numerical_gate_passed=isempty(numerical_issues),
       integrity_gate_passed=isempty(integrity_issues),
       numerical_issues, integrity_issues)
end

function require_expected_signature(signature, label)
    signature["payload_sha256"] == EXPECTED_PAYLOAD_SHA256 || error(
        "$label payload differs from the retained output")
    signature["hard_word_sha256"] == EXPECTED_HARD_WORD_SHA256 || error(
        "$label hard word differs from the retained output")
    signature["status"] == "completed" || error("$label status is not completed")
    signature["syndrome"] == EXPECTED_SYNDROME || error(
        "$label syndrome changed")
    signature["known_bits_valid"] === true || error(
        "$label fixed-coordinate certificate changed")
    signature["crc_valid"] == "false" || error("$label CRC result changed")
    signature["certificate_valid"] === false || error(
        "$label certificate result changed")
    true
end

function call_receiver(decode, plan, waveform)
    Base.invokelatest(decode, plan, waveform;
        time_limit=TIME_LIMIT_SECONDS, observer=nothing)
end

function persist_validated_call(output, group, index, outcome, measured,
                                inspection, waveform_unchanged)
    raw = Retained.persist_raw_call(output, group, index, outcome, measured)
    signature = Retained.discrete_signature(outcome)
    require_expected_signature(signature, "$group call $index")
    receipt = merge(Retained.state_hashes(outcome), signature,
        Dict{String,Any}(
            "numerical_gate_passed" => inspection.numerical_gate_passed,
            "integrity_gate_passed" => inspection.integrity_gate_passed,
            "numerical_issues" => inspection.numerical_issues,
            "integrity_issues" => inspection.integrity_issues,
            "waveform_unchanged" => waveform_unchanged,
        ))
    save_toml(joinpath(raw.directory, "validated_receipt.toml"), receipt)
    (; raw, signature)
end

function input_identity(case, retained)
    merge(Retained.input_identity(case), Dict{String,Any}(
        "input_policy" => "deserialized retained authenticated waveform artifact",
        "retained_waveform_artifact_sha256" =>
            retained.hashes["waveform_artifact_sha256"],
        "retained_truth_artifact_sha256" =>
            retained.hashes["truth_artifact_sha256"],
        "retained_completion_sha256" => retained.hashes["completion_sha256"],
        "retained_result_sha256" => retained.hashes["result_sha256"],
    ))
end

function run_gate(options, topology, local_files, before_hashes, retained)
    entries = H.lock_entries()
    H.verify_frozen(entries)
    expected = H.target_reference()
    expected["configuration"] == "n1024-p15" && expected["pilot_id"] == "p15" &&
        expected["capture"] == "1" && expected["hydrophone"] == "1" &&
        expected["snr_db"] == "10.0" && expected["frame"] == "36" &&
        expected["payload_bits"] == string(PAYLOAD_BITS) || error(
        "authenticated target coordinates changed")

    archives = H.archive_sources(options.out, local_files, entries)
    replay = H.load_replay(archives.frozen)
    paper = H.load_paper_support(archives.frozen)
    loaded = load_receiver(archives.current)
    case = Base.invokelatest(H.generate_case, replay, paper, archives.frozen, expected)

    # The measured input is the retained serialized artifact.  Regeneration is
    # used only to authenticate its physical identity and to construct the
    # matching receiver geometry.
    retained_waveform = ComplexF64.(deserialize_file(RETAINED_WAVEFORM))
    retained_waveform == case.waveform || error(
        "retained waveform does not equal authenticated replay regeneration")
    H.copy_checked(RETAINED_WAVEFORM,
        joinpath(options.out, "input", "acquired_samples.bin"))
    save_serialized(joinpath(options.out, "input", "lfm_trace.bin"), case.diagnostics)
    save_toml(joinpath(options.out, "input", "identity.toml"),
        input_identity(case, retained))

    GC.gc(true)
    plan_measured = @timed Base.invokelatest(loaded.prepare,
        deepcopy(case.receiver), PAYLOAD_BITS, case.settings.fc, case.settings.fs)
    plan = plan_measured.value
    plan === nothing && error("generic receiver preparation returned nothing")
    Retained.validate_prepared_plan(plan)
    isempty(Base.invokelatest(loaded.core.dynamic_scrub_issues, plan)) || error(
        "newly prepared generic plan is not scrubbed")
    plan_timing = Retained.timing_record(plan_measured)
    plan_timing["plan_type"] = string(typeof(plan))
    plan_timing["timing_boundary"] =
        "one-time registered p15 plan preparation; excluded from frame time"
    save_toml(joinpath(options.out, "plan", "raw_timing.toml"), plan_timing)

    all_records = NamedTuple[]
    warmup_signatures = Dict{String,Any}[]
    for index in 1:WARMUP_CALLS
        before = copy(retained_waveform)
        measured = @timed call_receiver(loaded.decode, plan, retained_waveform)
        outcome = measured.value
        unchanged = retained_waveform == before
        inspection = inspect_generic_outcome(outcome, loaded.core, plan)
        record = persist_validated_call(options.out, "warmup", index,
            outcome, measured, inspection, unchanged)
        inspection.numerical_gate_passed || error(
            "warmup $index numerical gate failed: " *
            join(inspection.numerical_issues, "; "))
        inspection.integrity_gate_passed || error(
            "warmup $index integrity gate failed: " *
            join(inspection.integrity_issues, "; "))
        unchanged || error("warmup $index changed the retained waveform")
        push!(warmup_signatures, record.signature)
    end
    all(signature -> signature == first(warmup_signatures), warmup_signatures) ||
        error("warmup calls returned different hard or payload outputs")

    save_toml(joinpath(options.out, "cpu_topology.toml"), Dict(
        "allowed_cpu" => topology.allowed_cpu,
        "cpus_allowed_list" => topology.cpus_allowed_list,
        "core_id" => topology.core_id,
        "package_id" => topology.package_id,
        "thread_siblings_list" => topology.thread_siblings_list,
        "sibling_cpus" => topology.sibling_cpus,
    ))
    process = H.process_snapshot(options.out, topology)

    outcomes = Any[]
    timings = Dict{String,Any}[]
    inspections = Any[]
    signatures = Dict{String,Any}[]
    raw_hashes = Dict{String,Any}[]
    waveform_unchanged = Bool[]
    for index in 1:TIMED_CALLS
        GC.gc(true)
        before = copy(retained_waveform)
        measured = @timed call_receiver(loaded.decode, plan, retained_waveform)
        outcome = measured.value
        unchanged = retained_waveform == before
        inspection = inspect_generic_outcome(outcome, loaded.core, plan)
        record = persist_validated_call(options.out, "measured", index,
            outcome, measured, inspection, unchanged)
        push!(outcomes, outcome)
        push!(timings, record.raw.timing)
        push!(inspections, inspection)
        push!(signatures, record.signature)
        push!(raw_hashes, record.raw.hashes)
        push!(waveform_unchanged, unchanged)
    end
    length(outcomes) == TIMED_CALLS && length(timings) == TIMED_CALLS &&
        length(inspections) == TIMED_CALLS && length(signatures) == TIMED_CALLS &&
        length(raw_hashes) == TIMED_CALLS &&
        length(waveform_unchanged) == TIMED_CALLS || error(
        "measured-call cardinality changed")

    # Only after all seven raw receiver returns are fsynced do we deserialize
    # and access the retained payload truth.
    truth = BitVector(deserialize_file(RETAINED_TRUTH))
    length(truth) == PAYLOAD_BITS && sha_bits(truth) == EXPECTED_TRUTH_SHA256 ||
        error("retained truth payload changed")
    truth == case.bits || error(
        "retained truth does not equal authenticated replay regeneration")
    H.copy_checked(RETAINED_TRUTH,
        joinpath(options.out, "scoring", "transmitted_bits.bin"))

    calls = Dict{String,Any}[]
    for index in 1:TIMED_CALLS
        payload = BitVector(Retained._required_property(outcomes[index], :payload))
        errors = count(payload .!= truth)
        seconds = Float64(timings[index]["end_to_end_seconds"])
        push!(calls, merge(timings[index], signatures[index], raw_hashes[index],
            Dict{String,Any}(
                "call_index" => index,
                "payload_errors" => errors,
                "decoded_bits" => PAYLOAD_BITS,
                "payload_ber" => errors / PAYLOAD_BITS,
                "seconds_per_1000_payload_bits" => seconds * 1000 / PAYLOAD_BITS,
                "numerical_gate_passed" =>
                    inspections[index].numerical_gate_passed,
                "integrity_gate_passed" =>
                    inspections[index].integrity_gate_passed,
                "numerical_issues" => inspections[index].numerical_issues,
                "integrity_issues" => inspections[index].integrity_issues,
                "waveform_unchanged" => waveform_unchanged[index],
            )))
    end

    seconds = Float64[call["end_to_end_seconds"] for call in calls]
    median_seconds = median(seconds)
    median_per_1000 = median_seconds * 1000 / PAYLOAD_BITS
    strict_speed_gate = median_per_1000 <= STRICT_SECONDS_PER_1000_BITS &&
        median_seconds <= STRICT_FRAME_SECONDS
    numerical_gate = all(call["numerical_gate_passed"] for call in calls)
    integrity_gate = all(call["integrity_gate_passed"] for call in calls) &&
        all(waveform_unchanged)
    deterministic_gate = all(signature -> signature == first(warmup_signatures),
        signatures)
    output_gate = all(call ->
        call["payload_sha256"] == EXPECTED_PAYLOAD_SHA256 &&
        call["hard_word_sha256"] == EXPECTED_HARD_WORD_SHA256 &&
        call["payload_errors"] == EXPECTED_PAYLOAD_ERRORS &&
        call["syndrome"] == EXPECTED_SYNDROME &&
        call["known_bits_valid"] === true &&
        call["crc_valid"] == "false" &&
        call["certificate_valid"] === false,
        calls)
    scientific_gate = strict_speed_gate && numerical_gate && integrity_gate &&
        deterministic_gate && output_gate

    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "source_attempt_id" => SOURCE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "payload_bits" => PAYLOAD_BITS,
        "warmup_calls" => WARMUP_CALLS,
        "timed_calls" => TIMED_CALLS,
        "plan_end_to_end_seconds" => plan_timing["end_to_end_seconds"],
        "plan_allocated_bytes" => plan_timing["allocated_bytes"],
        "plan_allocation_count" => plan_timing["allocation_count"],
        "median_end_to_end_seconds" => median_seconds,
        "median_seconds_per_1000_payload_bits" => median_per_1000,
        "strict_frame_limit_seconds" => STRICT_FRAME_SECONDS,
        "strict_seconds_per_1000_payload_bits" => STRICT_SECONDS_PER_1000_BITS,
        "strict_speed_gate_passed" => strict_speed_gate,
        "numerical_gate_passed" => numerical_gate,
        "integrity_gate_passed" => integrity_gate,
        "deterministic_discrete_output_gate_passed" => deterministic_gate,
        "retained_output_regression_gate_passed" => output_gate,
        "scientific_gate_passed" => scientific_gate,
        "payload_errors_per_call" =>
            Int[call["payload_errors"] for call in calls],
        "syndrome_per_call" => Int[call["syndrome"] for call in calls],
        "crc_valid_per_call" => String[call["crc_valid"] for call in calls],
        "certificate_valid_per_call" =>
            Bool[call["certificate_valid"] for call in calls],
        "calls" => calls,
        "retained_artifact_hashes" => retained.hashes,
        "output_durable_before_truth_scoring" => true,
        "truth_payload_sha256" => sha_bits(truth),
        "cpu_affinity" => topology.cpus_allowed_list,
        "cpu_allowed" => topology.allowed_cpu,
        "cpu_core_id" => topology.core_id,
        "cpu_package_id" => topology.package_id,
        "cpu_thread_siblings" => topology.thread_siblings_list,
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "fftw_threads" => 1,
        "active_competing_processes" => process.competitors,
        "physical_core_competing_pids" => process.physical_core_competing_pids,
        "physical_core_competing_processes" => process.physical_core_competitors,
        "process_snapshot_sha256" => process.sha256,
        "claim_boundary" =>
            "authenticated retained p15 regression and speed gate; not a BER curve or population estimate",
    )
end

function main(args=ARGS)
    options = parse_arguments(args)
    ispath(options.out) && error(
        "refusing to replace existing output: $(options.out)")
    topology = require_environment()
    sha_file(FROZEN_LOCK) == H.FROZEN_LOCK_SHA256 || error("frozen lock changed")
    sha_file(REFERENCE_INDEX) == H.REFERENCE_INDEX_SHA256 || error(
        "reference index changed")
    retained = verify_retained_artifacts()
    local_files = local_source_files()
    require_loaded_runtime_matches_live(local_files)
    before_hashes = runtime_source_hashes(local_files)
    mkpath(options.out)
    started = now(UTC)
    run_status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()

    try
        result = run_gate(options, topology, local_files, before_hashes, retained)
        save_toml(joinpath(options.out, "result.toml"), result)
        run_status = "completed"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    source_unchanged = try
        runtime_source_hashes(local_files) == before_hashes &&
            H.verify_frozen(H.lock_entries()) &&
            sha_file(RETAINED_WAVEFORM) == EXPECTED_WAVEFORM_ARTIFACT_SHA256 &&
            sha_file(RETAINED_TRUTH) == EXPECTED_TRUTH_ARTIFACT_SHA256
    catch
        false
    end
    source_unchanged || begin
        run_status = "source_changed"
        isempty(failure) && (failure = "source or retained input changed during gate")
    end
    scientific_gate = get(result, "scientific_gate_passed", false) === true
    launch_eligible = run_status == "completed" && source_unchanged && scientific_gate
    if run_status == "completed" && !scientific_gate
        failure = "strict speed, regression, numerical, or integrity gate failed"
    end

    median_seconds = Float64(get(result, "median_end_to_end_seconds", -1.0))
    median_per_1000 = Float64(get(result,
        "median_seconds_per_1000_payload_bits", -1.0))
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "status" => launch_eligible ? "passed" : "failed",
        "failure" => launch_eligible ? "" : failure,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "source_unchanged" => source_unchanged,
        "source_hashes" => before_hashes,
        "launch" => Dict{String,Any}(
            # This is deliberately the only launch_eligible key in the receipt.
            "launch_eligible" => launch_eligible,
            # These two names have the generic prepare_campaign semantics.
            "frame_gate_passed" => median_seconds > 0 && median_seconds < 2.0,
            "normalized_gate_passed" =>
                median_per_1000 > 0 && median_per_1000 < 1.0,
            "strict_frame_gate_passed" =>
                median_seconds > 0 && median_seconds <= STRICT_FRAME_SECONDS,
            "strict_normalized_gate_passed" =>
                median_per_1000 > 0 &&
                median_per_1000 <= STRICT_SECONDS_PER_1000_BITS,
            "regression_gate_passed" => get(result,
                "retained_output_regression_gate_passed", false),
            "integrity_gate_passed" => get(result,
                "integrity_gate_passed", false),
            "measured" => Dict{String,Any}(
                "median_end_to_end_seconds" => median_seconds,
                "median_seconds_per_1000_payload_bits" => median_per_1000,
                "payload_bits" => PAYLOAD_BITS,
                "warmup_calls" => WARMUP_CALLS,
                "timed_calls" => TIMED_CALLS,
            ),
        ),
    )
    save_toml(joinpath(options.out, "speed_receipt.toml"), receipt)

    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "source_attempt_id" => SOURCE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => run_status,
        "failure" => failure,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "source_unchanged" => source_unchanged,
        "source_file_count" => length(before_hashes),
        "loaded_runtime_match_count" => require_loaded_runtime_matches_live(local_files),
        "time_limit_seconds" => TIME_LIMIT_SECONDS,
        "required_cpu" => REQUIRED_CPU,
        "warmup_calls" => WARMUP_CALLS,
        "timed_calls" => TIMED_CALLS,
        "scientific_gate_passed" => scientific_gate,
        "campaign_launch_authorized" => launch_eligible,
        "result" => result,
    )
    save_toml(joinpath(options.out, "manifest.toml"), manifest)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => run_status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "scientific_gate_passed" => scientific_gate,
        "campaign_launch_authorized" => launch_eligible,
        "speed_receipt_sha256" =>
            sha_file(joinpath(options.out, "speed_receipt.toml")),
        "manifest_sha256" => sha_file(joinpath(options.out, "manifest.toml")),
        "artifact_hashes" => H.artifact_hashes(options.out),
    )
    save_toml(joinpath(options.out, "completion.toml"), completion)
    println("generic two-pass p15 regression/speed gate: " *
        string(receipt["status"], "; ", options.out))
    isempty(failure) || println(stderr, failure)
    launch_eligible ? 0 : 2
end

end # module RunPhysicalPointNMS2PassRedCurveP15Gate

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunPhysicalPointNMS2PassRedCurveP15Gate.main())
end
