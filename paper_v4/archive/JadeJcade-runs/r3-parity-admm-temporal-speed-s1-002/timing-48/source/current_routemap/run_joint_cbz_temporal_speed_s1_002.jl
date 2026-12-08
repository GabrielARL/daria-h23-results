#!/usr/bin/env julia
# Frozen staged harness for R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002.
# The three equivalence commands are untimed.  The timing command is admitted
# only by their terminal handoff records and does not run a JADE control.

module TEMPORALSPEEDS1002Runner

using Dates, FFTW, LinearAlgebra, Printf, Serialization, SHA, SparseArrays,
      Statistics, TOML
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_temporal_practicality_profile_002.jl"))
const PROFILE = TEMPORALPRACTICALITYPROFILE002Runner
const RXR = PROFILE.RXR
const RED4RUN = PROFILE.RED4RUN
const T = PROFILE.T
const R = PROFILE.R
const RX = PROFILE.RX
const JT = RX.JT
const JR = RX.JR
const JC = RX.JC
const CORE = PROFILE.CORE

# These aliases are deliberately established before the candidate is included;
# its module therefore reuses the exact frozen module/type universe above.
include(joinpath(HERE, "joint_cbz_temporal_speed_s1.jl"))
const S1 = JointCBZTemporalSpeedS1
S1.RX === RX && S1.JT === JT && S1.JC === JC ||
    error("SPEED-S1 did not reuse the frozen receiver module stack")

# Read-only case-selection and reconstruction oracle.  It is the source archive
# of the terminal EVAL-001 run, not a copied or regenerated manifest.
const EVAL_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-eval-001"
const EVAL_SOURCE = joinpath(EVAL_ROOT, "source", "experiments", "current_routemap")
const EVAL_RUNNER = joinpath(EVAL_SOURCE, "run_joint_cbz_temporal_receiver_eval_001.jl")
include(EVAL_RUNNER)
const EVAL = TEMPORALRXEVAL001Runner

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002"
const WORKTREE =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-practicality-20261017"
const BRANCH = "codex/r3-temporal-practicality-20261017"
const EXPECTED_HEAD = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002"
const ENVIRONMENT = "/tmp/jade-r3-parity-admm-temporal-001-env"
const RUNTIME_WORKTREE =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017"
const RUNTIME_BRANCH = "codex/r3-temporal-20261017"
const EXPECTED_JULIA_EXECUTABLE =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const ENV_PROJECT_SHA256 = "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3"
const ENV_MANIFEST_SHA256 = "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c"
const EXCLUSIVE_LOCK = "/tmp/jadejcade-r3-exclusive.lock"
const EXCLUSIVE_LOCK_FD = 9
const LOCK_FD_ENV = "R3_EXCLUSIVE_LOCK_FD"
const LOCK_DIGEST_ENV = "R3_SPEED_S1_002_EXTERNAL_LOCK_SHA256"
const LEDGER =
    "/home/gabiel/.codex/skills/jadejcade-route2-milestone/references/attempt-ledger.md"
const TOOL_PATHS = (
    "/usr/bin/bash",
    "/usr/bin/flock",
    "/usr/bin/git",
    "/usr/bin/ps",
    "/usr/bin/sha256sum",
    EXPECTED_JULIA_EXECUTABLE,
)
const JADE_RED12_EXECUTION_FILES = (
    "experiments/jade_red12/joint_parity_admm.jl",
    "experiments/jade_red12/joint_persistent_bethe.jl",
    "experiments/jade_red12/plan.toml",
    "experiments/jade_red12/run_check_degree_curve.jl",
    "experiments/jade_red12/run_joint_persistent_bethe_gate.jl",
    "experiments/jade_red12/run_paired.jl",
    "experiments/jade_red12/run_paper_graph.jl",
)

const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002.md")
const CORE_FILE = joinpath(HERE, "joint_cbz_temporal_speed_s1.jl")
const CORE_TEST = joinpath(HERE, "test_joint_cbz_temporal_speed_s1.jl")
const RUNNER = @__FILE__
const RUNNER_TEST = joinpath(HERE, "test_run_joint_cbz_temporal_speed_s1_002.jl")
const DRYRUN = joinpath(HERE, "dryrun_joint_cbz_temporal_speed_s1_002.jl")
const EXTERNAL_LOCK = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002.sha256"

# BEGIN S1-002 REGISTERED FILE SET
const NEW_FILES = (
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002.md",
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002.sha256",
    "run_joint_cbz_temporal_speed_s1_002.jl",
    "test_run_joint_cbz_temporal_speed_s1_002.jl",
    "dryrun_joint_cbz_temporal_speed_s1_002.jl",
)
# BEGIN S1-002 PREDECESSOR PROVENANCE
const PREVIOUS_ATTEMPT_FILES = (
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.md",
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.sha256",
    "joint_cbz_temporal_speed_s1.jl",
    "test_joint_cbz_temporal_speed_s1.jl",
    "run_joint_cbz_temporal_speed_s1_001.jl",
    "test_run_joint_cbz_temporal_speed_s1_001.jl",
    "dryrun_joint_cbz_temporal_speed_s1_001.jl",
)
const PREVIOUS_ATTEMPT_SHA256 = Dict(
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.md" =>
        "653b1b112cb159517074c22b15f2dc15a2fc9de13c6d30a2be9bb29beb7e01cc",
    "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.sha256" =>
        "cf2e16e3401a95013751574eaa1e629a785b9585636872556bc7aa68d74181da",
    "joint_cbz_temporal_speed_s1.jl" =>
        "eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    "test_joint_cbz_temporal_speed_s1.jl" =>
        "ae2e46a0276edbc1c287374e62ca4e00703bd53f69cea72fcaf5c65025adff50",
    "run_joint_cbz_temporal_speed_s1_001.jl" =>
        "cceb3a4effb3840c130329aa7bf4035df77830a6274822b416a573f44cc62681",
    "test_run_joint_cbz_temporal_speed_s1_001.jl" =>
        "475c1bde92c59999425b39af561aad93988e3c33e49f35c42ff26dcfc76269e5",
    "dryrun_joint_cbz_temporal_speed_s1_001.jl" =>
        "402ec604dbcbd125d5bf5f1d51498e6dfe1434aaa829be4fc946a61e7faab088",
)
const PREVIOUS_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-001"
const REGISTRATION_LEDGER_SHA256 =
    "72df97a9b8822ba32ffe6df31ac65f28dd2fea6e2fee73a283aecbd26f50c405"
# END S1-002 PREDECESSOR PROVENANCE
const BASE_FILES = Tuple(sort!(unique(vcat(
    collect(keys(PROFILE.FROZEN_LINEAGE_SHA256)),
    collect(keys(PROFILE.PREVIOUS_HARNESS_SHA256)),
    ["R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002.md",
     "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002.sha256",
     "run_joint_cbz_temporal_practicality_profile_002.jl",
     "test_run_joint_cbz_temporal_practicality_profile_002.jl",
     "dryrun_joint_cbz_temporal_practicality_profile_002.jl"]))))
const EXPECTED_CURRENT_ROUTEMAP_FILES =
    Tuple(sort!(unique(vcat(collect(BASE_FILES), collect(PREVIOUS_ATTEMPT_FILES),
                            collect(NEW_FILES)))))
# END S1-002 REGISTERED FILE SET

const PROFILE_ROOT = PROFILE.RESULT_ROOT
const PROFILE_COMPLETION_SHA256 =
    "7dc84d253c4cdbd1d14959062feff302cc4dfc5536d730f734806f5f48f8cdb2"
const PROFILE_MANIFEST_SHA256 =
    "54f1f100e0e60b498d7faa0cc14f27b2007ee084aa6dd6fec4b7986100657b41"
const EVAL_COMPLETION_SHA256 =
    "a8a2b3f5357c8b472d464ccef8145797c8b1abcb50da74ae6793f19665445761"
const EVAL_MANIFEST_SHA256 =
    "cfcc894b9d94d72a6d84ce3940b56c60e0af7f58e2a222f4bb500027aaa04abe"
const EVAL_CASE_MANIFEST = joinpath(EVAL_ROOT,
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-EVAL-001.cases.toml")
const EVAL_CASE_MANIFEST_SHA256 =
    "99a54a38fac23d9f27285b63152940322b3aff71ca192d00e5e5c8fa8f119811"
const RED4_STAGE = PROFILE.RECEIVER_STAGE
const RED4_COMPLETION_SHA256 = PROFILE.RECEIVER_COMPLETION_SHA256
const RED4_MANIFEST_SHA256 =
    "33be67a9019d49865fb64fdf2d17349adb9931dc1140ed235481ff1153703288"
const RED4_CANDIDATE_SHA256 = PROFILE.RECEIVER_CANDIDATE_SHA256

const STAGES = ("equivalence-generated", "equivalence-red4",
                "equivalence-48", "timing-48")
const NEXT_STAGE = Dict(
    "equivalence-generated" => "equivalence-red4",
    "equivalence-red4" => "equivalence-48",
    "equivalence-48" => "timing-48",
    "timing-48" => "none",
)
const GENERATED_CASE_ID = "generated-profile002"
const RED4_CASE_ID = "red4-h1-f01"
const GENERATED_UPDATES = 5
const RED4_EXPECTED_UPDATES = 37
const MAX_UPDATES = RXR.MAX_UPDATES
const TOLERANCE = 1e-10
const TIME_THRESHOLD = 0.90
const ALLOCATION_THRESHOLD = 0.80
const PAYLOAD_BITS = RXR.PAYLOAD_BITS

const sha_file = PROFILE.sha_file
const write_toml = PROFILE.write_toml
utc() = Dates.format(Dates.now(Dates.UTC), dateformat"yyyy-mm-ddTHH:MM:SS.sssZ")
git(args...) = readchomp(Cmd(String[TOOL_PATHS[3], "-C", WORKTREE, string.(args)...]))

struct IntegrityStop <: Exception
    message::String
end
Base.showerror(io::IO, err::IntegrityStop) = print(io, err.message)

"""A stop with machine-readable evidence retained in the terminal completion."""
struct GateStop <: Exception
    message::String
    evidence::Dict{String,Any}
end
Base.showerror(io::IO, err::GateStop) = print(io, err.message)

function gate_stop(message::AbstractString, gate::AbstractString,
                   path::AbstractString; evidence=Dict{String,Any}())
    details = Dict{String,Any}(string(k) => v for (k, v) in evidence)
    details["mismatch_gate"] = String(gate)
    details["first_mismatch"] = String(path)
    details["worst_mismatch"] = get(details, "worst_mismatch", String(path))
    throw(GateStop(String(message), details))
end

function all_files(root::AbstractString)
    result = String[]
    isdir(root) || return result
    for (directory, _, names) in walkdir(root), name in names
        push!(result, relpath(joinpath(directory, name), root))
    end
    sort!(result)
end

function hash_map_sha256(entries)
    io = IOBuffer()
    for path in sort!(collect(keys(entries)))
        println(io, entries[path], "  ", path)
    end
    bytes2hex(sha256(take!(io)))
end

function output_hashes(root::AbstractString)
    Dict(relative => sha_file(joinpath(root, relative))
         for relative in all_files(root) if relative != "completion.toml")
end

function verify_declared_outputs(root::AbstractString, completion)
    declared = Dict{String,String}(string(k) => string(v)
        for (k, v) in completion["output_sha256"])
    observed = Set(all_files(root))
    observed == union(Set(keys(declared)), Set(["completion.toml"])) ||
        error("terminal output set changed at $root")
    for (relative, digest) in declared
        sha_file(joinpath(root, relative)) == digest ||
            error("terminal output changed at $root: $relative")
    end
    true
end

function verify_terminal(root::AbstractString, completion_digest::AbstractString,
                         manifest_digest::AbstractString; attempt_id=nothing)
    completion_path = joinpath(root, "completion.toml")
    manifest_path = joinpath(root, "manifest.toml")
    sha_file(completion_path) == completion_digest || error("terminal completion changed: $root")
    sha_file(manifest_path) == manifest_digest || error("terminal manifest changed: $root")
    completion = TOML.parsefile(completion_path)
    attempt_id === nothing || completion["attempt_id"] == attempt_id ||
        error("terminal record names another attempt: $root")
    completion["status"] == "complete" || error("terminal prerequisite is not complete: $root")
    verify_declared_outputs(root, completion)
    completion
end

function require_unique_cases(specs; expected_count::Integer)
    ids = String[string(spec.case_id) for spec in specs]
    length(ids) == expected_count ||
        error("registered case count changed: expected $expected_count, got $(length(ids))")
    length(unique(ids)) == expected_count || error("registered case IDs are not unique")
    ids
end

function verify_prerequisites()
    profile = verify_terminal(PROFILE_ROOT, PROFILE_COMPLETION_SHA256,
        PROFILE_MANIFEST_SHA256; attempt_id=PROFILE.ATTEMPT_ID)
    profile["characterization_passed"] === true || error("PROFILE-002 did not pass")
    evaluation = verify_terminal(EVAL_ROOT, EVAL_COMPLETION_SHA256,
        EVAL_MANIFEST_SHA256; attempt_id=EVAL.ATTEMPT_ID)
    evaluation["gate_passed"] === true && evaluation["cases_completed"] == 48 ||
        error("EVAL-001 did not complete all 48 cases")
    red4 = verify_terminal(RED4_STAGE, RED4_COMPLETION_SHA256,
        RED4_MANIFEST_SHA256; attempt_id=RED4RUN.ATTEMPT_ID)
    red4["gate_passed"] === true && red4["updates_run"] == RED4_EXPECTED_UPDATES ||
        error("terminal Red-4 receiver did not pass at update 37")
    sha_file(joinpath(RED4_STAGE, "candidate.bin")) == RED4_CANDIDATE_SHA256 ||
        error("terminal Red-4 candidate archive changed")
    sha_file(EVAL_CASE_MANIFEST) == EVAL_CASE_MANIFEST_SHA256 ||
        error("EVAL-001 case manifest changed")
    specs = EVAL.manifest_specs(EVAL_CASE_MANIFEST)
    require_unique_cases(specs.specs; expected_count=48)
    (; profile, evaluation, red4, specs)
end

function eval_source_files()
    source_root = joinpath(EVAL_ROOT, "source")
    [joinpath(source_root, relative) for relative in all_files(source_root)]
end

function required_lock_paths(prerequisites=verify_prerequisites())
    paths = String[joinpath("experiments", "current_routemap", name)
                   for name in EXPECTED_CURRENT_ROUTEMAP_FILES if name != basename(EXTERNAL_LOCK)]
    append!(paths, [joinpath(ENVIRONMENT, "Project.toml"),
                    joinpath(ENVIRONMENT, "Manifest.toml"),
                    joinpath(PROFILE_ROOT, "completion.toml"),
                    joinpath(PROFILE_ROOT, "manifest.toml"),
                    joinpath(EVAL_ROOT, "completion.toml"),
                    joinpath(EVAL_ROOT, "manifest.toml"), EVAL_CASE_MANIFEST,
                    joinpath(RED4_STAGE, "completion.toml"),
                    joinpath(RED4_STAGE, "manifest.toml"),
                    joinpath(RED4_STAGE, "candidate.bin")])
    for relative in runtime_source_files()
        push!(paths, relative)
        push!(paths, joinpath(RUNTIME_WORKTREE, relative))
    end
    append!(paths, eval_source_files())
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT, relative)
                    for relative in keys(T.SONIQUE_RUNTIME_FILES)])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT, T.JADECORE_RELATIVE_ROOT, relative)
                    for relative in keys(T.JADECORE_RUNTIME_FILES)])
    append!(paths, unique(spec.capture_path for spec in prerequisites.specs.specs))
    append!(paths, TOOL_PATHS)
    sort!(unique(paths))
