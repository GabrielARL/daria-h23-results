#!/usr/bin/env julia

"""Authenticated, resumable five-pilot JADE control for the Red 1/h2 BER plot."""
module JADEBERControl

using Dates
using FFTW
using LinearAlgebra
using Printf
using SHA
using TOML

include(joinpath(@__DIR__, "run_cajode.jl"))
const C = CAJODESlidesRunner

const ROOT = normpath(joinpath(@__DIR__, ".."))
const ATTEMPT_ID = "R3-JADE-RED1H2-BER-002"
const APPROVAL_ID = "APP-RED1H2-BER-01"
const SCHEMA_VERSION = 2
const PILOT_IDS = ("p025", "p05", "p075", "p12", "p15")
const EXPECTED_CASES = 3_760
const EXPECTED_CASES_PER_PILOT = 752
const EXPECTED_FRAMES_PER_CELL = 47
const EXPECTED_JULIA = v"1.12.6"
const PROTOCOL_PATH = joinpath(ROOT, "protocol", "R3-JADE-RED1H2-BER-002.md")
const PREDECESSOR_ATTEMPT_ID = "R3-JADE-RED1H2-BER-001"
const PREDECESSOR_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red1h2-ber-001"
const PREDECESSOR_MANIFEST_SHA256 =
    "4cb0d5040dd75b8b54240ff55e2d92d891f6fc22c4543fdf7974e58c41348a94"
const PREDECESSOR_SOURCE_COMMIT =
    "62ee4c20bbb06ea55af0ded0c447fdf0c08ab291"
const PREDECESSOR_EXECUTION_IDENTITY_SHA256 =
    "1261ddd03f1c40df34dd75ec24cff1a10d63d353b23d28273dc8fb299d464a99"
const BASELINE_FRAMES_SHA256 = Dict(
    "p025" => "1777118ab7fbd76404113babb7346215bb44b9d5148f67f9b22c0455ff118abe",
    "p05" => "c8e8918a7859d028963949937725094eca13d1def7b81e1d9765e57610d93337",
    "p075" => "875285ac183db7c4484f2abeff9d3a1d87a63e684b9a102c17e79be110c0c894",
    "p12" => "24bcb58789fb3dba65f0f1f62cc667d0def5e1eb1ace47db4c24be6c6a1e5630",
    "p15" => "18f8324917ed806f56970bbfcfe3b0cfc17af893385ab3d82861b98d2c9383f0",
)
const DEFAULT_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red1h2-ber-002"
const INPUT_GATE_PLATFORM = "x86_64-linux-gnu"
const INPUT_GATE_STAGE = "input-gate"

const FRAME_COLUMNS = [
    "attempt_id", "execution_identity_sha256", "input_gate_sha256",
    "receiver", "case_id", "pilot_id", "pilot_percent", "fft_length",
    "snr_db", "capture", "hydrophone", "frame", "snapshot", "payload_seed",
    "noise_seed", "payload_bits", "baseline_manifest_sha256", "capture_sha256",
    "payload_sha256", "transmitted_sha256", "replayed_sha256", "noise_sha256",
    "received_sha256", "corrected_sha256",
    "historical_baseline_payload_sha256",
    "historical_baseline_transmitted_sha256",
    "historical_baseline_replayed_sha256",
    "historical_baseline_noise_sha256",
    "historical_baseline_received_sha256",
    "historical_baseline_corrected_sha256",
    "acquisition_succeeded", "status",
    "bit_errors", "decoded_bits", "ber", "frame_success", "crc_valid",
    "syndrome", "syndrome_valid", "known_bits_valid", "codeword_valid",
    "strict_accepted", "cfo", "reconstruction_seconds", "decode_seconds",
    "total_seconds", "reconstruction_allocated_bytes", "decode_allocated_bytes",
    "truth_payload_sha256", "returned_payload_sha256", "completed_utc",
]

struct IntegrityError <: Exception
    message::String
end
Base.showerror(io::IO, error::IntegrityError) = print(io, error.message)

sha_file(path::AbstractString) = open(path, "r") do io
    bytes2hex(sha256(io))
end
sha_text(value::AbstractString) = bytes2hex(sha256(codeunits(value)))
utc() = Dates.format(Dates.now(Dates.UTC), dateformat"yyyy-mm-ddTHH:MM:SS.sssZ")
git(args...) = readchomp(Cmd(String["/usr/bin/git", "-C", ROOT, string.(args)...]))
canonical_toml(value) = begin
    io = IOBuffer()
    TOML.print(io, value; sorted=true)
    String(take!(io))
end
row_digest(row::AbstractDict) = sha_text(canonical_toml(Dict("row" => row)))
latest_call(object, name::Symbol, args...) =
    Base.invokelatest(Base.invokelatest(getproperty, object, name), args...)

result_root() = abspath(get(ENV, "JADE_BER_RESULT_ROOT", DEFAULT_RESULT_ROOT))

function resolved_result_destination()
    path = result_root()
    islink(path) && throw(IntegrityError("result root may not be a symlink: $path"))
    suffix = String[]
    ancestor = path
    while !ispath(ancestor)
        pushfirst!(suffix, basename(ancestor))
        parent = dirname(ancestor)
        parent == ancestor && throw(IntegrityError(
            "cannot resolve result-root destination: $path"))
        ancestor = parent
    end
    resolved = realpath(ancestor)
    isempty(suffix) ? resolved : normpath(joinpath(resolved, suffix...))
end

