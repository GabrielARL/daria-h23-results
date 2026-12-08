#!/usr/bin/env julia
# R3-PARITY-ADMM-TEMPORAL-001: one cross-symbol channel prior added to the
# ROBUST-001 objective, tested as an objective-only ranking in two stages:
# the seen Red-2 causal gate (stage `red2`), then, only after a Red-2 pass, the
# new-objective-blind Red-3 ranking gate (stage `red3`).  No receiver runs.
#
# The only admissible invocations, from the worktree root
# /home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017, are
#
#   OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 JULIA_NUM_THREADS=1 \
#     SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
#     /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
#     --project=/tmp/jade-r3-parity-admm-temporal-001-env \
#     experiments/current_routemap/run_joint_cbz_temporal_001.jl red2
#
# and the same command with `red3`.

module TEMPORAL001Runner

using Dates, FFTW, LinearAlgebra, Printf, Random, SHA, Statistics, TOML
import JadeJcade

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_robust_001.jl"))
# The temporal core must share ROBUST-001's core (one `RobustConfig`, one
# parity `Plan`): expose it here before the temporal file is included.
const JointCBZRobustADMM = ROBUST001Runner.JointCBZRobustADMM
include(joinpath(HERE, "joint_cbz_temporal_admm.jl"))
const B = ROBUST001Runner
const R = B.R
const CRC = B.CRC
const JR = B.JR
const JT = JointCBZTemporalADMM
JT.JR === JR || error("the temporal core did not reuse ROBUST-001's core")
const CORE = B.CORE

const ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-001"
const WORKTREE =
    "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-temporal-20261017"
const BRANCH = "codex/r3-temporal-20261017"
const EXPECTED_HEAD = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const RESULT_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-001"
const ENVIRONMENT = "/tmp/jade-r3-parity-admm-temporal-001-env"
const EXPECTED_JULIA_EXECUTABLE =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const CARD = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-001.md")
const EXTERNAL_LOCK = joinpath(HERE, "R3-PARITY-ADMM-TEMPORAL-001.sha256")
const EXTERNAL_LOCK_RELATIVE =
    "experiments/current_routemap/R3-PARITY-ADMM-TEMPORAL-001.sha256"
const EXTERNAL_LOCK_ENTRY_COUNT = 62
const EXTERNAL_LOCK_COMMAND = "sha256sum --strict -c $EXTERNAL_LOCK_RELATIVE"
const CARD_PROTOCOL_MARKER = "## Frozen execution identities"
const CARD_PROTOCOL_SHA256 =
    "83a7bca9df278a4c171e569fa139d7542494f710de1016c589801e33a99df7d3"
const RUNNER_CANONICAL_SHA256 =
    "0a324a056344cbe65d4ef07976f80b9562547617805a67ca55f95884af67f6cc"

const STAGES = ("red2", "red3")
# Harness files may change only for the one pre-measured-work re-execution that
# the card's exception rule permits; every other frozen file is numerical.
const HARNESS_FILES = ("run_joint_cbz_temporal_001.jl",
    "dryrun_joint_cbz_temporal_001.jl", "test_run_joint_cbz_temporal_001.jl")

const EXPECTED_CONFIG_PATH = R.EXPECTED_CONFIG_PATH
const EXPECTED_CONFIG_SHA256 =
    "911f9c742a1503bbb4e1d4a4e89e12c35d4ab46c58a924d690358951c3e6c600"
const EXPECTED_DATA_DIR = R.EXPECTED_DATA_DIR
const EXPECTED_GRAPH_SHA256 =
    "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const EXPECTED_CAPTURE_BYTES = 191_566_442

const SONIQUE_RUNTIME_FILES = Dict(
    "research/jade/experiments/two_lfm/configs/n1024-p075.toml" =>
        "911f9c742a1503bbb4e1d4a4e89e12c35d4ab46c58a924d690358951c3e6c600",
    "research/jade/experiments/two_lfm/run.jl" =>
        "3dc6e712c1928814abe12042783db910ba6b127d60f3d66a8d26730b028f7e08",
    "research/jade/experiments/two_lfm/red_replay_support.jl" =>
        "a3f73b944f68edc46eab0dfdb8226c7c59319cd0d7e28ac0cc3b2459b6f08905",
    "research/jade/experiments/two_lfm/replay.jl" =>
        "bc5e3fc597031c02897f9eba5a7be981b98042d12a778638d8fef77e73747690",
    "research/jade/experiments/two_lfm/frontend.jl" =>
        "8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49",
    "research/jade/experiments/receiver_schema.jl" =>
        "45e71974790b42065279ba92d922a43ca39170d63f825a3a20fe35eb7d2f6a85",
    "research/jade/experiments/receiver_schema.toml" =>
        "333730f9b22032a111f6417ecbb8bab83a209d797305d7ccde059e3126104aa4",
    "research/jade/experiments/receiver_diagnostics/tracking.jl" =>
        "40423742c02400d924d77e0a3adde41e3899bfa362ed486a155028b3cb751a01",
)
const JADECORE_RELATIVE_ROOT = "research/jade/JadeCore"
const JADECORE_RUNTIME_FILES = Dict(
    "Project.toml" =>
        "21d7f00a926051dd77d92eb204e6e3cb1c425fd38b97f84caefb29ad9a78f4fd",
    "src/JunaCore.jl" =>
        "7692a0f70d4d6b3c1395afa846cbd0232cedf6dd26818650f4907e1f3eb41fa0",
    "src/Modulations.jl" =>
        "50abaec021f07c8f9aba8063b5186ab1dcc9ad92b0ae5bb1b79bb567eb5f9c5a",
    "src/LDPC.jl" =>
        "e7bd15a6f42f3319245c661a28b25a545071256c1f8d46263808f52b6da846d0",
    "src/FixedPathChannel.jl" =>
        "585676077e55e6c29c3c31208b6066860dc33754491fc503e808c3c6b5e4655b",
    "src/Juna.jl" =>
        "25556b00c648d761916b08e4bf30f06bade2139c570dd89ff61c3efc5b403a74",
    "src/juna/common.jl" =>
        "a8d9ebc8b52c73a0a311b7070e9f7b661bb6f35ff0eb36e8b98e1303a64ec8ef",
    "src/juna/baseline_likelihood.jl" =>
        "920c8ce007e744e4538fbf11af60dfc1724b4af90fedaa5e3ca94c9ee6ad1b0f",
    "src/juna/partial_fft_rls.jl" =>
        "bd258c2c882dff5116a24ca090b24f72852e6ec8705449c8fa6e73e6f75bb3ee",
    "src/juna/jade.jl" =>
        "3222e280d45e23b3f3219bb96877cb4a4db53146a0000aafb3e6e516f9ddb809",
    "src/juna/jade_p.jl" =>
        "c628eee711c963ffc33c0c36b26c0ab4bdb30230d41e1e90f416ec82cfecb226",
    "tools/ldpc/make-ldpc" =>
        "fa8b613a7297977858bdeaf44cc9c3fa9f49d90ed7c294b23330b36041716a23",
    "tools/ldpc/make-gen" =>
        "5af29a291985b334ac312a2b3314d02d3538e2de438b077ccf26858da4c78fa8",
    "tools/ldpc/print-pchk" =>
        "1f573dab0d4de11ca77054700b32943ec389806929305836b223457620919d53",
)
const JADEJCADE_RUNTIME_FILES = Dict(
    "tools/ldpc/make-ldpc" =>
        "fa8b613a7297977858bdeaf44cc9c3fa9f49d90ed7c294b23330b36041716a23",
    "tools/ldpc/make-gen" =>
        "5af29a291985b334ac312a2b3314d02d3538e2de438b077ccf26858da4c78fa8",
    "tools/ldpc/print-pchk" =>
        "1f573dab0d4de11ca77054700b32943ec389806929305836b223457620919d53",
)

# ----------------------------------------------------------------- the cases

"""One registered measured case, identified before any objective is evaluated on it."""
struct CaseSpec
    stage::String
    capture::Int
    name::String
    hydrophone::Int
    frame::Int
    snapshot::Int
    snr_db::Float64
    payload_seed::Int
    noise_seed::Int
    capture_path::String
    capture_sha256::String
    payload_sha256::String
    transmitted_sha256::String
    replayed_sha256::String
    noise_sha256::String
    received_sha256::String
    corrected_sha256::String
    reference_power::Float64
    noise_power::Float64
    acquisition_candidates::Int
    selected_index::Int
    selected_cfo::Float64
    selected_pilot_score::Float64
    variances::NTuple{5,Float64}
    truth_word_sha256::String
    C0_sha256::String
    y_sha256::String
end

# The seeds follow RED-001's and XFER-001's rule: payload 100000*capture + 5,
# noise 10000000 + 100000*capture + 1005.
payload_seed(capture) = 100_000 * capture + 5
noise_seed(capture) = 10_000_000 + 100_000 * capture + 1_005

const RED2 = CaseSpec("red2", 2, "red_2", 1, 1, 1, 18.0, payload_seed(2), noise_seed(2),
    joinpath(EXPECTED_DATA_DIR, "red_2.mat"),
    "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    "8fede8357b890994625e49aec271db46773a7f69185a29912409a8f1dd0bfdda",
    "700ab1a27e6a019d95585883cb87aba5049fcb998beb0e2cb45c8b208b688ca4",
    "15beab76246aa18030a579aca5dbf809e278e682fbae0233485491e2067a2df6",
    "eebddcb8b0e91960a9deecf82f0fb2b9481a62a030a06ecc4f398f5c9ad0b2ca",
    "b5f41decfe02648bf47261ea721510884e281f7c987e6d64480db5c73aa54398",
    "56013f934cd1f03cfc98661bcd65c0b9af734831f34d2c1ac05aaf8e55154dfb",
    0.4481735657916575, 0.007103072334642209, 11, 6, 0.0, 0.5445385350765612,
    (0.646149008552893, 0.7070000942948589, 0.6484853972097069,
     0.5639153904349751, 0.747035776406064),
    "7e7ddd83b338f2096a191673f4bbdedaa7909d75dfc57650877af06990afb553",
    "0a3880373a867a8add2041ab5df8c59d0fbcfd89787b85d1888a07a3e6d8f77d",
    "31a676a17e04fef72be41ed9b3dc97e5c8e57556b300b4a8db4843caa1d1888d")

const RED3 = CaseSpec("red3", 3, "red_3", 1, 1, 1, 18.0, payload_seed(3), noise_seed(3),
    joinpath(EXPECTED_DATA_DIR, "red_3.mat"),
    "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    "9ea9714fc14c06ac45953888d0d09bd1b612fb94b253e64e02c660ca34e03501",
    "9436d9d2463c1736054a51ecab865524115b86c23f2da89e4c4ad8e326966446",
    "d49a5c3df8ca25f4de49f22d03a1f4565b383e5fdc32e52a819c19e933125d8e",
    "54b503580c79283a48898eeb1393358cf31f3fb538fe2a362d11675a612a28f1",
    "5143b67766bcfed912bc7898b9568bcd6d2e2dbc4637ba6fe9b984940993d9b3",
    "60393af604d7eaf45d7e9a351cc960437966d67538c3410f60a0dbed9cb06929",
    0.66916965272700035, 0.010605624272085902, 11, 6, 0.0, 0.41038341306066151,
    (0.41265267077838685, 0.46477942139647138, 0.44425803512494966,
     0.50511746022874671, 0.55567966299564253),
    "6907d7f019c87d4254abb350eea2f54733019016609a43d004b35934e658f7c6",
    "73a56e19a927615ee03632c76841292d332daec9b4805d8471b2d1e5cef2f272",
    "e13b4ee5789326ecd1ebb7422a910cce0dce35a3ae61c14fa6a52948ef50883e")

