#!/usr/bin/env julia

module R3ParityADMMRed001Runner

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML
import JadeJcade

# Reuse the tracked p075 replay/acquisition plumbing and the finalized exact
# C,b,z numerical core.  The two measured execution modes below remain
# separate so the objective-ranking stop cannot be bypassed accidentally.
module PaperPlumbing
include(joinpath(@__DIR__, "..", "jade_red12", "run_paper_graph.jl"))
end
using .PaperPlumbing: REPOSITORY_ROOT, acquisition_guard, check_geometry,
    degree_decode, git_output, inside, load_paper_support,
    paper_graph_evidence, receiver_options, selected_capture
include(joinpath(@__DIR__, "joint_cbz_coordinate_admm.jl"))

const JC = JointCBZCoordinateADMM
const CORE = JadeJcade.ReceiverCore

const ATTEMPT_ID = "R3-PARITY-ADMM-RED-001"
const EXPECTED_REPOSITORY_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/current-routemap-20261016"
const EXPECTED_BRANCH = "codex/current-routemap-20261016"
const EXPECTED_HEAD = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const EXPECTED_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-red-001"
const EXPECTED_ENVIRONMENT_ROOT = "/tmp/jade-r3-parity-admm-red-001-env"
const EXPECTED_SONIQUE_ROOT =
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004"
const EXPECTED_SONIQUE_HEAD = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const EXPECTED_CONFIG_PATH = joinpath(EXPECTED_SONIQUE_ROOT, "research", "jade",
    "experiments", "two_lfm", "configs", "n1024-p075.toml")
const EXPECTED_CONFIG_SHA256 =
    "911f9c742a1503bbb4e1d4a4e89e12c35d4ab46c58a924d690358951c3e6c600"
const EXPECTED_DATA_DIR =
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data"
const EXPECTED_CAPTURE_PATH = joinpath(EXPECTED_DATA_DIR, "red_1.mat")
const EXPECTED_CAPTURE_BYTES = 191_566_442
const EXPECTED_CAPTURE_SHA256 =
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const EXPECTED_GRAPH_SHA256 =
    "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const EXPECTED_JULIA = v"1.12.6"

const FRAME = 1
const CAPTURE = 1
const HYDROPHONE = 1
const SNR_DB = 18.0
const PAYLOAD_SEED = 100_005
const NOISE_SEED = 10_101_005
const EXPECTED_PAYLOAD_SHA256 =
    "60ab39c9f39bfe4a6e38091ca11dd3a1b04331ff10146fa12a13b2d12e853826"
const EXPECTED_TRANSMITTED_SHA256 =
    "3812f648accba355d7ad9d13726c3db9fea31a7d3fdf2ebd05259850de5e183b"
const EXPECTED_REPLAYED_SHA256 =
    "49b64346368fc984bcc55fd38312afc737d7f6891c9858ea7bf598f4d65e8b2a"
const EXPECTED_NOISE_SHA256 =
    "80518f177c041b5544c988df87db2b8be3f0f661ca20013a2086ed22fcf6b237"
const EXPECTED_RECEIVED_SHA256 =
    "c2a138bbaaa8aeb267a868ef7a7e292199cf221f403b397b4918b6e0ae880052"
const EXPECTED_CORRECTED_SHA256 =
    "16532e2d8bc5e328d6d1afa5f7f9d78ccd947dfa3f6af49b01f67fb1215b3657"
const EXPECTED_REFERENCE_POWER = 0.43242969751458527
const EXPECTED_NOISE_POWER = 0.006853548838088847

const EXPECTED_PAYLOAD_BITS = 1_774
const EXPECTED_FRAMED_BITS = 1_790
const EXPECTED_CODED_BITS = 10_200
const EXPECTED_CHECKS = 7_650
const EXPECTED_EDGES = 43_350
const EXPECTED_ACTIVE_RESPONSES = 15_280
const EXPECTED_GRAPH_SEED = 169_616_412
const EXPECTED_FIXED_COORDINATES = 760
const EXPECTED_CHANNEL_DIMENSIONS = (3, 1_024, 5)
const EXPECTED_CHANNEL_BYTES = prod(EXPECTED_CHANNEL_DIMENSIONS) *
    sizeof(ComplexF64)

const CORE_PATH = joinpath(@__DIR__, "joint_cbz_coordinate_admm.jl")
const CORE_TEST_PATH = joinpath(@__DIR__, "test_joint_cbz_coordinate_admm.jl")
const RUNNER_PATH = @__FILE__
const RUNNER_TEST_PATH = joinpath(@__DIR__, "test_joint_cbz_red_001.jl")
const CARD_PATH = joinpath(@__DIR__, "R3-PARITY-ADMM-RED-001.md")
const EXPECTED_CORE_SHA256 =
    "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84"
const EXPECTED_CORE_TEST_SHA256 =
    "fee3534ee3a898a0844bad7585f4b50ad89c4a25735a37884e34dca9c8da80d4"
const EXPECTED_CARD_CANONICAL_SHA256 =
    "44810359b2b3c7ca6b4b143f0740c82f45b3702302080286c020d556d5c88042"
const ZERO_DIGEST = repeat("0", 64)
const CARD_CANONICAL_LABEL = "card canonical SHA-256: `"
const RUNNER_LABEL = "runner SHA-256: `"

const TRUTH_PATH =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/bethe-cccp-red-diagnostic-20261016-GBDy2L/replay/truth/transmitted_bits.bin"
const TRUTH_FILE_SHA256 =
    "d101d68e3129e1dc01d9ca8af7954a8bafcbe2f828da856cb5caa494cb039583"
const TRUTH_WORD_SHA256 =
    "7c393d96bb4945d8fec36ff9fd4aba2904908cf4bbb78bb84d37a4b5f14d37a8"
const ACCEPTED_WORDS_PATH =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/bethe-cccp-red-diagnostic-20261016-GBDy2L/replay/checkpoints/accepted_words.bin"
const ACCEPTED_WORDS_FILE_SHA256 =
    "7453074c656e68c26e77749d9bfd93fda414afed1a936b63471cef05cedcf200"
const WRONG_WORD_SHA256 =
    "45193f6505834f534aba00ffc10a09c0c829bdd98ff725eb40c511a3684cede8"
const EXTERNAL_RANKING_INPUTS = (;
    truth=(; path=TRUTH_PATH, file_sha256=TRUTH_FILE_SHA256,
        word_sha256=TRUTH_WORD_SHA256),
    accepted_words=(; path=ACCEPTED_WORDS_PATH,
        file_sha256=ACCEPTED_WORDS_FILE_SHA256,
        retained_wrong_word_sha256=WRONG_WORD_SHA256))

const CONFIG = JC.Config(expected_variance_weight=1.0,
    channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
    beta=0.8, rho=3.0)
const MAX_UPDATES = 200
const MAX_BIT_SWEEPS = 50
const BIT_KKT_TOLERANCE = 1e-8
const CHANNEL_KKT_TOLERANCE = 1e-10
const NONINCREASE_RELATIVE_TOLERANCE = 1e-10
const STRICT_RANKING_RELATIVE_MARGIN = 1e-10

const REGISTERED_LABELS = Dict(
    "core" => "registered core SHA-256",
    "core_test" => "registered core test SHA-256",
    "runner_test" => "registered runner test SHA-256",
    "project" => "registered environment Project SHA-256",
    "manifest" => "registered environment Manifest SHA-256",
)

export parse_cli, sha_file, word_sha256, ranking_decision,
       reconstruct_frozen_case, candidate_initialization,
       load_archived_words, run_ranking, run_anchor, main,
       EXPECTED_RESULT_ROOT, EXPECTED_CONFIG_PATH, EXPECTED_DATA_DIR

sha_file(path::AbstractString) = open(path, "r") do io
    bytes2hex(SHA.sha256(io))
end

word_sha256(word) = bytes2hex(SHA.sha256(UInt8.(word)))

function assert_equal(actual, expected, label)
    actual == expected || error("$label changed: expected $expected, found $actual")
    actual
end

function assert_finite(value, label)
    all(isfinite, value) || error("$label contains a nonfinite value")
    value
end

function finite_tree(value)
    value === nothing && return true
    value isa Number && return isfinite(value)
    value isa NamedTuple && return all(finite_tree, values(value))
    value isa AbstractDict && return all(finite_tree, values(value))
    value isa Tuple && return all(finite_tree, value)
    value isa AbstractArray && return all(finite_tree, value)
    true
end

function to_toml(value)
    value === nothing && return "none"
    value isa Symbol && return String(value)
    value isa VersionNumber && return string(value)
    value isa DateTime && return string(value)
    value isa NamedTuple && return Dict(string(key) => to_toml(item)
        for (key, item) in pairs(value))
    value isa AbstractDict && return Dict(string(key) => to_toml(item)
        for (key, item) in pairs(value))
    value isa Tuple && return [to_toml(item) for item in value]
    value isa AbstractArray && return [to_toml(item) for item in value]
    value isa AbstractString && return String(value)
    value isa Real && return value
    value isa Bool && return value
    string(value)
end

function write_toml(path::AbstractString, value)
    (ispath(path) || islink(path)) && error(
        "refusing to overwrite result artifact: $path")
    open(path, "w") do io
        TOML.print(io, to_toml(value); sorted=true)
    end
    path
end

function write_complex_array(path::AbstractString, values)
    (ispath(path) || islink(path)) && error(
        "refusing to overwrite result artifact: $path")
    open(path, "w") do io
        write(io, vec(ComplexF64.(values)))
    end
    (; path, sha256=sha_file(path), dimensions=collect(size(values)),
       element_type="ComplexF64",
       byte_order=Base.ENDIAN_BOM == 0x04030201 ? "little" : "big")
end

function write_word(path::AbstractString, word)
    (ispath(path) || islink(path)) && error(
        "refusing to overwrite result artifact: $path")
    open(path, "w") do io
        write(io, UInt8.(word))
    end
    (; path, sha256=sha_file(path), word_sha256=word_sha256(word),
       bits=length(word), encoding="one UInt8 value per bit")
end

function execution_record(arguments)
    process_argv = if Sys.islinux() && isfile("/proc/self/cmdline")
        filter(!isempty, split(read("/proc/self/cmdline", String), '\0'))
    else
        String[]
    end
    (; process_argv, runner_arguments=String.(collect(arguments)),
       program_file=abspath(PROGRAM_FILE), working_directory=pwd(),
       julia_executable=joinpath(Sys.BINDIR, Base.julia_exename()),
       active_project=Base.active_project(),
       startup_file_option=Int(Base.JLOptions().startupfile),
       environment=Dict(name => get(ENV, name, "unset") for name in (
           "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "JULIA_NUM_THREADS",
           "SONIQUE_ROOT")))
end

function registered_hashes()
    text = read(CARD_PATH, String)
    result = Dict{String,String}()
    for (key, label) in REGISTERED_LABELS
        pattern = Regex("(?im)^" * replace(label, "-" => "\\-") *
                        "\\s*:\\s*`?([0-9a-f]{64})`?\\s*\$")
        found = match(pattern, text)
        found === nothing && error(
            "card is not execution-frozen; missing '$label: <sha256>'")
        result[key] = found.captures[1]
    end
    lock = validate_card_and_runner()
    result["runner"] = lock.runner_sha256
    result["card_canonical"] = lock.card_canonical_sha256
    result["card_exact"] = lock.card_sha256
    result
end

function canonical_card_text(path::AbstractString=CARD_PATH)
    lines = split(read(path, String), '\n'; keepempty=true)
    seen = Dict(CARD_CANONICAL_LABEL => 0, RUNNER_LABEL => 0)
    for index in eachindex(lines)
        for label in keys(seen)
            if startswith(lines[index], label)
                endswith(lines[index], "`") || error(
                    "malformed card lock line: $(lines[index])")
                digest = lines[index][length(label) + 1:end-1]
                occursin(r"^[0-9a-f]{64}$", digest) || error(
                    "malformed card digest: $digest")
                lines[index] = label * ZERO_DIGEST * "`"
                seen[label] += 1
            end
        end
    end
    all(==(1), values(seen)) || error(
        "the card must contain exactly one canonical-card and runner lock line")
    join(lines, '\n')
end

canonical_card_sha256(path::AbstractString=CARD_PATH) = bytes2hex(
    SHA.sha256(Vector{UInt8}(codeunits(canonical_card_text(path)))))

function card_lock_value(path::AbstractString, label::AbstractString)
    lines = filter(line -> startswith(line, label),
        split(read(path, String), '\n'; keepempty=true))
    length(lines) == 1 || error("expected exactly one card lock line for $label")
    line = only(lines)
    endswith(line, "`") || error("malformed card lock line: $line")
    digest = line[length(label) + 1:end-1]
    occursin(r"^[0-9a-f]{64}$", digest) || error(
        "malformed card digest: $digest")
    digest
end

function validate_card_and_runner()
    recorded_canonical = card_lock_value(CARD_PATH, CARD_CANONICAL_LABEL)
    actual_canonical = canonical_card_sha256(CARD_PATH)
    recorded_canonical == EXPECTED_CARD_CANONICAL_SHA256 || error(
        "the card records a different canonical SHA-256")
    actual_canonical == EXPECTED_CARD_CANONICAL_SHA256 || error(
        "the canonical RED-001 card changed: expected " *
        "$EXPECTED_CARD_CANONICAL_SHA256, got $actual_canonical")
    recorded_runner = card_lock_value(CARD_PATH, RUNNER_LABEL)
    actual_runner = sha_file(RUNNER_PATH)
    recorded_runner == actual_runner || error(
        "the RED-001 runner differs from the digest frozen in its card: " *
        "expected $recorded_runner, got $actual_runner")
    (; card_canonical_sha256=actual_canonical,
       card_sha256=sha_file(CARD_PATH), runner_sha256=actual_runner)