manifest_path() = joinpath(result_root(), "manifest.toml")
completion_path() = joinpath(result_root(), "completion.toml")
frames_path() = joinpath(result_root(), "frames.csv")
coverage_path() = joinpath(result_root(), "coverage.csv")
input_gate_directory() = joinpath(result_root(), "input-gate")
input_gate_completion_path() = joinpath(input_gate_directory(), "completion.toml")
input_gate_started_path() = joinpath(input_gate_directory(), "stage-started.toml")
input_gate_failure_path() = joinpath(input_gate_directory(), "terminal-failure.toml")
case_path(case) = joinpath(result_root(), "cases", case.shard.pilot.id,
                           case.case_id * ".toml")

function execution_identity()
    sha_text(canonical_toml(Dict(
        "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "source_commit" => git("rev-parse", "HEAD"),
        "runner_sha256" => sha_file(@__FILE__),
        "protocol_sha256" => sha_file(PROTOCOL_PATH),
        "julia_version" => string(VERSION),
        "pilot_ids" => collect(PILOT_IDS),
        "expected_cases" => EXPECTED_CASES,
        "baseline_frames_sha256" => BASELINE_FRAMES_SHA256,
        "linux_canary_set_sha256" => C.linux_canary_set_sha256(),
        "pilot_layout_set_sha256" => C.pilot_layout_set_sha256(),
        "predecessor_attempt_id" => PREDECESSOR_ATTEMPT_ID,
        "predecessor_manifest_sha256" => PREDECESSOR_MANIFEST_SHA256,
        "predecessor_source_commit" => PREDECESSOR_SOURCE_COMMIT,
        "predecessor_execution_identity_sha256" =>
            PREDECESSOR_EXECUTION_IDENTITY_SHA256,
        "cajode_runner_sha256" => sha_file(joinpath(ROOT, "scripts", "run_cajode.jl")),
        "environment_manifest_sha256" => sha_file(joinpath(ROOT, "Manifest.toml")),
    )))
end

function verify_predecessor_attempt_001()
    isdir(PREDECESSOR_RESULT_ROOT) && !islink(PREDECESSOR_RESULT_ROOT) ||
        throw(IntegrityError(
        "JADE attempt-001 result root is absent: $PREDECESSOR_RESULT_ROOT"))
    files = String[]
    for (directory, directories, names) in walkdir(PREDECESSOR_RESULT_ROOT;
                                                    follow_symlinks=false)
        for name in directories
            islink(joinpath(directory, name)) && throw(IntegrityError(
                "JADE attempt-001 result tree contains a directory symlink"))
        end
        for name in names
            path = joinpath(directory, name)
            isfile(path) && !islink(path) || throw(IntegrityError(
                "JADE attempt-001 result tree contains a non-regular file"))
            push!(files, relpath(path, PREDECESSOR_RESULT_ROOT))
        end
    end
    sort!(files)
    files == ["manifest.toml"] || throw(IntegrityError(
        "JADE attempt-001 must remain manifest-only, found $(join(files, ", "))"))
    path = joinpath(PREDECESSOR_RESULT_ROOT, "manifest.toml")
    sha_file(path) == PREDECESSOR_MANIFEST_SHA256 || throw(IntegrityError(
        "JADE attempt-001 manifest changed"))
    record = TOML.parsefile(path)
    record["schema_version"] == 1 &&
        record["attempt_id"] == PREDECESSOR_ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID &&
        record["status"] == "started" &&
        record["source_commit"] == PREDECESSOR_SOURCE_COMMIT &&
        record["execution_identity_sha256"] ==
            PREDECESSOR_EXECUTION_IDENTITY_SHA256 &&
        record["expected_cases"] == EXPECTED_CASES &&
        record["capture"] == 1 && record["hydrophone"] == 2 &&
        String.(record["pilot_ids"]) == collect(PILOT_IDS) &&
        Dict{String,String}(record["baseline_frames_sha256"]) ==
            BASELINE_FRAMES_SHA256 || throw(IntegrityError(
                "JADE attempt-001 manifest identity changed"))
    (; path, record, sha256=PREDECESSOR_MANIFEST_SHA256, files)
end

function verify_environment(; verify_captures=true)
    VERSION == EXPECTED_JULIA || throw(IntegrityError(
        "Julia $EXPECTED_JULIA required, found $VERSION"))
    Base.JLOptions().startupfile == 2 ||
        throw(IntegrityError("--startup-file=no required"))
    Threads.nthreads() == 1 || throw(IntegrityError("one Julia thread required"))
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    isempty(git("status", "--porcelain", "--untracked-files=normal")) ||
        throw(IntegrityError("execution checkout has uncommitted source changes"))
    destination = resolved_result_destination()
    source = realpath(ROOT)
    (destination == source || startswith(destination, source * "/")) &&
        throw(IntegrityError("result root may not be inside the source checkout"))
    predecessor = verify_predecessor_attempt_001()
    provenance = C.verify_static_provenance(;
        verify_captures, verify_cajode_predecessors=false)
    plan = provenance.plan
    for pilot_id in PILOT_IDS
        shard = C.select_shard(pilot_id, "red1", "h2", plan)
        references = C.baseline_references(shard, plan)
        references.sha256 == BASELINE_FRAMES_SHA256[pilot_id] ||
            throw(IntegrityError("frozen $pilot_id baseline frames.csv changed"))
    end
    (; provenance, plan, predecessor)
end

artifact_exists(path::AbstractString) = ispath(path) || islink(path)

