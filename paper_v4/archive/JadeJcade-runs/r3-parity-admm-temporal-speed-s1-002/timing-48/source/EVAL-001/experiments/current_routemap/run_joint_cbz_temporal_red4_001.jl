#!/usr/bin/env julia
# R3-PARITY-ADMM-TEMPORAL-RED4-001: the unchanged temporal ranking gate of
# R3-PARITY-ADMM-TEMPORAL-001 on the Red-4 case (capture 4, hydrophone 1,
# frame 1, snapshot 1, p075 at 18 dB), blind to scoring under every Route 3C
# objective.  The measured body is TEMPORAL-001's `ranking_body`, byte-identical
# (its file is frozen at its TEMPORAL-001 hash); this runner adds the Red-4
# case, its own preflight, authorization, manifest, stop rule and the
# descriptive annotations listed in `OVERRIDDEN_KEYS`.  No receiver runs here.
#
#   cd /home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017
#   sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256
#   OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 \
#   SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
#   /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
#     --project=/tmp/jade-r3-parity-admm-temporal-001-env \
#     experiments/current_routemap/run_joint_cbz_temporal_red4_001.jl red4

module TEMPORALRED4001Runner

using Dates, FFTW, LinearAlgebra, Printf, Random, Serialization, SHA, Statistics, TOML
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_temporal_001.jl"))
const T = TEMPORAL001Runner
const B = T.B
const R = T.R
const JR = T.JR
const JT = T.JT
const JC = JT.JC
const CORE = T.CORE

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RED4-001"
const WORKTREE = T.WORKTREE
const BRANCH = T.BRANCH
const EXPECTED_HEAD = T.EXPECTED_HEAD
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-red4-001"
const ENVIRONMENT = T.ENVIRONMENT
const EXPECTED_JULIA_EXECUTABLE = T.EXPECTED_JULIA_EXECUTABLE
const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RED4-001.md")
const EXTERNAL_LOCK = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256"
const EXTERNAL_LOCK_ENTRY_COUNT = 80
const EXTERNAL_LOCK_COMMAND = "sha256sum --strict -c $EXTERNAL_LOCK_RELATIVE"
const CARD_PROTOCOL_MARKER = "## Frozen execution identities"
const CARD_PROTOCOL_SHA256 =
    "251155d107d9b48d66bbfc5b54bb9e59ed481c9a407713ef329b0e3f977d05f1"
const RUNNER_CANONICAL_SHA256 =
    "4b9ab064dac5adbb1352b5d42f728749b511394fe579855bae7f8d1e4af4e6b3"
const STAGES = ("red4",)
const HARNESS_FILES = ("run_joint_cbz_temporal_red4_001.jl",
    "dryrun_joint_cbz_temporal_red4_001.jl", "test_run_joint_cbz_temporal_red4_001.jl")
const CONTINGENT_RECEIVER_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001"

# The authorization: TEMPORAL-001's two completed ranking stages and
# RECEIVER-001's completed seen-case anchor, intact, gates passed.
const TEMPORAL_RESULT_ROOT = T.RESULT_ROOT
const TEMPORAL_RED2_COMPLETION_SHA256 =
    "3a037dc12f922de894e98efddbbaf0c6d66df4f5e6c2364c14aa18e85c01469a"
const TEMPORAL_RED3_COMPLETION_SHA256 =
    "da6315ecd9996f5a9d8978b613af2c74142ffa0ddfcb3309d0b9f844a3e39231"
const TEMPORAL_RED3_MINIMUM_GAP = 4.3154990831926625
const RECEIVER_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001"
const RECEIVER_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-001"
const RECEIVER_RED2_COMPLETION_SHA256 =
    "9d57d37a5fea683500c88abcd815ca50823b992c3af70f3acedd3b467bc1e4a2"
const RECEIVER_RED2_UPDATES = 47