end

function source_files()
    relative = String[
        "Project.toml",
        joinpath("experiments", "current_routemap", basename(CARD_PATH)),
        joinpath("experiments", "current_routemap", basename(CORE_PATH)),
        joinpath("experiments", "current_routemap", basename(CORE_TEST_PATH)),
        joinpath("experiments", "current_routemap", basename(RUNNER_PATH)),
        joinpath("experiments", "current_routemap", basename(RUNNER_TEST_PATH)),
        joinpath("experiments", "jade_red12", "joint_parity_admm.jl"),
        joinpath("experiments", "jade_red12", "plan.toml"),
        joinpath("experiments", "jade_red12", "run_paired.jl"),
        joinpath("experiments", "jade_red12", "run_check_degree_curve.jl"),
        joinpath("experiments", "jade_red12", "run_joint_persistent_bethe_gate.jl"),
        joinpath("experiments", "jade_red12", "joint_persistent_bethe.jl"),
        joinpath("experiments", "jade_red12", "run_paper_graph.jl"),
    ]
    for (root, _, names) in walkdir(joinpath(REPOSITORY_ROOT, "src"))
        for name in names
            endswith(name, ".jl") || continue
            push!(relative, relpath(joinpath(root, name), REPOSITORY_ROOT))
        end
    end
    sort!(unique(relative))
end

function source_state()
    entries = [begin
        path = joinpath(REPOSITORY_ROOT, relative)
        isfile(path) || error("missing numerical source: $path")
        (; relative_path=relative, path, sha256=sha_file(path))
    end for relative in source_files()]
    (; repository_root=realpath(REPOSITORY_ROOT),
       branch=git_output(REPOSITORY_ROOT, "branch", "--show-current"),
       head=git_output(REPOSITORY_ROOT, "rev-parse", "HEAD"),
       tracked_diff=git_output(REPOSITORY_ROOT, "status", "--porcelain=v1",
           "--untracked-files=no"), files=entries)
end

function environment_state()
    project = Base.active_project()
    project === nothing && error("no active Julia project")
    project = abspath(project)
    environment_root = dirname(project)
    manifest = joinpath(environment_root, "Manifest.toml")
    isfile(project) || error("active Project.toml is missing")
    isfile(manifest) || error("active Manifest.toml is missing")
    (; root=realpath(environment_root), project,
       project_sha256=sha_file(project), manifest,
       manifest_sha256=sha_file(manifest), julia_version=string(VERSION),
       julia_executable=joinpath(Sys.BINDIR, Base.julia_exename()),
       julia_threads=Threads.nthreads(), blas_threads=BLAS.get_num_threads(),
       fftw_threads=FFTW.get_num_threads(),
       omp_threads=get(ENV, "OMP_NUM_THREADS", "unset"),
       openblas_threads=get(ENV, "OPENBLAS_NUM_THREADS", "unset"),
       julia_threads_environment=get(ENV, "JULIA_NUM_THREADS", "unset"),
       edge_gradient_adapter=String(PaperPlumbing.EDGE_GRADIENT_ADAPTER),
       edge_belief_enabled=PaperPlumbing.EDGE_BELIEF_ENABLED,
       edge_gradient_adapter_environment=
           get(ENV, "EDGE_GRADIENT_ADAPTER", "unset"),
       edge_belief_enabled_environment=
           get(ENV, "EDGE_BELIEF_ENABLED", "unset"))
end

function assert_registered_execution(source, environment)
    assert_equal(realpath(REPOSITORY_ROOT), EXPECTED_REPOSITORY_ROOT,
        "checkout path")
    assert_equal(source.branch, EXPECTED_BRANCH, "branch")
    assert_equal(source.head, EXPECTED_HEAD, "Git HEAD")
    isempty(source.tracked_diff) || error(
        "tracked source differs from HEAD:\n$(source.tracked_diff)")
    assert_equal(VERSION, EXPECTED_JULIA, "Julia version")
    assert_equal(Int(Base.JLOptions().startupfile), 2,
        "Julia startup-file option")
    assert_equal(Threads.nthreads(), 1, "Julia thread count")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    assert_equal(BLAS.get_num_threads(), 1, "BLAS thread count")
    assert_equal(FFTW.get_num_threads(), 1, "FFTW thread count")
    assert_equal(get(ENV, "OMP_NUM_THREADS", ""), "1", "OMP_NUM_THREADS")
    assert_equal(get(ENV, "OPENBLAS_NUM_THREADS", ""), "1",
        "OPENBLAS_NUM_THREADS")
    assert_equal(get(ENV, "JULIA_NUM_THREADS", ""), "1",
        "JULIA_NUM_THREADS")
    assert_equal(environment.root, EXPECTED_ENVIRONMENT_ROOT,
        "active environment root")
    assert_equal(realpath(dirname(dirname(pathof(JadeJcade)))),
        EXPECTED_REPOSITORY_ROOT, "loaded JadeJcade root")
    assert_equal(sha_file(CORE_PATH), EXPECTED_CORE_SHA256, "core hash")
    assert_equal(sha_file(CORE_TEST_PATH), EXPECTED_CORE_TEST_SHA256,
        "core-test hash")

    frozen = registered_hashes()
    observed = Dict(
        "core" => sha_file(CORE_PATH),
        "core_test" => sha_file(CORE_TEST_PATH),
        "runner" => sha_file(RUNNER_PATH),
        "runner_test" => sha_file(RUNNER_TEST_PATH),
        "project" => environment.project_sha256,
        "manifest" => environment.manifest_sha256,
        "card_canonical" => canonical_card_sha256(CARD_PATH),
        "card_exact" => sha_file(CARD_PATH),
    )
    for key in sort!(collect(keys(frozen)))
        assert_equal(observed[key], frozen[key], "registered $key hash")
    end
    frozen
end

function require_sonique()
    value = get(ENV, "SONIQUE_ROOT", "")
    isempty(value) && error("set SONIQUE_ROOT to the registered Sonique checkout")
    root = realpath(abspath(value))
    assert_equal(root, EXPECTED_SONIQUE_ROOT, "Sonique root")
    head = git_output(root, "rev-parse", "HEAD")
    assert_equal(head, EXPECTED_SONIQUE_HEAD, "Sonique HEAD")
    status = git_output(root, "status", "--porcelain=v1", "--untracked-files=all")
    isempty(status) || error("Sonique worktree is not clean:\n$status")
    root
end

function build_receivers_for_case(settings)
    options = receiver_options(settings.modem)
    jade = JadeJcade.Jade.Modulation(; options...)
    candidate = JadeJcade.Jade.Modulation(; options...)
    code = CORE._code(jade)
    candidate.code = code
    isvalid(jade, settings.fc, settings.fs) || error("invalid JADE geometry")
    isvalid(candidate, settings.fc, settings.fs) ||
        error("invalid candidate geometry")
    jade.decoding_route === :bp_feedback || error("JADE route changed")
    candidate.decoding_route === :bp_feedback ||
        error("candidate problem builder changed")
    CORE._code(candidate) === code || error("receivers do not share one graph")
    (; jade, candidate, code)
end

"""
Reconstruct the one registered physical case and assert every frozen identity.
This function performs no candidate, ranking, JADE, or archived-word solve and
writes no result artifact, so the focused test can validate acquisition alone.
"""
function reconstruct_frozen_case(config_path::AbstractString,
                                 data_dir::AbstractString)
    assert_equal(realpath(abspath(config_path)), EXPECTED_CONFIG_PATH,
        "configuration path")
    assert_equal(realpath(abspath(data_dir)), EXPECTED_DATA_DIR, "data directory")
    assert_equal(sha_file(config_path), EXPECTED_CONFIG_SHA256,
        "configuration hash")
    sonique_root = require_sonique()
    paper = load_paper_support(sonique_root)
    Base.invokelatest(reconstruct_frozen_case_loaded,
        abspath(config_path), abspath(data_dir), paper)
end

# `load_paper_support` includes the pinned Sonique replay module dynamically.
# Enter the newest world before touching any of its methods; Julia 1.12 rejects
# a direct call from the world in which `reconstruct_frozen_case` began.
function reconstruct_frozen_case_loaded(config_path::AbstractString,
                                        data_dir::AbstractString, paper)
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(config_path)
    check_geometry(settings)
    assert_equal(settings.nbits, EXPECTED_PAYLOAD_BITS, "payload-bit count")
    assert_equal(settings.seed, 4, "configuration seed")

    receivers = build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    graph = paper_graph_evidence(code)
    assert_equal(graph.parity_sha256, EXPECTED_GRAPH_SHA256, "graph hash")
    assert_equal(code.n, EXPECTED_CODED_BITS, "coded-bit count")
    assert_equal(code.k, 2_550, "LDPC message length")
    assert_equal(code.seed, EXPECTED_GRAPH_SEED, "graph seed")
    assert_equal(length(code.check_vars), EXPECTED_CHECKS, "parity-check count")
    assert_equal(sum(length, code.check_vars), EXPECTED_EDGES, "Tanner-edge count")

    capture_entry = selected_capture(data_dir, CAPTURE, support)
    assert_equal(capture_entry.path, EXPECTED_CAPTURE_PATH, "capture path")
    assert_equal(capture_entry.sha256, EXPECTED_CAPTURE_SHA256, "capture hash")
    assert_equal(capture_entry.bytes, EXPECTED_CAPTURE_BYTES, "capture bytes")

    layouts = CORE._frame_layouts(candidate, settings.fs)
    assert_equal(length(layouts), 5, "OFDM-symbol count")
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = acquisition_guard(jade, settings, lfm)

    payload = rand(MersenneTwister(PAYLOAD_SEED), Bool, settings.nbits)
    assert_equal(support.sha_payload(payload), EXPECTED_PAYLOAD_SHA256,
        "payload hash")
    # The JADE control acts as the transmitter.  Do not expose the registered
    # payload to the candidate modem while constructing the receiver input.
    modem_payload = JadeJcade.modulate(jade, payload, settings.fc, settings.fs)
    transmitted = lfm.wrap(modem_payload, geometry)
    assert_equal(support.sha_signal(transmitted), EXPECTED_TRANSMITTED_SHA256,
        "transmitted-waveform hash")

    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=HYDROPHONE, name="red_1")
    channel_samples = length(support.channel_input(
        transmitted, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    assert_equal(schedule.starts[FRAME], 1, "snapshot")
    channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
    guarded = support.apply_capture(capture, channel_input;
        snapshot=schedule.starts[FRAME])
    replayed = support.modem_output(guarded, capture.fs, settings.fs)
    assert_equal(support.sha_signal(replayed), EXPECTED_REPLAYED_SHA256,
        "replayed-waveform hash")
    reference_power = mean(abs2, replayed)
    assert_equal(reference_power, EXPECTED_REFERENCE_POWER, "reference power")
    noise_power = reference_power / 10.0^(SNR_DB / 10.0)
    assert_equal(noise_power, EXPECTED_NOISE_POWER, "noise power")
    unit_noise = randn(MersenneTwister(NOISE_SEED), ComplexF64, length(replayed))
    noise = sqrt(noise_power) .* unit_noise
    assert_equal(support.sha_signal(noise), EXPECTED_NOISE_SHA256, "noise hash")
    received = replayed + noise
    assert_equal(support.sha_signal(received), EXPECTED_RECEIVED_SHA256,
        "received-sample hash")
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("registered two-LFM acquisition failed")
    corrected = acquired.waveform
    assert_equal(support.sha_signal(corrected), EXPECTED_CORRECTED_SHA256,
        "corrected-sample hash")

    construction_decoder_audit = CORE._SolverDecoderAudit(
        strategy=:r3_parity_admm_red_001_construction)
    previous_audit = candidate.decoder_audit
    previous_audit === nothing || error(
        "candidate decoder audit is already active during construction")
    candidate.decoder_audit = construction_decoder_audit
    observations = acquisition = selected = problem = nothing
    selected_index = 0
    try
        observations = CORE._frame_observations(
            candidate, corrected, length(layouts))
        acquisition = CORE._joint_cz_acquisition_candidates(
            candidate, layouts, observations)
        selected_index = argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                 for item in acquisition])
        selected = acquisition[selected_index]
        problem = CORE._joint_cz_materialize_candidate(candidate, code, layouts,
            observations, CORE._joint_cz_problem, selected)
    finally
        candidate.decoder_audit = previous_audit
    end
    construction_forbidden_call_audit = audit_zero(construction_decoder_audit)
    construction_forbidden_call_audit.zero || error(
        "candidate construction invoked a forbidden decoder path")
    problem.cfo == selected.cfo && problem.pilot_score == selected.pilot_score ||
        error("selected pilot-only CFO problem changed during materialization")
    assert_equal(length(problem.fixed), EXPECTED_CODED_BITS,
        "fixed-coordinate mask length")
    assert_equal(length(problem.fixed_bits), EXPECTED_CODED_BITS,
        "fixed-coordinate value length")
    assert_equal(count(problem.fixed), EXPECTED_FIXED_COORDINATES,
        "fixed-coordinate count")
    assert_equal(size(problem.C0), EXPECTED_CHANNEL_DIMENSIONS,
        "channel-state dimensions")
    candidate.frame_crc_bits == 16 || error(
        "registered candidate must use CRC-16")
    jade.frame_crc_bits == 16 || error("registered JADE control must use CRC-16")
    active_responses = sum(local_problem.neighbor_idx[response, carrier] > 0
        for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active
        for response in axes(problem.C0, 1))
    assert_equal(active_responses, EXPECTED_ACTIVE_RESPONSES,
        "active channel-response count")

    hashes = (; payload=EXPECTED_PAYLOAD_SHA256,
        transmitted=EXPECTED_TRANSMITTED_SHA256,
        replayed=EXPECTED_REPLAYED_SHA256, noise=EXPECTED_NOISE_SHA256,
        received=EXPECTED_RECEIVED_SHA256, corrected=EXPECTED_CORRECTED_SHA256)
    (; paper, support, lfm, settings, jade, candidate, code, graph, layouts,
       geometry, pilot_guard, payload, transmitted, replayed, noise, received,
       corrected, acquired, observations, acquisition, selected_index, problem,
       capture_entry, snapshot=schedule.starts[FRAME], reference_power,
       noise_power, hashes, active_responses,
       construction_forbidden_call_audit)