function validate_input_gate_started()
    path = input_gate_started_path()
    isfile(path) && !islink(path) || throw(IntegrityError(
        "JADE input-gate start receipt is absent or non-regular: $path"))
    record = TOML.parsefile(path)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID &&
        record["stage"] == INPUT_GATE_STAGE &&
        record["status"] == "started" &&
        record["platform"] == INPUT_GATE_PLATFORM &&
        record["julia"] == string(EXPECTED_JULIA) &&
        record["decoder_permitted"] === false &&
        record["linux_canary_set_sha256"] == C.linux_canary_set_sha256() &&
        record["pilot_layout_set_sha256"] == C.pilot_layout_set_sha256() &&
        record["predecessor_attempt_id"] == PREDECESSOR_ATTEMPT_ID &&
        record["predecessor_manifest_sha256"] == PREDECESSOR_MANIFEST_SHA256 &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("JADE input-gate start receipt is invalid or stale"))
    record
end

function write_input_gate_started()
    path = input_gate_started_path()
    artifact_exists(path) && return validate_input_gate_started()
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "stage" => INPUT_GATE_STAGE,
        "status" => "started",
        "platform" => INPUT_GATE_PLATFORM,
        "julia" => string(EXPECTED_JULIA),
        "decoder_permitted" => false,
        "linux_canary_set_sha256" => C.linux_canary_set_sha256(),
        "pilot_layout_set_sha256" => C.pilot_layout_set_sha256(),
        "predecessor_attempt_id" => PREDECESSOR_ATTEMPT_ID,
        "predecessor_manifest_sha256" => PREDECESSOR_MANIFEST_SHA256,
        "execution_identity_sha256" => execution_identity(),
        "started_utc" => utc(),
    )
    C.atomic_toml(path, record; refuse_existing=true)
    validate_input_gate_started()
end

function write_input_gate_failure(error)
    path = input_gate_failure_path()
    artifact_exists(path) && return path
    started = input_gate_started_path()
    isfile(started) && !islink(started) || throw(IntegrityError(
        "cannot record JADE input-gate failure without its start receipt"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "stage" => INPUT_GATE_STAGE,
        "status" => "terminal_harness_failure",
        "rerun_authorized" => false,
        "stage_started_sha256" => sha_file(started),
        "execution_identity_sha256" => execution_identity(),
        "error" => first(sprint(showerror, error, catch_backtrace()), 20_000),
        "finished_utc" => utc(),
    )
    C.atomic_toml(path, record; refuse_existing=true)
end

function expected_input_canary(plan, pilot_id::AbstractString)
    shard = C.select_shard(pilot_id, "red1", "h2", plan)
    case = only(item for item in C.cases_for(shard, plan)
        if item.snr_db == 0.0 && item.frame == 1)
    references = C.baseline_references(shard, plan)
    reference = references.references[(case.snr_db, case.frame)]
    live = C.linux_canary_records()[pilot_id]
    Dict{String,Any}(
        "pilot_id" => pilot_id,
        "case_id" => case.case_id,
        "payload_seed" => case.payload_seed,
        "noise_seed" => case.noise_seed,
        "snapshot" => live["snapshot"],
        "reference_power" => live["reference_power"],
        "acquired" => live["acquired"],
        "payload_sha256" => live["payload_sha256"],
        "transmitted_sha256" => live["transmitted_sha256"],
        "replayed_sha256" => live["replayed_sha256"],
        "noise_sha256" => live["noise_sha256"],
        "received_sha256" => live["received_sha256"],
        "corrected_sha256" => live["corrected_sha256"],
        "historical_baseline_transmitted_sha256" => reference["transmitted_sha256"],
        "historical_baseline_replayed_sha256" => reference["replayed_sha256"],
        "historical_baseline_noise_sha256" => reference["noise_sha256"],
        "historical_baseline_received_sha256" => reference["received_sha256"],
        "historical_baseline_acquired" => lowercase(reference["acquired"]) == "true",
        "baseline_manifest_sha256" => references.sha256,
    )
end

function validate_input_gate_canaries(canaries, plan)
    canaries isa AbstractVector && length(canaries) == length(PILOT_IDS) ||
        throw(IntegrityError("JADE input gate must contain five canaries"))
    Set(String(row["pilot_id"]) for row in canaries) == Set(PILOT_IDS) ||
        throw(IntegrityError("JADE input-gate pilot coverage changed"))
    for row in canaries
        pilot_id = String(row["pilot_id"])
        expected = expected_input_canary(plan, pilot_id)
        Set(string.(keys(row))) == Set(keys(expected)) &&
            length(row) == length(expected) || throw(IntegrityError(
                "JADE input-gate canary schema changed for $pilot_id"))
        for (key, value) in expected
            isequal(get(row, key, nothing), value) || throw(IntegrityError(
                "JADE input-gate canary changed for $pilot_id at $key"))
        end
    end
    true
end

function verify_input_gate(plan=C.campaign())
    target = input_gate_completion_path()
    failure = input_gate_failure_path()
    if artifact_exists(failure)
        isfile(failure) && !islink(failure) || throw(IntegrityError(
            "JADE input-gate failure receipt is non-regular"))
        artifact_exists(target) && throw(IntegrityError(
            "JADE input gate has both completion and failure receipts"))
        throw(IntegrityError("JADE input gate has a terminal failure receipt"))
    end
    isfile(target) && !islink(target) || throw(IntegrityError(
        "JADE input gate is absent; run preflight first"))
    record = TOML.parsefile(target)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID &&
        record["status"] == "complete" &&
        record["gate_passed"] === true &&
        record["red_capture_data_opened"] === true &&
        record["decoder_called"] === false &&
        record["canonical_h2_evidence_authenticated"] === true &&
        record["platform"] == INPUT_GATE_PLATFORM &&
        record["julia"] == string(EXPECTED_JULIA) &&
        record["linux_canary_set_sha256"] == C.linux_canary_set_sha256() &&
        record["pilot_layout_set_sha256"] == C.pilot_layout_set_sha256() &&
        record["predecessor_attempt_id"] == PREDECESSOR_ATTEMPT_ID &&
        record["predecessor_manifest_sha256"] == PREDECESSOR_MANIFEST_SHA256 &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("JADE input gate is invalid or stale"))
    started = validate_input_gate_started()
    record["stage_started_sha256"] == sha_file(input_gate_started_path()) ||
        throw(IntegrityError("JADE input-gate start receipt changed"))
    validate_input_gate_canaries(record["canaries"], plan)
    (; path=target, record, started, sha256=sha_file(target))