end

function runtime_source_files()
    files = String["Project.toml"]
    for (root, _, names) in walkdir(joinpath(WORKTREE, "src")), name in names
        endswith(name, ".jl") && push!(files, relpath(joinpath(root, name), WORKTREE))
    end
    append!(files, keys(T.JADEJCADE_RUNTIME_FILES))
    append!(files, JADE_RED12_EXECUTION_FILES)
    sort!(unique(files))
end

function verify_external_lock_file(lock_path::AbstractString,
                                   lock_relative::AbstractString,
                                   worktree::AbstractString,
                                   required_paths,
                                   registered_digest::AbstractString)
    isfile(lock_path) || error("SPEED-S1 external SHA-256 lock is absent")
    entries = Pair{String,String}[]
    for line in split(chomp(read(lock_path, String)), '\n')
        found = match(r"^([0-9a-f]{64})  (.+)$", line)
        found === nothing && error("malformed external lock line: $line")
        push!(entries, found.captures[2] => found.captures[1])
    end
    length(unique(first.(entries))) == length(entries) || error("external lock repeats a path")
    Set(first.(entries)) == Set(String.(required_paths)) ||
        error("external lock path set differs from the registered set")
    lock_sha256 = sha_file(lock_path)
    occursin(r"^[0-9a-f]{64}$", registered_digest) ||
        error("$LOCK_DIGEST_ENV must carry the separately reviewed lock digest")
    registered_digest == lock_sha256 ||
        error("external lock digest differs from $LOCK_DIGEST_ENV")
    stdout = IOBuffer(); stderr = IOBuffer()
    command = Cmd(Cmd([TOOL_PATHS[5], "--strict", "-c", String(lock_relative)]);
        dir=String(worktree))
    process = run(pipeline(ignorestatus(command), stdout=stdout, stderr=stderr))
    output = String(take!(stdout)); errors = String(take!(stderr))
    success(process) || error("external SHA-256 check failed:\n$output$errors")
    isempty(errors) || error("external SHA-256 check wrote stderr:\n$errors")
    expected_output = join(("$(path): OK" for (path, _) in entries), '\n') * "\n"
    output == expected_output || error("external SHA-256 check output changed")
    (; entries=Dict(entries), entry_count=length(entries), output,
       output_sha256=bytes2hex(sha256(codeunits(output))), lock_sha256,
       registered_digest)
end

function verify_external_lock(prerequisites=verify_prerequisites())
    verify_external_lock_file(EXTERNAL_LOCK, EXTERNAL_LOCK_RELATIVE, WORKTREE,
        required_lock_paths(prerequisites), get(ENV, LOCK_DIGEST_ENV, ""))
end

function verify_exclusive_lock()
    get(ENV, LOCK_FD_ENV, "") == string(EXCLUSIVE_LOCK_FD) ||
        error("$LOCK_FD_ENV must name descriptor $EXCLUSIVE_LOCK_FD")
    descriptor = "/proc/self/fd/$EXCLUSIVE_LOCK_FD"
    ispath(descriptor) || error("exclusive-lock descriptor is not open")
    realpath(descriptor) == realpath(EXCLUSIVE_LOCK) ||
        error("descriptor $EXCLUSIVE_LOCK_FD does not name $EXCLUSIVE_LOCK")
    result = ccall(:flock, Cint, (Cint, Cint), EXCLUSIVE_LOCK_FD, 2 | 4)
    result == 0 || error("exclusive lock is not owned by this invocation")
    (; descriptor=EXCLUSIVE_LOCK_FD, target=realpath(descriptor), process_id=getpid())
end

function conflicting_processes(; process_table=nothing, current_pid::Integer=getpid())
    ps_tool = TOOL_PATHS[4]
    table = process_table === nothing ?
        read(`$ps_tool -eo pid=,ppid=,comm=,args=`, String) : String(process_table)
    processes = NamedTuple[]
    parents = Dict{Int,Int}()
    for line in split(table, '\n')
        stripped = strip(line)
        isempty(stripped) && continue
        fields = split(stripped; limit=4)
        length(fields) == 4 || continue
        pid = tryparse(Int, fields[1])
        ppid = tryparse(Int, fields[2])
        (pid === nothing || ppid === nothing) && continue
        parents[pid] = ppid
        push!(processes, (; pid, ppid, comm=fields[3], args=fields[4], row=stripped))
    end
    excluded = Set{Int}()
    cursor = Int(current_pid)
    while cursor > 0 && !(cursor in excluded)
        push!(excluded, cursor)
        cursor = get(parents, cursor, 0)
    end
    tex_commands = Set(("latexmk", "pdflatex", "xelatex", "lualatex", "tectonic",
                        "biber", "bibtex"))
    rows = String[]
    for process in processes
        process.pid in excluded && continue
        comm = lowercase(basename(process.comm))
        args = lowercase(process.args)
        tex = comm in tex_commands
        language_server = occursin("julialang.language-julia", args) ||
            occursin("languageserver", args)
        # Every non-language-server Julia process is conservatively scientific;
        # no command-name allowlist can silently miss a competing Julia job.
        scientific_julia = startswith(comm, "julia") && !language_server
        (tex || scientific_julia) && push!(rows, process.row)
    end
    rows
end

# BEGIN S1-002 PREDECESSOR PROVENANCE
function verify_previous_attempt()
    Set(keys(PREVIOUS_ATTEMPT_SHA256)) == Set(PREVIOUS_ATTEMPT_FILES) ||
        error("SPEED-S1-001 predecessor hash key set changed")
    observed = Dict{String,String}()
    for (name, expected) in PREVIOUS_ATTEMPT_SHA256
        path = joinpath(HERE, name)
        isfile(path) || error("frozen SPEED-S1-001 file is absent: $name")
        digest = sha_file(path)
        digest == expected || error("frozen SPEED-S1-001 file changed: $name")
        observed[name] = digest
    end
    (ispath(PREVIOUS_RESULT_ROOT) || islink(PREVIOUS_RESULT_ROOT)) &&
        error("SPEED-S1-001 result-root absence changed")
    ledger = read(LEDGER, String)
    ledger_sha256 = bytes2hex(sha256(codeunits(ledger)))
    ledger_sha256 == REGISTRATION_LEDGER_SHA256 ||
        error("route ledger changed after SPEED-S1-002 registration")
    heading = "### R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001"
    parts = split(ledger, heading; limit=2)
    length(parts) == 2 ||
        error("SPEED-S1-001 terminal ledger entry is absent")
    entry = first(split(parts[2], "\n### "; limit=2))
    occursin("Cmd(::Vector{Any})", entry) ||
        error("SPEED-S1-001 ledger entry no longer records the frozen Cmd failure")
    occursin("correction of the `Cmd` construction", entry) &&
        occursin("new explicitly approved and frozen attempt ID", entry) ||
        error("SPEED-S1-001 ledger entry no longer authorizes a new-ID correction")
    (; files=observed, result_root_absent=true, ledger_sha256,
       ledger_entry_present=true, failure_signature_present=true)
end
# END S1-002 PREDECESSOR PROVENANCE

function verify_worktree()
    realpath(pwd()) == realpath(WORKTREE) || error("runner must start from $WORKTREE")
    git("rev-parse", "HEAD") == EXPECTED_HEAD || error("wrong HEAD")
    git("branch", "--show-current") == BRANCH || error("wrong branch")
    isempty(git("status", "--porcelain", "--untracked-files=no")) ||
        error("tracked or staged worktree changes are not permitted")
    Set(readdir(HERE)) == Set(EXPECTED_CURRENT_ROUTEMAP_FILES) ||
        error("current_routemap file set differs from the registered file set")
    expected = Set(joinpath("experiments", "current_routemap", name)
                   for name in EXPECTED_CURRENT_ROUTEMAP_FILES)
    observed = Set(filter(!isempty,
        split(git("ls-files", "--others", "--exclude-standard"), '\n')))
    observed == expected || error("untracked worktree set differs from the registered set")
    true
end

function verify_environment()
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    realpath(Base.julia_cmd().exec[1]) == realpath(EXPECTED_JULIA_EXECUTABLE) ||
        error("wrong Julia executable")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    realpath(Base.active_project()) == realpath(joinpath(ENVIRONMENT, "Project.toml")) ||
        error("wrong Julia environment")
    sha_file(joinpath(ENVIRONMENT, "Project.toml")) == ENV_PROJECT_SHA256 ||
        error("environment Project.toml changed")
    sha_file(joinpath(ENVIRONMENT, "Manifest.toml")) == ENV_MANIFEST_SHA256 ||
        error("environment Manifest.toml changed")
    Threads.nthreads() == 1 || error("one Julia thread required")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    FFTW.get_num_threads() == 1 || error("one FFTW thread required")
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("wrong SONIQUE_ROOT")
    jadejcade_pathof = realpath(pathof(JadeJcade))
    runtime_root = realpath(dirname(dirname(jadejcade_pathof)))
    runtime_root == realpath(RUNTIME_WORKTREE) || error("JadeJcade loaded from another checkout")
    git_tool = TOOL_PATHS[3]
    runtime_head = readchomp(`$git_tool -C $RUNTIME_WORKTREE rev-parse HEAD`)
    runtime_head == EXPECTED_HEAD ||
        error("runtime JadeJcade checkout is at another HEAD")
    runtime_branch = readchomp(`$git_tool -C $RUNTIME_WORKTREE branch --show-current`)
    runtime_branch == RUNTIME_BRANCH || error("runtime JadeJcade checkout is on another branch")
    runtime_status = readchomp(`$git_tool -C $RUNTIME_WORKTREE status --porcelain --untracked-files=no`)
    isempty(runtime_status) ||
        error("tracked runtime JadeJcade files changed")
    for relative in runtime_source_files()
        sha_file(joinpath(RUNTIME_WORKTREE, relative)) == sha_file(joinpath(WORKTREE, relative)) ||
            error("runtime JadeJcade source differs from the registered worktree: $relative")
    end
    for (command, expected) in (("bash", TOOL_PATHS[1]), ("flock", TOOL_PATHS[2]),
                                ("git", TOOL_PATHS[3]), ("ps", TOOL_PATHS[4]),
                                ("sha256sum", TOOL_PATHS[5]))
        observed = Sys.which(command)
        observed === nothing && error("required tool is absent: $command")
        realpath(observed) == realpath(expected) || error("wrong $command executable")
    end
    sonique = R.require_sonique()
    readchomp(`$git_tool -C $sonique rev-parse HEAD`) == R.EXPECTED_SONIQUE_HEAD ||
        error("wrong Sonique HEAD")
    isempty(readchomp(`$git_tool -C $sonique status --porcelain --untracked-files=no`)) ||
        error("tracked Sonique files changed")
    for (relative, expected) in T.SONIQUE_RUNTIME_FILES
        sha_file(joinpath(sonique, relative)) == expected ||
            error("Sonique runtime source changed: $relative")
    end
    jadecore = joinpath(sonique, T.JADECORE_RELATIVE_ROOT)
    entrypoint = Base.find_package("JunaCore")
    entrypoint === nothing && error("JunaCore is absent from the environment")
    realpath(dirname(dirname(entrypoint))) == realpath(jadecore) ||
        error("loaded JunaCore differs from frozen Sonique JadeCore")
    for (relative, expected) in T.JADECORE_RUNTIME_FILES
        sha_file(joinpath(jadecore, relative)) == expected ||
            error("JadeCore runtime source changed: $relative")
    end
    (; runtime_jadejcade_path=runtime_root,
       runtime_jadejcade_branch=runtime_branch,
       runtime_jadejcade_head=runtime_head,
       runtime_jadejcade_tracked_clean=isempty(runtime_status),
       runtime_jadejcade_pathof=jadejcade_pathof,
       runtime_jadejcade_pathof_sha256=sha_file(jadejcade_pathof),
       tool_paths=collect(TOOL_PATHS))
end

function expected_source_archive_hashes()
    hashes = Dict{String,String}()
    for name in EXPECTED_CURRENT_ROUTEMAP_FILES
        path = joinpath(HERE, name)
        isfile(path) || error("registered source is absent: $path")
        hashes[joinpath("source", "current_routemap", name)] = sha_file(path)
    end
    for relative in runtime_source_files()
        source = joinpath(WORKTREE, relative)
        runtime = joinpath(RUNTIME_WORKTREE, relative)
        hashes[joinpath("source", "JadeJcade", relative)] = sha_file(source)
        hashes[joinpath("runtime", "JadeJcade", relative)] = sha_file(runtime)
    end
    eval_root = joinpath(EVAL_ROOT, "source")
    for path in eval_source_files()
        relative = relpath(path, eval_root)
        hashes[joinpath("source", "EVAL-001", relative)] = sha_file(path)
    end
    hashes
end

function source_archive_record(stage::AbstractString)
    hashes = Dict{String,String}()
    for prefix in (joinpath(stage, "source"), joinpath(stage, "runtime", "JadeJcade"))
        isdir(prefix) || error("source archive directory is absent: $prefix")
        for relative in all_files(prefix)
            path = joinpath(prefix, relative)
            isfile(path) && !islink(path) || error("source archive contains a non-regular file: $path")
            hashes[relpath(path, stage)] = sha_file(path)
        end
    end
    (; hashes, sha256=hash_map_sha256(hashes), file_count=length(hashes))
end

function verify_source_archive(stage::AbstractString, expected_sha256::AbstractString)
    observed = source_archive_record(stage)
    observed.sha256 == expected_sha256 || error("source archive changed at $stage")
    observed
end

