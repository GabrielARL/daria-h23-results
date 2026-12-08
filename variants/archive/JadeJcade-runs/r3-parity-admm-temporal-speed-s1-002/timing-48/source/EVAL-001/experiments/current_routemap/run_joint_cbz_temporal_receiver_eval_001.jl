#!/usr/bin/env julia
# Frozen, paired 48-case evaluation of the TEMPORAL-001 objective and
# RECEIVER-001 operator.  This file deliberately contains no competitor
# construction, objective-ranking pass, or parameter search.

module TEMPORALRXEVAL001Runner

using Dates, FFTW, LinearAlgebra, Printf, Random, Serialization, SHA, Statistics, TOML
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_temporal_receiver_red4_001.jl"))
const RED4RX = TEMPORALRXRED4001Runner
const RXR = RED4RX.RXR
const T = RXR.T
const B = RXR.B
const R = RXR.R
const JT = RXR.JT
const RX = RXR.RX
const JC = RXR.JC
const CORE = RXR.CORE

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001"
const WORKTREE =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-eval-20261017"
const BRANCH = "codex/r3-temporal-eval-20261017"
const EXPECTED_HEAD = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-eval-001"
const ENVIRONMENT = "/tmp/jade-r3-parity-admm-temporal-001-env"
const RUNTIME_WORKTREE =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017"
const EXPECTED_JULIA_EXECUTABLE =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const EXCLUSIVE_LOCK = "/tmp/jadejcade-r3-exclusive.lock"
const EXCLUSIVE_LOCK_FD = 9
const CASE_MANIFEST = joinpath(HERE,
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.cases.toml")
const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.md")
const EXTERNAL_LOCK = joinpath(HERE,
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256"
const EXTERNAL_LOCK_ENTRY_COUNT = 111
const EXPECTED_PROJECT_SHA256 =
    "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3"
const EXPECTED_MANIFEST_SHA256 =
    "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c"
const EXPECTED_LEDGER_SHA256 =
    "18361adf3cf4201ad53cdb727bf1b8301663070a19e1e559c68dba06da9d3b8b"
const LEDGER =
    "/home/gabiel/.codex/skills/jadejcade-route2-milestone/references/attempt-ledger.md"
const RED4_RESULT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001/red4"
const RED4_COMPLETION_SHA256 =
    "fe5d9f501b357b917c4647ab22e6e78dfa353ae28825609a6e66cd8866fe6080"
const RED4_MANIFEST_SHA256 =
    "33be67a9019d49865fb64fdf2d17349adb9931dc1140ed235481ff1153703288"
const RED4_PRIOR_SHA256 =
    "83a8ad28647eeeb3e535271d80f4892c5fe89a439da8624fe818a1be0514713b"
const CONFIG_SEED = 4
const SNR_DB = 18.0
const CAMPAIGN_FRAMES = 47
const CAPTURES = 1:4
const HYDROPHONES = 1:3
const FRAMES = (2, 17, 32, 47)
const CASE_COUNT = 48
const MAX_UPDATES = RXR.MAX_UPDATES
const PAYLOAD_BITS = T.PAYLOAD_BITS
const MEASURED_MARKER = B.MEASURED_MARKER

const NEW_FILES = (
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.md",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.cases.toml",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256",
    "dryrun_joint_cbz_temporal_receiver_eval_001.jl",
    "run_joint_cbz_temporal_receiver_eval_001.jl",
    "test_run_joint_cbz_temporal_receiver_eval_001.jl",
)
const LINEAGE_FILES = RED4RX.EXPECTED_CURRENT_ROUTEMAP_FILES
const EXPECTED_CURRENT_ROUTEMAP_FILES = Tuple(sort!(unique(vcat(
    collect(LINEAGE_FILES), collect(NEW_FILES)))))

const sha_file = T.sha_file
const complex_array_sha256 = T.complex_array_sha256
const utc = T.utc
const write_toml = T.write_toml
const write_rows = T.write_rows
real_array_sha256(values) =
    bytes2hex(sha256(reinterpret(UInt8, vec(Float64.(values)))))

struct EvaluationCaseSpec
    case_id::String
    capture::Int
    name::String
    hydrophone::Int
    frame::Int
    snr_db::Float64
    payload_seed::Int
    noise_seed::Int
    capture_path::String
    capture_sha256::String
    capture_bytes::Int
end

struct IntegrityStop <: Exception
    message::String
end
Base.showerror(io::IO, err::IntegrityStop) = print(io, err.message)

case_id(capture, hydrophone, frame) =
    @sprintf("red%d-h%d-f%02d", capture, hydrophone, frame)
payload_seed(capture, frame) = CONFIG_SEED + 100_000 * capture + frame
noise_seed(capture, hydrophone, frame) =
    CONFIG_SEED + 10_000_000 + 100_000 * capture + 1_000 * hydrophone + frame

git(args...) = readchomp(Cmd(vcat(
    String["git", "-C", WORKTREE], collect(string.(args)))))

function manifest_specs(path::AbstractString=CASE_MANIFEST)
    raw = TOML.parsefile(path)
    raw["attempt_id"] == ATTEMPT_ID || error("case manifest names another attempt")
    raw["configuration_seed"] == CONFIG_SEED || error("configuration seed changed")
    raw["snr_db"] == SNR_DB || error("SNR changed")
    raw["campaign_frames"] == CAMPAIGN_FRAMES || error("campaign frame count changed")
    Int.(raw["captures"]) == collect(CAPTURES) || error("capture set changed")
    Int.(raw["hydrophones"]) == collect(HYDROPHONES) || error("hydrophone set changed")
    Int.(raw["frames"]) == collect(FRAMES) || error("frame set changed")
    captures = Dict(Int(row["index"]) => row for row in raw["capture"])
    specs = EvaluationCaseSpec[]
    for capture in CAPTURES, hydrophone in HYDROPHONES, frame in FRAMES
        entry = captures[capture]
        push!(specs, EvaluationCaseSpec(
            case_id(capture, hydrophone, frame), capture, String(entry["name"]),
            hydrophone, frame, SNR_DB, payload_seed(capture, frame),
            noise_seed(capture, hydrophone, frame), String(entry["path"]),
            String(entry["sha256"]), Int(entry["bytes"])))
    end
    length(specs) == CASE_COUNT == raw["case_count"] || error("case count changed")
    getfield.(specs, :case_id) == String.(raw["case_order"]) ||
        error("case ordering changed")
    length(unique(getfield.(specs, :case_id))) == CASE_COUNT ||
        error("case manifest repeats a tuple")
    isempty(intersect(Set(getfield.(specs, :case_id)),
        Set(String.(raw["excluded_seen_r3c_cases"])))) ||
        error("case manifest includes an R3C-exposed tuple")
    (; raw, specs)
end

function source_files()
    Set(readdir(HERE)) == Set(EXPECTED_CURRENT_ROUTEMAP_FILES) ||
        error("current_routemap file set changed")
    files = [joinpath("experiments", "current_routemap", name)
             for name in EXPECTED_CURRENT_ROUTEMAP_FILES]
    for name in ("joint_parity_admm.jl", "joint_persistent_bethe.jl", "plan.toml",
                 "run_check_degree_curve.jl", "run_joint_persistent_bethe_gate.jl",
                 "run_paired.jl", "run_paper_graph.jl")
        push!(files, joinpath("experiments", "jade_red12", name))
    end
    for (root, _, names) in walkdir(joinpath(WORKTREE, "src")), name in names
        endswith(name, ".jl") && push!(files, relpath(joinpath(root, name), WORKTREE))
    end
    append!(files, keys(T.JADEJCADE_RUNTIME_FILES))
    push!(files, "Project.toml")
    sort!(unique(files))
end

function runtime_source_files()
    files = String["Project.toml"]
    for (root, _, names) in walkdir(joinpath(RUNTIME_WORKTREE, "src")), name in names
        endswith(name, ".jl") && push!(files, relpath(joinpath(root, name), RUNTIME_WORKTREE))
    end
    append!(files, keys(T.JADEJCADE_RUNTIME_FILES))
    sort!(unique(files))
end

function expected_external_lock_paths()
    paths = filter(!=(EXTERNAL_LOCK_RELATIVE), source_files())
    append!(paths, [joinpath(ENVIRONMENT, name) for name in ("Project.toml", "Manifest.toml")])
    append!(paths, [joinpath(RUNTIME_WORKTREE, relative) for relative in runtime_source_files()])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT, relative)
                    for relative in keys(T.SONIQUE_RUNTIME_FILES)])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT, T.JADECORE_RELATIVE_ROOT, relative)
                    for relative in keys(T.JADECORE_RUNTIME_FILES)])
    append!(paths, [spec.capture_path for spec in manifest_specs().specs])
    append!(paths, [joinpath(RED4_RESULT, name)
                    for name in ("completion.toml", "manifest.toml", "prior.toml")])
    sort!(unique(paths))