end

function run_input_gate(state)
    C.with_named_lock("jade-input-gate"; root=result_root()) do
        target = input_gate_completion_path()
        failure = input_gate_failure_path()
        if artifact_exists(failure) || artifact_exists(target)
            return verify_input_gate(state.plan)
        end
        if artifact_exists(input_gate_started_path())
            validate_input_gate_started()
            error = IntegrityError(
                "JADE input gate started previously without completion; refusing to rerun")
            write_input_gate_failure(error)
            throw(error)
        end
        write_input_gate_started()
        try
            canaries = Base.invokelatest(C.recompute_linux_input_canaries, state.plan)
            completion = Dict{String,Any}(
                "schema_version" => SCHEMA_VERSION,
                "attempt_id" => ATTEMPT_ID,
                "approval_id" => APPROVAL_ID,
                "status" => "complete",
                "gate_passed" => true,
                "red_capture_data_opened" => true,
                "decoder_called" => false,
                "canonical_h2_evidence_authenticated" => true,
                "platform" => INPUT_GATE_PLATFORM,
                "julia" => string(EXPECTED_JULIA),
                "linux_canary_set_sha256" => C.linux_canary_set_sha256(),
                "pilot_layout_set_sha256" => C.pilot_layout_set_sha256(),
                "predecessor_attempt_id" => PREDECESSOR_ATTEMPT_ID,
                "predecessor_manifest_sha256" => PREDECESSOR_MANIFEST_SHA256,
                "canaries" => canaries,
                "stage_started_sha256" => sha_file(input_gate_started_path()),
                "execution_identity_sha256" => execution_identity(),
                "finished_utc" => utc(),
            )
            C.atomic_toml(target, completion; refuse_existing=true)
            verify_input_gate(state.plan)
        catch error
            artifact_exists(target) || write_input_gate_failure(error)
            rethrow()
        end
    end
end

function validate_manifest(plan=C.campaign())
    identity = execution_identity()
    gate = verify_input_gate(plan)
    path = manifest_path()
    isfile(path) && !islink(path) || throw(IntegrityError(
        "result manifest is absent or is not a regular file: $path"))
    record = TOML.parsefile(path)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID &&
        record["status"] == "started" &&
        record["execution_identity_sha256"] == identity &&
        record["source_commit"] == git("rev-parse", "HEAD") &&
        record["runner_sha256"] == sha_file(@__FILE__) &&
        record["protocol_sha256"] == sha_file(PROTOCOL_PATH) &&
        String.(record["pilot_ids"]) == collect(PILOT_IDS) &&
        Int.(record["snr_db"]) == collect(0:2:30) &&
        record["frames_per_cell"] == EXPECTED_FRAMES_PER_CELL &&
        record["expected_cases"] == EXPECTED_CASES &&
        record["capture"] == 1 && record["hydrophone"] == 2 &&
        record["linux_canary_set_sha256"] == C.linux_canary_set_sha256() &&
        record["pilot_layout_set_sha256"] == C.pilot_layout_set_sha256() &&
        record["input_gate_sha256"] == gate.sha256 &&
        record["predecessor_attempt_id"] == PREDECESSOR_ATTEMPT_ID &&
        record["predecessor_manifest_sha256"] == PREDECESSOR_MANIFEST_SHA256 &&
        Dict{String,String}(record["baseline_frames_sha256"]) ==
            BASELINE_FRAMES_SHA256 ||
        throw(IntegrityError("result manifest is invalid or belongs to another run"))
    record
end

function ensure_manifest(plan=C.campaign())
    path = manifest_path()
    if ispath(path) || islink(path)
        return validate_manifest(plan)
    end
    identity = execution_identity()
    gate = verify_input_gate(plan)
    mkpath(result_root())
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "status" => "started",
        "execution_identity_sha256" => identity,
        "source_commit" => git("rev-parse", "HEAD"),
        "runner_sha256" => sha_file(@__FILE__),
        "protocol_sha256" => sha_file(PROTOCOL_PATH),
        "baseline_frames_sha256" => BASELINE_FRAMES_SHA256,
        "pilot_ids" => collect(PILOT_IDS),
        "snr_db" => collect(0:2:30),
        "frames_per_cell" => EXPECTED_FRAMES_PER_CELL,
        "expected_cases" => EXPECTED_CASES,
        "capture" => 1,
        "hydrophone" => 2,
        "linux_canary_set_sha256" => C.linux_canary_set_sha256(),
        "pilot_layout_set_sha256" => C.pilot_layout_set_sha256(),
        "input_gate_sha256" => gate.sha256,
        "predecessor_attempt_id" => PREDECESSOR_ATTEMPT_ID,
        "predecessor_manifest_sha256" => PREDECESSOR_MANIFEST_SHA256,
        "started_utc" => utc(),
    )
    C.atomic_toml(path, record; refuse_existing=true)
    record