end

function candidate_initialization(problem; materialize_state::Bool=true)
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    seed.C == problem.C0 || error("candidate channel start differs from C0")
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    assert_finite(llr, "conditional channel LLR")
    b = Float64.(llr .< 0.0)
    b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    plan = JC.prepare(problem)
    state = materialize_state ? JC.initialize(problem, problem.C0, b; plan) :
        nothing
    if materialize_state
        all(iszero, state.parity.dual) || error(
            "candidate dual start is not zero")
        state.C == problem.C0 || error("candidate C start differs from C0")
        state.b == b || error("candidate hard-bit initialization changed")
    end
    (; state, plan, llr, b,
       parity_state_materialized=materialize_state,
       rule="b_i=1 iff conditional channel LLR_i<0, then overwrite fixed coordinates")
end

function full_codeword(modem, code, payload)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    message = CORE._build_message(modem, code, framed)
    word = BitVector(CORE._encode(code, message))
    CORE._syndrome_weight(code, word) == 0 ||
        error("regenerated transmitted word has nonzero syndrome")
    (; word, framed=BitVector(framed))
end

function payload_and_framed(modem, code, word, payload_nbits)
    framed_nbits = Int(payload_nbits) + modem.frame_crc_bits
    framed_metrics = Vector{Float64}(undef, framed_nbits)
    next_position = CORE._write_payload_metrics!(framed_metrics, 1, modem, code,
        ifelse.(word, 1.0, -1.0), framed_nbits)
    next_position == framed_nbits + 1 ||
        error("word does not contain the complete framed information sequence")
    framed = BitVector(framed_metrics .> 0)
    (; payload=framed[1:payload_nbits], framed)
end

function load_archived_words()
    assert_equal(sha_file(TRUTH_PATH), TRUTH_FILE_SHA256, "truth archive hash")
    assert_equal(sha_file(ACCEPTED_WORDS_PATH), ACCEPTED_WORDS_FILE_SHA256,
        "accepted-word archive hash")
    truth_record = open(deserialize, TRUTH_PATH)
    truth_record.payload_seed == PAYLOAD_SEED || error("truth payload seed changed")
    truth = BitVector(truth_record.word)
    assert_equal(length(truth), EXPECTED_CODED_BITS, "truth word length")
    assert_equal(word_sha256(truth), TRUTH_WORD_SHA256, "truth word hash")
    accepted = open(deserialize, ACCEPTED_WORDS_PATH)
    accepted isa AbstractVector && !isempty(accepted) ||
        error("accepted-word archive is empty or malformed")
    wrong = BitVector(last(accepted).hard.bits)
    assert_equal(length(wrong), EXPECTED_CODED_BITS, "wrong word length")
    assert_equal(word_sha256(wrong), WRONG_WORD_SHA256, "wrong word hash")
    truth != wrong || error("archived truth and wrong word are identical")
    (; truth, wrong, truth_record, accepted_count=length(accepted),
       final_wrong_iteration=Int(last(accepted).iteration))
end

function word_feasibility(problem, plan, word)
    length(word) == problem.nbits || return (length_ok=false,
        fixed_bits_valid=false, syndrome=-1)
    (; length_ok=true,
       fixed_bits_valid=all(word[problem.fixed] .==
                            problem.fixed_bits[problem.fixed]),
       syndrome=JC.syndrome_weight(plan, word))
end

function profile_word(problem, plan, word, label)
    feasibility = word_feasibility(problem, plan, word)
    feasibility.length_ok || error("$label word length differs")
    feasibility.fixed_bits_valid || error("$label word violates fixed coordinates")
    feasibility.syndrome == 0 || error("$label word violates parity checks")
    state = JC.initialize(problem, problem.C0, Float64.(word); plan)
    state.C == problem.C0 || error("$label channel did not start from C0")
    all(iszero, state.parity.dual) || error("$label dual did not start at zero")
    all(state.parity.z[edge] == state.b[plan.parity.variables[edge]]
        for edge in eachindex(plan.parity.variables)) || error(
        "$label local replicas do not equal the parity-valid hard word")
    before = JC.objective(problem, state, plan; config=CONFIG)
    update = JC.channel_update!(problem, state; config=CONFIG,
        kkt_tolerance=CHANNEL_KKT_TOLERANCE)
    after = JC.objective(problem, state, plan; config=CONFIG)
    repeated = JC.objective(problem, state, plan; config=CONFIG)
    finite = finite_tree((before, after, repeated, update, state.C, state.b,
        state.parity.q, state.parity.z, state.parity.dual,
        state.parity.projection_input, state.parity.projection_output,
        state.parity.variable_accumulator))
    reproduction_error = abs(repeated.loss - after.loss)
    zero_scale = max(1.0, abs(after.loss))
    zero_terms = maximum(abs, (after.terms.expected_variance,
        after.terms.binary, after.terms.consensus))
    nonincrease_tolerance = NONINCREASE_RELATIVE_TOLERANCE *
        max(1.0, abs(before.loss))
    zero_tolerance = STRICT_RANKING_RELATIVE_MARGIN * zero_scale
    (; label=String(label), state, feasibility, before, after, update,
       finite, repeated, reproduction_error,
       reevaluation_passed=reproduction_error <= 8eps(Float64) * zero_scale,
       zero_terms, zero_tolerance,
       zero_terms_passed=zero_terms <= zero_tolerance,
       nonincrease_passed=finite &&
           after.loss <= before.loss + nonincrease_tolerance,
       stationarity_passed=update.stationarity_passed &&
           update.maximum_relative_kkt <= CHANNEL_KKT_TOLERANCE)
end

function ranking_decision(truth_loss::Real, wrong_loss::Real;
                          numerical_passed::Bool=true)
    margin = STRICT_RANKING_RELATIVE_MARGIN *
        max(1.0, abs(Float64(truth_loss)), abs(Float64(wrong_loss)))
    strict_ordering_passed = isfinite(truth_loss) && isfinite(wrong_loss) &&
        Float64(truth_loss) + margin < Float64(wrong_loss)
    (; margin, difference=Float64(wrong_loss) - Float64(truth_loss),
       strict_ordering_passed,
       ranking_gate_passed=numerical_passed && strict_ordering_passed)
end

function ensure_output_location(result_root::AbstractString, mode::Symbol)
    root = abspath(result_root)
    assert_equal(root, EXPECTED_RESULT_ROOT, "result root")
    inside(root, realpath(REPOSITORY_ROOT)) &&
        error("result root is inside the JadeJcade checkout")
    inside(root, EXPECTED_SONIQUE_ROOT) &&
        error("result root is inside the Sonique checkout")
    if mode === :ranking
        (ispath(root) || islink(root)) && error(
            "registered result root already exists: $root")
        mkpath(joinpath(root, "ranking"))
        stage = joinpath(root, "ranking")
        !islink(root) && !islink(stage) && realpath(root) == root &&
            realpath(stage) == stage || error(
            "result root or ranking stage resolved through a symlink")
        return stage
    elseif mode === :anchor
        isdir(root) && !islink(root) && realpath(root) == root || error(
            "ranking result root is missing or resolved through a symlink: $root")
        entries = sort(readdir(root))
        entries == ["ranking"] || error(
            "result root contains a foreign or prior stage: $entries")
        ranking_stage = joinpath(root, "ranking")
        isdir(ranking_stage) && !islink(ranking_stage) &&
            realpath(ranking_stage) == ranking_stage || error(
            "ranking stage is missing or resolved through a symlink")
        stage = joinpath(root, "anchor")
        (ispath(stage) || islink(stage)) && error(
            "anchor stage already exists: $stage")
        mkpath(stage)
        return stage
    end
    error("unknown stage: $mode")
end

function copy_registered_file(source, destination)
    isfile(source) && !islink(source) || error("not a regular source file: $source")
    (ispath(destination) || islink(destination)) && error(
        "archive destination already exists: $destination")
    mkpath(dirname(destination))
    cp(source, destination; force=false, follow_symlinks=false)
    assert_equal(sha_file(destination), sha_file(source), "archived file hash")
    destination
end

function archive_execution_inputs(stage, source, environment, config_path)
    archived = Dict{String,String}()
    for entry in source.files
        assert_equal(sha_file(entry.path), entry.sha256,
            "source changed before archival: $(entry.relative_path)")
        destination = joinpath(stage, "source", "JadeJcade", entry.relative_path)
        copy_registered_file(entry.path, destination)
        archived[relpath(destination, stage)] = sha_file(destination)
    end
    for (name, path) in (("Project.toml", environment.project),
                         ("Manifest.toml", environment.manifest))
        expected = name == "Project.toml" ? environment.project_sha256 :
            environment.manifest_sha256
        assert_equal(sha_file(path), expected,
            "environment $name changed before archival")
        destination = joinpath(stage, "environment", name)
        copy_registered_file(path, destination)
        archived[relpath(destination, stage)] = sha_file(destination)
    end
    destination = joinpath(stage, "inputs", "config.toml")
    assert_equal(sha_file(config_path), EXPECTED_CONFIG_SHA256,
        "configuration changed before archival")
    copy_registered_file(config_path, destination)
    archived[relpath(destination, stage)] = sha_file(destination)
    archived
end

function output_hashes(stage; exclude=Set(["completion.toml"]))
    result = Dict{String,String}()
    for (root, _, names) in walkdir(stage), name in names
        relative = relpath(joinpath(root, name), stage)
        relative in exclude && continue
        path = joinpath(root, name)
        islink(path) && error("result artifact may not be a symlink: $relative")
        result[relative] = sha_file(path)
    end
    result
end


function stage_file_set(stage)
    result = Set{String}()
    for (root, directories, names) in walkdir(stage)
        for directory in directories
            path = joinpath(root, directory)
            islink(path) && error(
                "result artifact directory may not be a symlink: " *
                relpath(path, stage))
        end
        for name in names
            path = joinpath(root, name)
            relative = relpath(path, stage)
            islink(path) && error(
                "result artifact may not be a symlink: $relative")
            push!(result, relative)
        end
    end
    result
end

function assert_exact_stage_files(stage, expected)
    actual = stage_file_set(stage)
    wanted = Set(String.(collect(expected)))
    actual == wanted || error(
        "stage has missing or foreign files; missing=$(sort!(collect(setdiff(wanted, actual)))), foreign=$(sort!(collect(setdiff(actual, wanted))))")
    true
end

function preflight(config_path, data_dir)
    VERSION == EXPECTED_JULIA || error(
        "$ATTEMPT_ID requires Julia $EXPECTED_JULIA, found $VERSION")
    Threads.nthreads() == 1 || error("one Julia thread is required")
    Int(Base.JLOptions().startupfile) == 2 || error(
        "run with --startup-file=no")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    FFTW.get_num_threads() == 1 || error("one FFTW thread is required")
    PaperPlumbing.EDGE_GRADIENT_ADAPTER === :none || error(
        "RED-001 forbids ambient EDGE_GRADIENT_ADAPTER selection")
    PaperPlumbing.EDGE_BELIEF_ENABLED === false || error(
        "RED-001 forbids ambient EDGE_BELIEF_ENABLED selection")
    source = source_state()
    environment = environment_state()
    frozen = assert_registered_execution(source, environment)
    assert_equal(realpath(abspath(config_path)), EXPECTED_CONFIG_PATH,
        "configuration path")
    assert_equal(realpath(abspath(data_dir)), EXPECTED_DATA_DIR, "data directory")
    assert_equal(sha_file(config_path), EXPECTED_CONFIG_SHA256,
        "configuration hash")
    parsed_config = TOML.parsefile(config_path)
    get(get(parsed_config, "modem", Dict{String,Any}()),
        "frame_crc_bits", 0) == 16 || error(
        "registered configuration must declare CRC-16")
    assert_equal(filesize(EXPECTED_CAPTURE_PATH), EXPECTED_CAPTURE_BYTES,
        "capture bytes")
    assert_equal(sha_file(EXPECTED_CAPTURE_PATH), EXPECTED_CAPTURE_SHA256,
        "capture hash")
    sonique_root = require_sonique()
    (; source, environment, frozen, sonique_root,
       started_utc=string(now(UTC)))
