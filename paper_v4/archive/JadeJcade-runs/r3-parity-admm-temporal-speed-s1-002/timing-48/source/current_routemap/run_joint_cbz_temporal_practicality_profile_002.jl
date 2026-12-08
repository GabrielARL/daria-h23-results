#!/usr/bin/env julia
# Profiling-only harness for the byte-identical frozen temporal receiver.
# It changes no receiver or objective code and makes no timing or decoding claim.
#
# R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002 is the approved harness-only
# repeat of PROFILE-001, which closed with a Julia world-age MethodError at its
# first generated-case call.  The repeat differs from PROFILE-001's runner in its
# registration constants; in building the generated case across a latest-world
# boundary (`generated_case`); in two keyword parameters of `characterize_case`
# whose registered defaults keep the measured calls unchanged (they let the dry
# run exercise the characterization on generated data); in verifying the closed
# PROFILE-001 record before it starts; and in archiving and recording that record.

module TEMPORALPRACTICALITYPROFILE002Runner

using Dates, LinearAlgebra, Profile, Serialization, SHA, TOML
using FFTW
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_temporal_receiver_red4_001.jl"))
const RED4RUN = TEMPORALRXRED4001Runner
const RXR = RED4RUN.RXR
const T = RED4RUN.T
const R = RED4RUN.R
const RX = RED4RUN.RX
const JC = RED4RUN.JC
const CORE = RED4RUN.CORE

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002"
const WORKTREE =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-practicality-20261017"
const BRANCH = "codex/r3-temporal-practicality-20261017"
const EXPECTED_HEAD = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-practicality-profile-002"
const ENVIRONMENT = "/tmp/jade-r3-parity-admm-temporal-001-env"
const EXPECTED_JULIA_EXECUTABLE =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const ENV_PROJECT_SHA256 = "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3"
const ENV_MANIFEST_SHA256 = "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c"
const EXCLUSIVE_LOCK = "/tmp/jadejcade-r3-exclusive.lock"
const LOCK_FD_ENV = "JADEJCADE_R3_EXCLUSIVE_LOCK_FD"
const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002.md")
const RUNNER = @__FILE__
const TEST = joinpath(HERE, "test_run_joint_cbz_temporal_practicality_profile_002.jl")
const DRYRUN = joinpath(HERE, "dryrun_joint_cbz_temporal_practicality_profile_002.jl")
const EXTERNAL_LOCK =
    joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002.sha256"
const EXTERNAL_LOCK_ENTRY_COUNT = 42

# The closed attempt this one repeats: its card, runner, test and lock stay in
# this directory unchanged, and its preserved result root must still hold the
# terminal world-age failure that authorizes a harness-only repeat.
const PREVIOUS_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-001"
const PREVIOUS_RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-practicality-profile-001"
const PREVIOUS_COMPLETION_SHA256 =
    "3bf0ae69f2751babd8633ae64cac056341ccf8c296341cf0ee97cdf1651fa545"
const PREVIOUS_MANIFEST_SHA256 =
    "93ae3485a2dec3c6b99b3ca4c7dc8bb006035875c053a4b4aa1de6c14b075cd3"
const PREVIOUS_HARNESS_SHA256 = Dict(
    "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-001.md" =>
        "ef9147134301e12b34649a2b39bdba0b42220984babd7b18f20375ce559d6a88",
    "run_joint_cbz_temporal_practicality_profile_001.jl" =>
        "eb9bd39e1c070280ee6958f94bdbd7cdc6bb1d4e63641196abfedd9b0fbebeee",
    "test_run_joint_cbz_temporal_practicality_profile_001.jl" =>
        "9135394e341f3f9d75af0969cbfed7783b7f944efe02552a449ead8f5ad7f751",
    "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-001.sha256" =>
        "8a8061ab8466105689ab9a8951380b49a14c9d633251463463187b3aec0b5867",
)

const GENERATED_UPDATES = 5
const CPU_PROFILE_DELAY_SECONDS = 0.001
const CPU_PROFILE_BUFFER_ENTRIES = 50_000_000
const ALLOCATION_SAMPLE_RATE = 0.001
const RED4_UPDATES = 37
const CHANNEL_KKT_TOLERANCE = RXR.CHANNEL_KKT_TOLERANCE
const NONINCREASE_RELATIVE_TOLERANCE = RXR.NONINCREASE_RELATIVE_TOLERANCE
const PAYLOAD_BITS = RXR.PAYLOAD_BITS

const RANKING_COMPLETION_SHA256 =
    "343163f917237b6530560758954e29e35f71ac5fcef74f799941ff6f996a221d"
const RECEIVER_COMPLETION_SHA256 =
    "fe5d9f501b357b917c4647ab22e6e78dfa353ae28825609a6e66cd8866fe6080"
const RECEIVER_CANDIDATE_SHA256 =
    "772942f82ade33ac5ec5164366e6255c95dce444f0a84ee3bf3bcd4a77baab69"
const RANKING_STAGE =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-red4-001/red4"
const RECEIVER_STAGE =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001/red4"

