#!/usr/bin/env julia
# R3-PARITY-ADMM-TEMPORAL-RECEIVER-001: the receiver operator for the
# TEMPORAL-001 objective, run once on the seen Red-2 case as a reachability
# anchor.  The only admissible invocation, from the worktree root
# /home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017, is
#
#   OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 \
#     SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
#     /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
#     --project=/tmp/jade-r3-parity-admm-temporal-001-env \
#     experiments/current_routemap/run_joint_cbz_temporal_receiver_001.jl red2

module TEMPORALRX001Runner

using Dates, FFTW, LinearAlgebra, Printf, Random, Serialization, SHA, Statistics, TOML
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_temporal_001.jl"))
const T = TEMPORAL001Runner
const B = T.B
const R = T.R
const JR = T.JR
const JointCBZTemporalADMM = T.JT
include(joinpath(HERE, "joint_cbz_temporal_receiver.jl"))
const JT = T.JT
const RX = JointCBZTemporalReceiver
RX.JT === JT || error("the receiver did not reuse the temporal core")
const JC = JT.JC
const CORE = T.CORE

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001"
const WORKTREE = T.WORKTREE
const BRANCH = T.BRANCH
const EXPECTED_HEAD = T.EXPECTED_HEAD
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-001"
const ENVIRONMENT = T.ENVIRONMENT
const EXPECTED_JULIA_EXECUTABLE = T.EXPECTED_JULIA_EXECUTABLE
const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.md")
const EXTERNAL_LOCK = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.sha256"
const EXTERNAL_LOCK_ENTRY_COUNT = 75
const EXTERNAL_LOCK_COMMAND = "sha256sum --strict -c $EXTERNAL_LOCK_RELATIVE"
const CARD_PROTOCOL_MARKER = "## Frozen execution identities"
const CARD_PROTOCOL_SHA256 =
    "355d3335bbfe44818a45db3bb8cc0de54b86409757592020c8f73c548e73469c"
const RUNNER_CANONICAL_SHA256 =
    "3959b185181c0fabbc0c1b7ddafab6a6b53120ca0284b1bd1bf9a81f8b03245b"
const STAGES = ("red2",)
const HARNESS_FILES = ("run_joint_cbz_temporal_receiver_001.jl",
    "dryrun_joint_cbz_temporal_receiver_001.jl", "test_run_joint_cbz_temporal_receiver_001.jl")

# The authorization: TEMPORAL-001's completed stages, intact.
const TEMPORAL_RESULT_ROOT = T.RESULT_ROOT
const TEMPORAL_RED2_COMPLETION_SHA256 =
    "3a037dc12f922de894e98efddbbaf0c6d66df4f5e6c2364c14aa18e85c01469a"
const TEMPORAL_RED2_PRIOR_SHA256 =
    "16c2bec8dde86b76c1308f6870715d5e2e254cb95fb493950cd705bd65722a6d"
const TEMPORAL_RED3_COMPLETION_SHA256 =
    "da6315ecd9996f5a9d8978b613af2c74142ffa0ddfcb3309d0b9f844a3e39231"
const TEMPORAL_RED2_TRUTH_TEMPORAL_LOSS = 4042.938056371555
const TEMPORAL_RED2_MINIMUM_GAP = 0.4998892657340548

const SPEC = T.RED2
const PAYLOAD_BITS = T.PAYLOAD_BITS
const MAX_UPDATES = 200
const CHANNEL_KKT_TOLERANCE = 1e-10
const NONINCREASE_RELATIVE_TOLERANCE = 1e-10
const REPLICA_TOLERANCE = 1e-10
const PROFILE_TOLERANCE = T.PROFILE_TOLERANCE
const PROFILE_MAX_ITERATIONS = T.PROFILE_MAX_ITERATIONS
const DELTA = T.DELTA
const CONFIG = T.CONFIG
const XFER_WINNING_NEIGHBOUR = T.XFER_WINNING_NEIGHBOUR
const LEGACY_STRESS_BIT = T.LEGACY_STRESS_BIT
const WARMUP_SEED_OFFSET = 90_306
const WARMUP_NOISE_SIGMA = 0.01
const DRYRUN_SEED_OFFSET = 90_305
const SEEN_CASE_SELECTION_RULE = "the seen Red-2 case of R3-PARITY-ADMM-TEMPORAL-001, by authorization; " *
    "no selection among cases"
const NEIGHBOUR_PROFILE_FAILED = "profile raised an exception; recorded, gating nothing"

const EXPECTED_CURRENT_ROUTEMAP_FILES = (
    T.EXPECTED_CURRENT_ROUTEMAP_FILES...,
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.md",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.sha256",
    "dryrun_joint_cbz_temporal_receiver_001.jl",
    "joint_cbz_temporal_receiver.jl",
    "parity_admm_awgn.jl",
    "parity_admm_decoder.jl",
    "parity_admm_decoder_flat.jl",
    "parity_admm_direct_awgn.jl",
    "run_joint_cbz_temporal_receiver_001.jl",
    "test_joint_cbz_temporal_receiver.jl",
    "test_run_joint_cbz_temporal_receiver_001.jl",
)

const FROZEN_FILES = [
    T.FROZEN_FILES...,
    "joint_cbz_temporal_receiver.jl" => joinpath(HERE, "joint_cbz_temporal_receiver.jl"),
    "test_joint_cbz_temporal_receiver.jl" => joinpath(HERE, "test_joint_cbz_temporal_receiver.jl"),
    "run_joint_cbz_temporal_receiver_001.jl" => @__FILE__,
    "test_run_joint_cbz_temporal_receiver_001.jl" =>
        joinpath(HERE, "test_run_joint_cbz_temporal_receiver_001.jl"),
    "dryrun_joint_cbz_temporal_receiver_001.jl" =>
        joinpath(HERE, "dryrun_joint_cbz_temporal_receiver_001.jl"),
    "parity_admm_decoder.jl" => joinpath(HERE, "parity_admm_decoder.jl"),
    "parity_admm_decoder_flat.jl" => joinpath(HERE, "parity_admm_decoder_flat.jl"),
    "parity_admm_awgn.jl" => joinpath(HERE, "parity_admm_awgn.jl"),
    "parity_admm_direct_awgn.jl" => joinpath(HERE, "parity_admm_direct_awgn.jl"),
]

