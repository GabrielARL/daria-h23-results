#!/usr/bin/env julia
# R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001: the frozen RECEIVER-001 operator
# (TEMPORAL-001 objective, Gershgorin-majorized bit block) on the Red-4 case
# (capture 4, hydrophone 1, frame 1, snapshot 1, p075 at 18 dB), blind to
# scoring under every Route 3C objective and to this operator.  Contingent: it
# runs only after R3-PARITY-ADMM-TEMPORAL-RED4-001's ranking gate has passed on
# the same case, which the preflight verifies.  The measured body is
# RECEIVER-001's `anchor_body`, byte-identical (its file is frozen at its
# RECEIVER-001 hash); this runner adds the Red-4 case, the ranking
# authorization, its own preflight, manifest and stop rule, and the descriptive
# annotations listed in `OVERRIDDEN_KEYS`.
#
#   cd /home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017
#   sha256sum --strict -c experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256
#   OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 \
#   SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
#   /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
#     --project=/tmp/jade-r3-parity-admm-temporal-001-env \
#     experiments/current_routemap/run_joint_cbz_temporal_receiver_red4_001.jl red4

module TEMPORALRXRED4001Runner

using Dates, FFTW, LinearAlgebra, Printf, Random, Serialization, SHA, Statistics, TOML
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_temporal_receiver_001.jl"))
const RXR = TEMPORALRX001Runner
const T = RXR.T
const B = RXR.B
const R = RXR.R
const JR = RXR.JR
const JT = RXR.JT
const RX = RXR.RX
const JC = RXR.JC
const CORE = RXR.CORE

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001"
const WORKTREE = T.WORKTREE
const BRANCH = T.BRANCH
const EXPECTED_HEAD = T.EXPECTED_HEAD
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001"
const ENVIRONMENT = T.ENVIRONMENT
const EXPECTED_JULIA_EXECUTABLE = T.EXPECTED_JULIA_EXECUTABLE
const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.md")
const EXTERNAL_LOCK = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256"
const EXTERNAL_LOCK_ENTRY_COUNT = 86
const EXTERNAL_LOCK_COMMAND = "sha256sum --strict -c $EXTERNAL_LOCK_RELATIVE"
const CARD_PROTOCOL_MARKER = "## Frozen execution identities"
const CARD_PROTOCOL_SHA256 =
    "2614d9ef78f3d3b00732039aa096fb3d6054a8265242a9bbc66a0a3a2c1020ce"
const RUNNER_CANONICAL_SHA256 =
    "c9a2f89d7005369d8a230f3f558e277f954e15c4a2405ba1bb06d9137acbd007"
const STAGES = ("red4",)
const HARNESS_FILES = ("run_joint_cbz_temporal_receiver_red4_001.jl",
    "dryrun_joint_cbz_temporal_receiver_red4_001.jl",
    "test_run_joint_cbz_temporal_receiver_red4_001.jl")

# The authorization: TEMPORAL-001's two ranking stages and RECEIVER-001's
# seen-case anchor (frozen hashes), and the Red-4 ranking card's completed
# stage, verified by content at run time because it completes after this
# card is frozen.
const TEMPORAL_RESULT_ROOT = T.RESULT_ROOT
const RECEIVER_RESULT_ROOT = RXR.RESULT_ROOT
const RECEIVER_RED2_COMPLETION_SHA256 =
    "9d57d37a5fea683500c88abcd815ca50823b992c3af70f3acedd3b467bc1e4a2"
const RECEIVER_RED2_UPDATES = 47
const RANKING_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-RED4-001"
const RANKING_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-red4-001"
const RANKING_CARD_PROTOCOL_SHA256 =
    "251155d107d9b48d66bbfc5b54bb9e59ed481c9a407713ef329b0e3f977d05f1"
const RANKING_RUNNER_CANONICAL_SHA256 =
    "4b9ab064dac5adbb1352b5d42f728749b511394fe579855bae7f8d1e4af4e6b3"

# The Red-4 case, identical to the ranking card's registration (the preflight
# compares it with the ranking completion's case record).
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
const DELTA = T.DELTA
const PAYLOAD_BITS = T.PAYLOAD_BITS
const MAX_UPDATES = RXR.MAX_UPDATES
const RED4_SELECTION_RULE = "the next capture after the seen ones (red_1, red_2, red_3) in file order, " *
    "hydrophone 1, frame 1, p075 at 18 dB; identified pilot-only before registration"