# The copied current_routemap before this profiling card was authored. These
# entries are independent of the new card/runner/test lock and are checked both
# before and after profiling.
const FROZEN_LINEAGE_SHA256 = Dict(
    "R3-PARITY-ADMM-TEMPORAL-001.md" => "0000eaf3403b2b21b07f6b4f25cb94e28f6037e20e3c56d948d5b5f61d239c43",
    "R3-PARITY-ADMM-TEMPORAL-001.sha256" => "0e03b30b82d484a503fff1aaf81d12752127ef79d8c6c69778d1433758ef8805",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.md" => "29139a888eda512085f1947b037c37a539a63bbc755c3a4d3c3cf75a5981cc39",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001.sha256" => "9fecb40135dfcceaeac8234d669c2e8cbacaa59b228016cef41e8ff050f0b435",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.md" => "0a3b3025f95be145ff613c1995150708818303b741679b0dbefc61051a3535fc",
    "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001.sha256" => "0e8b3c8a719d5f30357aa5b5989278320ca56b48b2a32a56316994300db4a1af",
    "R3-PARITY-ADMM-TEMPORAL-RED4-001.md" => "fa208e96883eb085201512966218de833a27e4ed841f2f7ee6fe715f8cd04e5a",
    "R3-PARITY-ADMM-TEMPORAL-RED4-001.sha256" => "84988c4736c1ed6836d09cd9664b64b85dab4127c1ca47e87bf3b6539352432a",
    "crc_parity_constraints.jl" => "840121a2baf9b9dcab6eefe109802d79c13f753ad67a06fc7e8639ecbb33e0a9",
    "dryrun_joint_cbz_temporal_001.jl" => "56e2a5eddbc4b0ba5cc024c60681a392bf97f6aeffcda72baf555c62167c7868",
    "dryrun_joint_cbz_temporal_receiver_001.jl" => "2fe77cba0ed487face8c6466c956fb69f54d6caa929aa717411625d8a1508f22",
    "dryrun_joint_cbz_temporal_receiver_red4_001.jl" => "68038d634cd816261ee18b417c2ff319a4a0a4c69f8310e79d8f29f7a6e7a7fa",
    "dryrun_joint_cbz_temporal_red4_001.jl" => "d7ab61152c6759572a2963dc99f04e936fb723ff0a6d1ef0a608fa4fbc76b770",
    "joint_cbz_coordinate_admm.jl" => "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    "joint_cbz_robust_admm.jl" => "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    "joint_cbz_temporal_admm.jl" => "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    "joint_cbz_temporal_receiver.jl" => "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
    "parity_admm_awgn.jl" => "7d34bad56c326fa52354976c39cf2ca09cf302da32920e704b5e0831f7cd030b",
    "parity_admm_decoder.jl" => "fa6c107e0ce3fb5f0c697be73e2283b02f28f875aceaa837ec218b5c0e340609",
    "parity_admm_decoder_flat.jl" => "bf8e2c764bfa6b630b73bb34f10989a2c73d323c699e02729b71647a6add530a",
    "parity_admm_direct_awgn.jl" => "e7507bba8773ce14eb9ba36b22059b670570ef6a6e8dfcf5aadd4f22967a5081",
    "run_joint_cbz_red_001.jl" => "144dff1c7bd2ad4734b114e798a04a013f07e6e8ecaab8f110b539c0f4b23e3d",
    "run_joint_cbz_robust_001.jl" => "b3971e6c2a4b0538deb7d2183ed25dc7e5930f28a104ce06e83789332614c88e",
    "run_joint_cbz_temporal_001.jl" => "90b2bdb45505b072ee4cc5fb4f29187a72bc9f5d548dde9e595b435f3cc3d670",
    "run_joint_cbz_temporal_receiver_001.jl" => "9cfd1934e7ec655f042231bfa4c64191c86bf2a1d12830ad7acf1d0853a2c2a1",
    "run_joint_cbz_temporal_receiver_red4_001.jl" => "7b012a20aa9e2ec26e9d1c78f6d567cd596cbadd5e4a1d84e7fadb0e0e262ae1",
    "run_joint_cbz_temporal_red4_001.jl" => "14a3461756e85cddedc053ab622812b9c733b941463550d4504beb4549b53069",
    "test_joint_cbz_robust_admm.jl" => "6000cc99ebbfee42b156bd4fc5d6ff1ee0142f3c4ab4f9e2c702380cb53166c6",
    "test_joint_cbz_temporal_admm.jl" => "7b9020579c2bcb355be721ebab716bc6f50e841d14794ee8deebb2b79f02ee4f",
    "test_joint_cbz_temporal_receiver.jl" => "20cffd0b4debdf6a8243e1257d8ad548bb959670ab5021d0e2ae0f79bfb51932",
    "test_run_joint_cbz_temporal_001.jl" => "4f37a16b67a8d08b281c120c9a6e7689989783193c6fe431802cda1523b3a0d7",
    "test_run_joint_cbz_temporal_receiver_001.jl" => "a096dc4c883e0e83c4412a5d5b358b7cffa0bc9b156fbb66ba383c45f56f5c0b",
    "test_run_joint_cbz_temporal_receiver_red4_001.jl" => "5420d1b66249528be572c7d8e6a8d182ea053c4c4df44c09f4b9491e449672f0",
    "test_run_joint_cbz_temporal_red4_001.jl" => "26ecf3b3121d0a448571b038c66fa0e32e0f1f693af77eb22fe860fe1ecf17c5",
)
const FROZEN_LINEAGE_TREE_SHA256 =
    "c3778515aa87eaef6c87e759729a16ad4c61b9cb10dc4b092d9642c901d2468b"