function verify_previous_stage(root::AbstractString, stage_name::AbstractString;
                               current_lock_sha256::AbstractString="",
                               current_source_archive_sha256::AbstractString="")
    index = findfirst(==(stage_name), STAGES)
    index === nothing && error("unknown stage $stage_name")
    expected_prior = collect(STAGES[1:index-1])
    if index == 1
        (ispath(root) || islink(root)) && error("stage 1 requires the result root to be absent")
        return (; stage="none", path="", sha256="", completion=nothing)
    end
    isdir(root) || error("result root is absent before $stage_name")
    sort(readdir(root)) == sort(expected_prior) ||
        error("result root does not contain exactly the earlier stages")
    for earlier in expected_prior
        directory = joinpath(root, earlier)
        isdir(directory) || error("earlier stage is not a directory: $earlier")
        completion_path = joinpath(directory, "completion.toml")
        completion = TOML.parsefile(completion_path)
        completion["attempt_id"] == ATTEMPT_ID && completion["stage"] == earlier ||
            error("earlier completion identity changed: $earlier")
        completion["status"] == "complete" && completion["gate_passed"] === true ||
            error("earlier stage did not pass: $earlier")
        completion["next_stage_authorized"] == NEXT_STAGE[earlier] ||
            error("earlier completion authorizes another next stage: $earlier")
        verify_declared_outputs(directory, completion)
        earlier_index = findfirst(==(earlier), STAGES)
        expected_previous_stage = earlier_index == 1 ? "none" : STAGES[earlier_index - 1]
        expected_previous_path = earlier_index == 1 ? "" :
            joinpath(root, expected_previous_stage, "completion.toml")
        expected_previous_sha256 = earlier_index == 1 ? "" : sha_file(expected_previous_path)
        completion["previous_stage"] == expected_previous_stage ||
            error("completion chain names another previous stage: $earlier")
        completion["previous_completion_path"] == expected_previous_path ||
            error("completion chain path changed: $earlier")
        completion["previous_completion_sha256"] == expected_previous_sha256 ||
            error("completion chain digest changed: $earlier")
        manifest_path = joinpath(directory, "manifest.toml")
        manifest = TOML.parsefile(manifest_path)
        manifest["attempt_id"] == ATTEMPT_ID && manifest["stage"] == earlier ||
            error("earlier manifest identity changed: $earlier")
        manifest["previous_stage"] == expected_previous_stage &&
            manifest["previous_completion_path"] == expected_previous_path &&
            manifest["previous_completion_sha256"] == expected_previous_sha256 ||
            error("manifest completion chain changed: $earlier")
        if !isempty(current_lock_sha256)
            completion["external_lock_sha256"] == current_lock_sha256 ||
                error("external lock digest changed across stages: $earlier")
            manifest["external_sha256_lock"]["sha256"] == current_lock_sha256 ||
                error("manifest external lock digest changed: $earlier")
            archived_lock = joinpath(directory, "provenance", "lock", basename(EXTERNAL_LOCK))
            sha_file(archived_lock) == current_lock_sha256 ||
                error("archived external lock changed: $earlier")
        end
        if !isempty(current_source_archive_sha256)
            completion["source_archive_sha256"] == current_source_archive_sha256 ||
                error("source archive digest changed across stages: $earlier")
            manifest["source_archive_sha256"] == current_source_archive_sha256 ||
                error("manifest source archive digest changed: $earlier")
            verify_source_archive(directory, current_source_archive_sha256)
        end
        for record in (completion, manifest)
            haskey(record, "ledger_path") && record["ledger_path"] == LEDGER ||
                error("ledger path is absent or changed: $earlier")
            haskey(record, "ledger_sha256") &&
                occursin(r"^[0-9a-f]{64}$", record["ledger_sha256"]) ||
                error("ledger digest is absent or malformed: $earlier")
            # BEGIN S1-002 PREDECESSOR HANDOFF
            record["predecessor_attempt"] ==
                "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001" ||
                error("predecessor identity changed: $earlier")
            record["predecessor_result_root_absent"] === true ||
                error("predecessor root check changed: $earlier")
            record["predecessor_ledger_entry_present"] === true ||
                error("predecessor ledger-entry check changed: $earlier")
            record["predecessor_failure_signature_present"] === true ||
                error("predecessor failure signature changed: $earlier")
            record["predecessor_registration_ledger_sha256"] ==
                REGISTRATION_LEDGER_SHA256 ||
                error("predecessor registration ledger digest changed: $earlier")
            observed_predecessor = Dict{String,String}(string(k) => string(v)
                for (k, v) in record["predecessor_file_sha256"])
            observed_predecessor == PREVIOUS_ATTEMPT_SHA256 ||
                error("predecessor file identities changed: $earlier")
            # END S1-002 PREDECESSOR HANDOFF
        end
        manifest["ledger_path"] == completion["ledger_path"] &&
            manifest["ledger_sha256"] == completion["ledger_sha256"] ||
            error("same-stage ledger provenance differs: $earlier")
    end
    previous = expected_prior[end]
    path = joinpath(root, previous, "completion.toml")
    completion = TOML.parsefile(path)
    completion["next_stage_authorized"] == stage_name ||
        error("$previous does not authorize $stage_name")
    (; stage=previous, path, sha256=sha_file(path), completion)
end

function preflight(stage_name::AbstractString; root::AbstractString=RESULT_ROOT)
    stage_name in STAGES || error("unknown registered stage: $stage_name")
    realpath(abspath(PROGRAM_FILE)) == realpath(RUNNER) ||
        error("the registered runner must be PROGRAM_FILE")
    ARGS == [stage_name] || error("registered arguments are exactly [$stage_name]")
    environment = verify_environment(); verify_worktree()
    # BEGIN S1-002 PREDECESSOR PREFLIGHT
    predecessor = verify_previous_attempt()
    # END S1-002 PREDECESSOR PREFLIGHT
    inherited_lock = verify_exclusive_lock()
    conflicts = conflicting_processes()
    isempty(conflicts) || error("competing Julia or TeX/PDF process active: $(join(conflicts, "; "))")
    prerequisites = verify_prerequisites()
    external_lock = verify_external_lock(prerequisites)
    archive_hashes = expected_source_archive_hashes()
    source_archive_sha256 = hash_map_sha256(archive_hashes)
    previous = verify_previous_stage(root, stage_name;
        current_lock_sha256=external_lock.lock_sha256,
        current_source_archive_sha256=source_archive_sha256)
    target = joinpath(root, stage_name)
    (ispath(target) || islink(target)) && error("target stage already exists: $target")
    # BEGIN S1-002 PREDECESSOR PREFLIGHT
    result = (; stage_name, target, previous, prerequisites, predecessor, external_lock,
       inherited_lock, conflicts, environment,
       source_archive_sha256, source_archive_file_count=length(archive_hashes),
       ledger_path=LEDGER, ledger_sha256=predecessor.ledger_sha256)
    # END S1-002 PREDECESSOR PREFLIGHT
    result
end

# ------------------------------------------------------- equivalence machinery

@inline float_bits(x::Float64) = reinterpret(UInt64, x)
@inline bitwise_equal(a::Float64, b::Float64) = float_bits(a) == float_bits(b)
@inline bitwise_equal(a::ComplexF64, b::ComplexF64) =
    bitwise_equal(real(a), real(b)) && bitwise_equal(imag(a), imag(b))

@inline function ordered_bits(x::Float64)
    u = reinterpret(UInt64, x)
    (u >> 63) == 1 ? ~u : (u | 0x8000000000000000)
end

@inline function ulp_distance(a::Float64, b::Float64)
    isfinite(a) && isfinite(b) && signbit(a) == signbit(b) || return nothing
    ua, ub = ordered_bits(a), ordered_bits(b)
    ua >= ub ? ua - ub : ub - ua
end

function coordinate_ulp(a::ComplexF64, b::ComplexF64)
    distances = filter(!isnothing, (ulp_distance(real(a), real(b)),
                                    ulp_distance(imag(a), imag(b))))
    isempty(distances) ? nothing : maximum(distances)
end
coordinate_ulp(a::Float64, b::Float64) = ulp_distance(a, b)

function array_diagnostic(field::AbstractString, update::Integer, a, b)
    size(a) == size(b) || throw(IntegrityStop("$field shape differs at update $update"))
    finite = all(isfinite, a) && all(isfinite, b)
    finite || throw(IntegrityStop("$field is nonfinite at update $update"))
    differences = abs.(a .- b)
    maximum_absolute_difference = isempty(differences) ? 0.0 : maximum(differences)
    first_failed_index = findfirst(>(TOLERANCE), differences)
    maximum_index = isempty(differences) ? nothing : argmax(differences)
    first_mismatch = first_failed_index === nothing ? "none" :
        "$field[$first_failed_index]@update[$update]"
    worst_mismatch = first_failed_index === nothing ? "none" :
        "$field[$maximum_index]@update[$update]"
    denominator = max(1.0, norm(vec(a)))
    relative_two_norm_difference = norm(vec(a .- b)) / denominator
    bitwise_unequal_count = count(eachindex(a)) do index
        !bitwise_equal(a[index], b[index])
    end
    maximum_same_sign_ulp_distance = UInt64(0)
    same_sign_ulp_coordinates = 0
    for index in eachindex(a)
        distance = coordinate_ulp(a[index], b[index])
        distance === nothing && continue
        maximum_same_sign_ulp_distance = max(maximum_same_sign_ulp_distance, distance)
        same_sign_ulp_coordinates += 1
    end
    passed = maximum_absolute_difference <= TOLERANCE
    (; update=Int(update), field=String(field), finite, passed,
       length=length(a), bitwise_unequal_count, maximum_absolute_difference,
       relative_two_norm_difference,
       maximum_same_sign_ulp_distance=string(maximum_same_sign_ulp_distance),
       same_sign_ulp_coordinates, first_mismatch, worst_mismatch)
end

function state_diagnostics(update::Integer, reference, candidate)
    arrays = (("C", reference.C, candidate.C),
              ("b", reference.b, candidate.b),
              ("x", reference.x, candidate.x),
              ("q", reference.parity.q, candidate.parity.q),
              ("z", reference.parity.z, candidate.parity.z),
              ("dual", reference.parity.dual, candidate.parity.dual))
    rows = [array_diagnostic(name, update, a, b) for (name, a, b) in arrays]
    counters_equal = reference.steps == candidate.steps &&
        reference.parity.total_updates == candidate.parity.total_updates &&
        reference.parity.projection_calls == candidate.parity.projection_calls &&
        reference.parity.violated_facets == candidate.parity.violated_facets &&
        reference.parity.bisection_steps == candidate.parity.bisection_steps
    counters_equal || gate_stop("parity counters differ at update $update",
        "continuous-state", "state.parity.counters@update[$update]")
    if !all(row -> row.passed, rows)
        failed = filter(row -> !row.passed, rows)
        worst = failed[argmax(getfield.(failed, :maximum_absolute_difference))]
        throw(GateStop("continuous state tolerance failed at update $update",
            Dict{String,Any}(
                "mismatch_gate" => "continuous-state",
                "first_mismatch" => first(failed).first_mismatch,
                "worst_mismatch" => worst.worst_mismatch,
                "maximum_absolute_difference" => worst.maximum_absolute_difference,
                "continuous_tolerance" => TOLERANCE,
                "field_diagnostics" => [nt_dict(row) for row in rows])))
    end
    rows
end

mutable struct ValueComparison
    passed::Bool
    maximum_absolute_difference::Float64
    finite_float_pairs::Int
    exact_nonfloat_pairs::Int
    first_mismatch::String
    worst_mismatch::String
    mismatch_count::Int
    maximum_absolute_difference_path::String
end
ValueComparison() = ValueComparison(true, 0.0, 0, 0, "none", "none", 0, "none")

function note_mismatch!(record::ValueComparison, path::AbstractString;
                        difference=nothing)
    record.passed = false
    record.first_mismatch == "none" && (record.first_mismatch = String(path))
    record.mismatch_count += 1
    if difference === nothing
        record.worst_mismatch == "none" && (record.worst_mismatch = String(path))
    elseif record.worst_mismatch == "none" ||
           Float64(difference) >= record.maximum_absolute_difference
        record.worst_mismatch = String(path)
    end
end

function compare_value!(record::ValueComparison, a, b, path::AbstractString="root")
    if a isa AbstractFloat && b isa AbstractFloat
        if isfinite(a) && isfinite(b)
            difference = abs(Float64(a) - Float64(b))
            if difference >= record.maximum_absolute_difference
                record.maximum_absolute_difference = difference
                record.maximum_absolute_difference_path = String(path)
            end
            record.finite_float_pairs += 1
            difference <= TOLERANCE || note_mismatch!(record, path; difference)
        else
            isequal(a, b) || note_mismatch!(record, path)
        end
    elseif a isa Complex && b isa Complex
        if isfinite(a) && isfinite(b)
            difference = abs(ComplexF64(a) - ComplexF64(b))
            if difference >= record.maximum_absolute_difference
                record.maximum_absolute_difference = difference
                record.maximum_absolute_difference_path = String(path)
            end
            record.finite_float_pairs += 1
            difference <= TOLERANCE || note_mismatch!(record, path; difference)
        else
            isequal(a, b) || note_mismatch!(record, path)
        end
    elseif a isa NamedTuple && b isa NamedTuple
        keys(a) == keys(b) || (note_mismatch!(record, path * ".keys"); return record)
        for key in keys(a)
            compare_value!(record, getfield(a, key), getfield(b, key), path * "." * string(key))
        end
    elseif a isa AbstractDict && b isa AbstractDict
        Set(keys(a)) == Set(keys(b)) || (note_mismatch!(record, path * ".keys"); return record)
        for key in keys(a)
            compare_value!(record, a[key], b[key], path * "." * string(key))
        end
    elseif a isa AbstractArray && b isa AbstractArray
        size(a) == size(b) || (note_mismatch!(record, path * ".shape"); return record)
        for index in eachindex(a, b)
            compare_value!(record, a[index], b[index], path * "[$index]")
        end
    elseif a isa Tuple && b isa Tuple
        length(a) == length(b) || (note_mismatch!(record, path * ".length"); return record)
        for index in eachindex(a)
            compare_value!(record, a[index], b[index], path * "[$index]")
        end
    else
        record.exact_nonfloat_pairs += 1
        isequal(a, b) || note_mismatch!(record, path)
    end
    record
end

function update_certified(update)
    update.completed || return false
    update.numerical_status == :passed && update.bit_surrogate_monotonicity_passed &&
        update.bit_monotonicity_passed && update.channel_ran &&
        update.stationarity_passed && update.channel_monotonicity_passed &&
        update.consensus_ran
end

counter_value(counters, name::Symbol, fallback) =
    hasproperty(counters, name) ? getproperty(counters, name) : fallback

function validate_candidate_counters(counters, channel_blocks::Integer;
                                     audited::Bool)
    expected_builds = channel_blocks > 0 ? 1 : 0
    base_passed = counters.pattern_builds == expected_builds &&
        counters.symbolic_analyses == expected_builds &&
        counters.numeric_factorizations == channel_blocks &&
        counters.numeric_refills == max(channel_blocks - 1, 0) &&
        counters.pattern_mismatches == 0 && counters.pattern_fallbacks == 0 &&
        counters.postbuild_triplet_rebuilds == 0 &&
        counters.postbuild_sparse_rebuilds == 0 &&
        counters.postbuild_findnz_calls == 0 && counters.pattern_intact &&
        counter_value(counters, :symbolic_analysis_attempts, expected_builds) == expected_builds &&
        counter_value(counters, :symbolic_analysis_successes, expected_builds) == expected_builds &&
        counter_value(counters, :numeric_factorization_attempts, channel_blocks) == channel_blocks &&
        counter_value(counters, :numeric_factorization_successes, channel_blocks) == channel_blocks &&
        counter_value(counters, :linear_solve_attempts, channel_blocks) == channel_blocks &&
        counter_value(counters, :linear_solve_successes, channel_blocks) == channel_blocks &&
        !counter_value(counters, :poisoned, false)
    base_passed || return false
    audited ?
        (counters.system_audits == channel_blocks &&
         counters.audit_assemblies == channel_blocks && counters.system_audits_passed) :
        (counters.system_audits == 0 && counters.audit_assemblies == 0)
end

function with_decoder_audit(body::Function, modem, audit)
    modem.decoder_audit === nothing || error("candidate decoder audit is already active")
    modem.decoder_audit = audit
    try
        body()
    finally
        modem.decoder_audit = nothing
    end
end

