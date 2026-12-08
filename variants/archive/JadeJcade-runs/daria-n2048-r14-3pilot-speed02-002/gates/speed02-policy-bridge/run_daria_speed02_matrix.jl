#!/usr/bin/env julia

"""
Production bridge for the 36 no-import DARIA-SPEED-02 curves.

The registered population is N=2048, rate 1/4, pilot ratios 2.5%, 5%, and
15%, four Red captures, and three hydrophones. The offline specified SNR keeps
the registered SPEED-S3 ceiling: 10 updates at or below 2 dB, otherwise 50.
"""
module DariaSpeed02Matrix

using Dates
using FFTW
using LinearAlgebra
using Random
using SHA
using Statistics
using TOML
import JadeJcade

include(joinpath(@__DIR__, "run_sapphire_rate_half.jl"))
include(joinpath(@__DIR__, "daria_speed02_policy.jl"))
const Support = SapphireRateHalf
const Frozen = Support.Frozen
const Policy = DariaSpeed02Policy

const ROOT = normpath(joinpath(@__DIR__, ".."))
const POLICY_FILE = joinpath(@__DIR__, "daria_speed02_policy.jl")
const SUPPORT_RUNNER = joinpath(@__DIR__, "run_sapphire_rate_half.jl")
const BASE_RUNNER = joinpath(@__DIR__, "run_cajode_red4_h3_ber_002.jl")
const BASE_RUNNER_SHA256 =
    "5d3aaf471457dd319c4acdc9bb92b90daa5c88475bd0dab56a2a856e92614708"
const SOURCE_BASE_COMMIT = "4e259ef976861e923352660d055139db12f08963"
const RECONSTRUCTION_RUNNER_SHA256 =
    "cd2cc7dfd9bd4fea565d93e18b5b8b004bce1e66f02a73a3907c6556e3e499b8"
const PARENT_PLAN_SHA256 =
    "b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d"
const V7_SOURCE_COMMIT = "697142caa85be20ce890c818cc87f0096285ba07"
const BASELINE_CATALOG_SHA256 =
    "81a68ae609c81f3992e7d4d2969de34c04f152f1da3cb4ce1ed8c070a78de984"
const ENVIRONMENT_PROJECT_SHA256 =
    "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3"
const ENVIRONMENT_MANIFEST_SHA256 =
    "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c"
const SOURCE_ARCHIVE_STAGE =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-parity-admm-temporal-speed-s1-002/timing-48"
const SOURCE_ARCHIVE_SHA256 =
    "af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181"
const SOURCE_ARCHIVE_FILE_COUNT = 167
const SOURCE_ARCHIVE_MANIFEST_SHA256 =
    "78c1dd3c5977145d9ad112157bcf2237b677cdd2e2544735888b64532c2503a0"