const sha_file = T.sha_file
const write_toml = T.write_toml
utc() = Dates.format(Dates.now(Dates.UTC), dateformat"yyyy-mm-ddTHH:MM:SS.sssZ")

function command_output(cmd::Cmd)
    read(cmd, String)
end

function git(args...)
    strip(command_output(Cmd(["git", "-C", WORKTREE, String.(args)...])))
end

function lineage_hashes()
    Dict(name => sha_file(joinpath(HERE, name)) for name in sort!(collect(keys(FROZEN_LINEAGE_SHA256))))
end

function lineage_tree_sha256(hashes=lineage_hashes())
    text = join(["$(hashes[name])  ./$name\n" for name in sort!(collect(keys(hashes)))])
    bytes2hex(sha256(codeunits(text)))
end

function verify_lineage()
    observed = lineage_hashes()
    observed == FROZEN_LINEAGE_SHA256 || begin
        changed = sort([name for name in keys(FROZEN_LINEAGE_SHA256)
                        if get(observed, name, "missing") != FROZEN_LINEAGE_SHA256[name]])
        error("copied frozen lineage changed: $changed")
    end
    lineage_tree_sha256(observed) == FROZEN_LINEAGE_TREE_SHA256 ||
        error("copied frozen lineage tree digest changed")
    observed
end

function verify_external_lock()
    isfile(EXTERNAL_LOCK) || error("profiling SHA-256 lock is absent")
    lines = filter(!isempty, split(read(EXTERNAL_LOCK, String), '\n'))
    length(lines) == EXTERNAL_LOCK_ENTRY_COUNT || error(
        "profiling SHA-256 lock has $(length(lines)) entries, expected $EXTERNAL_LOCK_ENTRY_COUNT")
    output = cd(WORKTREE) do
        command_output(`sha256sum --strict -c $EXTERNAL_LOCK_RELATIVE`)
    end
    count(line -> endswith(line, "OK"), split(chomp(output), '\n')) == EXTERNAL_LOCK_ENTRY_COUNT ||
        error("not every profiling lock entry reported OK")
    (; sha256=sha_file(EXTERNAL_LOCK), output,
       output_sha256=bytes2hex(sha256(codeunits(output))), entry_count=length(lines))
end

function verify_lock_fd()
    text = get(ENV, LOCK_FD_ENV, "")
    isempty(text) && error("$LOCK_FD_ENV is required")
    fd = tryparse(Int, text)
    fd === nothing && error("$LOCK_FD_ENV is not an integer")
    fd_path = "/proc/self/fd/$fd"
    ispath(fd_path) || error("inherited exclusive-lock descriptor $fd is absent")
    target = realpath(fd_path)
    target == realpath(EXCLUSIVE_LOCK) || error("descriptor $fd does not name $EXCLUSIVE_LOCK")
    (; fd, path=target)
end

function conflicting_processes()
    rows = String[]
    for line in split(command_output(`ps -eo pid=,args=`), '\n')
        stripped = strip(line)
        isempty(stripped) && continue
        fields = split(stripped; limit=2)
        length(fields) == 2 || continue
        pid = tryparse(Int, fields[1])
        pid === nothing && continue
        pid == getpid() && continue
        command = fields[2]
        lower = lowercase(command)
        tex = any(token -> occursin(token, lower),
            ("latexmk", "pdflatex", "xelatex", "lualatex", "tectonic", "biber", "bibtex"))
        scientific_julia = occursin("julia", lower) &&
            (occursin("run_joint", lower) || occursin("jadejcade-runs", lower) ||
             occursin("temporal-eval", lower)) &&
            !occursin("julialang.language-julia", lower)
        (tex || scientific_julia) && push!(rows, stripped)
    end
    rows
end

function verify_git_state()
    git("rev-parse", "--abbrev-ref", "HEAD") == BRANCH || error("wrong branch")
    git("rev-parse", "HEAD") == EXPECTED_HEAD || error("wrong HEAD")
    success(Cmd(["git", "-C", WORKTREE, "diff", "--quiet"])) || error("tracked worktree changes present")
    success(Cmd(["git", "-C", WORKTREE, "diff", "--cached", "--quiet"])) ||
        error("staged worktree changes present")
    status = git("status", "--porcelain=v1", "--untracked-files=all")
    for line in split(status, '\n')
        isempty(line) && continue
        startswith(line, "?? experiments/current_routemap/") ||
            error("unexpected worktree status entry: $line")
    end
    status
end

function verify_output_hashes(stage, completion)
    for (relative, digest) in completion["output_sha256"]
        sha_file(joinpath(stage, relative)) == digest || error("terminal output changed: $relative")
    end
    true
end