const CASES = Dict("red2" => RED2, "red3" => RED3)

# ROBUST-XFER-001's recorded Red-2 values.  With every precision zero the
# temporal profile is ROBUST-001's, so these must be reproduced bitwise before
# the temporal objective is scored on Red-2 (the "xfer reproduction"
# prerequisite); they also give the baseline the causal gate must reverse.
const XFER_TRUTH_ROBUST_LOSS = 1925.092553168194
const XFER_TRUTH_ROBUST_CHANNEL_SHA256 =
    "fdc1e95c0058ee6d282901982345e2c2a29cd8594f058b657a3ccbd4ca0ab600"
const XFER_NEIGHBOUR_1978_ROBUST_LOSS = 1925.0104614214054
const XFER_NEIGHBOUR_1978_ROBUST_GAP = -0.08209174678859199
const XFER_WINNING_NEIGHBOUR = 1_978

const PAYLOAD_BITS = 1_774
const FRAMED_OFFSET = 760
const MESSAGE_FIRST = 761
const MESSAGE_LAST = 2_550
const NEIGHBOUR_COUNT = 1_790
const SEARCH_M = 400
const SEARCH_K = 50
const LEGACY_STRESS_BIT = 2_264
const LEGACY_STRESS_K = 10
const PROFILE_TOLERANCE = 1e-10
const PROFILE_MAX_ITERATIONS = 1_000
const START_INDEPENDENCE_RELATIVE_TOLERANCE = 1e-9
const LOCAL_CHANGE_RELATIVE_TOLERANCE = 1e-10
const STRICT_RANKING_RELATIVE_MARGIN = 1e-10
const DELTA = 0.926
const CONFIG = B.CONFIG
const QUADRATIC_CONFIG = B.QUADRATIC_CONFIG
const ANCHOR_WEIGHT = CONFIG.jc.channel_anchor_weight

const EXPECTED_CURRENT_ROUTEMAP_FILES = (
    "R3-PARITY-ADMM-TEMPORAL-001.md",
    "R3-PARITY-ADMM-TEMPORAL-001.sha256",
    "crc_parity_constraints.jl",
    "dryrun_joint_cbz_temporal_001.jl",
    "joint_cbz_coordinate_admm.jl",
    "joint_cbz_robust_admm.jl",
    "joint_cbz_temporal_admm.jl",
    "run_joint_cbz_red_001.jl",
    "run_joint_cbz_robust_001.jl",
    "run_joint_cbz_temporal_001.jl",
    "test_joint_cbz_robust_admm.jl",
    "test_joint_cbz_temporal_admm.jl",
    "test_run_joint_cbz_temporal_001.jl",
)

const FROZEN_FILES = [
    "joint_cbz_coordinate_admm.jl" => joinpath(HERE, "joint_cbz_coordinate_admm.jl"),
    "joint_cbz_robust_admm.jl" => joinpath(HERE, "joint_cbz_robust_admm.jl"),
    "joint_cbz_temporal_admm.jl" => joinpath(HERE, "joint_cbz_temporal_admm.jl"),
    "run_joint_cbz_red_001.jl" => joinpath(HERE, "run_joint_cbz_red_001.jl"),
    "run_joint_cbz_robust_001.jl" => joinpath(HERE, "run_joint_cbz_robust_001.jl"),
    "crc_parity_constraints.jl" => joinpath(HERE, "crc_parity_constraints.jl"),
    "test_joint_cbz_robust_admm.jl" => joinpath(HERE, "test_joint_cbz_robust_admm.jl"),
    "test_joint_cbz_temporal_admm.jl" => joinpath(HERE, "test_joint_cbz_temporal_admm.jl"),
    "run_joint_cbz_temporal_001.jl" => @__FILE__,
    "test_run_joint_cbz_temporal_001.jl" =>
        joinpath(HERE, "test_run_joint_cbz_temporal_001.jl"),
    "dryrun_joint_cbz_temporal_001.jl" =>
        joinpath(HERE, "dryrun_joint_cbz_temporal_001.jl"),
    "jade_red12/joint_parity_admm.jl" =>
        joinpath(HERE, "..", "jade_red12", "joint_parity_admm.jl"),
    "environment/Project.toml" => joinpath(ENVIRONMENT, "Project.toml"),
    "environment/Manifest.toml" => joinpath(ENVIRONMENT, "Manifest.toml"),
]

# Independent source/environment locks (the card repeats them; it is not their
# authority).  The runner's own identity is the canonical self-hash below.
const EXPECTED_FROZEN_SHA256 = Dict(
    "joint_cbz_coordinate_admm.jl" =>
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    "joint_cbz_robust_admm.jl" =>
        "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    "joint_cbz_temporal_admm.jl" =>
        "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    "run_joint_cbz_red_001.jl" =>
        "144dff1c7bd2ad4734b114e798a04a013f07e6e8ecaab8f110b539c0f4b23e3d",
    "run_joint_cbz_robust_001.jl" =>
        "b3971e6c2a4b0538deb7d2183ed25dc7e5930f28a104ce06e83789332614c88e",
    "crc_parity_constraints.jl" =>
        "840121a2baf9b9dcab6eefe109802d79c13f753ad67a06fc7e8639ecbb33e0a9",
    "test_joint_cbz_robust_admm.jl" =>
        "6000cc99ebbfee42b156bd4fc5d6ff1ee0142f3c4ab4f9e2c702380cb53166c6",
    "test_joint_cbz_temporal_admm.jl" =>
        "7b9020579c2bcb355be721ebab716bc6f50e841d14794ee8deebb2b79f02ee4f",
    "test_run_joint_cbz_temporal_001.jl" =>
        "4f37a16b67a8d08b281c120c9a6e7689989783193c6fe431802cda1523b3a0d7",
    "dryrun_joint_cbz_temporal_001.jl" =>
        "56e2a5eddbc4b0ba5cc024c60681a392bf97f6aeffcda72baf555c62167c7868",
    "jade_red12/joint_parity_admm.jl" =>
        "37e98816939f4d9724c9795c04bc148cc4fc17b343645fa9aa3e70c75f299d02",
    "environment/Project.toml" =>
        "885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3",
    "environment/Manifest.toml" =>
        "adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c",
)

sha_file(path) = bytes2hex(open(sha256, path))
complex_array_sha256(values) =
    bytes2hex(sha256(reinterpret(UInt8, vec(ComplexF64.(values)))))
utc() = string(Dates.now(Dates.UTC))
git(args...) = readchomp(Cmd(vcat(
    String["git", "-C", WORKTREE], collect(string.(args)))))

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

function card_identities(path=CARD)
    result = Dict{String,String}()
    pattern = r"(?m)^`([A-Za-z0-9_./-]+)` SHA-256: `([0-9a-f]{64})`$"
    for found in eachmatch(pattern, read(path, String))
        result[found.captures[1]] = found.captures[2]
    end
    result
end

function path_within(path, root)
    candidate = normpath(abspath(path))
    boundary = normpath(abspath(root))
    candidate == boundary ||
        startswith(candidate, boundary * string(Base.Filesystem.path_separator))
end

function resolve_destination(path)
    probe = normpath(abspath(path))
    tail = String[]
    while !ispath(probe) && !islink(probe)
        parent = dirname(probe)
        parent == probe && error("cannot resolve destination ancestor for $path")
        pushfirst!(tail, basename(probe))
        probe = parent
    end
    islink(probe) && !ispath(probe) &&
        error("destination has a dangling symlink ancestor: $probe")
    joinpath(realpath(probe), tail...)
end

function assert_dryrun_output_path(path)
    output = resolve_destination(path)
    for (label, forbidden) in (
            ("registered result root", RESULT_ROOT),
            ("registered worktree", WORKTREE),
            ("measured data directory", EXPECTED_DATA_DIR),
            ("Sonique checkout", R.EXPECTED_SONIQUE_ROOT),
            ("Julia environment", ENVIRONMENT))
        path_within(output, forbidden) &&
            error("dry-run output is inside the $label: $output")
    end
    output
end

function write_toml(path, value)
    (ispath(path) || islink(path)) && error("refusing to overwrite $path")
    open(io -> TOML.print(io, B.toml_safe(value); sorted=true), path, "w")
end

function write_rows(path, rows)
    isempty(rows) && error("cannot write empty table $path")
    (ispath(path) || islink(path)) && error("refusing to overwrite $path")
    open(path, "w") do io
        names = propertynames(first(rows))
        println(io, join(string.(names), ','))
        for row in rows
            println(io, join((value isa AbstractFloat ? @sprintf("%.17g", value) :
                              value isa AbstractVector || value isa Tuple ?
                                  join(value, ';') : string(value)
                              for value in (getproperty(row, name) for name in names)), ','))
        end
    end
end

# --------------------------------------------------------------- provenance

function expected_external_lock_paths()
    paths = filter(!=(EXTERNAL_LOCK_RELATIVE), source_files())
    append!(paths, [joinpath(ENVIRONMENT, name)
                    for name in ("Project.toml", "Manifest.toml")])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT, relative)
                    for relative in keys(SONIQUE_RUNTIME_FILES)])
    append!(paths, [joinpath(R.EXPECTED_SONIQUE_ROOT,
                            JADECORE_RELATIVE_ROOT, relative)
                    for relative in keys(JADECORE_RUNTIME_FILES)])
    append!(paths, [spec.capture_path for spec in values(CASES)])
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
    command = Cmd(Cmd(
        ["sha256sum", "--strict", "-c", EXTERNAL_LOCK_RELATIVE]);
        dir=WORKTREE)
    process = run(pipeline(ignorestatus(command), stdout=stdout, stderr=stderr))
    output = String(take!(stdout))
    errors = String(take!(stderr))
    success(process) || error("external SHA-256 check failed:\n$output$errors")
    isempty(errors) || error("external SHA-256 check wrote stderr:\n$errors")
    expected_output = join(("$(path): OK" for (path, _) in entries), '\n') * "\n"
    output == expected_output ||
        error("external SHA-256 check output differs from the registered entries")
    (; command=EXTERNAL_LOCK_COMMAND,
       lock_path=EXTERNAL_LOCK_RELATIVE,
       lock_sha256=sha_file(EXTERNAL_LOCK),
       entry_count=length(entries), entries=Dict(entries), output,
       output_sha256=bytes2hex(sha256(collect(codeunits(output)))))
end