# The Red-4 case, identified by metadata and pilot-only reconstruction on
# 17 October 2026 after the RECEIVER-001 anchor; no objective value, ranking,
# prior derivation or receiver has been computed on it.
const RED4 = T.CaseSpec("red4", 4, "red_4", 1, 1, 1, 18.0, T.payload_seed(4), T.noise_seed(4),
    joinpath(T.EXPECTED_DATA_DIR, "red_4.mat"),
    "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
    "89e62ce850e9c56dcd47b973f4dbcea3a9cc3415caf895b0348483667baa4901",
    "531133d17e6909bef1a46d613ce2e4aaff43649b94ab56bdc38dad9c8473605d",
    "8896b88217daa7f894de8cd3d2870dd91c35a6fc139f4b80ad95ad0278320c44",
    "927cd2c4dab7a8e6d09a6941d641064acd9a4ffb53076c55d0f3a960eb1b0a51",
    "355a1264465789e9eb7632949978dd19bd448071e092475b6861aca4986da5cc",
    "956fd1fe2c71a12ae2db741b6812a257ba3685caad41060e0586318bcaee51cf",
    0.74506694652382266, 0.011808515314733949, 11, 6, 0.0, 0.29556052443186898,
    (0.31929312603518784, 0.33597559632763851, 0.32835078671767215,
     0.33035243702695183, 0.32543917485262031),
    "0236c0c63bb80a615f330a4e853ac60af9f0d1c00ac011f3ccfe5410165b6ccf",
    "d86b79d0b79bcb9f5efd5a79a9002abed8a00e4c2c29f423f351feaf511a9516",
    "996e23da36e24e6d1531810ec812dfd80df5488370fedd56fda6211e38507e38")
const SPEC = RED4
const CASES = Dict("red4" => RED4)
const DELTA = T.DELTA
const PAYLOAD_BITS = T.PAYLOAD_BITS
const DRYRUN_SEED_OFFSET = 90_305
const DRYRUN_NOISE_SIGMA = 0.01

# The files of the two Red-4 cards registered together.  This card's lock and
# frozen identities exclude the contingent receiver card's files, which are
# frozen after this card and whose lock covers this card's files.
const RECEIVER_RED4_FILES = (
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.md",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256",
    "dryrun_joint_cbz_temporal_receiver_red4_001.jl",
    "run_joint_cbz_temporal_receiver_red4_001.jl",
    "test_run_joint_cbz_temporal_receiver_red4_001.jl",
)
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
    "R3-PARITY-ADMM-TEMPORAL-RED4-001.md",
    "R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256",
    "dryrun_joint_cbz_temporal_red4_001.jl",
    "run_joint_cbz_temporal_red4_001.jl",
    "test_run_joint_cbz_temporal_red4_001.jl",
    RECEIVER_RED4_FILES...,
)

const FROZEN_FILES = [
    T.FROZEN_FILES...,
    "run_joint_cbz_temporal_red4_001.jl" => @__FILE__,
    "test_run_joint_cbz_temporal_red4_001.jl" =>
        joinpath(HERE, "test_run_joint_cbz_temporal_red4_001.jl"),
    "dryrun_joint_cbz_temporal_red4_001.jl" =>
        joinpath(HERE, "dryrun_joint_cbz_temporal_red4_001.jl"),
]