function finish_result(problem, plan, config, state, traces, hard_word_history;
                       iterations::Int, accepted::Bool,
                       first_accepted_iteration, first_valid_iteration,
                       acceptance_checks::Int, numerical_status::Symbol,
                       numerical_reason::Symbol, numerical_failure_update,
                       termination_reason::Symbol, exception)
    word = JC.hard_word(problem, state)
    syndrome = JC.syndrome_weight(plan, word)
    known_bits_valid = all(word[problem.fixed] .== problem.fixed_bits[problem.fixed])
    last_consensus = nothing
    for update in Iterators.reverse(traces)
        if update.consensus_ran
            last_consensus = update
            break
        end
    end
    available = last_consensus !== nothing
    trace = (; algorithm=:majorized_jacobi_b_coupled_exact_C_parity_admm_pseudo_huber_temporal_prior,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        bit_block=:gershgorin_majorized_closed_form_jacobi,
        iterations_requested=iterations, iterations_run=state.steps,
        update_attempts=length(traces), persistent_parity_state=true,
        parity_state_initializations=1, exact_local_parity_projections=true,
        channel_solver=JT.active_prior(config.prior) ?
            :sparse_cholesky_weighted_normal_equations_coupled :
            :sparse_cholesky_weighted_normal_equations,
        conditional_channel_minimization=true,
        data_fit=:pseudo_huber_of_expected_residual_energy,
        half_quadratic_weights=:one_per_observation_recomputed_before_each_block,
        channel_prior=:cross_symbol_innovation_on_C,
        prior_gain=copy(config.prior.gain), prior_precision=copy(config.prior.precision),
        delta=config.robust.delta,
        expected_variance_weight=config.robust.jc.expected_variance_weight,
        channel_anchor_weight=config.robust.jc.channel_anchor_weight,
        channel_smoothness_weight=config.robust.jc.channel_smoothness_weight,
        beta=config.robust.jc.beta, rho=config.robust.jc.rho,
        channel_kkt_tolerance=TOLERANCE,
        nonincrease_relative_tolerance=TOLERANCE,
        crc_role=:post_update_acceptance_only, acceptance_checks,
        first_valid_iteration, final_consensus_available=available,
        final_consensus_update=available ? last_consensus.completed_update : nothing,
        final_primal_rms=available ? last_consensus.primal_rms : nothing,
        final_dual_rms=available ? last_consensus.dual_rms : nothing,
        final_integrality_rms=available ? last_consensus.integrality_rms : nothing,
        final_integrality_max=available ? last_consensus.integrality_max : nothing,
        final_maximum_abs_b_minus_z=available ? last_consensus.maximum_abs_b_minus_z : nothing,
        numerical_status, numerical_reason, numerical_failure_update,
        termination_reason, exception, decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status,
       numerical_reason, numerical_failure_update, termination_reason, trace,
       hard_word_history)
end

function candidate_initial_b(problem)
    initialized = R.candidate_initialization(problem; materialize_state=false)
    Float64.(initialized.b)
end

function lockstep_pair(case, plan, config; iterations::Int, acceptance::Bool,
                       audit_systems::Bool=true)
    problem = case.problem
    modem = case.candidate
    initial_b = candidate_initial_b(problem)
    reference_state = JC.initialize(problem, problem.C0, initial_b; plan)
    candidate_state = JC.initialize(problem, problem.C0, initial_b; plan)
    cache = S1.SolveCache()
    reference_audit = CORE._SolverDecoderAudit(strategy=:r3_temporal_speed_s1_reference)
    candidate_audit = CORE._SolverDecoderAudit(strategy=:r3_temporal_speed_s1_candidate)
    state_rows = NamedTuple[]
    append!(state_rows, state_diagnostics(0, reference_state, candidate_state))
    reference_updates = NamedTuple[]
    candidate_updates = NamedTuple[]
    reference_history = BitVector[]
    candidate_history = BitVector[]
    trace_rows = NamedTuple[]
    accepted_ref = false; accepted_cand = false
    first_accepted_ref = nothing; first_accepted_cand = nothing
    first_valid_ref = nothing; first_valid_cand = nothing
    checks_ref = 0; checks_cand = 0
    status_ref = :passed; status_cand = :passed
    reason_ref = :all_completed_updates_passed
    reason_cand = :all_completed_updates_passed
    failure_ref = nothing; failure_cand = nothing
    termination_ref = :iteration_budget_exhausted
    termination_cand = :iteration_budget_exhausted
    exception_ref = nothing; exception_cand = nothing

    accept_ref(word) = acceptance ? R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS) : false
    accept_cand(word) = acceptance ? R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS) : false

    for iteration in 1:iterations
        reference_update = with_decoder_audit(modem, reference_audit) do
            try
                RX.step!(problem, reference_state, plan; config,
                    channel_kkt_tolerance=TOLERANCE,
                    nonincrease_tolerance=TOLERANCE)
            catch err
                record = RX._exception_record(reference_state.steps + 1, err)
                exception_ref = record.exception
                record
            end
        end
        candidate_update = with_decoder_audit(modem, candidate_audit) do
            try
                S1.step!(problem, candidate_state, plan, cache; config,
                    channel_kkt_tolerance=TOLERANCE,
                    nonincrease_tolerance=TOLERANCE, audit_systems)
            catch err
                record = RX._exception_record(candidate_state.steps + 1, err)
                exception_cand = record.exception
                record
            end
        end
        push!(reference_updates, reference_update)
        push!(candidate_updates, candidate_update)
        comparison = compare_value!(ValueComparison(), reference_update, candidate_update,
            "update[$iteration]")
        push!(trace_rows, (; update=iteration, passed=comparison.passed,
            maximum_absolute_difference=comparison.maximum_absolute_difference,
            finite_float_pairs=comparison.finite_float_pairs,
            exact_nonfloat_pairs=comparison.exact_nonfloat_pairs,
            mismatch_count=comparison.mismatch_count,
            first_mismatch=comparison.first_mismatch,
            worst_mismatch=comparison.worst_mismatch,
            maximum_absolute_difference_path=
                comparison.maximum_absolute_difference_path))
        comparison.passed || throw(GateStop(
            "trace equivalence failed at $(comparison.first_mismatch)",
            Dict{String,Any}(
                "mismatch_gate" => "reference-candidate-trace",
                "update" => iteration,
                "first_mismatch" => comparison.first_mismatch,
                "worst_mismatch" => comparison.worst_mismatch,
                "mismatch_count" => comparison.mismatch_count,
                "maximum_absolute_difference" =>
                    comparison.maximum_absolute_difference,
                "maximum_absolute_difference_path" =>
                    comparison.maximum_absolute_difference_path,
                "continuous_tolerance" => TOLERANCE)))
        append!(state_rows, state_diagnostics(iteration, reference_state, candidate_state))

        reference_update.completed == candidate_update.completed ||
            gate_stop("completion flags differ at update $iteration",
                "exact-discrete-trajectory", "update[$iteration].completed")
        if !reference_update.completed
            status_ref = :failed; status_cand = :failed
            reason_ref = reference_update.numerical_reason
            reason_cand = candidate_update.numerical_reason
            failure_ref = iteration; failure_cand = iteration
            termination_ref = :numerical_failure; termination_cand = :numerical_failure
            accepted_ref = false; accepted_cand = false
            break
        end
        update_certified(reference_update) && update_certified(candidate_update) ||
            gate_stop("a completed update is not independently certified",
                "certificate", "update[$iteration].certificate")
        word_ref = JC.hard_word(problem, reference_state)
        word_cand = JC.hard_word(problem, candidate_state)
        word_ref == word_cand || gate_stop("hard words differ at update $iteration",
            "exact-discrete-trajectory", "hard_word[$iteration]")
        push!(reference_history, copy(word_ref)); push!(candidate_history, copy(word_cand))
        syndrome_ref = JC.syndrome_weight(plan, word_ref)
        syndrome_cand = JC.syndrome_weight(plan, word_cand)
        syndrome_ref == syndrome_cand || gate_stop("syndromes differ at update $iteration",
            "exact-discrete-trajectory", "syndrome[$iteration]")
        fixed_ref = all(word_ref[problem.fixed] .== problem.fixed_bits[problem.fixed])
        fixed_cand = all(word_cand[problem.fixed] .== problem.fixed_bits[problem.fixed])
        fixed_ref == fixed_cand || gate_stop(
            "fixed-bit validity differs at update $iteration",
            "exact-discrete-trajectory", "fixed_bits_valid[$iteration]")
        valid_ref = syndrome_ref == 0 && fixed_ref
        valid_cand = syndrome_cand == 0 && fixed_cand
        valid_ref == valid_cand || gate_stop("validity differs at update $iteration",
            "exact-discrete-trajectory", "valid_word[$iteration]")
        if valid_ref
            first_valid_ref === nothing && (first_valid_ref = iteration)
            first_valid_cand === nothing && (first_valid_cand = iteration)
            checks_ref += 1; checks_cand += 1
            accepted_ref = with_decoder_audit(modem, reference_audit) do
                Bool(accept_ref(word_ref))
            end
            accepted_cand = with_decoder_audit(modem, candidate_audit) do
                Bool(accept_cand(word_cand))
            end
            accepted_ref == accepted_cand ||
                gate_stop("CRC acceptance differs at update $iteration",
                    "exact-discrete-trajectory", "crc_acceptance[$iteration]")
        else
            accepted_ref = false; accepted_cand = false
        end
        if accepted_ref
            first_accepted_ref = iteration; first_accepted_cand = iteration
            termination_ref = :crc_accepted; termination_cand = :crc_accepted
            break
        end
    end

    reference = finish_result(problem, plan, config, reference_state,
        reference_updates, reference_history; iterations, accepted=accepted_ref,
        first_accepted_iteration=first_accepted_ref,
        first_valid_iteration=first_valid_ref, acceptance_checks=checks_ref,
        numerical_status=status_ref, numerical_reason=reason_ref,
        numerical_failure_update=failure_ref, termination_reason=termination_ref,
        exception=exception_ref)
    candidate = finish_result(problem, plan, config, candidate_state,
        candidate_updates, candidate_history; iterations, accepted=accepted_cand,
        first_accepted_iteration=first_accepted_cand,
        first_valid_iteration=first_valid_cand, acceptance_checks=checks_cand,
        numerical_status=status_cand, numerical_reason=reason_cand,
        numerical_failure_update=failure_cand, termination_reason=termination_cand,
        exception=exception_cand)
    final_comparison = compare_value!(ValueComparison(), reference.trace, candidate.trace, "trace")
    final_comparison.passed || throw(GateStop(
        "terminal trace equivalence failed at $(final_comparison.first_mismatch)",
        Dict{String,Any}(
            "mismatch_gate" => "terminal-reference-candidate-trace",
            "first_mismatch" => final_comparison.first_mismatch,
            "worst_mismatch" => final_comparison.worst_mismatch,
            "mismatch_count" => final_comparison.mismatch_count,
            "maximum_absolute_difference" =>
                final_comparison.maximum_absolute_difference,
            "maximum_absolute_difference_path" =>
                final_comparison.maximum_absolute_difference_path,
            "continuous_tolerance" => TOLERANCE)))
    reference.word == candidate.word || gate_stop("returned words differ",
        "exact-discrete-trajectory", "terminal.word")
    reference.syndrome == candidate.syndrome || gate_stop("terminal syndromes differ",
        "exact-discrete-trajectory", "terminal.syndrome")
    reference.known_bits_valid == candidate.known_bits_valid ||
        gate_stop("terminal fixed-bit validity differs",
            "exact-discrete-trajectory", "terminal.known_bits_valid")
    reference.accepted == candidate.accepted || gate_stop("terminal acceptance differs",
        "exact-discrete-trajectory", "terminal.accepted")
    reference.hard_word_history == candidate.hard_word_history ||
        gate_stop("hard-word trajectories differ",
            "exact-discrete-trajectory", "hard_word_history")
    reference_zero = R.audit_zero(reference_audit)
    candidate_zero = R.audit_zero(candidate_audit)
    reference_zero.zero && candidate_zero.zero ||
        throw(IntegrityStop("a paired arm invoked a forbidden decoder"))

    counters = S1.cache_record(cache)
    channel_blocks = count(update -> update.channel_ran, candidate_updates)
    expected_builds = channel_blocks > 0 ? 1 : 0
    counters.pattern_builds == expected_builds || throw(IntegrityStop("pattern-build count changed"))
    counters.symbolic_analyses == expected_builds || throw(IntegrityStop("symbolic-analysis count changed"))
    counters.numeric_factorizations == channel_blocks ||
        throw(IntegrityStop("numeric-factorization count changed"))
    counters.numeric_refills == max(channel_blocks - 1, 0) ||
        throw(IntegrityStop("numeric-refill count changed"))
    counters.pattern_mismatches == counters.pattern_fallbacks == 0 ||
        throw(IntegrityStop("the candidate used a pattern mismatch or fallback"))
    counters.postbuild_triplet_rebuilds == counters.postbuild_sparse_rebuilds ==
        counters.postbuild_findnz_calls == 0 ||
        throw(IntegrityStop("the candidate rebuilt sparse triplets after cache construction"))
    counter_value(counters, :symbolic_analysis_attempts, expected_builds) == expected_builds &&
        counter_value(counters, :symbolic_analysis_successes, expected_builds) == expected_builds &&
        counter_value(counters, :numeric_factorization_attempts, channel_blocks) == channel_blocks &&
        counter_value(counters, :numeric_factorization_successes, channel_blocks) == channel_blocks &&
        counter_value(counters, :linear_solve_attempts, channel_blocks) == channel_blocks &&
        counter_value(counters, :linear_solve_successes, channel_blocks) == channel_blocks &&
        !counter_value(counters, :poisoned, false) ||
        throw(IntegrityStop("candidate attempt/success counters failed"))
    audit_systems && begin
        counters.system_audits == channel_blocks ||
            throw(IntegrityStop("not every candidate channel block was audited"))
        if !(counters.audit_assemblies == channel_blocks && counters.system_audits_passed)
            failed = filter(record -> !record.passed, S1.audit_records(cache))
            first_record = isempty(failed) ? nothing : first(failed)
            field_order = (:dimensions_equal, :colptr_equal, :rowval_equal,
                :nzval_bitwise_equal, :rhs_bitwise_equal, :global_indices_equal,
                :offsets_equal, :symbol_counts_equal, :coupled_entries_equal,
                :permutation_equal, :finite)
            failed_fields = first_record === nothing ? String[] :
                [string(field) for field in field_order
                 if hasproperty(first_record, field) && !getproperty(first_record, field)]
            first_path = isempty(failed_fields) ? "system.audit_count" :
                "system.update[$(first_record.update)].$(first(failed_fields))"
            throw(GateStop("same-state coupled-system audit failed",
                Dict{String,Any}(
                    "mismatch_gate" => "same-state-coupled-system",
                    "first_mismatch" => first_path,
                    "worst_mismatch" => first_path,
                    "failed_fields" => failed_fields,
                    "failed_system_audits" => length(failed),
                    "system_audits" => length(S1.audit_records(cache)),
                    "system_nzval_exact_gate_passed" => all(
                        record.nzval_bitwise_equal for record in S1.audit_records(cache)),
                    "system_rhs_exact_gate_passed" => all(
                        record.rhs_bitwise_equal for record in S1.audit_records(cache)),
                    "system_permutation_exact_gate_passed" => all(
                        record.permutation_equal for record in S1.audit_records(cache)))))
        end
    end
    counters.pattern_intact || throw(IntegrityStop("cached CSC pattern changed"))

    (; reference, candidate, cache, counters, state_rows, trace_rows,
       system_rows=S1.audit_records(cache), reference_audit=reference_zero,
       candidate_audit=candidate_zero, channel_blocks,
       maximum_state_difference=maximum(row.maximum_absolute_difference for row in state_rows),
       maximum_trace_difference=maximum(row.maximum_absolute_difference for row in trace_rows))
end

function real_array_sha256(values)
    bytes2hex(sha256(reinterpret(UInt8, vec(Float64.(values)))))
end

function word_history_sha256(history)
    io = IOBuffer()
    for word in history
        write(io, UInt64(length(word))); write(io, UInt8.(word))
    end
    bytes2hex(sha256(take!(io)))
end