# Independent locks: TEMPORAL-001's numerical files at their frozen values
# (its runner's own identity included, as it is now a numerical dependency),
# the S2 references at the retained values, and the new files.
const EXPECTED_FROZEN_SHA256 = merge(
    Dict(name => digest for (name, digest) in T.EXPECTED_FROZEN_SHA256),
    Dict(
        "run_joint_cbz_temporal_001.jl" =>
            "90b2bdb45505b072ee4cc5fb4f29187a72bc9f5d548dde9e595b435f3cc3d670",
        "joint_cbz_temporal_receiver.jl" =>
            "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
        "test_joint_cbz_temporal_receiver.jl" =>
            "20cffd0b4debdf6a8243e1257d8ad548bb959670ab5021d0e2ae0f79bfb51932",
        "test_run_joint_cbz_temporal_receiver_001.jl" =>
            "a096dc4c883e0e83c4412a5d5b358b7cffa0bc9b156fbb66ba383c45f56f5c0b",
        "dryrun_joint_cbz_temporal_receiver_001.jl" =>
            "2fe77cba0ed487face8c6466c956fb69f54d6caa929aa717411625d8a1508f22",
        "parity_admm_decoder.jl" =>
            "fa6c107e0ce3fb5f0c697be73e2283b02f28f875aceaa837ec218b5c0e340609",
        "parity_admm_decoder_flat.jl" =>
            "bf8e2c764bfa6b630b73bb34f10989a2c73d323c699e02729b71647a6add530a",
        "parity_admm_awgn.jl" =>
            "7d34bad56c326fa52354976c39cf2ca09cf302da32920e704b5e0831f7cd030b",
        "parity_admm_direct_awgn.jl" =>
            "e7507bba8773ce14eb9ba36b22059b670570ef6a6e8dfcf5aadd4f22967a5081",
    ))

const sha_file = T.sha_file
const complex_array_sha256 = T.complex_array_sha256
const utc = T.utc
const git = T.git
const write_toml = T.write_toml
const write_rows = T.write_rows
const path_within = T.path_within
const resolve_destination = T.resolve_destination
const toml_round_trip = T.toml_round_trip

"""
Compare frozen identities with an earlier stage's.  Numerical identities must
be equal; this card's harness identities may differ only for its one permitted
re-execution.
"""
function identity_comparison(earlier, current, reexecution::Bool)
    keys_equal = Set(keys(earlier)) == Set(keys(current))
    numerical_equal = keys_equal && all(earlier[name] == current[name]
        for name in keys(current) if !(name in HARNESS_FILES))
    harness_changed = sort([name for name in HARNESS_FILES
        if get(earlier, name, "") != get(current, name, "")])
    (; passed=numerical_equal && (reexecution || isempty(harness_changed)),
       numerical_equal, harness_changed)
end

"""
The one permitted re-execution may change only this card's harness files: the
failed stage's manifest, when it exists, must hold the same numerical
identities and the same registered protocol numbers; without a manifest the
failed stage must hold no case-derived record.
"""
function reexecution_check(failed_stage::AbstractString, provenance)
    manifest_path = joinpath(failed_stage, "manifest.toml")
    if isfile(manifest_path)
        manifest = TOML.parsefile(manifest_path)
        comparison = identity_comparison(manifest["frozen_identities"], provenance.identities, true)
        comparison.numerical_equal || error("a numerical identity differs from the failed stage: " *
            "only the harness files may change for a re-execution")
        manifest["card_protocol_sha256"] == provenance.card_protocol_sha256 ||
            error("card protocol differs from the failed stage")
        haskey(manifest, "protocol") && manifest["protocol"] == toml_round_trip(protocol_record()) ||
            error("registered protocol numbers differ from the failed stage")
        return Dict{String,Any}("previous_manifest" => true,
            "numerical_identities_equal" => true, "harness_changed" => comparison.harness_changed)
    end
    for name in ("prior.toml", "prerequisite.toml", MEASURED_MARKER, "candidate.bin")
        ispath(joinpath(failed_stage, name)) &&
            error("the failed stage holds $name without a manifest: no re-execution")
    end
    Dict{String,Any}("previous_manifest" => false, "numerical_identities_equal" => true,
        "harness_changed" => String[])
end

function runner_canonical_sha256(path=@__FILE__)
    text = read(path, String)
    pattern = Regex("const RUNNER_CANONICAL_SHA256 =\\s*\\n\\s*" *
                    "\\\"[0-9a-f]{64}\\\"")
    matches = collect(eachmatch(pattern, text))
    length(matches) == 1 || error("runner must hold exactly one canonical lock")
    normalized = replace(text, pattern =>
        "const RUNNER_CANONICAL_SHA256 =\n" *
        "    \"0000000000000000000000000000000000000000000000000000000000000000\"")
    bytes2hex(sha256(normalized))
end

function card_protocol_sha256()
    text = read(CARD, String)
    marker = findfirst(CARD_PROTOCOL_MARKER, text)
    marker === nothing && error("card lacks frozen-identity section")
    bytes2hex(sha256(text[1:first(marker)-1]))
end

card_identities(path=CARD) = T.card_identities(path)

function assert_dryrun_output_path(path)
    output = resolve_destination(path)
    for (label, forbidden) in (
            ("registered result root", RESULT_ROOT),
            ("TEMPORAL-001 result root", TEMPORAL_RESULT_ROOT),
            ("registered worktree", WORKTREE),
            ("measured data directory", T.EXPECTED_DATA_DIR),
            ("Sonique checkout", R.EXPECTED_SONIQUE_ROOT),
            ("Julia environment", ENVIRONMENT))
        path_within(output, forbidden) &&
            error("dry-run output is inside the $label: $output")
    end
    output
end

# --------------------------------------------------------------- provenance

function source_files()
    files = String[]
    Set(readdir(HERE)) == Set(EXPECTED_CURRENT_ROUTEMAP_FILES) ||
        error("current_routemap file set changed before archive")
    for name in EXPECTED_CURRENT_ROUTEMAP_FILES
        push!(files, joinpath("experiments", "current_routemap", name))
    end
    for name in ("joint_parity_admm.jl", "joint_persistent_bethe.jl", "plan.toml",
                 "run_check_degree_curve.jl", "run_joint_persistent_bethe_gate.jl",
                 "run_paired.jl", "run_paper_graph.jl")
        push!(files, joinpath("experiments", "jade_red12", name))
    end
    for (root, _, names) in walkdir(joinpath(WORKTREE, "src")), name in names
        endswith(name, ".jl") &&
            push!(files, relpath(joinpath(root, name), WORKTREE))
    end
    append!(files, keys(T.JADEJCADE_RUNTIME_FILES))
    push!(files, "Project.toml")
    sort!(unique(files))
end