function assert_invocation(stage::AbstractString)
    stage in STAGES || error("registered stages are $(STAGES)")
    realpath(abspath(PROGRAM_FILE)) ==
        realpath(joinpath(HERE, "run_joint_cbz_temporal_001.jl")) ||
        error("registered runner must be PROGRAM_FILE")
    collect(ARGS) == [stage] || error("registered arguments are exactly [\"$stage\"]")
    realpath(pwd()) == realpath(WORKTREE) || error("wrong working directory")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT ||
        error("wrong SONIQUE_ROOT")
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
    for (relative, expected) in SONIQUE_RUNTIME_FILES
        path = joinpath(sonique_root, relative)
        isfile(path) || error("missing Sonique runtime file $relative")
        observed = sha_file(path)
        observed == expected || error("Sonique runtime file changed: $relative")
        sonique_files[relative] = observed
    end
    jadecore_root = joinpath(sonique_root, JADECORE_RELATIVE_ROOT)
    juna_entrypoint = Base.find_package("JunaCore")
    juna_entrypoint === nothing && error("JunaCore is absent from the environment")
    realpath(jadecore_root) == realpath(dirname(dirname(juna_entrypoint))) ||
        error("loaded JadeCore differs from the frozen Sonique JadeCore")
    jadecore_files = Dict{String,String}()
    for (relative, expected) in JADECORE_RUNTIME_FILES
        path = joinpath(jadecore_root, relative)
        isfile(path) || error("missing JadeCore runtime file $relative")
        observed = sha_file(path)
        observed == expected || error("JadeCore runtime file changed: $relative")
        jadecore_files[relative] = observed
    end
    jadejcade_runtime_files = Dict{String,String}()
    for (relative, expected) in JADEJCADE_RUNTIME_FILES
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
                  if name != "run_joint_cbz_temporal_001.jl")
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
    frozen["run_joint_cbz_temporal_001.jl"] ==
        observed["run_joint_cbz_temporal_001.jl"] ||
        error("card runner hash differs from exact runner")
    observed["joint_cbz_coordinate_admm.jl"] == B.RED001_CORE_SHA256 ||
        error("RED-001 core changed")
    observed["run_joint_cbz_red_001.jl"] == B.RED001_RUNNER_SHA256 ||
        error("RED-001 runner changed")
    observed["jade_red12/joint_parity_admm.jl"] == B.FBDF979_PARITY_SHA256 ||
        error("fbdf979 parity layer changed")
    observed["crc_parity_constraints.jl"] == B.CRC_HELPER_SHA256 ||
        error("CRC helper changed")
    (; julia=string(VERSION), head=EXPECTED_HEAD, branch=BRANCH,
       card_sha256=sha_file(CARD), card_protocol_sha256=CARD_PROTOCOL_SHA256,
       identities=observed, execution=R.execution_record(ARGS),
       jadejcade_runtime_files, external_lock,
       sonique=(; root=sonique_root, head=R.EXPECTED_SONIQUE_HEAD,
           clean_verified=true, files=sonique_files,
           jadecore=(; root=jadecore_root, files=jadecore_files)))
end

function preflight(stage::AbstractString)
    assert_invocation(stage)
    preflight_checks()
end

"""
Compare the frozen identities of this invocation with those of an earlier
stage.  Numerical identities must be equal; harness identities may differ only
for a stage's one permitted re-execution.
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

# ------------------------------------------------------------ reconstruction

function reconstruct_case(spec::CaseSpec, config_path=EXPECTED_CONFIG_PATH,
                          data_dir=EXPECTED_DATA_DIR)
    R.assert_equal(realpath(abspath(config_path)), EXPECTED_CONFIG_PATH, "config path")
    R.assert_equal(realpath(abspath(data_dir)), EXPECTED_DATA_DIR, "data path")
    R.assert_equal(sha_file(config_path), EXPECTED_CONFIG_SHA256, "config hash")
    paper = R.load_paper_support(R.require_sonique())
    Base.invokelatest(reconstruct_case_loaded, spec,
        abspath(config_path), abspath(data_dir), paper)
end

function reconstruct_case_loaded(spec::CaseSpec, config_path, data_dir, paper)
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(config_path)
    R.check_geometry(settings)
    R.assert_equal(settings.nbits, PAYLOAD_BITS, "payload length")
    R.assert_equal(settings.seed, 4, "config seed")
    receivers = R.build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    graph = R.paper_graph_evidence(code)
    R.assert_equal(graph.parity_sha256, EXPECTED_GRAPH_SHA256, "graph hash")
    R.assert_equal(code.n, R.EXPECTED_CODED_BITS, "coded bits")
    R.assert_equal(code.k, MESSAGE_LAST, "message bits")
    R.assert_equal(code.seed, R.EXPECTED_GRAPH_SEED, "graph seed")
    R.assert_equal(length(code.check_vars), R.EXPECTED_CHECKS, "check count")
    R.assert_equal(sum(length, code.check_vars), R.EXPECTED_EDGES, "edge count")
    capture_entry = R.selected_capture(data_dir, spec.capture, support)
    R.assert_equal(capture_entry.path, spec.capture_path, "capture path")
    R.assert_equal(capture_entry.sha256, spec.capture_sha256, "capture hash")
    R.assert_equal(capture_entry.bytes, EXPECTED_CAPTURE_BYTES, "capture bytes")

    layouts = CORE._frame_layouts(candidate, settings.fs)
    R.assert_equal(length(layouts), 5, "OFDM-symbol count")
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = R.acquisition_guard(jade, settings, lfm)
    payload = rand(MersenneTwister(spec.payload_seed), Bool, settings.nbits)
    R.assert_equal(support.sha_payload(payload), spec.payload_sha256, "payload hash")
    transmitted = lfm.wrap(
        JadeJcade.modulate(jade, payload, settings.fc, settings.fs), geometry)
    R.assert_equal(support.sha_signal(transmitted), spec.transmitted_sha256,
        "transmitted hash")
    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=spec.hydrophone, name=spec.name)
    channel_samples = length(support.channel_input(transmitted, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    R.assert_equal(schedule.starts[spec.frame], spec.snapshot, "snapshot")
    guarded = support.apply_capture(capture,
        support.channel_input(transmitted, capture.fs, settings.fs);
        snapshot=schedule.starts[spec.frame])
    replayed = support.modem_output(guarded, capture.fs, settings.fs)
    R.assert_equal(support.sha_signal(replayed), spec.replayed_sha256, "replayed hash")
    reference_power = mean(abs2, replayed)
    R.assert_equal(reference_power, spec.reference_power, "reference power")
    noise_power = reference_power / 10.0^(spec.snr_db / 10.0)
    R.assert_equal(noise_power, spec.noise_power, "noise power")
    noise = sqrt(noise_power) .*
        randn(MersenneTwister(spec.noise_seed), ComplexF64, length(replayed))
    R.assert_equal(support.sha_signal(noise), spec.noise_sha256, "noise hash")
    received = replayed + noise
    R.assert_equal(support.sha_signal(received), spec.received_sha256, "received hash")
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("two-LFM acquisition failed")
    corrected = acquired.waveform
    R.assert_equal(support.sha_signal(corrected), spec.corrected_sha256,
        "corrected hash")

    audit = CORE._SolverDecoderAudit(
        strategy=:r3_parity_admm_temporal_001_construction)
    candidate.decoder_audit === nothing || error("decoder audit already active")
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
    construction_audit.zero || error("case construction called a decoder")
    problem.cfo == selected.cfo && problem.pilot_score == selected.pilot_score ||
        error("pilot-only CFO selection changed")
    R.assert_equal(length(acquisition), spec.acquisition_candidates,
        "acquisition-candidate count")
    R.assert_equal(selected_index, spec.selected_index, "selected acquisition index")
    R.assert_equal(problem.cfo, spec.selected_cfo, "selected CFO")
    R.assert_equal(problem.pilot_score, spec.selected_pilot_score, "selected pilot score")
    R.assert_equal(Tuple(problem.variances), spec.variances, "pilot variances")
    R.assert_equal(length(problem.fixed), R.EXPECTED_CODED_BITS, "fixed mask length")
    R.assert_equal(length(problem.fixed_bits), R.EXPECTED_CODED_BITS, "fixed value length")
    R.assert_equal(count(problem.fixed), R.EXPECTED_FIXED_COORDINATES,
        "fixed-coordinate count")
    R.assert_equal(size(problem.C0), R.EXPECTED_CHANNEL_DIMENSIONS, "channel dimensions")
    R.assert_equal(complex_array_sha256(problem.C0), spec.C0_sha256, "C0 hash")
    R.assert_equal(complex_array_sha256(problem.y), spec.y_sha256, "observation hash")
    active_responses = sum(lp.neighbor_idx[response, carrier] > 0
        for lp in problem.locals for carrier in lp.active
        for response in axes(problem.C0, 1))
    R.assert_equal(active_responses, R.EXPECTED_ACTIVE_RESPONSES, "active response count")
    all(lp.pilot_idx == problem.locals[1].pilot_idx for lp in problem.locals) ||
        error("pilot carriers differ between symbols")
    candidate.frame_crc_bits == 16 || error("candidate CRC changed")
    hashes = (; payload=spec.payload_sha256, transmitted=spec.transmitted_sha256,
        replayed=spec.replayed_sha256, noise=spec.noise_sha256,
        received=spec.received_sha256, corrected=spec.corrected_sha256)
    (; spec, paper, support, lfm, settings, jade, candidate, code, graph, layouts,
       geometry, pilot_guard, payload, transmitted, replayed, noise, received,
       corrected, acquired, observations, acquisition, selected_index, problem,
       capture_entry, snapshot=schedule.starts[spec.frame], reference_power, noise_power,
       hashes, active_responses, construction_forbidden_call_audit=construction_audit)
end

function case_record(case, truth_word_sha256)
    spec = case.spec
    Dict{String,Any}(
        "selection_rule" =>
            "the next capture after the seen ones in file order, hydrophone 1, frame 1, p075 at 18 dB",
        "stage" => spec.stage, "capture" => spec.capture, "capture_name" => spec.name,
        "hydrophone" => spec.hydrophone, "frame" => spec.frame,
        "snapshot" => case.snapshot, "snr_db" => spec.snr_db,
        "capture_path" => spec.capture_path,
        "capture_bytes" => EXPECTED_CAPTURE_BYTES,
        "capture_sha256" => spec.capture_sha256,
        "configuration_path" => EXPECTED_CONFIG_PATH,
        "configuration_sha256" => EXPECTED_CONFIG_SHA256,
        "graph_sha256" => EXPECTED_GRAPH_SHA256,
        "payload_seed" => spec.payload_seed, "noise_seed" => spec.noise_seed,
        "reference_power" => case.reference_power,
        "noise_power" => case.noise_power,
        "acquisition_candidates" => length(case.acquisition),
        "selected_index" => case.selected_index,
        "selected_cfo" => case.problem.cfo,
        "selected_pilot_score" => case.problem.pilot_score,
        "variances" => collect(case.problem.variances),
        "truth_word_sha256" => truth_word_sha256,
        "C0_sha256" => complex_array_sha256(case.problem.C0),
        "observations_sha256" => complex_array_sha256(case.problem.y),
        "case_hashes" => Dict(string(k) => v for (k, v) in pairs(case.hashes)),
        "construction_forbidden_call_audit_zero" =>
            case.construction_forbidden_call_audit.zero)
end

# ------------------------------------------------------------------ profiles

"""
The registered prior of a case and its derivation record: C0, the shared pilot
carriers, the registered pilot variances and the pilot-estimate noise from the
registered noise power.  No word enters.
"""
function registered_prior(problem, noise_power::Real)
    pilot_noise = JT.pilot_noise_variance(problem, noise_power)
    derived = JT.derive_prior(problem; anchor_weight=ANCHOR_WEIGHT, pilot_noise)
    (; prior=derived.prior, records=derived.records, pilot_noise, noise_power=Float64(noise_power),
       config=JT.TemporalConfig(CONFIG, derived.prior),
       quadratic_config=JT.TemporalConfig(QUADRATIC_CONFIG, derived.prior),
       zero_config=JT.TemporalConfig(CONFIG, JT.zero_prior(problem)),
       zero_quadratic_config=JT.TemporalConfig(QUADRATIC_CONFIG, JT.zero_prior(problem)))
end

prior_record(registered) = Dict{String,Any}(
    "rule" => "gain: least-squares complex gain of C0 between adjacent symbols on the shared pilot carriers; innovation: max(mean residual - (sigma_next^2 + |gain|^2 sigma_this^2), max(v_this, v_next)/anchor_weight) with sigma^2 = N noise_power / scale^2; precision: 1/innovation",
    "anchor_weight" => ANCHOR_WEIGHT,
    "noise_power" => registered.noise_power,
    "pilot_noise_variance" => copy(registered.pilot_noise),
    "pairs" => length(registered.prior.precision),
    "gain_real" => real.(registered.prior.gain),
    "gain_imag" => imag.(registered.prior.gain),
    "precision" => copy(registered.prior.precision),
    "records" => [Dict(string(k) => (v isa Complex ? [real(v), imag(v)] : v)
                       for (k, v) in pairs(record)) for record in registered.records],
    "active" => JT.active_prior(registered.prior))

function profile_state_untouched(profile, plan, word)
    profile.state.steps == 0 && profile.state.parity.total_updates == 0 &&
    profile.state.b == Float64.(word) &&
    profile.state.x == 1.0 .- 2.0 .* Float64.(word) &&
    all(iszero, profile.state.parity.dual) &&
    all(profile.state.parity.z[edge] ==
        profile.state.b[plan.parity.variables[edge]]
        for edge in eachindex(plan.parity.variables))
end

function profile_ok(profile, plan, word)
    B.profile_numerical(profile) &&
    profile.maximum_relative_kkt <= PROFILE_TOLERANCE &&
    0.0 < profile.weight_min <= profile.weight_mean <= 1.0 &&
    profile_state_untouched(profile, plan, word)
end

profile_summary(p) = merge(B.profile_summary(p),
    Dict("temporal" => get(p, :temporal, 0.0), "coupled" => get(p, :coupled, false)))

function strict_decision(truth_loss, competitor_loss; numerical_passed=true)
    margin = STRICT_RANKING_RELATIVE_MARGIN *
        max(1.0, abs(Float64(truth_loss)), abs(Float64(competitor_loss)))
    strict = isfinite(truth_loss) && isfinite(competitor_loss) &&
        Float64(truth_loss) + margin < Float64(competitor_loss)
    (; margin, difference=Float64(competitor_loss) - Float64(truth_loss),
       strict_ordering_passed=strict,
       ranking_gate_passed=numerical_passed && strict)
end

function local_change_check(problem, word, truth_totals, delta)
    full = B.fit_totals(problem, B.energy_rows(problem, problem.C0, word), DELTA)
    robust_error = abs(truth_totals.robust + delta.robust - full.robust)
    quadratic_error = abs(truth_totals.quadratic + delta.quadratic - full.quadratic)
    robust_passed = robust_error <= LOCAL_CHANGE_RELATIVE_TOLERANCE *
        max(1.0, abs(full.robust))
    quadratic_passed = quadratic_error <= LOCAL_CHANGE_RELATIVE_TOLERANCE *
        max(1.0, abs(full.quadratic))
    (; robust_error, quadratic_error, robust_passed, quadratic_passed)
end

"""
Profile one competitor under the temporal objective (gating) and under the
unchanged ROBUST objective (the baseline diagnostic), each from the truth's
corresponding profiled channel.
"""
function pair_profile(problem, plan, registered, temporal_truth, robust_truth, word,
                      flips, family, rank, message_bits, c0_robust, c0_quadratic, exact)
    feasibility = B.word_feasibility(problem, plan, word)
    feasibility.length_ok && feasibility.fixed_bits_valid &&
        feasibility.syndrome == 0 || error("$family word $rank is infeasible")
    temporal = JT.profile(problem, plan, word, registered.config;
        start_C=temporal_truth.state.C, tolerance=PROFILE_TOLERANCE,
        max_iterations=PROFILE_MAX_ITERATIONS)
    robust = JR.profile(problem, plan, word, CONFIG;
        start_C=robust_truth.state.C, tolerance=PROFILE_TOLERANCE,
        max_iterations=PROFILE_MAX_ITERATIONS)
    temporal_numerical = profile_ok(temporal, plan, word)
    robust_numerical = profile_ok(robust, plan, word)
    temporal_order = strict_decision(temporal_truth.after.loss, temporal.after.loss;
        numerical_passed=temporal_numerical)
    robust_order = strict_decision(robust_truth.after.loss, robust.after.loss;
        numerical_passed=robust_numerical)
    row = (; family, rank, word_sha256=R.word_sha256(word),
        message_bits=collect(message_bits),
        coded_flips=collect(flips), coded_weight=length(flips),
        ldpc_syndrome=feasibility.syndrome,
        fixed_bits_valid=feasibility.fixed_bits_valid,
        gap_C0_robust=c0_robust, gap_C0_quadratic=c0_quadratic,
        local_change_robust_error=exact.robust_error,
        local_change_quadratic_error=exact.quadratic_error,
        local_change_robust_exact_passed=exact.robust_passed,
        local_change_quadratic_exact_diagnostic=exact.quadratic_passed,
        temporal_profiled_loss=temporal.after.loss,
        temporal_profiled_gap=temporal_order.difference,
        temporal_gap_fit=temporal.robust_fit - temporal_truth.robust_fit,
        temporal_gap_anchor=temporal.anchor - temporal_truth.anchor,
        temporal_gap_smoothness=temporal.smoothness - temporal_truth.smoothness,
        temporal_gap_temporal=temporal.temporal - temporal_truth.temporal,
        temporal_margin=temporal_order.margin,
        temporal_iterations=temporal.iterations,
        temporal_relative_kkt=temporal.maximum_relative_kkt,
        temporal_weight_min=temporal.weight_min,
        temporal_coupled=temporal.coupled,
        temporal_state_untouched=profile_state_untouched(temporal, plan, word),
        temporal_numerical_passed=temporal_numerical,
        temporal_strict_ordering_passed=temporal_order.strict_ordering_passed,
        robust_profiled_loss=robust.after.loss,
        robust_profiled_gap=robust_order.difference,
        robust_gap_fit=robust.robust_fit - robust_truth.robust_fit,
        robust_gap_anchor=robust.anchor - robust_truth.anchor,
        robust_gap_smoothness=robust.smoothness - robust_truth.smoothness,
        robust_iterations=robust.iterations,
        robust_relative_kkt=robust.maximum_relative_kkt,
        robust_state_untouched=profile_state_untouched(robust, plan, word),
        robust_numerical_passed=robust_numerical,
        robust_strict_ordering_passed=robust_order.strict_ordering_passed)
    (; row, word, temporal, robust)
end

function start_independence(problem, plan, registered, word, reference_loss, label)
    independent = JT.profile(problem, plan, word, registered.config;
        start_C=problem.C0, tolerance=PROFILE_TOLERANCE,
        max_iterations=PROFILE_MAX_ITERATIONS)
    difference = abs(independent.after.loss - reference_loss)
    tolerance = START_INDEPENDENCE_RELATIVE_TOLERANCE *
        max(1.0, abs(independent.after.loss), abs(reference_loss))
    state_untouched = profile_state_untouched(independent, plan, word)
    numerical = profile_ok(independent, plan, word)
    (; label, reference_loss,
       independent_loss=independent.after.loss,
       absolute_difference=difference, tolerance,
       state_untouched, numerical_passed=numerical,
       passed=numerical && difference <= tolerance)
end

"""Quadratic-fit-plus-prior diagnostic of one word against the truth's; gates nothing."""
function quadratic_prior_diagnostic(problem, plan, registered, truth_profile, word, label)
    p = JT.profile(problem, plan, word, registered.quadratic_config;
        start_C=truth_profile.state.C, tolerance=PROFILE_TOLERANCE,
        max_iterations=PROFILE_MAX_ITERATIONS)
    order = strict_decision(truth_profile.after.loss, p.after.loss;
        numerical_passed=profile_ok(p, plan, word))
    Dict{String,Any}("label" => label, "word_sha256" => R.word_sha256(word),
        "profiled_loss" => p.after.loss, "profiled_gap" => order.difference,
        "gap_fit" => p.quadratic_fit - truth_profile.quadratic_fit,
        "gap_anchor" => p.anchor - truth_profile.anchor,
        "gap_smoothness" => p.smoothness - truth_profile.smoothness,
        "gap_temporal" => p.temporal - truth_profile.temporal,
        "iterations" => p.iterations, "numerical_passed" => profile_ok(p, plan, word),
        "strict_ordering_passed" => order.strict_ordering_passed)