end

function verify_external_lock()
    isfile(EXTERNAL_LOCK) || error("external SHA-256 lock is missing")
    entries = Pair{String,String}[]
    for line in split(chomp(read(EXTERNAL_LOCK, String)), '\n')
        found = match(r"^([0-9a-f]{64})  (.+)$", line)
        found === nothing && error("malformed external SHA-256 lock line: $line")
        push!(entries, found.captures[2] => found.captures[1])
    end
    length(entries) == EXTERNAL_LOCK_ENTRY_COUNT ||
        error("external lock entry count changed")
    length(unique(first.(entries))) == length(entries) || error("external lock repeats a path")
    Set(first.(entries)) == Set(expected_external_lock_paths()) ||
        error("external lock path set differs from the registered set")
    stdout = IOBuffer(); stderr = IOBuffer()
    command = Cmd(Cmd(["sha256sum", "--strict", "-c", EXTERNAL_LOCK_RELATIVE]); dir=WORKTREE)
    process = run(pipeline(ignorestatus(command), stdout=stdout, stderr=stderr))
    output = String(take!(stdout)); errors = String(take!(stderr))
    success(process) || error("external SHA-256 check failed:\n$output$errors")
    isempty(errors) || error("external SHA-256 check wrote stderr:\n$errors")
    (; entries=Dict(entries), entry_count=length(entries), output,
       lock_sha256=sha_file(EXTERNAL_LOCK))
end

function verify_authorization()
    sha_file(joinpath(RED4_RESULT, "completion.toml")) == RED4_COMPLETION_SHA256 ||
        error("Red-4 completion changed")
    sha_file(joinpath(RED4_RESULT, "manifest.toml")) == RED4_MANIFEST_SHA256 ||
        error("Red-4 manifest changed")
    sha_file(joinpath(RED4_RESULT, "prior.toml")) == RED4_PRIOR_SHA256 ||
        error("Red-4 prior changed")
    completion = TOML.parsefile(joinpath(RED4_RESULT, "completion.toml"))
    completion["attempt_id"] == RED4RX.ATTEMPT_ID || error("wrong Red-4 attempt")
    completion["status"] == "complete" && completion["gate_passed"] === true &&
        completion["correctness_gate_passed"] === true &&
        completion["numerical_gate_passed"] === true &&
        completion["blind_end_to_end_decode_one_frame"] === true ||
        error("Red-4 receiver did not pass its frozen gate")
    completion["decoder_calls"] == 0 && completion["bp_calls"] == 0 &&
        completion["minsum_calls"] == 0 || error("Red-4 candidate used a decoder")
    completion
end

function verify_exclusive_lock()
    get(ENV, "R3_EXCLUSIVE_LOCK_FD", "") == string(EXCLUSIVE_LOCK_FD) ||
        error("R3_EXCLUSIVE_LOCK_FD must name descriptor $EXCLUSIVE_LOCK_FD")
    descriptor = "/proc/self/fd/$EXCLUSIVE_LOCK_FD"
    ispath(descriptor) || error("exclusive-lock descriptor is not open")
    realpath(descriptor) == realpath(EXCLUSIVE_LOCK) ||
        error("descriptor $EXCLUSIVE_LOCK_FD does not name $EXCLUSIVE_LOCK")
    # LOCK_EX | LOCK_NB on the inherited open-file description succeeds only
    # when this invocation owns the lock (or can atomically acquire it now).
    result = ccall(:flock, Cint, (Cint, Cint), EXCLUSIVE_LOCK_FD, 2 | 4)
    result == 0 || error("exclusive lock is not owned by this invocation")
    flock_lines = isfile("/proc/locks") ?
        filter(line -> occursin("FLOCK", line), readlines("/proc/locks")) : String[]
    (; descriptor=EXCLUSIVE_LOCK_FD, target=realpath(descriptor),
       verified=true, process_id=getpid(), proc_lock_snapshot=flock_lines)