function expected_external_lock_paths()
    paths = filter(!=(EXTERNAL_LOCK_RELATIVE), source_files())
    append!(paths, [joinpath(ENVIRONMENT, name)
                    for name in ("Project.toml", "Manifest.toml")])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT, relative)
                    for relative in keys(T.SONIQUE_RUNTIME_FILES)])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT,
                            T.JADECORE_RELATIVE_ROOT, relative)
                    for relative in keys(T.JADECORE_RUNTIME_FILES)])
    push!(paths, SPEC.capture_path)
    push!(paths, joinpath(TEMPORAL_RESULT_ROOT, "red2", "completion.toml"))
    push!(paths, joinpath(TEMPORAL_RESULT_ROOT, "red2", "prior.toml"))
    push!(paths, joinpath(TEMPORAL_RESULT_ROOT, "red3", "completion.toml"))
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
        error("external SHA-256 lock must contain $EXTERNAL_LOCK_ENTRY_COUNT entries")
    length(unique(first.(entries))) == length(entries) ||
        error("external SHA-256 lock repeats a path")
    Set(first.(entries)) == Set(expected_external_lock_paths()) ||
        error("external SHA-256 lock path set differs from the registered set")
    stdout = IOBuffer()
    stderr = IOBuffer()
    command = Cmd(Cmd(["sha256sum", "--strict", "-c", EXTERNAL_LOCK_RELATIVE]); dir=WORKTREE)
    process = run(pipeline(ignorestatus(command), stdout=stdout, stderr=stderr))
    output = String(take!(stdout))
    errors = String(take!(stderr))
    success(process) || error("external SHA-256 check failed:\n$output$errors")
    isempty(errors) || error("external SHA-256 check wrote stderr:\n$errors")
    expected_output = join(("$(path): OK" for (path, _) in entries), '\n') * "\n"
    output == expected_output ||
        error("external SHA-256 check output differs from the registered entries")
    (; command=EXTERNAL_LOCK_COMMAND, lock_path=EXTERNAL_LOCK_RELATIVE,
       lock_sha256=sha_file(EXTERNAL_LOCK), entry_count=length(entries),
       entries=Dict(entries), output,
       output_sha256=bytes2hex(sha256(collect(codeunits(output)))))
end

function assert_invocation(stage::AbstractString)
    stage in STAGES || error("registered stages are $(STAGES)")
    realpath(abspath(PROGRAM_FILE)) ==
        realpath(joinpath(HERE, "run_joint_cbz_temporal_receiver_001.jl")) ||
        error("registered runner must be PROGRAM_FILE")
    collect(ARGS) == [stage] || error("registered arguments are exactly [\"$stage\"]")
    realpath(pwd()) == realpath(WORKTREE) || error("wrong working directory")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("wrong SONIQUE_ROOT")
end

"""The registered authorization values (TEMPORAL-001's completed stages)."""
const AUTHORIZATION = (;
    red2_completion_sha256=TEMPORAL_RED2_COMPLETION_SHA256,
    red2_prior_sha256=TEMPORAL_RED2_PRIOR_SHA256,
    red3_completion_sha256=TEMPORAL_RED3_COMPLETION_SHA256,
    truth_temporal_loss=TEMPORAL_RED2_TRUTH_TEMPORAL_LOSS,
    minimum_gap=TEMPORAL_RED2_MINIMUM_GAP,
    attempt_id=T.ATTEMPT_ID)

"""TEMPORAL-001's completed stages, intact, with the red2 gate passed: the authorization."""
function verify_authorization(; root::AbstractString=TEMPORAL_RESULT_ROOT, expected=AUTHORIZATION,
                              protocol=toml_round_trip(T.protocol_record()))
    red2 = joinpath(root, "red2")
    red3 = joinpath(root, "red3")
    sha_file(joinpath(red2, "completion.toml")) == expected.red2_completion_sha256 ||
        error("TEMPORAL-001 red2 completion differs from the registered hash")
    sha_file(joinpath(red2, "prior.toml")) == expected.red2_prior_sha256 ||
        error("TEMPORAL-001 red2 prior record differs from the registered hash")
    sha_file(joinpath(red3, "completion.toml")) == expected.red3_completion_sha256 ||
        error("TEMPORAL-001 red3 completion differs from the registered hash")
    completion = TOML.parsefile(joinpath(red2, "completion.toml"))
    completion["attempt_id"] == expected.attempt_id && completion["status"] == "complete" &&
        completion["gate_passed"] === true && completion["failure_class"] == "none" ||
        error("TEMPORAL-001 red2 did not pass")
    for (name, digest) in completion["output_sha256"]
        sha_file(joinpath(red2, name)) == digest || error("TEMPORAL-001 red2 output $name changed")
    end
    completion["truth_temporal_profile"]["loss"] == expected.truth_temporal_loss ||
        error("TEMPORAL-001 red2 truth loss differs from the registered value")
    completion["minimum_temporal_profiled_gap"] == expected.minimum_gap ||
        error("TEMPORAL-001 red2 minimum gap differs from the registered value")
    manifest = TOML.parsefile(joinpath(red2, "manifest.toml"))
    manifest["protocol"] == protocol ||
        error("TEMPORAL-001's registered protocol numbers differ from this runner's")
    prior = TOML.parsefile(joinpath(red2, "prior.toml"))
    (; completion, manifest, prior,
       temporal_identities=manifest["frozen_identities"])
end