function verify_terminal_red4(lineage)
    sha_file(joinpath(RANKING_STAGE, "completion.toml")) == RANKING_COMPLETION_SHA256 ||
        error("terminal Red-4 ranking completion changed")
    # The frozen ranking verifier checks its own card, protocol and every
    # declared output. Its identity map also contains runtime sources outside
    # current_routemap, so the 34-file copied-lineage map is checked separately
    # rather than passed as an incomplete identity universe.
    ranking = RED4RUN.verify_ranking()
    ranking.stage == RANKING_STAGE || error("unexpected Red-4 ranking stage")
    RED4RUN.verify_receiver_anchor()

    completion_path = joinpath(RECEIVER_STAGE, "completion.toml")
    sha_file(completion_path) == RECEIVER_COMPLETION_SHA256 ||
        error("terminal Red-4 receiver completion changed")
    completion = TOML.parsefile(completion_path)
    completion["attempt_id"] == RED4RUN.ATTEMPT_ID || error("terminal receiver attempt changed")
    completion["status"] == "complete" && completion["gate_passed"] === true &&
        completion["accepted"] === true && completion["numerical_gate_passed"] === true &&
        completion["correctness_gate_passed"] === true ||
        error("terminal Red-4 receiver did not pass")
    completion["updates_run"] == RED4_UPDATES || error("terminal Red-4 update count changed")
    verify_output_hashes(RECEIVER_STAGE, completion)
    candidate_path = joinpath(RECEIVER_STAGE, "candidate.bin")
    sha_file(candidate_path) == RECEIVER_CANDIDATE_SHA256 ||
        error("terminal Red-4 candidate archive changed")
    manifest = TOML.parsefile(joinpath(RECEIVER_STAGE, "manifest.toml"))
    overlap = 0
    for (name, digest) in manifest["frozen_identities"]
        haskey(lineage, name) || continue
        lineage[name] == digest || error("terminal receiver lineage changed: $name")
        overlap += 1
    end
    overlap > 0 || error("terminal receiver and copied lineage have no common identities")
    (; ranking, completion, manifest, candidate_path)
end

"""
The closed PROFILE-001 record: its harness files unchanged, its preserved
completion and manifest at their ledger hashes, and its terminal failure the
world-age `MethodError` at the generated-case call, before any receiver solve,
profiler call or Red-4 reconstruction.  This is the premise of the repeat.
"""
function verify_previous_attempt(; root::AbstractString=PREVIOUS_RESULT_ROOT,
                                 completion_sha256::AbstractString=PREVIOUS_COMPLETION_SHA256,
                                 manifest_sha256::AbstractString=PREVIOUS_MANIFEST_SHA256,
                                 harness=PREVIOUS_HARNESS_SHA256, directory::AbstractString=HERE)
    for (name, digest) in harness
        sha_file(joinpath(directory, name)) == digest || error("PROFILE-001 harness file changed: $name")
    end
    sha_file(joinpath(root, "completion.toml")) == completion_sha256 ||
        error("PROFILE-001 completion differs from its ledger hash")
    sha_file(joinpath(root, "manifest.toml")) == manifest_sha256 ||
        error("PROFILE-001 manifest differs from its ledger hash")
    completion = TOML.parsefile(joinpath(root, "completion.toml"))
    completion["attempt_id"] == PREVIOUS_ATTEMPT_ID || error("PROFILE-001 completion names another attempt")
    completion["status"] == "failed" && completion["characterization_passed"] === false ||
        error("PROFILE-001 did not close as a failed characterization")
    message = completion["error"]
    occursin("MethodError", message) && occursin("read_configuration", message) &&
        occursin("too new to be called from this world context", message) &&
        occursin("generated_clean_case", message) ||
        error("PROFILE-001's terminal failure is not the generated-case world-age error")
    for name in readdir(root)
        name in ("completion.toml", "manifest.toml", "sha256sum-check.txt", "environment", "source") ||
            error("PROFILE-001 result root holds an unexpected entry: $name")
    end
    hash_outputs(root) == completion["output_sha256"] ||
        error("PROFILE-001's preserved outputs differ from its completion's declared hashes")
    (; completion_sha256, manifest_sha256, failure="world-age MethodError at the generated-case call")
end

function preflight()
    pwd() == WORKTREE || error("runner must start from $WORKTREE")
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    realpath(Base.julia_cmd().exec[1]) == realpath(EXPECTED_JULIA_EXECUTABLE) ||
        error("wrong Julia executable")
    realpath(Base.active_project()) == realpath(joinpath(ENVIRONMENT, "Project.toml")) ||
        error("wrong Julia environment")
    sha_file(joinpath(ENVIRONMENT, "Project.toml")) == ENV_PROJECT_SHA256 ||
        error("environment Project.toml changed")
    sha_file(joinpath(ENVIRONMENT, "Manifest.toml")) == ENV_MANIFEST_SHA256 ||
        error("environment Manifest.toml changed")
    Threads.nthreads() == 1 || error("one Julia thread required")
    get(ENV, "OMP_NUM_THREADS", "") == "1" || error("OMP_NUM_THREADS must equal 1")
    get(ENV, "OPENBLAS_NUM_THREADS", "") == "1" || error("OPENBLAS_NUM_THREADS must equal 1")
    get(ENV, "JULIA_NUM_THREADS", "") == "1" || error("JULIA_NUM_THREADS must equal 1")
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("wrong SONIQUE_ROOT")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    FFTW.get_num_threads() == 1 || error("one FFTW thread required")
    ispath(RESULT_ROOT) && error("result root already exists: $RESULT_ROOT")
    git_status = verify_git_state()
    lineage = verify_lineage()
    lock = verify_external_lock()
    inherited_lock = verify_lock_fd()
    conflicts = conflicting_processes()
    isempty(conflicts) || error("competing Julia or TeX/PDF process active: $(join(conflicts, "; "))")
    terminal = verify_terminal_red4(lineage)
    previous = verify_previous_attempt()
    (; lineage, lock, inherited_lock, git_status, terminal, previous)