end

function verify_copied_lineage()
    archive = joinpath(RED4_RESULT, "source", "experiments", "current_routemap")
    for name in LINEAGE_FILES
        current = joinpath(HERE, name)
        frozen = joinpath(archive, name)
        isfile(frozen) || error("Red-4 source archive lacks $name")
        sha_file(current) == sha_file(frozen) || error("copied Red-4 lineage changed: $name")
    end
    true
end

function verify_untracked_files()
    expected = Set(joinpath("experiments", "current_routemap", name)
        for name in EXPECTED_CURRENT_ROUTEMAP_FILES)
    text = git("ls-files", "--others", "--exclude-standard")
    observed = Set(filter(!isempty, split(text, '\n')))
    observed == expected || error("untracked worktree set differs from the registered set")
    true
end

function preflight_common(; require_result_absent::Bool)
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    realpath(Base.julia_cmd().exec[1]) == realpath(EXPECTED_JULIA_EXECUTABLE) ||
        error("wrong Julia executable")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("wrong SONIQUE_ROOT")
    exclusive_lock = verify_exclusive_lock()
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    realpath(pwd()) == realpath(WORKTREE) || error("wrong working directory")
    git("rev-parse", "HEAD") == EXPECTED_HEAD || error("wrong HEAD")
    git("branch", "--show-current") == BRANCH || error("wrong branch")
    isempty(git("status", "--porcelain", "--untracked-files=no")) ||
        error("tracked worktree changes are not permitted")
    verify_untracked_files()
    realpath(dirname(Base.active_project())) == realpath(ENVIRONMENT) || error("wrong Julia project")
    runtime_root = realpath(dirname(dirname(pathof(JadeJcade))))
    runtime_root == realpath(RUNTIME_WORKTREE) || error("JadeJcade loaded from another checkout")
    readchomp(`git -C $RUNTIME_WORKTREE rev-parse HEAD`) == EXPECTED_HEAD ||
        error("runtime JadeJcade checkout is at another HEAD")
    isempty(readchomp(`git -C $RUNTIME_WORKTREE status --porcelain --untracked-files=no`)) ||
        error("tracked runtime JadeJcade files changed")
    for relative in runtime_source_files()
        sha_file(joinpath(RUNTIME_WORKTREE, relative)) == sha_file(joinpath(WORKTREE, relative)) ||
            error("runtime JadeJcade source differs from the registered worktree: $relative")
    end
    sha_file(joinpath(ENVIRONMENT, "Project.toml")) == EXPECTED_PROJECT_SHA256 ||
        error("environment Project.toml changed")
    sha_file(joinpath(ENVIRONMENT, "Manifest.toml")) == EXPECTED_MANIFEST_SHA256 ||
        error("environment Manifest.toml changed")
    ledger_text = read(LEDGER, String)
    occursin("R3-PARITY-ADMM-TEMPORAL-RED4-001", ledger_text) &&
        occursin("R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001", ledger_text) ||
        error("canonical ledger lacks the authorizing Red-4 terminal entries")
    sonique_head = readchomp(`git -C $(R.EXPECTED_SONIQUE_ROOT) rev-parse HEAD`)
    sonique_head == R.EXPECTED_SONIQUE_HEAD || error("wrong Sonique HEAD")
    isempty(readchomp(`git -C $(R.EXPECTED_SONIQUE_ROOT) status --porcelain --untracked-files=no`)) ||
        error("tracked Sonique files changed")
    require_result_absent && (ispath(RESULT_ROOT) || islink(RESULT_ROOT)) &&
        error("registered result root already exists")
    verify_copied_lineage()
    cases = manifest_specs()
    authorization = verify_authorization()
    external_lock = verify_external_lock()
    (; cases, authorization, external_lock, exclusive_lock,
       julia=string(VERSION), head=EXPECTED_HEAD,
       branch=BRANCH, registration_ledger_sha256=EXPECTED_LEDGER_SHA256,
       execution_ledger_sha256=sha_file(LEDGER), execution=R.execution_record(ARGS))
end

"""Enter the measured constructor in the latest world after support modules load."""
function reconstruct_case(spec::EvaluationCaseSpec, paper; loader=reconstruct_case_loaded)
    Base.invokelatest(loader, spec, paper)
end