function preflight_checks()
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    realpath(Base.julia_cmd().exec[1]) == realpath(EXPECTED_JULIA_EXECUTABLE) ||
        error("wrong Julia executable")
    Threads.nthreads() == 1 || error("one Julia thread required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    FFTW.get_num_threads() == 1 || error("one FFTW thread required")
    realpath(Base.active_project()) == realpath(joinpath(ENVIRONMENT, "Project.toml")) ||
        error("wrong Julia environment")
    realpath(dirname(dirname(pathof(JadeJcade)))) == realpath(WORKTREE) ||
        error("JadeJcade loaded from wrong checkout")
    B.config_matches() || error("configuration differs from RED-001's coefficients or the registered scale")
    sonique_root = R.require_sonique()
    sonique_files = Dict{String,String}()
    for (relative, expected) in T.SONIQUE_RUNTIME_FILES
        path = joinpath(sonique_root, relative)
        isfile(path) || error("missing Sonique runtime file $relative")
        observed = sha_file(path)
        observed == expected || error("Sonique runtime file changed: $relative")
        sonique_files[relative] = observed
    end
    jadecore_root = joinpath(sonique_root, T.JADECORE_RELATIVE_ROOT)
    juna_entrypoint = Base.find_package("JunaCore")
    juna_entrypoint === nothing && error("JunaCore is absent from the environment")
    realpath(jadecore_root) == realpath(dirname(dirname(juna_entrypoint))) ||
        error("loaded JadeCore differs from the frozen Sonique JadeCore")
    jadecore_files = Dict{String,String}()
    for (relative, expected) in T.JADECORE_RUNTIME_FILES
        path = joinpath(jadecore_root, relative)
        isfile(path) || error("missing JadeCore runtime file $relative")
        observed = sha_file(path)
        observed == expected || error("JadeCore runtime file changed: $relative")
        jadecore_files[relative] = observed
    end
    jadejcade_runtime_files = Dict{String,String}()
    for (relative, expected) in T.JADEJCADE_RUNTIME_FILES
        path = joinpath(WORKTREE, relative)
        isfile(path) || error("missing JadeJcade runtime file $relative")
        observed = sha_file(path)
        observed == expected || error("JadeJcade runtime file changed: $relative")
        jadejcade_runtime_files[relative] = observed
    end
    git("rev-parse", "HEAD") == EXPECTED_HEAD || error("HEAD changed")
    git("branch", "--show-current") == BRANCH || error("branch changed")
    isempty(git("diff", "--name-only", "HEAD")) || error("tracked files changed")
    Set(readdir(HERE)) == Set(EXPECTED_CURRENT_ROUTEMAP_FILES) ||
        error("current_routemap file set differs from the frozen set")
    expected_untracked = Set(joinpath("experiments", "current_routemap", name)
        for name in EXPECTED_CURRENT_ROUTEMAP_FILES)
    untracked_text = git("ls-files", "--others", "--exclude-standard")
    observed_untracked = Set(filter(!isempty, split(untracked_text, '\n')))
    observed_untracked == expected_untracked ||
        error("untracked worktree set differs from the frozen set")
    Set(readdir(ENVIRONMENT)) == Set(("Project.toml", "Manifest.toml")) ||
        error("Julia environment contains an unexpected file")
    external_lock = verify_external_lock()
    card_protocol_sha256() == CARD_PROTOCOL_SHA256 || error("protocol hash changed")
    frozen = card_identities()
    observed = Dict{String,String}()
    for (name, path) in FROZEN_FILES
        isfile(path) || error("missing frozen file $name")
        haskey(frozen, name) || error("card lacks frozen hash for $name")
        observed[name] = sha_file(path)
        observed[name] == frozen[name] || error("$name hash changed")
    end
    nonself = Set(name for (name, _) in FROZEN_FILES
                  if name != "run_joint_cbz_temporal_receiver_001.jl")
    nonself == Set(keys(EXPECTED_FROZEN_SHA256)) ||
        error("independent frozen-file set differs")
    for name in sort!(collect(nonself))
        observed[name] == EXPECTED_FROZEN_SHA256[name] ||
            error("$name differs from independent lock")
        frozen[name] == EXPECTED_FROZEN_SHA256[name] ||
            error("card value for $name differs from independent lock")
    end
    runner_canonical_sha256() == RUNNER_CANONICAL_SHA256 ||
        error("runner canonical hash changed")
    frozen["run_joint_cbz_temporal_receiver_001.jl"] ==
        observed["run_joint_cbz_temporal_receiver_001.jl"] ||
        error("card runner hash differs from exact runner")
    authorization = verify_authorization()
    for (name, digest) in authorization.temporal_identities
        haskey(observed, name) || error("TEMPORAL-001 identity $name is not frozen here")
        observed[name] == digest || error("$name differs from TEMPORAL-001's frozen identity")
    end
    (; julia=string(VERSION), head=EXPECTED_HEAD, branch=BRANCH,
       card_sha256=sha_file(CARD), card_protocol_sha256=CARD_PROTOCOL_SHA256,
       identities=observed, execution=R.execution_record(ARGS),
       jadejcade_runtime_files, external_lock, authorization,
       sonique=(; root=sonique_root, head=R.EXPECTED_SONIQUE_HEAD,
           clean_verified=true, files=sonique_files,
           jadecore=(; root=jadecore_root, files=jadecore_files)))
end

function preflight(stage::AbstractString)
    assert_invocation(stage)
    preflight_checks()
end

protocol_record() = merge(T.protocol_record(), Dict{String,Any}(
    "receiver_attempt_id" => ATTEMPT_ID,
    "bit_block" => "gershgorin_majorized_closed_form_jacobi",
    "max_updates" => MAX_UPDATES,
    "channel_kkt_tolerance" => CHANNEL_KKT_TOLERANCE,
    "nonincrease_relative_tolerance" => NONINCREASE_RELATIVE_TOLERANCE,
    "replica_tolerance" => REPLICA_TOLERANCE,
    "initialization" => "b_i = 1 iff conditional channel LLR_i < 0 at C0; C = C0; fixed coordinates overwritten",
    "exit_rule" => "first valid word that passes the frame CRC-16; CRC never enters the objective",
    "temporal_red2_completion_sha256" => TEMPORAL_RED2_COMPLETION_SHA256,
    "temporal_red2_prior_sha256" => TEMPORAL_RED2_PRIOR_SHA256,
    "temporal_red3_completion_sha256" => TEMPORAL_RED3_COMPLETION_SHA256))

# ------------------------------------------------------------------ the body

"""
On a generated clean frame: the receiver with the CRC acceptance predicate,
one JADE decode, the word feasibility, framing and profile paths, to compile
the measured paths before the timed solve.  The initialization is not timed
by the measured solve either.
"""
function warmup(case)
    seed = case.settings.seed + WARMUP_SEED_OFFSET
    payload = rand(MersenneTwister(seed), Bool, case.settings.nbits)
    waveform = JadeJcade.modulate(case.jade, payload, case.settings.fc, case.settings.fs)
    wrapped = Base.invokelatest(case.lfm.wrap, waveform, case.geometry)
    received = [zeros(ComplexF64, 40); wrapped; zeros(ComplexF64, 256)]
    received .+= WARMUP_NOISE_SIGMA .* randn(MersenneTwister(seed + 1), ComplexF64, length(received))
    acquired = Base.invokelatest(case.lfm.acquire, received, case.geometry;
        fc=case.settings.fc, case.pilot_guard)
    acquired.diagnostics.acquired || error("clean warm-up acquisition failed")
    jade = Base.invokelatest(R.degree_decode, "jade_bp", case.jade, payload,
        acquired.waveform, case.settings)
    jade.errors == 0 && jade.crc_valid && jade.syndrome == 0 ||
        error("JADE clean warm-up failed")
    observations = CORE._frame_observations(case.candidate, acquired.waveform, length(case.layouts))
    acquisition = CORE._joint_cz_acquisition_candidates(case.candidate, case.layouts, observations)
    selected = acquisition[argmin([(item.pilot_score, abs(item.cfo), item.cfo) for item in acquisition])]
    problem = CORE._joint_cz_materialize_candidate(case.candidate, case.code, case.layouts,
        observations, CORE._joint_cz_problem, selected)
    plan = JC.prepare(problem)
    registered = T.registered_prior(problem, WARMUP_NOISE_SIGMA^2)
    initialized = R.candidate_initialization(problem; materialize_state=false)
    result = RX.solve(problem, problem.C0, Float64.(initialized.b); plan, config=registered.config,
        iterations=2, channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE,
        nonincrease_tolerance=NONINCREASE_RELATIVE_TOLERANCE,
        accept_word=word -> R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS),
        early_stop_on_accepted=true)
    result.numerical_status == :passed || error("clean warm-up receiver update did not certify")
    clean_word = R.full_codeword(case.candidate, case.code, payload).word
    R.payload_and_framed(case.candidate, case.code, result.word, PAYLOAD_BITS)
    R.acceptance_predicate(case.candidate, case.code, result.word, PAYLOAD_BITS)
    B.word_feasibility(problem, plan, clean_word)
    replica_violations(plan, result.state)
    truth_profile = JT.profile(problem, plan, clean_word, registered.config;
        tolerance=PROFILE_TOLERANCE, max_iterations=3)
    JT.profile(problem, plan, clean_word, registered.config; start_C=truth_profile.state.C,
        tolerance=PROFILE_TOLERANCE, max_iterations=3)
    (; seed, jade_invocations=1, candidate_updates=result.trace.iterations_run,
       acceptance_checks=result.trace.acceptance_checks, accepted=result.accepted,
       measured_payload_used=false, measured_samples_used=false)