end

function validate_source_identity(case, reconstructed)
    reference = context_reference(case, reconstructed)
    reconstructed.acquisition_succeeded === true ||
        throw(IntegrityError("$(case.case_id): reconstruction acquisition failed"))
    reconstructed.baseline_acquisition_succeeded === true ||
        throw(IntegrityError("$(case.case_id): frozen baseline acquisition failed"))
    reconstructed.snapshot == parse(Int, reference["snapshot"]) &&
        case.payload_seed == parse(Int, reference["payload_seed"]) &&
        case.noise_seed == parse(Int, reference["noise_seed"]) &&
        length(reconstructed.payload) == case.shard.pilot.payload_bits ||
        throw(IntegrityError("$(case.case_id): reconstructed scalar identity changed"))
    reconstructed.hashes.payload == reference["payload_sha256"] ||
        throw(IntegrityError("$(case.case_id): reconstructed payload hash changed"))
    if case.snr_db == 0.0 && case.frame == 1
        canary = C.LINUX_H2_CANARIES[case.shard.pilot.id]
        for stem in (:payload, :transmitted, :replayed, :noise, :received, :corrected)
            getproperty(reconstructed.hashes, stem) == getproperty(canary, stem) ||
                throw(IntegrityError(
                    "$(case.case_id): Linux canary changed at $(string(stem))"))
        end
        reconstructed.snapshot == canary.snapshot &&
            isequal(reconstructed.reference_power, canary.reference_power) ||
            throw(IntegrityError("$(case.case_id): Linux canary scalar identity changed"))
    end
    true
end

context_reference(case, reconstructed) =
    reconstructed.context.references[(case.snr_db, case.frame)]

function make_row(case, reconstructed, outcome, reconstruct_timed)
    reference = context_reference(case, reconstructed)
    errors = Int(outcome.errors)
    decoded_bits = length(reconstructed.payload)
    length(outcome.decoded) == decoded_bits ||
        throw(IntegrityError("$(case.case_id): decoder returned the wrong word length"))
    errors == count(outcome.decoded .!= reconstructed.payload) ||
        throw(IntegrityError("$(case.case_id): decoder error count is inconsistent"))
    0 <= errors <= decoded_bits ||
        throw(IntegrityError("$(case.case_id): decoder error count is invalid"))
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "execution_identity_sha256" => execution_identity(),
        "input_gate_sha256" => sha_file(input_gate_completion_path()),
        "receiver" => "jade",
        "case_id" => case.case_id,
        "pilot_id" => case.shard.pilot.id,
        "pilot_percent" => case.shard.pilot.label_percent,
        "fft_length" => 1024,
        "snr_db" => case.snr_db,
        "capture" => case.shard.capture.index,
        "hydrophone" => case.shard.hydrophone,
        "frame" => case.frame,
        "snapshot" => reconstructed.snapshot,
        "payload_seed" => case.payload_seed,
        "noise_seed" => case.noise_seed,
        "payload_bits" => decoded_bits,
        "baseline_manifest_sha256" => reconstructed.context.reference_sha256,
        "capture_sha256" => case.shard.capture.sha256,
        "payload_sha256" => reconstructed.hashes.payload,
        "transmitted_sha256" => reconstructed.hashes.transmitted,
        "replayed_sha256" => reconstructed.hashes.replayed,
        "noise_sha256" => reconstructed.hashes.noise,
        "received_sha256" => reconstructed.hashes.received,
        "corrected_sha256" => reconstructed.hashes.corrected,
        "historical_baseline_payload_sha256" => reference["payload_sha256"],
        "historical_baseline_transmitted_sha256" =>
            reference["transmitted_sha256"],
        "historical_baseline_replayed_sha256" => reference["replayed_sha256"],
        "historical_baseline_noise_sha256" => reference["noise_sha256"],
        "historical_baseline_received_sha256" => reference["received_sha256"],
        "historical_baseline_corrected_sha256" => reference["corrected_sha256"],
        "acquisition_succeeded" => true,
        "status" => "decoded",
        "bit_errors" => errors,
        "decoded_bits" => decoded_bits,
        "ber" => errors / decoded_bits,
        "frame_success" => errors == 0,
        "crc_valid" => Bool(outcome.crc_valid),
        "syndrome" => Int(outcome.syndrome),
        "syndrome_valid" => Int(outcome.syndrome) == 0,
        "known_bits_valid" => Bool(outcome.known_bits_valid),
        "codeword_valid" => Bool(outcome.codeword_valid),
        "strict_accepted" => Bool(outcome.strict_accepted),
        "cfo" => Float64(outcome.cfo),
        "reconstruction_seconds" => Float64(reconstruct_timed.time),
        "decode_seconds" => Float64(outcome.seconds),
        "total_seconds" => Float64(reconstruct_timed.time + outcome.seconds),
        "reconstruction_allocated_bytes" => Int(reconstruct_timed.bytes),
        "decode_allocated_bytes" => Int(outcome.allocated_bytes),
        "truth_payload_sha256" => reconstructed.hashes.payload,
        "returned_payload_sha256" => latest_call(
            reconstructed.context.support, :sha_payload, outcome.decoded),
        "completed_utc" => utc(),
    )