end

function float_sha256(values)
    data = collect(Float64, values)
    bytes2hex(sha256(reinterpret(UInt8, data)))
end

function word_history_sha256(history)
    io = IOBuffer()
    for word in history
        write(io, UInt64(length(word)))
        write(io, UInt8.(word))
    end
    bytes2hex(sha256(take!(io)))
end

function completed_objectives(trace)
    Float64[update.after_update for update in trace.updates if update.completed]
end

function result_fingerprint(result)
    state = result.state
    Dict{String,Any}(
        "word_sha256" => R.word_sha256(result.word),
        "channel_sha256" => T.complex_array_sha256(state.C),
        "b_sha256" => float_sha256(state.b),
        "z_sha256" => float_sha256(state.parity.z),
        "dual_sha256" => float_sha256(state.parity.dual),
        "hard_word_history_sha256" => word_history_sha256(result.hard_word_history),
        "objective_history_sha256" => float_sha256(completed_objectives(result.trace)),
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "accepted" => result.accepted,
        "syndrome" => result.syndrome,
        "known_bits_valid" => result.known_bits_valid,
        "numerical_status" => string(result.numerical_status),
        "numerical_reason" => string(result.numerical_reason),
        "termination_reason" => string(result.termination_reason),
        "first_accepted_iteration" => something(result.trace.first_accepted_iteration, -1),
    )
end

# The archive carries arrays and its trace, but not the problem. Build the same
# fingerprint with the completion's already verified scalar fields.
function archive_fingerprint(record, completion)
    trace = record.trace
    Dict{String,Any}(
        "word_sha256" => R.word_sha256(record.word),
        "channel_sha256" => T.complex_array_sha256(record.C),
        "b_sha256" => float_sha256(record.b),
        "z_sha256" => float_sha256(record.z),
        "dual_sha256" => float_sha256(record.dual),
        "hard_word_history_sha256" => word_history_sha256(record.hard_word_history),
        "objective_history_sha256" => float_sha256(completed_objectives(trace)),
        "updates" => trace.iterations_run,
        "update_attempts" => trace.update_attempts,
        "accepted" => trace.accepted,
        "syndrome" => completion["evaluation"]["ldpc_syndrome"],
        "known_bits_valid" => completion["evaluation"]["fixed_bits_valid"],
        "numerical_status" => string(trace.numerical_status),
        "numerical_reason" => string(trace.numerical_reason),
        "termination_reason" => string(trace.termination_reason),
        "first_accepted_iteration" => something(trace.first_accepted_iteration, -1),
    )
end

function solve_call(case, plan, config; iterations::Int, acceptance::Bool)
    modem = case.candidate
    audit = CORE._SolverDecoderAudit(strategy=:r3_temporal_practicality_profile_002)
    modem.decoder_audit === nothing || error("candidate decoder audit is already active")
    modem.decoder_audit = audit
    try
        initialized = R.candidate_initialization(case.problem; materialize_state=false)
        result = RX.solve(case.problem, case.problem.C0, Float64.(initialized.b); plan, config,
            iterations, channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE,
            nonincrease_tolerance=NONINCREASE_RELATIVE_TOLERANCE,
            accept_word=acceptance ?
                (word -> R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS)) :
                (word -> false),
            early_stop_on_accepted=acceptance)
        zero_audit = R.audit_zero(audit)
        zero_audit.zero || error("candidate path invoked a decoder")
        (; result, audit=zero_audit)
    finally
        modem.decoder_audit = nothing
    end
end

function run_control(case, plan, config; iterations, acceptance)
    GC.gc(true)
    timed = @timed solve_call(case, plan, config; iterations, acceptance)
    (; timed, call=timed.value)
end

function run_cpu_profile(case, plan, config; iterations, acceptance)
    GC.gc(true)
    Profile.clear()
    Profile.init(n=CPU_PROFILE_BUFFER_ENTRIES, delay=CPU_PROFILE_DELAY_SECONDS)
    timed = @timed begin
        Profile.@profile solve_call(case, plan, config; iterations, acceptance)
    end
    data, lidict = Profile.retrieve()
    (; timed, call=timed.value, data, lidict)
end

function run_allocation_profile(case, plan, config; iterations, acceptance)
    GC.gc(true)
    Profile.Allocs.clear()
    timed = @timed begin
        Profile.Allocs.@profile sample_rate=ALLOCATION_SAMPLE_RATE solve_call(
            case, plan, config; iterations, acceptance)
    end
    allocations = Profile.Allocs.fetch()
    (; timed, call=timed.value, allocations)
end

source_frame(frame) = !frame.from_c && begin
    file = string(frame.file)
    occursin("current_routemap", file) || basename(file) in keys(FROZEN_LINEAGE_SHA256)
end

function csv_cell(value)
    text = string(value)
    occursin(r"[,\"\n]", text) ? "\"" * replace(text, "\"" => "\"\"") * "\"" : text
end

function write_rows(path, header, rows)
    open(path, "w") do io
        println(io, join(header, ','))
        for row in rows
            println(io, join(csv_cell.(row), ','))
        end
    end
end