end

function candidate_solve(case, plan, config)
    problem = case.problem
    modem = case.candidate
    problem.m === modem || error("candidate modem differs from problem modem")
    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_temporal_receiver_001)
    modem.decoder_audit === nothing || error("candidate decoder audit is already active")
    modem.decoder_audit = audit
    timed = try
        initialized = R.candidate_initialization(problem; materialize_state=false)
        @timed RX.solve(problem, problem.C0, Float64.(initialized.b); plan, config,
            iterations=MAX_UPDATES, channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE,
            nonincrease_tolerance=NONINCREASE_RELATIVE_TOLERANCE,
            accept_word=word -> R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS),
            early_stop_on_accepted=true)
    finally
        modem.decoder_audit = nothing
    end
    (; result=timed.value, seconds=timed.time, bytes=timed.bytes, audit=R.audit_zero(audit))
end

function replica_violations(plan, state)
    parity = plan.parity
    worst = 0.0
    for check in 1:length(parity.offsets)-1
        segment = parity.offsets[check]:parity.offsets[check + 1]-1
        worst = max(worst, JR.even_polytope_violation(state.parity.z[segment]))
    end
    worst
end

"""The derived prior must equal TEMPORAL-001's recorded one on this case, bitwise."""
function prior_reproduction(registered, expected_prior)
    expected_prior === nothing && return (; checked=false, passed=true,
        gain_equal=true, precision_equal=true)
    gain_real = Float64.(expected_prior["gain_real"])
    gain_imag = Float64.(expected_prior["gain_imag"])
    precision = Float64.(expected_prior["precision"])
    gain_equal = real.(registered.prior.gain) == gain_real && imag.(registered.prior.gain) == gain_imag
    precision_equal = registered.prior.precision == precision
    (; checked=true, passed=gain_equal && precision_equal, gain_equal, precision_equal)
end

const MEASURED_MARKER = B.MEASURED_MARKER
const TERMINAL_PREREQUISITE_MARKER = T.TERMINAL_PREREQUISITE_MARKER