end

function validate_row(case, row::AbstractDict)
    Set(string.(keys(row))) == Set(FRAME_COLUMNS) &&
        length(row) == length(FRAME_COLUMNS) ||
        throw(IntegrityError("$(case.case_id): stored row schema changed"))
    expected = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "execution_identity_sha256" => execution_identity(),
        "input_gate_sha256" => sha_file(input_gate_completion_path()),
        "receiver" => "jade",
        "case_id" => case.case_id,
        "pilot_id" => case.shard.pilot.id,
        "pilot_percent" => case.shard.pilot.label_percent,
        "fft_length" => 1024,
        "snr_db" => case.snr_db,
        "capture" => 1,
        "hydrophone" => 2,
        "frame" => case.frame,
        "payload_seed" => case.payload_seed,
        "noise_seed" => case.noise_seed,
        "payload_bits" => case.shard.pilot.payload_bits,
        "baseline_manifest_sha256" => BASELINE_FRAMES_SHA256[case.shard.pilot.id],
        "capture_sha256" => case.shard.capture.sha256,
        "acquisition_succeeded" => true,
        "status" => "decoded",
    )
    reference = baseline_reference(case)
    merge!(expected, Dict{String,Any}(
        "snapshot" => parse(Int, reference["snapshot"]),
        "payload_sha256" => reference["payload_sha256"],
        "truth_payload_sha256" => reference["payload_sha256"],
        "historical_baseline_payload_sha256" => reference["payload_sha256"],
        "historical_baseline_transmitted_sha256" =>
            reference["transmitted_sha256"],
        "historical_baseline_replayed_sha256" => reference["replayed_sha256"],
        "historical_baseline_noise_sha256" => reference["noise_sha256"],
        "historical_baseline_received_sha256" => reference["received_sha256"],
        "historical_baseline_corrected_sha256" => reference["corrected_sha256"],
    ))
    for (key, value) in expected
        get(row, key, nothing) == value || throw(IntegrityError(
            "$(case.case_id): stored row differs at $key"))
    end
    errors = row["bit_errors"]
    bits = row["decoded_bits"]
    errors isa Integer && bits == case.shard.pilot.payload_bits &&
        0 <= errors <= bits && row["ber"] == errors / bits &&
        row["frame_success"] == (errors == 0) ||
        throw(IntegrityError("$(case.case_id): stored BER fields are inconsistent"))
    all(isfinite, (row["cfo"], row["reconstruction_seconds"],
                   row["decode_seconds"], row["total_seconds"])) ||
        throw(IntegrityError("$(case.case_id): stored timing/CFO is nonfinite"))
    row["total_seconds"] == row["reconstruction_seconds"] + row["decode_seconds"] ||
        throw(IntegrityError("$(case.case_id): total time is inconsistent"))
    row["syndrome_valid"] == (row["syndrome"] == 0) ||
        throw(IntegrityError("$(case.case_id): syndrome validity is inconsistent"))
    row["strict_accepted"] == (errors == 0 && row["crc_valid"] &&
        row["codeword_valid"] && row["known_bits_valid"] && row["syndrome"] == 0) ||
        throw(IntegrityError("$(case.case_id): strict acceptance is inconsistent"))
    row["reconstruction_allocated_bytes"] >= 0 &&
        row["decode_allocated_bytes"] >= 0 ||
        throw(IntegrityError("$(case.case_id): allocation count is invalid"))
    for key in ("payload_sha256", "transmitted_sha256", "replayed_sha256",
                "noise_sha256", "received_sha256", "corrected_sha256",
                "returned_payload_sha256")
        value = row[key]
        value isa AbstractString && occursin(r"^[0-9a-f]{64}$", value) ||
            throw(IntegrityError("$(case.case_id): stored $key is not a SHA-256"))
    end
    if case.snr_db == 0.0 && case.frame == 1
        canary = C.linux_canary_records()[case.shard.pilot.id]
        for stem in ("payload", "transmitted", "replayed", "noise", "received",
                     "corrected")
            key = "$(stem)_sha256"
            row[key] == canary[key] || throw(IntegrityError(
                "$(case.case_id): Linux canary hash changed at $key"))
        end
        row["snapshot"] == canary["snapshot"] || throw(IntegrityError(
            "$(case.case_id): Linux canary snapshot changed"))
    end
    true
end

const BASELINE_CACHE = Dict{String,Any}()

function baseline_reference(case)
    pilot_id = case.shard.pilot.id
    references = get!(BASELINE_CACHE, pilot_id) do
        source = C.baseline_references(case.shard)
        source.sha256 == BASELINE_FRAMES_SHA256[pilot_id] ||
            throw(IntegrityError("frozen $pilot_id baseline frames.csv changed"))
        source.references
    end
    references[(case.snr_db, case.frame)]
end