"""Reconstruct one fixed tuple; case selection uses no word or objective score."""
function reconstruct_case_loaded(spec::EvaluationCaseSpec, paper)
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(T.EXPECTED_CONFIG_PATH)
    R.check_geometry(settings)
    settings.seed == CONFIG_SEED || error("configuration seed changed")
    settings.frames == CAMPAIGN_FRAMES || error("configuration frame count changed")
    settings.nbits == PAYLOAD_BITS || error("payload length changed")
    receivers = R.build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    graph = R.paper_graph_evidence(code)
    graph.parity_sha256 == T.EXPECTED_GRAPH_SHA256 || error("graph changed")
    capture_entry = R.selected_capture(T.EXPECTED_DATA_DIR, spec.capture, support)
    capture_entry.path == spec.capture_path || throw(IntegrityStop("capture path mismatch"))
    capture_entry.sha256 == spec.capture_sha256 || throw(IntegrityStop("capture hash mismatch"))
    capture_entry.bytes == spec.capture_bytes || throw(IntegrityStop("capture size mismatch"))
    layouts = CORE._frame_layouts(candidate, settings.fs)
    length(layouts) == 5 || error("OFDM-symbol count changed")
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = R.acquisition_guard(jade, settings, lfm)
    payload = rand(MersenneTwister(spec.payload_seed), Bool, settings.nbits)
    transmitted = lfm.wrap(JadeJcade.modulate(jade, payload, settings.fc, settings.fs), geometry)
    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=spec.hydrophone, name=spec.name)
    channel_samples = length(support.channel_input(transmitted, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    snapshot = schedule.starts[spec.frame]
    guarded = support.apply_capture(capture,
        support.channel_input(transmitted, capture.fs, settings.fs); snapshot)
    replayed = support.modem_output(guarded, capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    noise_power = reference_power / 10.0^(spec.snr_db / 10.0)
    noise = sqrt(noise_power) .*
        randn(MersenneTwister(spec.noise_seed), ComplexF64, length(replayed))
    received = replayed + noise
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || throw(IntegrityStop("two-LFM acquisition failed"))
    corrected = acquired.waveform

    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_temporal_eval_001_construction)
    candidate.decoder_audit === nothing || throw(IntegrityStop("decoder audit already active"))
    candidate.decoder_audit = audit
    observations = acquisition = selected = problem = nothing
    selected_index = 0
    try
        observations = CORE._frame_observations(candidate, corrected, length(layouts))
        acquisition = CORE._joint_cz_acquisition_candidates(candidate, layouts, observations)
        selected_index = argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                 for item in acquisition])
        selected = acquisition[selected_index]
        problem = CORE._joint_cz_materialize_candidate(candidate, code, layouts,
            observations, CORE._joint_cz_problem, selected)
    finally
        candidate.decoder_audit = nothing
    end
    construction_audit = R.audit_zero(audit)
    construction_audit.zero || throw(IntegrityStop("case construction called a decoder"))
    hashes = (;
        payload=support.sha_payload(payload), transmitted=support.sha_signal(transmitted),
        replayed=support.sha_signal(replayed), noise=support.sha_signal(noise),
        received=support.sha_signal(received), corrected=support.sha_signal(corrected),
        C0=complex_array_sha256(problem.C0), observations=complex_array_sha256(problem.y))
    (; spec, paper, support, lfm, settings, jade, candidate, code, graph, layouts,
       geometry, pilot_guard, payload, transmitted, replayed, noise, received,
       corrected, acquired, observations, acquisition, selected_index, problem,
       capture_entry, snapshot, reference_power, noise_power, hashes,
       construction_forbidden_call_audit=construction_audit)
end

signal_sha(case, values) = Base.invokelatest(case.support.sha_signal, values)

function classify_candidate_outcome(; accepted::Bool, crc_valid::Bool,
        coded_errors::Integer, payload_errors::Integer, framed_errors::Integer,
        syndrome::Integer, known_bits_valid::Bool, numerical_status,
        numerical_reason, updates::Integer, termination_reason)
    crc_valid && coded_errors != 0 &&
        throw(IntegrityStop("CRC-accepted wrong word"))
    codeword_exact = coded_errors == 0
    payload_exact = payload_errors == 0
    framed_exact = framed_errors == 0
    strict_packet_success = accepted && crc_valid && codeword_exact && payload_exact &&
        framed_exact && syndrome == 0 && known_bits_valid
    failure_class = if strict_packet_success
        "success"
    elseif string(numerical_status) != "passed"
        "numerical_failure"
    elseif !accepted && updates >= MAX_UPDATES
        "budget_exhausted_without_accepted_word"
    else
        "other_nondecode_or_termination"
    end
    (; codeword_exact, payload_exact, framed_exact, strict_packet_success,
       failure_class, numerical_reason=string(numerical_reason),
       termination_reason=string(termination_reason))
end

function validate_registered_rows(rows, specs)
    observed = [row.case_id for row in rows]
    expected = [spec.case_id for spec in specs]
    length(observed) == CASE_COUNT || throw(IntegrityStop("not all 48 cases have rows"))
    length(unique(observed)) == CASE_COUNT || throw(IntegrityStop("duplicate case row"))
    observed == expected || throw(IntegrityStop("case rows are missing, extra, or out of order"))
    true
end

function verify_hash_map(root::AbstractString, hashes)
    for (relative, expected) in hashes
        path = normpath(joinpath(root, relative))
        T.path_within(path, root) || throw(IntegrityStop("hash path escapes its root"))
        isfile(path) || throw(IntegrityStop("required artifact is missing: $relative"))
        sha_file(path) == expected || throw(IntegrityStop("artifact hash mismatch: $relative"))
    end
    true
end

function update_certified(u)
    u.completed && u.bit_monotonicity_passed && u.bit_surrogate_monotonicity_passed &&
        u.channel_monotonicity_passed && u.stationarity_passed && u.coupled
end

updates_artifact_required(row) = row.candidate_update_attempts > 0