function anchor_body(stage, case, warm; expected_prior=nothing, truth_override=nothing,
                     mark_started::Bool=true)
    problem = case.problem
    layout = B.layout_checks(case)
    plan = JC.prepare(problem)
    structure = B.check_structure(problem)
    truth = truth_override === nothing ?
        R.full_codeword(case.candidate, case.code, case.payload).word : BitVector(truth_override)
    truth_regenerated = truth_override === nothing &&
        R.word_sha256(truth) == case.spec.truth_word_sha256
    registered = T.registered_prior(problem, case.noise_power)
    prior_check = prior_reproduction(registered, expected_prior)
    prior_ok = JT.active_prior(registered.prior) && length(registered.prior.precision) == 4 &&
        all(isfinite, registered.prior.gain) && all(p -> isfinite(p) && p > 0, registered.prior.precision)
    write_toml(joinpath(stage, "prior.toml"), merge(T.prior_record(registered),
        Dict("prior_prerequisites_passed" => prior_ok, "reproduction" => prior_check)))
    preprerequisites = layout.passed && structure.identity_parity && prior_ok && prior_check.passed &&
        (truth_override !== nothing || truth_regenerated)
    if !preprerequisites
        write_toml(joinpath(stage, "prerequisite.toml"), Dict(
            "layout" => layout, "identity_parity_structure_passed" => structure.identity_parity,
            "prior_prerequisites_passed" => prior_ok, "prior_reproduction" => prior_check,
            "truth_regenerated" => truth_regenerated,
            "preprerequisites_passed" => false, "measured_work_started" => false))
        write_toml(joinpath(stage, TERMINAL_PREREQUISITE_MARKER), Dict(
            "written_utc" => utc(), "preprerequisites_passed" => false))
        error("layout/prior/truth prerequisite failed before the candidate solve")
    end
    write_toml(joinpath(stage, "prerequisite.toml"), Dict(
        "layout" => layout, "identity_parity_structure_passed" => structure.identity_parity,
        "prior_prerequisites_passed" => prior_ok, "prior_reproduction" => prior_check,
        "truth_regenerated" => truth_regenerated,
        "preprerequisites_passed" => true, "measured_work_started" => mark_started))
    config = registered.config
    mark_started && B.mark_measured_work(stage, "receiver candidate solve")
    candidate = candidate_solve(case, plan, config)
    result = candidate.result
    state = result.state
    history = result.hard_word_history
    open(io -> serialize(io, (; word=result.word, trace=result.trace, C=state.C, b=state.b,
        z=state.parity.z, dual=state.parity.dual, hard_word_history=history,
        seconds=candidate.seconds, bytes=candidate.bytes, audit=candidate.audit)),
        joinpath(stage, "candidate.bin"), "w")
    jade = Base.invokelatest(R.degree_decode, "jade_bp", case.jade, case.payload,
        copy(case.corrected), case.settings)

    word = result.word
    framed = R.payload_and_framed(case.candidate, case.code, word, PAYLOAD_BITS).framed
    truth_framed = R.payload_and_framed(case.candidate, case.code, truth, PAYLOAD_BITS).framed
    winning_word = B.flipped(truth, B.codeword_flips(structure, (XFER_WINNING_NEIGHBOUR,)))
    evaluation = (;
        payload_errors=count(framed[1:PAYLOAD_BITS] .!= truth_framed[1:PAYLOAD_BITS]),
        framed_errors=count(framed .!= truth_framed),
        coded_errors=count(word .!= truth),
        ldpc_syndrome=result.syndrome,
        crc_valid=R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS),
        fixed_bits_valid=result.known_bits_valid,
        equals_xfer_winning_neighbour=word == winning_word)

    updates = result.trace.updates
    completed = count(u -> u.completed, updates)
    fixed = problem.fixed
    checks = (;
        numerical_status_passed=result.numerical_status == :passed,
        blocks_certified=all(u -> u.completed && u.bit_monotonicity_passed &&
            u.bit_surrogate_monotonicity_passed &&
            u.channel_monotonicity_passed && u.stationarity_passed && u.coupled, updates),
        states_finite=B.finite_tree((state.C, state.b, state.x, state.parity.q,
            state.parity.z, state.parity.dual)),
        trace_finite=all(B.finite_tree, updates),
        fixed_coordinates_exact=all(state.b[fixed] .== Float64.(problem.fixed_bits[fixed])) &&
            all(state.x[fixed] .== 1.0 .- 2.0 .* Float64.(problem.fixed_bits[fixed])) &&
            all(u -> !u.consensus_ran || u.fixed_bits_valid, updates),
        persistent_parity_state=state.parity.total_updates == state.steps == completed &&
            result.trace.update_attempts == length(updates),
        replicas_in_polytopes=replica_violations(plan, state) <= REPLICA_TOLERANCE,
        live_decoder_audit_zero=candidate.audit.zero,
        construction_decoder_audit_zero=case.construction_forbidden_call_audit.zero,
        within_update_budget=result.trace.iterations_run <= MAX_UPDATES,
        weights_in_range=all(u -> B.weights_ok(get(u, :bit_weight_min, NaN), get(u, :bit_weight_mean, NaN)) &&
            (!u.channel_ran || B.weights_ok(u.channel_weight_min, u.channel_weight_mean)), updates))
    numerical_gate_passed = all(values(checks))
    accepted_as_returned = result.termination_reason === :crc_accepted &&
        result.trace.first_accepted_iteration == result.trace.iterations_run
    clean_first_word = result.trace.first_valid_iteration !== nothing &&
        result.trace.first_valid_iteration == result.trace.first_accepted_iteration
    correctness_gate_passed = result.accepted && accepted_as_returned &&
        (truth_override !== nothing || truth_regenerated) &&
        evaluation.payload_errors == 0 && evaluation.framed_errors == 0 &&
        evaluation.coded_errors == 0 && evaluation.ldpc_syndrome == 0 &&
        evaluation.crc_valid && evaluation.fixed_bits_valid && clean_first_word
    gate_passed = preprerequisites && numerical_gate_passed && correctness_gate_passed

    rows = map(enumerate(updates)) do (i, u)
        hard = i <= length(history) ? history[i] : nothing
        (; update=i, completed=u.completed, stopped_after=string(get(u, :stopped_after, :unknown)),
           after_update=get(u, :after_update, NaN),
           before_b=get(u, :before_b, NaN), after_b=get(u, :after_b, NaN), after_C=get(u, :after_C, NaN),
           bit_surrogate_change=get(u, :bit_surrogate_change, NaN),
           bit_majorization_gap=get(u, :bit_majorization_gap, NaN),
           bit_curvature_max=get(u, :bit_curvature_max, NaN),
           bit_curvature_mean=get(u, :bit_curvature_mean, NaN),
           bit_curvature_zeroed=get(u, :bit_curvature_zeroed, 0),
           bit_changed_coordinates=get(u, :bit_changed_coordinates, 0),
           bit_clipped_coordinates=get(u, :bit_clipped_coordinates, 0),
           robust_fit=get(u, :after_update_terms, (; robust_fit=NaN)).robust_fit,
           anchor=get(u, :after_update_terms, (; anchor=NaN)).anchor,
           temporal=get(u, :after_update_terms, (; temporal=NaN)).temporal,
           bit_weight_mean=get(u, :bit_weight_mean, NaN), bit_weight_min=get(u, :bit_weight_min, NaN),
           channel_weight_mean=get(u, :channel_weight_mean, NaN),
           channel_relative_kkt=get(u, :maximum_relative_kkt, NaN),
           primal_rms=get(u, :primal_rms, NaN), dual_rms=get(u, :dual_rms, NaN),
           integrality_max=get(u, :integrality_max, NaN),
           maximum_abs_b_minus_z=get(u, :maximum_abs_b_minus_z, NaN),
           hard_ldpc_syndrome=hard === nothing ? -1 : JC.syndrome_weight(plan, hard),
           hard_crc_valid=hard === nothing ? false :
               R.acceptance_predicate(case.candidate, case.code, hard, PAYLOAD_BITS),
           distance_to_truth=hard === nothing ? -1 : count(hard .!= truth),
           distance_to_xfer_winning_neighbour=hard === nothing ? -1 : count(hard .!= winning_word))
    end
    write_rows(joinpath(stage, "updates.csv"), rows)
    first_ldpc_valid_crc_invalid = something(findfirst(r -> r.hard_ldpc_syndrome == 0 &&
        !r.hard_crc_valid, rows), -1)
    # Post-run profiles are diagnostics that gate nothing; an exception in them is
    # recorded and never loses the completion.
    profiles = Dict{String,Any}()
    if evaluation.coded_errors != 0
        truth_profile = try
            JT.profile(problem, plan, truth, config;
                tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
        catch err
            profiles["truth"] = Dict("profiled" => false, "coded_errors" => 0,
                "error" => first(sprint(showerror, err), 4000), "note" => NEIGHBOUR_PROFILE_FAILED)
            nothing
        end
        for (label, candidate_word) in (("returned", word),
                                        ("terminal", isempty(history) ? word : last(history)))
            profiles[label] = try
                feasibility = B.word_feasibility(problem, plan, candidate_word)
                if truth_profile !== nothing && feasibility.syndrome == 0 && feasibility.fixed_bits_valid
                    p = JT.profile(problem, plan, candidate_word, config;
                        start_C=truth_profile.state.C, tolerance=PROFILE_TOLERANCE,
                        max_iterations=PROFILE_MAX_ITERATIONS)
                    merge(T.profile_summary(p),
                        Dict("profiled_gap" => p.after.loss - truth_profile.after.loss,
                             "gap_robust_fit" => p.robust_fit - truth_profile.robust_fit,
                             "gap_anchor" => p.anchor - truth_profile.anchor,
                             "gap_smoothness" => p.smoothness - truth_profile.smoothness,
                             "gap_temporal" => p.temporal - truth_profile.temporal,
                             "truth_profile_numerical_passed" => B.profile_numerical(truth_profile),
                             "coded_errors" => count(candidate_word .!= truth)))
                else
                    Dict("ldpc_syndrome" => feasibility.syndrome, "profiled" => false,
                        "truth_profiled" => truth_profile !== nothing,
                        "coded_errors" => count(candidate_word .!= truth))
                end
            catch err
                Dict("profiled" => false, "coded_errors" => count(candidate_word .!= truth),
                    "error" => first(sprint(showerror, err), 4000), "note" => NEIGHBOUR_PROFILE_FAILED)
            end
        end
    end
    write_toml(joinpath(stage, "jade_trace.toml"), Dict{String,Any}(
        "corrected_sample_sha256" => case.hashes.corrected,
        "payload_errors" => jade.errors, "crc_valid" => jade.crc_valid,
        "syndrome" => jade.syndrome, "known_bits_valid" => jade.known_bits_valid,
        "codeword_valid" => jade.codeword_valid, "strict_accepted" => jade.strict_accepted,
        "cfo" => jade.cfo, "elapsed_seconds" => jade.seconds,
        "allocated_bytes" => jade.allocated_bytes, "gating" => false))
    case_record = T.case_record(case, R.word_sha256(truth))
    case_record["selection_rule"] = SEEN_CASE_SELECTION_RULE
    Dict{String,Any}(
        "case" => case_record,
        "classification" => "receiver-operator reachability anchor on the seen Red-2 case",
        "seen_case" => true, "transfer_claimed" => false,
        "gate_passed" => gate_passed,
        "preprerequisites_passed" => preprerequisites,
        "prior_reproduction" => prior_check,
        "numerical_gate_passed" => numerical_gate_passed,
        "numerical_checks" => checks,
        "correctness_gate_passed" => correctness_gate_passed,
        "accepted_as_returned" => accepted_as_returned,
        "clean_first_word" => clean_first_word,
        "truth_regenerated" => truth_regenerated,
        "truth_overridden" => truth_override !== nothing,
        "accepted" => result.accepted,
        "first_valid_update" => something(result.trace.first_valid_iteration, -1),
        "first_accepted_update" => something(result.trace.first_accepted_iteration, -1),
        "acceptance_checks" => result.trace.acceptance_checks,
        "updates_run" => result.trace.iterations_run,
        "termination_reason" => string(result.termination_reason),
        "numerical_status" => string(result.numerical_status),
        "numerical_reason" => string(result.numerical_reason),
        "numerical_failure_update" => something(result.numerical_failure_update, -1),
        "solver_exception" => something(result.trace.exception, ""),
        "evaluation" => evaluation,
        "final_primal_rms" => something(result.trace.final_primal_rms, NaN),
        "final_dual_rms" => something(result.trace.final_dual_rms, NaN),
        "final_integrality_rms" => something(result.trace.final_integrality_rms, NaN),
        "final_integrality_max" => something(result.trace.final_integrality_max, NaN),
        "final_maximum_abs_b_minus_z" => something(result.trace.final_maximum_abs_b_minus_z, NaN),
        "first_update_ldpc_valid_crc_invalid" => first_ldpc_valid_crc_invalid,
        "post_run_profiles" => profiles,
        "candidate_elapsed_seconds" => candidate.seconds,
        "candidate_allocated_bytes" => candidate.bytes,
        "measured_work_started" => mark_started,
        "jade_reporting_control" => Dict("payload_errors" => jade.errors,
            "crc_valid" => jade.crc_valid, "syndrome" => jade.syndrome,
            "strict_accepted" => jade.strict_accepted, "elapsed_seconds" => jade.seconds,
            "gating" => false),
        "warmup" => warm,
        "decoder_calls" => 0, "bp_calls" => 0, "minsum_calls" => 0,
        "receiver_run" => true, "receiver_authorized_by" => T.ATTEMPT_ID * " red2",
        "stop_rule" => gate_passed ?
            "seen-case reachability pass; the two Red-4 cards may be registered; no transfer claim" :
            "the operator is closed for this objective; Red-4 preserved; no tuning, no rerun")
end

# ----------------------------------------------------------------- archives

function archive_sources(stage)
    entries = Dict{String,String}()
    for relative in source_files()
        source = joinpath(WORKTREE, relative)
        target = joinpath(stage, "source", relative)
        mkpath(dirname(target))
        cp(source, target)
        sha_file(target) == sha_file(source) ||
            error("archived source hash mismatch for $relative")
        entries[relative] = sha_file(source)
    end
    mkpath(joinpath(stage, "environment"))
    for name in ("Project.toml", "Manifest.toml")
        cp(joinpath(ENVIRONMENT, name), joinpath(stage, "environment", name))
        sha_file(joinpath(stage, "environment", name)) ==
            sha_file(joinpath(ENVIRONMENT, name)) ||
            error("archived environment hash mismatch for $name")
    end
    entries
end

function archive_external_lock_evidence(stage, evidence)
    directory = joinpath(stage, "provenance")
    mkpath(directory)
    lock_target = joinpath(directory, basename(EXTERNAL_LOCK))
    cp(EXTERNAL_LOCK, lock_target)
    sha_file(lock_target) == evidence.lock_sha256 || error("archived external lock hash mismatch")
    check_target = joinpath(directory, "sha256sum-check.txt")
    open(check_target, "w") do io
        write(io, evidence.output)
    end
    sha_file(check_target) == evidence.output_sha256 ||
        error("archived sha256sum output hash mismatch")
    Dict("command" => evidence.command, "entry_count" => evidence.entry_count,
        "lock_path" => evidence.lock_path, "lock_sha256" => evidence.lock_sha256,
        "archived_lock" => relpath(lock_target, stage),
        "check_output_sha256" => evidence.output_sha256,
        "archived_check_output" => relpath(check_target, stage))
end

hash_outputs(stage) = T.hash_outputs(stage)

"""
The failed completion and its class, from the stage's markers: after the
measured marker, a terminal exception; after the terminal prerequisite
marker, a terminal case prerequisite failure; otherwise an implementation
failure before measured work, the only class that permits the one
harness-only re-execution.
"""
function failure_record(stage, name, started, err, backtrace=nothing)
    marker = ispath(joinpath(stage, MEASURED_MARKER))
    terminal = ispath(joinpath(stage, TERMINAL_PREREQUISITE_MARKER))
    text = backtrace === nothing ? sprint(showerror, err) : sprint(showerror, err, backtrace)
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "stage" => basename(stage), "case_stage" => name,
        "status" => "failed", "error" => first(text, 20_000),
        "measured_work_started" => marker, "terminal_prerequisite_failed" => terminal,
        "failure_class" => marker ? "terminal exception after measured work started" :
            terminal ? "terminal case prerequisite failure before measured work" :
            "implementation failure before measured work",
        "re_execution_permitted" => !marker && !terminal,
        "gate_passed" => false, "started_utc" => started, "finished_utc" => utc(),
        "output_sha256" => hash_outputs(stage))