const RANKING_RED4_FILES = (
    "R3-PARITY-ADMM-TEMPORAL-RED4-001.md",
    "R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256",
    "dryrun_joint_cbz_temporal_red4_001.jl",
    "run_joint_cbz_temporal_red4_001.jl",
    "test_run_joint_cbz_temporal_red4_001.jl",
)
const EXPECTED_CURRENT_ROUTEMAP_FILES = (
    RXR.EXPECTED_CURRENT_ROUTEMAP_FILES...,
    RANKING_RED4_FILES...,
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.md",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256",
    "dryrun_joint_cbz_temporal_receiver_red4_001.jl",
    "run_joint_cbz_temporal_receiver_red4_001.jl",
    "test_run_joint_cbz_temporal_receiver_red4_001.jl",
)

const FROZEN_FILES = [
    RXR.FROZEN_FILES...,
    "run_joint_cbz_temporal_red4_001.jl" => joinpath(HERE, "run_joint_cbz_temporal_red4_001.jl"),
    "test_run_joint_cbz_temporal_red4_001.jl" =>
        joinpath(HERE, "test_run_joint_cbz_temporal_red4_001.jl"),
    "dryrun_joint_cbz_temporal_red4_001.jl" =>
        joinpath(HERE, "dryrun_joint_cbz_temporal_red4_001.jl"),
    "run_joint_cbz_temporal_receiver_red4_001.jl" => @__FILE__,
    "test_run_joint_cbz_temporal_receiver_red4_001.jl" =>
        joinpath(HERE, "test_run_joint_cbz_temporal_receiver_red4_001.jl"),
    "dryrun_joint_cbz_temporal_receiver_red4_001.jl" =>
        joinpath(HERE, "dryrun_joint_cbz_temporal_receiver_red4_001.jl"),
]