function audit_case_artifacts(stage::AbstractString, row; write_record::Bool=false)
    required = String["case.toml", "candidate.bin", "candidate.toml", "jade.toml",
                      "completion.toml"]
    updates_artifact_required(row) && push!(required, "updates.csv")
    all(name -> isfile(joinpath(stage, name)), required) ||
        throw(IntegrityStop("required per-case artifact is missing for $(row.case_id)"))
    case_record = TOML.parsefile(joinpath(stage, "case.toml"))
    candidate = TOML.parsefile(joinpath(stage, "candidate.toml"))
    jade = TOML.parsefile(joinpath(stage, "jade.toml"))
    completion = TOML.parsefile(joinpath(stage, "completion.toml"))
    case_record["case_id"] == row.case_id == completion["case_id"] ||
        throw(IntegrityStop("case identity record mismatch"))
    completion["candidate"] == candidate || throw(IntegrityStop("candidate record mismatch"))
    completion["jade"] == jade || throw(IntegrityStop("JADE record mismatch"))
    completion["corrected_sha256"] == row.corrected_sha256 ==
        case_record["corrected_sha256"] == jade["corrected_sha256"] ||
        throw(IntegrityStop("paired corrected-sample records disagree"))
    candidate["serialized_sha256"] == sha_file(joinpath(stage, "candidate.bin")) ||
        throw(IntegrityStop("serialized candidate hash mismatch"))
    blob = open(deserialize, joinpath(stage, "candidate.bin"))
    R.word_sha256(blob.word) == candidate["returned_word_sha256"] ||
        throw(IntegrityStop("serialized returned word mismatch"))
    blob.state.steps == candidate["state_steps"] ||
        throw(IntegrityStop("serialized state-step mismatch"))
    blob.state.parity.total_updates == candidate["parity_total_updates"] ||
        throw(IntegrityStop("serialized parity counter mismatch"))
    blob.state.parity.projection_calls == candidate["parity_projection_calls"] ||
        throw(IntegrityStop("serialized projection-call counter mismatch"))
    blob.state.parity.violated_facets == candidate["parity_violated_facets"] ||
        throw(IntegrityStop("serialized violated-facet counter mismatch"))
    blob.state.parity.bisection_steps == candidate["parity_bisection_steps"] ||
        throw(IntegrityStop("serialized bisection-step counter mismatch"))
    blob.trace.update_attempts == candidate["update_attempts"] ==
        row.candidate_update_attempts ||
        throw(IntegrityStop("serialized update-attempt counter mismatch"))
    length(blob.trace.updates) == candidate["update_trace_rows"] ==
        row.candidate_update_attempts ||
        throw(IntegrityStop("serialized update-trace row count mismatch"))
    complex_array_sha256(blob.state.C) == candidate["state_C_sha256"] ||
        throw(IntegrityStop("serialized channel-state mismatch"))
    real_array_sha256(blob.state.b) == candidate["state_b_sha256"] ||
        throw(IntegrityStop("serialized bit-state mismatch"))
    real_array_sha256(blob.state.x) == candidate["state_x_sha256"] ||
        throw(IntegrityStop("serialized symbol-state mismatch"))
    real_array_sha256(blob.state.parity.q) == candidate["state_q_sha256"] ||
        throw(IntegrityStop("serialized parity-q mismatch"))
    real_array_sha256(blob.state.parity.z) == candidate["state_z_sha256"] ||
        throw(IntegrityStop("serialized parity-z mismatch"))
    real_array_sha256(blob.state.parity.dual) == candidate["state_dual_sha256"] ||
        throw(IntegrityStop("serialized parity-dual mismatch"))
    candidate["accepted"] == row.candidate_accepted &&
        candidate["exact_word"] == row.candidate_codeword_exact &&
        candidate["payload_exact"] == row.candidate_payload_exact &&
        candidate["strict_packet_success"] == row.candidate_strict_packet &&
        candidate["failure_class"] == row.candidate_failure_class ||
        throw(IntegrityStop("case row differs from candidate record"))
    hashes = Dict(name => sha_file(joinpath(stage, name)) for name in required)
    audit_path = joinpath(stage, "artifact-audit.toml")
    if write_record
        ispath(audit_path) && throw(IntegrityStop("case artifact audit already exists"))
        write_toml(audit_path, Dict("case_id" => row.case_id,
            "gate_passed" => true, "artifact_sha256" => hashes))
    else
        isfile(audit_path) || throw(IntegrityStop("case artifact audit is missing"))
        audit = TOML.parsefile(audit_path)
        audit["case_id"] == row.case_id && audit["gate_passed"] === true ||
            throw(IntegrityStop("case artifact audit record is invalid"))
        audit["artifact_sha256"] == hashes ||
            throw(IntegrityStop("case artifacts differ from their audit record"))
        verify_hash_map(stage, audit["artifact_sha256"])
    end
    (; passed=true, hashes)
end

function case_row(completion)
    evaluation = completion["candidate"]
    jade = completion["jade"]
    (; case_id=completion["case_id"], capture=completion["capture"],
       hydrophone=completion["hydrophone"], frame=completion["frame"],
       snapshot=completion["snapshot"], candidate_accepted=evaluation["accepted"],
       candidate_codeword_exact=evaluation["exact_word"],
       candidate_payload_exact=evaluation["payload_exact"],
       candidate_strict_packet=evaluation["strict_packet_success"],
       candidate_payload_errors=evaluation["payload_errors"],
       candidate_coded_errors=evaluation["coded_errors"],
       candidate_crc_valid=evaluation["crc_valid"],
       candidate_updates=evaluation["updates"],
       candidate_update_attempts=evaluation["update_attempts"],
       candidate_termination_reason=evaluation["termination_reason"],
       candidate_numerical_status=evaluation["numerical_status"],
       candidate_numerical_reason=evaluation["numerical_reason"],
       candidate_failure_class=evaluation["failure_class"],
       candidate_seconds=evaluation["elapsed_seconds"],
       jade_strict_accepted=jade["strict_accepted"],
       jade_payload_errors=jade["payload_errors"], jade_seconds=jade["elapsed_seconds"],
       corrected_sha256=completion["corrected_sha256"],
       integrity_passed=completion["integrity_passed"])
end