function validate_case(case)
    path = case_path(case)
    isfile(path) && !islink(path) || throw(IntegrityError(
        "missing or non-regular JADE receipt: $(case.case_id)"))
    receipt = TOML.parsefile(path)
    receipt["schema_version"] == SCHEMA_VERSION &&
        receipt["attempt_id"] == ATTEMPT_ID &&
        receipt["case_id"] == case.case_id &&
        receipt["input_gate_sha256"] == sha_file(input_gate_completion_path()) &&
        receipt["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("$(case.case_id): receipt identity changed"))
    row = Dict{String,Any}(string(key) => value for (key, value) in receipt["row"])
    receipt["row_sha256"] == row_digest(row) ||
        throw(IntegrityError("$(case.case_id): row digest changed"))
    validate_row(case, row)
    (; path, receipt, row, sha256=sha_file(path))
end

function run_case(context, decode, case)
    path = case_path(case)
    if isfile(path) && !islink(path)
        validate_case(case)
        return :skipped
    elseif ispath(path) || islink(path)
        throw(IntegrityError("invalid case-receipt target: $path"))
    end
    reconstruct_timed = @timed Base.invokelatest(C.reconstruct_case, context, case)
    reconstructed = reconstruct_timed.value
    validate_source_identity(case, reconstructed)
    decoder_input = copy(reconstructed.corrected)
    input_hash = latest_call(reconstructed.context.support, :sha_signal, decoder_input)
    input_hash == reconstructed.hashes.corrected ||
        throw(IntegrityError("$(case.case_id): JADE input hash changed before decode"))
    outcome = Base.invokelatest(decode, "jade_bp", reconstructed.context.jade,
        reconstructed.payload, decoder_input, reconstructed.context.settings)
    latest_call(reconstructed.context.support, :sha_signal, decoder_input) == input_hash ||
        throw(IntegrityError("$(case.case_id): JADE modified its input waveform"))
    row = make_row(case, reconstructed, outcome, reconstruct_timed)
    receipt = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => case.case_id,
        "input_gate_sha256" => sha_file(input_gate_completion_path()),
        "execution_identity_sha256" => execution_identity(),
        "row_sha256" => row_digest(row),
        "row" => row,
    )
    C.atomic_toml(path, receipt; refuse_existing=true)
    validate_case(case)
    :completed
end

function run_shard(pilot_id::AbstractString, plan, backend)
    pilot_id in PILOT_IDS || throw(ArgumentError(
        "pilot must be one of $(join(PILOT_IDS, '|'))"))
    verify_input_gate(plan)
    validate_manifest(plan)
    shard = C.select_shard(pilot_id, "red1", "h2", plan)
    context = Base.invokelatest(C.make_shard_context, shard, plan)
    decode = Base.invokelatest(getproperty, backend.R, :degree_decode)
    cases = C.cases_for(shard, plan)
    length(cases) == EXPECTED_CASES_PER_PILOT ||
        throw(IntegrityError("$pilot_id case count changed"))
    completed = skipped = 0
    for (index, case) in enumerate(cases)
        state = run_case(context, decode, case)
        completed += state === :completed
        skipped += state === :skipped
        if index == 1 || index % 10 == 0 || index == length(cases)
            @printf("%s progress %d/%d new=%d resumed=%d last=%s\n",
                pilot_id, index, length(cases), completed, skipped, case.case_id)
            flush(stdout)
        end
    end
    @printf("%s complete new=%d resumed=%d\n", pilot_id, completed, skipped)
    flush(stdout)
    nothing
end

function all_cases(plan)
    cases = [case for case in plan.cases if case.shard.pilot.id in PILOT_IDS &&
        case.shard.capture.index == 1 && case.shard.hydrophone == 2]
    length(cases) == EXPECTED_CASES || throw(IntegrityError("case matrix changed"))
    cases
end

function write_once_or_verify(path::AbstractString, text::AbstractString)
    if isfile(path) && !islink(path)
        read(path, String) == text ||
            throw(IntegrityError("refusing to replace changed aggregate: $path"))
    elseif ispath(path) || islink(path)
        throw(IntegrityError("invalid aggregate target: $path"))
    else
        C.atomic_text(path, text)
    end
    path
end

const COVERAGE_COLUMNS = ["pilot_id", "pilot_percent", "snr_db", "frames",
    "bit_errors", "decoded_bits", "ber", "zero_observed_errors",
    "strict_accepted_frames"]

function sort_and_validate_rows!(rows)
    sort!(rows; by=row -> (findfirst(==(row["pilot_id"]), PILOT_IDS),
                            row["snr_db"], row["frame"]))
    length(rows) == EXPECTED_CASES &&
        length(unique(row["case_id"] for row in rows)) == EXPECTED_CASES ||
        throw(IntegrityError("aggregate case coverage changed"))
    rows
end

function coverage_rows(rows)
    coverage = Dict{String,Any}[]
    for pilot_id in PILOT_IDS, snr in Float64.(0:2:30)
        group = [row for row in rows if row["pilot_id"] == pilot_id &&
                                      row["snr_db"] == snr]
        length(group) == EXPECTED_FRAMES_PER_CELL || throw(IntegrityError(
            "$pilot_id SNR $snr has $(length(group)) rows, expected 47"))
        decoded_bits = sum(Int(row["decoded_bits"]) for row in group)
        bit_errors = sum(Int(row["bit_errors"]) for row in group)
        push!(coverage, Dict{String,Any}(
            "pilot_id" => pilot_id,
            "pilot_percent" => only(unique(row["pilot_percent"] for row in group)),
            "snr_db" => snr,
            "frames" => length(group),
            "bit_errors" => bit_errors,
            "decoded_bits" => decoded_bits,
            "ber" => bit_errors / decoded_bits,
            "zero_observed_errors" => bit_errors == 0,
            "strict_accepted_frames" => count(row["strict_accepted"] for row in group),
        ))
    end
    coverage
end

function case_receipt_set_sha256(cases)
    lines = String[]
    for case in cases
        path = case_path(case)
        isfile(path) && !islink(path) || throw(IntegrityError(
            "missing or non-regular JADE receipt: $(case.case_id)"))
        push!(lines, "$(case.case_id)\t$(sha_file(path))")
    end
    sha_text(join(lines, "\n") * "\n")