end

movement_record(problem, C) = begin
    m = JT.channel_movement(problem, C)
    Dict("total" => m.total, "per_symbol" => m.per_symbol,
         "C0_norm_per_symbol" => m.C0_norm_per_symbol)
end

const MEASURED_MARKER = B.MEASURED_MARKER
const TERMINAL_PREREQUISITE_MARKER = "terminal_prerequisite_failure.toml"

"""
The stop rule's failure class.  An ordering defeat (a numerically valid
competitor at or below the numerically valid truth) takes precedence over
every other failed prerequisite.
"""
failure_class_of(gate::Bool, truth_ok::Bool, ordering_failures::Integer) =
    gate ? "none" : (truth_ok && ordering_failures > 0) ? "ordering" : "prerequisite_or_numerical"

"""ROBUST-XFER-001's winning neighbour on Red-2, reproduced under the unchanged objective and re-scored under the temporal one."""
function winner_record(stage_name::AbstractString, reference)
    stage_name == "red2" || return Dict{String,Any}("applicable" => false,
        "robust_loss_bitwise" => true, "ordering_reversed" => true)
    reference === nothing && error("XFER-001's winning neighbour was not profiled")
    Dict{String,Any}("message_bit" => XFER_WINNING_NEIGHBOUR,
        "recorded_robust_loss" => XFER_NEIGHBOUR_1978_ROBUST_LOSS,
        "observed_robust_loss" => reference.robust_loss,
        "robust_loss_bitwise" => reference.robust_loss == XFER_NEIGHBOUR_1978_ROBUST_LOSS,
        "recorded_robust_gap" => XFER_NEIGHBOUR_1978_ROBUST_GAP,
        "observed_robust_gap" => reference.robust_gap,
        "temporal_gap" => reference.temporal_gap,
        "ordering_reversed" => reference.temporal_gap > 0,
        "applicable" => true)
end