function run_case(stage::AbstractString, case)
    problem = case.problem
    plan = JC.prepare(problem)
    registered = T.registered_prior(problem, case.noise_power)
    JT.active_prior(registered.prior) || throw(IntegrityStop("temporal prior inactive"))
    all(isfinite, registered.prior.gain) || throw(IntegrityStop("nonfinite prior gain"))
    all(p -> isfinite(p) && p > 0, registered.prior.precision) ||
        throw(IntegrityStop("invalid prior precision"))
    corrected_for_jade = copy(case.corrected)
    corrected_sha256 = signal_sha(case, case.corrected)
    signal_sha(case, corrected_for_jade) == corrected_sha256 ||
        throw(IntegrityStop("paired corrected-sample copy mismatch"))
    C0_sha256 = hasproperty(case.hashes, :C0) ? case.hashes.C0 :
        complex_array_sha256(case.problem.C0)
    observations_sha256 = hasproperty(case.hashes, :observations) ? case.hashes.observations :
        complex_array_sha256(case.problem.y)
    # Candidate is always first.  Its complete state is durably serialized
    # before truth is formed or the reporting control is invoked.
    candidate = RXR.candidate_solve(case, plan, registered.config)
    result = candidate.result
    state = result.state
    open(io -> serialize(io, (; word=result.word, trace=result.trace, state,
        hard_word_history=result.hard_word_history, seconds=candidate.seconds,
        bytes=candidate.bytes, audit=candidate.audit)),
        joinpath(stage, "candidate.bin"), "w")
    isfile(joinpath(stage, "candidate.bin")) || throw(IntegrityStop("candidate was not serialized"))
    candidate.audit.zero || throw(IntegrityStop("candidate invoked a forbidden decoder"))
    signal_sha(case, case.corrected) == corrected_sha256 ||
        throw(IntegrityStop("candidate changed the corrected samples"))
    signal_sha(case, corrected_for_jade) == corrected_sha256 ||
        throw(IntegrityStop("candidate changed the paired control copy"))

    # Truth is materialized only after the candidate result and complete state
    # are serialized, so it cannot influence candidate construction or solve.
    truth = R.full_codeword(case.candidate, case.code, case.payload).word
    write_toml(joinpath(stage, "case.toml"), Dict(
        "case_id" => case.spec.case_id, "capture" => case.spec.capture,
        "capture_name" => case.spec.name, "hydrophone" => case.spec.hydrophone,
        "frame" => case.spec.frame, "snapshot" => case.snapshot,
        "snr_db" => case.spec.snr_db, "payload_seed" => case.spec.payload_seed,
        "noise_seed" => case.spec.noise_seed, "capture_path" => case.spec.capture_path,
        "capture_sha256" => case.spec.capture_sha256,
        "corrected_sha256" => corrected_sha256,
        "payload_sha256" => case.hashes.payload,
        "transmitted_sha256" => case.hashes.transmitted,
        "replayed_sha256" => case.hashes.replayed,
        "noise_sha256" => case.hashes.noise, "received_sha256" => case.hashes.received,
        "C0_sha256" => C0_sha256,
        "observations_sha256" => observations_sha256,
        "selected_index" => case.selected_index,
        "selected_cfo" => case.problem.cfo,
        "selected_pilot_score" => case.problem.pilot_score,
        "variances" => collect(case.problem.variances),
        "reference_power" => case.reference_power, "noise_power" => case.noise_power,
        "truth_word_sha256" => R.word_sha256(truth),
        "selection_used_word_or_objective_score" => false,
        "truth_formed_after_candidate_serialization" => true,
        "construction_forbidden_call_audit_zero" =>
            case.construction_forbidden_call_audit.zero))

    word = result.word
    candidate_crc = R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS)
    coded_errors = count(word .!= truth)
    framed = R.payload_and_framed(case.candidate, case.code, word, PAYLOAD_BITS).framed
    truth_framed = R.payload_and_framed(case.candidate, case.code, truth, PAYLOAD_BITS).framed
    payload_errors = count(framed[1:PAYLOAD_BITS] .!= truth_framed[1:PAYLOAD_BITS])
    framed_errors = count(framed .!= truth_framed)
    updates = result.trace.updates
    all_updates_certified = all(update_certified, updates)
    rows = map(enumerate(updates)) do (i, u)
        (; update=i, completed=u.completed,
           certified=update_certified(u), stopped_after=string(get(u, :stopped_after, :unknown)),
           objective=get(u, :after_update, NaN), primal_rms=get(u, :primal_rms, NaN),
           dual_rms=get(u, :dual_rms, NaN), integrality_max=get(u, :integrality_max, NaN),
           channel_relative_kkt=get(u, :maximum_relative_kkt, NaN))
    end
    isempty(rows) || write_rows(joinpath(stage, "updates.csv"), rows)
    outcome = try
        classify_candidate_outcome(; accepted=result.accepted, crc_valid=candidate_crc,
            coded_errors, payload_errors, framed_errors, syndrome=result.syndrome,
            known_bits_valid=result.known_bits_valid,
            numerical_status=result.numerical_status,
            numerical_reason=result.numerical_reason,
            updates=result.trace.iterations_run,
            termination_reason=result.termination_reason)
    catch err
        err isa IntegrityStop && throw(IntegrityStop(err.message * " on $(case.spec.case_id)"))
        rethrow()
    end
    candidate_record = Dict{String,Any}(
        "accepted" => result.accepted, "crc_valid" => candidate_crc,
        "strict_packet_success" => outcome.strict_packet_success,
        "exact_word" => outcome.codeword_exact,
        "returned_equals_truth" => outcome.codeword_exact,
        "payload_exact" => outcome.payload_exact, "framed_exact" => outcome.framed_exact,
        "payload_errors" => payload_errors,
        "framed_errors" => framed_errors, "coded_errors" => coded_errors,
        "syndrome" => result.syndrome, "known_bits_valid" => result.known_bits_valid,
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "update_trace_rows" => length(result.trace.updates),
        "termination_reason" => string(result.termination_reason),
        "numerical_status" => string(result.numerical_status),
        "numerical_reason" => string(result.numerical_reason),
        "failure_class" => outcome.failure_class,
        "all_updates_certified" => all_updates_certified,
        "forbidden_call_audit_zero" => candidate.audit.zero,
        "returned_word_sha256" => R.word_sha256(word),
        "state_C_sha256" => complex_array_sha256(state.C),
        "state_b_sha256" => real_array_sha256(state.b),
        "state_x_sha256" => real_array_sha256(state.x),
        "state_q_sha256" => real_array_sha256(state.parity.q),
        "state_z_sha256" => real_array_sha256(state.parity.z),
        "state_dual_sha256" => real_array_sha256(state.parity.dual),
        "state_steps" => state.steps,
        "parity_total_updates" => state.parity.total_updates,
        "parity_projection_calls" => state.parity.projection_calls,
        "parity_violated_facets" => state.parity.violated_facets,
        "parity_bisection_steps" => state.parity.bisection_steps,
        "elapsed_seconds" => candidate.seconds, "allocated_bytes" => candidate.bytes,
        "serialized_before_jade" => true,
        "serialized_sha256" => sha_file(joinpath(stage, "candidate.bin")))
    write_toml(joinpath(stage, "candidate.toml"), candidate_record)

    # Reporting control, second, on a fresh copy of the exact corrected array.
    jade_input = copy(corrected_for_jade)
    signal_sha(case, jade_input) == corrected_sha256 ||
        throw(IntegrityStop("JADE input differs from candidate corrected samples"))
    jade = Base.invokelatest(R.degree_decode, "jade_bp", case.jade, case.payload,
        jade_input, case.settings)
    signal_sha(case, jade_input) == corrected_sha256 ||
        throw(IntegrityStop("JADE changed the paired input array"))
    jade_record = Dict{String,Any}(
        "payload_errors" => jade.errors, "crc_valid" => jade.crc_valid,
        "syndrome" => jade.syndrome, "known_bits_valid" => jade.known_bits_valid,
        "codeword_valid" => jade.codeword_valid, "strict_accepted" => jade.strict_accepted,
        "cfo" => jade.cfo, "elapsed_seconds" => jade.seconds,
        "allocated_bytes" => jade.allocated_bytes, "gating" => false,
        "corrected_sha256" => corrected_sha256)
    write_toml(joinpath(stage, "jade.toml"), jade_record)

    integrity_passed = candidate.audit.zero &&
        case.construction_forbidden_call_audit.zero &&
        signal_sha(case, case.corrected) == corrected_sha256 &&
        signal_sha(case, corrected_for_jade) == corrected_sha256 &&
        !(candidate_crc && coded_errors != 0)
    completion = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "status" => "complete",
        "case_id" => case.spec.case_id, "capture" => case.spec.capture,
        "hydrophone" => case.spec.hydrophone, "frame" => case.spec.frame,
        "snapshot" => case.snapshot, "corrected_sha256" => corrected_sha256,
        "same_corrected_samples" => true, "candidate_ran_first" => true,
        "candidate_serialized_before_jade" => true,
        "integrity_passed" => integrity_passed,
        "ordinary_candidate_failure" => !outcome.strict_packet_success,
        "candidate" => candidate_record, "jade" => jade_record,
        "timing_is_diagnostic_only" => true,
        "accuracy_is_descriptive_not_a_gate" => true,
        "finished_utc" => utc())
    write_toml(joinpath(stage, "completion.toml"), completion)
    completion