function write_cpu_outputs(directory, profile)
    flat_path = joinpath(directory, "cpu_profile_flat.txt")
    open(flat_path, "w") do io
        Profile.print(IOContext(io, :displaysize => (1000, 320)), profile.data, profile.lidict;
            format=:flat, C=false, combine=true, sortedby=:count)
    end
    frames, inclusive, self, total, sleeping, task_profile = Profile.parse_flat(
        Base.StackTraces.StackFrame, profile.data, profile.lidict, false,
        1:typemax(Int), typemin(UInt):typemax(UInt))
    rows = Tuple{Int,Int,String,Int,String}[]
    for index in eachindex(frames)
        frame = frames[index]
        source_frame(frame) || continue
        push!(rows, (inclusive[index], self[index], string(frame.file), frame.line,
                     string(frame.func)))
    end
    sort!(rows; by=row -> (-row[1], -row[2], row[3], row[4], row[5]))
    write_rows(joinpath(directory, "cpu_hotspots.csv"),
        ("inclusive_samples", "self_samples", "file", "line", "function"), rows)
    (; total_samples=total, sleeping_samples=sleeping, task_profile,
       source_rows=length(rows), source_inclusive_samples=sum(first, rows),
       top_source=isempty(rows) ? "none" : "$(basename(rows[1][3])):$(rows[1][4]) $(rows[1][5])",
       top_source_samples=isempty(rows) ? 0 : rows[1][1])
end

function write_allocation_outputs(directory, profile)
    flat_path = joinpath(directory, "allocation_profile_flat.txt")
    open(flat_path, "w") do io
        Profile.Allocs.print(IOContext(io, :displaysize => (1000, 320)), profile.allocations;
            format=:flat, C=false, sortedby=:count)
    end
    aggregate = Dict{Tuple{String,Int,String},Tuple{Int,Int}}()
    sampled_total_bytes = 0
    for allocation in profile.allocations.allocs
        sampled_total_bytes += allocation.size
        frame_index = findfirst(source_frame, allocation.stacktrace)
        frame_index === nothing && continue
        frame = allocation.stacktrace[frame_index]
        key = (string(frame.file), frame.line, string(frame.func))
        count, bytes = get(aggregate, key, (0, 0))
        aggregate[key] = (count + 1, bytes + allocation.size)
    end
    rows = Tuple{Int,Int,String,Int,String}[]
    for ((file, line, function_name), (count, bytes)) in aggregate
        push!(rows, (bytes, count, file, line, function_name))
    end
    sort!(rows; by=row -> (-row[1], -row[2], row[3], row[4], row[5]))
    write_rows(joinpath(directory, "allocation_hotspots.csv"),
        ("sampled_bytes", "sampled_allocations", "file", "line", "function"), rows)
    (; sampled_allocations=length(profile.allocations.allocs), sampled_total_bytes,
       source_rows=length(rows), source_sampled_bytes=sum(first, rows),
       top_source=isempty(rows) ? "none" : "$(basename(rows[1][3])):$(rows[1][4]) $(rows[1][5])",
       top_source_sampled_bytes=isempty(rows) ? 0 : rows[1][1])
end

function require_result(result, expected_updates; accepted=nothing)
    result.numerical_status == :passed || error("receiver numerical status failed")
    result.trace.iterations_run == expected_updates || error(
        "receiver ran $(result.trace.iterations_run) updates, expected $expected_updates")
    accepted === nothing || result.accepted == accepted || error("receiver acceptance changed")
    true
end

function characterize_case(label, case; iterations::Int, acceptance::Bool,
                           archived_fingerprint=nothing, root::AbstractString=RESULT_ROOT,
                           expected_accepted_updates::Int=RED4_UPDATES)
    directory = joinpath(root, label)
    mkdir(directory)
    plan = JC.prepare(case.problem)
    registered = T.registered_prior(case.problem, case.noise_power)
    control = run_control(case, plan, registered.config; iterations, acceptance)
    cpu = run_cpu_profile(case, plan, registered.config; iterations, acceptance)
    allocation = run_allocation_profile(case, plan, registered.config; iterations, acceptance)

    expected_updates = acceptance ? expected_accepted_updates : iterations
    require_result(control.call.result, expected_updates; accepted=acceptance ? true : nothing)
    require_result(cpu.call.result, expected_updates; accepted=acceptance ? true : nothing)
    require_result(allocation.call.result, expected_updates; accepted=acceptance ? true : nothing)
    control_fp = result_fingerprint(control.call.result)
    cpu_fp = result_fingerprint(cpu.call.result)
    allocation_fp = result_fingerprint(allocation.call.result)
    fingerprints_equal = control_fp == cpu_fp == allocation_fp
    fingerprints_equal || error("$label receiver fingerprints differ under profiling")
    archive_equal = archived_fingerprint === nothing || control_fp == archived_fingerprint
    archive_equal || error("$label receiver fingerprint differs from terminal archive")

    cpu_record = write_cpu_outputs(directory, cpu)
    allocation_record = write_allocation_outputs(directory, allocation)
    cpu_record.source_rows > 0 || error("$label CPU profile attributed no receiver source")
    allocation_record.source_rows > 0 || error("$label allocation profile attributed no receiver source")
    write_toml(joinpath(directory, "fingerprint.toml"), control_fp)
    summary = Dict{String,Any}(
        "label" => label,
        "input_scope" => acceptance ? "terminal seen Red-4 input" : "generated profiling fixture",
        "runtime_is_diagnostic_only" => true,
        "decoding_claimed" => false,
        "speed_claimed" => false,
        "iterations_requested" => iterations,
        "iterations_run" => control.call.result.trace.iterations_run,
        "acceptance_enabled" => acceptance,
        "accepted" => control.call.result.accepted,
        "control_seconds" => control.timed.time,
        "control_bytes" => control.timed.bytes,
        "control_gc_seconds" => control.timed.gctime,
        "cpu_profile_seconds_including_overhead" => cpu.timed.time,
        "cpu_profile_bytes_including_overhead" => cpu.timed.bytes,
        "cpu_profile_delay_seconds" => CPU_PROFILE_DELAY_SECONDS,
        "cpu" => Dict(string(k) => v for (k, v) in pairs(cpu_record)),
        "allocation_profile_seconds_including_overhead" => allocation.timed.time,
        "allocation_profile_bytes_including_overhead" => allocation.timed.bytes,
        "allocation_sample_rate" => ALLOCATION_SAMPLE_RATE,
        "allocation" => Dict(string(k) => v for (k, v) in pairs(allocation_record)),
        "fingerprints_equal" => fingerprints_equal,
        "archive_fingerprint_checked" => archived_fingerprint !== nothing,
        "archive_fingerprint_equal" => archive_equal,
        "decoder_audit_zero" => control.call.audit.zero && cpu.call.audit.zero && allocation.call.audit.zero,
    )
    write_toml(joinpath(directory, "profile.toml"), summary)
    Profile.clear()
    Profile.Allocs.clear()
    summary