end

function run_stage(name::AbstractString)
    provenance = preflight(name)
    first_stage = joinpath(RESULT_ROOT, name)
    if ispath(RESULT_ROOT)
        entries = sort(readdir(RESULT_ROOT))
        for entry in entries
            ispath(joinpath(RESULT_ROOT, entry, TERMINAL_PREREQUISITE_MARKER)) &&
                error("the $name stage failed a case prerequisite before measured work " *
                      "($entry): terminal, no re-execution")
        end
        issubset(entries, [name]) || error("result root holds unexpected entries: $entries")
    else
        mkdir(RESULT_ROOT)
    end
    stage = B.stage_path(RESULT_ROOT, name)
    extra = Dict{String,Any}("re_execution" => basename(stage) != name)
    if basename(stage) != name
        extra["re_execution_check"] = reexecution_check(first_stage, provenance)
    end
    mkpath(stage)
    started = utc()
    try
        sources = archive_sources(stage)
        sonique_sources = T.archive_sonique_sources(stage, provenance)
        external_lock = archive_external_lock_evidence(stage, provenance.external_lock)
        write_toml(joinpath(stage, "manifest.toml"), merge(Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID, "stage" => basename(stage), "case_stage" => name,
            "capture" => SPEC.capture, "started_utc" => started, "julia" => provenance.julia,
            "head" => provenance.head, "branch" => provenance.branch,
            "card_sha256" => provenance.card_sha256,
            "card_protocol_sha256" => provenance.card_protocol_sha256,
            "frozen_identities" => provenance.identities,
            "execution" => provenance.execution, "sources" => sources,
            "jadejcade_runtime_sources" => provenance.jadejcade_runtime_files,
            "external_sha256_lock" => external_lock,
            "sonique" => Dict(
                "root" => provenance.sonique.root, "head" => provenance.sonique.head,
                "clean_verified" => provenance.sonique.clean_verified,
                "runtime_sources" => sonique_sources.runtime,
                "jadecore" => Dict("root" => provenance.sonique.jadecore.root,
                    "runtime_sources" => sonique_sources.jadecore)),
            "authorization" => Dict(
                "temporal_red2_completion_sha256" => TEMPORAL_RED2_COMPLETION_SHA256,
                "temporal_red2_prior_sha256" => TEMPORAL_RED2_PRIOR_SHA256,
                "temporal_red3_completion_sha256" => TEMPORAL_RED3_COMPLETION_SHA256,
                "temporal_red2_gate_passed" => provenance.authorization.completion["gate_passed"]),
            "protocol" => protocol_record()), extra))
        case = try
            T.reconstruct_case(SPEC)
        catch err
            # The case must reconstruct with every asserted identity: a failure is
            # a terminal prerequisite failure, not an implementation failure.
            write_toml(joinpath(stage, TERMINAL_PREREQUISITE_MARKER), Dict(
                "written_utc" => utc(), "case_reconstruction_failed" => true,
                "error" => first(sprint(showerror, err), 4000)))
            rethrow()
        end
        warm = Base.invokelatest(warmup, case)
        completion = Base.invokelatest(anchor_body, stage, case, warm;
            expected_prior=provenance.authorization.prior)
        completion["attempt_id"] = ATTEMPT_ID
        completion["stage"] = basename(stage)
        completion["case_stage"] = name
        completion["status"] = "complete"
        completion["started_utc"] = started
        completion["finished_utc"] = utc()
        completion["runtime_is_diagnostic_only"] = true
        completion["delta"] = DELTA
        completion["output_sha256"] = hash_outputs(stage)
        write_toml(joinpath(stage, "completion.toml"), completion)
        println("$name anchor complete: gate_passed=", completion["gate_passed"],
            " accepted=", completion["accepted"],
            " coded_errors=", completion["evaluation"].coded_errors,
            " updates=", completion["updates_run"],
            " numerical=", completion["numerical_status"])
        completion
    catch err
        failure = failure_record(stage, name, started, err, catch_backtrace())
        ispath(joinpath(stage, "completion.toml")) ||
            write_toml(joinpath(stage, "completion.toml"), failure)
        rethrow()
    end