# Independent locks: TEMPORAL-001's numerical files at their frozen values,
# its runner at its frozen value (the measured body), and the new harness.
const EXPECTED_FROZEN_SHA256 = merge(
    Dict(name => digest for (name, digest) in T.EXPECTED_FROZEN_SHA256),
    Dict(
        "run_joint_cbz_temporal_001.jl" =>
            "90b2bdb45505b072ee4cc5fb4f29187a72bc9f5d548dde9e595b435f3cc3d670",
        "test_run_joint_cbz_temporal_red4_001.jl" =>
            "26ecf3b3121d0a448571b038c66fa0e32e0f1f693af77eb22fe860fe1ecf17c5",
        "dryrun_joint_cbz_temporal_red4_001.jl" =>
            "d7ab61152c6759572a2963dc99f04e936fb723ff0a6d1ef0a608fa4fbc76b770",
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
const MEASURED_MARKER = B.MEASURED_MARKER
const TERMINAL_PREREQUISITE_MARKER = T.TERMINAL_PREREQUISITE_MARKER

"""
The harness-only identity comparison: every frozen identity equal except the
harness files, which may differ only on the one permitted re-execution.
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
    for name in ("prior.toml", "prerequisite.toml", MEASURED_MARKER, "neighbours.csv",
                 "competitors.csv")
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
            ("RECEIVER-001 result root", RECEIVER_RESULT_ROOT),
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
        name in RECEIVER_RED4_FILES && continue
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
    push!(paths, joinpath(TEMPORAL_RESULT_ROOT, "red3", "completion.toml"))
    push!(paths, joinpath(RECEIVER_RESULT_ROOT, "red2", "completion.toml"))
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
        realpath(joinpath(HERE, "run_joint_cbz_temporal_red4_001.jl")) ||
        error("registered runner must be PROGRAM_FILE")
    collect(ARGS) == [stage] || error("registered arguments are exactly [\"$stage\"]")
    realpath(pwd()) == realpath(WORKTREE) || error("wrong working directory")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("wrong SONIQUE_ROOT")
end

"""The registered authorization values."""
const AUTHORIZATION = (;
    temporal_attempt_id=T.ATTEMPT_ID,
    temporal_red2_completion_sha256=TEMPORAL_RED2_COMPLETION_SHA256,
    temporal_red3_completion_sha256=TEMPORAL_RED3_COMPLETION_SHA256,
    temporal_red3_minimum_gap=TEMPORAL_RED3_MINIMUM_GAP,
    receiver_attempt_id=RECEIVER_ATTEMPT_ID,
    receiver_red2_completion_sha256=RECEIVER_RED2_COMPLETION_SHA256,
    receiver_red2_updates=RECEIVER_RED2_UPDATES)

"""
TEMPORAL-001's two ranking stages and RECEIVER-001's seen-case anchor, intact,
with every gate passed, and TEMPORAL-001's registered protocol numbers equal to
this runner's: the authorization.
"""
function verify_authorization(; temporal_root::AbstractString=TEMPORAL_RESULT_ROOT,
                              receiver_root::AbstractString=RECEIVER_RESULT_ROOT,
                              expected=AUTHORIZATION,
                              protocol=toml_round_trip(T.protocol_record()))
    red2 = joinpath(temporal_root, "red2")
    red3 = joinpath(temporal_root, "red3")
    anchor = joinpath(receiver_root, "red2")
    sha_file(joinpath(red2, "completion.toml")) == expected.temporal_red2_completion_sha256 ||
        error("TEMPORAL-001 red2 completion differs from the registered hash")
    sha_file(joinpath(red3, "completion.toml")) == expected.temporal_red3_completion_sha256 ||
        error("TEMPORAL-001 red3 completion differs from the registered hash")
    sha_file(joinpath(anchor, "completion.toml")) == expected.receiver_red2_completion_sha256 ||
        error("RECEIVER-001 red2 completion differs from the registered hash")
    temporal = Dict{String,Any}()
    for (name, stage) in (("red2", red2), ("red3", red3))
        completion = TOML.parsefile(joinpath(stage, "completion.toml"))
        completion["attempt_id"] == expected.temporal_attempt_id &&
            completion["status"] == "complete" && completion["gate_passed"] === true &&
            completion["failure_class"] == "none" && completion["receiver_run"] === false ||
            error("TEMPORAL-001 $name did not pass")
        for (output, digest) in completion["output_sha256"]
            sha_file(joinpath(stage, output)) == digest ||
                error("TEMPORAL-001 $name output $output changed")
        end
        temporal[name] = completion
    end
    temporal["red3"]["minimum_temporal_profiled_gap"] == expected.temporal_red3_minimum_gap ||
        error("TEMPORAL-001 red3 minimum gap differs from the registered value")
    temporal["red3"]["objective_blind_to_scoring"] === true ||
        error("TEMPORAL-001 red3 was not recorded as blind to scoring")
    receiver = TOML.parsefile(joinpath(anchor, "completion.toml"))
    receiver["attempt_id"] == expected.receiver_attempt_id && receiver["status"] == "complete" &&
        receiver["gate_passed"] === true && receiver["numerical_gate_passed"] === true &&
        receiver["correctness_gate_passed"] === true && receiver["seen_case"] === true ||
        error("RECEIVER-001 red2 did not pass")
    receiver["updates_run"] == expected.receiver_red2_updates ||
        error("RECEIVER-001 red2 update count differs from the registered value")
    for (output, digest) in receiver["output_sha256"]
        sha_file(joinpath(anchor, output)) == digest ||
            error("RECEIVER-001 red2 output $output changed")
    end
    manifest = TOML.parsefile(joinpath(red3, "manifest.toml"))
    manifest["protocol"] == protocol ||
        error("TEMPORAL-001's registered protocol numbers differ from this runner's")
    (; temporal, receiver, temporal_manifest=manifest,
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
                  if name != "run_joint_cbz_temporal_red4_001.jl")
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
    frozen["run_joint_cbz_temporal_red4_001.jl"] ==
        observed["run_joint_cbz_temporal_red4_001.jl"] ||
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

"""TEMPORAL-001's registered numbers, unchanged, plus this card's case and provenance."""
protocol_record() = merge(T.protocol_record(), Dict{String,Any}(
    "red4_attempt_id" => ATTEMPT_ID,
    "measured_body" => "TEMPORAL001Runner.ranking_body, byte-identical at its frozen hash",
    "contingent_receiver_attempt_id" => CONTINGENT_RECEIVER_ATTEMPT_ID,
    "descriptive_overrides" => collect(OVERRIDDEN_KEYS),
    "temporal_red2_completion_sha256" => TEMPORAL_RED2_COMPLETION_SHA256,
    "temporal_red3_completion_sha256" => TEMPORAL_RED3_COMPLETION_SHA256,
    "receiver_red2_completion_sha256" => RECEIVER_RED2_COMPLETION_SHA256,
    "cases" => Dict("red4" => Dict{String,Any}(
        "capture" => RED4.capture, "name" => RED4.name, "hydrophone" => RED4.hydrophone,
        "frame" => RED4.frame, "snapshot" => RED4.snapshot, "snr_db" => RED4.snr_db,
        "payload_seed" => RED4.payload_seed, "noise_seed" => RED4.noise_seed,
        "capture_sha256" => RED4.capture_sha256, "truth_word_sha256" => RED4.truth_word_sha256,
        "C0_sha256" => RED4.C0_sha256, "y_sha256" => RED4.y_sha256,
        "variances" => collect(RED4.variances), "noise_power" => RED4.noise_power,
        "reference_power" => RED4.reference_power))))

# ------------------------------------------------------------------ the body

"""
The descriptive keys of TEMPORAL-001's completion that this card restates for
the Red-4 case.  No gate, prerequisite, ordering, profile or numerical value is
among them; the original values are kept under `descriptive_overrides`.
"""
const OVERRIDDEN_KEYS = ("classification", "objective_blind_to_scoring",
    "next_stage_authorized", "receiver_authorized", "stop_rule")

function stop_rule_text(gate::Bool, failure_class::AbstractString)
    gate && return "blind Red-4 ranking passed; the contingent receiver card " *
        CONTINGENT_RECEIVER_ATTEMPT_ID * " may run with the frozen RECEIVER-001 operator; no tuning"
    failure_class == "ordering" &&
        return "terminal negative result on a blind case: this frozen prior is closed; " *
            "no tuning, no other case; the contingent receiver does not run"
    "terminal inconclusive numerical/prerequisite failure; no rerun; " *
        "the contingent receiver does not run"
end

"""Restate the descriptive keys for Red-4; every other key of the frozen body's record is untouched."""
function annotate!(completion::AbstractDict)
    for key in OVERRIDDEN_KEYS
        haskey(completion, key) || error("the frozen body's completion lacks $key")
    end
    original = Dict{String,Any}(key => completion[key] for key in OVERRIDDEN_KEYS)
    gate = completion["gate_passed"] === true
    failure_class = String(completion["failure_class"])
    completion["classification"] =
        "objective-only ranking under the unchanged temporal prior on the Red-4 case, blind to scoring"
    completion["objective_blind_to_scoring"] = true
    completion["next_stage_authorized"] = gate
    completion["receiver_authorized"] = gate
    completion["stop_rule"] = stop_rule_text(gate, failure_class)
    completion["descriptive_overrides"] = Dict{String,Any}(
        "keys" => collect(OVERRIDDEN_KEYS), "original" => original)
    completion["contingent_receiver_attempt_id"] = CONTINGENT_RECEIVER_ATTEMPT_ID
    completion["baseline_fails_on_this_case"] =
        completion["robust_strict_ordering_diagnostic"] === false
    completion["jade_jcade_receiver_runs_disclosed"] =
        "JADE and Jcade receiver runs of 9 October 2026 on red_4 exist; not claimed globally unseen"
    completion
end

"""The frozen TEMPORAL-001 body on the case, then the Red-4 annotations."""
function stage_body(stage, case; mark_measured::Bool=true)
    completion = Base.invokelatest(T.ranking_body, stage, case; mark_measured)
    annotate!(completion)
end

# ------------------------------------------------------ generated clean case

"""
A clean frame of the registered p075 modem through the registered construction
(payload seed = configuration seed + `payload_seed_offset`, a clean delay
channel with Gaussian noise of standard deviation `noise_sigma`), shaped like a
reconstructed case, for the dry run and the harness tests.  It opens no Red
capture and reads no measured record.
"""
function generated_clean_case(spec, paper; payload_seed_offset::Integer=DRYRUN_SEED_OFFSET,
                              noise_sigma::Real=DRYRUN_NOISE_SIGMA)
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
    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_temporal_red4_001_generated)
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
measured marker, a terminal exception; after the terminal prerequisite marker,
a terminal case prerequisite failure; otherwise an implementation failure
before measured work, the only class that permits the one harness-only
re-execution.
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
        "ranking_gate_passed" => false, "gate_passed" => false,
        "next_stage_authorized" => false, "receiver_authorized" => false,
        "stopped_before_receiver" => true,
        "started_utc" => started, "finished_utc" => utc(),
        "output_sha256" => hash_outputs(stage))