function decision_record(result)
    state = result.state
    Dict{String,Any}(
        "word_sha256" => R.word_sha256(result.word),
        "hard_word_history_sha256" => word_history_sha256(result.hard_word_history),
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "accepted" => result.accepted,
        "syndrome" => result.syndrome,
        "known_bits_valid" => result.known_bits_valid,
        "numerical_status" => string(result.numerical_status),
        "numerical_reason" => string(result.numerical_reason),
        "numerical_failure_update" => something(result.numerical_failure_update, -1),
        "termination_reason" => string(result.termination_reason),
        "acceptance_checks" => result.trace.acceptance_checks,
        "first_valid_iteration" => something(result.trace.first_valid_iteration, -1),
        "first_accepted_iteration" => something(result.trace.first_accepted_iteration, -1),
        "state_steps" => state.steps,
        "parity_total_updates" => state.parity.total_updates,
        "parity_projection_calls" => state.parity.projection_calls,
        "parity_violated_facets" => state.parity.violated_facets,
        "parity_bisection_steps" => state.parity.bisection_steps,
    )
end

function state_record(result)
    state = result.state
    merge(decision_record(result), Dict{String,Any}(
        "state_C_sha256" => T.complex_array_sha256(state.C),
        "state_b_sha256" => real_array_sha256(state.b),
        "state_x_sha256" => real_array_sha256(state.x),
        "state_q_sha256" => real_array_sha256(state.parity.q),
        "state_z_sha256" => real_array_sha256(state.parity.z),
        "state_dual_sha256" => real_array_sha256(state.parity.dual),
    ))
end

function scientific_counters(counters)
    excluded = Set((:audit_assemblies, :system_audits, :system_audits_passed,
                    :solve_claimed))
    names = Tuple(name for name in propertynames(counters) if !(name in excluded))
    NamedTuple{names}(Tuple(getproperty(counters, name) for name in names))
end

function terminal_expected(result; counters=nothing)
    state = result.state
    (; decision=decision_record(result), word=copy(result.word),
       hard_word_history=copy.(result.hard_word_history), trace=result.trace,
       state=(; C=copy(state.C), b=copy(state.b), x=copy(state.x),
           parity=(; q=copy(state.parity.q), z=copy(state.parity.z),
               dual=copy(state.parity.dual),
               total_updates=state.parity.total_updates,
               projection_calls=state.parity.projection_calls,
               violated_facets=state.parity.violated_facets,
               bisection_steps=state.parity.bisection_steps),
           steps=state.steps),
       scientific_counters=counters === nothing ? nothing : scientific_counters(counters))
end

function _install_eval_archive_module_alias!()
    if isdefined(Main, :TEMPORALRXEVAL001Runner)
        getfield(Main, :TEMPORALRXEVAL001Runner) === EVAL || error(
            "Main.TEMPORALRXEVAL001Runner names a different module")
    else
        Core.eval(Main, :(const TEMPORALRXEVAL001Runner = $EVAL))
    end
    nothing
end

function verified_candidate_archive(root::AbstractString, relative::AbstractString,
                                    completion; expected_sha256=nothing)
    declared = Dict{String,String}(string(k) => string(v)
        for (k, v) in completion["output_sha256"])
    haskey(declared, relative) || error("candidate archive is not declared: $relative")
    path = joinpath(root, relative)
    digest = sha_file(path)
    digest == declared[relative] || error("candidate archive digest changed: $relative")
    expected_sha256 === nothing || digest == expected_sha256 || error(
        "candidate archive differs from the frozen digest: $relative")
    _install_eval_archive_module_alias!()
    (; value=open(deserialize, path), path, sha256=digest,
       declared_sha256=declared[relative], verified=true)
end

function _archive_state_pairs(archived, result)
    observed = result.state
    if hasproperty(archived, :state)
        expected = archived.state
        return [("C", expected.C, observed.C),
                ("b", expected.b, observed.b),
                ("x", expected.x, observed.x),
                ("q", expected.parity.q, observed.parity.q),
                ("z", expected.parity.z, observed.parity.z),
                ("dual", expected.parity.dual, observed.parity.dual)]
    end
    # The older Red-4 archive predates serialization of x and q.  Compare every
    # state coordinate it actually stores; do not invent missing archive data.
    [("C", archived.C, observed.C),
     ("b", archived.b, observed.b),
     ("z", archived.z, observed.parity.z),
     ("dual", archived.dual, observed.parity.dual)]
end

function _state_counter_comparison(archived, result)
    hasproperty(archived, :state) || return (; passed=true,
        first_mismatch="none", fields_compared=String[])
    expected = archived.state
    observed = result.state
    pairs = (("steps", expected.steps, observed.steps),
             ("parity.total_updates", expected.parity.total_updates,
                 observed.parity.total_updates),
             ("parity.projection_calls", expected.parity.projection_calls,
                 observed.parity.projection_calls),
             ("parity.violated_facets", expected.parity.violated_facets,
                 observed.parity.violated_facets),
             ("parity.bisection_steps", expected.parity.bisection_steps,
                 observed.parity.bisection_steps))
    mismatch = findfirst(pair -> !isequal(pair[2], pair[3]), pairs)
    (; passed=mismatch === nothing,
       first_mismatch=mismatch === nothing ? "none" : "archive.state.$(pairs[mismatch][1])",
       fields_compared=[pair[1] for pair in pairs])
end

function archive_result_reproduction(label::AbstractString, archived, result)
    word_equal = isequal(archived.word, result.word)
    history_equal = isequal(archived.hard_word_history, result.hard_word_history)
    trace = compare_value!(ValueComparison(), archived.trace, result.trace,
        "archive.$label.trace")
    state_rows = [array_diagnostic(name, -1, expected, observed)
                  for (name, expected, observed) in _archive_state_pairs(archived, result)]
    state_passed = all(row -> row.passed, state_rows)
    counters = _state_counter_comparison(archived, result)
    archived_audit_zero = hasproperty(archived, :audit) &&
        hasproperty(archived.audit, :zero) && archived.audit.zero === true
    passed = word_equal && history_equal && trace.passed && state_passed &&
        counters.passed && archived_audit_zero

    mismatch_paths = String[]
    word_equal || push!(mismatch_paths, "archive.$label.word")
    history_equal || push!(mismatch_paths, "archive.$label.hard_word_history")
    trace.passed || push!(mismatch_paths, trace.first_mismatch)
    append!(mismatch_paths, [row.first_mismatch for row in state_rows if !row.passed])
    counters.passed || push!(mismatch_paths, counters.first_mismatch)
    archived_audit_zero || push!(mismatch_paths, "archive.$label.audit.zero")

    continuous = [(row.maximum_absolute_difference, row.worst_mismatch)
                  for row in state_rows if !row.passed]
    trace.passed || push!(continuous,
        (trace.maximum_absolute_difference, trace.worst_mismatch))
    worst = isempty(continuous) ?
        (0.0, isempty(mismatch_paths) ? "none" : first(mismatch_paths)) :
        continuous[argmax(first.(continuous))]
    (; passed, full_reproduction_passed=passed,
       complete_discrete_decisions_equal=word_equal && history_equal &&
           trace.passed && counters.passed,
       returned_word_equal=word_equal, hard_word_history_equal=history_equal,
       full_trace_passed=trace.passed,
       trace_first_mismatch=trace.first_mismatch,
       trace_worst_mismatch=trace.worst_mismatch,
       trace_mismatch_count=trace.mismatch_count,
       trace_maximum_absolute_difference=trace.maximum_absolute_difference,
       trace_maximum_absolute_difference_path=trace.maximum_absolute_difference_path,
       full_stored_state_passed=state_passed && counters.passed,
       stored_state_fields_compared=[row.field for row in state_rows],
       state_diagnostics=state_rows,
       state_counter_fields_compared=counters.fields_compared,
       state_counters_equal=counters.passed,
       archived_forbidden_call_audit_zero=archived_audit_zero,
       first_mismatch=isempty(mismatch_paths) ? "none" : first(mismatch_paths),
       worst_mismatch=worst[2],
       maximum_absolute_difference=worst[1],
       continuous_tolerance=TOLERANCE)
end

function generated_archive_reproduction(result)
    expected = TOML.parsefile(joinpath(PROFILE_ROOT, "generated", "fingerprint.toml"))
    observed = PROFILE.result_fingerprint(result)
    observed == expected || throw(IntegrityStop("generated reference fingerprint changed"))
    (; passed=true, full_reproduction_passed=true,
       first_mismatch="none", worst_mismatch="none",
       maximum_absolute_difference=0.0,
       expected_sha256=sha_file(joinpath(PROFILE_ROOT, "generated", "fingerprint.toml")))
end

function red4_archive_reproduction(result)
    completion = TOML.parsefile(joinpath(RED4_STAGE, "completion.toml"))
    verified = verified_candidate_archive(RED4_STAGE, "candidate.bin", completion;
        expected_sha256=RED4_CANDIDATE_SHA256)
    archived = verified.value
    expected = PROFILE.archive_fingerprint(archived, completion)
    observed = PROFILE.result_fingerprint(result)
    full = archive_result_reproduction("red4", archived, result)
    fingerprint_equal = observed == expected
    accepted_at_37 = result.trace.iterations_run == RED4_EXPECTED_UPDATES && result.accepted
    truth_equal = R.word_sha256(result.word) == completion["case"]["truth_word_sha256"]
    passed = full.passed && fingerprint_equal && accepted_at_37 && truth_equal
    first_mismatch = !full.passed ? full.first_mismatch :
        !fingerprint_equal ? "archive.red4.registered_fingerprint" :
        !accepted_at_37 ? "archive.red4.accepted_at_update_37" :
        !truth_equal ? "archive.red4.transmitted_word" : "none"
    (; passed, full_reproduction_passed=passed,
       candidate_bin_verified=verified.verified,
       candidate_sha256=verified.sha256,
       completion_sha256=RED4_COMPLETION_SHA256,
       registered_fingerprint_equal=fingerprint_equal,
       accepted_at_update_37=accepted_at_37,
       transmitted_word_equal=truth_equal,
       complete_discrete_decisions_equal=full.complete_discrete_decisions_equal,
       returned_word_equal=full.returned_word_equal,
       hard_word_history_equal=full.hard_word_history_equal,
       full_trace_passed=full.full_trace_passed,
       full_stored_state_passed=full.full_stored_state_passed,
       trace_first_mismatch=full.trace_first_mismatch,
       trace_worst_mismatch=full.trace_worst_mismatch,
       trace_mismatch_count=full.trace_mismatch_count,
       trace_maximum_absolute_difference=full.trace_maximum_absolute_difference,
       stored_state_fields_compared=full.stored_state_fields_compared,
       state_diagnostics=full.state_diagnostics,
       state_counter_fields_compared=full.state_counter_fields_compared,
       state_counters_equal=full.state_counters_equal,
       archived_forbidden_call_audit_zero=full.archived_forbidden_call_audit_zero,
       first_mismatch,
       worst_mismatch=full.passed ? first_mismatch : full.worst_mismatch,
       maximum_absolute_difference=full.maximum_absolute_difference,
       continuous_tolerance=TOLERANCE)
end

function eval_archive_reproduction(case_id::AbstractString, result)
    directory = joinpath(EVAL_ROOT, "cases", case_id)
    root_completion = TOML.parsefile(joinpath(EVAL_ROOT, "completion.toml"))
    relative = joinpath("cases", case_id, "candidate.bin")
    verified = verified_candidate_archive(EVAL_ROOT, relative, root_completion)
    full = archive_result_reproduction(case_id, verified.value, result)
    candidate = TOML.parsefile(joinpath(directory, "candidate.toml"))
    observed = state_record(result)
    mappings = Dict(
        "word_sha256" => "returned_word_sha256",
        "updates" => "updates", "update_attempts" => "update_attempts",
        "accepted" => "accepted", "syndrome" => "syndrome",
        "known_bits_valid" => "known_bits_valid",
        "numerical_status" => "numerical_status",
        "numerical_reason" => "numerical_reason",
        "termination_reason" => "termination_reason",
        "state_steps" => "state_steps",
        "parity_total_updates" => "parity_total_updates",
        "parity_projection_calls" => "parity_projection_calls",
        "parity_violated_facets" => "parity_violated_facets",
        "parity_bisection_steps" => "parity_bisection_steps",
        "state_C_sha256" => "state_C_sha256", "state_b_sha256" => "state_b_sha256",
        "state_x_sha256" => "state_x_sha256", "state_q_sha256" => "state_q_sha256",
        "state_z_sha256" => "state_z_sha256", "state_dual_sha256" => "state_dual_sha256",
    )
    toml_mismatches = [ours for (ours, archived) in mappings
                       if observed[ours] != candidate[archived]]
    passed = full.passed && isempty(toml_mismatches)
    first_mismatch = !full.passed ? full.first_mismatch :
        isempty(toml_mismatches) ? "none" :
        "archive.$case_id.candidate.toml.$(first(toml_mismatches))"
    (; passed, full_reproduction_passed=passed,
       candidate_bin_verified=verified.verified,
       candidate_toml_sha256=sha_file(joinpath(directory, "candidate.toml")),
       candidate_bin_sha256=verified.sha256,
       candidate_toml_discrete_and_state_hashes_equal=isempty(toml_mismatches),
       candidate_toml_mismatches=toml_mismatches,
       complete_discrete_decisions_equal=full.complete_discrete_decisions_equal,
       returned_word_equal=full.returned_word_equal,
       hard_word_history_equal=full.hard_word_history_equal,
       full_trace_passed=full.full_trace_passed,
       full_stored_state_passed=full.full_stored_state_passed,
       trace_first_mismatch=full.trace_first_mismatch,
       trace_worst_mismatch=full.trace_worst_mismatch,
       trace_mismatch_count=full.trace_mismatch_count,
       trace_maximum_absolute_difference=full.trace_maximum_absolute_difference,
       stored_state_fields_compared=full.stored_state_fields_compared,
       state_diagnostics=full.state_diagnostics,
       state_counter_fields_compared=full.state_counter_fields_compared,
       state_counters_equal=full.state_counters_equal,
       archived_forbidden_call_audit_zero=full.archived_forbidden_call_audit_zero,
       first_mismatch,
       worst_mismatch=full.passed ? first_mismatch : full.worst_mismatch,
       maximum_absolute_difference=full.maximum_absolute_difference,
       continuous_tolerance=TOLERANCE)
end

function write_rows(path::AbstractString, rows)
    isempty(rows) && return open(path, "w") do io
        println(io)
    end
    names = propertynames(first(rows))
    cell(value) = begin
        text = string(value)
        occursin(r"[,\"\n]", text) ? "\"" * replace(text, "\"" => "\"\"") * "\"" : text
    end
    open(path, "w") do io
        println(io, join(string.(names), ','))
        for row in rows
            println(io, join((cell(getproperty(row, name)) for name in names), ','))
        end
    end
end

function nt_dict(value::NamedTuple)
    Dict(string(key) => toml_value(getfield(value, key)) for key in keys(value))
end
toml_value(value::NamedTuple) = nt_dict(value)
toml_value(value::AbstractVector{<:NamedTuple}) = [nt_dict(item) for item in value]
toml_value(value::Symbol) = string(value)
toml_value(value) = value