end

function hash_outputs(root=RESULT_ROOT)
    output = Dict{String,String}()
    for (directory, _, names) in walkdir(root), name in names
        path = joinpath(directory, name)
        relative = relpath(path, root)
        relative == "completion.toml" && continue
        output[relative] = sha_file(path)
    end
    output
end

function archive_sources(preflight_record)
    destination = joinpath(RESULT_ROOT, "source", "current_routemap")
    mkpath(destination)
    names = sort(vcat(collect(keys(FROZEN_LINEAGE_SHA256)), collect(keys(PREVIOUS_HARNESS_SHA256)),
        [basename(CARD), basename(RUNNER), basename(TEST), basename(DRYRUN), basename(EXTERNAL_LOCK)]))
    sources = Dict{String,String}()
    for name in names
        source = joinpath(HERE, name)
        target = joinpath(destination, name)
        cp(source, target)
        sha_file(target) == sha_file(source) || error("source archive changed: $name")
        sources[name] = sha_file(source)
    end
    environment = joinpath(RESULT_ROOT, "environment")
    mkpath(environment)
    for name in ("Project.toml", "Manifest.toml")
        cp(joinpath(ENVIRONMENT, name), joinpath(environment, name))
    end
    open(joinpath(RESULT_ROOT, "sha256sum-check.txt"), "w") do io
        write(io, preflight_record.lock.output)
    end
    sources
end

function manifest_record(preflight_record, sources, started)
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "status" => "running",
        "started_utc" => started,
        "worktree" => WORKTREE,
        "branch" => BRANCH,
        "head" => EXPECTED_HEAD,
        "julia" => string(VERSION),
        "julia_executable" => realpath(Base.julia_cmd().exec[1]),
        "environment" => ENVIRONMENT,
        "environment_project_sha256" => ENV_PROJECT_SHA256,
        "environment_manifest_sha256" => ENV_MANIFEST_SHA256,
        "threads" => Dict("julia" => Threads.nthreads(), "blas" => BLAS.get_num_threads(),
                          "fftw" => FFTW.get_num_threads()),
        "external_lock" => Dict("path" => EXCLUSIVE_LOCK,
            "inherited_fd" => preflight_record.inherited_lock.fd,
            "sha256_lock" => sha_file(EXTERNAL_LOCK),
            "sha256_lock_entries" => preflight_record.lock.entry_count,
            "sha256_check_output_sha256" => preflight_record.lock.output_sha256),
        "copied_frozen_lineage_count" => length(preflight_record.lineage),
        "copied_frozen_lineage_tree_sha256" => lineage_tree_sha256(preflight_record.lineage),
        "copied_frozen_lineage" => preflight_record.lineage,
        "sources" => sources,
        "terminal_red4" => Dict(
            "ranking_completion_sha256" => RANKING_COMPLETION_SHA256,
            "receiver_completion_sha256" => RECEIVER_COMPLETION_SHA256,
            "receiver_candidate_sha256" => RECEIVER_CANDIDATE_SHA256,
            "input_scope" => "terminal seen input; characterization only"),
        "protocol" => Dict(
            "generated_updates" => GENERATED_UPDATES,
            "red4_update_budget" => RXR.MAX_UPDATES,
            "red4_expected_updates" => RED4_UPDATES,
            "cpu_profile_delay_seconds" => CPU_PROFILE_DELAY_SECONDS,
            "allocation_sample_rate" => ALLOCATION_SAMPLE_RATE,
            "speed_claimed" => false,
            "decoding_claimed" => false,
            "unknown_or_held_out_input_used" => false),
        "anti_duplication" => Dict(
            "classification" => "diagnostic characterization of an existing operator",
            "new_mechanism" => false,
            "closest_attempts" => ["R3-PARITY-ADMM-AWGN-002-SPEED-S1",
                "R3-PARITY-ADMM-AWGN-002-SPEED-S2",
                "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001",
                "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001",
                PREVIOUS_ATTEMPT_ID]),
        "repeat_of" => Dict(
            "attempt_id" => PREVIOUS_ATTEMPT_ID,
            "result_root" => PREVIOUS_RESULT_ROOT,
            "completion_sha256" => preflight_record.previous.completion_sha256,
            "manifest_sha256" => preflight_record.previous.manifest_sha256,
            "failure" => preflight_record.previous.failure,
            "harness_sha256" => PREVIOUS_HARNESS_SHA256),
        "harness_changes" => [
            "registration: module name, attempt ID, result root, card, test, dry-run and lock names, lock entry count, usage string, exports",
            "generated case built across a latest-world boundary (generated_case)",
            "characterize_case keywords root and expected_accepted_updates with registered defaults",
            "the closed PROFILE-001 record and its preserved outputs verified before the run",
            "source archive also holds PROFILE-001's four harness files and this dry run",
            "closest attempts and repeat_of name PROFILE-001",
            "decoder-audit strategy label"],
    )