end

"""
Admit the stage under the result root: no terminal marker in any entry, no
entry other than the stage's own names, and the frozen `stage_path` rule (a
completed stage or a failed stage after the measured marker refuses; a failed
stage before the marker yields the one re-execution `name-2`; an existing
`name-2` refuses).  Returns the stage directory and whether it is the
re-execution.
"""
function admit_stage(root::AbstractString, name::AbstractString)
    if ispath(root)
        entries = sort(readdir(root))
        for entry in entries
            ispath(joinpath(root, entry, TERMINAL_PREREQUISITE_MARKER)) &&
                error("the $name stage failed a case prerequisite before measured work " *
                      "($entry): terminal, no re-execution")
        end
        issubset(entries, [name]) || error("result root holds unexpected entries: $entries")
    else
        mkdir(root)
    end
    stage = B.stage_path(root, name)
    (; stage, reexecution=basename(stage) != name)
end

"""
Reconstruct the case with every asserted identity; a failure writes the
terminal prerequisite marker into the stage before rethrowing, so that it is
classified as a terminal case prerequisite failure, never as an
implementation failure.
"""
function reconstruct_or_mark(stage::AbstractString, spec; reconstruct=T.reconstruct_case)
    try
        reconstruct(spec)
    catch err
        write_toml(joinpath(stage, TERMINAL_PREREQUISITE_MARKER), Dict(
            "written_utc" => utc(), "case_reconstruction_failed" => true,
            "error" => first(sprint(showerror, err), 4000)))
        rethrow()
    end