function equivalence_case(directory::AbstractString, case_id::AbstractString, case;
                          iterations::Int, acceptance::Bool,
                          archive_check::Function)
    mkpath(directory)
    plan = JC.prepare(case.problem)
    registered = T.registered_prior(case.problem, case.noise_power)
    paired = lockstep_pair(case, plan, registered.config; iterations, acceptance,
        audit_systems=true)
    archive = archive_check(paired.reference)
    paired.reference.word == paired.candidate.word ||
        throw(IntegrityStop("$case_id returned words differ"))
    reference_record = state_record(paired.reference)
    candidate_record = state_record(paired.candidate)
    reference_expected_path = joinpath(directory, "reference-expected.bin")
    candidate_expected_path = joinpath(directory, "candidate-expected.bin")
    open(io -> serialize(io, terminal_expected(paired.reference)),
        reference_expected_path, "w")
    open(io -> serialize(io, terminal_expected(paired.candidate;
        counters=paired.counters)), candidate_expected_path, "w")
    write_rows(joinpath(directory, "state-diagnostics.csv"), paired.state_rows)
    write_rows(joinpath(directory, "trace-diagnostics.csv"), paired.trace_rows)
    write_rows(joinpath(directory, "system-audits.csv"), paired.system_rows)
    archive_record = nt_dict(archive)
    write_toml(joinpath(directory, "archive-reproduction.toml"), archive_record)
    system_nzval_exact = all(row -> row.nzval_bitwise_equal, paired.system_rows)
    system_rhs_exact = all(row -> row.rhs_bitwise_equal, paired.system_rows)
    system_permutation_exact = all(row -> row.permutation_equal, paired.system_rows)
    summary = Dict{String,Any}(
        "case_id" => case_id,
        "iterations_requested" => iterations,
        "acceptance_enabled" => acceptance,
        "reference_archive_reproduced" => archive.passed,
        "archive_full_reproduction_gate_passed" => archive.full_reproduction_passed,
        "archive_first_mismatch" => archive.first_mismatch,
        "archive_worst_mismatch" => archive.worst_mismatch,
        "archive_maximum_absolute_difference" => archive.maximum_absolute_difference,
        "archive" => archive_record,
        "reference" => reference_record,
        "candidate" => candidate_record,
        "reference_decision" => decision_record(paired.reference),
        "candidate_decision" => decision_record(paired.candidate),
        "reference_expected_sha256" => sha_file(reference_expected_path),
        "candidate_expected_sha256" => sha_file(candidate_expected_path),
        "exact_discrete_trajectory_passed" => true,
        "continuous_trajectory_passed" => true,
        "continuous_tolerance" => TOLERANCE,
        "maximum_state_absolute_difference" => paired.maximum_state_difference,
        "maximum_trace_absolute_difference" => paired.maximum_trace_difference,
        "system_exact_gate_passed" => all(row -> row.passed, paired.system_rows),
        "system_nzval_exact_gate_passed" => system_nzval_exact,
        "system_rhs_exact_gate_passed" => system_rhs_exact,
        "system_permutation_exact_gate_passed" => system_permutation_exact,
        "system_audits" => length(paired.system_rows),
        "implementation_counters_passed" => true,
        "cache_counters" => nt_dict(paired.counters),
        "reference_forbidden_call_audit_zero" => paired.reference_audit.zero,
        "candidate_forbidden_call_audit_zero" => paired.candidate_audit.zero,
        "certificates_passed" => all(update_certified, paired.reference.trace.updates) &&
            all(update_certified, paired.candidate.trace.updates),
        "state_diagnostic_rows" => length(paired.state_rows),
        "trace_diagnostic_rows" => length(paired.trace_rows),
    )
    summary["full_reproduction_gate_passed"] =
        summary["archive_full_reproduction_gate_passed"] &&
        summary["exact_discrete_trajectory_passed"] &&
        summary["continuous_trajectory_passed"] &&
        summary["system_exact_gate_passed"] &&
        summary["system_nzval_exact_gate_passed"] &&
        summary["system_rhs_exact_gate_passed"] &&
        summary["system_permutation_exact_gate_passed"] &&
        summary["implementation_counters_passed"] &&
        summary["certificates_passed"] &&
        summary["reference_forbidden_call_audit_zero"] &&
        summary["candidate_forbidden_call_audit_zero"]
    write_toml(joinpath(directory, "equivalence.toml"), summary)
    if !archive.passed
        throw(GateStop("$case_id did not reproduce its verified candidate.bin archive",
            Dict{String,Any}(
                "mismatch_gate" => "archive-full-reproduction",
                "case_id" => case_id,
                "first_mismatch" => archive.first_mismatch,
                "worst_mismatch" => archive.worst_mismatch,
                "maximum_absolute_difference" => archive.maximum_absolute_difference,
                "continuous_tolerance" => TOLERANCE,
                "archive_full_reproduction_gate_passed" => false,
                "archive_reproduction_path" =>
                    joinpath(directory, "archive-reproduction.toml"),
                "equivalence_record_path" =>
                    joinpath(directory, "equivalence.toml"))))
    end
    summary
end

function aggregate_equivalence(summaries)
    case_count = length(summaries)
    case_count > 0 || error("an equivalence stage requires at least one case")
    case_unique = length(unique(summary["case_id"] for summary in summaries)) == case_count
    Dict{String,Any}(
        "case_count" => case_count,
        "case_order" => [summary["case_id"] for summary in summaries],
        "case_order_unique" => case_unique,
        "case_unique" => case_unique,
        "reference_archive_reproduction_passed" =>
            all(summary["reference_archive_reproduced"] for summary in summaries),
        "archive_full_reproduction_gate_passed" =>
            all(summary["archive_full_reproduction_gate_passed"] for summary in summaries),
        "exact_discrete_trajectory_passed" =>
            all(summary["exact_discrete_trajectory_passed"] for summary in summaries),
        "continuous_trajectory_passed" =>
            all(summary["continuous_trajectory_passed"] for summary in summaries),
        "continuous_tolerance" => TOLERANCE,
        "maximum_state_absolute_difference" =>
            maximum(summary["maximum_state_absolute_difference"] for summary in summaries),
        "maximum_trace_absolute_difference" =>
            maximum(summary["maximum_trace_absolute_difference"] for summary in summaries),
        "system_exact_gate_passed" => all(summary["system_exact_gate_passed"] for summary in summaries),
        "system_nzval_exact_gate_passed" =>
            all(summary["system_nzval_exact_gate_passed"] for summary in summaries),
        "system_rhs_exact_gate_passed" =>
            all(summary["system_rhs_exact_gate_passed"] for summary in summaries),
        "system_permutation_exact_gate_passed" =>
            all(summary["system_permutation_exact_gate_passed"] for summary in summaries),
        "system_audits" => sum(summary["system_audits"] for summary in summaries),
        "implementation_counters_passed" =>
            all(summary["implementation_counters_passed"] for summary in summaries),
        "certificates_passed" => all(summary["certificates_passed"] for summary in summaries),
        "forbidden_call_audits_zero" => all(
            summary["reference_forbidden_call_audit_zero"] &&
            summary["candidate_forbidden_call_audit_zero"] for summary in summaries),
        "full_reproduction_gate_passed" =>
            case_unique && all(summary["full_reproduction_gate_passed"] for summary in summaries),
    )
end

# ----------------------------------------------------------- stage persistence

function archive_sources(stage::AbstractString, provenance)
    source_root = joinpath(stage, "source", "current_routemap")
    mkpath(source_root)
    sources = Dict{String,String}()
    for name in EXPECTED_CURRENT_ROUTEMAP_FILES
        source = joinpath(HERE, name)
        target = joinpath(source_root, name)
        cp(source, target)
        sha_file(target) == sha_file(source) || error("source archive changed: $name")
        sources[name] = sha_file(source)
    end
    jadejcade_source = joinpath(stage, "source", "JadeJcade")
    runtime_archive = joinpath(stage, "runtime", "JadeJcade")
    for relative in runtime_source_files()
        source = joinpath(WORKTREE, relative)
        target = joinpath(jadejcade_source, relative)
        mkpath(dirname(target)); cp(source, target)
        runtime_source = joinpath(RUNTIME_WORKTREE, relative)
        runtime_target = joinpath(runtime_archive, relative)
        mkpath(dirname(runtime_target)); cp(runtime_source, runtime_target)
        sha_file(target) == sha_file(runtime_target) == sha_file(source) ||
            error("archived/runtime JadeJcade source mismatch: $relative")
        sources[joinpath("JadeJcade", relative)] = sha_file(source)
    end
    eval_source_root = joinpath(EVAL_ROOT, "source")
    for source in eval_source_files()
        relative = relpath(source, eval_source_root)
        target = joinpath(stage, "source", "EVAL-001", relative)
        mkpath(dirname(target)); cp(source, target)
        sha_file(target) == sha_file(source) ||
            error("archived EVAL-001 execution source changed: $relative")
        sources[joinpath("EVAL-001", relative)] = sha_file(source)
    end
    environment = joinpath(stage, "environment")
    mkpath(environment)
    for name in ("Project.toml", "Manifest.toml")
        cp(joinpath(ENVIRONMENT, name), joinpath(environment, name))
    end
    prerequisites = joinpath(stage, "provenance", "prerequisites")
    mkpath(prerequisites)
    records = (
        ("profile002-completion.toml", joinpath(PROFILE_ROOT, "completion.toml")),
        ("profile002-manifest.toml", joinpath(PROFILE_ROOT, "manifest.toml")),
        ("eval001-completion.toml", joinpath(EVAL_ROOT, "completion.toml")),
        ("eval001-manifest.toml", joinpath(EVAL_ROOT, "manifest.toml")),
        ("eval001-cases.toml", EVAL_CASE_MANIFEST),
        ("red4-completion.toml", joinpath(RED4_STAGE, "completion.toml")),
        ("red4-manifest.toml", joinpath(RED4_STAGE, "manifest.toml")),
    )
    for (name, source) in records
        cp(source, joinpath(prerequisites, name))
    end
    lock_directory = joinpath(stage, "provenance", "lock")
    mkpath(lock_directory)
    cp(EXTERNAL_LOCK, joinpath(lock_directory, basename(EXTERNAL_LOCK)))
    open(joinpath(lock_directory, "sha256sum-check.txt"), "w") do io
        write(io, provenance.external_lock.output)
    end
    archive = verify_source_archive(stage, provenance.source_archive_sha256)
    archive.file_count == provenance.source_archive_file_count ||
        error("source archive file count changed")
    sources
end

function manifest_record(stage_name, provenance, sources, started)
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "stage" => stage_name,
        "status" => "running",
        "started_utc" => started,
        "worktree" => WORKTREE,
        "branch" => BRANCH,
        "head" => EXPECTED_HEAD,
        "runtime_jadejcade_path" => provenance.environment.runtime_jadejcade_path,
        "runtime_jadejcade_branch" => provenance.environment.runtime_jadejcade_branch,
        "runtime_jadejcade_head" => provenance.environment.runtime_jadejcade_head,
        "runtime_jadejcade_tracked_clean" =>
            provenance.environment.runtime_jadejcade_tracked_clean,
        "runtime_jadejcade_pathof" => provenance.environment.runtime_jadejcade_pathof,
        "runtime_jadejcade_pathof_sha256" =>
            provenance.environment.runtime_jadejcade_pathof_sha256,
        "tool_paths" => provenance.environment.tool_paths,
        "julia" => string(VERSION),
        "julia_executable" => realpath(Base.julia_cmd().exec[1]),
        "environment" => ENVIRONMENT,
        "environment_project_sha256" => ENV_PROJECT_SHA256,
        "environment_manifest_sha256" => ENV_MANIFEST_SHA256,
        "threads" => Dict("julia" => Threads.nthreads(), "blas" => BLAS.get_num_threads(),
                          "fftw" => FFTW.get_num_threads()),
        "exclusive_lock" => Dict("path" => EXCLUSIVE_LOCK,
            "descriptor" => provenance.inherited_lock.descriptor,
            "process_id" => provenance.inherited_lock.process_id),
        "external_sha256_lock" => Dict("sha256" => provenance.external_lock.lock_sha256,
            "entry_count" => provenance.external_lock.entry_count,
            "check_output_sha256" => provenance.external_lock.output_sha256),
        "external_lock_sha256" => provenance.external_lock.lock_sha256,
        "previous_stage" => provenance.previous.stage,
        "previous_completion_path" => provenance.previous.path,
        "previous_completion_sha256" => provenance.previous.sha256,
        "source_archive_path" => "source",
        "runtime_source_archive_path" => joinpath("runtime", "JadeJcade"),
        "source_archive_sha256" => provenance.source_archive_sha256,
        "source_archive_file_count" => provenance.source_archive_file_count,
        "ledger_path" => provenance.ledger_path,
        "ledger_sha256" => provenance.ledger_sha256,
        # BEGIN S1-002 PREDECESSOR RECORD
        "predecessor_attempt" => "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001",
        "predecessor_result_root_absent" => provenance.predecessor.result_root_absent,
        "predecessor_ledger_entry_present" =>
            provenance.predecessor.ledger_entry_present,
        "predecessor_failure_signature_present" =>
            provenance.predecessor.failure_signature_present,
        "predecessor_registration_ledger_sha256" =>
            provenance.predecessor.ledger_sha256,
        "predecessor_file_sha256" => provenance.predecessor.files,
        # END S1-002 PREDECESSOR RECORD
        "profile002_completion_sha256" => PROFILE_COMPLETION_SHA256,
        "eval001_completion_sha256" => EVAL_COMPLETION_SHA256,
        "red4_completion_sha256" => RED4_COMPLETION_SHA256,
        "eval001_case_manifest_sha256" => EVAL_CASE_MANIFEST_SHA256,
        "sources" => sources,
        "protocol" => Dict(
            "continuous_tolerance" => TOLERANCE,
            "same_candidate_state_system_audit" => stage_name != "timing-48",
            "candidate_cache_inside_timing" => true,
            "time_ratio_threshold" => TIME_THRESHOLD,
            "mean_allocated_byte_ratio_threshold" => ALLOCATION_THRESHOLD,
            "jade_control_run" => false),
    )
end

function measured_marker(stage::AbstractString, label::AbstractString)
    write_toml(joinpath(stage, "measured_work_started.toml"), Dict(
        "attempt_id" => ATTEMPT_ID, "stage" => basename(stage),
        "label" => label, "started_utc" => utc()))
end

function failure_completion(stage_name, stage, started, provenance, err, backtrace)
    text = sprint(showerror, err, backtrace)
    evidence = err isa GateStop ? err.evidence : Dict{String,Any}(
        "mismatch_gate" => "unclassified-exception",
        "first_mismatch" => "none", "worst_mismatch" => "none")
    diagnostic_path = joinpath(stage, "failure-diagnostics.toml")
    write_toml(diagnostic_path, Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "stage" => stage_name,
        "error_type" => string(typeof(err)), "error" => first(text, 20_000),
        "evidence" => evidence, "recorded_utc" => utc()))
    completion = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "stage" => stage_name,
        "status" => "stopped", "gate_passed" => false,
        "next_stage_authorized" => "none",
        "previous_stage" => provenance.previous.stage,
        "previous_completion_path" => provenance.previous.path,
        "previous_completion_sha256" => provenance.previous.sha256,
        "external_lock_sha256" => provenance.external_lock.lock_sha256,
        "source_archive_path" => "source",
        "source_archive_sha256" => provenance.source_archive_sha256,
        "source_archive_file_count" => provenance.source_archive_file_count,
        "ledger_path" => provenance.ledger_path,
        "ledger_sha256" => provenance.ledger_sha256,
        "ledger_sha256_at_finish" => sha_file(provenance.ledger_path),
        # BEGIN S1-002 PREDECESSOR RECORD
        "predecessor_attempt" => "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001",
        "predecessor_result_root_absent" => provenance.predecessor.result_root_absent,
        "predecessor_ledger_entry_present" =>
            provenance.predecessor.ledger_entry_present,
        "predecessor_failure_signature_present" =>
            provenance.predecessor.failure_signature_present,
        "predecessor_registration_ledger_sha256" =>
            provenance.predecessor.ledger_sha256,
        "predecessor_file_sha256" => provenance.predecessor.files,
        # END S1-002 PREDECESSOR RECORD
        "measured_work_started" => isfile(joinpath(stage, "measured_work_started.toml")),
        "mismatch_gate" => get(evidence, "mismatch_gate", "unclassified-exception"),
        "first_mismatch" => get(evidence, "first_mismatch", "none"),
        "worst_mismatch" => get(evidence, "worst_mismatch", "none"),
        "gate_evidence" => evidence,
        "failure_diagnostics_path" => diagnostic_path,
        "full_reproduction_gate_passed" => false,
        "error" => first(text, 20_000), "started_utc" => started,
        "finished_utc" => utc(), "output_sha256" => output_hashes(stage))
    for key in ("archive_full_reproduction_gate_passed",
                "system_nzval_exact_gate_passed",
                "system_rhs_exact_gate_passed",
                "system_permutation_exact_gate_passed",
                "timing_authorization_gate_passed")
        haskey(evidence, key) && (completion[key] = evidence[key])
    end
    completion