end

function wilson95(successes::Integer, total::Integer)
    total == 0 && return (lower=NaN, upper=NaN)
    z = 1.959963984540054
    p = successes / total
    denominator = 1 + z^2 / total
    center = (p + z^2 / (2total)) / denominator
    radius = z * sqrt(p * (1 - p) / total + z^2 / (4total^2)) / denominator
    (lower=max(0.0, center - radius), upper=min(1.0, center + radius))
end

function summarize(rows)
    n = length(rows)
    candidate_accepted = count(r -> r.candidate_accepted, rows)
    candidate_crc_valid = count(r -> r.candidate_crc_valid, rows)
    candidate_codeword_exact = count(r -> r.candidate_codeword_exact, rows)
    candidate_payload_exact = count(r -> r.candidate_payload_exact, rows)
    candidate_strict_packet = count(r -> r.candidate_strict_packet, rows)
    jade_strict_payload_success =
        count(r -> r.jade_strict_accepted && r.jade_payload_errors == 0, rows)
    both = count(r -> r.candidate_strict_packet &&
        r.jade_strict_accepted && r.jade_payload_errors == 0, rows)
    candidate_only = count(r -> r.candidate_strict_packet &&
        !(r.jade_strict_accepted && r.jade_payload_errors == 0), rows)
    jade_only = count(r -> !r.candidate_strict_packet &&
        r.jade_strict_accepted && r.jade_payload_errors == 0, rows)
    neither = n - both - candidate_only - jade_only
    failure_classes = Dict(name => count(r -> r.candidate_failure_class == name, rows)
        for name in ("success", "numerical_failure",
                     "budget_exhausted_without_accepted_word",
                     "other_nondecode_or_termination"))
    numerical_reasons = Dict{String,Int}()
    for row in rows
        row.candidate_failure_class == "numerical_failure" || continue
        numerical_reasons[row.candidate_numerical_reason] =
            get(numerical_reasons, row.candidate_numerical_reason, 0) + 1
    end
    Dict{String,Any}(
        "cases" => n, "candidate_accepted" => candidate_accepted,
        "candidate_crc_valid" => candidate_crc_valid,
        "candidate_codeword_exact" => candidate_codeword_exact,
        "candidate_codeword_exact_fraction" => candidate_codeword_exact / n,
        "candidate_codeword_exact_wilson95" => wilson95(candidate_codeword_exact, n),
        "candidate_payload_exact" => candidate_payload_exact,
        "candidate_payload_exact_fraction" => candidate_payload_exact / n,
        "candidate_payload_exact_wilson95" => wilson95(candidate_payload_exact, n),
        "candidate_strict_packet" => candidate_strict_packet,
        "candidate_strict_packet_fraction" => candidate_strict_packet / n,
        "candidate_strict_packet_wilson95" => wilson95(candidate_strict_packet, n),
        "candidate_failure_classes" => failure_classes,
        "candidate_numerical_failure_reasons" => numerical_reasons,
        "jade_strict_payload_success" => jade_strict_payload_success,
        "jade_strict_payload_success_fraction" => jade_strict_payload_success / n,
        "jade_strict_payload_success_wilson95" =>
            wilson95(jade_strict_payload_success, n),
        "paired_both" => both, "paired_candidate_only" => candidate_only,
        "paired_jade_only" => jade_only, "paired_neither" => neither,
        "candidate_mean_seconds" => mean(r.candidate_seconds for r in rows),
        "candidate_median_seconds" => median(r.candidate_seconds for r in rows),
        "jade_mean_seconds" => mean(r.jade_seconds for r in rows),
        "jade_median_seconds" => median(r.jade_seconds for r in rows),
        "runtime_comparison_is_diagnostic_only" => true)
end

function archive_sources(root, provenance)
    source_hashes = Dict{String,String}()
    for relative in source_files()
        source = joinpath(WORKTREE, relative)
        target = joinpath(root, "source", relative)
        mkpath(dirname(target)); cp(source, target)
        sha_file(target) == sha_file(source) || error("source archive hash mismatch")
        source_hashes[relative] = sha_file(source)
    end
    for relative in runtime_source_files()
        source = joinpath(RUNTIME_WORKTREE, relative)
        target = joinpath(root, "runtime", "JadeJcade", relative)
        mkpath(dirname(target)); cp(source, target)
        sha_file(target) == sha_file(source) || error("runtime archive hash mismatch")
    end
    mkpath(joinpath(root, "environment"))
    for name in ("Project.toml", "Manifest.toml")
        cp(joinpath(ENVIRONMENT, name), joinpath(root, "environment", name))
    end
    mkpath(joinpath(root, "authorization"))
    for name in ("completion.toml", "manifest.toml", "prior.toml")
        cp(joinpath(RED4_RESULT, name), joinpath(root, "authorization", "red4-" * name))
    end
    cp(EXTERNAL_LOCK, joinpath(root, "external.sha256"))
    open(joinpath(root, "sha256sum-check.txt"), "w") do io
        write(io, provenance.external_lock.output)
    end
    source_hashes