"""Every registered number the body uses, for the manifest and for the cross-stage comparison."""
protocol_record() = Dict{String,Any}(
    "data_fit" => "pseudo_huber_of_expected_residual_energy", "delta" => DELTA,
    "expected_variance_weight" => CONFIG.jc.expected_variance_weight,
    "channel_anchor_weight" => CONFIG.jc.channel_anchor_weight,
    "channel_smoothness_weight" => CONFIG.jc.channel_smoothness_weight,
    "beta" => CONFIG.jc.beta, "rho" => CONFIG.jc.rho,
    "channel_prior" => "cross-symbol innovation of C, pilot-derived gain and precision",
    "prior_anchor_weight" => ANCHOR_WEIGHT,
    "profile_kkt_tolerance" => PROFILE_TOLERANCE,
    "profile_max_iterations" => PROFILE_MAX_ITERATIONS,
    "start_independence_relative_tolerance" => START_INDEPENDENCE_RELATIVE_TOLERANCE,
    "local_change_relative_tolerance" => LOCAL_CHANGE_RELATIVE_TOLERANCE,
    "strict_ranking_relative_margin" => STRICT_RANKING_RELATIVE_MARGIN,
    "neighbours" => NEIGHBOUR_COUNT, "search_M" => SEARCH_M, "general_K" => SEARCH_K,
    "legacy_stress_bit" => LEGACY_STRESS_BIT, "legacy_stress_K" => LEGACY_STRESS_K,
    "payload_bits" => PAYLOAD_BITS, "framed_offset" => FRAMED_OFFSET,
    "message_first" => MESSAGE_FIRST, "message_last" => MESSAGE_LAST,
    "xfer_truth_robust_loss" => XFER_TRUTH_ROBUST_LOSS,
    "xfer_truth_robust_channel_sha256" => XFER_TRUTH_ROBUST_CHANNEL_SHA256,
    "xfer_neighbour_1978_robust_loss" => XFER_NEIGHBOUR_1978_ROBUST_LOSS,
    "xfer_winning_neighbour" => XFER_WINNING_NEIGHBOUR,
    "cases" => Dict(name => Dict{String,Any}(
        "capture" => spec.capture, "name" => spec.name, "hydrophone" => spec.hydrophone,
        "frame" => spec.frame, "snapshot" => spec.snapshot, "snr_db" => spec.snr_db,
        "payload_seed" => spec.payload_seed, "noise_seed" => spec.noise_seed,
        "capture_sha256" => spec.capture_sha256, "truth_word_sha256" => spec.truth_word_sha256,
        "C0_sha256" => spec.C0_sha256, "y_sha256" => spec.y_sha256,
        "variances" => collect(spec.variances), "noise_power" => spec.noise_power,
        "reference_power" => spec.reference_power) for (name, spec) in CASES))

"""A record as TOML writes and reads it back, so that two records compare after a round trip."""
toml_round_trip(value) = TOML.parse(sprint(io -> TOML.print(io, B.toml_safe(value); sorted=true)))

# ------------------------------------------------------------------ the body