const SONIQUE_RUNTIME_LOCK_RELATIVE = joinpath("source", "EVAL-001",
    "experiments", "current_routemap",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.sha256")
const SONIQUE_RUNTIME_LOCK_SHA256 =
    "53b583c4cf4517fc893384ebabe0672692f93a0494322cc67d57e34cfc0c2bc6"
const JADEJCADE_RUNTIME_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017"
const JADEJCADE_RUNTIME_COMMIT =
    "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const JADEJCADE_RUNTIME_FILE_COUNT = 24
const JADEJCADE_RUNTIME_SET_SHA256 =
    "a6923d7344b09adbaddc0c2cabc110ff1fbc955c78d7dd32f069b80414e2445e"
const SONIQUE_RUNTIME_ROOT =
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/" *
    "jcade-paper-590347-20261004"
const SONIQUE_RUNTIME_COMMIT =
    "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const SONIQUE_RUNTIME_FILE_COUNT = 22
const SONIQUE_RUNTIME_SET_SHA256 =
    "5eeb1db87031b2ab1ce4a1fb0f6db561e6aa078a23e989edf53b377dc8000455"
const DEFAULT_CONFIG_ROOT =
    "/home/gabiel/Documents/GitHub/JunaV2/experiments/two_lfm/configs"
const ROUTE3_LOCK_PATH = "/tmp/jadejcade-r3-exclusive.lock"
const EXPECTED_JULIA = v"1.12.6"
const PREFLIGHT_SPECIFIED_SNR_DB = 0.0
const EXPECTED_CURVES = 36
const EXPECTED_CASES = 27_072
const EXPECTED_EXACT_CURVES = 24
const EXPECTED_AUDIT_CURVES = 12
const SELECTED_CONFIGURATIONS = ("n2048-p025", "n2048-p05", "n2048-p15")

const ATTEMPT_ID = Policy.ATTEMPT_ID
const IMPLEMENTATION_ID = Policy.IMPLEMENTATION_ID
const OUTPUT_IDENTITY = Policy.OUTPUT_IDENTITY
const SCHEDULE_ID = Policy.SCHEDULE_ID
const STOPPING_POLICY_INPUT = Policy.STOPPING_POLICY_INPUT
const LOW_SNR_THRESHOLD_DB = Policy.LOW_SNR_THRESHOLD_DB
const LOW_SNR_MAXIMUM_UPDATES = Policy.LOW_SNR_MAXIMUM_UPDATES
const NORMAL_MAXIMUM_UPDATES = Policy.NORMAL_MAXIMUM_UPDATES

const HASH_FIELDS = ("payload_sha256", "transmitted_sha256", "replayed_sha256",
    "noise_sha256", "received_sha256", "corrected_sha256")
const PHYSICAL_INPUT_HASH_FIELDS = HASH_FIELDS[2:5]
const SIGNAL_POLICY_EXACT = "exact_linux_received"
const SIGNAL_POLICY_AUDIT = "historical_audit"

const CAPTURE_SHA256 = Dict(
    1 => "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2 => "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3 => "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4 => "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
)

const CONFIGS = Dict(
    "n2048-p025" => (file="n2048-p025.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=2744, known=300, tones=150,
        config_sha256="995474f5badf50819151ee7fde13c561ffb31871c350db34b94e5083ef198335",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="3b9efee6589301bd905e872804e4a160e56f91bdfe8e35c23d26b95d6543a7d1",
        message="d862a67585e61a462a48c88e450408ddcfb3610bb24d766e6ed9f45278cdb545",
        codeword="080c05b0e49c143cfcb9f39e19e2d26d99f2c86bce8cf72d7f9b78aeac23c959"),
    "n2048-p05" => (file="n2048-p05.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=2432, known=612, tones=306,
        config_sha256="137b4f523242f85a97010ac27f3bc2821bbc7111c38df5111f28fa8ca26201a4",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="24aacd0db815c4f539b97706964509551043bda72337e28fa78c9cbd71c15eae",
        message="5b48c75bf6e872e58dfc2cc2279be648338ec5e92c4553ddbc783a6d6157781b",
        codeword="d0b14f72928224838f2b0f01cfe708dad9f741117a062fc27819b370f3321f0b"),
    "n2048-p15" => (file="n2048-p15.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=1208, known=1836, tones=918,
        config_sha256="78e2cf4523bace2636c25029000f2f9e92da489914836b2032a1c3c8701f9c38",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="30d0246df037f2f3adc66db13170e63fdd20c33a3db80788e752f92acea1873b",
        message="c3d486d4ce3e96f8cc4a5fcf403200c38868e22fad1e39c981cb870252f1506e",
        codeword="20b90014536cfb4ab1d392aff28e768b1727875e1455c8e9194ff0b27a6877ec"),
)

module ReconstructionBackend end
const BACKEND = Ref{Any}(nothing)

sha_file(path) = bytes2hex(open(SHA.sha256, path))
utc() = string(now(UTC))
git_output(args...) = strip(read(Cmd(["git", "-C", ROOT, String.(args)...]), String))
config_root() = get(ENV, "DARIA_SPEED02_CONFIG_ROOT",
    get(ENV, "PAPER_FILL_CONFIG_ROOT", DEFAULT_CONFIG_ROOT))
source_dict(source) = Dict(string(key) => value for (key, value) in pairs(source))
policy_maximum_updates(snr::Real) = Policy.maximum_updates(snr)

stopping_policy_record() = Dict{String,Any}(string(key) => value
    for (key, value) in pairs(Policy.stopping_policy_record()))

function assert_stopping_policy(record, label)
    expected_record = stopping_policy_record()
    Set(keys(expected_record)) == Set(("schedule_attempt_id",
        "stopping_policy_input", "low_snr_threshold_db",
        "low_snr_maximum_updates", "normal_maximum_updates",
        "maximum_updates_ceiling", "strict_acceptance_early_stopping")) ||
        error("policy adapter emitted another stopping-policy schema")
    haskey(expected_record, "schedule_id") && error(
        "policy adapter emitted the legacy schedule_id alias")
    haskey(record, "schedule_id") && error(
        "$label contains the legacy schedule_id alias")
    for (key, expected) in expected_record
        get(record, key, nothing) == expected || error(
            "$label stopping policy changed at $key")
    end
    true
end

function fsync_file(io::IOStream, label)
    flush(io)
    ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error("fsync failed for $label")
end

function fsync_directory(path)
    directory_fd = ccall(:open, Cint, (Cstring, Cint), path, 0)
    directory_fd >= 0 || error("cannot open directory for fsync: $path")
    try
        ccall(:fsync, Cint, (Cint,), directory_fd) == 0 ||
            error("directory fsync failed: $path")
    finally
        ccall(:close, Cint, (Cint,), directory_fd)
    end
end

function atomic_terminal_toml(path, value)
    target = abspath(path)
    parent = dirname(target)
    isdir(parent) || error("terminal receipt parent is absent: $parent")
    (ispath(target) || islink(target)) && error("refusing to overwrite $target")
    temporary = ""
    io = nothing
    try
        temporary, io = mktemp(parent; cleanup=false)
        TOML.print(io, value; sorted=true)
        fsync_file(io, temporary)
        close(io)
        io = nothing
        ccall(:link, Cint, (Cstring, Cstring), temporary, target) == 0 ||
            error("cannot publish terminal receipt without overwrite: $target")
        rm(temporary)
        fsync_directory(parent)
    catch
        io !== nothing && isopen(io) && close(io)
        !isempty(temporary) && ispath(temporary) && rm(temporary; force=true)
        rethrow()
    end
    target
end

reconstruction_path() = joinpath(Frozen.source_root(), "EVAL-001", "experiments",
    "current_routemap", "run_joint_cbz_temporal_receiver_eval_001.jl")

git_output_at(root, args...) = strip(read(Cmd(
    String["git", "-C", String(root), String.(args)...]), String))

function require_tracked_git_clean(root, expected_commit, label)
    git_output_at(root, "rev-parse", "HEAD") == expected_commit || error(
        "$label commit changed")
    success(Cmd(["git", "-C", String(root), "diff", "--quiet",
                 "--no-ext-diff", "--"])) || error(
        "$label tracked working tree changed")
    success(Cmd(["git", "-C", String(root), "diff", "--cached", "--quiet",
                 "--no-ext-diff", "--"])) || error(
        "$label tracked index changed")
    true
end

function canonical_set_sha256(records)
    io = IOBuffer()
    for (identity, digest) in sort!(collect(records); by=first)
        println(io, identity, '\t', digest)
    end
    bytes2hex(SHA.sha256(take!(io)))
end

function runtime_source_record(reconstruction)
    project = realpath(joinpath(ROOT, "Project.toml"))
    environment_manifest = realpath(joinpath(ROOT, "Manifest.toml"))
    realpath(Base.active_project()) == project || error(
        "DARIA runner loaded another Julia project")
    sha_file(project) == ENVIRONMENT_PROJECT_SHA256 || error(
        "execution Project.toml changed")
    sha_file(environment_manifest) == ENVIRONMENT_MANIFEST_SHA256 || error(
        "execution Manifest.toml changed")

    stage = realpath(SOURCE_ARCHIVE_STAGE)
    stage_manifest_path = realpath(joinpath(stage, "manifest.toml"))
    sha_file(stage_manifest_path) == SOURCE_ARCHIVE_MANIFEST_SHA256 || error(
        "frozen source-archive manifest changed")
    stage_manifest = TOML.parsefile(stage_manifest_path)
    stage_manifest["source_archive_sha256"] == SOURCE_ARCHIVE_SHA256 &&
        stage_manifest["source_archive_file_count"] ==
            SOURCE_ARCHIVE_FILE_COUNT &&
        stage_manifest["environment_project_sha256"] ==
            ENVIRONMENT_PROJECT_SHA256 &&
        stage_manifest["environment_manifest_sha256"] ==
            ENVIRONMENT_MANIFEST_SHA256 || error(
        "frozen source-archive manifest identity changed")
    archive = Frozen.source_archive_record(stage)
    archive.sha256 == SOURCE_ARCHIVE_SHA256 &&
        archive.file_count == SOURCE_ARCHIVE_FILE_COUNT || error(
        "frozen 167-file source archive changed")
    realpath(reconstruction) == realpath(joinpath(stage, "source", "EVAL-001",
        "experiments", "current_routemap",
        "run_joint_cbz_temporal_receiver_eval_001.jl")) || error(
        "receiver reconstruction path changed")

    jade_root = realpath(dirname(dirname(pathof(JadeJcade))))
    jade_root == realpath(JADEJCADE_RUNTIME_ROOT) || error(
        "JadeJcade loaded from another runtime checkout")
    require_tracked_git_clean(jade_root, JADEJCADE_RUNTIME_COMMIT,
        "JadeJcade runtime")
    archived_jade_root = joinpath(stage, "runtime", "JadeJcade")
    jade_records = Pair{String,String}[]
    for relative in Frozen.archive_regular_files(archived_jade_root)
        archived = joinpath(archived_jade_root, relative)
        active = joinpath(jade_root, relative)
        digest = sha_file(archived)
        isfile(active) && !islink(active) && sha_file(active) == digest || error(
            "JadeJcade runtime source changed: $relative")
        push!(jade_records, relative => digest)
    end
    length(jade_records) == JADEJCADE_RUNTIME_FILE_COUNT &&
        canonical_set_sha256(jade_records) ==
            JADEJCADE_RUNTIME_SET_SHA256 || error(
        "JadeJcade runtime source set changed")

    sonique_root = realpath(Frozen.runtime_root())
    sonique_root == realpath(SONIQUE_RUNTIME_ROOT) || error(
        "Sonique loaded from another runtime checkout")
    require_tracked_git_clean(sonique_root, SONIQUE_RUNTIME_COMMIT,
        "Sonique runtime")
    sonique_lock = realpath(joinpath(stage, SONIQUE_RUNTIME_LOCK_RELATIVE))
    sha_file(sonique_lock) == SONIQUE_RUNTIME_LOCK_SHA256 || error(
        "frozen Sonique runtime lock changed")
    sonique_prefix = sonique_root * "/"
    sonique_records = Pair{String,String}[]
    for line in readlines(sonique_lock)
        found = match(r"^([0-9a-f]{64})  (.+)$", line)
        found === nothing && error("malformed frozen Sonique runtime lock")
        digest, path = found.captures
        startswith(path, sonique_prefix) || continue
        relative = relpath(path, sonique_root)
        isfile(path) && !islink(path) && sha_file(path) == digest || error(
            "Sonique runtime source changed: $relative")
        push!(sonique_records, relative => digest)
    end
    length(sonique_records) == SONIQUE_RUNTIME_FILE_COUNT &&
        length(unique(first.(sonique_records))) ==
            SONIQUE_RUNTIME_FILE_COUNT &&
        canonical_set_sha256(sonique_records) ==
            SONIQUE_RUNTIME_SET_SHA256 || error(
        "Sonique runtime source set changed")

    (; environment_project_path=project,
       environment_project_sha256=ENVIRONMENT_PROJECT_SHA256,
       environment_manifest_path=environment_manifest,
       environment_manifest_sha256=ENVIRONMENT_MANIFEST_SHA256,
       source_archive_stage=stage,
       source_archive_sha256=SOURCE_ARCHIVE_SHA256,
       source_archive_file_count=SOURCE_ARCHIVE_FILE_COUNT,
       source_archive_manifest_path=stage_manifest_path,
       source_archive_manifest_sha256=SOURCE_ARCHIVE_MANIFEST_SHA256,
       reconstruction_runner_path=realpath(reconstruction),
       jadejcade_runtime_repository=jade_root,
       jadejcade_runtime_commit=JADEJCADE_RUNTIME_COMMIT,
       jadejcade_runtime_tracked_clean=true,
       jadejcade_runtime_file_count=JADEJCADE_RUNTIME_FILE_COUNT,
       jadejcade_runtime_set_sha256=JADEJCADE_RUNTIME_SET_SHA256,
       sonique_runtime_repository=sonique_root,
       sonique_runtime_commit=SONIQUE_RUNTIME_COMMIT,
       sonique_runtime_tracked_clean=true,
       sonique_runtime_file_count=SONIQUE_RUNTIME_FILE_COUNT,
       sonique_runtime_set_sha256=SONIQUE_RUNTIME_SET_SHA256,
       sonique_runtime_lock_path=sonique_lock,
       sonique_runtime_lock_sha256=SONIQUE_RUNTIME_LOCK_SHA256)
end

function source_record()
    VERSION == EXPECTED_JULIA || error("Julia $EXPECTED_JULIA required")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    sha_file(BASE_RUNNER) == BASE_RUNNER_SHA256 || error("frozen base runner changed")
    git_output("rev-parse", "HEAD") == SOURCE_BASE_COMMIT || error(
        "DARIA matrix source base changed")
    success(Cmd(["git", "-C", ROOT, "diff", "--no-ext-diff", "--quiet",
                 "--exit-code", "--"])) ||
        error("tracked DARIA matrix source differs from its source base")
    success(Cmd(["git", "-C", ROOT, "diff", "--cached", "--no-ext-diff",
                 "--quiet", "--exit-code", "--"])) ||
        error("staged DARIA matrix source differs from its source base")
    reconstruction = reconstruction_path()
    isfile(reconstruction) && sha_file(reconstruction) == RECONSTRUCTION_RUNNER_SHA256 ||
        error("frozen receiver reconstruction changed")
    runtime = runtime_source_record(reconstruction)
    verification = Policy.verify_sources("matrix-source-record")
    (; commit=SOURCE_BASE_COMMIT, runner_sha256=sha_file(@__FILE__),
       policy_sha256=sha_file(POLICY_FILE),
       support_runner_sha256=sha_file(SUPPORT_RUNNER),
       base_runner_sha256=BASE_RUNNER_SHA256,
       reconstruction_runner_sha256=RECONSTRUCTION_RUNNER_SHA256,
       speed02_sha256=Policy.SPEED02_SOURCE_SHA256,
       numerical_closure_sha256=verification.numerical_closure_sha256,
       implementation_attempt_id=IMPLEMENTATION_ID,
       output_identity=OUTPUT_IDENTITY, schedule_attempt_id=SCHEDULE_ID,
       numerical_files=verification.files, runtime...)
end

function load_backend()
    BACKEND[] !== nothing && return BACKEND[]
    reconstruction = reconstruction_path()
    isfile(reconstruction) && sha_file(reconstruction) == RECONSTRUCTION_RUNNER_SHA256 ||
        error("frozen receiver reconstruction changed")
    Base.include(ReconstructionBackend, reconstruction)
    factory = Core.eval(ReconstructionBackend, :(()->begin
        evaluation = TEMPORALRXEVAL001Runner
        (; R=evaluation.R, EVAL=evaluation, C=evaluation.RX)
    end))
    loaded = Base.invokelatest(factory)
    reconstruction_jc = Base.invokelatest(getproperty, loaded.C, :JC)
    reconstruction_parity = Base.invokelatest(
        getproperty, reconstruction_jc, :Parity)
    reconstruction_parity !== Policy.S6.JC.Parity || error(
        "SPEED-02 unexpectedly reused reconstruction parity types")
    for snr in (-20.0, 0.0, 2.0, 4.0, 30.0)
        policy_maximum_updates(snr) == (snr <= 2 ? 10 : 50) || error(
            "SPEED-S3 schedule changed at specified SNR $snr")
    end
    BACKEND[] = loaded
    loaded
end

function load_paper_support(backend)
    loader = Base.invokelatest(getproperty, backend.R, :load_paper_support)
    Base.invokelatest(loader, Frozen.runtime_root())
end

function solve_speed02_problem(backend, state, problem, noise_power, payload_bits;
                               specified_snr_db::Real,
                               accept_word::Union{Nothing,Function}=nothing,
                               early_stop_on_accepted::Bool=true)
    expected = policy_maximum_updates(specified_snr_db)
    registered = Base.invokelatest(Frozen.registered_config,
        backend, problem, noise_power)
    bits = Base.invokelatest(Frozen.initial_bits, backend.R, problem)
    audit = backend.R.CORE._SolverDecoderAudit(strategy=:daria_speed02_matrix)
    candidate = state.receivers.candidate
    candidate.decoder_audit === nothing || error("decoder audit already active")
    candidate.decoder_audit = audit
    acceptance = accept_word === nothing ?
        (word -> backend.R.acceptance_predicate(
            candidate, state.code, word, payload_bits)) : accept_word
    timed = try
        @timed Base.invokelatest(Policy.solve, problem, problem.C0, bits;
            frozen_config=registered.config,
            specified_snr_db=Float64(specified_snr_db), iterations=expected,
            channel_kkt_tolerance=Frozen.TOLERANCE,
            nonincrease_tolerance=Frozen.TOLERANCE,
            accept_word=acceptance,
            early_stop_on_accepted, audit_systems=false)
    finally
        candidate.decoder_audit = nothing
    end
    solved = timed.value
    Policy.assert_result(solved)
    forbidden = backend.R.audit_zero(audit)
    result = solved.result
    channel_blocks = count(update -> get(update, :channel_ran, false),
        result.trace.updates)
    cache_ok = result.numerical_status === :passed ?
        Frozen.validate_cache(result.cache_counters, channel_blocks) :
        Frozen.validate_numerical_failure(result, channel_blocks)
    terminal = Frozen.terminal_integrity_error(result, forbidden.zero, cache_ok)
    terminal === nothing || error(terminal)
    (; result, seconds=timed.time, bytes=timed.bytes, registered,
       audit=forbidden, cache_valid=cache_ok, evaluation=solved.evaluation)
end

function assert_speed02_result(result, evaluation, specified_snr_db)
    expected = policy_maximum_updates(specified_snr_db)
    result.trace.iterations_requested == expected || error(
        "SPEED-02 trace requested another update ceiling")
    0 <= result.trace.iterations_run <= result.trace.update_attempts <= expected ||
        error("SPEED-02 exceeded its update ceiling")
    counters = result.workspace_counters
    counters.bit_workspace_builds == 1 || error("bit workspace build count changed")
    counters.bit_workspace_refills == result.trace.update_attempts || error(
        "bit workspace refill count changed")
    counters.csc_pattern_builds == 1 || error("bit-CSC pattern build count changed")
    counters.csc_numeric_refills == max(result.trace.update_attempts - 1, 0) ||
        error("bit-CSC numeric refill count changed")
    counters.csc_topology_checks == result.trace.update_attempts || error(
        "bit-CSC topology-check count changed")
    counters.csc_poison_events == 0 && counters.csc_fallbacks == 0 &&
        !counters.csc_poisoned || error("bit-CSC cache was poisoned or fell back")
    evaluation.evaluation_cache_builds == 1 || error(
        "evaluation cache build count changed")
    evaluation.channel_buffer_resizes <= 1 || error(
        "channel evaluation buffers repeatedly resized")
    true
end

function config_path(id)
    spec = CONFIGS[id]
    path = realpath(joinpath(config_root(), spec.file))
    sha_file(path) == spec.config_sha256 || error("$id configuration changed")
    path
end

function curves()
    rows = NamedTuple[]
    for capture in 1:4, hydrophone in 1:3, id in SELECTED_CONFIGURATIONS
        push!(rows, (; attempt_id=ATTEMPT_ID, rate="1/4", config=id,
            capture, hydrophone, curve_id="$id-red$capture-h$hydrophone",
            cases=47 * 16))
    end
    length(rows) == EXPECTED_CURVES || error("registered curve count changed")
    sum(row.cases for row in rows) == EXPECTED_CASES || error(
        "registered case count changed")
    length(unique(row.curve_id for row in rows)) == EXPECTED_CURVES || error(
        "registered curve IDs are not unique")
    rows
end

function verify_plan_source(manifest_source, observed)
    String(manifest_source["harness_commit"]) == SOURCE_BASE_COMMIT || error(
        "plan harness commit changed")
    String(manifest_source["runner_path"]) == realpath(@__FILE__) &&
        String(manifest_source["runner_sha256"]) == observed.runner_sha256 ||
        error("plan runner binding changed")
    String(manifest_source["policy_adapter_path"]) == realpath(POLICY_FILE) &&
        String(manifest_source["policy_adapter_sha256"]) ==
            observed.policy_sha256 || error("plan policy binding changed")
    runtime_bindings = Dict{String,Any}(
        "environment_project_path" => observed.environment_project_path,
        "environment_project_sha256" => observed.environment_project_sha256,
        "environment_manifest_path" => observed.environment_manifest_path,
        "environment_manifest_sha256" => observed.environment_manifest_sha256,
        "source_archive_stage" => observed.source_archive_stage,
        "source_archive_sha256" => observed.source_archive_sha256,
        "source_archive_file_count" => observed.source_archive_file_count,
        "source_archive_manifest_path" =>
            observed.source_archive_manifest_path,
        "source_archive_manifest_sha256" =>
            observed.source_archive_manifest_sha256,
        "reconstruction_runner_path" => observed.reconstruction_runner_path,
        "reconstruction_runner_sha256" =>
            observed.reconstruction_runner_sha256,
        "jadejcade_runtime_repository" =>
            observed.jadejcade_runtime_repository,
        "jadejcade_runtime_commit" => observed.jadejcade_runtime_commit,
        "jadejcade_runtime_tracked_clean" =>
            observed.jadejcade_runtime_tracked_clean,
        "jadejcade_runtime_file_count" =>
            observed.jadejcade_runtime_file_count,
        "jadejcade_runtime_set_sha256" =>
            observed.jadejcade_runtime_set_sha256,
        "sonique_runtime_repository" => observed.sonique_runtime_repository,
        "sonique_runtime_commit" => observed.sonique_runtime_commit,
        "sonique_runtime_tracked_clean" =>
            observed.sonique_runtime_tracked_clean,
        "sonique_runtime_file_count" => observed.sonique_runtime_file_count,
        "sonique_runtime_set_sha256" =>
            observed.sonique_runtime_set_sha256,
        "sonique_runtime_lock_path" => observed.sonique_runtime_lock_path,
        "sonique_runtime_lock_sha256" =>
            observed.sonique_runtime_lock_sha256)
    for (key, expected) in runtime_bindings
        get(manifest_source, key, nothing) == expected || error(
            "plan runtime provenance binding changed at $key")
    end
    labels = Dict(
        "coordinate" => "current_routemap/joint_cbz_coordinate_admm.jl",
        "robust" => "current_routemap/joint_cbz_robust_admm.jl",
        "temporal" => "current_routemap/joint_cbz_temporal_admm.jl",
        "receiver" => "current_routemap/joint_cbz_temporal_receiver.jl",
        "speed_s1" => "current_routemap/joint_cbz_temporal_speed_s1.jl",
        "speed_s2" => "current_routemap/joint_cbz_temporal_speed_s2.jl",
        "speed_s5" => "current_routemap/joint_cbz_temporal_speed_s5.jl",
        "speed_s6" => "current_routemap/joint_cbz_temporal_speed_s6.jl",
        "parity_polytope" => "jade_red12/joint_parity_admm.jl")
    for (label, relative) in labels
        path = realpath(joinpath(Policy.SOURCE_ROOT, relative))
        String(manifest_source[label * "_path"]) == path &&
            String(manifest_source[label * "_sha256"]) ==
                Policy.SOURCE_HASHES[relative] || error(
            "plan frozen source binding changed at $label")
    end
    true
end

function baseline_catalog_sha256(jobs)
    lines = String[]
    for job in jobs
        curve = String(job["curve_id"])
        hashes = Dict{String,Any}(job["baseline_hashes"])
        for name in sort!(collect(keys(hashes)))
            push!(lines, "$curve\t$name\t$(hashes[name])")
        end
    end
    bytes2hex(SHA.sha256(join(lines, "\n")))
end

function verify_registered_plan(manifest)
    get(manifest, "campaign", "") == ATTEMPT_ID || error(
        "campaign identity changed")
    String.(get(manifest, "attempt_ids", Any[])) == [ATTEMPT_ID] || error(
        "campaign attempt population changed")
    get(manifest, "implementation", "") == OUTPUT_IDENTITY &&
        get(manifest, "implementation_attempt_id", "") == IMPLEMENTATION_ID &&
        get(manifest, "output_identity", "") == OUTPUT_IDENTITY &&
        get(manifest, "schedule_attempt_id", "") == SCHEDULE_ID || error(
        "implementation or schedule identity changed")
    get(manifest, "parent_plan_sha256", "") == PARENT_PLAN_SHA256 || error(
        "registered SPEED-S3 parent plan identity changed")
    get(manifest, "imported_curves", -1) == 0 &&
        get(manifest, "imported_cases", -1) == 0 &&
        get(manifest, "planned_curves", 0) == EXPECTED_CURVES &&
        get(manifest, "planned_cases", 0) == EXPECTED_CASES &&
        get(manifest, "dispatchable_curves", 0) == EXPECTED_CURVES &&
        get(manifest, "dispatchable_cases", 0) == EXPECTED_CASES &&
        get(manifest, "dispatchable_speed02_curves", 0) == EXPECTED_CURVES &&
        get(manifest, "dispatchable_speed02_cases", 0) == EXPECTED_CASES &&
        get(manifest, "new_curves", 0) == EXPECTED_CURVES &&
        get(manifest, "new_cases", 0) == EXPECTED_CASES || error(
        "campaign import or dispatch population changed")
    get(manifest, "rate_1_4_curves", 0) == EXPECTED_CURVES &&
        get(manifest, "rate_1_4_cases", 0) == EXPECTED_CASES || error(
        "rate-1/4 population changed")
    get(manifest, "baseline_source_commit", "") == V7_SOURCE_COMMIT || error(
        "V7 baseline source context changed")
    assert_stopping_policy(manifest, "plan")
    jobs = get(manifest, "jobs", Any[])
    length(jobs) == EXPECTED_CURVES || error("plan curve count changed")
    expected = Dict(row.curve_id => row for row in curves())
    ids = String[String(job["curve_id"]) for job in jobs]
    ids == [row.curve_id for row in curves()] ||
        error("plan curve population differs from the registered matrix")
    counts = Dict(SIGNAL_POLICY_EXACT => 0, SIGNAL_POLICY_AUDIT => 0)
    for job in jobs
        row = expected[String(job["curve_id"])]
        String(job["attempt_id"]) == row.attempt_id &&
            String(job["rate"]) == row.rate &&
            String(job["configuration"]) == row.config &&
            Int(job["capture"]) == row.capture &&
            Int(job["hydrophone"]) == row.hydrophone &&
            Int(job["cases"]) == row.cases || error("plan differs at $(row.curve_id)")
        policy = String(job["baseline_signal_policy"])
        haskey(counts, policy) || error(
            "unregistered baseline signal policy at $(row.curve_id)")
        counts[policy] += 1
        isempty(Dict{String,Any}(job["baseline_hashes"])) && error(
            "baseline packet hashes absent at $(row.curve_id)")
    end
    counts == Dict(SIGNAL_POLICY_EXACT => EXPECTED_EXACT_CURVES,
        SIGNAL_POLICY_AUDIT => EXPECTED_AUDIT_CURVES) || error(
        "baseline signal-policy population changed")
    get(manifest, "exact_received_input_curves", 0) == EXPECTED_EXACT_CURVES &&
        get(manifest, "historical_signal_audit_curves", 0) ==
            EXPECTED_AUDIT_CURVES || error("baseline signal-policy totals changed")
    get(manifest, "baseline_catalog_sha256", "") ==
        baseline_catalog_sha256(jobs) == BASELINE_CATALOG_SHA256 || error(
        "baseline catalog digest changed")
    get(manifest, "standard_payload_identity_oracle", false) == true || error(
        "Standard payload identity oracle changed")
    get(manifest, "standard_signal_policy", "") ==
        "per_packet_physical_input" || error("Standard signal policy changed")
    get(manifest, "partial_fft_identity_oracle", true) == false || error(
        "Partial FFT identity boundary changed")
    true
end

function receiver_state(id, paper, backend)
    spec = CONFIGS[id]
    settings = paper.support.read_configuration(config_path(id))
    backend.R.check_geometry(settings)
    settings.nbits == spec.payload || error("$id payload changed")
    settings.frames == 47 && settings.seed == 4 || error("$id campaign changed")
    receivers = Base.invokelatest(backend.R.build_receivers_for_case, settings)
    code = receivers.code
    code.n == spec.n && code.k == spec.k && code.seed == 169_616_412 &&
        code.method == "frame_sparse" && code.npc == 14 || error("$id code changed")
    graph = backend.R.paper_graph_evidence(code)
    graph.parity_sha256 == spec.graph_sha256 || error("$id graph changed")
    layouts = Base.invokelatest(
        backend.R.CORE._frame_layouts, receivers.candidate, settings.fs)
    length(layouts) == spec.symbols || error("$id OFDM-symbol count changed")
    sum(length(layout.pilot_idx) for layout in layouts) == spec.tones || error(
        "$id pilot-tone count changed")
    layout = Frozen.direct_pilot_layout_hashes(
        backend.R.CORE, receivers.candidate, code, layouts)
    layout.bit_indices_sha256 == spec.bits || error("$id bit layout changed")
    layout.message_mask_sha256 == spec.message || error("$id message mask changed")
    layout.codeword_mask_sha256 == spec.codeword || error("$id codeword mask changed")
    (; settings, receivers, code, graph, layouts, layout)
end

function create_output(path)
    target = abspath(path)
    ispath(target) && error("refusing to overwrite output: $target")
    mkpath(dirname(target))
    mkdir(target)
    target
end

function baseline_signal_policy(root)
    manifest_path = joinpath(root, "manifest.json")
    isfile(manifest_path) || error("baseline manifest is missing: $root")
    manifest = read(manifest_path, String)
    has_config = isfile(joinpath(root, "config.toml"))
    linux = occursin(r"\"kernel\"\s*:\s*\"Linux\"", manifest) &&
        occursin(r"\"machine\"\s*:\s*\"x86_64-linux-gnu\"", manifest)
    windows = occursin(r"\"kernel\"\s*:\s*\"NT\"", manifest) &&
        occursin(r"\"machine\"\s*:\s*\"x86_64-w64-mingw32\"", manifest)
    compact = !has_config && occursin(
        r"\"scope\"\s*:\s*\"standard_partial_fft_only\"", manifest) &&
        occursin(r"\"source_reference\"\s*:", manifest)
    linux && has_config && return SIGNAL_POLICY_EXACT
    (windows && has_config) || compact || error(
        "baseline packet platform class is not registered: $root")
    SIGNAL_POLICY_AUDIT
end

function verify_baseline_packet(row, root)
    files = Dict(name => joinpath(root, name) for name in
        ("frames.csv", "manifest.json", "completion.json"))
    all(isfile, values(files)) || error("incomplete V7 packet: $root")
    occursin(r"\"status\"\s*:\s*\"complete\"",
        read(files["completion.json"], String)) || error(
        "V7 packet completion is not complete: $(row.curve_id)")
    config = joinpath(root, "config.toml")
    if isfile(config)
        sha_file(config) == CONFIGS[row.config].config_sha256 || error(
            "V7 packet has another configuration: $(row.curve_id)")
        files["config.toml"] = config
    else
        manifest = read(files["manifest.json"], String)
        occursin("\"configuration\": \"$(row.config)\"", manifest) &&
            occursin("\"capture\": $(row.capture)", manifest) &&
            occursin("\"hydrophone\": $(row.hydrophone)", manifest) || error(
            "compact V7 wrapper selector changed: $(row.curve_id)")
    end
    rows = Frozen.read_csv(files["frames.csv"])
    length(rows) == 1504 || error("V7 packet row count changed: $(row.curve_id)")
    standard = [item for item in rows if item["receiver"] == "standard"]
    partial = [item for item in rows if item["receiver"] == "partial_fft"]
    length(standard) == length(partial) == 752 || error(
        "V7 packet receiver counts changed: $(row.curve_id)")
    keys = Set((parse(Int, item["frame"]), parse(Float64, item["snr_db"]))
        for item in standard)
    keys == Set((frame, Float64(snr)) for frame in 1:47 for snr in 0:2:30) ||
        error("V7 Standard identity grid changed: $(row.curve_id)")
    all(item -> all(field -> length(item[field]) == 64, HASH_FIELDS[1:3]),
        standard) || error("V7 Standard semantic hashes missing: $(row.curve_id)")
    all(item -> all(field -> length(item[field]) in (0, 64), HASH_FIELDS[4:6]),
        standard) || error("V7 Standard signal hashes malformed: $(row.curve_id)")
    Dict(name * "_sha256" => sha_file(path) for (name, path) in files)
end

function standard_references(packet)
    rows = Frozen.read_csv(joinpath(packet, "frames.csv"))
    standard = [row for row in rows if row["receiver"] == "standard"]
    length(standard) == 752 || error("baseline Standard row count changed")
    Dict((parse(Float64, row["snr_db"]), parse(Int, row["frame"])) => row
        for row in standard)
end

function assert_baseline_identity(reference, observed, signal_policy)
    for field in (:payload_sha256, :snapshot, :payload_seed, :noise_seed,
                  :payload_bits)
        reference[string(field)] == string(getproperty(observed, field)) || error(
            "V7 Standard semantic identity mismatch at $field")
    end
    signal_policy in (SIGNAL_POLICY_EXACT, SIGNAL_POLICY_AUDIT) || error(
        "unregistered baseline signal policy")
    if signal_policy == SIGNAL_POLICY_EXACT
        for field in PHYSICAL_INPUT_HASH_FIELDS
            expected = reference[field]
            isempty(expected) && continue
            expected == string(getproperty(observed, Symbol(field))) || error(
                "V7 Standard Linux physical-input mismatch at $field")
        end
    end
    true
end

function read_plan(manifest_path; verify_packets=false)
    local_source = source_record()
    path = realpath(manifest_path)
    manifest = TOML.parsefile(path)
    verify_registered_plan(manifest)
    verify_plan_source(manifest["source"], local_source)
    if verify_packets
        expected = Dict(row.curve_id => row for row in curves())
        for job in manifest["jobs"]
            curve_id = String(job["curve_id"])
            row = expected[curve_id]
            packet = realpath(String(job["baseline_packet"]))
            verify_baseline_packet(row, packet) ==
                Dict{String,Any}(job["baseline_hashes"]) || error(
                "baseline packet changed: $curve_id")
            baseline_signal_policy(packet) ==
                String(job["baseline_signal_policy"]) || error(
                "baseline signal policy changed: $curve_id")
        end
    end
    (; local_source, source=manifest["source"], path, manifest,
       sha256=sha_file(path))
end

function gate(manifest_path)
    plan = read_plan(manifest_path; verify_packets=true)
    receipt = Dict{String,Any}(
        "schema_version" => 1, "status" => "passed",
        "stage" => "prelaunch_gate", "campaign" => ATTEMPT_ID,
        "attempt_id" => ATTEMPT_ID, "implementation" => OUTPUT_IDENTITY,
        "output_identity" => OUTPUT_IDENTITY,
        "implementation_attempt_id" => IMPLEMENTATION_ID,
        "schedule_attempt_id" => SCHEDULE_ID,
        "curves" => EXPECTED_CURVES, "cases" => EXPECTED_CASES,
        "plan_manifest_sha256" => plan.sha256,
        "source" => source_dict(plan.source), "finished_utc" => utc())
    println("DARIA-SPEED02-GATE-PASSED curves=$EXPECTED_CURVES " *
        "cases=$EXPECTED_CASES plan=$(plan.sha256)")
    receipt
end

function with_route3_lock(body::Function)
    inherited = get(ENV, "DARIA_SPEED02_ROUTE3_LOCK_FD",
        get(ENV, "PAPER_FILL_ROUTE3_LOCK_FD", ""))
    isempty(inherited) && return Frozen.with_route3_lock(body)
    lock_fd = tryparse(Int, inherited)
    lock_fd === nothing && error("invalid inherited Route-3 lock descriptor")
    realpath("/proc/self/fd/$lock_fd") == ROUTE3_LOCK_PATH || error(
        "inherited Route-3 lock descriptor points elsewhere")
    ccall(:flock, Cint, (Cint, Cint), lock_fd, 2 | 4) == 0 || error(
        "inherited Route-3 lock is not held")
    Frozen.ROUTE3_LOCK_HELD[] && error("nested inherited Route-3 lock state")
    Frozen.ROUTE3_LOCK_HELD[] = true
    try
        body()
    finally
        Frozen.ROUTE3_LOCK_HELD[] = false
    end
end

function generated_preflight(manifest_path, output_path)
    plan = read_plan(manifest_path; verify_packets=true)
    with_route3_lock() do
        backend = Base.invokelatest(load_backend)
        paper = Base.invokelatest(load_paper_support, backend)
        Base.invokelatest(generated_preflight_loaded, output_path, plan,
            backend, paper)
    end
end

function generated_preflight_loaded(output_path, plan, backend, paper)
    output = create_output(output_path)
    records = Dict{String,Any}[]
    for id in SELECTED_CONFIGURATIONS
        spec = CONFIGS[id]
        state = receiver_state(id, paper, backend)
        payload = rand(MersenneTwister(93_000 + spec.payload), Bool, spec.payload)
        corrected = JadeJcade.modulate(state.receivers.jade, payload,
            state.settings.fc, state.settings.fs)
        noise_power = mean(abs2, corrected) /
            10.0^(PREFLIGHT_SPECIFIED_SNR_DB / 10.0)
        corrected = corrected .+ sqrt(noise_power) .* randn(
            MersenneTwister(193_000 + spec.payload), ComplexF64, length(corrected))
        problem = Support.make_problem(backend, state, corrected, spec.known)
        solved = solve_speed02_problem(backend, state, problem, noise_power,
            spec.payload; specified_snr_db=PREFLIGHT_SPECIFIED_SNR_DB)
        assert_speed02_result(solved.result, solved.evaluation,
            PREFLIGHT_SPECIFIED_SNR_DB)
        solved.result.numerical_status === :passed || error(
            "$id SPEED-02 preflight solve failed")
        push!(records, Dict(
            "configuration" => id, "rate" => spec.rate,
            "fft_length" => spec.fft, "payload_bits" => spec.payload,
            "known_coordinates" => count(problem.fixed),
            "pilot_tones" => spec.tones, "coded_bits" => spec.n,
            "graph_sha256" => state.graph.parity_sha256,
            "bit_indices_sha256" => state.layout.bit_indices_sha256,
            "message_mask_sha256" => state.layout.message_mask_sha256,
            "codeword_mask_sha256" => state.layout.codeword_mask_sha256,
            "specified_snr_db" => PREFLIGHT_SPECIFIED_SNR_DB,
            "maximum_updates" => policy_maximum_updates(PREFLIGHT_SPECIFIED_SNR_DB),
            "update_attempts" => solved.result.trace.update_attempts,
            "numerical_status" => string(solved.result.numerical_status),
            "cache_valid" => solved.cache_valid,
            "forbidden_call_audit_zero" => solved.audit.zero,
            "evaluation_cache_builds" => solved.evaluation.evaluation_cache_builds,
            "channel_buffer_resizes" => solved.evaluation.channel_buffer_resizes,
            "csc_pattern_builds" =>
                solved.result.workspace_counters.csc_pattern_builds,
            "csc_numeric_refills" =>
                solved.result.workspace_counters.csc_numeric_refills))
    end
    runner_copy = joinpath(output, basename(@__FILE__))
    policy_copy = joinpath(output, basename(POLICY_FILE))
    cp(@__FILE__, runner_copy)
    cp(POLICY_FILE, policy_copy)
    artifacts = Dict(
        basename(runner_copy) => sha_file(runner_copy),
        basename(policy_copy) => sha_file(policy_copy))
    completion = merge(Dict{String,Any}(
        "schema_version" => 1, "stage" => "generated_preflight",
        "status" => "complete", "gate_passed" => true,
        "red_capture_data_opened" => false, "campaign" => ATTEMPT_ID,
        "attempt_id" => ATTEMPT_ID, "attempt_ids" => [ATTEMPT_ID],
        "implementation" => OUTPUT_IDENTITY,
        "output_identity" => OUTPUT_IDENTITY,
        "implementation_attempt_id" => IMPLEMENTATION_ID,
        "schedule_attempt_id" => SCHEDULE_ID,
        "plan_manifest_sha256" => plan.sha256,
        "configuration_count" => length(SELECTED_CONFIGURATIONS),
        "source" => source_dict(plan.source), "records" => records,
        "artifacts" => artifacts,
        "finished_utc" => utc()), stopping_policy_record())
    source_record() == plan.local_source || error("source changed during preflight")
    atomic_terminal_toml(joinpath(output, "completion.toml"), completion)
    println("DARIA-SPEED02-PREFLIGHT-PASSED $output")
    output
end

function expect_argument_error(label, body::Function)
    message = try
        body()
        error("$label did not reject invalid input")
    catch err
        err isa ArgumentError || rethrow()
        sprint(showerror, err)
    end
    message
end

"""Authenticate the retained SPEED-S3 policy without opening Red data."""
function policy_bridge(manifest_path, output_path)
    plan = read_plan(manifest_path; verify_packets=true)
    with_route3_lock() do
        backend = Base.invokelatest(load_backend)
        paper = Base.invokelatest(load_paper_support, backend)
        Base.invokelatest(policy_bridge_loaded, output_path, plan, backend, paper)
    end
end

function policy_bridge_loaded(output_path, plan, backend, paper)
    boundary_snrs = (-10.0, 0.0, 2.0, nextfloat(2.0), 4.0, 30.0)
    observed = Dict(string(snr) => policy_maximum_updates(snr)
        for snr in boundary_snrs)
    expected = Dict(string(snr) => (snr <= 2 ? 10 : 50)
        for snr in boundary_snrs)
    observed == expected || error("SPEED-S3 boundary policy changed")
    nonfinite = Dict(string(value) => expect_argument_error(
        "nonfinite specified SNR $value", () -> policy_maximum_updates(value))
        for value in (NaN, Inf, -Inf))
    mismatch_low = expect_argument_error("0 dB with 50 updates", () ->
        Policy.solve(nothing, nothing, nothing; frozen_config=nothing,
            specified_snr_db=0.0, iterations=50))
    mismatch_normal = expect_argument_error("4 dB with 10 updates", () ->
        Policy.solve(nothing, nothing, nothing; frozen_config=nothing,
            specified_snr_db=4.0, iterations=10))
    Policy.verify_sources("policy-bridge")

    # The generated signal is deliberately high-SNR while the offline policy
    # selector is 4 dB: this checks that the 50 ceiling comes only from the
    # campaign metadata, not from a receiver-side SNR estimate.
    id = "n2048-p15"
    spec = CONFIGS[id]
    state = receiver_state(id, paper, backend)
    payload = rand(MersenneTwister(602_015), Bool, spec.payload)
    clean = JadeJcade.modulate(state.receivers.jade, payload,
        state.settings.fc, state.settings.fs)
    noise_power = mean(abs2, clean) / 10.0^3
    corrected = clean .+ sqrt(noise_power) .* randn(
        MersenneTwister(702_015), ComplexF64, length(clean))
    problem = Support.make_problem(backend, state, corrected, spec.known)
    full = solve_speed02_problem(backend, state, problem, noise_power,
        spec.payload; specified_snr_db=4.0, accept_word=_ -> false,
        early_stop_on_accepted=false)
    assert_speed02_result(full.result, full.evaluation, 4.0)
    full.result.numerical_status === :passed &&
        full.result.trace.iterations_requested == 50 &&
        full.result.trace.iterations_run == 50 &&
        full.result.trace.update_attempts == 50 &&
        length(full.result.trace.updates) == 50 &&
        all(update -> update.completed, full.result.trace.updates) &&
        full.result.trace.decoder_calls == 0 && full.audit.zero || error(
        "generated 50-ceiling trace semantics changed")

    early = solve_speed02_problem(backend, state, problem, noise_power,
        spec.payload; specified_snr_db=4.0, accept_word=_ -> true,
        early_stop_on_accepted=true)
    assert_speed02_result(early.result, early.evaluation, 4.0)
    early.result.numerical_status === :passed && early.result.accepted &&
        early.result.termination_reason === :crc_accepted &&
        early.result.trace.iterations_requested == 50 &&
        1 <= early.result.trace.iterations_run ==
            early.result.trace.update_attempts < 50 &&
        early.result.trace.first_accepted_iteration ==
            early.result.trace.iterations_run &&
        early.result.trace.decoder_calls == 0 && early.audit.zero || error(
        "generated strict-acceptance early-stop semantics changed")

    solve_records = Dict{String,Any}[
        Dict("label" => "forced_full_50", "specified_snr_db" => 4.0,
            "maximum_updates" => 50,
            "iterations_run" => full.result.trace.iterations_run,
            "update_attempts" => full.result.trace.update_attempts,
            "termination_reason" => string(full.result.termination_reason),
            "decoder_audit_zero" => full.audit.zero,
            "cache_valid" => full.cache_valid,
            "evaluation_cache_builds" =>
                full.evaluation.evaluation_cache_builds),
        Dict("label" => "forced_early_acceptance", "specified_snr_db" => 4.0,
            "maximum_updates" => 50,
            "iterations_run" => early.result.trace.iterations_run,
            "update_attempts" => early.result.trace.update_attempts,
            "termination_reason" => string(early.result.termination_reason),
            "first_accepted_iteration" =>
                early.result.trace.first_accepted_iteration,
            "decoder_audit_zero" => early.audit.zero,
            "cache_valid" => early.cache_valid,
            "evaluation_cache_builds" =>
                early.evaluation.evaluation_cache_builds),
    ]

    output = create_output(output_path)
    runner_copy = joinpath(output, basename(@__FILE__))
    policy_copy = joinpath(output, basename(POLICY_FILE))
    cp(@__FILE__, runner_copy)
    cp(POLICY_FILE, policy_copy)
    artifacts = Dict(
        basename(runner_copy) => sha_file(runner_copy),
        basename(policy_copy) => sha_file(policy_copy))
    completion = merge(Dict{String,Any}(
        "schema_version" => 1, "stage" => "speed02_policy_bridge",
        "status" => "complete", "gate_passed" => true,
        "campaign" => ATTEMPT_ID, "attempt_id" => ATTEMPT_ID,
        "implementation" => OUTPUT_IDENTITY,
        "output_identity" => OUTPUT_IDENTITY,
        "implementation_attempt_id" => IMPLEMENTATION_ID,
        "schedule_attempt_id" => SCHEDULE_ID,
        "plan_manifest_sha256" => plan.sha256,
        "case_count" => length(boundary_snrs) + length(solve_records),
        "red_capture_data_opened" => false,
        "boundary_observations" => observed,
        "nonfinite_rejections" => nonfinite,
        "mismatch_low_rejection" => mismatch_low,
        "mismatch_normal_rejection" => mismatch_normal,
        "generated_solve_records" => solve_records,
        "artifacts" => artifacts, "source" => plan.source,
        "finished_utc" => utc()), stopping_policy_record())
    source_record() == plan.local_source || error(
        "source changed during policy bridge")
    atomic_terminal_toml(joinpath(output, "completion.toml"), completion)
    println("DARIA-SPEED02-POLICY-BRIDGE-PASSED $output")
    output
end

function run_job(manifest_path, curve_id, data_root, output_path; anchor=false)
    plan = read_plan(manifest_path)
    with_route3_lock() do
        backend = Base.invokelatest(load_backend)
        paper = Base.invokelatest(load_paper_support, backend)
        Base.invokelatest(run_job_loaded, plan, curve_id, data_root,
            output_path, backend, paper; anchor)
    end
end

function run_job_loaded(plan, curve_id, data_root, output_path,
                        backend, paper; anchor=false)
    selected = [job for job in plan.manifest["jobs"]
        if String(job["curve_id"]) == curve_id]
    length(selected) == 1 || error("curve absent or duplicated in plan: $curve_id")
    job = only(selected)
    registered = [row for row in curves() if row.curve_id == curve_id]
    length(registered) == 1 || error("curve is not in the registered matrix")
    row = only(registered)
    packet = realpath(String(job["baseline_packet"]))
    hashes = verify_baseline_packet(row, packet)
    hashes == Dict{String,Any}(job["baseline_hashes"]) || error(
        "baseline packet changed: $curve_id")
    signal_policy = baseline_signal_policy(packet)
    signal_policy == String(job["baseline_signal_policy"]) || error(
        "baseline signal policy changed: $curve_id")
    references = standard_references(packet)

    id, capture, hydrophone = row.config, row.capture, row.hydrophone
    state = receiver_state(id, paper, backend)
    spec = CONFIGS[id]
    support, lfm = paper.support, paper.lfm
    capture_entry = backend.R.selected_capture(data_root, capture, support)
    capture_entry.sha256 == CAPTURE_SHA256[capture] || error(
        "Red capture digest changed: $curve_id")
    lfm_config = state.settings.config["lfm"]
    geometry = lfm.Geometry(fs=state.settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = backend.R.acquisition_guard(
        state.receivers.jade, state.settings, lfm)
    data = support.capture_data(capture_entry.path)
    measured = support.capture_from_dict(data; receiver=hydrophone,
        name="red_$(capture)")
    probe = lfm.wrap(JadeJcade.modulate(state.receivers.jade,
        falses(state.settings.nbits), state.settings.fc, state.settings.fs), geometry)
    channel_samples = length(support.channel_input(
        probe, measured.fs, state.settings.fs))
    schedule = support.snapshots(measured, channel_samples, state.settings.frames)

    output = create_output(output_path)
    mkdir(joinpath(output, "traces"))
    cp(config_path(id), joinpath(output, "config.toml"))
    run_frames = anchor ? [1] : collect(1:47)
    run_snrs = anchor ? [18.0] : collect(0.0:2.0:30.0)
    expected_cases = length(run_frames) * length(run_snrs)
    run_manifest = merge(Dict{String,Any}(
        "schema_version" => 1, "campaign" => ATTEMPT_ID,
        "attempt_id" => ATTEMPT_ID, "curve_id" => curve_id,
        "configuration" => id, "configuration_sha256" => spec.config_sha256,
        "capture" => capture, "hydrophone" => hydrophone,
        "capture_sha256" => capture_entry.sha256,
        "stage" => anchor ? "measured_anchor" : "measured_curve",
        "frames" => run_frames, "snr_db" => run_snrs,
        "expected_rows" => expected_cases,
        "implementation" => OUTPUT_IDENTITY,
        "output_identity" => OUTPUT_IDENTITY,
        "implementation_attempt_id" => IMPLEMENTATION_ID,
        "schedule_attempt_id" => SCHEDULE_ID,
        "standard_payload_identity_oracle" => true,
        "baseline_signal_policy" => signal_policy,
        "baseline_packet" => packet, "baseline_hashes" => hashes,
        "plan_manifest_sha256" => plan.sha256,
        "source" => source_dict(plan.source), "created_utc" => utc()),
        stopping_policy_record())
    anchor && (run_manifest["maximum_updates"] =
        policy_maximum_updates(only(run_snrs)))
    open(joinpath(output, "manifest.toml"), "w") do io
        TOML.print(io, run_manifest; sorted=true)
    end

    columns = (:configuration, :capture, :hydrophone, :snr_db, :frame,
        :receiver, :source_receiver_id, :snapshot, :payload_seed, :noise_seed,
        :payload_bits, :payload_sha256, :transmitted_sha256, :replayed_sha256,
        :noise_sha256, :received_sha256, :corrected_sha256, :bit_errors,
        :decoded_bits, :payload_ber, :frame_success, :crc_valid,
        :syndrome_valid, :known_bits_valid, :receiver_accepted, :strict_accepted,
        :stopping_policy_input, :maximum_updates, :updates, :update_attempts,
        :numerical_status, :numerical_reason, :termination_reason,
        :decode_seconds, :allocated_bytes, :cache_valid,
        :bit_workspace_builds, :bit_workspace_refills, :csc_pattern_builds,
        :csc_numeric_refills, :csc_topology_checks, :csc_poison_events,
        :csc_fallbacks, :evaluation_cache_builds, :channel_buffer_resizes,
        :decoder_calls, :baseline_signal_policy, :baseline_reference_complete,
        :baseline_physical_input_hashes_match, :baseline_corrected_hash_status,
        :baseline_transmitted_sha256, :baseline_replayed_sha256,
        :baseline_noise_sha256, :baseline_received_sha256,
        :baseline_corrected_sha256, :trace, :trace_sha256)
    rows = NamedTuple[]
    physical = Dict{Int,Any}()
    frames_path = joinpath(output, "frames.csv")
    open(frames_path, "w") do io
        support.write_row(io, columns)
        for snr in run_snrs, frame in run_frames
            case_maximum_updates = policy_maximum_updates(snr)
            base = get!(physical, frame) do
                payload_seed = 4 + 100_000 * capture + frame
                noise_seed = 4 + 10_000_000 + 100_000 * capture +
                    1_000 * hydrophone + frame
                payload = rand(MersenneTwister(payload_seed), Bool,
                    state.settings.nbits)
                transmitted = lfm.wrap(JadeJcade.modulate(state.receivers.jade,
                    payload, state.settings.fc, state.settings.fs), geometry)
                channel_input = support.channel_input(
                    transmitted, measured.fs, state.settings.fs)
                guarded = support.apply_capture(measured, channel_input;
                    snapshot=schedule.starts[frame])
                replayed = support.modem_output(
                    guarded, measured.fs, state.settings.fs)
                unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
                    length(replayed))
                (; payload_seed, noise_seed, payload, transmitted, replayed,
                   unit_noise, snapshot=schedule.starts[frame],
                   reference_power=mean(abs2, replayed),
                   payload_sha256=support.sha_payload(payload),
                   transmitted_sha256=support.sha_signal(transmitted),
                   replayed_sha256=support.sha_signal(replayed))
            end
            noise_power = base.reference_power / 10.0^(snr / 10.0)
            noise = sqrt(noise_power) .* base.unit_noise
            received = base.replayed + noise
            acquired = lfm.acquire(received, geometry;
                fc=state.settings.fc, pilot_guard)
            acquired.diagnostics.acquired || error(
                "$curve_id frame=$frame snr=$snr acquisition failed")
            corrected = acquired.waveform
            identity = (; payload_sha256=base.payload_sha256,
                transmitted_sha256=base.transmitted_sha256,
                replayed_sha256=base.replayed_sha256,
                noise_sha256=support.sha_signal(noise),
                received_sha256=support.sha_signal(received),
                corrected_sha256=support.sha_signal(corrected),
                snapshot=base.snapshot, payload_seed=base.payload_seed,
                noise_seed=base.noise_seed, payload_bits=spec.payload)
            reference = references[(snr, frame)]
            assert_baseline_identity(reference, identity, signal_policy)
            reference_complete = all(field -> !isempty(reference[field]), HASH_FIELDS)
            physical_input_hashes_match = all(field -> isempty(reference[field]) ||
                reference[field] == string(getproperty(identity, Symbol(field))),
                PHYSICAL_INPUT_HASH_FIELDS)
            corrected_hash_status = isempty(reference["corrected_sha256"]) ?
                "unavailable" : reference["corrected_sha256"] ==
                identity.corrected_sha256 ? "match" : "mismatch"

            problem = Support.make_problem(backend, state, corrected, spec.known)
            solved = solve_speed02_problem(backend, state, problem, noise_power,
                spec.payload; specified_snr_db=snr)
            result = solved.result
            assert_speed02_result(result, solved.evaluation, snr)
            truth = backend.R.full_codeword(
                state.receivers.candidate, state.code, base.payload).word
            decoded = backend.R.payload_and_framed(state.receivers.candidate,
                state.code, result.word, spec.payload)
            truth_decoded = backend.R.payload_and_framed(state.receivers.candidate,
                state.code, truth, spec.payload)
            errors = count(decoded.payload .!= truth_decoded.payload)
            crc = backend.R.acceptance_predicate(state.receivers.candidate,
                state.code, result.word, spec.payload)
            fixed = all(result.word[problem.fixed] .==
                problem.fixed_bits[problem.fixed])
            strict = errors == 0 && crc && result.syndrome == 0 && fixed &&
                result.numerical_status === :passed
            trace = joinpath("traces", "f$(frame)_s$(round(Int, snr)).json")
            trace_record = merge(result.trace, (;
                campaign=ATTEMPT_ID, implementation=OUTPUT_IDENTITY,
                output_identity=OUTPUT_IDENTITY,
                implementation_attempt_id=IMPLEMENTATION_ID,
                schedule_attempt_id=SCHEDULE_ID,
                stopping_policy_input=STOPPING_POLICY_INPUT,
                specified_snr_db=snr, low_snr_threshold_db=LOW_SNR_THRESHOLD_DB,
                low_snr_maximum_updates=LOW_SNR_MAXIMUM_UPDATES,
                normal_maximum_updates=NORMAL_MAXIMUM_UPDATES,
                maximum_updates=case_maximum_updates,
                strict_acceptance_early_stopping=true,
                speed02_evaluation=solved.evaluation))
            support.write_json(joinpath(output, trace), Support.json_safe(trace_record))
            counters = result.workspace_counters
            values = (; configuration=id, capture, hydrophone, snr_db=snr,
                frame, receiver="cajode", source_receiver_id=OUTPUT_IDENTITY,
                snapshot=base.snapshot, payload_seed=base.payload_seed,
                noise_seed=base.noise_seed, payload_bits=spec.payload,
                identity.payload_sha256, identity.transmitted_sha256,
                identity.replayed_sha256, identity.noise_sha256,
                identity.received_sha256, identity.corrected_sha256,
                bit_errors=errors, decoded_bits=spec.payload,
                payload_ber=errors / spec.payload, frame_success=errors == 0,
                crc_valid=crc, syndrome_valid=result.syndrome == 0,
                known_bits_valid=fixed, receiver_accepted=result.accepted,
                strict_accepted=strict,
                stopping_policy_input=STOPPING_POLICY_INPUT,
                maximum_updates=case_maximum_updates,
                updates=result.trace.iterations_run,
                update_attempts=result.trace.update_attempts,
                numerical_status=string(result.numerical_status),
                numerical_reason=string(result.numerical_reason),
                termination_reason=string(result.termination_reason),
                decode_seconds=solved.seconds, allocated_bytes=solved.bytes,
                cache_valid=solved.cache_valid,
                bit_workspace_builds=counters.bit_workspace_builds,
                bit_workspace_refills=counters.bit_workspace_refills,
                csc_pattern_builds=counters.csc_pattern_builds,
                csc_numeric_refills=counters.csc_numeric_refills,
                csc_topology_checks=counters.csc_topology_checks,
                csc_poison_events=counters.csc_poison_events,
                csc_fallbacks=counters.csc_fallbacks,
                evaluation_cache_builds=solved.evaluation.evaluation_cache_builds,
                channel_buffer_resizes=solved.evaluation.channel_buffer_resizes,
                decoder_calls=0, baseline_signal_policy=signal_policy,
                baseline_reference_complete=reference_complete,
                baseline_physical_input_hashes_match=physical_input_hashes_match,
                baseline_corrected_hash_status=corrected_hash_status,
                baseline_transmitted_sha256=reference["transmitted_sha256"],
                baseline_replayed_sha256=reference["replayed_sha256"],
                baseline_noise_sha256=reference["noise_sha256"],
                baseline_received_sha256=reference["received_sha256"],
                baseline_corrected_sha256=reference["corrected_sha256"], trace,
                trace_sha256=sha_file(joinpath(output, trace)))
            support.write_row(io,
                Tuple(getproperty(values, column) for column in columns))
            push!(rows, values)
            println("daria-speed02 $curve_id frame=$frame " *
                "snr=$(round(Int, snr)); $(length(rows))/$expected_cases")
            flush(stdout)
        end
    end
    length(rows) == expected_cases || error("job row count changed")
    source_record() == plan.local_source || error("source changed during curve")
    verify_baseline_packet(row, packet) == hashes || error(
        "baseline packet changed during curve")
    artifacts = Dict{String,String}(
        "config.toml" => sha_file(joinpath(output, "config.toml")),
        "frames.csv" => sha_file(frames_path),
        "manifest.toml" => sha_file(joinpath(output, "manifest.toml")))
    for item in rows
        artifacts[item.trace] = item.trace_sha256
    end
    completion = merge(Dict{String,Any}(
        "schema_version" => 1, "status" => "complete",
        "campaign" => ATTEMPT_ID, "attempt_id" => ATTEMPT_ID,
        "curve_id" => curve_id, "rate" => "1/4", "configuration" => id,
        "stage" => anchor ? "measured_anchor" : "measured_curve",
        "capture" => capture, "hydrophone" => hydrophone,
        "cases" => expected_cases, "implementation" => OUTPUT_IDENTITY,
        "output_identity" => OUTPUT_IDENTITY,
        "implementation_attempt_id" => IMPLEMENTATION_ID,
        "schedule_attempt_id" => SCHEDULE_ID,
        "plan_manifest_sha256" => plan.sha256,
        "manifest_sha256" => artifacts["manifest.toml"],
        "artifacts" => artifacts, "finished_utc" => utc()),
        stopping_policy_record())
    anchor && (completion["maximum_updates"] =
        policy_maximum_updates(only(run_snrs)))
    atomic_terminal_toml(joinpath(output, "completion.toml"), completion)
    println(anchor ? "DARIA-SPEED02-ANCHOR-COMPLETE $output" :
        "DARIA-SPEED02-CURVE-COMPLETE $output")
    output
end

function usage(io=stdout)
    println(io, "usage:")
    println(io, "  run_daria_speed02_matrix.jl gate MANIFEST")
    println(io, "  run_daria_speed02_matrix.jl preflight MANIFEST OUTPUT")
    println(io, "  run_daria_speed02_matrix.jl policy-bridge MANIFEST OUTPUT")
    println(io, "  run_daria_speed02_matrix.jl run-job MANIFEST CURVE_ID DATA_ROOT OUTPUT")
    println(io, "  run_daria_speed02_matrix.jl run-anchor MANIFEST CURVE_ID DATA_ROOT OUTPUT")
end

function main(args=ARGS)
    isempty(args) && (usage(stderr); return 2)
    if args[1] == "gate" && length(args) == 2
        gate(args[2]); return 0
    elseif args[1] == "preflight" && length(args) == 3
        generated_preflight(args[2], args[3]); return 0
    elseif args[1] == "policy-bridge" && length(args) == 3
        policy_bridge(args[2], args[3]); return 0
    elseif args[1] == "run-job" && length(args) == 5
        run_job(args[2], args[3], args[4], args[5]); return 0
    elseif args[1] == "run-anchor" && length(args) == 5
        run_job(args[2], args[3], args[4], args[5]; anchor=true); return 0
    elseif args[1] in ("-h", "--help")
        usage(); return 0
    end
    usage(stderr)
    2
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(DariaSpeed02Matrix.main())
end