end

function assert_registered_invocation(mode::Symbol, config_path, data_dir,
                                      result_root, command;
                                      ranking_completion=nothing)
    expected = String[String(mode), EXPECTED_CONFIG_PATH, EXPECTED_DATA_DIR,
        EXPECTED_RESULT_ROOT]
    if mode === :anchor
        push!(expected, joinpath(EXPECTED_RESULT_ROOT, "ranking",
            "completion.toml"))
    elseif mode !== :ranking
        error("unknown registered invocation mode: $mode")
    end
    actual = String.(collect(command))
    actual == expected || error(
        "registered $mode command arguments changed: expected $expected, got $actual")
    String.(ARGS) == expected || error(
        "global process arguments differ from the registered $mode command")
    Sys.islinux() || error("RED-001 is registered for the Linux command line")
    process_argv = filter(!isempty,
        split(read("/proc/self/cmdline", String), '\0'))
    registered_program = joinpath("experiments", "current_routemap",
        "run_joint_cbz_red_001.jl")
    expected_process_tail = vcat(["--startup-file=no",
        "--project=$EXPECTED_ENVIRONMENT_ROOT", registered_program], expected)
    length(process_argv) >= 2 && process_argv[2:end] ==
        expected_process_tail || error(
        "Julia process options differ from the exact registered command")
    registered_runner = joinpath(EXPECTED_REPOSITORY_ROOT, "experiments",
        "current_routemap", "run_joint_cbz_red_001.jl")
    realpath(RUNNER_PATH) == registered_runner || error(
        "loaded RED-001 runner is not the registered source path")
    realpath(abspath(PROGRAM_FILE)) == registered_runner || error(
        "RED-001 must be executed directly by its registered runner")
    realpath(pwd()) == EXPECTED_REPOSITORY_ROOT || error(
        "RED-001 must run from the registered checkout root")
    if mode === :anchor
        abspath(something(ranking_completion, "")) == last(expected) || error(
            "anchor ranking-completion argument changed")
    else
        ranking_completion === nothing || error(
            "ranking mode may not receive a ranking completion")
    end
    true
end

function common_manifest(mode, command, preflight_record, case, archived)
    (; schema_version=1, attempt_id=ATTEMPT_ID, stage=String(mode),
       created_utc=string(now(UTC)), command=execution_record(command),
       source=preflight_record.source,
       environment=preflight_record.environment,
       registered_hashes=preflight_record.frozen,
       sonique=(; root=preflight_record.sonique_root,
           head=EXPECTED_SONIQUE_HEAD),
       configuration=(; path=EXPECTED_CONFIG_PATH,
           sha256=EXPECTED_CONFIG_SHA256),
       capture=(; path=EXPECTED_CAPTURE_PATH, bytes=EXPECTED_CAPTURE_BYTES,
           sha256=EXPECTED_CAPTURE_SHA256, capture=CAPTURE,
           hydrophone=HYDROPHONE, frame=FRAME, snapshot=case.snapshot,
           snr_db=SNR_DB),
       graph=(; sha256=case.graph.parity_sha256, seed=case.code.seed,
           coded_bits=case.code.n, checks=length(case.code.check_vars),
           edges=sum(length, case.code.check_vars)),
       fixed_coordinates=(; count=count(case.problem.fixed),
           expected=EXPECTED_FIXED_COORDINATES,
           mask_length=length(case.problem.fixed),
           value_length=length(case.problem.fixed_bits)),
       channel_state=(; dimensions=collect(size(case.problem.C0)),
           expected_dimensions=collect(EXPECTED_CHANNEL_DIMENSIONS),
           binary_bytes=EXPECTED_CHANNEL_BYTES,
           active_responses=case.active_responses),
       seeds=(; payload=PAYLOAD_SEED, noise=NOISE_SEED),
       case_hashes=case.hashes,
       powers=(; reference=case.reference_power, noise=case.noise_power),
       objective=(; expected_variance_weight=CONFIG.expected_variance_weight,
           channel_anchor_weight=CONFIG.channel_anchor_weight,
           channel_smoothness_weight=CONFIG.channel_smoothness_weight,
           beta=CONFIG.beta, rho=CONFIG.rho, unnormalized=true),
       numerical_limits=(; updates=MAX_UPDATES,
           bit_sweeps_per_update=MAX_BIT_SWEEPS,
           bit_projected_kkt=BIT_KKT_TOLERANCE,
           channel_relative_kkt=CHANNEL_KKT_TOLERANCE,
           block_nonincrease_relative=NONINCREASE_RELATIVE_TOLERANCE),
       runtime_is_diagnostic_only=true,
       archived_files=archived)
end

function failure_completion(stage_name::Symbol, pre, command, result_root,
                            stage, exception; ranking_completion=nothing)
    common = (; attempt_id=ATTEMPT_ID, stage=String(stage_name),
        status="failed", started_utc=pre.started_utc,
        finished_utc=string(now(UTC)), command=execution_record(command),
        result_root=abspath(result_root), stage_path=stage,
        source=pre.source, environment=pre.environment,
        registered_hashes=pre.frozen,
        sonique=(; root=pre.sonique_root, head=EXPECTED_SONIQUE_HEAD),
        configuration=(; path=EXPECTED_CONFIG_PATH,
            sha256=EXPECTED_CONFIG_SHA256),
        capture=(; path=EXPECTED_CAPTURE_PATH, bytes=EXPECTED_CAPTURE_BYTES,
            sha256=EXPECTED_CAPTURE_SHA256),
        expected_case_hashes=(; payload=EXPECTED_PAYLOAD_SHA256,
            transmitted=EXPECTED_TRANSMITTED_SHA256,
            replayed=EXPECTED_REPLAYED_SHA256,
            noise=EXPECTED_NOISE_SHA256, received=EXPECTED_RECEIVED_SHA256,
            corrected=EXPECTED_CORRECTED_SHA256),
        exact_checkout_passed=true, branch_passed=true, head_passed=true,
        source_hashes_passed=true, environment_hashes_passed=true,
        julia_version_passed=true, startup_file_passed=true,
        thread_policy_passed=true, sonique_passed=true,
        configuration_passed=true, capture_passed=true,
        graph_passed=false, seeds_passed=false, case_hashes_passed=false,
        fixed_coordinate_identity_passed=false,
        fixed_coordinate_count=EXPECTED_FIXED_COORDINATES,
        fixed_coordinate_mask_length=EXPECTED_CODED_BITS,
        fixed_coordinate_value_length=EXPECTED_CODED_BITS,
        expected_channel_dimensions=collect(EXPECTED_CHANNEL_DIMENSIONS),
        expected_channel_bytes=EXPECTED_CHANNEL_BYTES,
        source_unchanged=false, environment_unchanged=false,
        sonique_unchanged=false, provenance_gate_passed=false,
        runtime_is_diagnostic_only=true,
        error=sprint(showerror, exception),
        output_hashes=output_hashes(stage))
    if stage_name === :ranking
        gates = (; root_was_fresh=true,
            word_file_hashes_passed=false, word_hashes_passed=false,
            word_lengths_passed=false, word_fixed_coordinates_passed=false,
            word_parity_passed=false, words_differ_passed=false,
            independent_profiles_passed=false, truth_finite_passed=false,
            wrong_finite_passed=false, truth_channel_kkt_passed=false,
            wrong_channel_kkt_passed=false,
            truth_reevaluation_passed=false,
            wrong_reevaluation_passed=false,
            truth_zero_terms_passed=false, wrong_zero_terms_passed=false,
            truth_channel_nonincrease_passed=false,
            wrong_channel_nonincrease_passed=false,
            numerical_gate_passed=false, strict_ordering_passed=false,
            strict_margin="not_reached", wrong_minus_truth_loss="not_reached",
            ranking_gate_passed=false, gate_passed=false,
            anchor_authorized=false, stopped_before_anchor=true,
            external_ranking_inputs=EXTERNAL_RANKING_INPUTS)
    elseif stage_name === :anchor
        gates = (; root_had_only_ranking_stage=true,
            root_entries_unchanged=false,
            ranking_completion=abspath(something(ranking_completion, "")),
            ranking_completion_passed=true, ranking_gate_passed=true,
            ranking_unchanged=false,
            external_ranking_input_identities_passed=true,
            external_ranking_word_files_unopened=true,
            candidate_truth_isolation_passed=false,
            same_corrected_samples_passed=false,
            numerical_finite_passed=false, every_bit_kkt_passed=false,
            every_channel_kkt_passed=false,
            every_bit_nonincrease_passed=false,
            every_channel_nonincrease_passed=false,
            exact_local_projections_passed=false,
            fixed_coordinates_preserved=false,
            parity_state_initializations_passed=false,
            persistent_parity_state_passed=false,
            parity_update_accounting_passed=false,
            complete_update_accounting_passed=false,
            zero_call_trace_passed=false,
            forbidden_call_audit_passed=false,
            update_budget_passed=false,
            acceptance_after_complete_update_passed=false,
            numerical_gate_passed=false,
            payload_bits=EXPECTED_PAYLOAD_BITS, payload_errors=-1,
            framed_information_bits=EXPECTED_FRAMED_BITS, framed_errors=-1,
            crc_bit_errors=-1, coded_bits=EXPECTED_CODED_BITS,
            coded_errors=-1, exact_payload_passed=false,
            exact_framed_information_passed=false,
            exact_coded_word_passed=false, correctness_gate_passed=false,
            syndrome=-1, syndrome_passed=false, fixed_bits_passed=false,
            crc_valid=false, crc_valid_wrong_word=false,
            no_crc_valid_wrong_word_passed=false,
            parity_gate_passed=false, accepted=false,
            first_accepted_update="not_reached",
            returned_first_accepted_word_passed=false,
            acceptance_gate_passed=false, candidate_updates=0,
            gate_passed=false, stopped_after_one_registered_case=true)
    else
        error("unknown failure-completion stage: $stage_name")
    end
    merge(common, gates)
end

function profile_record(profile, channel_file, word)
    (; label=profile.label, word_sha256=word_sha256(word),
       word_bits=length(word), feasibility=profile.feasibility,
       loss_before=profile.before.loss, loss=profile.after.loss,
       terms_before=profile.before.terms, terms=profile.after.terms,
       reevaluated_loss=profile.repeated.loss,
       reevaluated_terms=profile.repeated.terms,
       channel_file=relpath(channel_file.path, dirname(channel_file.path)),
       channel_sha256=channel_file.sha256,
       channel_dimensions=channel_file.dimensions,
       channel_absolute_kkt=profile.update.maximum_absolute_kkt,
       channel_relative_kkt=profile.update.maximum_relative_kkt,
       channel_symbol_kkt=profile.update.symbol_kkt,
       channel_variables=profile.update.solved_variables,
       channel_kkt_tolerance=profile.update.kkt_tolerance,
       channel_solver=profile.update.solver,
       channel_conditional_exact=profile.update.conditional_exact,
       finite=profile.finite,
       stationarity_passed=profile.stationarity_passed,
       reevaluation_error=profile.reproduction_error,
       reevaluation_passed=profile.reevaluation_passed,
       zero_hard_word_terms_maximum=profile.zero_terms,
       zero_hard_word_terms_tolerance=profile.zero_tolerance,
       zero_hard_word_terms_passed=profile.zero_terms_passed,
       channel_block_nonincrease_passed=profile.nonincrease_passed)
end