end

"""
The registered generated clean case.  `load_paper_support` has just included
Sonique's code and so defined its methods in a newer world than the running
task; a direct call cannot see them (PROFILE-001's terminal failure).  The call
therefore crosses into the latest world.  Arguments and seeds are PROFILE-001's.
"""
generated_case(paper) = Base.invokelatest(RXR.generated_clean_case, RED4RUN.RED4, paper;
    payload_seed_offset=RXR.DRYRUN_SEED_OFFSET, noise_sigma=RXR.WARMUP_NOISE_SIGMA)

function run_profile()
    started = utc()
    preflight_record = preflight()
    mkdir(RESULT_ROOT)
    try
        sources = archive_sources(preflight_record)
        manifest = manifest_record(preflight_record, sources, started)
        write_toml(joinpath(RESULT_ROOT, "manifest.toml"), manifest)

        paper = R.load_paper_support(R.require_sonique())
        generated = generated_case(paper)
        generated_plan = JC.prepare(generated.problem)
        generated_prior = T.registered_prior(generated.problem, generated.noise_power)
        compiled = solve_call(generated, generated_plan, generated_prior.config;
            iterations=1, acceptance=false)
        require_result(compiled.result, 1)
        generated_summary = characterize_case("generated", generated;
            iterations=GENERATED_UPDATES, acceptance=false)

        terminal_record = open(deserialize, preflight_record.terminal.candidate_path)
        archived_fingerprint = archive_fingerprint(terminal_record,
            preflight_record.terminal.completion)
        red4 = T.reconstruct_case(RED4RUN.RED4)
        red4_summary = characterize_case("red4_seen", red4;
            iterations=RXR.MAX_UPDATES, acceptance=true, archived_fingerprint)

        post_conflicts = conflicting_processes()
        isempty(post_conflicts) || error(
            "competing Julia or TeX/PDF process active after profiling: $(join(post_conflicts, "; "))")
        verify_lineage() == preflight_record.lineage || error("frozen lineage changed during profiling")
        completion = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID,
            "status" => "complete",
            "started_utc" => started,
            "finished_utc" => utc(),
            "characterization_passed" => true,
            "runtime_is_diagnostic_only" => true,
            "speed_claimed" => false,
            "decoding_claimed" => false,
            "unknown_or_held_out_input_used" => false,
            "terminal_red4_disclosed_as_seen" => true,
            "generated" => generated_summary,
            "red4_seen" => red4_summary,
            "post_run_conflicting_processes" => post_conflicts,
            "overlap_detected" => false,
            "measurement_discarded" => false,
            "optimization_implemented" => false,
            "next_step" => "select one measured behavior-preserving optimization for a separate frozen attempt",
            "output_sha256" => hash_outputs())
        write_toml(joinpath(RESULT_ROOT, "completion.toml"), completion)
        println("$ATTEMPT_ID complete: characterization_passed=true")
        completion
    catch err
        failure = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID,
            "status" => "failed",
            "started_utc" => started,
            "finished_utc" => utc(),
            "characterization_passed" => false,
            "runtime_is_diagnostic_only" => true,
            "speed_claimed" => false,
            "decoding_claimed" => false,
            "optimization_implemented" => false,
            "error" => first(sprint(showerror, err, catch_backtrace()), 20_000),
            "output_sha256" => hash_outputs())
        write_toml(joinpath(RESULT_ROOT, "completion.toml"), failure)
        rethrow()
    end
end

main(args=ARGS) = args == ["profile"] ? run_profile() :
    error("usage: run_joint_cbz_temporal_practicality_profile_002.jl profile")

export lineage_hashes, lineage_tree_sha256, verify_lineage, conflicting_processes,
       result_fingerprint, archive_fingerprint, write_cpu_outputs,
       write_allocation_outputs, hash_outputs, run_profile, main,
       generated_case, characterize_case, verify_previous_attempt,
       ATTEMPT_ID, RESULT_ROOT, FROZEN_LINEAGE_SHA256

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORALPRACTICALITYPROFILE002Runner.main()
end