# Independent locks: RECEIVER-001's numerical files at their frozen values, its
# runner at its frozen value (the measured body), the ranking card's frozen
# files, and the new harness.
const EXPECTED_FROZEN_SHA256 = merge(
    Dict(name => digest for (name, digest) in RXR.EXPECTED_FROZEN_SHA256),
    Dict(
        "run_joint_cbz_temporal_receiver_001.jl" =>
            "9cfd1934e7ec655f042231bfa4c64191c86bf2a1d12830ad7acf1d0853a2c2a1",
        "run_joint_cbz_temporal_red4_001.jl" =>
            "14a3461756e85cddedc053ab622812b9c733b941463550d4504beb4549b53069",
        "test_run_joint_cbz_temporal_red4_001.jl" =>
            "26ecf3b3121d0a448571b038c66fa0e32e0f1f693af77eb22fe860fe1ecf17c5",
        "dryrun_joint_cbz_temporal_red4_001.jl" =>
            "d7ab61152c6759572a2963dc99f04e936fb723ff0a6d1ef0a608fa4fbc76b770",
        "test_run_joint_cbz_temporal_receiver_red4_001.jl" =>
            "5420d1b66249528be572c7d8e6a8d182ea053c4c4df44c09f4b9491e449672f0",
        "dryrun_joint_cbz_temporal_receiver_red4_001.jl" =>
            "68038d634cd816261ee18b417c2ff319a4a0a4c69f8310e79d8f29f7a6e7a7fa",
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

"""The ranking runner's canonical hash, by the same rule, for the authorization."""
ranking_runner_canonical_sha256() =
    runner_canonical_sha256(joinpath(HERE, "run_joint_cbz_temporal_red4_001.jl"))

function card_protocol_sha256(path=CARD)
    text = read(path, String)
    marker = findfirst(CARD_PROTOCOL_MARKER, text)
    marker === nothing && error("card lacks frozen-identity section")
    bytes2hex(sha256(text[1:first(marker)-1]))
end

card_identities(path=CARD) = T.card_identities(path)

function assert_dryrun_output_path(path)
    output = resolve_destination(path)
    for (label, forbidden) in (
            ("registered result root", RESULT_ROOT),
            ("ranking result root", RANKING_RESULT_ROOT),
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
        realpath(joinpath(HERE, "run_joint_cbz_temporal_receiver_red4_001.jl")) ||
        error("registered runner must be PROGRAM_FILE")
    collect(ARGS) == [stage] || error("registered arguments are exactly [\"$stage\"]")
    realpath(pwd()) == realpath(WORKTREE) || error("wrong working directory")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("wrong SONIQUE_ROOT")
end

"""
The case record a ranking completion must carry for this registration, under
the key names TEMPORAL-001's frozen `case_record` writes (the observation
hash is `observations_sha256` there).
"""
function case_record_matches(record, spec=SPEC)
    record["capture"] == spec.capture && record["capture_name"] == spec.name &&
        record["hydrophone"] == spec.hydrophone && record["frame"] == spec.frame &&
        record["snr_db"] == spec.snr_db &&
        record["payload_seed"] == spec.payload_seed && record["noise_seed"] == spec.noise_seed &&
        record["capture_sha256"] == spec.capture_sha256 &&
        record["truth_word_sha256"] == spec.truth_word_sha256 &&
        record["C0_sha256"] == spec.C0_sha256 && record["observations_sha256"] == spec.y_sha256 &&
        Float64.(record["variances"]) == collect(spec.variances) &&
        record["noise_power"] == spec.noise_power
end

"""The ranking card's completed `red4` stage directory (`red4-2` under its exception rule)."""
function ranking_stage_path(root::AbstractString=RANKING_RESULT_ROOT)
    isdir(root) || error("the Red-4 ranking result root does not exist: the ranking gate has not run")
    entries = sort(readdir(root))
    issubset(entries, ["red4", "red4-2"]) || error("ranking result root holds unexpected entries: $entries")
    "red4-2" in entries ? joinpath(root, "red4-2") : joinpath(root, "red4")
end

"""
The Red-4 ranking gate, passed on this case under the frozen ranking card, with
its outputs intact: the contingent authorization.  Verified by content because
the ranking completes after this card is frozen.
"""
function verify_ranking(; root::AbstractString=RANKING_RESULT_ROOT, spec=SPEC,
                        expected_card_protocol::AbstractString=RANKING_CARD_PROTOCOL_SHA256,
                        observed_identities=nothing)
    stage = ranking_stage_path(root)
    isfile(joinpath(stage, "completion.toml")) ||
        error("the Red-4 ranking stage holds no completion: the ranking gate has not finished")
    completion = TOML.parsefile(joinpath(stage, "completion.toml"))
    completion["attempt_id"] == RANKING_ATTEMPT_ID || error("the Red-4 ranking completion names another attempt")
    completion["status"] == "complete" || error("the Red-4 ranking did not complete")
    completion["stage"] == basename(stage) && completion["case_stage"] == "red4" ||
        error("the Red-4 ranking completion names another stage")
    completion["gate_passed"] === true && completion["ranking_gate_passed"] === true &&
        completion["failure_class"] == "none" ||
        error("the Red-4 ranking gate did not pass: the contingent receiver does not run")
    completion["objective_blind_to_scoring"] === true && completion["seen_case"] === false ||
        error("the Red-4 ranking was not recorded as blind to scoring")
    completion["receiver_run"] === false && completion["stopped_before_receiver"] === true ||
        error("the Red-4 ranking recorded a receiver run")
    completion["next_stage_authorized"] === true && completion["receiver_authorized"] === true ||
        error("the Red-4 ranking completion does not authorize the contingent receiver")
    completion["contingent_receiver_attempt_id"] == ATTEMPT_ID ||
        error("the Red-4 ranking names another contingent receiver card")
    case_record_matches(completion["case"], spec) ||
        error("the Red-4 ranking's case record differs from this registration")
    for (output, digest) in completion["output_sha256"]
        sha_file(joinpath(stage, output)) == digest ||
            error("the Red-4 ranking output $output changed")
    end
    manifest = TOML.parsefile(joinpath(stage, "manifest.toml"))
    manifest["attempt_id"] == RANKING_ATTEMPT_ID || error("the Red-4 ranking manifest names another attempt")
    manifest["card_protocol_sha256"] == expected_card_protocol ||
        error("the Red-4 ranking ran under another card protocol than the registered one")
    manifest["card_sha256"] == sha_file(joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RED4-001.md")) ||
        error("the Red-4 ranking ran under another card file than the one frozen here")
    haskey(manifest["frozen_identities"], "run_joint_cbz_temporal_red4_001.jl") ||
        error("the Red-4 ranking manifest lacks its runner identity")
    manifest["head"] == EXPECTED_HEAD || error("the Red-4 ranking ran at another HEAD")
    if observed_identities !== nothing
        # Every file the ranking froze, its runner included, is frozen here at
        # the same value.
        for (name, digest) in manifest["frozen_identities"]
            haskey(observed_identities, name) || error("the Red-4 ranking identity $name is not frozen here")
            observed_identities[name] == digest ||
                error("$name differs from the Red-4 ranking's frozen identity")
        end
    end
    prior_path = joinpath(stage, "prior.toml")
    isfile(prior_path) || error("the Red-4 ranking recorded no prior")
    prior = TOML.parsefile(prior_path)
    # No ranking score is returned: the receiver's authorization is the gate
    # flags, the case record, the manifest identities and the prior record.
    (; stage, completion, manifest, prior,
       completion_sha256=sha_file(joinpath(stage, "completion.toml")),
       prior_sha256=sha_file(prior_path),
       manifest_sha256=sha_file(joinpath(stage, "manifest.toml")))
end

"""RECEIVER-001's seen-case anchor, intact, gate passed: the operator's authorization."""
function verify_receiver_anchor(; root::AbstractString=RECEIVER_RESULT_ROOT,
                                expected_sha256::AbstractString=RECEIVER_RED2_COMPLETION_SHA256,
                                expected_updates::Integer=RECEIVER_RED2_UPDATES)
    anchor = joinpath(root, "red2")
    sha_file(joinpath(anchor, "completion.toml")) == expected_sha256 ||
        error("RECEIVER-001 red2 completion differs from the registered hash")
    completion = TOML.parsefile(joinpath(anchor, "completion.toml"))
    completion["attempt_id"] == RXR.ATTEMPT_ID && completion["status"] == "complete" &&
        completion["gate_passed"] === true && completion["numerical_gate_passed"] === true &&
        completion["correctness_gate_passed"] === true && completion["seen_case"] === true ||
        error("RECEIVER-001 red2 did not pass")
    completion["updates_run"] == expected_updates ||
        error("RECEIVER-001 red2 update count differs from the registered value")
    for (output, digest) in completion["output_sha256"]
        sha_file(joinpath(anchor, output)) == digest || error("RECEIVER-001 red2 output $output changed")
    end
    manifest = TOML.parsefile(joinpath(anchor, "manifest.toml"))
    manifest["protocol"] == toml_round_trip(RXR.protocol_record()) ||
        error("RECEIVER-001's registered protocol numbers differ from this runner's")
    (; completion, manifest, receiver_identities=manifest["frozen_identities"])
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
                  if name != "run_joint_cbz_temporal_receiver_red4_001.jl")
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
    frozen["run_joint_cbz_temporal_receiver_red4_001.jl"] ==
        observed["run_joint_cbz_temporal_receiver_red4_001.jl"] ||
        error("card runner hash differs from exact runner")
    ranking_runner_canonical_sha256() == RANKING_RUNNER_CANONICAL_SHA256 ||
        error("the Red-4 ranking runner's canonical hash differs from the registered one")
    card_protocol_sha256(joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-RED4-001.md")) ==
        RANKING_CARD_PROTOCOL_SHA256 ||
        error("the Red-4 ranking card's protocol hash differs from the registered one")
    temporal = RXR.verify_authorization()
    for (name, digest) in temporal.temporal_identities
        haskey(observed, name) || error("TEMPORAL-001 identity $name is not frozen here")
        observed[name] == digest || error("$name differs from TEMPORAL-001's frozen identity")
    end
    receiver = verify_receiver_anchor()
    for (name, digest) in receiver.receiver_identities
        haskey(observed, name) || error("RECEIVER-001 identity $name is not frozen here")
        observed[name] == digest || error("$name differs from RECEIVER-001's frozen identity")
    end
    ranking = verify_ranking(; observed_identities=observed)
    (; julia=string(VERSION), head=EXPECTED_HEAD, branch=BRANCH,
       card_sha256=sha_file(CARD), card_protocol_sha256=CARD_PROTOCOL_SHA256,
       identities=observed, execution=R.execution_record(ARGS),
       jadejcade_runtime_files, external_lock,
       authorization=(; temporal, receiver, ranking),
       sonique=(; root=sonique_root, head=R.EXPECTED_SONIQUE_HEAD,
           clean_verified=true, files=sonique_files,
           jadecore=(; root=jadecore_root, files=jadecore_files)))
end

function preflight(stage::AbstractString)
    assert_invocation(stage)
    preflight_checks()
end

"""RECEIVER-001's registered numbers, unchanged, plus this card's case and authorization."""
protocol_record() = merge(RXR.protocol_record(), Dict{String,Any}(
    "receiver_red4_attempt_id" => ATTEMPT_ID,
    "measured_body" => "TEMPORALRX001Runner.anchor_body, byte-identical at its frozen hash",
    "ranking_attempt_id" => RANKING_ATTEMPT_ID,
    "ranking_card_protocol_sha256" => RANKING_CARD_PROTOCOL_SHA256,
    "ranking_runner_canonical_sha256" => RANKING_RUNNER_CANONICAL_SHA256,
    "receiver_red2_completion_sha256" => RECEIVER_RED2_COMPLETION_SHA256,
    "descriptive_overrides" => collect(OVERRIDDEN_KEYS),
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
The descriptive keys of RECEIVER-001's completion that this card restates for
the Red-4 case, and the nested `case.selection_rule`.  No gate, prerequisite,
evaluation, trace or numerical value is among them; the original values are
kept under `descriptive_overrides`.
"""
const OVERRIDDEN_KEYS = ("classification", "seen_case", "receiver_authorized_by", "stop_rule")

"""A descriptive reading of the frozen body's own fields; it gates nothing."""
function failure_mode(completion::AbstractDict)
    completion["gate_passed"] === true && return "none"
    completion["preprerequisites_passed"] === false && return "prerequisite failure before the solve"
    completion["numerical_status"] != "passed" &&
        return "numerical failure: " * String(completion["numerical_reason"])
    completion["numerical_gate_passed"] === false && return "numerical gate failed after a completed solve"
    accepted = completion["accepted"] === true
    errors = completion["evaluation"].coded_errors
    accepted && errors != 0 && return "a wrong word passed the CRC and was returned"
    accepted && completion["clean_first_word"] === false &&
        return "the transmitted word was returned after an earlier valid word failed the CRC"
    accepted && completion["accepted_as_returned"] === false &&
        return "an accepted word was not the returned word"
    !accepted && completion["updates_run"] >= MAX_UPDATES &&
        return "the update budget was exhausted without a CRC-accepted word"
    !accepted && return "the solve ended without a CRC-accepted word"
    "correctness gate failed"
end

function stop_rule_text(gate::Bool, mode::AbstractString)
    gate && return "blind one-frame end-to-end decode under the joint objective: record and stop; " *
        "no rate, BER or timing claim; further cases need new registration"
    "the frozen operator did not decode a blind case whose ranking gate passed (" * mode *
        "); the operator is closed for blind cases under this objective; the Red-4 ranking stands; " *
        "no tuning, no rerun, no other case; the user chooses what follows"
end

"""Restate the descriptive keys for Red-4; every other key of the frozen body's record is untouched."""
function annotate!(completion::AbstractDict)
    for key in OVERRIDDEN_KEYS
        haskey(completion, key) || error("the frozen body's completion lacks $key")
    end
    haskey(completion["case"], "selection_rule") ||
        error("the frozen body's completion lacks case.selection_rule")
    original = Dict{String,Any}(key => completion[key] for key in OVERRIDDEN_KEYS)
    original["case.selection_rule"] = completion["case"]["selection_rule"]
    gate = completion["gate_passed"] === true
    mode = failure_mode(completion)
    completion["classification"] = "contingent receiver evaluation with the frozen RECEIVER-001 operator " *
        "on the Red-4 case, blind to scoring and to the operator"
    completion["seen_case"] = false
    completion["receiver_authorized_by"] = RANKING_ATTEMPT_ID * " red4 (ranking gate passed) and " *
        RXR.ATTEMPT_ID * " red2 (seen-case anchor passed)"
    completion["stop_rule"] = stop_rule_text(gate, mode)
    completion["case"]["selection_rule"] = RED4_SELECTION_RULE
    completion["descriptive_overrides"] = Dict{String,Any}(
        "keys" => vcat(collect(OVERRIDDEN_KEYS), ["case.selection_rule"]), "original" => original)
    completion["failure_mode"] = mode
    completion["blind_end_to_end_decode_one_frame"] = gate
    completion["transfer_claimed"] = false
    completion["xfer_winning_neighbour_diagnostic_applicable"] = false
    completion["jade_jcade_receiver_runs_disclosed"] =
        "JADE and Jcade receiver runs of 9 October 2026 on red_4 exist; not claimed globally unseen"
    completion
end

"""The frozen RECEIVER-001 body on the case, then the Red-4 annotations."""
function stage_body(stage, case, warm; expected_prior=nothing, truth_override=nothing,
                    mark_started::Bool=true)
    completion = Base.invokelatest(RXR.anchor_body, stage, case, warm;
        expected_prior, truth_override, mark_started)
    annotate!(completion)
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

"""The ranking stage's authorizing records, copied beside this stage's manifest."""
function archive_ranking_evidence(stage, ranking)
    directory = joinpath(stage, "provenance", "ranking")
    mkpath(directory)
    entries = Dict{String,String}()
    for name in ("completion.toml", "prior.toml", "manifest.toml")
        target = joinpath(directory, name)
        cp(joinpath(ranking.stage, name), target)
        entries[name] = sha_file(target)
    end
    entries["completion.toml"] == ranking.completion_sha256 &&
        entries["prior.toml"] == ranking.prior_sha256 &&
        entries["manifest.toml"] == ranking.manifest_sha256 ||
        error("archived ranking evidence hash mismatch")
    Dict("stage" => ranking.stage, "archived" => relpath(directory, stage),
        "completion_sha256" => ranking.completion_sha256,
        "prior_sha256" => ranking.prior_sha256,
        "manifest_sha256" => ranking.manifest_sha256,
        "gate_passed" => true)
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
        "gate_passed" => false, "blind_end_to_end_decode_one_frame" => false,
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
        ranking = archive_ranking_evidence(stage, provenance.authorization.ranking)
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
                "temporal_red2_completion_sha256" => RXR.TEMPORAL_RED2_COMPLETION_SHA256,
                "temporal_red3_completion_sha256" => RXR.TEMPORAL_RED3_COMPLETION_SHA256,
                "receiver_red2_completion_sha256" => RECEIVER_RED2_COMPLETION_SHA256,
                "receiver_red2_gate_passed" =>
                    provenance.authorization.receiver.completion["gate_passed"],
                "ranking" => ranking),
            "protocol" => protocol_record()), extra))
        case = reconstruct_or_mark(stage, SPEC)
        warm = Base.invokelatest(RXR.warmup, case)
        completion = Base.invokelatest(stage_body, stage, case, warm;
            expected_prior=provenance.authorization.ranking.prior)
        completion["attempt_id"] = ATTEMPT_ID
        completion["stage"] = basename(stage)
        completion["case_stage"] = name
        completion["status"] = "complete"
        completion["started_utc"] = started
        completion["finished_utc"] = utc()
        completion["runtime_is_diagnostic_only"] = true
        completion["delta"] = DELTA
        completion["ranking_authorization"] = ranking
        completion["output_sha256"] = hash_outputs(stage)
        write_toml(joinpath(stage, "completion.toml"), completion)
        println("$name contingent receiver complete: gate_passed=", completion["gate_passed"],
            " accepted=", completion["accepted"],
            " coded_errors=", completion["evaluation"].coded_errors,
            " updates=", completion["updates_run"],
            " numerical=", completion["numerical_status"],
            " failure_mode=", completion["failure_mode"])
        completion
    catch err
        failure = failure_record(stage, name, started, err, catch_backtrace())
        ispath(joinpath(stage, "completion.toml")) ||
            write_toml(joinpath(stage, "completion.toml"), failure)
        rethrow()
    end
end

main(args=ARGS) = (length(args) == 1 && args[1] in STAGES) ? run_stage(args[1]) :
    error("usage: run_joint_cbz_temporal_receiver_red4_001.jl red4")

export stage_body, annotate!, failure_mode, run_stage, main, verify_ranking,
       verify_receiver_anchor, failure_record, case_record_matches, admit_stage, reconstruct_or_mark,
       ATTEMPT_ID, RESULT_ROOT, RED4

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORALRXRED4001Runner.main()
end