function run_ranking(config_path::AbstractString, data_dir::AbstractString,
                     result_root::AbstractString; command=ARGS)
    assert_registered_invocation(:ranking, config_path, data_dir, result_root,
        command)
    pre = preflight(config_path, data_dir)
    stage = ensure_output_location(result_root, :ranking)
    completion_path = joinpath(stage, "completion.toml")
    try
        case = reconstruct_frozen_case(config_path, data_dir)
        # The archived truth and wrong word are first touched only after the
        # measured case and all of its frozen identities have reconstructed.
        archived = archive_execution_inputs(stage, pre.source, pre.environment,
            config_path)
        manifest = common_manifest(:ranking, command, pre, case, archived)
        manifest_path = write_toml(joinpath(stage, "manifest.toml"), manifest)

        words = load_archived_words()
        generated = full_codeword(case.candidate, case.code, case.payload)
        generated.word == words.truth || error(
            "archived truth differs from the independently regenerated word")
        BitVector(words.truth_record.payload) == case.payload || error(
            "archived payload differs from the reconstructed payload")
        plan = JC.prepare(case.problem)
        truth_profile = profile_word(case.problem, plan, words.truth, :truth)
        wrong_profile = profile_word(case.problem, plan, words.wrong, :wrong)
        truth_profile.state.C !== wrong_profile.state.C || error(
            "ranking profiles unexpectedly share one channel array")

        truth_channel = write_complex_array(
            joinpath(stage, "profiled_truth_C.bin"), truth_profile.state.C)
        wrong_channel = write_complex_array(
            joinpath(stage, "profiled_wrong_C.bin"), wrong_profile.state.C)
        truth_record = profile_record(truth_profile, truth_channel, words.truth)
        wrong_record = profile_record(wrong_profile, wrong_channel, words.wrong)
        numerical_passed = all((truth_profile.finite, wrong_profile.finite,
            truth_profile.stationarity_passed, wrong_profile.stationarity_passed,
            truth_profile.reevaluation_passed, wrong_profile.reevaluation_passed,
            truth_profile.zero_terms_passed, wrong_profile.zero_terms_passed,
            truth_profile.nonincrease_passed, wrong_profile.nonincrease_passed))
        decision = ranking_decision(truth_profile.after.loss,
            wrong_profile.after.loss; numerical_passed)
        ranking = (; attempt_id=ATTEMPT_ID,
            independent_channel_profiles=true,
            shared_profiled_channel=false,
            truth=truth_record, wrong=wrong_record,
            truth_and_wrong_differ=words.truth != words.wrong,
            accepted_archive_records=words.accepted_count,
            retained_wrong_iteration=words.final_wrong_iteration,
            strict_margin=decision.margin,
            wrong_minus_truth_loss=decision.difference,
            strict_ordering_passed=decision.strict_ordering_passed,
            numerical_gate_passed=numerical_passed,
            ranking_gate_passed=decision.ranking_gate_passed)
        ranking_path = write_toml(
            joinpath(stage, "objective_ranking.toml"), ranking)

        final_source = source_state()
        final_environment = environment_state()
        source_unchanged = final_source == pre.source
        environment_unchanged = final_environment == pre.environment
        sonique_unchanged = require_sonique() == pre.sonique_root
        config_unchanged = sha_file(config_path) == EXPECTED_CONFIG_SHA256
        capture_unchanged = sha_file(EXPECTED_CAPTURE_PATH) ==
            EXPECTED_CAPTURE_SHA256
        provenance_gate_passed = source_unchanged && environment_unchanged &&
            sonique_unchanged && config_unchanged && capture_unchanged
        gate_passed = decision.ranking_gate_passed && provenance_gate_passed
        assert_exact_stage_files(stage, vcat(collect(keys(archived)), [
            "manifest.toml", "objective_ranking.toml",
            "profiled_truth_C.bin", "profiled_wrong_C.bin"]))
        completion = (; attempt_id=ATTEMPT_ID, stage="ranking",
            status="complete", started_utc=pre.started_utc,
            finished_utc=string(now(UTC)), command=execution_record(command),
            result_root=abspath(result_root), stage_path=stage,
            source=pre.source, environment=pre.environment,
            registered_hashes=pre.frozen,
            sonique=(; root=pre.sonique_root, head=EXPECTED_SONIQUE_HEAD),
            configuration=(; path=EXPECTED_CONFIG_PATH,
                sha256=EXPECTED_CONFIG_SHA256),
            capture=(; path=EXPECTED_CAPTURE_PATH,
                bytes=EXPECTED_CAPTURE_BYTES,
                sha256=EXPECTED_CAPTURE_SHA256),
            case_hashes=case.hashes,
            graph=(; sha256=case.graph.parity_sha256, seed=case.code.seed),
            seeds=(; payload=PAYLOAD_SEED, noise=NOISE_SEED),
            fixed_coordinates=(; count=count(case.problem.fixed),
                mask_length=length(case.problem.fixed),
                value_length=length(case.problem.fixed_bits)),
            channel_state=(; dimensions=collect(size(case.problem.C0)),
                binary_bytes=EXPECTED_CHANNEL_BYTES,
                active_responses=case.active_responses),
            root_was_fresh=true, exact_checkout_passed=true,
            branch_passed=pre.source.branch == EXPECTED_BRANCH,
            head_passed=pre.source.head == EXPECTED_HEAD,
            source_hashes_passed=true, environment_hashes_passed=true,
            julia_version_passed=VERSION == EXPECTED_JULIA,
            startup_file_passed=Int(Base.JLOptions().startupfile) == 2,
            thread_policy_passed=Threads.nthreads() == 1 &&
                BLAS.get_num_threads() == 1 && FFTW.get_num_threads() == 1,
            sonique_passed=sonique_unchanged,
            sonique_unchanged, configuration_passed=config_unchanged,
            capture_passed=capture_unchanged,
            graph_passed=case.graph.parity_sha256 == EXPECTED_GRAPH_SHA256,
            seeds_passed=true, case_hashes_passed=true,
            fixed_coordinate_identity_passed=
                count(case.problem.fixed) == EXPECTED_FIXED_COORDINATES &&
                length(case.problem.fixed) == EXPECTED_CODED_BITS &&
                length(case.problem.fixed_bits) == EXPECTED_CODED_BITS,
            fixed_coordinate_count=count(case.problem.fixed),
            fixed_coordinate_mask_length=length(case.problem.fixed),
            fixed_coordinate_value_length=length(case.problem.fixed_bits),
            word_file_hashes_passed=true, word_hashes_passed=true,
            word_lengths_passed=true,
            word_fixed_coordinates_passed=
                truth_profile.feasibility.fixed_bits_valid &&
                wrong_profile.feasibility.fixed_bits_valid,
            word_parity_passed=truth_profile.feasibility.syndrome == 0 &&
                wrong_profile.feasibility.syndrome == 0,
            words_differ_passed=words.truth != words.wrong,
            independent_profiles_passed=
                truth_profile.state.C !== wrong_profile.state.C,
            truth_finite_passed=truth_profile.finite,
            wrong_finite_passed=wrong_profile.finite,
            truth_channel_kkt_passed=truth_profile.stationarity_passed,
            wrong_channel_kkt_passed=wrong_profile.stationarity_passed,
            truth_reevaluation_passed=truth_profile.reevaluation_passed,
            wrong_reevaluation_passed=wrong_profile.reevaluation_passed,
            truth_zero_terms_passed=truth_profile.zero_terms_passed,
            wrong_zero_terms_passed=wrong_profile.zero_terms_passed,
            truth_channel_nonincrease_passed=truth_profile.nonincrease_passed,
            wrong_channel_nonincrease_passed=wrong_profile.nonincrease_passed,
            numerical_gate_passed=numerical_passed,
            strict_ordering_passed=decision.strict_ordering_passed,
            strict_margin=decision.margin,
            wrong_minus_truth_loss=decision.difference,
            source_unchanged, environment_unchanged,
            provenance_gate_passed, ranking_gate_passed=gate_passed,
            gate_passed, anchor_authorized=gate_passed,
            stopped_before_anchor=true,
            runtime_is_diagnostic_only=true,
            manifest_sha256=sha_file(manifest_path),
            objective_ranking_sha256=sha_file(ranking_path),
            # The raw archived words remain at their registered external
            # locations.  Stage 2 validates these recorded identities without
            # opening or copying either truth-bearing file.
            external_ranking_inputs=EXTERNAL_RANKING_INPUTS,
            output_hashes=output_hashes(stage))
        write_toml(completion_path, completion)
        println(gate_passed ? "RANKING-GATE-PASSED" :
            "RANKING-GATE-FAILED; STOP BEFORE ANCHOR")
        stage
    catch exception
        failure = failure_completion(:ranking, pre, command, result_root,
            stage, exception)
        ispath(completion_path) || write_toml(completion_path, failure)
        rethrow()
    end
end

function audit_zero(audit)
    values = Dict(string(name) => getfield(audit, name)
        for name in fieldnames(typeof(audit)))
    zero = all((name == "strategy" || iszero(value))
        for (name, value) in values)
    (; zero, values)
end

function acceptance_predicate(modem, code, word, payload_nbits)
    modem.frame_crc_bits == 16 || error(
        "RED-001 acceptance requires CRC-16")
    metrics = ifelse.(word, 1.0, -1.0)
    result = CORE._frame_crc_valid_from_metrics(
        modem, code, metrics, payload_nbits)
    result === nothing && error("CRC-16 acceptance returned no decision")
    Bool(result)
end

function strict_candidate(problem, modem, code, payload_nbits)
    problem.m === modem || error("candidate modem differs from problem modem")
    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_red_001)
    previous_audit = modem.decoder_audit
    previous_audit === nothing || error("candidate decoder audit is already active")
    modem.decoder_audit = audit
    initialized = nothing
    plan = nothing
    result = nothing
    try
        # `JC.solve` owns the one and only measured parity-state
        # initialization.  Here we prepare only C0, hard b, and the flat plan.
        initialized = candidate_initialization(problem; materialize_state=false)
        plan = initialized.plan
        result = JC.solve(problem, problem.C0, initialized.b;
            plan, config=CONFIG, iterations=MAX_UPDATES,
            bit_kkt_tolerance=BIT_KKT_TOLERANCE,
            bit_max_sweeps=MAX_BIT_SWEEPS,
            channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE,
            accept_word=word -> acceptance_predicate(
                modem, code, word, payload_nbits),
            early_stop_on_accepted=true)
    finally
        modem.decoder_audit = previous_audit
    end
    forbidden = audit_zero(audit)
    forbidden.zero || error("candidate invoked a forbidden decoder path")
    trace = merge(result.trace, (; forbidden_call_audit=forbidden))
    merge(result, (; plan, trace, initialized,
        first_accepted_update=result.trace.first_accepted_iteration))
end

function warmup_receivers(case)
    warm_seed = case.settings.seed + 90_300
    warm_payload = rand(MersenneTwister(warm_seed), Bool, case.settings.nbits)
    waveform = JadeJcade.modulate(
        case.jade, warm_payload, case.settings.fc, case.settings.fs)
    wrapped = case.lfm.wrap(waveform, case.geometry)
    acquired = case.lfm.acquire(
        [zeros(ComplexF64, 40); wrapped; zeros(ComplexF64, 256)],
        case.geometry; fc=case.settings.fc, case.pilot_guard)
    acquired.diagnostics.acquired || error("clean warm-up acquisition failed")
    # JADE takes its normal complete clean-frame route.
    jade = degree_decode("jade_bp", case.jade, warm_payload,
        acquired.waveform, case.settings)
    jade.errors == 0 && jade.crc_valid && jade.syndrome == 0 ||
        error("JADE clean warm-up failed")
    # Candidate compilation uses a separate clean problem and one exact block
    # sequence.  It cannot carry state into the registered measured solve.
    observations = CORE._frame_observations(
        case.candidate, acquired.waveform, length(case.layouts))
    acquisition = CORE._joint_cz_acquisition_candidates(
        case.candidate, case.layouts, observations)
    selected = acquisition[argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                   for item in acquisition])]
    problem = CORE._joint_cz_materialize_candidate(case.candidate, case.code,
        case.layouts, observations, CORE._joint_cz_problem, selected)
    initialized = candidate_initialization(problem)
    update = JC.step!(problem, initialized.state, initialized.plan;
        config=CONFIG, bit_kkt_tolerance=BIT_KKT_TOLERANCE,
        bit_max_sweeps=MAX_BIT_SWEEPS,
        channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE)
    update.completed || error(
        "candidate clean warm-up update did not certify: $(update.numerical_reason)")
    (; seed=warm_seed, payload_sha256=case.support.sha_payload(warm_payload),
       corrected_sha256=case.support.sha_signal(acquired.waveform),
       candidate_updates=1, jade_invocations=1,
       measured_payload_used=false, measured_samples_used=false)
end

const RANKING_REQUIRED_TRUE_FIELDS = (
    "root_was_fresh", "exact_checkout_passed", "branch_passed",
    "head_passed", "source_hashes_passed", "environment_hashes_passed",
    "julia_version_passed", "startup_file_passed", "thread_policy_passed",
    "sonique_passed", "sonique_unchanged", "configuration_passed",
    "capture_passed", "graph_passed", "seeds_passed",
    "case_hashes_passed", "fixed_coordinate_identity_passed",
    "word_file_hashes_passed", "word_hashes_passed",
    "word_lengths_passed", "word_fixed_coordinates_passed",
    "word_parity_passed", "words_differ_passed",
    "independent_profiles_passed", "truth_finite_passed",
    "wrong_finite_passed", "truth_channel_kkt_passed",
    "wrong_channel_kkt_passed", "truth_reevaluation_passed",
    "wrong_reevaluation_passed", "truth_zero_terms_passed",
    "wrong_zero_terms_passed", "truth_channel_nonincrease_passed",
    "wrong_channel_nonincrease_passed", "numerical_gate_passed",
    "strict_ordering_passed", "source_unchanged",
    "environment_unchanged", "provenance_gate_passed",
    "ranking_gate_passed", "gate_passed", "anchor_authorized",
    "stopped_before_anchor", "runtime_is_diagnostic_only",
)

function ranking_archive_hashes(pre; config_sha256=EXPECTED_CONFIG_SHA256)
    expected = Dict{String,String}()
    for entry in pre.source.files
        relative = joinpath("source", "JadeJcade", entry.relative_path)
        expected[relative] = entry.sha256
    end
    expected[joinpath("environment", "Project.toml")] =
        pre.environment.project_sha256
    expected[joinpath("environment", "Manifest.toml")] =
        pre.environment.manifest_sha256
    expected[joinpath("inputs", "config.toml")] = config_sha256
    expected
end

function require_true_fields(record, fields, context)
    for field in fields
        get(record, field, false) === true || error(
            "$context does not certify $field")
    end
    true
end

function recorded_objective_loss(terms, context)
    names = ("physical", "expected_variance", "anchor", "smoothness",
        "binary", "consensus")
    values = map(names) do name
        value = get(terms, name, NaN)
        value isa Real && isfinite(value) || error(
            "$context has a nonfinite or missing $name term")
        Float64(value)
    end
    values[1] + values[2] + values[3] + values[4] + values[5] + values[6]