end

function output_hashes(root)
    hashes = Dict{String,String}()
    for (directory, _, names) in walkdir(root), name in names
        relative = relpath(joinpath(directory, name), root)
        relative == "completion.toml" && continue
        hashes[relative] = sha_file(joinpath(root, relative))
    end
    hashes
end

function run_campaign()
    realpath(abspath(PROGRAM_FILE)) ==
        realpath(joinpath(HERE, "run_joint_cbz_temporal_receiver_eval_001.jl")) ||
        error("registered runner must be PROGRAM_FILE")
    ARGS == ["evaluate"] || error("registered arguments are exactly [\"evaluate\"]")
    provenance = preflight_common(require_result_absent=true)
    mkdir(RESULT_ROOT)
    started = utc()
    rows = NamedTuple[]
    cases_started = 0
    try
        sources = archive_sources(RESULT_ROOT, provenance)
        cp(CASE_MANIFEST, joinpath(RESULT_ROOT, basename(CASE_MANIFEST)))
        write_toml(joinpath(RESULT_ROOT, "manifest.toml"), Dict(
            "attempt_id" => ATTEMPT_ID, "started_utc" => started,
            "head" => EXPECTED_HEAD, "branch" => BRANCH,
            "case_manifest_sha256" => sha_file(CASE_MANIFEST),
            "case_count" => CASE_COUNT, "sources" => sources,
            "external_lock_sha256" => provenance.external_lock.lock_sha256,
            "exclusive_lock_evidence" => provenance.exclusive_lock,
            "registration_ledger_sha256" => EXPECTED_LEDGER_SHA256,
            "execution_ledger_sha256" => provenance.execution_ledger_sha256,
            "red4_completion_sha256" => RED4_COMPLETION_SHA256,
            "protocol" => Dict("candidate_first" => true,
                "serialize_before_control" => true, "same_corrected_samples" => true,
                "maximum_updates" => MAX_UPDATES, "case_failure_continues" => true,
                "integrity_failure_stops" => true, "timing_is_diagnostic_only" => true,
                "exclusive_lock" => EXCLUSIVE_LOCK)))

        # Generated-only compilation before the marker; no selected case is opened.
        paper = R.load_paper_support(R.require_sonique())
        clean = Base.invokelatest(RXR.generated_clean_case, T.RED3, paper;
            payload_seed_offset=91_001)
        warm = Base.invokelatest(RXR.warmup, clean)
        write_toml(joinpath(RESULT_ROOT, "warmup.toml"), warm)
        B.mark_measured_work(RESULT_ROOT, "48-case receiver evaluation")

        for spec in provenance.cases.specs
            stage = joinpath(RESULT_ROOT, "cases", spec.case_id)
            mkpath(stage)
            cases_started += 1
            case = Base.invokelatest(reconstruct_case, spec, paper)
            completion = Base.invokelatest(run_case, stage, case)
            row = case_row(completion)
            audit_case_artifacts(stage, row; write_record=true)
            push!(rows, row)
        end
        validate_registered_rows(rows, provenance.cases.specs)
        all(r -> r.integrity_passed, rows) || throw(IntegrityStop("a case failed integrity"))
        for row in rows
            audit_case_artifacts(joinpath(RESULT_ROOT, "cases", row.case_id), row)
        end
        write_rows(joinpath(RESULT_ROOT, "cases.csv"), rows)
        summary = summarize(rows)
        completion = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID, "status" => "complete",
            "gate_passed" => true, "integrity_gate_passed" => true,
            "evaluation_complete" => true, "cases_registered" => CASE_COUNT,
            "cases_attempted" => cases_started, "cases_completed" => length(rows),
            "accuracy_is_descriptive_not_a_gate" => true,
            "case_artifact_audits_passed" => CASE_COUNT,
            "timing_is_diagnostic_only" => true, "summary" => summary,
            "started_utc" => started, "finished_utc" => utc(),
            "output_sha256" => output_hashes(RESULT_ROOT))
        write_toml(joinpath(RESULT_ROOT, "completion.toml"), completion)
        completion
    catch err
        if !ispath(joinpath(RESULT_ROOT, "completion.toml"))
            completion = Dict{String,Any}(
                "attempt_id" => ATTEMPT_ID, "status" => "stopped",
                "gate_passed" => false, "integrity_gate_passed" => false,
                "evaluation_complete" => false, "cases_registered" => CASE_COUNT,
                "cases_attempted" => cases_started, "cases_completed" => length(rows),
                "error" => first(sprint(showerror, err), 8000),
                "started_utc" => started, "finished_utc" => utc(),
                "output_sha256" => output_hashes(RESULT_ROOT))
            write_toml(joinpath(RESULT_ROOT, "completion.toml"), completion)
        end
        rethrow()
    end
end

main(args=ARGS) = args == ["evaluate"] ? run_campaign() :
    error("usage: run_joint_cbz_temporal_receiver_eval_001.jl evaluate")

export EvaluationCaseSpec, IntegrityStop, manifest_specs, reconstruct_case,
       reconstruct_case_loaded, run_case, case_row, audit_case_artifacts,
       classify_candidate_outcome, validate_registered_rows, verify_hash_map,
       updates_artifact_required,
       case_id, payload_seed, noise_seed, wilson95, summarize, preflight_common,
       expected_external_lock_paths, verify_external_lock, verify_exclusive_lock,
       verify_untracked_files,
       run_campaign, main,
       ATTEMPT_ID, WORKTREE, BRANCH, EXPECTED_HEAD, RESULT_ROOT, CASE_MANIFEST,
       EXTERNAL_LOCK, EXCLUSIVE_LOCK, CASE_COUNT

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORALRXEVAL001Runner.main()
end