end

function generated_case(paper)
    PROFILE.generated_case(paper)
end

function red4_case()
    Base.invokelatest(T.reconstruct_case, RED4RUN.RED4)
end

function eval_case(spec, paper)
    Base.invokelatest(EVAL.reconstruct_case, spec, paper)
end

function run_equivalence_generated(stage, provenance)
    paper = R.load_paper_support(R.require_sonique())
    case = generated_case(paper)
    case.spec.capture == 4 && case.spec.name == "clean_red_4" ||
        error("generated fixture is not PROFILE-002's Red-4-shaped case")
    summary = Base.invokelatest(equivalence_case,
        joinpath(stage, "cases", GENERATED_CASE_ID), GENERATED_CASE_ID, case;
        iterations=GENERATED_UPDATES, acceptance=false,
        archive_check=generated_archive_reproduction)
    aggregate_equivalence([summary])
end

function run_equivalence_red4(stage, provenance)
    measured_marker(stage, "seen terminal Red-4 equivalence")
    R.load_paper_support(R.require_sonique())
    case = red4_case()
    summary = Base.invokelatest(equivalence_case,
        joinpath(stage, "cases", RED4_CASE_ID), RED4_CASE_ID, case;
        iterations=MAX_UPDATES, acceptance=true,
        archive_check=red4_archive_reproduction)
    summary["reference"]["updates"] == RED4_EXPECTED_UPDATES &&
        summary["candidate"]["updates"] == RED4_EXPECTED_UPDATES ||
        throw(IntegrityStop("both Red-4 arms must accept at update 37"))
    aggregate_equivalence([summary])
end


function run_equivalence_48(stage, provenance)
    measured_marker(stage, "fixed EVAL-001 48-case equivalence")
    paper = R.load_paper_support(R.require_sonique())
    specs = provenance.prerequisites.specs.specs
    registered_case_order = require_unique_cases(specs; expected_count=48)
    summaries = Dict{String,Any}[]
    for spec in specs
        case = eval_case(spec, paper)
        archive_check = result -> eval_archive_reproduction(spec.case_id, result)
        summary = Base.invokelatest(equivalence_case,
            joinpath(stage, "cases", spec.case_id), spec.case_id, case;
            iterations=MAX_UPDATES, acceptance=true, archive_check)
        push!(summaries, summary)
    end
    aggregate = aggregate_equivalence(summaries)
    aggregate["case_order"] == registered_case_order ||
        throw(IntegrityStop("48-case equivalence order changed"))
    aggregate
end


# --------------------------------------------------------------- paired timing

function timed_arm(case, plan, config, arm::Symbol; iterations::Int=MAX_UPDATES,
                   acceptance::Bool=true)
    modem = case.candidate
    audit = CORE._SolverDecoderAudit(strategy=
        arm == :reference ? :r3_temporal_speed_s1_timing_reference :
                            :r3_temporal_speed_s1_timing_candidate)
    conflicts_before = conflicting_processes()
    isempty(conflicts_before) || throw(IntegrityStop(
        "competing process active immediately before $arm timed arm: " *
        join(conflicts_before, "; ")))
    # Keep the registered full collection literally adjacent to and outside
    # the measured call.  The contention scan precedes it so scan allocations
    # cannot enter the timing boundary or disturb the post-GC starting state.
    GC.gc(true)
    timed = with_decoder_audit(modem, audit) do
        @timed begin
            initial_b = candidate_initial_b(case.problem)
            accept_word = acceptance ?
                (word -> R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS)) :
                (word -> false)
            if arm == :reference
                RX.solve(case.problem, case.problem.C0, initial_b; plan, config,
                    iterations, channel_kkt_tolerance=TOLERANCE,
                    nonincrease_tolerance=TOLERANCE, accept_word,
                    early_stop_on_accepted=acceptance)
            elseif arm == :candidate
                S1.solve(case.problem, case.problem.C0, initial_b; plan, config,
                    iterations, channel_kkt_tolerance=TOLERANCE,
                    nonincrease_tolerance=TOLERANCE, accept_word,
                    early_stop_on_accepted=acceptance, audit_systems=false)
            else
                error("unknown timing arm $arm")
            end
        end
    end
    conflicts_after = conflicting_processes()
    isempty(conflicts_after) || throw(IntegrityStop(
        "competing process active immediately after $arm timed arm: " *
        join(conflicts_after, "; ")))
    zero = R.audit_zero(audit)
    zero.zero || throw(IntegrityStop("$arm timing arm invoked a forbidden decoder"))
    result = timed.value
    if arm == :candidate
        counters = result.cache_counters
        channel_blocks = count(update -> update.channel_ran, result.trace.updates)
        validate_candidate_counters(counters, channel_blocks; audited=false) ||
            throw(IntegrityStop("timed candidate cache counters failed"))
    end
    (; result, seconds=timed.time, bytes=timed.bytes, gctime=timed.gctime, audit=zero,
       conflict_free_before=isempty(conflicts_before),
       conflict_free_after=isempty(conflicts_after),
       conflicts_before, conflicts_after)
end

function timing_expected(stage3::AbstractString, case_id::AbstractString)
    directory = joinpath(stage3, "cases", case_id)
    record = TOML.parsefile(joinpath(directory, "equivalence.toml"))
    reference_path = joinpath(directory, "reference-expected.bin")
    candidate_path = joinpath(directory, "candidate-expected.bin")
    sha_file(reference_path) == record["reference_expected_sha256"] ||
        error("stage-3 reference expected artifact changed for $case_id")
    sha_file(candidate_path) == record["candidate_expected_sha256"] ||
        error("stage-3 candidate expected artifact changed for $case_id")
    (; reference=open(deserialize, reference_path),
       candidate=open(deserialize, candidate_path))
end

function timing_reproduction(directory::AbstractString, arm::Symbol, expected, actual)
    mkpath(directory)
    decision_equal = decision_record(actual.result) == expected.decision
    word_equal = actual.result.word == expected.word
    history_equal = actual.result.hard_word_history == expected.hard_word_history
    actual_state = actual.result.state
    state_rows = [array_diagnostic(name, -1, archive, observed)
        for (name, archive, observed) in (
            ("C", expected.state.C, actual_state.C),
            ("b", expected.state.b, actual_state.b),
            ("x", expected.state.x, actual_state.x),
            ("q", expected.state.parity.q, actual_state.parity.q),
            ("z", expected.state.parity.z, actual_state.parity.z),
            ("dual", expected.state.parity.dual, actual_state.parity.dual))]
    state_counters_equal = expected.state.steps == actual_state.steps &&
        expected.state.parity.total_updates == actual_state.parity.total_updates &&
        expected.state.parity.projection_calls == actual_state.parity.projection_calls &&
        expected.state.parity.violated_facets == actual_state.parity.violated_facets &&
        expected.state.parity.bisection_steps == actual_state.parity.bisection_steps
    state_passed = all(row -> row.passed, state_rows) && state_counters_equal
    trace = compare_value!(ValueComparison(), expected.trace, actual.result.trace,
        "timed.$arm.trace")
    counters_equal = true
    if arm == :candidate
        observed = scientific_counters(actual.result.cache_counters)
        counters_equal = observed == expected.scientific_counters
        counters_equal &= actual.result.cache_counters.audit_assemblies == 0 &&
            actual.result.cache_counters.system_audits == 0
    else
        counters_equal = expected.scientific_counters === nothing
    end
    write_rows(joinpath(directory, "terminal-state-diagnostics.csv"), state_rows)
    mismatch_paths = String[]
    decision_equal || push!(mismatch_paths, "timed.$arm.complete_discrete_fields")
    word_equal || push!(mismatch_paths, "timed.$arm.word")
    history_equal || push!(mismatch_paths, "timed.$arm.hard_word_history")
    trace.passed || push!(mismatch_paths, trace.first_mismatch)
    append!(mismatch_paths, [row.first_mismatch for row in state_rows if !row.passed])
    state_counters_equal || push!(mismatch_paths, "timed.$arm.state.counters")
    counters_equal || push!(mismatch_paths, "timed.$arm.implementation_counters")
    full_reproduction = decision_equal && word_equal && history_equal && trace.passed &&
        state_passed && counters_equal
    continuous_failures = [(row.maximum_absolute_difference, row.worst_mismatch)
                           for row in state_rows if !row.passed]
    trace.passed || push!(continuous_failures,
        (trace.maximum_absolute_difference, trace.worst_mismatch))
    worst = isempty(continuous_failures) ?
        (0.0, isempty(mismatch_paths) ? "none" : first(mismatch_paths)) :
        continuous_failures[argmax(first.(continuous_failures))]
    summary = Dict{String,Any}(
        "arm" => string(arm), "full_reproduction_passed" => full_reproduction,
        "complete_discrete_fields_equal" => decision_equal,
        "returned_word_equal" => word_equal,
        "hard_word_history_equal" => history_equal,
        "terminal_continuous_state_passed" => all(row -> row.passed, state_rows),
        "terminal_state_counters_equal" => state_counters_equal,
        "terminal_state_maximum_absolute_difference" =>
            maximum(row.maximum_absolute_difference for row in state_rows),
        "floating_trace_history_passed" => trace.passed,
        "floating_trace_maximum_absolute_difference" => trace.maximum_absolute_difference,
        "trace_first_mismatch" => trace.first_mismatch,
        "trace_worst_mismatch" => trace.worst_mismatch,
        "trace_mismatch_count" => trace.mismatch_count,
        "trace_finite_float_pairs" => trace.finite_float_pairs,
        "trace_exact_nonfloat_pairs" => trace.exact_nonfloat_pairs,
        "implementation_counters_equal" => counters_equal,
        "first_mismatch" => isempty(mismatch_paths) ? "none" : first(mismatch_paths),
        "worst_mismatch" => worst[2],
        "maximum_absolute_difference" => worst[1],
        "continuous_tolerance" => TOLERANCE)
    write_toml(joinpath(directory, "reproduction.toml"), summary)
    full_reproduction || throw(GateStop(
        "timed $arm result did not fully reproduce stage-3 equivalence",
        Dict{String,Any}(
            "mismatch_gate" => "post-timing-full-reproduction",
            "arm" => string(arm),
            "first_mismatch" => summary["first_mismatch"],
            "worst_mismatch" => summary["worst_mismatch"],
            "maximum_absolute_difference" => summary["maximum_absolute_difference"],
            "continuous_tolerance" => TOLERANCE,
            "full_reproduction_passed" => false,
            "reproduction_path" => joinpath(directory, "reproduction.toml"))))
    summary
end

function timing_authorization(provenance)
    previous = provenance.previous.completion
    required = ("case_order_unique", "case_unique",
        "archive_full_reproduction_gate_passed",
        "exact_discrete_trajectory_passed", "continuous_trajectory_passed",
        "system_exact_gate_passed", "system_nzval_exact_gate_passed",
        "system_rhs_exact_gate_passed", "system_permutation_exact_gate_passed",
        "implementation_counters_passed", "certificates_passed",
        "forbidden_call_audits_zero", "full_reproduction_gate_passed")
    missing = [key for key in required if !haskey(previous, key)]
    failed = [key for key in required if haskey(previous, key) && previous[key] !== true]
    passed = previous["stage"] == "equivalence-48" &&
        previous["gate_passed"] === true &&
        previous["next_stage_authorized"] == "timing-48" &&
        isempty(missing) && isempty(failed)
    (; passed, missing, failed,
       previous_stage=string(previous["stage"]),
       previous_completion_sha256=provenance.previous.sha256)
end