end

function verify_profile_record(profile, label, word_hash, channel_name,
                               channel_hash, channel_path)
    get(profile, "label", "") == label || error(
        "$label objective profile has the wrong label")
    get(profile, "word_sha256", "") == word_hash || error(
        "$label objective profile has the wrong word identity")
    get(profile, "word_bits", 0) == EXPECTED_CODED_BITS || error(
        "$label objective profile has the wrong word length")
    get(profile, "channel_file", "") == channel_name || error(
        "$label objective profile names the wrong channel artifact")
    get(profile, "channel_sha256", "") == channel_hash || error(
        "$label objective profile has the wrong channel digest")
    get(profile, "channel_dimensions", Any[]) ==
        collect(EXPECTED_CHANNEL_DIMENSIONS) || error(
        "$label objective profile has the wrong channel dimensions")
    filesize(channel_path) == EXPECTED_CHANNEL_BYTES || error(
        "$label profiled-channel artifact has the wrong byte length")
    channel_bytes = read(channel_path)
    length(channel_bytes) == EXPECTED_CHANNEL_BYTES || error(
        "$label profiled-channel read was incomplete")
    channel = reinterpret(ComplexF64, channel_bytes)
    all(isfinite, channel) || error(
        "$label profiled-channel artifact contains a nonfinite value")

    require_true_fields(profile, ("finite", "stationarity_passed",
        "reevaluation_passed", "zero_hard_word_terms_passed",
        "channel_block_nonincrease_passed", "channel_conditional_exact"),
        "$label objective profile")
    get(profile, "channel_solver", "") ==
        "sparse_cholesky_normal_equations" || error(
        "$label objective profile used the wrong channel solver")
    get(profile, "channel_kkt_tolerance", NaN) ==
        CHANNEL_KKT_TOLERANCE || error(
        "$label objective profile has the wrong KKT tolerance")
    get(profile, "channel_variables", 0) == EXPECTED_ACTIVE_RESPONSES || error(
        "$label objective profile solved the wrong number of channel variables")
    symbol_kkt = get(profile, "channel_symbol_kkt", Any[])
    length(symbol_kkt) == EXPECTED_CHANNEL_DIMENSIONS[3] || error(
        "$label objective profile has the wrong symbol-KKT count")
    total_variables = 0
    relative_residuals = Float64[]
    absolute_residuals = Float64[]
    for (symbol, record) in enumerate(symbol_kkt)
        get(record, "symbol", 0) == symbol || error(
            "$label channel KKT record has the wrong symbol index")
        variables = get(record, "variables", 0)
        variables isa Integer && variables > 0 || error(
            "$label channel KKT record has an invalid variable count")
        total_variables += variables
        absolute = get(record, "absolute_residual", NaN)
        relative = get(record, "relative_residual", NaN)
        rhs_norm = get(record, "rhs_norm", NaN)
        all(value -> value isa Real && isfinite(value) && value >= 0,
            (absolute, relative, rhs_norm)) || error(
            "$label channel KKT record contains an invalid residual")
        relative <= CHANNEL_KKT_TOLERANCE || error(
            "$label channel KKT record exceeds the registered tolerance")
        push!(absolute_residuals, Float64(absolute))
        push!(relative_residuals, Float64(relative))
    end
    total_variables == EXPECTED_ACTIVE_RESPONSES || error(
        "$label channel KKT records have the wrong variable total")
    get(profile, "channel_absolute_kkt", NaN) ==
        maximum(absolute_residuals) || error(
        "$label maximum absolute KKT residual is inconsistent")
    get(profile, "channel_relative_kkt", NaN) ==
        maximum(relative_residuals) || error(
        "$label maximum relative KKT residual is inconsistent")

    feasibility = get(profile, "feasibility", Dict{String,Any}())
    get(feasibility, "length_ok", false) === true &&
        get(feasibility, "fixed_bits_valid", false) === true &&
        get(feasibility, "syndrome", -1) == 0 || error(
        "$label objective profile is not a valid frozen codeword")
    finite_tree(profile) || error(
        "$label objective profile contains a nonfinite value")

    before_loss = get(profile, "loss_before", NaN)
    loss = get(profile, "loss", NaN)
    reevaluated_loss = get(profile, "reevaluated_loss", NaN)
    before_terms = get(profile, "terms_before", Dict{String,Any}())
    terms = get(profile, "terms", Dict{String,Any}())
    reevaluated_terms = get(profile, "reevaluated_terms", Dict{String,Any}())
    before_loss == recorded_objective_loss(before_terms,
        "$label pre-solve objective") || error(
        "$label pre-solve objective terms do not sum to its loss")
    loss == recorded_objective_loss(terms, "$label profiled objective") ||
        error("$label objective terms do not sum to its loss")
    reevaluated_loss == recorded_objective_loss(reevaluated_terms,
        "$label reevaluated objective") || error(
        "$label reevaluated objective terms do not sum to its loss")
    reproduction_error = abs(reevaluated_loss - loss)
    get(profile, "reevaluation_error", NaN) == reproduction_error || error(
        "$label objective reevaluation error is inconsistent")
    reproduction_error <= 8eps(Float64) * max(1.0, abs(loss)) || error(
        "$label objective reevaluation exceeds its frozen tolerance")
    zero_terms = maximum(abs, (get(terms, "expected_variance", NaN),
        get(terms, "binary", NaN), get(terms, "consensus", NaN)))
    zero_tolerance = STRICT_RANKING_RELATIVE_MARGIN * max(1.0, abs(loss))
    get(profile, "zero_hard_word_terms_maximum", NaN) == zero_terms || error(
        "$label zero-term maximum is inconsistent")
    get(profile, "zero_hard_word_terms_tolerance", NaN) ==
        zero_tolerance || error(
        "$label zero-term tolerance is inconsistent")
    zero_terms <= zero_tolerance || error(
        "$label hard-word terms exceed the frozen zero tolerance")
    loss <= before_loss + NONINCREASE_RELATIVE_TOLERANCE *
        max(1.0, abs(before_loss)) || error(
        "$label channel block violates the frozen nonincrease gate")
    Float64(loss)
end

function verify_ranking_completion(path::AbstractString, result_root, pre;
                                   config_sha256=EXPECTED_CONFIG_SHA256,
                                   expected_result_root=EXPECTED_RESULT_ROOT)
    expected = joinpath(abspath(result_root), "ranking", "completion.toml")
    assert_equal(abspath(path), expected, "ranking completion path")
    root = abspath(result_root)
    assert_equal(root, abspath(expected_result_root), "ranking result root")
    stage = dirname(expected)
    isdir(root) && !islink(root) && realpath(root) == root || error(
        "ranking result root is missing or resolved through a symlink")
    isdir(stage) && !islink(stage) && realpath(stage) == stage || error(
        "ranking stage is missing or resolved through a symlink")
    isfile(path) && !islink(path) || error("ranking completion is not a regular file")
    completion = TOML.parsefile(path)
    get(completion, "attempt_id", "") == ATTEMPT_ID ||
        error("ranking completion belongs to another attempt")
    get(completion, "stage", "") == "ranking" ||
        error("ranking completion has the wrong stage")
    get(completion, "status", "") == "complete" ||
        error("ranking completion is not complete")
    require_true_fields(completion, RANKING_REQUIRED_TRUE_FIELDS,
        "ranking completion")
    get(completion, "result_root", "") == root || error(
        "ranking completion records the wrong result root")
    get(completion, "stage_path", "") == stage || error(
        "ranking completion records the wrong stage path")
    get(completion, "source", Dict{String,Any}()) == to_toml(pre.source) ||
        error("ranking completion source identity differs from preflight")
    get(completion, "environment", Dict{String,Any}()) ==
        to_toml(pre.environment) || error(
        "ranking completion environment identity differs from preflight")
    get(completion, "registered_hashes", Dict{String,Any}()) ==
        to_toml(pre.frozen) || error(
        "ranking completion registered hashes differ from preflight")
    get(completion, "sonique", Dict{String,Any}()) == Dict(
        "root" => pre.sonique_root, "head" => EXPECTED_SONIQUE_HEAD) || error(
        "ranking completion has the wrong Sonique identity")
    get(completion, "configuration", Dict{String,Any}()) == Dict(
        "path" => EXPECTED_CONFIG_PATH, "sha256" => config_sha256) || error(
        "ranking completion has the wrong configuration identity")
    get(completion, "capture", Dict{String,Any}()) == Dict(
        "path" => EXPECTED_CAPTURE_PATH, "bytes" => EXPECTED_CAPTURE_BYTES,
        "sha256" => EXPECTED_CAPTURE_SHA256) || error(
        "ranking completion has the wrong capture identity")
    get(completion, "case_hashes", Dict{String,Any}()) == to_toml((;
        payload=EXPECTED_PAYLOAD_SHA256,
        transmitted=EXPECTED_TRANSMITTED_SHA256,
        replayed=EXPECTED_REPLAYED_SHA256, noise=EXPECTED_NOISE_SHA256,
        received=EXPECTED_RECEIVED_SHA256,
        corrected=EXPECTED_CORRECTED_SHA256)) || error(
        "ranking completion has the wrong measured-case hashes")
    get(completion, "graph", Dict{String,Any}()) == Dict(
        "sha256" => EXPECTED_GRAPH_SHA256, "seed" => EXPECTED_GRAPH_SEED) ||
        error("ranking completion has the wrong graph identity")
    get(completion, "seeds", Dict{String,Any}()) == Dict(
        "payload" => PAYLOAD_SEED, "noise" => NOISE_SEED) || error(
        "ranking completion has the wrong deterministic seeds")
    get(completion, "fixed_coordinates", Dict{String,Any}()) == Dict(
        "count" => EXPECTED_FIXED_COORDINATES,
        "mask_length" => EXPECTED_CODED_BITS,
        "value_length" => EXPECTED_CODED_BITS) || error(
        "ranking completion has the wrong fixed-coordinate identity")
    get(completion, "fixed_coordinate_count", -1) ==
        EXPECTED_FIXED_COORDINATES || error(
        "ranking completion has the wrong fixed-coordinate count")
    get(completion, "channel_state", Dict{String,Any}()) == Dict(
        "dimensions" => collect(EXPECTED_CHANNEL_DIMENSIONS),
        "binary_bytes" => EXPECTED_CHANNEL_BYTES,
        "active_responses" => EXPECTED_ACTIVE_RESPONSES) || error(
        "ranking completion has the wrong channel-state identity")
    external_inputs = get(completion, "external_ranking_inputs",
        Dict{String,Any}())
    external_inputs == to_toml(EXTERNAL_RANKING_INPUTS) || error(
        "ranking completion has the wrong external word-input identities")
    hashes = get(completion, "output_hashes", Dict{String,Any}())
    hashes isa AbstractDict || error("ranking output hashes are malformed")
    for (relative, expected_hash) in hashes
        relative isa AbstractString || error(
            "ranking output hash has a non-string path")
        !isabspath(relative) && normpath(relative) == relative &&
            relative != "." && relative != "completion.toml" || error(
            "ranking output hash has an unsafe path: $relative")
        candidate = normpath(joinpath(stage, relative))
        inside(candidate, stage) && candidate != stage || error(
            "ranking output hash escapes its stage: $relative")
        expected_hash isa AbstractString &&
            occursin(r"^[0-9a-f]{64}$", expected_hash) || error(
            "ranking output hash is malformed: $relative")
    end
    archived_hashes = ranking_archive_hashes(pre; config_sha256)
    dynamic_files = Set(["manifest.toml", "objective_ranking.toml",
        "profiled_truth_C.bin", "profiled_wrong_C.bin"])
    required_outputs = union(Set(keys(archived_hashes)), dynamic_files)
    Set(keys(hashes)) == required_outputs || error(
        "ranking completion does not name the exact registered artifact set")
    for (relative, expected_hash) in archived_hashes
        get(hashes, relative, "") == expected_hash || error(
            "ranking completion has the wrong archived hash for $relative")
    end
    expected_files = union(Set(["completion.toml"]), required_outputs)
    actual_files = stage_file_set(stage)
    actual_files == expected_files || error(
        "ranking stage has missing or foreign files; missing=$(sort!(collect(setdiff(expected_files, actual_files)))), foreign=$(sort!(collect(setdiff(actual_files, expected_files))))")
    for (relative, expected_hash) in hashes
        candidate = joinpath(stage, relative)
        isfile(candidate) && !islink(candidate) || error(
            "ranking artifact is missing or linked: $relative")
        assert_equal(sha_file(candidate), expected_hash,
            "ranking artifact $relative")
    end

    get(completion, "manifest_sha256", "") == hashes["manifest.toml"] ||
        error("ranking completion manifest digest is inconsistent")
    get(completion, "objective_ranking_sha256", "") ==
        hashes["objective_ranking.toml"] || error(
        "ranking completion objective-ranking digest is inconsistent")

    manifest = TOML.parsefile(joinpath(stage, "manifest.toml"))
    get(manifest, "attempt_id", "") == ATTEMPT_ID || error(
        "ranking manifest belongs to another attempt")
    get(manifest, "stage", "") == "ranking" || error(
        "ranking manifest has the wrong stage")
    get(manifest, "source", Dict{String,Any}()) == to_toml(pre.source) ||
        error("ranking manifest source identity differs from preflight")
    get(manifest, "environment", Dict{String,Any}()) ==
        to_toml(pre.environment) || error(
        "ranking manifest environment identity differs from preflight")
    get(manifest, "registered_hashes", Dict{String,Any}()) ==
        to_toml(pre.frozen) || error(
        "ranking manifest registered hashes differ from preflight")
    get(manifest, "configuration", Dict{String,Any}()) == Dict(
        "path" => EXPECTED_CONFIG_PATH, "sha256" => config_sha256) || error(
        "ranking manifest has the wrong configuration identity")
    get(manifest, "fixed_coordinates", Dict{String,Any}()) == Dict(
        "count" => EXPECTED_FIXED_COORDINATES,
        "expected" => EXPECTED_FIXED_COORDINATES,
        "mask_length" => EXPECTED_CODED_BITS,
        "value_length" => EXPECTED_CODED_BITS) || error(
        "ranking manifest has the wrong fixed-coordinate identity")
    get(manifest, "channel_state", Dict{String,Any}()) == Dict(
        "dimensions" => collect(EXPECTED_CHANNEL_DIMENSIONS),
        "expected_dimensions" => collect(EXPECTED_CHANNEL_DIMENSIONS),
        "binary_bytes" => EXPECTED_CHANNEL_BYTES,
        "active_responses" => EXPECTED_ACTIVE_RESPONSES) || error(
        "ranking manifest has the wrong channel-state identity")
    get(manifest, "archived_files", Dict{String,Any}()) == archived_hashes ||
        error("ranking manifest archived-file identities changed")

    objective = TOML.parsefile(joinpath(stage, "objective_ranking.toml"))
    get(objective, "attempt_id", "") == ATTEMPT_ID || error(
        "objective-ranking artifact belongs to another attempt")
    require_true_fields(objective, (
        "independent_channel_profiles", "truth_and_wrong_differ",
        "strict_ordering_passed", "numerical_gate_passed",
        "ranking_gate_passed"), "objective-ranking artifact")
    get(objective, "shared_profiled_channel", true) === false || error(
        "objective-ranking artifact reused one fitted channel")
    truth = get(objective, "truth", Dict{String,Any}())
    wrong = get(objective, "wrong", Dict{String,Any}())
    truth_channel_path = joinpath(stage, "profiled_truth_C.bin")
    wrong_channel_path = joinpath(stage, "profiled_wrong_C.bin")
    truth_loss = verify_profile_record(truth, "truth", TRUTH_WORD_SHA256,
        "profiled_truth_C.bin", hashes["profiled_truth_C.bin"],
        truth_channel_path)
    wrong_loss = verify_profile_record(wrong, "wrong", WRONG_WORD_SHA256,
        "profiled_wrong_C.bin", hashes["profiled_wrong_C.bin"],
        wrong_channel_path)
    margin = get(objective, "strict_margin", NaN)
    decision = ranking_decision(truth_loss, wrong_loss; numerical_passed=true)
    margin == decision.margin || error(
        "objective-ranking artifact has the wrong strict margin")
    get(objective, "wrong_minus_truth_loss", NaN) == decision.difference ||
        error("objective-ranking artifact has the wrong loss difference")
    decision.ranking_gate_passed || error(
        "objective-ranking losses do not satisfy the frozen strict order")
    get(completion, "strict_margin", NaN) == decision.margin || error(
        "ranking completion has the wrong strict margin")
    get(completion, "wrong_minus_truth_loss", NaN) == decision.difference ||
        error("ranking completion has the wrong loss difference")
    artifact_hashes = Dict{String,String}(String(relative) => String(digest)
        for (relative, digest) in hashes)
    artifact_hashes["completion.toml"] = sha_file(path)
    (; completion, manifest, objective, sha256=artifact_hashes["completion.toml"],
       artifact_hashes, stage, external_inputs)