end

function run_stage(name::AbstractString)
    provenance = preflight(name)
    first_stage = joinpath(RESULT_ROOT, name)
    admitted = admit_stage(RESULT_ROOT, name)
    stage = admitted.stage
    extra = Dict{String,Any}("re_execution" => admitted.reexecution)
    if admitted.reexecution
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
                "temporal_red3_completion_sha256" => TEMPORAL_RED3_COMPLETION_SHA256,
                "receiver_red2_completion_sha256" => RECEIVER_RED2_COMPLETION_SHA256,
                "temporal_red3_gate_passed" =>
                    provenance.authorization.temporal["red3"]["gate_passed"],
                "receiver_red2_gate_passed" =>
                    provenance.authorization.receiver["gate_passed"]),
            "objective_only" => true,
            "protocol" => protocol_record()), extra))
        case = reconstruct_or_mark(stage, SPEC)
        completion = Base.invokelatest(stage_body, stage, case)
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
        println("$name ranking complete: gate_passed=", completion["gate_passed"],
            " failure_class=", completion["failure_class"],
            " minimum_temporal_gap=", completion["minimum_temporal_profiled_gap"],
            " minimum_robust_gap=", completion["minimum_robust_profiled_gap"],
            " baseline_fails=", completion["baseline_fails_on_this_case"],
            " stopped_before_receiver=true")
        completion
    catch err
        failure = failure_record(stage, name, started, err, catch_backtrace())
        ispath(joinpath(stage, "completion.toml")) ||
            write_toml(joinpath(stage, "completion.toml"), failure)
        rethrow()
    end
end

main(args=ARGS) = (length(args) == 1 && args[1] in STAGES) ? run_stage(args[1]) :
    error("usage: run_joint_cbz_temporal_red4_001.jl red4")

export stage_body, annotate!, run_stage, main, verify_authorization, failure_record,
       admit_stage, reconstruct_or_mark, generated_clean_case, ATTEMPT_ID, RESULT_ROOT, RED4

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORALRED4001Runner.main()
end