end

# ------------------------------------------------------ generated clean case

"""
A clean frame of the registered p075 modem through the registered construction
(payload seed = configuration seed + `payload_seed_offset`, a clean delay
channel with Gaussian noise of standard deviation `noise_sigma`), shaped like
a reconstructed case, for the dry run and the harness tests.  It opens no Red
capture and reads no measured record.
"""
function generated_clean_case(spec, paper; payload_seed_offset::Integer=DRYRUN_SEED_OFFSET,
                              noise_sigma::Real=WARMUP_NOISE_SIGMA)
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(T.EXPECTED_CONFIG_PATH)
    R.check_geometry(settings)
    receivers = R.build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    layouts = CORE._frame_layouts(candidate, settings.fs)
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = R.acquisition_guard(jade, settings, lfm)
    seed = settings.seed + payload_seed_offset
    payload = rand(MersenneTwister(seed), Bool, settings.nbits)
    waveform = JadeJcade.modulate(jade, payload, settings.fc, settings.fs)
    wrapped = lfm.wrap(waveform, geometry)
    received = [zeros(ComplexF64, 40); wrapped; zeros(ComplexF64, 256)]
    received .+= noise_sigma .* randn(MersenneTwister(seed + 1), ComplexF64, length(received))
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("clean generated-frame acquisition failed")
    corrected = acquired.waveform
    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_temporal_receiver_001_generated)
    candidate.decoder_audit === nothing || error("candidate decoder audit is already active")
    candidate.decoder_audit = audit
    observations = acquisition = selected = problem = nothing
    selected_index = 0
    try
        observations = CORE._frame_observations(candidate, corrected, length(layouts))
        acquisition = CORE._joint_cz_acquisition_candidates(candidate, layouts, observations)
        selected_index = argmin([(item.pilot_score, abs(item.cfo), item.cfo) for item in acquisition])
        selected = acquisition[selected_index]
        problem = CORE._joint_cz_materialize_candidate(candidate, code, layouts,
            observations, CORE._joint_cz_problem, selected)
    finally
        candidate.decoder_audit = nothing
    end
    construction_audit = R.audit_zero(audit)
    truth = R.full_codeword(candidate, code, payload).word
    active_responses = sum(lp.neighbor_idx[response, carrier] > 0
        for lp in problem.locals for carrier in lp.active for response in axes(problem.C0, 1))
    clean_spec = T.CaseSpec(spec.stage, spec.capture, "clean_" * spec.name, spec.hydrophone,
        spec.frame, 1, spec.snr_db, seed, seed + 1, "generated:clean-frame",
        repeat("0", 64), support.sha_payload(payload), support.sha_signal(wrapped),
        repeat("0", 64), repeat("0", 64), support.sha_signal(received),
        support.sha_signal(corrected), mean(abs2, wrapped), Float64(noise_sigma)^2,
        length(acquisition), selected_index, problem.cfo, problem.pilot_score,
        Tuple(problem.variances), R.word_sha256(truth),
        T.complex_array_sha256(problem.C0), T.complex_array_sha256(problem.y))
    (; spec=clean_spec, paper, support, lfm, settings, jade, candidate, code, layouts,
       geometry, pilot_guard, payload, corrected, problem,
       snapshot=1, reference_power=clean_spec.reference_power,
       noise_power=clean_spec.noise_power, acquisition, selected_index,
       hashes=(; payload=clean_spec.payload_sha256, transmitted=clean_spec.transmitted_sha256,
           replayed="generated", noise="generated", received=clean_spec.received_sha256,
           corrected=clean_spec.corrected_sha256),
       active_responses, construction_forbidden_call_audit=construction_audit)
end

main(args=ARGS) = (length(args) == 1 && args[1] in STAGES) ? run_stage(args[1]) :
    error("usage: run_joint_cbz_temporal_receiver_001.jl red2")

export anchor_body, candidate_solve, warmup, run_stage, main, verify_authorization,
       prior_reproduction, failure_record, generated_clean_case,
       ATTEMPT_ID, RESULT_ROOT, MAX_UPDATES

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORALRX001Runner.main()
end