end

function ranking_artifacts_unchanged(ranking)
    try
        stage = ranking.stage
        isdir(stage) && !islink(stage) && realpath(stage) == stage ||
            return false
        stage_file_set(stage) == Set(keys(ranking.artifact_hashes)) ||
            return false
        for (relative, expected_hash) in ranking.artifact_hashes
            path = joinpath(stage, relative)
            isfile(path) && !islink(path) || return false
            sha_file(path) == expected_hash || return false
        end
        true
    catch
        false
    end
end

function anchor_root_entries_unchanged(result_root)
    root = abspath(result_root)
    try
        isdir(root) && !islink(root) && realpath(root) == root &&
            sort(readdir(root)) == ["anchor", "ranking"]
    catch
        false
    end
end

function run_anchor(config_path::AbstractString, data_dir::AbstractString,
                    result_root::AbstractString,
                    ranking_completion::AbstractString; command=ARGS)
    assert_registered_invocation(:anchor, config_path, data_dir, result_root,
        command; ranking_completion)
    pre = preflight(config_path, data_dir)
    # Authenticate the ranking against the current frozen source/environment
    # before the anchor directory is created.
    ranking = verify_ranking_completion(ranking_completion, result_root, pre)
    stage = ensure_output_location(result_root, :anchor)
    completion_path = joinpath(stage, "completion.toml")
    try
        archived = archive_execution_inputs(stage, pre.source, pre.environment,
            config_path)
        case = reconstruct_frozen_case(config_path, data_dir)
        warmup = Base.invokelatest(warmup_receivers, case)
        manifest = merge(common_manifest(:anchor, command, pre, case, archived),
            (; ranking_completion=abspath(ranking_completion),
               ranking_completion_sha256=ranking.sha256,
               candidate_truth_isolation=(;
                   archived_truth_opened=false,
                   archived_wrong_word_opened=false,
                   candidate_arguments="problem, modem, code, payload length",
                   truth_available_to_candidate=false,
                   truth_available_to_cfo=false,
                   truth_available_to_initialization=false,
                   truth_available_to_acceptance=false,
                   truth_available_to_returned_word_selection=false),
               warmup))
        manifest_path = write_toml(joinpath(stage, "manifest.toml"), manifest)

        inputs_path = write_toml(joinpath(stage, "inputs.toml"), (;
            case_hashes=case.hashes, graph_sha256=case.graph.parity_sha256,
            payload_seed=PAYLOAD_SEED, noise_seed=NOISE_SEED,
            selected_cfo=case.problem.cfo,
            selected_pilot_score=case.problem.pilot_score,
            cfo_candidates=[(; cfo=item.cfo, pilot_score=item.pilot_score)
                for item in case.acquisition],
            cfo_rule="minimum (pilot_score, abs(cfo), cfo)",
            corrected_sample_sha256=case.hashes.corrected,
            shared_corrected_samples=true,
            fixed_coordinate_count=count(case.problem.fixed),
            fixed_mask_length=length(case.problem.fixed),
            fixed_value_length=length(case.problem.fixed_bits)))

        timed_candidate = @timed strict_candidate(
            case.problem, case.candidate, case.code, EXPECTED_PAYLOAD_BITS)
        candidate = timed_candidate.value
        candidate_trace = merge(candidate.trace,
            (; elapsed_seconds=timed_candidate.time,
               allocated_bytes=timed_candidate.bytes,
               selected_cfo=case.problem.cfo,
               selected_pilot_score=case.problem.pilot_score,
               initialization_rule=candidate.initialized.rule,
               preparation_materialized_parity_state=
                   candidate.initialized.parity_state_materialized,
               initialization_llr_sha256=bytes2hex(SHA.sha256(
                   reinterpret(UInt8, candidate.initialized.llr))),
               returned_word_sha256=word_sha256(candidate.word)))
        candidate_trace_path = write_toml(
            joinpath(stage, "candidate_trace.toml"), candidate_trace)
        candidate_word_file = write_word(
            joinpath(stage, "candidate_word.bin"), candidate.word)
        candidate_C_file = write_complex_array(
            joinpath(stage, "candidate_C.bin"), candidate.state.C)

        complete_updates = [update for update in candidate.trace.updates
            if update.completed]
        all_bit_kkt = all(update.bit_kkt_converged for update in complete_updates)
        all_channel_kkt = all(update.stationarity_passed
            for update in complete_updates)
        all_bit_nonincrease = all(update.bit_monotonicity_passed
            for update in complete_updates)
        all_channel_nonincrease = all(update.channel_monotonicity_passed
            for update in complete_updates)
        fixed_coordinates_exact =
            all(candidate.state.b[case.problem.fixed] .== Float64.(
                case.problem.fixed_bits[case.problem.fixed])) &&
            all(candidate.state.x[case.problem.fixed] .== 1.0 .- 2.0 .* Float64.(
                case.problem.fixed_bits[case.problem.fixed]))
        numerical_finite = finite_tree((candidate.state.C, candidate.state.b,
            candidate.state.x, candidate.state.parity.q,
            candidate.state.parity.z, candidate.state.parity.dual,
            candidate.state.parity.projection_input,
            candidate.state.parity.projection_output,
            candidate.state.parity.variable_accumulator, candidate.trace))
        exact_local_projections =
            candidate.trace.exact_local_parity_projections
        parity_state_structure =
            !candidate.initialized.parity_state_materialized &&
            candidate.trace.parity_state_initializations == 1 &&
            candidate.trace.persistent_parity_state &&
            candidate.state.parity.total_updates == candidate.state.steps
        update_accounting = length(complete_updates) == candidate.state.steps &&
            candidate.trace.iterations_run == candidate.state.steps &&
            candidate.trace.update_attempts == length(candidate.trace.updates)
        zero_call_trace = candidate.trace.decoder_calls == 0 &&
            candidate.trace.bp_calls == 0 && candidate.trace.minsum_calls == 0
        numerical_gate_passed = candidate.numerical_status === :passed &&
            all_bit_kkt && all_channel_kkt && all_bit_nonincrease &&
            all_channel_nonincrease && numerical_finite &&
            exact_local_projections && fixed_coordinates_exact &&
            parity_state_structure && update_accounting && zero_call_trace &&
            case.construction_forbidden_call_audit.zero &&
            candidate.trace.forbidden_call_audit.zero

        if !numerical_gate_passed
            final_source = source_state()
            final_environment = environment_state()
            source_unchanged = final_source == pre.source
            environment_unchanged = final_environment == pre.environment
            sonique_unchanged = require_sonique() == pre.sonique_root
            config_unchanged = sha_file(config_path) == EXPECTED_CONFIG_SHA256
            capture_unchanged = sha_file(EXPECTED_CAPTURE_PATH) ==
                EXPECTED_CAPTURE_SHA256
            ranking_unchanged = ranking_artifacts_unchanged(ranking)
            root_entries_unchanged = anchor_root_entries_unchanged(result_root)
            provenance_gate_passed = source_unchanged &&
                environment_unchanged && sonique_unchanged &&
                config_unchanged && capture_unchanged && ranking_unchanged &&
                root_entries_unchanged
            assert_exact_stage_files(stage, vcat(collect(keys(archived)), [
                "manifest.toml", "inputs.toml", "candidate_trace.toml",
                "candidate_word.bin", "candidate_C.bin"]))
            stopped = failure_completion(:anchor, pre, command, result_root,
                stage, ErrorException(
                    "candidate numerical gate failed: " *
                    String(candidate.numerical_reason)); ranking_completion)
            stopped = merge(stopped, (; status="complete",
                terminal_reason="candidate_numerical_gate_failed",
                graph_passed=case.graph.parity_sha256 == EXPECTED_GRAPH_SHA256,
                seeds_passed=true, case_hashes_passed=true,
                fixed_coordinate_identity_passed=
                    count(case.problem.fixed) == EXPECTED_FIXED_COORDINATES &&
                    length(case.problem.fixed) == EXPECTED_CODED_BITS &&
                    length(case.problem.fixed_bits) == EXPECTED_CODED_BITS,
                fixed_coordinate_count=count(case.problem.fixed),
                fixed_coordinate_mask_length=length(case.problem.fixed),
                fixed_coordinate_value_length=length(case.problem.fixed_bits),
                root_entries_unchanged,
                source_unchanged, environment_unchanged, sonique_unchanged,
                configuration_passed=config_unchanged,
                capture_passed=capture_unchanged,
                provenance_gate_passed, ranking_unchanged,
                external_ranking_input_identities_passed=
                    ranking.external_inputs == to_toml(EXTERNAL_RANKING_INPUTS),
                external_ranking_word_files_unopened=true,
                candidate_truth_isolation_passed=true,
                numerical_finite_passed=numerical_finite,
                every_bit_kkt_passed=all_bit_kkt,
                every_channel_kkt_passed=all_channel_kkt,
                every_bit_nonincrease_passed=all_bit_nonincrease,
                every_channel_nonincrease_passed=all_channel_nonincrease,
                exact_local_projections_passed=exact_local_projections,
                fixed_coordinates_preserved=fixed_coordinates_exact,
                parity_state_initializations_passed=
                    !candidate.initialized.parity_state_materialized &&
                    candidate.trace.parity_state_initializations == 1,
                persistent_parity_state_passed=
                    candidate.trace.persistent_parity_state,
                parity_update_accounting_passed=
                    candidate.state.parity.total_updates == candidate.state.steps,
                complete_update_accounting_passed=update_accounting,
                zero_call_trace_passed=zero_call_trace,
                forbidden_call_audit_passed=
                    case.construction_forbidden_call_audit.zero &&
                    candidate.trace.forbidden_call_audit.zero,
                update_budget_passed=candidate.state.steps <= MAX_UPDATES,
                numerical_gate_passed=false, gate_passed=false,
                candidate_updates=candidate.state.steps,
                candidate_elapsed_seconds=timed_candidate.time,
                candidate_allocated_bytes=timed_candidate.bytes,
                consensus_primal_rms=candidate.trace.final_primal_rms,
                consensus_dual_rms=candidate.trace.final_dual_rms,
                maximum_abs_b_minus_z=
                    candidate.trace.final_maximum_abs_b_minus_z,
                integrality_rms=candidate.trace.final_integrality_rms,
                integrality_max=candidate.trace.final_integrality_max,
                stopped_immediately_after_numerical_failure=true,
                jade_not_run_due_to_numerical_stop=true,
                manifest_sha256=sha_file(manifest_path),
                inputs_sha256=sha_file(inputs_path),
                candidate_trace_sha256=sha_file(candidate_trace_path),
                candidate_word_sha256=candidate_word_file.sha256,
                candidate_C_sha256=candidate_C_file.sha256,
                output_hashes=output_hashes(stage)))
            write_toml(completion_path, stopped)
            println("ANCHOR-NUMERICAL-GATE-FAILED; PRESERVE AND STOP")
            return stage
        end

        # Production JADE now receives an independent copy of the exact same
        # corrected vector.  It is a reporting control and cannot affect the
        # already completed candidate result.
        jade = Base.invokelatest(degree_decode, "jade_bp", case.jade,
            case.payload, case.corrected, case.settings)
        jade_trace = (; corrected_sample_sha256=case.hashes.corrected,
            elapsed_seconds=jade.seconds, allocated_bytes=jade.allocated_bytes,
            payload_errors=jade.errors, crc_valid=jade.crc_valid,
            syndrome=jade.syndrome, known_bits_valid=jade.known_bits_valid,
            codeword_valid=jade.codeword_valid,
            strict_accepted=jade.strict_accepted, cfo=jade.cfo,
            trace=jade.trace)
        jade_trace_path = write_toml(
            joinpath(stage, "jade_trace.toml"), jade_trace)

        # Truth is first formed here, strictly after the candidate has returned.
        truth = full_codeword(case.candidate, case.code, case.payload)
        decoded = payload_and_framed(case.candidate, case.code,
            candidate.word, EXPECTED_PAYLOAD_BITS)
        payload_errors = count(decoded.payload .!= case.payload)
        framed_errors = count(decoded.framed .!= truth.framed)
        crc_bit_errors = count(decoded.framed[EXPECTED_PAYLOAD_BITS+1:end] .!=
            truth.framed[EXPECTED_PAYLOAD_BITS+1:end])
        coded_errors = count(candidate.word .!= truth.word)
        crc_valid = acceptance_predicate(case.candidate, case.code,
            candidate.word, EXPECTED_PAYLOAD_BITS)
        crc_valid_wrong_word = crc_valid && candidate.word != truth.word
        correctness_gate_passed = payload_errors == 0 && framed_errors == 0 &&
            crc_bit_errors == 0 && coded_errors == 0
        parity_gate_passed = candidate.syndrome == 0 &&
            candidate.known_bits_valid && crc_valid && !crc_valid_wrong_word
        acceptance_after_complete_update =
            candidate.first_accepted_update !== nothing &&
            any(update.completed_update == candidate.first_accepted_update
                for update in complete_updates)
        returned_first_accepted_word = candidate.accepted &&
            candidate.first_accepted_update == candidate.state.steps &&
            candidate.termination_reason === :crc_accepted
        acceptance_gate_passed = candidate.accepted &&
            candidate.first_accepted_update !== nothing &&
            acceptance_after_complete_update && returned_first_accepted_word &&
            candidate.state.steps <= MAX_UPDATES

        final_source = source_state()
        final_environment = environment_state()
        source_unchanged = final_source == pre.source
        environment_unchanged = final_environment == pre.environment
        sonique_unchanged = require_sonique() == pre.sonique_root
        config_unchanged = sha_file(config_path) == EXPECTED_CONFIG_SHA256
        capture_unchanged = sha_file(EXPECTED_CAPTURE_PATH) ==
            EXPECTED_CAPTURE_SHA256
        ranking_unchanged = ranking_artifacts_unchanged(ranking)
        root_entries_unchanged = anchor_root_entries_unchanged(result_root)
        provenance_gate_passed = source_unchanged && environment_unchanged &&
            sonique_unchanged && config_unchanged && capture_unchanged &&
            ranking_unchanged && root_entries_unchanged
        gate_passed = provenance_gate_passed && numerical_gate_passed &&
            correctness_gate_passed && parity_gate_passed &&
            acceptance_gate_passed
        assert_exact_stage_files(stage, vcat(collect(keys(archived)), [
            "manifest.toml", "inputs.toml", "candidate_trace.toml",
            "candidate_word.bin", "candidate_C.bin", "jade_trace.toml"]))
        completion = (; attempt_id=ATTEMPT_ID, stage="anchor",
            status="complete", started_utc=pre.started_utc,
            finished_utc=string(now(UTC)), command=execution_record(command),
            result_root=abspath(result_root), stage_path=stage,
            source=pre.source, environment=pre.environment,
            registered_hashes=pre.frozen,
            sonique=(; root=pre.sonique_root, head=EXPECTED_SONIQUE_HEAD),
            configuration=(; path=EXPECTED_CONFIG_PATH,
                sha256=EXPECTED_CONFIG_SHA256),
            capture=(; path=EXPECTED_CAPTURE_PATH,
                bytes=EXPECTED_CAPTURE_BYTES,
                sha256=EXPECTED_CAPTURE_SHA256),
            case_hashes=case.hashes,
            graph=(; sha256=case.graph.parity_sha256, seed=case.code.seed),
            seeds=(; payload=PAYLOAD_SEED, noise=NOISE_SEED),
            fixed_coordinates=(; count=count(case.problem.fixed),
                mask_length=length(case.problem.fixed),
                value_length=length(case.problem.fixed_bits)),
            channel_state=(; dimensions=collect(size(case.problem.C0)),
                binary_bytes=EXPECTED_CHANNEL_BYTES,
                active_responses=case.active_responses),
            ranking_completion=abspath(ranking_completion),
            ranking_completion_sha256=ranking.sha256,
            root_had_only_ranking_stage=true, root_entries_unchanged,
            exact_checkout_passed=true,
            branch_passed=pre.source.branch == EXPECTED_BRANCH,
            head_passed=pre.source.head == EXPECTED_HEAD,
            source_hashes_passed=true, environment_hashes_passed=true,
            julia_version_passed=VERSION == EXPECTED_JULIA,
            startup_file_passed=Int(Base.JLOptions().startupfile) == 2,
            thread_policy_passed=Threads.nthreads() == 1 &&
                BLAS.get_num_threads() == 1 && FFTW.get_num_threads() == 1,
            sonique_passed=sonique_unchanged,
            sonique_unchanged, configuration_passed=config_unchanged,
            capture_passed=capture_unchanged,
            graph_passed=case.graph.parity_sha256 == EXPECTED_GRAPH_SHA256,
            seeds_passed=true, case_hashes_passed=true,
            fixed_coordinate_identity_passed=
                count(case.problem.fixed) == EXPECTED_FIXED_COORDINATES &&
                length(case.problem.fixed) == EXPECTED_CODED_BITS &&
                length(case.problem.fixed_bits) == EXPECTED_CODED_BITS,
            fixed_coordinate_count=count(case.problem.fixed),
            fixed_coordinate_mask_length=length(case.problem.fixed),
            fixed_coordinate_value_length=length(case.problem.fixed_bits),
            ranking_completion_passed=true, ranking_gate_passed=true,
            ranking_unchanged,
            external_ranking_input_identities_passed=
                ranking.external_inputs == to_toml(EXTERNAL_RANKING_INPUTS),
            external_ranking_word_files_unopened=true,
            candidate_truth_isolation_passed=true,
            same_corrected_samples_passed=true,
            numerical_finite_passed=numerical_finite,
            every_bit_kkt_passed=all_bit_kkt,
            every_channel_kkt_passed=all_channel_kkt,
            every_bit_nonincrease_passed=all_bit_nonincrease,
            every_channel_nonincrease_passed=all_channel_nonincrease,
            exact_local_projections_passed=exact_local_projections,
            fixed_coordinates_preserved=fixed_coordinates_exact,
            parity_state_initializations_passed=
                !candidate.initialized.parity_state_materialized &&
                candidate.trace.parity_state_initializations == 1,
            persistent_parity_state_passed=
                candidate.trace.persistent_parity_state,
            parity_update_accounting_passed=
                candidate.state.parity.total_updates == candidate.state.steps,
            complete_update_accounting_passed=update_accounting,
            zero_call_trace_passed=zero_call_trace,
            forbidden_call_audit_passed=
                case.construction_forbidden_call_audit.zero &&
                candidate.trace.forbidden_call_audit.zero,
            construction_forbidden_call_audit=
                case.construction_forbidden_call_audit,
            update_budget_passed=candidate.state.steps <= MAX_UPDATES,
            acceptance_after_complete_update_passed=
                acceptance_after_complete_update,
            numerical_gate_passed,
            payload_bits=EXPECTED_PAYLOAD_BITS, payload_errors,
            framed_information_bits=EXPECTED_FRAMED_BITS, framed_errors,
            crc_bit_errors, coded_bits=EXPECTED_CODED_BITS, coded_errors,
            exact_payload_passed=payload_errors == 0,
            exact_framed_information_passed=framed_errors == 0,
            exact_coded_word_passed=coded_errors == 0,
            correctness_gate_passed,
            syndrome=candidate.syndrome,
            syndrome_passed=candidate.syndrome == 0,
            fixed_bits_passed=candidate.known_bits_valid,
            crc_valid, crc_valid_wrong_word,
            no_crc_valid_wrong_word_passed=!crc_valid_wrong_word,
            parity_gate_passed,
            accepted=candidate.accepted,
            first_accepted_update=string(candidate.first_accepted_update),
            returned_first_accepted_word_passed=
                returned_first_accepted_word,
            acceptance_gate_passed,
            candidate_updates=candidate.state.steps,
            candidate_elapsed_seconds=timed_candidate.time,
            candidate_allocated_bytes=timed_candidate.bytes,
            consensus_primal_rms=candidate.trace.final_primal_rms,
            consensus_dual_rms=candidate.trace.final_dual_rms,
            maximum_abs_b_minus_z=
                candidate.trace.final_maximum_abs_b_minus_z,
            integrality_rms=candidate.trace.final_integrality_rms,
            integrality_max=candidate.trace.final_integrality_max,
            jade_payload_errors=jade.errors, jade_crc_valid=jade.crc_valid,
            jade_syndrome=jade.syndrome,
            jade_known_bits_valid=jade.known_bits_valid,
            jade_codeword_valid=jade.codeword_valid,
            jade_strict_accepted=jade.strict_accepted,
            jade_elapsed_seconds=jade.seconds,
            jade_allocated_bytes=jade.allocated_bytes,
            source_unchanged, environment_unchanged,
            provenance_gate_passed, gate_passed,
            runtime_is_diagnostic_only=true,
            stopped_after_one_registered_case=true,
            manifest_sha256=sha_file(manifest_path),
            inputs_sha256=sha_file(inputs_path),
            candidate_trace_sha256=sha_file(candidate_trace_path),
            candidate_word_sha256=candidate_word_file.sha256,
            candidate_C_sha256=candidate_C_file.sha256,
            jade_trace_sha256=sha_file(jade_trace_path),
            output_hashes=output_hashes(stage))
        write_toml(completion_path, completion)
        println(gate_passed ? "ANCHOR-GATE-PASSED; STOP" :
            "ANCHOR-GATE-FAILED; PRESERVE AND STOP")
        stage
    catch exception
        failure = failure_completion(:anchor, pre, command, result_root,
            stage, exception; ranking_completion)
        ispath(completion_path) || write_toml(completion_path, failure)
        rethrow()
    end