end

function aggregate(plan)
    gate = verify_input_gate(plan)
    validate_manifest(plan)
    cases = all_cases(plan)
    rows = sort_and_validate_rows!([validate_case(case).row for case in cases])
    coverage = coverage_rows(rows)
    write_once_or_verify(frames_path(), C.csv_text(rows, FRAME_COLUMNS))
    write_once_or_verify(coverage_path(), C.csv_text(coverage, COVERAGE_COLUMNS))
    if isfile(completion_path()) && !islink(completion_path())
        validate(plan)
        return completion_path()
    elseif ispath(completion_path()) || islink(completion_path())
        throw(IntegrityError("invalid aggregate completion target: $(completion_path())"))
    end
    completion = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "status" => "complete",
        "execution_identity_sha256" => execution_identity(),
        "linux_canary_set_sha256" => C.linux_canary_set_sha256(),
        "pilot_layout_set_sha256" => C.pilot_layout_set_sha256(),
        "input_gate_sha256" => gate.sha256,
        "case_count" => length(rows),
        "pilot_ids" => collect(PILOT_IDS),
        "snr_db" => collect(0:2:30),
        "frames_per_cell" => EXPECTED_FRAMES_PER_CELL,
        "predecessor_attempt_id" => PREDECESSOR_ATTEMPT_ID,
        "predecessor_manifest_sha256" => PREDECESSOR_MANIFEST_SHA256,
        "manifest_sha256" => sha_file(manifest_path()),
        "case_receipt_set_sha256" => case_receipt_set_sha256(cases),
        "frames_csv_sha256" => sha_file(frames_path()),
        "coverage_csv_sha256" => sha_file(coverage_path()),
        "baseline_frames_sha256" => BASELINE_FRAMES_SHA256,
        "finished_utc" => utc(),
    )
    C.atomic_toml(completion_path(), completion; refuse_existing=true)
    completion_path()
end

function validate(plan)
    gate = verify_input_gate(plan)
    validate_manifest(plan)
    cases = all_cases(plan)
    rows = sort_and_validate_rows!([validate_case(case).row for case in cases])
    coverage = coverage_rows(rows)
    all(path -> isfile(path) && !islink(path),
        (frames_path(), coverage_path(), completion_path())) ||
        throw(IntegrityError("aggregate output is incomplete or non-regular"))
    read(frames_path(), String) == C.csv_text(rows, FRAME_COLUMNS) ||
        throw(IntegrityError("frames.csv does not equal the authenticated receipts"))
    read(coverage_path(), String) == C.csv_text(coverage, COVERAGE_COLUMNS) ||
        throw(IntegrityError("coverage.csv does not equal the authenticated receipts"))
    record = TOML.parsefile(completion_path())
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID && record["status"] == "complete" &&
        record["execution_identity_sha256"] == execution_identity() &&
        record["linux_canary_set_sha256"] == C.linux_canary_set_sha256() &&
        record["pilot_layout_set_sha256"] == C.pilot_layout_set_sha256() &&
        record["input_gate_sha256"] == gate.sha256 &&
        record["case_count"] == EXPECTED_CASES &&
        String.(record["pilot_ids"]) == collect(PILOT_IDS) &&
        Int.(record["snr_db"]) == collect(0:2:30) &&
        record["frames_per_cell"] == EXPECTED_FRAMES_PER_CELL &&
        record["predecessor_attempt_id"] == PREDECESSOR_ATTEMPT_ID &&
        record["predecessor_manifest_sha256"] == PREDECESSOR_MANIFEST_SHA256 &&
        record["manifest_sha256"] == sha_file(manifest_path()) &&
        record["case_receipt_set_sha256"] == case_receipt_set_sha256(cases) &&
        record["frames_csv_sha256"] == sha_file(frames_path()) &&
        record["coverage_csv_sha256"] == sha_file(coverage_path()) &&
        Dict{String,String}(record["baseline_frames_sha256"]) ==
            BASELINE_FRAMES_SHA256 ||
        throw(IntegrityError("aggregate completion is invalid"))
    println("validated $EXPECTED_CASES JADE cases: ", completion_path())
    record
end

function preflight()
    state = verify_environment(; verify_captures=true)
    gate = run_input_gate(state)
    ensure_manifest(state.plan)
    println("preflight passed; execution_identity_sha256=", execution_identity())
    println("input_gate_sha256=", gate.sha256)
    println("result_root=", result_root())
    state
end

function run_all()
    state = preflight()
    C.with_route3_lock() do
        backend = C.load_backend()
        for pilot_id in PILOT_IDS
            run_shard(pilot_id, state.plan, backend)
        end
        aggregate(state.plan)
    end
    validate(state.plan)
end

function main(args=ARGS)
    command = isempty(args) ? "run-all" : args[1]
    if command == "preflight"
        preflight()
    elseif command == "run-all"
        run_all()
    elseif command == "run-shard"
        length(args) == 2 || error("usage: run-shard p025|p05|p075|p12|p15")
        state = preflight()
        C.with_route3_lock() do
            run_shard(args[2], state.plan, C.load_backend())
        end
    elseif command == "aggregate"
        state = preflight()
        aggregate(state.plan)
        validate(state.plan)
    elseif command == "validate"
        state = verify_environment(; verify_captures=false)
        validate(state.plan)
    else
        error("unknown command: $command")
    end
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    JADEBERControl.main()
end