function run_timing_48(stage, provenance, root)
    authorization = timing_authorization(provenance)
    if !authorization.passed
        first_mismatch = !isempty(authorization.missing) ?
            "previous.$(first(authorization.missing))" :
            !isempty(authorization.failed) ?
            "previous.$(first(authorization.failed))" : "previous.stage"
        throw(GateStop("equivalence-48 did not authorize timing",
            Dict{String,Any}(
                "mismatch_gate" => "timing-authorization",
                "first_mismatch" => first_mismatch,
                "worst_mismatch" => "timing-authorization",
                "timing_authorization_gate_passed" => false,
                "missing_authorization_fields" => authorization.missing,
                "failed_authorization_fields" => authorization.failed)))
    end
    paper = R.load_paper_support(R.require_sonique())
    # Exactly one excluded generated-only warm-up per arm.  Receiver
    # initialization and the candidate cache remain inside each solve call.
    generated = generated_case(paper)
    warm_plan = JC.prepare(generated.problem)
    warm_prior = T.registered_prior(generated.problem, generated.noise_power)
    warm_reference = timed_arm(generated, warm_plan, warm_prior.config, :reference;
        iterations=GENERATED_UPDATES, acceptance=false)
    warm_candidate = timed_arm(generated, warm_plan, warm_prior.config, :candidate;
        iterations=GENERATED_UPDATES, acceptance=false)
    warm_reference.result.numerical_status == :passed &&
        warm_candidate.result.numerical_status == :passed ||
        throw(IntegrityStop("generated timing warm-up failed"))
    write_toml(joinpath(stage, "warmup.toml"), Dict(
        "generated_only" => true, "excluded_from_statistics" => true,
        "one_per_arm" => true,
        "reference_updates" => warm_reference.result.trace.iterations_run,
        "candidate_updates" => warm_candidate.result.trace.iterations_run,
        "candidate_cache_counters" => nt_dict(warm_candidate.result.cache_counters)))

    measured_marker(stage, "fixed EVAL-001 48-case paired timing")
    stage3 = joinpath(root, "equivalence-48")
    timed_samples = NamedTuple[]
    specs = provenance.prerequisites.specs.specs
    registered_case_order = require_unique_cases(specs; expected_count=48)
    reference_first = 0; candidate_first = 0
    for (index, spec) in enumerate(specs)
        case = eval_case(spec, paper)
        plan = JC.prepare(case.problem)
        prior = T.registered_prior(case.problem, case.noise_power)
        order = isodd(index) ? (:reference, :candidate) : (:candidate, :reference)
        reference_first += first(order) == :reference
        candidate_first += first(order) == :candidate
        calls = Dict{Symbol,Any}()
        for arm in order
            calls[arm] = timed_arm(case, plan, prior.config, arm)
        end
        # Retain both returned objects without inspecting or writing them.  All
        # 96 registered timed calls finish before archive reproduction begins.
        push!(timed_samples, (; case_id=string(spec.case_id), index,
            first_arm=string(first(order)), reference=calls[:reference],
            candidate=calls[:candidate]))
    end
    reference_first == candidate_first == 24 ||
        throw(IntegrityStop("paired timing order is not balanced 24/24"))

    rows = NamedTuple[]
    for sample in timed_samples
        expected = timing_expected(stage3, sample.case_id)
        reproduction_root = joinpath(stage, "cases", sample.case_id)
        reference_reproduction = timing_reproduction(
            joinpath(reproduction_root, "reference"), :reference,
            expected.reference, sample.reference)
        candidate_reproduction = timing_reproduction(
            joinpath(reproduction_root, "candidate"), :candidate,
            expected.candidate, sample.candidate)
        push!(rows, (; case_id=sample.case_id, index=sample.index,
            first_arm=sample.first_arm,
            reference_seconds=sample.reference.seconds,
            candidate_seconds=sample.candidate.seconds,
            time_ratio=sample.candidate.seconds / sample.reference.seconds,
            reference_bytes=sample.reference.bytes,
            candidate_bytes=sample.candidate.bytes,
            allocated_byte_ratio=sample.candidate.bytes / sample.reference.bytes,
            reference_gc_seconds=sample.reference.gctime,
            candidate_gc_seconds=sample.candidate.gctime,
            reference_full_reproduction_passed=
                reference_reproduction["full_reproduction_passed"],
            candidate_full_reproduction_passed=
                candidate_reproduction["full_reproduction_passed"],
            reference_terminal_state_maximum_absolute_difference=
                reference_reproduction["terminal_state_maximum_absolute_difference"],
            candidate_terminal_state_maximum_absolute_difference=
                candidate_reproduction["terminal_state_maximum_absolute_difference"],
            reference_trace_maximum_absolute_difference=
                reference_reproduction["floating_trace_maximum_absolute_difference"],
            candidate_trace_maximum_absolute_difference=
                candidate_reproduction["floating_trace_maximum_absolute_difference"],
            candidate_cache_gate_passed=true,
            reference_conflict_free_before=sample.reference.conflict_free_before,
            reference_conflict_free_after=sample.reference.conflict_free_after,
            candidate_conflict_free_before=sample.candidate.conflict_free_before,
            candidate_conflict_free_after=sample.candidate.conflict_free_after,
            reference_forbidden_call_audit_zero=sample.reference.audit.zero,
            candidate_forbidden_call_audit_zero=sample.candidate.audit.zero))
    end
    write_rows(joinpath(stage, "paired-timing.csv"), rows)
    reference_mean = mean(row.reference_seconds for row in rows)
    candidate_mean = mean(row.candidate_seconds for row in rows)
    reference_median = median(row.reference_seconds for row in rows)
    candidate_median = median(row.candidate_seconds for row in rows)
    reference_mean_bytes = mean(Float64(row.reference_bytes) for row in rows)
    candidate_mean_bytes = mean(Float64(row.candidate_bytes) for row in rows)
    mean_time_ratio = candidate_mean / reference_mean
    median_time_ratio = candidate_median / reference_median
    mean_allocated_byte_ratio = candidate_mean_bytes / reference_mean_bytes
    mean_time_gate = mean_time_ratio <= TIME_THRESHOLD
    median_time_gate = median_time_ratio <= TIME_THRESHOLD
    allocation_gate = mean_allocated_byte_ratio <= ALLOCATION_THRESHOLD
    case_unique = length(unique(row.case_id for row in rows)) == 48
    registered_case_order_passed = [row.case_id for row in rows] == registered_case_order
    conflict_free_before = all(
        row.reference_conflict_free_before && row.candidate_conflict_free_before for row in rows)
    conflict_free_after = all(
        row.reference_conflict_free_after && row.candidate_conflict_free_after for row in rows)
    reproduction_passed = all(row.reference_full_reproduction_passed &&
        row.candidate_full_reproduction_passed for row in rows)
    forbidden_calls_zero = all(row.reference_forbidden_call_audit_zero &&
        row.candidate_forbidden_call_audit_zero for row in rows)
    timing_authorization_passed = authorization.passed &&
        case_unique && registered_case_order_passed &&
        reference_first == candidate_first == 24 && conflict_free_before && conflict_free_after &&
        reproduction_passed && forbidden_calls_zero
    Dict{String,Any}(
        "case_count" => length(rows), "case_order" => [row.case_id for row in rows],
        "case_order_unique" => case_unique,
        "case_unique" => case_unique,
        "registered_case_order_passed" => registered_case_order_passed,
        "balanced_order_passed" => reference_first == candidate_first == 24,
        "reference_first_cases" => reference_first,
        "candidate_first_cases" => candidate_first,
        "generated_warmups_excluded" => true,
        "reproduction_deferred_until_all_samples" => true,
        "equivalence_handoff_authorized_timing" => authorization.passed,
        "timing_authorization_previous_completion_sha256" =>
            authorization.previous_completion_sha256,
        "equivalence_system_nzval_exact_gate_passed" =>
            provenance.previous.completion["system_nzval_exact_gate_passed"],
        "equivalence_system_rhs_exact_gate_passed" =>
            provenance.previous.completion["system_rhs_exact_gate_passed"],
        "equivalence_system_permutation_exact_gate_passed" =>
            provenance.previous.completion["system_permutation_exact_gate_passed"],
        "cache_construction_inside_timing" => true,
        "gc_immediately_before_each_timed_call" => true,
        "conflict_free_before_each_timed_arm" => conflict_free_before,
        "conflict_free_after_each_timed_arm" => conflict_free_after,
        "post_timing_full_reproduction_passed" => reproduction_passed,
        "post_timing_discrete_reproduction_passed" => true,
        "maximum_post_timing_terminal_state_difference" => maximum(max(
            row.reference_terminal_state_maximum_absolute_difference,
            row.candidate_terminal_state_maximum_absolute_difference) for row in rows),
        "maximum_post_timing_trace_difference" => maximum(max(
            row.reference_trace_maximum_absolute_difference,
            row.candidate_trace_maximum_absolute_difference) for row in rows),
        "reference_forbidden_call_audits_zero" => all(row.reference_forbidden_call_audit_zero for row in rows),
        "candidate_forbidden_call_audits_zero" => all(row.candidate_forbidden_call_audit_zero for row in rows),
        "reference_mean_seconds" => reference_mean,
        "candidate_mean_seconds" => candidate_mean,
        "reference_median_seconds" => reference_median,
        "candidate_median_seconds" => candidate_median,
        "reference_mean_allocated_bytes" => reference_mean_bytes,
        "candidate_mean_allocated_bytes" => candidate_mean_bytes,
        "candidate_reference_mean_time_ratio" => mean_time_ratio,
        "candidate_reference_median_time_ratio" => median_time_ratio,
        "candidate_reference_mean_allocated_byte_ratio" => mean_allocated_byte_ratio,
        "mean_time_ratio_threshold" => TIME_THRESHOLD,
        "median_time_ratio_threshold" => TIME_THRESHOLD,
        "mean_allocated_byte_ratio_threshold" => ALLOCATION_THRESHOLD,
        "mean_time_gate_passed" => mean_time_gate,
        "median_time_gate_passed" => median_time_gate,
        "allocation_gate_passed" => allocation_gate,
        "speed_gate_passed" => mean_time_gate && median_time_gate,
        "timing_authorization_passed" => timing_authorization_passed,
        "timing_authorization_gate_passed" => timing_authorization_passed,
        "full_reproduction_gate_passed" => reproduction_passed,
        "timing_and_allocation_gate_passed" => timing_authorization_passed &&
            mean_time_gate && median_time_gate && allocation_gate,
    )
end


# --------------------------------------------------------------- entry points

function run_stage(stage_name::AbstractString; root::AbstractString=RESULT_ROOT,
                   provenance=nothing)
    started = utc()
    provenance === nothing && (provenance = preflight(stage_name; root))
    if stage_name == first(STAGES)
        mkdir(root)
    end
    stage = joinpath(root, stage_name)
    mkdir(stage)
    try
        sources = archive_sources(stage, provenance)
        write_toml(joinpath(stage, "manifest.toml"),
            manifest_record(stage_name, provenance, sources, started))
        summary = if stage_name == "equivalence-generated"
            run_equivalence_generated(stage, provenance)
        elseif stage_name == "equivalence-red4"
            run_equivalence_red4(stage, provenance)
        elseif stage_name == "equivalence-48"
            run_equivalence_48(stage, provenance)
        elseif stage_name == "timing-48"
            run_timing_48(stage, provenance, root)
        else
            error("unknown stage $stage_name")
        end
        post_conflicts = conflicting_processes()
        isempty(post_conflicts) || throw(IntegrityStop(
            "competing process appeared during the stage: $(join(post_conflicts, "; "))"))
        gate = stage_name == "timing-48" ? summary["timing_and_allocation_gate_passed"] :
            summary["full_reproduction_gate_passed"]
        # Timing threshold failure is a valid terminal completion, but it does
        # not authorize another stage or a speed claim.
        next_stage = gate ? NEXT_STAGE[stage_name] : "none"
        completion = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID, "stage" => stage_name,
            "status" => "complete", "gate_passed" => gate,
            "next_stage_authorized" => next_stage,
            "previous_stage" => provenance.previous.stage,
            "previous_completion_path" => provenance.previous.path,
            "previous_completion_sha256" => provenance.previous.sha256,
            "case_count" => summary["case_count"],
            "case_order" => summary["case_order"],
            "case_order_unique" => summary["case_order_unique"],
            "case_unique" => summary["case_unique"],
            "summary" => summary,
            "continuous_tolerance" => TOLERANCE,
            "post_stage_conflicting_processes" => post_conflicts,
            "source_archive_count" => length(sources),
            "source_archive_path" => "source",
            "runtime_source_archive_path" => joinpath("runtime", "JadeJcade"),
            "source_archive_sha256" => provenance.source_archive_sha256,
            "source_archive_file_count" => provenance.source_archive_file_count,
            "environment_project_sha256" => ENV_PROJECT_SHA256,
            "environment_manifest_sha256" => ENV_MANIFEST_SHA256,
            "external_lock_sha256" => provenance.external_lock.lock_sha256,
            "runtime_jadejcade_path" => provenance.environment.runtime_jadejcade_path,
            "runtime_jadejcade_branch" => provenance.environment.runtime_jadejcade_branch,
            "runtime_jadejcade_head" => provenance.environment.runtime_jadejcade_head,
            "runtime_jadejcade_tracked_clean" =>
                provenance.environment.runtime_jadejcade_tracked_clean,
            "runtime_jadejcade_pathof" => provenance.environment.runtime_jadejcade_pathof,
            "runtime_jadejcade_pathof_sha256" =>
                provenance.environment.runtime_jadejcade_pathof_sha256,
            "ledger_path" => provenance.ledger_path,
            "ledger_sha256" => provenance.ledger_sha256,
            "ledger_sha256_at_finish" => sha_file(provenance.ledger_path),
            # BEGIN S1-002 PREDECESSOR RECORD
            "predecessor_attempt" => "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001",
            "predecessor_result_root_absent" => provenance.predecessor.result_root_absent,
            "predecessor_ledger_entry_present" =>
                provenance.predecessor.ledger_entry_present,
            "predecessor_failure_signature_present" =>
                provenance.predecessor.failure_signature_present,
            "predecessor_registration_ledger_sha256" =>
                provenance.predecessor.ledger_sha256,
            "predecessor_file_sha256" => provenance.predecessor.files,
            # END S1-002 PREDECESSOR RECORD
            "started_utc" => started, "finished_utc" => utc(),
            "output_sha256" => output_hashes(stage))
        if stage_name != "timing-48"
            for key in ("reference_archive_reproduction_passed",
                        "archive_full_reproduction_gate_passed",
                        "exact_discrete_trajectory_passed", "continuous_trajectory_passed",
                        "maximum_state_absolute_difference", "maximum_trace_absolute_difference",
                        "system_exact_gate_passed", "system_nzval_exact_gate_passed",
                        "system_rhs_exact_gate_passed",
                        "system_permutation_exact_gate_passed", "system_audits",
                        "implementation_counters_passed", "certificates_passed",
                        "forbidden_call_audits_zero", "full_reproduction_gate_passed")
                completion[key] = summary[key]
            end
        else
            for key in ("balanced_order_passed", "cache_construction_inside_timing",
                        "reproduction_deferred_until_all_samples",
                        "equivalence_handoff_authorized_timing",
                        "timing_authorization_gate_passed",
                        "registered_case_order_passed",
                        "conflict_free_before_each_timed_arm",
                        "conflict_free_after_each_timed_arm",
                        "equivalence_system_nzval_exact_gate_passed",
                        "equivalence_system_rhs_exact_gate_passed",
                        "equivalence_system_permutation_exact_gate_passed",
                        "post_timing_full_reproduction_passed",
                        "post_timing_discrete_reproduction_passed",
                        "maximum_post_timing_terminal_state_difference",
                        "maximum_post_timing_trace_difference",
                        "reference_mean_seconds", "candidate_mean_seconds",
                        "reference_median_seconds", "candidate_median_seconds",
                        "reference_mean_allocated_bytes", "candidate_mean_allocated_bytes",
                        "candidate_reference_mean_time_ratio",
                        "candidate_reference_median_time_ratio",
                        "candidate_reference_mean_allocated_byte_ratio",
                        "mean_time_gate_passed", "median_time_gate_passed",
                        "allocation_gate_passed", "speed_gate_passed",
                        "full_reproduction_gate_passed",
                        "timing_and_allocation_gate_passed")
                completion[key] = summary[key]
            end
        end
        write_toml(joinpath(stage, "completion.toml"), completion)
        println("$ATTEMPT_ID $stage_name complete: gate_passed=$gate next_stage=$next_stage")
        completion
    catch err
        trace = catch_backtrace()
        if !isfile(joinpath(stage, "completion.toml"))
            failure = failure_completion(stage_name, stage, started, provenance, err, trace)
            write_toml(joinpath(stage, "completion.toml"), failure)
        end
        rethrow()
    end
end

function main(args=ARGS)
    length(args) == 1 && only(args) in STAGES ||
        error("usage: run_joint_cbz_temporal_speed_s1_002.jl " * join(STAGES, "|"))
    run_stage(only(args))
end

export IntegrityStop, GateStop, array_diagnostic, state_diagnostics, ValueComparison,
       compare_value!, finish_result, lockstep_pair, decision_record, state_record,
       verified_candidate_archive, archive_result_reproduction,
       generated_archive_reproduction, red4_archive_reproduction,
       eval_archive_reproduction, equivalence_case, aggregate_equivalence,
       output_hashes, verify_declared_outputs, verify_terminal,
       required_lock_paths, verify_external_lock, verify_previous_stage,
       verify_prerequisites, verify_previous_attempt, verify_exclusive_lock,
       conflicting_processes,
       archive_sources, manifest_record, timed_arm, timing_reproduction,
       timing_authorization, run_stage, main,
       ATTEMPT_ID, WORKTREE, BRANCH, EXPECTED_HEAD, RESULT_ROOT, ENVIRONMENT,
       CARD, CORE_FILE, CORE_TEST, RUNNER, RUNNER_TEST, DRYRUN, EXTERNAL_LOCK,
       NEW_FILES, PREVIOUS_ATTEMPT_FILES, PREVIOUS_ATTEMPT_SHA256,
       PREVIOUS_RESULT_ROOT, REGISTRATION_LEDGER_SHA256,
       BASE_FILES, EXPECTED_CURRENT_ROUTEMAP_FILES, STAGES, NEXT_STAGE,
       TOLERANCE, TIME_THRESHOLD, ALLOCATION_THRESHOLD, PROFILE, EVAL, S1

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORALSPEEDS1002Runner.main()
end