end

const USAGE = "usage: run_joint_cbz_red_001.jl " *
    "ranking CONFIG DATA_DIR RESULT_ROOT | " *
    "anchor CONFIG DATA_DIR RESULT_ROOT RANKING_COMPLETION"

function parse_cli(args)
    args in (["--help"], ["-h"]) && return (; help=true)
    isempty(args) && error(USAGE)
    mode = Symbol(args[1])
    mode in (:ranking, :anchor) || error("unknown mode $(args[1]); $USAGE")
    expected = mode === :ranking ? 4 : 5
    length(args) == expected || error(USAGE)
    (; help=false, mode, config=args[2], data_dir=args[3],
       result_root=args[4],
       ranking_completion=mode === :anchor ? args[5] : nothing)
end

function main(args=ARGS)
    parsed = parse_cli(args)
    parsed.help && return println(USAGE)
    if parsed.mode === :ranking
        run_ranking(parsed.config, parsed.data_dir, parsed.result_root;
            command=args)
    else
        run_anchor(parsed.config, parsed.data_dir, parsed.result_root,
            parsed.ranking_completion; command=args)
    end
end

end # module R3ParityADMMRed001Runner

if abspath(PROGRAM_FILE) == @__FILE__
    R3ParityADMMRed001Runner.main(ARGS)
end