function ranking_body(stage, case; mark_measured=true)
    spec = case.spec
    problem = case.problem
    plan = JR.JC.prepare(problem)
    red_plan = R.JC.prepare(problem)
    layout = B.layout_checks(case)
    truth = R.full_codeword(case.candidate, case.code, case.payload).word
    truth_word_sha256 = R.word_sha256(truth)
    R.assert_equal(truth_word_sha256, spec.truth_word_sha256, "truth-word hash")
    truth_feasibility = B.word_feasibility(problem, plan, truth)
    truth_crc = R.acceptance_predicate(case.candidate, case.code, truth, PAYLOAD_BITS)
    feasibility_passed = truth_feasibility.length_ok &&
        truth_feasibility.fixed_bits_valid &&
        truth_feasibility.syndrome == 0 && truth_crc
    structure = B.check_structure(problem)
    constraints = CRC.crc_constraints(
        payload_bits=PAYLOAD_BITS, framed_offset=FRAMED_OFFSET)
    # The prior: pilots and C0 only, before any word is scored.
    registered = registered_prior(problem, case.noise_power)
    prior_ok = JT.active_prior(registered.prior) &&
        all(isfinite, registered.prior.gain) &&
        all(p -> isfinite(p) && p > 0, registered.prior.precision) &&
        length(registered.prior.precision) == 4
    write_toml(joinpath(stage, "prior.toml"), merge(prior_record(registered),
        Dict("prior_prerequisites_passed" => prior_ok)))
    preprofile_passed = layout.passed && feasibility_passed &&
        structure.identity_parity && prior_ok
    if !preprofile_passed
        write_toml(joinpath(stage, "prerequisite.toml"), Dict(
            "case" => case_record(case, truth_word_sha256),
            "layout" => layout,
            "feasibility" => Dict(
                "length_ok" => truth_feasibility.length_ok,
                "fixed_bits_valid" => truth_feasibility.fixed_bits_valid,
                "ldpc_syndrome" => truth_feasibility.syndrome,
                "crc_valid" => truth_crc,
                "passed" => feasibility_passed),
            "identity_parity_structure_passed" => structure.identity_parity,
            "prior_prerequisites_passed" => prior_ok,
            "preprofile_prerequisites_passed" => false,
            "measured_work_started" => false))
        # A case prerequisite failed before the marker: terminal and inconclusive,
        # not an implementation failure; no re-execution.
        write_toml(joinpath(stage, TERMINAL_PREREQUISITE_MARKER), Dict(
            "written_utc" => utc(), "preprofile_prerequisites_passed" => false,
            "layout_passed" => layout.passed, "feasibility_passed" => feasibility_passed,
            "identity_parity_structure_passed" => structure.identity_parity,
            "prior_prerequisites_passed" => prior_ok))
        error("truth/layout/identity-parity/prior prerequisite failed")
    end
    mark_measured && write_toml(joinpath(stage, MEASURED_MARKER), Dict(
        "started_utc" => utc(),
        "first_measured_computation" => "zero-prior delta=Inf truth profile (reduction)"))

    # Reductions: with every precision zero the temporal profile is ROBUST-001's,
    # and at delta = Inf it is RED-001's; both bitwise, on the truth and the
    # position-2264 canary.
    quadratic_zero_truth = JT.profile(problem, plan, truth, registered.zero_quadratic_config;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    red_truth = R.profile_word(problem, red_plan, truth, :truth)
    canary_flips = B.codeword_flips(structure, (LEGACY_STRESS_BIT,))
    canary_word = B.flipped(truth, canary_flips)
    quadratic_zero_canary = JT.profile(problem, plan, canary_word, registered.zero_quadratic_config;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    red_canary = R.profile_word(problem, red_plan, canary_word, :canary_2264)
    robust_truth = JR.profile(problem, plan, truth, CONFIG;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    zero_truth = JT.profile(problem, plan, truth, registered.zero_config;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    reduction = (;
        quadratic_truth_loss_bitwise=quadratic_zero_truth.after.loss == red_truth.after.loss,
        quadratic_truth_channel_bitwise=quadratic_zero_truth.state.C == red_truth.state.C,
        quadratic_truth_one_iteration=quadratic_zero_truth.iterations == 1,
        quadratic_truth_numerical=profile_ok(quadratic_zero_truth, plan, truth),
        quadratic_canary_loss_bitwise=quadratic_zero_canary.after.loss == red_canary.after.loss,
        quadratic_canary_channel_bitwise=quadratic_zero_canary.state.C == red_canary.state.C,
        quadratic_canary_one_iteration=quadratic_zero_canary.iterations == 1,
        quadratic_canary_numerical=profile_ok(quadratic_zero_canary, plan, canary_word),
        robust_truth_loss_bitwise=zero_truth.after.loss == robust_truth.after.loss,
        robust_truth_channel_bitwise=zero_truth.state.C == robust_truth.state.C,
        robust_truth_iterations_equal=zero_truth.iterations == robust_truth.iterations,
        robust_truth_numerical=profile_ok(robust_truth, plan, truth),
        zero_prior_uncoupled=!zero_truth.coupled && zero_truth.temporal == 0.0)
    reduction_passed = all(values(reduction))

    # Red-2 only: the unchanged ROBUST objective must reproduce XFER-001's recorded
    # truth loss and channel, bitwise, before the new objective is scored.
    xfer = spec.stage == "red2" ? (;
        truth_loss_bitwise=robust_truth.after.loss == XFER_TRUTH_ROBUST_LOSS,
        truth_channel_sha256_equal=complex_array_sha256(robust_truth.state.C) ==
            XFER_TRUTH_ROBUST_CHANNEL_SHA256,
        recorded_truth_loss=XFER_TRUTH_ROBUST_LOSS,
        observed_truth_loss=robust_truth.after.loss,
        applicable=true) :
        (; truth_loss_bitwise=true, truth_channel_sha256_equal=true,
           recorded_truth_loss=NaN, observed_truth_loss=robust_truth.after.loss,
           applicable=false)
    xfer_truth_passed = xfer.truth_loss_bitwise && xfer.truth_channel_sha256_equal

    # The truth under the temporal objective (gating reference) and the
    # quadratic-plus-prior diagnostic.
    temporal_truth = JT.profile(problem, plan, truth, registered.config;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    temporal_truth_ok = profile_ok(temporal_truth, plan, truth)
    quadratic_prior_truth = JT.profile(problem, plan, truth, registered.quadratic_config;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    R.write_complex_array(joinpath(stage, "profiled_truth_temporal_channel.bin"),
        temporal_truth.state.C)
    R.write_complex_array(joinpath(stage, "profiled_truth_robust_channel.bin"),
        robust_truth.state.C)
    truth_state = (;
        temporal=profile_state_untouched(temporal_truth, plan, truth),
        robust=profile_state_untouched(robust_truth, plan, truth),
        zero=profile_state_untouched(zero_truth, plan, truth),
        quadratic_zero=profile_state_untouched(quadratic_zero_truth, plan, truth),
        quadratic_zero_canary=profile_state_untouched(quadratic_zero_canary, plan, canary_word),
        quadratic_prior=profile_state_untouched(quadratic_prior_truth, plan, truth),
        red_quadratic=profile_state_untouched(red_truth, red_plan, truth),
        red_quadratic_canary=profile_state_untouched(red_canary, red_plan, canary_word))
    truth_prerequisites_passed = reduction_passed && xfer_truth_passed &&
        temporal_truth_ok && all(values(truth_state))
    truth_innovation = JT.temporal_term(problem, temporal_truth.state.C,
        JT.TemporalPrior(registered.prior.gain, ones(length(registered.prior.gain)))).pairs
    robust_innovation = JT.temporal_term(problem, robust_truth.state.C,
        JT.TemporalPrior(registered.prior.gain, ones(length(registered.prior.gain)))).pairs
    write_toml(joinpath(stage, "prerequisite.toml"), Dict(
        "case" => case_record(case, truth_word_sha256),
        "layout" => layout,
        "feasibility" => Dict(
            "length_ok" => truth_feasibility.length_ok,
            "fixed_bits_valid" => truth_feasibility.fixed_bits_valid,
            "ldpc_syndrome" => truth_feasibility.syndrome,
            "crc_valid" => truth_crc,
            "passed" => feasibility_passed),
        "identity_parity_structure_passed" => structure.identity_parity,
        "prior_prerequisites_passed" => prior_ok,
        "reduction" => reduction,
        "reduction_passed" => reduction_passed,
        "xfer_reproduction" => xfer,
        "xfer_reproduction_passed" => xfer_truth_passed,
        "truth_temporal_profile" => profile_summary(temporal_truth),
        "truth_robust_profile" => profile_summary(robust_truth),
        "truth_quadratic_prior_profile" => profile_summary(quadratic_prior_truth),
        "truth_state_untouched" => truth_state,
        "truth_temporal_numerical_passed" => temporal_truth_ok,
        "truth_temporal_channel_sha256" =>
            complex_array_sha256(temporal_truth.state.C),
        "truth_robust_channel_sha256" =>
            complex_array_sha256(robust_truth.state.C),
        "truth_channel_movement" => Dict(
            "temporal" => movement_record(problem, temporal_truth.state.C),
            "robust" => movement_record(problem, robust_truth.state.C)),
        "truth_innovation_per_pair" => Dict(
            "temporal_profile" => truth_innovation,
            "robust_profile" => robust_innovation),
        "preprofile_prerequisites_passed" => preprofile_passed,
        "truth_prerequisites_passed" => truth_prerequisites_passed,
        "measured_work_started" => mark_measured))
    reduction_passed || error("zero-prior / delta=Inf reduction prerequisite failed")
    xfer_truth_passed || error("XFER-001 truth reproduction prerequisite failed")
    temporal_truth_ok || error("temporal truth profile prerequisite failed")
    all(values(truth_state)) || error("truth profile mutated receiver state")

    # Red-2 only: XFER-001's winning neighbour reproduced bitwise under the unchanged
    # objective, before any competitor is scored under the temporal objective.
    winner_check = if spec.stage == "red2"
        flips = B.codeword_flips(structure, (XFER_WINNING_NEIGHBOUR,))
        word = B.flipped(truth, flips)
        p = JR.profile(problem, plan, word, CONFIG; start_C=robust_truth.state.C,
            tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
        (; applicable=true, message_bit=XFER_WINNING_NEIGHBOUR,
           observed_robust_loss=p.after.loss, recorded_robust_loss=XFER_NEIGHBOUR_1978_ROBUST_LOSS,
           robust_loss_bitwise=p.after.loss == XFER_NEIGHBOUR_1978_ROBUST_LOSS,
           numerical_passed=profile_ok(p, plan, word))
    else
        (; applicable=false, message_bit=0, observed_robust_loss=NaN, recorded_robust_loss=NaN,
           robust_loss_bitwise=true, numerical_passed=true)
    end
    winner_reproduced = winner_check.robust_loss_bitwise && winner_check.numerical_passed
    write_toml(joinpath(stage, "xfer_reproduction.toml"), Dict(
        "truth" => xfer, "winning_neighbour" => winner_check,
        "passed" => xfer_truth_passed && winner_reproduced))
    winner_reproduced || error("XFER-001 winning-neighbour reproduction prerequisite failed")

    truth_weights = JR.weights(problem, temporal_truth.state, CONFIG)
    weight_rows = NamedTuple[]
    for (symbol, lp) in enumerate(problem.locals), carrier in lp.active
        row = B.row_of(problem, symbol, carrier)
        push!(weight_rows, (; symbol, bin=carrier, energy=truth_weights.E[row],
            weight=truth_weights.w[row],
            is_pilot=carrier in Set(case.layouts[symbol].pilot_idx)))
    end
    sort!(weight_rows; by=row -> (row.weight, row.symbol, row.bin))
    write_rows(joinpath(stage, "truth_weights.csv"), weight_rows[1:40])

    # Every minimum-weight neighbour: exact C0 changes (unchanged by the prior,
    # which is constant across words at C0), then both profiles.
    bitmap = B.bit_map(problem)
    symbols = B.symbols_for(problem, truth)
    energies = B.energy_rows(problem, problem.C0, truth)
    truth_C0 = B.fit_totals(problem, energies, DELTA)
    neighbours = NamedTuple[]
    canary_reference = nothing
    winner_reference = nothing
    closest_temporal = nothing
    closest_robust = nothing
    started = time()
    for (rank, bit) in enumerate(MESSAGE_FIRST:MESSAGE_LAST)
        flips = B.codeword_flips(structure, (bit,))
        word = B.flipped(truth, flips)
        delta = B.fit_delta(problem, bitmap, problem.C0, symbols, energies, flips, DELTA)
        exact = local_change_check(problem, word, truth_C0, delta)
        record = pair_profile(problem, plan, registered, temporal_truth, robust_truth,
            word, flips, "neighbour", rank, (bit,), delta.robust, delta.quadratic, exact)
        push!(neighbours, record.row)
        compact = (; word=copy(word), temporal_loss=record.temporal.after.loss,
            robust_loss=record.robust.after.loss,
            temporal_gap=record.row.temporal_profiled_gap,
            robust_gap=record.row.robust_profiled_gap,
            family=record.row.family, message_bits=copy(record.row.message_bits))
        bit == LEGACY_STRESS_BIT && (canary_reference = compact)
        bit == XFER_WINNING_NEIGHBOUR && spec.stage == "red2" && (winner_reference = compact)
        (closest_temporal === nothing || compact.temporal_gap < closest_temporal.temporal_gap) &&
            (closest_temporal = compact)
        (closest_robust === nothing || compact.robust_gap < closest_robust.robust_gap) &&
            (closest_robust = compact)
        if rank % 100 == 0 || rank == NEIGHBOUR_COUNT
            println("  neighbours: $rank/$NEIGHBOUR_COUNT; elapsed ",
                round(time() - started; digits=1), " s; min temporal gap ",
                closest_temporal.temporal_gap, "; min robust gap ", closest_robust.robust_gap)
            flush(stdout)
            GC.gc(false)
        end
    end
    write_rows(joinpath(stage, "neighbours.csv"), neighbours)

    syndrome_of(bit) = constraints.syndromes[bit - FRAMED_OFFSET]
    selected = sort(neighbours;
        by=row -> (row.gap_C0_robust, only(row.message_bits)))[1:SEARCH_M]
    selected_bits = [only(row.message_bits) for row in selected]
    function score_quads(quads)
        rows = NamedTuple[]
        for quad in quads
            flips = B.codeword_flips(structure, quad)
            word = B.flipped(truth, flips)
            feasibility = B.word_feasibility(problem, plan, word)
            delta = B.fit_delta(
                problem, bitmap, problem.C0, symbols, energies, flips, DELTA)
            push!(rows, (; quad, flips, word_sha256=R.word_sha256(word),
                feasible=feasibility.length_ok && feasibility.fixed_bits_valid &&
                    feasibility.syndrome == 0 &&
                    R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS),
                gap_C0_robust=delta.robust,
                gap_C0_quadratic=delta.quadratic,
                robust_C0_finite=isfinite(delta.robust),
                quadratic_C0_finite=isfinite(delta.quadratic)))
        end
        sort!(rows; by=row -> row.quad)
    end
    general = score_quads(B.zero_syndrome_quads(selected_bits, syndrome_of))
    legacy = score_quads(B.zero_syndrome_quads_containing(
        collect(MESSAGE_FIRST:MESSAGE_LAST), LEGACY_STRESS_BIT, syndrome_of))
    !isempty(general) &&
        write_rows(joinpath(stage, "general_quads_C0.csv"), general)
    !isempty(legacy) &&
        write_rows(joinpath(stage, "legacy_2264_quads_C0.csv"), legacy)
    general_robust_C0_finite = all(row -> row.robust_C0_finite, general)
    legacy_robust_C0_finite = all(row -> row.robust_C0_finite, legacy)
    general_quadratic_C0_finite = all(row -> row.quadratic_C0_finite, general)
    legacy_quadratic_C0_finite = all(row -> row.quadratic_C0_finite, legacy)
    all_enumerated_quads_feasible =
        all(row -> row.feasible, general) && all(row -> row.feasible, legacy)
    negative_general = count(row -> row.gap_C0_robust <= 0, general)
    negative_legacy = count(row -> row.gap_C0_robust <= 0, legacy)
    nonpositive_C0_fits_registered_K =
        negative_general <= SEARCH_K && negative_legacy <= LEGACY_STRESS_K
    enumeration_prerequisites_passed =
        length(general) >= SEARCH_K && length(legacy) >= LEGACY_STRESS_K &&
        general_robust_C0_finite && legacy_robust_C0_finite &&
        all_enumerated_quads_feasible && nonpositive_C0_fits_registered_K
    write_toml(joinpath(stage, "enumeration.toml"), Dict(
        "general_patterns" => length(general),
        "legacy_patterns" => length(legacy),
        "general_robust_C0_finite" => general_robust_C0_finite,
        "legacy_robust_C0_finite" => legacy_robust_C0_finite,
        "general_quadratic_C0_finite_diagnostic" => general_quadratic_C0_finite,
        "legacy_quadratic_C0_finite_diagnostic" => legacy_quadratic_C0_finite,
        "all_enumerated_quads_feasible" => all_enumerated_quads_feasible,
        "general_nonpositive_C0" => negative_general,
        "legacy_nonpositive_C0" => negative_legacy,
        "nonpositive_C0_fits_registered_K" => nonpositive_C0_fits_registered_K,
        "prerequisites_passed" => enumeration_prerequisites_passed))
    enumeration_prerequisites_passed ||
        error("weight-four enumeration prerequisite failed before selection")
    general_ranked = sort(copy(general); by=row -> (row.gap_C0_robust, row.quad))
    legacy_ranked = sort(copy(legacy); by=row -> (row.gap_C0_robust, row.quad))

    competitors = NamedTuple[]
    for (family, rows, count_) in
            (("general", general_ranked, SEARCH_K),
             ("legacy_2264_stress", legacy_ranked, LEGACY_STRESS_K))
        for (rank, source) in enumerate(rows[1:count_])
            word = B.flipped(truth, source.flips)
            delta = (; robust=source.gap_C0_robust, quadratic=source.gap_C0_quadratic)
            exact = local_change_check(problem, word, truth_C0, delta)
            record = pair_profile(problem, plan, registered, temporal_truth, robust_truth,
                word, source.flips, family, rank, source.quad,
                source.gap_C0_robust, source.gap_C0_quadratic, exact)
            push!(competitors, record.row)
            compact = (; word=copy(word), temporal_loss=record.temporal.after.loss,
                robust_loss=record.robust.after.loss,
                temporal_gap=record.row.temporal_profiled_gap,
                robust_gap=record.row.robust_profiled_gap,
                family=record.row.family, message_bits=copy(record.row.message_bits))
            compact.temporal_gap < closest_temporal.temporal_gap && (closest_temporal = compact)
            compact.robust_gap < closest_robust.robust_gap && (closest_robust = compact)
        end
    end
    write_rows(joinpath(stage, "competitors.csv"), competitors)

    all_rows = vcat(neighbours, competitors)
    general_word_hashes = Set(row.word_sha256 for row in competitors
                              if row.family == "general")
    legacy_word_hashes = Set(row.word_sha256 for row in competitors
                             if row.family == "legacy_2264_stress")
    overlap_word_hashes = sort!(collect(intersect(general_word_hashes, legacy_word_hashes)))
    unique_word_hashes = sort!(unique([row.word_sha256 for row in all_rows]))
    unique_word_identity_sha256 = bytes2hex(sha256(collect(codeunits(
        join(unique_word_hashes, '\n') * "\n"))))
    write_rows(joinpath(stage, "unique_word_hashes.csv"),
        [(; word_sha256=digest) for digest in unique_word_hashes])
    word_identities = Dict(
        "registered_rows" => length(all_rows),
        "unique_word_count" => length(unique_word_hashes),
        "unique_word_identity_sha256" => unique_word_identity_sha256,
        "general_legacy_overlap_count" => length(overlap_word_hashes),
        "general_legacy_overlap_word_sha256" => overlap_word_hashes)
    write_toml(joinpath(stage, "word_identities.toml"), word_identities)
    canary_reference === nothing && error("legacy canary was not profiled")
    closest_temporal === nothing && error("no competitor was profiled")
    canary_start = start_independence(problem, plan, registered, canary_reference.word,
        canary_reference.temporal_loss, "legacy_2264_canary")
    closest_start = start_independence(problem, plan, registered, closest_temporal.word,
        closest_temporal.temporal_loss,
        "closest:" * closest_temporal.family * ":" * join(closest_temporal.message_bits, ";"))
    write_toml(joinpath(stage, "start_independence.toml"),
        Dict("legacy_2264_canary" => canary_start, "temporal_closest" => closest_start))

    # Red-2 only: XFER-001's winning neighbour, reproduced under the unchanged
    # objective (bitwise) and re-scored under the temporal objective.
    winner = winner_record(spec.stage, winner_reference)
    winner["robust_loss_bitwise"] === true || error("the table's winning-neighbour profile differs from the early reproduction")

    # Non-gating quadratic-plus-prior diagnostics on a few registered words.
    diagnostics = Dict{String,Any}(
        "truth" => profile_summary(quadratic_prior_truth),
        "legacy_2264_canary" => quadratic_prior_diagnostic(problem, plan, registered,
            quadratic_prior_truth, canary_reference.word, "legacy_2264_canary"),
        "temporal_closest" => quadratic_prior_diagnostic(problem, plan, registered,
            quadratic_prior_truth, closest_temporal.word,
            "closest:" * closest_temporal.family * ":" * join(closest_temporal.message_bits, ";")),
        "robust_closest" => quadratic_prior_diagnostic(problem, plan, registered,
            quadratic_prior_truth, closest_robust.word,
            "closest:" * closest_robust.family * ":" * join(closest_robust.message_bits, ";")))
    if winner_reference !== nothing
        diagnostics["xfer_winning_neighbour"] = quadratic_prior_diagnostic(problem, plan,
            registered, quadratic_prior_truth, winner_reference.word, "neighbour_1978")
    end
    write_toml(joinpath(stage, "quadratic_prior_diagnostics.toml"), diagnostics)

    neighbours_complete = length(neighbours) == NEIGHBOUR_COUNT &&
        all(row -> row.coded_weight == 15, neighbours)
    competitors_complete =
        count(row -> row.family == "general", competitors) == SEARCH_K &&
        count(row -> row.family == "legacy_2264_stress", competitors) == LEGACY_STRESS_K
    all_words_feasible = all(row -> row.ldpc_syndrome == 0 && row.fixed_bits_valid, all_rows) &&
        all(row -> row.feasible, general) && all(row -> row.feasible, legacy)
    local_exact = all(row -> row.local_change_robust_exact_passed, all_rows) &&
        length(all_rows) == NEIGHBOUR_COUNT + SEARCH_K + LEGACY_STRESS_K
    quadratic_local_exact = all(row -> row.local_change_quadratic_exact_diagnostic, all_rows)
    temporal_numerical = all(row -> row.temporal_numerical_passed, all_rows)
    robust_numerical = all(row -> row.robust_numerical_passed, all_rows)
    temporal_strict = all(row -> row.temporal_strict_ordering_passed, all_rows)
    robust_strict = all(row -> row.robust_strict_ordering_passed, all_rows)
    start_independence_passed = canary_start.passed && closest_start.passed
    construction_audit_zero = case.construction_forbidden_call_audit.zero
    no_receiver_state_updates =
        all(values(truth_state)) &&
        all(row -> row.temporal_state_untouched && row.robust_state_untouched, all_rows) &&
        canary_start.state_untouched && closest_start.state_untouched
    all_coupled = all(row -> row.temporal_coupled, all_rows) && temporal_truth.coupled
    prerequisites = layout.passed && feasibility_passed && prior_ok && reduction_passed &&
        xfer_truth_passed && winner_reproduced && temporal_truth_ok && neighbours_complete &&
        competitors_complete && all_words_feasible && local_exact &&
        enumeration_prerequisites_passed && temporal_numerical && all_coupled &&
        nonpositive_C0_fits_registered_K && start_independence_passed &&
        construction_audit_zero && no_receiver_state_updates
    gate = prerequisites && temporal_strict
    ordering_failures = count(row -> row.temporal_numerical_passed &&
        !row.temporal_strict_ordering_passed, all_rows)
    failure_class = failure_class_of(gate, temporal_truth_ok, ordering_failures)
    minimum_temporal_gap = minimum(row.temporal_profiled_gap for row in all_rows)
    minimum_robust_gap = minimum(row.robust_profiled_gap for row in all_rows)

    Dict{String,Any}(
        "case" => case_record(case, truth_word_sha256),
        "classification" => "objective-only ranking under the temporal prior",
        "objective_blind_to_scoring" => spec.stage == "red3",
        "seen_case" => spec.stage == "red2",
        "globally_unseen_case_claimed" => false,
        "receiver_run" => false, "jade_control_run" => false,
        "decoder_calls" => 0, "bp_calls" => 0, "minsum_calls" => 0,
        "bit_block_calls" => 0, "admm_updates" => 0,
        "truth_regenerated" => true,
        "measured_work_started" => mark_measured && ispath(joinpath(stage, MEASURED_MARKER)),
        "layout" => layout,
        "identity_parity_structure_passed" => structure.identity_parity,
        "dimensions" => Dict(
            "coded_bits" => case.code.n,
            "message_bits" => case.code.k,
            "checks" => length(case.code.check_vars),
            "edges" => sum(length, case.code.check_vars),
            "fixed_coordinates" => count(problem.fixed),
            "channel_dimensions" => collect(size(problem.C0)),
            "active_channel_responses" => case.active_responses),
        "prior" => prior_record(registered),
        "prior_prerequisites_passed" => prior_ok,
        "feasibility_passed" => feasibility_passed,
        "reduction" => reduction, "reduction_passed" => reduction_passed,
        "xfer_reproduction" => xfer,
        "xfer_reproduction_passed" => xfer_truth_passed && winner_reproduced,
        "xfer_winning_neighbour_reproduction" => winner_check,
        "xfer_winning_neighbour" => winner,
        "truth_temporal_profile" => profile_summary(temporal_truth),
        "truth_robust_profile" => profile_summary(robust_truth),
        "truth_quadratic_prior_profile" => profile_summary(quadratic_prior_truth),
        "truth_channel_movement" => Dict(
            "temporal" => movement_record(problem, temporal_truth.state.C),
            "robust" => movement_record(problem, robust_truth.state.C)),
        "truth_innovation_per_pair" => Dict(
            "temporal_profile" => truth_innovation, "robust_profile" => robust_innovation),
        "truth_state_untouched" => truth_state,
        "neighbours" => Dict(
            "count" => length(neighbours), "complete" => neighbours_complete,
            "minimum_temporal_profiled_gap" =>
                minimum(row.temporal_profiled_gap for row in neighbours),
            "minimum_robust_profiled_gap" =>
                minimum(row.robust_profiled_gap for row in neighbours),
            "temporal_ordering_failures" => count(row -> row.temporal_numerical_passed &&
                !row.temporal_strict_ordering_passed, neighbours),
            "robust_ordering_failures" => count(row -> row.robust_numerical_passed &&
                !row.robust_strict_ordering_passed, neighbours),
            "maximum_temporal_iterations" => maximum(row.temporal_iterations for row in neighbours),
            "mean_temporal_iterations" => mean(row.temporal_iterations for row in neighbours)),
        "breadth" => Dict(
            "search_M" => SEARCH_M, "general_K" => SEARCH_K,
            "legacy_stress_bit" => LEGACY_STRESS_BIT,
            "legacy_stress_K" => LEGACY_STRESS_K,
            "general_patterns" => length(general),
            "legacy_patterns" => length(legacy),
            "general_nonpositive_C0" => negative_general,
            "legacy_nonpositive_C0" => negative_legacy,
            "general_robust_C0_finite" => general_robust_C0_finite,
            "legacy_robust_C0_finite" => legacy_robust_C0_finite,
            "general_quadratic_C0_finite_diagnostic" => general_quadratic_C0_finite,
            "legacy_quadratic_C0_finite_diagnostic" => legacy_quadratic_C0_finite,
            "all_enumerated_quads_feasible" => all_enumerated_quads_feasible,
            "enumeration_prerequisites_passed" => enumeration_prerequisites_passed,
            "nonpositive_C0_quads_all_profiled" => nonpositive_C0_fits_registered_K,
            "competitors_complete" => competitors_complete,
            "minimum_temporal_profiled_gap" =>
                minimum(row.temporal_profiled_gap for row in competitors),
            "minimum_robust_profiled_gap" =>
                minimum(row.robust_profiled_gap for row in competitors)),
        "word_identities" => word_identities,
        "start_independence" => Dict(
            "legacy_2264_canary" => canary_start, "temporal_closest" => closest_start),
        "start_independence_passed" => start_independence_passed,
        "closest_temporal" => Dict("family" => closest_temporal.family,
            "message_bits" => closest_temporal.message_bits,
            "temporal_gap" => closest_temporal.temporal_gap,
            "robust_gap" => closest_temporal.robust_gap),
        "closest_robust" => Dict("family" => closest_robust.family,
            "message_bits" => closest_robust.message_bits,
            "temporal_gap" => closest_robust.temporal_gap,
            "robust_gap" => closest_robust.robust_gap),
        "all_words_feasible" => all_words_feasible,
        "local_changes_exact_passed" => local_exact,
        "quadratic_local_changes_exact_diagnostic" => quadratic_local_exact,
        "temporal_profiles_numerical_passed" => temporal_numerical,
        "temporal_profiles_all_coupled" => all_coupled,
        "robust_profiles_numerical_diagnostic" => robust_numerical,
        "temporal_strict_ordering_passed" => temporal_strict,
        "robust_strict_ordering_diagnostic" => robust_strict,
        "minimum_temporal_profiled_gap" => minimum_temporal_gap,
        "minimum_robust_profiled_gap" => minimum_robust_gap,
        "construction_decoder_audit_zero" => construction_audit_zero,
        "no_receiver_state_updates" => no_receiver_state_updates,
        "ordering_failures" => ordering_failures,
        "prerequisites_passed" => prerequisites,
        "failure_class" => failure_class,
        "ranking_gate_passed" => gate, "gate_passed" => gate,
        "stopped_before_receiver" => true, "receiver_authorized" => false,
        "next_stage_authorized" => spec.stage == "red2" && gate,
        "stop_rule" => gate ?
            (spec.stage == "red2" ?
                "Red-2 causal gate passed; the Red-3 stage may run; no receiver" :
                "terminal one-case blind ranking pass; stop before any receiver") :
            failure_class == "ordering" ?
                "terminal negative result: this frozen prior is closed; no tuning, no other case, no receiver" :
                "terminal inconclusive numerical/prerequisite failure; no rerun")
end

# ----------------------------------------------------------------- archives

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
    append!(files, keys(JADEJCADE_RUNTIME_FILES))
    push!(files, "Project.toml")
    sort!(unique(files))
end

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

function archive_sonique_sources(stage, provenance)
    runtime_entries = Dict{String,String}()
    for (relative, digest) in provenance.sonique.files
        source = joinpath(provenance.sonique.root, relative)
        target = joinpath(stage, "source", "Sonique", relative)
        mkpath(dirname(target))
        cp(source, target)
        sha_file(target) == digest ||
            error("archived Sonique source hash mismatch for $relative")
        runtime_entries[relative] = digest
    end
    jadecore_entries = Dict{String,String}()
    for (relative, digest) in provenance.sonique.jadecore.files
        source = joinpath(provenance.sonique.jadecore.root, relative)
        target = joinpath(stage, "source", "Sonique", JADECORE_RELATIVE_ROOT, relative)
        mkpath(dirname(target))
        cp(source, target)
        sha_file(target) == digest ||
            error("archived JadeCore source hash mismatch for $relative")
        jadecore_entries[relative] = digest
    end
    (; runtime=runtime_entries, jadecore=jadecore_entries)
end

function archive_external_lock_evidence(stage, evidence)
    directory = joinpath(stage, "provenance")
    mkpath(directory)
    lock_target = joinpath(directory, basename(EXTERNAL_LOCK))
    cp(EXTERNAL_LOCK, lock_target)
    sha_file(lock_target) == evidence.lock_sha256 ||
        error("archived external lock hash mismatch")
    check_target = joinpath(directory, "sha256sum-check.txt")
    open(check_target, "w") do io
        write(io, evidence.output)
    end
    sha_file(check_target) == evidence.output_sha256 ||
        error("archived sha256sum output hash mismatch")
    Dict(
        "command" => evidence.command,
        "entry_count" => evidence.entry_count,
        "lock_path" => evidence.lock_path,
        "lock_sha256" => evidence.lock_sha256,
        "archived_lock" => relpath(lock_target, stage),
        "check_output_sha256" => evidence.output_sha256,
        "archived_check_output" => relpath(check_target, stage))
end

function hash_outputs(stage)
    result = Dict{String,String}()
    for (root, _, names) in walkdir(stage), name in names
        path = joinpath(root, name)
        relative = relpath(path, stage)
        relative == "completion.toml" && continue
        result[relative] = sha_file(path)
    end
    result
end

# ------------------------------------------------------------------- stages

"""The completed directory of a stage: `name-2` when it was re-executed, else `name`."""
function completed_stage_path(name::AbstractString, root::AbstractString=RESULT_ROOT)
    entries = sort(readdir(root))
    allowed = Set(vcat([[s, s * "-2"] for s in STAGES]...))
    issubset(entries, allowed) || error("result root holds unexpected entries: $entries")
    name * "-2" in entries ? joinpath(root, name * "-2") : joinpath(root, name)
end

"""
The red2 completion that authorizes red3: complete, gate passed, outputs
intact, same protocol, numerical identities equal (harness identities may
differ only for `red3-2`).
"""
function verified_red2(provenance, red3_stage; root::AbstractString=RESULT_ROOT)
    stage = completed_stage_path("red2", root)
    record = TOML.parsefile(joinpath(stage, "completion.toml"))
    record["attempt_id"] == ATTEMPT_ID && record["stage"] == basename(stage) &&
        record["status"] == "complete" || error("red2 completion is not complete")
    for (name, digest) in record["output_sha256"]
        sha_file(joinpath(stage, name)) == digest || error("red2 output $name changed")
    end
    manifest = TOML.parsefile(joinpath(stage, "manifest.toml"))
    manifest["card_protocol_sha256"] == provenance.card_protocol_sha256 ||
        error("card protocol differs from the red2 stage")
    haskey(manifest, "protocol") && manifest["protocol"] == toml_round_trip(protocol_record()) ||
        error("registered protocol numbers differ from the red2 stage")
    comparison = identity_comparison(manifest["frozen_identities"], provenance.identities,
        basename(red3_stage) == "red3-2")
    comparison.passed || error("frozen identities differ from the red2 stage: " *
        "numerical_equal=$(comparison.numerical_equal), harness_changed=$(comparison.harness_changed)")
    ispath(joinpath(stage, MEASURED_MARKER)) || error("the red2 stage has no measured-work marker")
    record["measured_work_started"] === true || error("the red2 stage did not record measured work")
    prerequisite = TOML.parsefile(joinpath(stage, "prerequisite.toml"))
    truth_loss = Float64(prerequisite["truth_temporal_profile"]["loss"])
    prerequisite["truth_temporal_numerical_passed"] === true || error("the red2 truth profile was not numerical")
    # The ordering is recomputed from the recorded losses, not from the recorded booleans.
    function table_recomputed(name, expected_rows)
        lines = readlines(joinpath(stage, name))
        header = split(lines[1], ',')
        column(field) = findfirst(==(field), header)
        rows = [split(line, ',') for line in lines[2:end]]
        length(rows) == expected_rows &&
            all(row -> row[column("temporal_numerical_passed")] == "true" &&
                       row[column("temporal_strict_ordering_passed")] == "true" &&
                       strict_decision(truth_loss, parse(Float64, row[column("temporal_profiled_loss")])).strict_ordering_passed,
                rows)
    end
    recomputed = table_recomputed("neighbours.csv", NEIGHBOUR_COUNT) &&
        table_recomputed("competitors.csv", SEARCH_K + LEGACY_STRESS_K)
    recomputed &= record["prerequisites_passed"] === true &&
        record["temporal_strict_ordering_passed"] === true &&
        record["xfer_reproduction_passed"] === true &&
        record["xfer_winning_neighbour"]["ordering_reversed"] === true &&
        Float64(record["xfer_winning_neighbour"]["temporal_gap"]) > 0 &&
        record["next_stage_authorized"] === true
    recomputed && record["gate_passed"] === true ||
        error("the red2 gate did not pass on recomputation; red3 is not authorized")
    record["identity_comparison"] = Dict("numerical_equal" => comparison.numerical_equal,
        "harness_changed" => comparison.harness_changed, "red2_stage" => basename(stage))
    record
end

"""
The one permitted re-execution may change only the harness files: the failed
stage's manifest, when it exists, must hold the same numerical identities and
the same registered protocol numbers.  Without a manifest, the failed stage
must hold no case-derived record at all.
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
            "numerical_identities_equal" => true,
            "harness_changed" => comparison.harness_changed)
    end
    for name in ("prior.toml", "prerequisite.toml", MEASURED_MARKER, "xfer_reproduction.toml")
        ispath(joinpath(failed_stage, name)) &&
            error("the failed stage holds $name without a manifest: no re-execution")
    end
    Dict{String,Any}("previous_manifest" => false, "numerical_identities_equal" => true,
        "harness_changed" => String[])
end

function run_stage(name::AbstractString)
    provenance = preflight(name)
    spec = CASES[name]
    if name == "red2"
        if ispath(RESULT_ROOT)
            entries = sort(readdir(RESULT_ROOT))
            issubset(entries, ["red2"]) || error("result root holds unexpected entries: $entries")
        else
            mkdir(RESULT_ROOT)
        end
    end
    first_stage = joinpath(RESULT_ROOT, name)
    ispath(joinpath(first_stage, TERMINAL_PREREQUISITE_MARKER)) &&
        error("the $name stage failed a case prerequisite before measured work: terminal, no re-execution")
    stage = B.stage_path(RESULT_ROOT, name)
    extra = Dict{String,Any}("re_execution" => basename(stage) != name)
    if basename(stage) != name
        extra["re_execution_check"] = reexecution_check(first_stage, provenance)
    end
    if name == "red3"
        red2 = verified_red2(provenance, stage)
        extra["red2_stage"] = red2["identity_comparison"]["red2_stage"]
        extra["red2_completion_sha256"] =
            sha_file(joinpath(completed_stage_path("red2"), "completion.toml"))
        extra["identity_comparison"] = red2["identity_comparison"]
    end
    mkpath(stage)
    started = utc()
    try
        sources = archive_sources(stage)
        sonique_sources = archive_sonique_sources(stage, provenance)
        external_lock = archive_external_lock_evidence(stage, provenance.external_lock)
        write_toml(joinpath(stage, "manifest.toml"), merge(Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID, "stage" => basename(stage),
            "case_stage" => name, "capture" => spec.capture,
            "started_utc" => started, "julia" => provenance.julia,
            "head" => provenance.head, "branch" => provenance.branch,
            "card_sha256" => provenance.card_sha256,
            "card_protocol_sha256" => provenance.card_protocol_sha256,
            "frozen_identities" => provenance.identities,
            "execution" => provenance.execution, "sources" => sources,
            "jadejcade_runtime_sources" => provenance.jadejcade_runtime_files,
            "external_sha256_lock" => external_lock,
            "sonique" => Dict(
                "root" => provenance.sonique.root,
                "head" => provenance.sonique.head,
                "clean_verified" => provenance.sonique.clean_verified,
                "runtime_sources" => sonique_sources.runtime,
                "jadecore" => Dict(
                    "root" => provenance.sonique.jadecore.root,
                    "runtime_sources" => sonique_sources.jadecore)),
            "objective" => Dict(
                "data_fit" => "pseudo_huber_of_expected_residual_energy",
                "delta" => DELTA,
                "expected_variance_weight" => CONFIG.jc.expected_variance_weight,
                "channel_anchor_weight" => CONFIG.jc.channel_anchor_weight,
                "channel_smoothness_weight" => CONFIG.jc.channel_smoothness_weight,
                "beta" => CONFIG.jc.beta, "rho" => CONFIG.jc.rho,
                "channel_prior" => "cross-symbol innovation of C, pilot-derived gain and precision"),
            "profile_protocol" => Dict(
                "kkt_tolerance" => PROFILE_TOLERANCE,
                "max_iterations" => PROFILE_MAX_ITERATIONS,
                "start_independence_relative_tolerance" =>
                    START_INDEPENDENCE_RELATIVE_TOLERANCE,
                "local_change_relative_tolerance" => LOCAL_CHANGE_RELATIVE_TOLERANCE,
                "strict_ranking_relative_margin" => STRICT_RANKING_RELATIVE_MARGIN),
            "breadth" => Dict(
                "neighbours" => NEIGHBOUR_COUNT,
                "search_M" => SEARCH_M, "general_K" => SEARCH_K,
                "legacy_stress_bit" => LEGACY_STRESS_BIT,
                "legacy_stress_K" => LEGACY_STRESS_K),
            "objective_only" => true,
            "protocol" => protocol_record()), extra))
        case = reconstruct_case(spec)
        completion = Base.invokelatest(ranking_body, stage, case)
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
            " stopped_before_receiver=true")
        completion
    catch err
        marker = ispath(joinpath(stage, MEASURED_MARKER))
        failure = Dict(
            "attempt_id" => ATTEMPT_ID, "stage" => basename(stage), "case_stage" => name,
            "status" => "failed",
            "error" => first(sprint(showerror, err, catch_backtrace()), 20_000),
            "measured_work_started" => marker,
            "failure_class" => marker ?
                "terminal exception after measured work started" :
                "implementation failure before measured work",
            "ranking_gate_passed" => false, "gate_passed" => false,
            "next_stage_authorized" => false,
            "stopped_before_receiver" => true, "receiver_authorized" => false,
            "started_utc" => started, "finished_utc" => utc(),
            "output_sha256" => hash_outputs(stage))
        ispath(joinpath(stage, "completion.toml")) ||
            write_toml(joinpath(stage, "completion.toml"), failure)
        rethrow()
    end
end

main(args=ARGS) = (length(args) == 1 && args[1] in STAGES) ? run_stage(args[1]) :
    error("usage: run_joint_cbz_temporal_001.jl red2|red3")

export reconstruct_case, ranking_body, run_stage, main, registered_prior,
       profile_ok, strict_decision, pair_profile, start_independence,
       ATTEMPT_ID, RESULT_ROOT, DELTA, CONFIG, QUADRATIC_CONFIG, CASES, RED2, RED3

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    TEMPORAL001Runner.main()
end
