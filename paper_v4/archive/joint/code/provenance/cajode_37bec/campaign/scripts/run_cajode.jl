#!/usr/bin/env julia

"""
Resumable CAJODE evaluation for p0.tex slide 9.

The historical Standard rows are read only as input-identity oracles.  This
runner never constructs or calls Standard, Partial FFT, JADE, or JADE-P as a
receiver.  The only measured solve is the frozen CAJODE implementation pinned
by the repository's submodule and campaign manifest.
"""
module CAJODESlidesRunner

using Dates
using FFTW
using LinearAlgebra
using Printf
using Random
using Serialization
using SHA
using Statistics
using TOML
import JadeJcade

const ROOT = normpath(joinpath(@__DIR__, ".."))
const MANIFEST_PATH = joinpath(ROOT, "config", "p0_slide_09.toml")
const PROTOCOL_PATH = joinpath(ROOT, "protocol", "R3-CAJODE-P0-SLIDE-009-003.md")
const RESULT_ROOT = joinpath(ROOT, "results", "cajode-slide09-003")
const ATTEMPT_ID = "R3-CAJODE-P0-SLIDE-009-003"
const SCHEMA_VERSION = 1
const EXPECTED_CASES = 3_760
const EXPECTED_SHARDS = 5
const EXPECTED_ATTEMPTS_PER_CELL = 47
const EXPECTED_JULIA = v"1.12.6"
const EXPECTED_MANIFEST_SHA256 =
    "75fcf1169b21436abc49fad4765db626371c1acc55ddff8a978c3e6f421f85d7"
const EXPECTED_PROTOCOL_SHA256 =
    "671df5b635ab72eb448894d349887d79270d4a12090a42c3603b3bfcb450cf6b"
const EXPECTED_GRAPH_SHA256 =
    "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const EXPECTED_SOURCE_ARCHIVE_SHA256 =
    "af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181"
const EXPECTED_RECONSTRUCTION_RUNNER_SHA256 =
    "cd2cc7dfd9bd4fea565d93e18b5b8b004bce1e66f02a73a3907c6556e3e499b8"
const EXPECTED_ANCHOR_SHA256 =
    "aedca6399256bc790cf0388893e57730d41bfd57ac682c92b89019c7697967ad"
const EXPECTED_ANCHOR_EQUIVALENCE_SHA256 =
    "f3764c8bb609a885c6fc70e76faf4f40bf3d60852ac0cb10cdbf41130689c60d"
const DEFAULT_RUNTIME_ROOT =
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004"
const DEFAULT_BASELINE_ROOT =
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jade-results-preview"
const DEFAULT_CAPTURE_ROOT =
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data"
const DEFAULT_SOURCE_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002/timing-48/source"
const DEFAULT_SPEED_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002"
const DEFAULT_SLIDE09_ATTEMPT_001_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-p0-slides-002-20261018"
const DEFAULT_SLIDE09_ATTEMPT_002_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-p0-slide-009-002-20261018"
const ATTEMPT_001_COMMIT = "d46059b0c91146243d09368e0c8ae8d92a04cc2a"
const SLIDE09_ATTEMPT_001_COMMIT = "9bcff5b7d8efe97075d8780cd0d5dd89925f1205"
const SLIDE09_ATTEMPT_002_COMMIT = "4f279fcdfb72b2c9e904280da7685f9be14cde24"
const ROUTE3_LOCK_PATH = "/tmp/jadejcade-r3-exclusive.lock"
const EXPECTED_ATTEMPT_001_RUNNER_SHA256 =
    "26fbc07992fd564a3acfb38044b61723c23533b338e7476c4b01eec792863cd3"
const EXPECTED_ATTEMPT_001_FAILURE_SHA256 =
    "6a174f66c6fa44d6387fd096833e624daa94a06258f3da64afb074a1d395dd23"
const EXPECTED_SLIDE09_ATTEMPT_001_RUNNER_SHA256 =
    "6d1fbebcd329a9efbf84e8ce0dec9421449068c3331de2ac29ee3fcab9f93a76"
const EXPECTED_SLIDE09_ATTEMPT_002_RUNNER_SHA256 =
    "6170438002dda3bcf633a43a02adc2fb911d1413ec9765794f97080dfb680c81"
const EXPECTED_SLIDE09_ATTEMPT_002_TREE_SHA256 =
    "fc398b44c922aa516dde287fe340ff239089376e4e6af44aa87b8ea959409639"
const EXPECTED_SLIDE09_ATTEMPT_002_FILE_COUNT = 197
const EXPECTED_SLIDE09_ATTEMPT_002_FILES = Dict(
    joinpath("preflight", "completion.toml") =>
        "114ebf052612276b166f2cc2d4d435c63e7d658f9efc8435876b3acd4c48e0f8",
    joinpath("anchor", "completion.toml") =>
        "2e326e91d25da7fa275bf76b73088c924e1b74c80bc778198cd15e51b1e086e6",
    joinpath("shards", "p025-red1-h1", "cases",
        "p025-snr02-red1-h1-f46.toml") =>
        "9a9f2e731db6ff24f0a14b193fa538a5c2e6338cd137b883b7e0db1b6826e3c6",
    joinpath("shards", "p025-red1-h1", "cases",
        "p025-snr02-red1-h1-f47.started.toml") =>
        "a1888d942a0cf1879edfc47828be88745f9fafc7dd44fd67fc00f27d358dfd3c",
)
const EXPECTED_SLIDE09_ATTEMPT_001_FILES = Dict(
    ".gitkeep" => "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    joinpath(".locks", "anchor.lock") =>
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    joinpath(".locks", "campaign.lock") =>
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    joinpath("preflight", "completion.toml") =>
        "55af786b6fa36e754983825827135c5b927674d158f925db6b181d014dac8040",
    joinpath("anchor", "stage-started.toml") =>
        "d7f9a70843036df97fa64ecdaf639ad0e182147058a3c007a4998a2c953a6953",
    joinpath("anchor", "case", "shards", "p075-red1-h1", "cases",
        "p075-snr18-red1-h1-f02.started.toml") =>
        "d2095a95705ba22ae19432a9a3ca885be7c0f5f14b514e03564ec1fded6997bc",
    joinpath("anchor", "case", "shards", "p075-red1-h1", "cases",
        "p075-snr18-red1-h1-f02.failure.toml") =>
        "43b18250af36277450bc009cfe4c1290752e283b08f202ecab6495518921fcc4",
    joinpath("anchor", "terminal-failure.toml") =>
        "68c5b9937a25825ed9cd1025067b42657fcfe966b85ba5c81459e6d86f583b99",
)
const SCIENTIFIC_MAX_UPDATES = 50
const ANCHOR_MAX_UPDATES = 200
const TOLERANCE = 1e-10
const SCORABLE_NUMERICAL_FAILURES = Set((
    :bit_objective_nonfinite, :bit_surrogate_increase, :bit_objective_increase,
    :channel_objective_nonfinite, :channel_kkt_and_monotonicity_not_met,
    :channel_relative_kkt_not_met, :channel_objective_increase))

const FRAME_COLUMNS = [
    "attempt_id", "receiver", "case_id", "shard_id", "pilot_id",
    "pilot_percent", "fft_length", "snr_db", "capture", "hydrophone",
    "frame", "snapshot", "payload_seed", "noise_seed", "payload_bits",
    "known_coordinates", "pilot_tones", "coded_bits", "code_rate",
    "baseline_manifest_sha256", "capture_sha256", "payload_sha256",
    "transmitted_sha256", "replayed_sha256", "noise_sha256",
    "received_sha256", "corrected_sha256", "baseline_acquisition_succeeded",
    "acquisition_succeeded",
    "returned_word", "scored", "payload_errors", "ber", "payload_exact",
    "coded_errors", "codeword_exact", "crc_valid", "syndrome",
    "syndrome_valid", "known_bits_valid", "strict_packet_success",
    "receiver_accepted", "maximum_updates", "iterations_requested", "updates",
    "update_attempts", "numerical_status",
    "numerical_reason", "termination_reason", "failure_class",
    "decoder_calls", "decoder_feedback_to_channel", "elapsed_seconds",
    "allocated_bytes", "truth_word_sha256", "returned_word_sha256",
    "prior_active", "prior_precision_min", "prior_precision_max",
    "cache_valid", "completed_utc",
]

struct IntegrityError <: Exception
    message::String
end
Base.showerror(io::IO, error::IntegrityError) = print(io, error.message)

struct PilotSpec
    id::String
    label_percent::Float64
    known_coordinates::Int
    pilot_tones::Int
    payload_bits::Int
    path::String
    sha256::String
end

struct CaptureSpec
    index::Int
    name::String
    bytes::Int
    sha256::String
    path::String
end

struct ShardSpec
    pilot::PilotSpec
    capture::CaptureSpec
    hydrophone::Int
    id::String
end

struct CaseSpec
    shard::ShardSpec
    snr_db::Float64
    frame::Int
    payload_seed::Int
    noise_seed::Int
    case_id::String
end

module Backend end
const BACKEND_LOADED = Ref(false)
const BACKEND_MODULES = Ref{Any}()

sha_file(path::AbstractString) = open(path, "r") do io
    bytes2hex(sha256(io))
end
sha_text(text::AbstractString) = bytes2hex(sha256(codeunits(text)))
utc() = Dates.format(Dates.now(Dates.UTC), dateformat"yyyy-mm-ddTHH:MM:SS.sssZ")
git(root, args...) = readchomp(Cmd(String["/usr/bin/git", "-C", root, string.(args)...]))
git_blob(commit::AbstractString, path::AbstractString) =
    read(Cmd(String["/usr/bin/git", "-C", ROOT, "show", "$commit:$path"]), String)
attempt_001_blob(path::AbstractString) = git_blob(ATTEMPT_001_COMMIT, path)
slide09_attempt_001_blob(path::AbstractString) =
    git_blob(SLIDE09_ATTEMPT_001_COMMIT, path)

function archive_regular_files(root::AbstractString)
    isdir(root) || throw(IntegrityError("source archive directory is absent: $root"))
    files = String[]
    for (directory, directories, names) in walkdir(root; follow_symlinks=false)
        for name in directories
            path = joinpath(directory, name)
            islink(path) && throw(IntegrityError(
                "source archive contains a directory symlink: $path"))
        end
        for name in names
            path = joinpath(directory, name)
            isfile(path) && !islink(path) || throw(IntegrityError(
                "source archive contains a non-regular file: $path"))
            push!(files, relpath(path, root))
        end
    end
    sort!(files)
end

function hash_map_sha256(entries::AbstractDict)
    io = IOBuffer()
    for path in sort!(collect(keys(entries)); by=string)
        println(io, entries[path], "  ", path)
    end
    bytes2hex(sha256(take!(io)))
end

function source_archive_record(stage::AbstractString)
    hashes = Dict{String,String}()
    for prefix in (joinpath(stage, "source"), joinpath(stage, "runtime", "JadeJcade"))
        for relative in archive_regular_files(prefix)
            path = joinpath(prefix, relative)
            hashes[relpath(path, stage)] = sha_file(path)
        end
    end
    (; hashes, sha256=hash_map_sha256(hashes), file_count=length(hashes))
end

function verify_source_archive(stage::AbstractString, expected_sha256::AbstractString;
                               expected_file_count::Union{Nothing,Integer}=nothing)
    observed = source_archive_record(stage)
    observed.sha256 == expected_sha256 || throw(IntegrityError(
        "frozen transitive source archive changed at $stage"))
    expected_file_count === nothing || observed.file_count == expected_file_count ||
        throw(IntegrityError("frozen source archive file count changed at $stage"))
    observed
end

function env_path(name::AbstractString, fallback::AbstractString)
    path = get(ENV, name, fallback)
    ispath(path) ? realpath(path) : abspath(path)
end

runtime_root() = env_path("CAJODE_SIM_SONIQUE_ROOT", DEFAULT_RUNTIME_ROOT)
baseline_root() = env_path("CAJODE_SIM_BASELINE_ROOT", DEFAULT_BASELINE_ROOT)
capture_root() = env_path("CAJODE_SIM_CAPTURE_ROOT", DEFAULT_CAPTURE_ROOT)
source_root() = env_path("CAJODE_SIM_SOURCE_ROOT", DEFAULT_SOURCE_ROOT)
speed_root() = env_path("CAJODE_SIM_SPEED_ROOT", DEFAULT_SPEED_ROOT)
slide09_attempt_001_root() = env_path(
    "CAJODE_SIM_SLIDE09_ATTEMPT_001_ROOT", DEFAULT_SLIDE09_ATTEMPT_001_ROOT)
slide09_attempt_002_root() = env_path(
    "CAJODE_SIM_SLIDE09_ATTEMPT_002_ROOT", DEFAULT_SLIDE09_ATTEMPT_002_ROOT)

function verify_slide09_attempt_001()
    root = slide09_attempt_001_root()
    verify_git_checkout(root, SLIDE09_ATTEMPT_001_COMMIT;
        label="terminal slide-9 attempt 001", allow_untracked=true)
    sha_file(joinpath(root, "scripts", "run_cajode.jl")) ==
        EXPECTED_SLIDE09_ATTEMPT_001_RUNNER_SHA256 || throw(IntegrityError(
            "terminal slide-9 attempt 001 runner changed"))
    result_root = joinpath(root, "results", "cajode-slide09-001")
    isdir(result_root) || throw(IntegrityError(
        "terminal slide-9 attempt 001 result root is absent"))
    actual = Set(archive_regular_files(result_root))
    expected = Set(keys(EXPECTED_SLIDE09_ATTEMPT_001_FILES))
    actual == expected || throw(IntegrityError(
        "terminal slide-9 attempt 001 artifact inventory changed"))
    for (relative, digest) in EXPECTED_SLIDE09_ATTEMPT_001_FILES
        sha_file(joinpath(result_root, relative)) == digest || throw(IntegrityError(
            "terminal slide-9 attempt 001 artifact changed: $relative"))
    end
    ispath(joinpath(result_root, "anchor", "completion.toml")) && throw(
        IntegrityError("terminal slide-9 attempt 001 unexpectedly has an anchor completion"))
    (; root, result_root, files=copy(EXPECTED_SLIDE09_ATTEMPT_001_FILES))
end

function sha256sum_tree(root::AbstractString)
    files = archive_regular_files(root)
    io = IOBuffer()
    for relative in files
        # Reproduce `find . -type f -print0 | sort -z | xargs -0 sha256sum`
        # without invoking a shell or depending on the process locale.
        println(io, sha_file(joinpath(root, relative)), "  ./", relative)
    end
    (; files, sha256=bytes2hex(sha256(take!(io))), file_count=length(files))
end

function verify_slide09_attempt_002()
    root = slide09_attempt_002_root()
    verify_git_checkout(root, SLIDE09_ATTEMPT_002_COMMIT;
        label="superseded slide-9 attempt 002", allow_untracked=true)
    sha_file(joinpath(root, "scripts", "run_cajode.jl")) ==
        EXPECTED_SLIDE09_ATTEMPT_002_RUNNER_SHA256 || throw(IntegrityError(
            "superseded slide-9 attempt 002 runner changed"))
    result_root = joinpath(root, "results", "cajode-slide09-002")
    isdir(result_root) || throw(IntegrityError(
        "superseded slide-9 attempt 002 result root is absent"))
    tree = sha256sum_tree(result_root)
    tree.file_count == EXPECTED_SLIDE09_ATTEMPT_002_FILE_COUNT ||
        throw(IntegrityError("superseded slide-9 attempt 002 file count changed"))
    tree.sha256 == EXPECTED_SLIDE09_ATTEMPT_002_TREE_SHA256 ||
        throw(IntegrityError("superseded slide-9 attempt 002 result tree changed"))
    for (relative, digest) in EXPECTED_SLIDE09_ATTEMPT_002_FILES
        path = joinpath(result_root, relative)
        isfile(path) && sha_file(path) == digest || throw(IntegrityError(
            "superseded slide-9 attempt 002 artifact changed: $relative"))
    end
    unresolved = joinpath(result_root, "shards", "p025-red1-h1", "cases",
        "p025-snr02-red1-h1-f47.toml")
    ispath(unresolved) && throw(IntegrityError(
        "superseded slide-9 attempt 002 unresolved case unexpectedly completed"))
    ispath(joinpath(result_root, "completion.toml")) && throw(IntegrityError(
        "superseded slide-9 attempt 002 unexpectedly has an aggregate completion"))
    scientific_completions = count(relative ->
        startswith(relative, joinpath("shards", "p025-red1-h1", "cases")) &&
        endswith(relative, ".toml") && !endswith(relative, ".started.toml") &&
        !endswith(relative, ".failure.toml"), tree.files)
    scientific_completions == 93 || throw(IntegrityError(
        "superseded slide-9 attempt 002 completed-case count changed"))
    (; root, result_root, tree, scientific_completions,
       files=copy(EXPECTED_SLIDE09_ATTEMPT_002_FILES))
end

function manifest()
    sha_file(MANIFEST_PATH) == EXPECTED_MANIFEST_SHA256 ||
        throw(IntegrityError("registered campaign manifest changed"))
    sha_file(PROTOCOL_PATH) == EXPECTED_PROTOCOL_SHA256 ||
        throw(IntegrityError("registered protocol card changed"))
    raw = TOML.parsefile(MANIFEST_PATH)
    raw["attempt_id"] == ATTEMPT_ID || error("campaign attempt ID changed")
    raw["case_count"] == EXPECTED_CASES || error("campaign case count changed")
    raw["shard_count"] == EXPECTED_SHARDS || error("campaign shard count changed")
    raw["fft_length"] == 1024 && raw["ofdm_symbols"] == 5 &&
        raw["code_k"] == 2550 && raw["code_n"] == 10200 &&
        raw["frames_per_path"] == 47 || error("campaign geometry changed")
    Int.(raw["snr_db"]) == collect(0:2:30) || error("campaign SNR grid changed")
    Int.(raw["captures"]) == [1] &&
        Int.(raw["hydrophones"]) == [1] ||
        error("campaign path set changed")
    String.(raw["campaign_pilot_ids"]) == ["p025", "p05", "p075", "p12", "p15"] ||
        error("campaign pilot IDs changed")
    Float64.(raw["pilot_labels_percent"]) == [2.5, 5.0, 7.5, 12.0, 15.0] ||
        error("campaign pilot labels changed")
    raw["anchor_pilot_id"] == "p075" || error("anchor pilot changed")
    solver = raw["solver"]
    solver["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        solver["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        solver["robust_scale"] == 0.926 &&
        solver["expected_variance"] == 1.0 && solver["anchor_weight"] == 4.0 &&
        solver["smooth_weight"] == 0.2 && solver["beta"] == 0.8 &&
        solver["rho"] == 3.0 && solver["channel_kkt_tolerance"] == 1e-10 &&
        solver["nonincrease_tolerance"] == 1e-10 || error("solver profile changed")
    raw
end

function campaign(raw=manifest())
    pilot_catalog = PilotSpec[]
    for row in raw["pilot_configuration"]
        path = normpath(joinpath(ROOT, String(row["file"])))
        push!(pilot_catalog, PilotSpec(String(row["id"]), Float64(row["label_percent"]),
            Int(row["known_coordinates"]), Int(row["pilot_tones"]),
            Int(row["payload_bits"]), path, String(row["sha256"])))
    end
    by_id = Dict(pilot.id => pilot for pilot in pilot_catalog)
    length(by_id) == length(pilot_catalog) || error("pilot configuration IDs repeat")
    campaign_ids = String.(raw["campaign_pilot_ids"])
    all(haskey(by_id, id) for id in campaign_ids) || error("campaign pilot is absent")
    pilots = [by_id[id] for id in campaign_ids]
    anchor_id = String(raw["anchor_pilot_id"])
    haskey(by_id, anchor_id) || error("anchor pilot is absent")
    anchor_pilot = by_id[anchor_id]
    # p075 is intentionally present twice in the overall experiment: once as
    # the separately gated 200-update anchor and once as an ordinary 50-update
    # scientific-grid configuration under the shard result tree.
    captures = CaptureSpec[]
    for row in raw["capture"]
        index = Int(row["index"])
        push!(captures, CaptureSpec(index, String(row["name"]), Int(row["bytes"]),
            String(row["sha256"]), joinpath(capture_root(), "red_$(index).mat")))
    end
    hydrophones = Int.(raw["hydrophones"])
    snrs = Float64.(raw["snr_db"])
    frames = collect(1:Int(raw["frames_per_path"]))
    shards = ShardSpec[]
    for pilot in pilots, capture in captures, hydrophone in hydrophones
        id = @sprintf("%s-red%d-h%d", pilot.id, capture.index, hydrophone)
        push!(shards, ShardSpec(pilot, capture, hydrophone, id))
    end
    cases = CaseSpec[]
    for shard in shards, snr in snrs, frame in frames
        payload_seed = 4 + 100_000 * shard.capture.index + frame
        noise_seed = 4 + 10_000_000 + 100_000 * shard.capture.index +
            1_000 * shard.hydrophone + frame
        id = @sprintf("%s-snr%02d-red%d-h%d-f%02d", shard.pilot.id,
            round(Int, snr), shard.capture.index, shard.hydrophone, frame)
        push!(cases, CaseSpec(shard, snr, frame, payload_seed, noise_seed, id))
    end
    length(shards) == EXPECTED_SHARDS || error(
        "the campaign does not contain $EXPECTED_SHARDS shards")
    length(cases) == EXPECTED_CASES || error(
        "the campaign does not contain $EXPECTED_CASES cases")
    length(unique(case.case_id for case in cases)) == length(cases) ||
        error("campaign case IDs repeat")
    (; raw, pilot_catalog, pilots, anchor_pilot, captures, hydrophones, snrs,
       frames, shards, cases)
end

cases_for(shard::ShardSpec, plan=campaign()) =
    [case for case in plan.cases if case.shard.id == shard.id]

function select_shard(pilot_id::AbstractString, capture_text::AbstractString,
                      hydrophone_text::AbstractString, plan=campaign())
    capture = parse(Int, replace(lowercase(capture_text), "red" => ""))
    hydrophone = parse(Int, replace(lowercase(hydrophone_text), "h" => ""))
    matches = [shard for shard in plan.shards if shard.pilot.id == pilot_id &&
        shard.capture.index == capture && shard.hydrophone == hydrophone]
    length(matches) == 1 || error("unknown shard: $pilot_id $capture_text $hydrophone_text")
    only(matches)
end

shard_directory(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(root, "shards", shard.id)
shard_completion_path(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(shard; root), "completion.toml")
case_completion_path(case::CaseSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(case.shard; root), "cases", case.case_id * ".toml")
case_started_path(case::CaseSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(case.shard; root), "cases", case.case_id * ".started.toml")
case_failure_path(case::CaseSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(case.shard; root), "cases", case.case_id * ".failure.toml")
preflight_completion_path(; root=RESULT_ROOT) =
    joinpath(root, "preflight", "completion.toml")
preflight_stage_started_path(; root=RESULT_ROOT) =
    joinpath(root, "preflight", "stage-started.toml")
preflight_stage_failure_path(; root=RESULT_ROOT) =
    joinpath(root, "preflight", "terminal-failure.toml")
anchor_stage_started_path(; root=RESULT_ROOT) =
    joinpath(root, "anchor", "stage-started.toml")
anchor_stage_failure_path(; root=RESULT_ROOT) =
    joinpath(root, "anchor", "terminal-failure.toml")
anchor_case_result_root(; root=RESULT_ROOT) =
    joinpath(root, "anchor", "case")
shard_stage_started_path(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(shard; root), "stage-started.toml")
shard_stage_failure_path(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(shard; root), "terminal-failure.toml")

artifact_exists(path::AbstractString) = ispath(path) || islink(path)

function reject_terminal_failure(failure::AbstractString,
                                 completion::AbstractString,
                                 label::AbstractString)
    artifact_exists(failure) || return nothing
    artifact_exists(completion) && throw(IntegrityError(
        "$label has both completion and terminal-failure receipts"))
    throw(IntegrityError("$label has a terminal failure receipt; refusing to rerun"))
end

function parse_csv_line(line::AbstractString)
    cells = String[]
    buffer = IOBuffer()
    quoted = false
    index = firstindex(line)
    while index <= lastindex(line)
        character = line[index]
        if quoted
            if character == '"'
                next = nextind(line, index)
                if next <= lastindex(line) && line[next] == '"'
                    write(buffer, '"'); index = next
                else
                    quoted = false
                end
            else
                write(buffer, character)
            end
        elseif character == '"'
            quoted = true
        elseif character == ','
            push!(cells, String(take!(buffer)))
        else
            write(buffer, character)
        end
        index = nextind(line, index)
    end
    quoted && error("unterminated quoted CSV field")
    push!(cells, String(take!(buffer)))
    cells
end

function read_csv(path::AbstractString)
    lines = readlines(path)
    isempty(lines) && error("CSV is empty: $path")
    header = parse_csv_line(first(lines))
    rows = Dict{String,String}[]
    for line in Iterators.drop(lines, 1)
        isempty(line) && continue
        cells = parse_csv_line(line)
        length(cells) == length(header) || error("malformed CSV row in $path")
        push!(rows, Dict(header[index] => cells[index] for index in eachindex(header)))
    end
    rows
end

function baseline_manifest_path(shard::ShardSpec)
    joinpath(baseline_root(), "research", "jade", "reports", "campaign", "jobs",
        "n1024-$(shard.pilot.id)-red$(shard.capture.index)-h$(shard.hydrophone)",
        "frames.csv")
end

function baseline_references(shard::ShardSpec, plan=campaign())
    path = baseline_manifest_path(shard)
    isfile(path) || throw(IntegrityError("baseline packet manifest is missing: $path"))
    rows = [row for row in read_csv(path) if row["receiver"] == "standard"]
    length(rows) == 752 || throw(IntegrityError(
        "$(shard.id) must have 752 Standard identity rows, found $(length(rows))"))
    references = Dict{Tuple{Float64,Int},Dict{String,String}}()
    for row in rows
        key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
        haskey(references, key) && throw(IntegrityError("duplicate baseline identity row $key"))
        parse(Int, row["capture"]) == shard.capture.index ||
            throw(IntegrityError("baseline capture identity changed"))
        parse(Int, row["hydrophone"]) == shard.hydrophone ||
            throw(IntegrityError("baseline hydrophone identity changed"))
        parse(Int, row["payload_bits"]) == shard.pilot.payload_bits ||
            throw(IntegrityError("baseline payload denominator changed"))
        references[key] = row
    end
    expected = Set((snr, frame) for snr in plan.snrs for frame in plan.frames)
    Set(keys(references)) == expected || throw(IntegrityError(
        "baseline identity rows do not cover the complete shard"))
    (; path, sha256=sha_file(path), references)
end

function git_untracked_including_ignored(root::AbstractString)
    ordinary = split(git(root, "ls-files", "--others", "--exclude-standard"), '\n';
        keepempty=false)
    ignored = split(git(root, "ls-files", "--others", "--ignored", "--exclude-standard"),
        '\n'; keepempty=false)
    sort!(unique(vcat(ordinary, ignored)))
end

function verify_git_checkout(path, expected_head; label, allow_untracked=true)
    isdir(joinpath(path, ".git")) || isfile(joinpath(path, ".git")) ||
        throw(IntegrityError("$label is not a Git checkout: $path"))
    git(path, "rev-parse", "HEAD") == expected_head ||
        throw(IntegrityError("$label is not at $expected_head"))
    tracked = git(path, "status", "--porcelain", "--untracked-files=no")
    isempty(tracked) || throw(IntegrityError("$label has tracked changes"))
    allow_untracked || isempty(git_untracked_including_ignored(path)) ||
        throw(IntegrityError("$label has untracked or ignored files"))
    true
end

function verify_execution_checkout()
    status = git(ROOT, "status", "--porcelain", "--untracked-files=normal")
    isempty(status) || throw(IntegrityError(
        "CAJODE_simulations execution checkout has uncommitted source changes"))
    git(ROOT, "rev-parse", "HEAD")
end

function verify_static_provenance(; verify_captures=false)
    raw = manifest()
    plan = campaign(raw)
    VERSION == EXPECTED_JULIA || throw(IntegrityError("Julia $EXPECTED_JULIA required"))
    Base.JLOptions().startupfile == 2 || throw(IntegrityError("--startup-file=no required"))
    Threads.nthreads() == 1 || throw(IntegrityError("one Julia thread required"))
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    sha_text(attempt_001_blob("scripts/run_cajode.jl")) ==
        EXPECTED_ATTEMPT_001_RUNNER_SHA256 ||
        throw(IntegrityError("attempt-001 runner changed"))
    sha_text(attempt_001_blob(
        "results/cajode/anchor-launch-failure-20261018.md")) ==
        EXPECTED_ATTEMPT_001_FAILURE_SHA256 ||
        throw(IntegrityError("attempt-001 terminal record changed"))
    predecessor_001 = verify_slide09_attempt_001()
    predecessor_002 = verify_slide09_attempt_002()
    source_commit = verify_execution_checkout()
    for pilot in plan.pilot_catalog
        isfile(pilot.path) && sha_file(pilot.path) == pilot.sha256 ||
            throw(IntegrityError("configuration changed: $(pilot.id)"))
    end
    cajode = joinpath(ROOT, "vendor", "CAJODE")
    verify_git_checkout(cajode, raw["upstream"]["cajode_commit"];
        label="CAJODE submodule", allow_untracked=false)
    sha_file(joinpath(cajode, "src", "CAJODE.jl")) ==
        raw["upstream"]["cajode_facade_sha256"] ||
        throw(IntegrityError("CAJODE facade changed"))
    sha_file(joinpath(cajode, "src", "current_routemap",
        "joint_cbz_temporal_speed_s1.jl")) == raw["upstream"]["cajode_core_sha256"] ||
        throw(IntegrityError("CAJODE numerical core changed"))
    jade_root = realpath(dirname(dirname(pathof(JadeJcade))))
    verify_git_checkout(jade_root, raw["upstream"]["jadejcade_commit"];
        label="JadeJcade runtime")
    verify_git_checkout(runtime_root(), raw["upstream"]["sonique_runtime_commit"];
        label="Sonique runtime")
    verify_git_checkout(baseline_root(), raw["upstream"]["sonique_baseline_commit"];
        label="Sonique baseline")
    archive_stage = dirname(source_root())
    basename(source_root()) == "source" || throw(IntegrityError(
        "CAJODE_SIM_SOURCE_ROOT must name the frozen timing-48/source directory"))
    source_manifest = joinpath(archive_stage, "manifest.toml")
    isfile(source_manifest) || throw(IntegrityError("SPEED-S1-002 manifest is missing"))
    archived = TOML.parsefile(source_manifest)
    archived["source_archive_sha256"] == EXPECTED_SOURCE_ARCHIVE_SHA256 ||
        throw(IntegrityError("SPEED-S1-002 source archive identity changed"))
    archived["source_archive_file_count"] == 167 || throw(IntegrityError(
        "SPEED-S1-002 source archive count changed"))
    verified_archive = verify_source_archive(archive_stage,
        EXPECTED_SOURCE_ARCHIVE_SHA256; expected_file_count=167)
    reconstruction = joinpath(source_root(), "EVAL-001", "experiments",
        "current_routemap", "run_joint_cbz_temporal_receiver_eval_001.jl")
    isfile(reconstruction) && sha_file(reconstruction) ==
        EXPECTED_RECONSTRUCTION_RUNNER_SHA256 ||
        throw(IntegrityError("frozen reconstruction runner changed"))
    archived["sources"]["EVAL-001/experiments/current_routemap/run_joint_cbz_temporal_receiver_eval_001.jl"] ==
        EXPECTED_RECONSTRUCTION_RUNNER_SHA256 ||
        throw(IntegrityError("source manifest names another reconstruction runner"))
    sha_file(joinpath(ROOT, "Project.toml")) ==
        raw["upstream"]["environment_project_sha256"] ||
        throw(IntegrityError("committed Project.toml changed"))
    sha_file(joinpath(ROOT, "Manifest.toml")) ==
        raw["upstream"]["environment_manifest_sha256"] ||
        throw(IntegrityError("committed Manifest.toml changed"))
    if verify_captures
        for capture in plan.captures
            isfile(capture.path) || throw(IntegrityError("capture is missing: $(capture.path)"))
            filesize(capture.path) == capture.bytes ||
                throw(IntegrityError("capture size changed: $(capture.name)"))
            sha_file(capture.path) == capture.sha256 ||
                throw(IntegrityError("capture digest changed: $(capture.name)"))
        end
    end
    (; raw, plan, source_commit, jade_root, reconstruction, verified_archive,
       predecessor_001, predecessor_002,
       captures_verified=verify_captures)
end

function load_backend()
    BACKEND_LOADED[] && return BACKEND_MODULES[]
    provenance = verify_static_provenance()
    Base.include(Backend, provenance.reconstruction)
    # Match the frozen SPEED-S1 runner: inject EVAL's exact receiver module
    # before including the byte-identical vendored speed core.  Including the
    # facade here would create a duplicate RX/JT/JC type stack.
    Core.eval(Backend, :(const RX = TEMPORALRXEVAL001Runner.RX))
    Base.include(Backend, joinpath(ROOT, "vendor", "CAJODE", "src",
        "current_routemap", "joint_cbz_temporal_speed_s1.jl"))
    factory = Core.eval(Backend, :(()->begin
        evaluation = TEMPORALRXEVAL001Runner
        cached = JointCBZTemporalSpeedS1
        (; R=evaluation.R, EVAL=evaluation, C=cached,
           shared=(cached.RX === evaluation.RX && cached.JT === evaluation.JT &&
                   cached.JC === evaluation.JC))
    end))
    loaded = Base.invokelatest(factory)
    loaded.shared ||
        throw(IntegrityError("CAJODE did not reuse the frozen EVAL module stack"))
    BACKEND_MODULES[] = (R=loaded.R, EVAL=loaded.EVAL, C=loaded.C)
    BACKEND_LOADED[] = true
    BACKEND_MODULES[]
end

function canonical_toml(value)
    io = IOBuffer()
    TOML.print(io, value; sorted=true)
    String(take!(io))
end

execution_identity() = sha_text(canonical_toml(Dict(
    "attempt_id" => ATTEMPT_ID,
    "expected_cases" => EXPECTED_CASES,
    "expected_shards" => EXPECTED_SHARDS,
    "expected_attempts_per_cell" => EXPECTED_ATTEMPTS_PER_CELL,
    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
    "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
    "captures" => [1],
    "hydrophones" => [1],
    "superseded_attempt_002_tree_sha256" => EXPECTED_SLIDE09_ATTEMPT_002_TREE_SHA256,
    "superseded_attempt_002_file_count" => EXPECTED_SLIDE09_ATTEMPT_002_FILE_COUNT,
    "source_commit" => git(ROOT, "rev-parse", "HEAD"),
    "runner_sha256" => sha_file(@__FILE__),
    "manifest_sha256" => sha_file(MANIFEST_PATH),
    "protocol_sha256" => sha_file(PROTOCOL_PATH),
    "renderer_sha256" => sha_file(joinpath(ROOT, "scripts", "render_panels.py")),
    "scatter_renderer_sha256" => sha_file(joinpath(ROOT, "scripts", "scatter_panels.py")),
    "julia_tests_sha256" => sha_file(joinpath(ROOT, "test", "runtests.jl")),
    "python_tests_sha256" => sha_file(joinpath(ROOT, "test", "test_plot_pipeline.py")),
    "project_sha256" => sha_file(joinpath(ROOT, "Project.toml")),
    "environment_manifest_sha256" => sha_file(joinpath(ROOT, "Manifest.toml")),
    "cajode_commit" => manifest()["upstream"]["cajode_commit"],
    "cajode_core_sha256" => manifest()["upstream"]["cajode_core_sha256"],
    "source_archive_sha256" => EXPECTED_SOURCE_ARCHIVE_SHA256,
)))

function atomic_toml(path::AbstractString, value; refuse_existing=false)
    mkpath(dirname(path))
    refuse_existing && (ispath(path) || islink(path)) &&
        throw(IntegrityError("refusing to overwrite $path"))
    temporary, io = mktemp(dirname(path); cleanup=false)
    try
        TOML.print(io, value; sorted=true); flush(io); close(io)
        refuse_existing && (ispath(path) || islink(path)) &&
            throw(IntegrityError("another process created $path"))
        mv(temporary, path; force=!refuse_existing)
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary; force=true)
        rethrow()
    end
    path
end

function ensure_stage_started(path::AbstractString, stage::AbstractString,
                              fields::AbstractDict=Dict{String,Any}())
    identity = execution_identity()
    if isfile(path)
        record = TOML.parsefile(path)
        record["schema_version"] == SCHEMA_VERSION &&
            record["attempt_id"] == ATTEMPT_ID &&
            record["stage"] == stage &&
            record["status"] == "started" &&
            record["execution_identity_sha256"] == identity ||
            throw(IntegrityError("stage-started receipt is invalid or stale: $path"))
        for (key, value) in fields
            get(record, string(key), nothing) == value || throw(IntegrityError(
                "stage-started receipt differs at $(string(key)): $path"))
        end
        return record
    elseif ispath(path) || islink(path)
        throw(IntegrityError("invalid stage-started target: $path"))
    end
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "stage" => stage, "status" => "started",
        "execution_identity_sha256" => identity, "started_utc" => utc(),
    )
    merge!(record, Dict{String,Any}(string(key) => value for (key, value) in fields))
    atomic_toml(path, record; refuse_existing=true)
    record
end

function write_stage_failure(path::AbstractString, stage::AbstractString, error,
                             started_path::AbstractString,
                             fields::AbstractDict=Dict{String,Any}())
    isfile(started_path) || throw(IntegrityError(
        "cannot record a stage failure without its started receipt: $started_path"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "stage" => stage, "status" => "terminal_harness_failure",
        "rerun_authorized" => false,
        "stage_started_sha256" => sha_file(started_path),
        "execution_identity_sha256" => execution_identity(),
        "error" => first(sprint(showerror, error, catch_backtrace()), 20_000),
        "finished_utc" => utc(),
    )
    merge!(record, Dict{String,Any}(string(key) => value for (key, value) in fields))
    ispath(path) ? path : atomic_toml(path, record; refuse_existing=true)
end

row_digest(row::AbstractDict) = sha_text(canonical_toml(Dict("row" => row)))

function validate_row_identity(case::CaseSpec, row::AbstractDict;
                               maximum_updates=SCIENTIFIC_MAX_UPDATES)
    actual_columns = Set(string(key) for key in keys(row))
    expected_columns = Set(FRAME_COLUMNS)
    length(row) == length(FRAME_COLUMNS) &&
        all(key -> key isa AbstractString, keys(row)) &&
        actual_columns == expected_columns || throw(IntegrityError(
        "stored row schema differs for $(case.case_id): " *
        "missing=$(sort!(collect(setdiff(expected_columns, actual_columns)))) " *
        "extra=$(sort!(collect(setdiff(actual_columns, expected_columns))))"))
    expected = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "pilot_id" => case.shard.pilot.id,
        "pilot_percent" => case.shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => case.shard.capture.index,
        "hydrophone" => case.shard.hydrophone, "frame" => case.frame,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => case.shard.pilot.payload_bits,
        "known_coordinates" => case.shard.pilot.known_coordinates,
        "pilot_tones" => case.shard.pilot.pilot_tones,
        "coded_bits" => 10200, "code_rate" => 0.25,
        "maximum_updates" => maximum_updates,
    )
    for (key, value) in expected
        haskey(row, key) && isequal(row[key], value) || throw(IntegrityError(
            "stored row identity differs at $key for $(case.case_id)"))
    end
    counters = (row["iterations_requested"], row["updates"], row["update_attempts"])
    all(value -> value isa Integer && !(value isa Bool) && value >= 0, counters) ||
        throw(IntegrityError("stored row has invalid update counters for $(case.case_id)"))
    requested, updates, attempts = Int.(counters)
    updates <= attempts || throw(IntegrityError(
        "stored row completed more updates than it attempted for $(case.case_id)"))
    if row["acquisition_succeeded"] === false
        requested == 0 && updates == 0 && attempts == 0 &&
            row["returned_word"] === false && row["scored"] === false ||
            throw(IntegrityError(
                "stored acquisition-failure row has solver work for $(case.case_id)"))
    elseif row["acquisition_succeeded"] === true
        requested == maximum_updates || throw(IntegrityError(
            "stored row requested $requested updates, expected $maximum_updates " *
            "for $(case.case_id)"))
        attempts <= requested || throw(IntegrityError(
            "stored row exceeded its update budget for $(case.case_id)"))
        row["returned_word"] === true && row["scored"] === true ||
            throw(IntegrityError(
                "stored acquired row lacks a scored hard word for $(case.case_id)"))
    else
        throw(IntegrityError(
            "stored row has invalid acquisition state for $(case.case_id)"))
    end
    true
end

function write_case_completion(case::CaseSpec, row::Dict{String,Any}; root=RESULT_ROOT,
                               maximum_updates=SCIENTIFIC_MAX_UPDATES)
    validate_row_identity(case, row; maximum_updates)
    path = case_completion_path(case; root)
    failure = case_failure_path(case; root)
    reject_terminal_failure(failure, path, "case $(case.case_id)")
    started = case_started_path(case; root)
    isfile(started) || throw(IntegrityError("case lacks an immutable started receipt"))
    completion = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => case.case_id,
        "shard_id" => case.shard.id,
        "maximum_updates" => maximum_updates,
        "execution_identity_sha256" => execution_identity(),
        "started_receipt_sha256" => sha_file(started),
        "row_sha256" => row_digest(row),
        "row" => row,
    )
    atomic_toml(path, completion; refuse_existing=true)
end

function validate_case_completion(case::CaseSpec; root=RESULT_ROOT,
                                  identity=execution_identity(),
                                  maximum_updates=SCIENTIFIC_MAX_UPDATES)
    path = case_completion_path(case; root)
    failure = case_failure_path(case; root)
    reject_terminal_failure(failure, path, "case $(case.case_id)")
    isfile(path) || throw(IntegrityError("case completion is missing: $(case.case_id)"))
    completion = TOML.parsefile(path)
    completion["schema_version"] == SCHEMA_VERSION &&
        completion["attempt_id"] == ATTEMPT_ID &&
        completion["case_id"] == case.case_id &&
        completion["shard_id"] == case.shard.id &&
        completion["maximum_updates"] == maximum_updates ||
        throw(IntegrityError("case completion identity changed: $(case.case_id)"))
    completion["execution_identity_sha256"] == identity ||
        throw(IntegrityError("case execution identity changed: $(case.case_id)"))
    started = case_started_path(case; root)
    isfile(started) && completion["started_receipt_sha256"] == sha_file(started) ||
        throw(IntegrityError("case started receipt changed: $(case.case_id)"))
    row = Dict{String,Any}(string(k) => v for (k, v) in completion["row"])
    row_digest(row) == completion["row_sha256"] ||
        throw(IntegrityError("case row digest changed: $(case.case_id)"))
    validate_row_identity(case, row; maximum_updates)
    (; path, completion, row, sha256=sha_file(path))
end

function mark_case_started(case::CaseSpec; root=RESULT_ROOT,
                           maximum_updates=SCIENTIFIC_MAX_UPDATES)
    completion = case_completion_path(case; root)
    started = case_started_path(case; root)
    failure = case_failure_path(case; root)
    reject_terminal_failure(failure, completion, "case $(case.case_id)")
    artifact_exists(completion) &&
        throw(IntegrityError("case is already complete: $(case.case_id)"))
    artifact_exists(started) && throw(IntegrityError(
        "case has a started receipt without a completion; refusing to rerun $(case.case_id)"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "pilot_id" => case.shard.pilot.id, "snr_db" => case.snr_db,
        "capture" => case.shard.capture.index, "hydrophone" => case.shard.hydrophone,
        "frame" => case.frame, "payload_seed" => case.payload_seed,
        "noise_seed" => case.noise_seed,
        "maximum_updates" => maximum_updates,
        "execution_identity_sha256" => execution_identity(),
        "status" => "started_measured_attempt", "started_utc" => utc(),
    )
    atomic_toml(started, record; refuse_existing=true)
end

function write_case_failure(case::CaseSpec, error; root=RESULT_ROOT,
                            maximum_updates=SCIENTIFIC_MAX_UPDATES)
    path = case_failure_path(case; root)
    completion = case_completion_path(case; root)
    artifact_exists(completion) && throw(IntegrityError(
        "refusing to create a case failure beside completion: $(case.case_id)"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "maximum_updates" => maximum_updates,
        "status" => "terminal_harness_failure", "rerun_authorized" => false,
        "started_receipt_sha256" => sha_file(case_started_path(case; root)),
        "execution_identity_sha256" => execution_identity(),
        "error" => first(sprint(showerror, error, catch_backtrace()), 20_000),
        "finished_utc" => utc(),
    )
    ispath(path) ? path : atomic_toml(path, record; refuse_existing=true)
end

function assert_reference(case::CaseSpec, reference, observed)
    expected_int(key, value) = parse(Int, reference[key]) == value ||
        throw(IntegrityError("$(case.case_id): baseline $key changed"))
    expected_text(key, value) = reference[key] == value ||
        throw(IntegrityError("$(case.case_id): $key does not reproduce baseline"))
    expected_int("payload_seed", case.payload_seed)
    expected_int("noise_seed", case.noise_seed)
    expected_int("payload_bits", case.shard.pilot.payload_bits)
    expected_int("snapshot", observed.snapshot)
    expected_text("payload_sha256", observed.hashes.payload)
    expected_text("transmitted_sha256", observed.hashes.transmitted)
    expected_text("replayed_sha256", observed.hashes.replayed)
    expected_text("noise_sha256", observed.hashes.noise)
    expected_text("received_sha256", observed.hashes.received)
    # The historical receiver jobs own their corrected front-end samples.
    # CAJODE records its corrected hash, but the common-design comparison is
    # authenticated only through the raw payload/transmit/replay/noise/receive
    # identities above; it does not silently claim a shared front end.
    lowercase(reference["acquired"]) == "true"
end

mutable struct ShardContext
    shard::ShardSpec
    reference_sha256::String
    references::Dict{Tuple{Float64,Int},Dict{String,String}}
    paper::Any
    support::Any
    lfm::Any
    settings::Any
    jade::Any
    candidate::Any
    code::Any
    graph::Any
    layouts::Any
    geometry::Any
    pilot_guard::Any
    capture_entry::Any
    capture::Any
    schedule::Any
    physical::Dict{Int,Any}
end

function load_paper_support_latest()
    backend = load_backend(); R = backend.R
    # The archived EVAL runner defines this loader at run time.  Attempt 001
    # called it directly and stopped on Julia's world-age guard before any Red
    # packet was reconstructed.  Resolve and invoke it in the latest world;
    # the receiver, case construction, and scientific protocol are unchanged.
    paper_loader = Base.invokelatest(getproperty, R, :load_paper_support)
    Base.invokelatest(paper_loader, runtime_root())
end

function make_shard_context(shard::ShardSpec, plan=campaign())
    refs = baseline_references(shard, plan)
    paper = load_paper_support_latest()
    Base.invokelatest(make_shard_context_loaded, shard, refs, paper)
end

function make_shard_context_loaded(shard, refs, paper)
    backend = load_backend(); R = backend.R
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(shard.pilot.path)
    R.check_geometry(settings)
    settings.seed == 4 && settings.frames == 47 &&
        settings.nbits == shard.pilot.payload_bits ||
        throw(IntegrityError("$(shard.pilot.id): configuration semantics changed"))
    receivers = R.build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    graph = R.paper_graph_evidence(code)
    graph.parity_sha256 == EXPECTED_GRAPH_SHA256 ||
        throw(IntegrityError("LDPC graph changed"))
    code.k == 2550 && code.n == 10200 && code.seed == 169_616_412 &&
        code.method == "frame_sparse" && code.npc == 14 ||
        throw(IntegrityError("LDPC identity changed"))
    capture_entry = R.selected_capture(capture_root(), shard.capture.index, support)
    capture_entry.path == shard.capture.path &&
        capture_entry.sha256 == shard.capture.sha256 &&
        capture_entry.bytes == shard.capture.bytes ||
        throw(IntegrityError("capture identity changed: $(shard.capture.name)"))
    layouts = R.CORE._frame_layouts(candidate, settings.fs)
    length(layouts) == 5 || throw(IntegrityError("OFDM-symbol count changed"))
    sum(length(layout.pilot_idx) for layout in layouts) == shard.pilot.pilot_tones ||
        throw(IntegrityError("pilot-tone count changed"))
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = R.acquisition_guard(jade, settings, lfm)
    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=shard.hydrophone,
        name=shard.capture.name)
    probe_payload = falses(settings.nbits)
    probe = lfm.wrap(JadeJcade.modulate(jade, probe_payload, settings.fc, settings.fs),
        geometry)
    channel_samples = length(support.channel_input(probe, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    ShardContext(shard, refs.sha256, refs.references, paper, support, lfm, settings,
        jade, candidate, code, graph, layouts, geometry, pilot_guard, capture_entry,
        capture, schedule, Dict{Int,Any}())
end

function physical_frame!(context::ShardContext, case::CaseSpec)
    get!(context.physical, case.frame) do
        payload = rand(MersenneTwister(case.payload_seed), Bool, context.settings.nbits)
        transmitted = context.lfm.wrap(JadeJcade.modulate(context.jade, payload,
            context.settings.fc, context.settings.fs), context.geometry)
        channel_input = context.support.channel_input(transmitted, context.capture.fs,
            context.settings.fs)
        guarded = context.support.apply_capture(context.capture, channel_input;
            snapshot=context.schedule.starts[case.frame])
        replayed = context.support.modem_output(guarded, context.capture.fs,
            context.settings.fs)
        normalized_noise = randn(MersenneTwister(case.noise_seed), ComplexF64,
            length(replayed))
        (; payload, transmitted, replayed, normalized_noise,
           snapshot=context.schedule.starts[case.frame],
           reference_power=mean(abs2, replayed),
           payload_sha256=context.support.sha_payload(payload),
           transmitted_sha256=context.support.sha_signal(transmitted),
           replayed_sha256=context.support.sha_signal(replayed))
    end
end

function reconstruct_case(context::ShardContext, case::CaseSpec)
    backend = load_backend(); R = backend.R
    physical = physical_frame!(context, case)
    noise_power = physical.reference_power / 10.0^(case.snr_db / 10.0)
    noise = sqrt(noise_power) .* physical.normalized_noise
    received = physical.replayed + noise
    acquired = context.lfm.acquire(received, context.geometry;
        fc=context.settings.fc, context.pilot_guard)
    hashes = (;
        payload=physical.payload_sha256,
        transmitted=physical.transmitted_sha256,
        replayed=physical.replayed_sha256,
        noise=context.support.sha_signal(noise),
        received=context.support.sha_signal(received),
        corrected="",
    )
    common = (; acquisition_succeeded=acquired.diagnostics.acquired, context, case,
        payload=physical.payload, transmitted=physical.transmitted,
        replayed=physical.replayed, noise, received, acquired,
        snapshot=physical.snapshot, reference_power=physical.reference_power,
        noise_power, hashes)
    if !acquired.diagnostics.acquired
        reference = context.references[(case.snr_db, case.frame)]
        baseline_acquired = assert_reference(case, reference, common)
        return merge(common, (; baseline_acquisition_succeeded=baseline_acquired))
    end
    corrected = acquired.waveform
    audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_p0_slides_construction)
    context.candidate.decoder_audit === nothing ||
        throw(IntegrityError("candidate decoder audit already active"))
    context.candidate.decoder_audit = audit
    observations = acquisition = problem = nothing
    selected_index = 0
    try
        observations = R.CORE._frame_observations(context.candidate, corrected,
            length(context.layouts))
        acquisition = R.CORE._joint_cz_acquisition_candidates(context.candidate,
            context.layouts, observations)
        selected_index = argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                 for item in acquisition])
        selected = acquisition[selected_index]
        problem = R.CORE._joint_cz_materialize_candidate(context.candidate,
            context.code, context.layouts, observations, R.CORE._joint_cz_problem,
            selected)
    finally
        context.candidate.decoder_audit = nothing
    end
    forbidden = R.audit_zero(audit)
    forbidden.zero || throw(IntegrityError("case construction invoked a decoder"))
    count(problem.fixed) == case.shard.pilot.known_coordinates ||
        throw(IntegrityError("known-coordinate count changed"))
    completed_hashes = merge(hashes, (; corrected=context.support.sha_signal(corrected)))
    completed = merge(common, (; corrected, observations, acquisition, selected_index,
        problem, hashes=completed_hashes, construction_forbidden_call_audit=forbidden))
    reference = context.references[(case.snr_db, case.frame)]
    baseline_acquired = assert_reference(case, reference, completed)
    merge(completed, (; baseline_acquisition_succeeded=baseline_acquired))
end

function initial_bits(R, problem)
    Float64.(R.candidate_initialization(problem; materialize_state=false).b)
end

function registered_config(backend, problem, noise_power)
    registered = backend.EVAL.T.registered_prior(problem, noise_power)
    backend.C.JT.active_prior(registered.prior) ||
        throw(IntegrityError("registered temporal prior is inactive"))
    all(isfinite, registered.prior.gain) &&
        all(value -> isfinite(value) && value > 0, registered.prior.precision) ||
        throw(IntegrityError("registered temporal prior is invalid"))
    registered
end

function validate_cache(counters, channel_blocks::Integer)
    expected = channel_blocks > 0 ? 1 : 0
    counters.pattern_builds == expected && counters.symbolic_analyses == expected &&
        counters.symbolic_analysis_attempts == expected &&
        counters.symbolic_analysis_successes == expected &&
        counters.numeric_factorizations == channel_blocks &&
        counters.numeric_factorization_attempts == channel_blocks &&
        counters.numeric_factorization_successes == channel_blocks &&
        counters.linear_solves == channel_blocks &&
        counters.linear_solve_attempts == channel_blocks &&
        counters.linear_solve_successes == channel_blocks &&
        counters.numeric_refills == max(channel_blocks - expected, 0) &&
        counters.pattern_mismatches == 0 && counters.pattern_fallbacks == 0 &&
        counters.postbuild_triplet_rebuilds == 0 &&
        counters.postbuild_sparse_rebuilds == 0 && counters.postbuild_findnz_calls == 0 &&
        counters.pattern_intact && !counters.poisoned
end

function validate_numerical_failure(result, channel_blocks::Integer)
    counters = result.cache_counters
    result.numerical_status === :failed && !result.accepted &&
        result.numerical_reason in SCORABLE_NUMERICAL_FAILURES &&
        result.trace.exception === nothing &&
        result.numerical_failure_update !== nothing &&
        result.trace.termination_reason === :numerical_failure &&
        counters.pattern_builds in 0:1 && counters.symbolic_analyses in 0:1 &&
        counters.symbolic_analysis_attempts >= counters.symbolic_analysis_successes >= 0 &&
        counters.numeric_factorization_attempts >= counters.numeric_factorization_successes >= 0 &&
        counters.linear_solve_attempts >= counters.linear_solve_successes >= 0 &&
        counters.numeric_factorization_successes == channel_blocks &&
        counters.linear_solve_successes == channel_blocks &&
        counters.pattern_mismatches == 0 && counters.pattern_fallbacks == 0 &&
        counters.postbuild_triplet_rebuilds == 0 &&
        counters.postbuild_sparse_rebuilds == 0 && counters.postbuild_findnz_calls == 0
end

function terminal_integrity_error(result, audit_zero::Bool, cache_ok::Bool)
    exception_text = something(result.trace.exception, "not_available")
    !audit_zero ? "CAJODE invoked a forbidden decoder" :
    result.trace.exception !== nothing ?
        "CAJODE trace recorded a terminal exception: $exception_text" :
    !(result.numerical_status in (:passed, :failed)) ?
        "CAJODE returned an unregistered numerical status: $(result.numerical_status)" :
    result.numerical_status === :passed && !cache_ok ?
        "CAJODE success cache invariants failed" :
    result.numerical_status === :failed && !cache_ok ?
        "CAJODE returned an unregistered failure: reason=$(result.numerical_reason)" : nothing
end

function solve_cajode(reconstructed; iterations=SCIENTIFIC_MAX_UPDATES)
    backend = load_backend(); R, C = backend.R, backend.C
    problem = reconstructed.problem
    plan = C.JC.prepare(problem)
    registered = registered_config(backend, problem, reconstructed.noise_power)
    bits = initial_bits(R, problem)
    audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_p0_slides)
    modem = reconstructed.context.candidate
    modem.decoder_audit === nothing || throw(IntegrityError("decoder audit already active"))
    modem.decoder_audit = audit
    timed = try
        @timed C.solve(problem, problem.C0, bits; plan, config=registered.config,
            iterations, channel_kkt_tolerance=TOLERANCE,
            nonincrease_tolerance=TOLERANCE,
            accept_word=word -> R.acceptance_predicate(modem,
                reconstructed.context.code, word,
                reconstructed.case.shard.pilot.payload_bits),
            early_stop_on_accepted=true, audit_systems=false)
    finally
        modem.decoder_audit = nothing
    end
    forbidden = R.audit_zero(audit)
    result = timed.value
    channel_blocks = count(update -> get(update, :channel_ran, false),
        result.trace.updates)
    valid_cache = result.numerical_status === :passed ?
        validate_cache(result.cache_counters, channel_blocks) :
        validate_numerical_failure(result, channel_blocks)
    terminal = terminal_integrity_error(result, forbidden.zero, valid_cache)
    terminal === nothing || throw(IntegrityError(terminal))
    (; result, seconds=timed.time, bytes=timed.bytes,
       gctime=timed.gctime, audit=forbidden, registered, cache_valid=valid_cache)
end

word_sha256(R, word) = R.word_sha256(word)

function acquisition_failure_row(reconstructed, reference_sha256,
                                 maximum_updates::Integer)
    case = reconstructed.case; shard = case.shard
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => shard.id,
        "pilot_id" => shard.pilot.id, "pilot_percent" => shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
        "frame" => case.frame, "snapshot" => reconstructed.snapshot,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => shard.pilot.payload_bits,
        "known_coordinates" => shard.pilot.known_coordinates,
        "pilot_tones" => shard.pilot.pilot_tones, "coded_bits" => 10200,
        "code_rate" => 0.25, "baseline_manifest_sha256" => reference_sha256,
        "capture_sha256" => shard.capture.sha256,
        "payload_sha256" => reconstructed.hashes.payload,
        "transmitted_sha256" => reconstructed.hashes.transmitted,
        "replayed_sha256" => reconstructed.hashes.replayed,
        "noise_sha256" => reconstructed.hashes.noise,
        "received_sha256" => reconstructed.hashes.received,
        "corrected_sha256" => "",
        "baseline_acquisition_succeeded" => reconstructed.baseline_acquisition_succeeded,
        "acquisition_succeeded" => false,
        "returned_word" => false, "scored" => false, "payload_errors" => "",
        "ber" => "", "payload_exact" => false, "coded_errors" => "",
        "codeword_exact" => "", "crc_valid" => "", "syndrome" => "",
        "syndrome_valid" => "", "known_bits_valid" => "",
        "strict_packet_success" => false, "receiver_accepted" => false,
        "maximum_updates" => maximum_updates,
        "iterations_requested" => 0, "updates" => 0, "update_attempts" => 0,
        "numerical_status" => "not_run", "numerical_reason" => "not_run",
        "termination_reason" => "cajode_acquisition_failure",
        "failure_class" => "cajode_acquisition_failure", "decoder_calls" => 0,
        "decoder_feedback_to_channel" => false, "elapsed_seconds" => "",
        "allocated_bytes" => "", "truth_word_sha256" => "",
        "returned_word_sha256" => "", "prior_active" => false,
        "prior_precision_min" => "", "prior_precision_max" => "",
        "cache_valid" => false, "completed_utc" => utc(),
    )
end

function scored_row(reconstructed, solve, reference_sha256,
                    maximum_updates::Integer)
    backend = load_backend(); R = backend.R
    case = reconstructed.case; shard = case.shard; result = solve.result
    # Truth is formed only after the CAJODE solve has returned.
    truth = R.full_codeword(reconstructed.context.candidate,
        reconstructed.context.code, reconstructed.payload).word
    decoded = R.payload_and_framed(reconstructed.context.candidate,
        reconstructed.context.code, result.word, shard.pilot.payload_bits)
    truth_decoded = R.payload_and_framed(reconstructed.context.candidate,
        reconstructed.context.code, truth, shard.pilot.payload_bits)
    payload_errors = count(decoded.payload .!= truth_decoded.payload)
    coded_errors = count(result.word .!= truth)
    crc = R.acceptance_predicate(reconstructed.context.candidate,
        reconstructed.context.code, result.word, shard.pilot.payload_bits)
    fixed = all(result.word[reconstructed.problem.fixed] .==
        reconstructed.problem.fixed_bits[reconstructed.problem.fixed])
    numerical = string(result.numerical_status)
    iterations_requested = result.trace.iterations_requested
    iterations_requested == maximum_updates || throw(IntegrityError(
        "CAJODE trace requested $iterations_requested updates, expected $maximum_updates"))
    0 <= result.trace.iterations_run <= result.trace.update_attempts <=
        iterations_requested || throw(IntegrityError(
            "CAJODE trace exceeded or contradicted its registered update budget"))
    strict = payload_errors == 0 && crc && result.syndrome == 0 && fixed &&
        numerical == "passed"
    failure = strict ? "success" : numerical != "passed" ? "numerical_failure" :
        result.trace.iterations_run >= maximum_updates ?
            "budget_exhausted_or_invalid_word" : "returned_wrong_or_invalid_word"
    precision = solve.registered.prior.precision
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => shard.id,
        "pilot_id" => shard.pilot.id, "pilot_percent" => shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
        "frame" => case.frame, "snapshot" => reconstructed.snapshot,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => shard.pilot.payload_bits,
        "known_coordinates" => shard.pilot.known_coordinates,
        "pilot_tones" => shard.pilot.pilot_tones, "coded_bits" => 10200,
        "code_rate" => 0.25, "baseline_manifest_sha256" => reference_sha256,
        "capture_sha256" => shard.capture.sha256,
        "payload_sha256" => reconstructed.hashes.payload,
        "transmitted_sha256" => reconstructed.hashes.transmitted,
        "replayed_sha256" => reconstructed.hashes.replayed,
        "noise_sha256" => reconstructed.hashes.noise,
        "received_sha256" => reconstructed.hashes.received,
        "corrected_sha256" => reconstructed.hashes.corrected,
        "baseline_acquisition_succeeded" => reconstructed.baseline_acquisition_succeeded,
        "acquisition_succeeded" => true, "returned_word" => true,
        "scored" => true, "payload_errors" => payload_errors,
        "ber" => payload_errors / shard.pilot.payload_bits,
        "payload_exact" => payload_errors == 0, "coded_errors" => coded_errors,
        "codeword_exact" => coded_errors == 0, "crc_valid" => crc,
        "syndrome" => result.syndrome, "syndrome_valid" => result.syndrome == 0,
        "known_bits_valid" => fixed, "strict_packet_success" => strict,
        "receiver_accepted" => result.accepted,
        "maximum_updates" => maximum_updates,
        "iterations_requested" => iterations_requested,
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "numerical_status" => numerical,
        "numerical_reason" => string(result.numerical_reason),
        "termination_reason" => string(result.termination_reason),
        "failure_class" => failure, "decoder_calls" => 0,
        "decoder_feedback_to_channel" => false,
        "elapsed_seconds" => solve.seconds, "allocated_bytes" => solve.bytes,
        "truth_word_sha256" => word_sha256(R, truth),
        "returned_word_sha256" => word_sha256(R, result.word),
        "prior_active" => true, "prior_precision_min" => minimum(precision),
        "prior_precision_max" => maximum(precision),
        "cache_valid" => solve.cache_valid, "completed_utc" => utc(),
    )
end

function execute_case(context::ShardContext, case::CaseSpec;
                      iterations=SCIENTIFIC_MAX_UPDATES)
    reconstructed = Base.invokelatest(reconstruct_case, context, case)
    if !reconstructed.acquisition_succeeded
        return (; row=acquisition_failure_row(reconstructed, context.reference_sha256,
                iterations),
            reconstructed, solve=nothing)
    end
    solve = Base.invokelatest(solve_cajode, reconstructed; iterations)
    row = scored_row(reconstructed, solve, context.reference_sha256, iterations)
    (; row, reconstructed, solve)
end

function generated_preflight(; root=RESULT_ROOT)
    with_named_lock("campaign"; root) do
        with_named_lock("preflight"; root) do
            target = preflight_completion_path(; root)
            failure = preflight_stage_failure_path(; root)
            reject_terminal_failure(failure, target, "generated preflight")
            if isfile(target)
                verify_generated_preflight(target; root)
                return target
            elseif artifact_exists(target)
                throw(IntegrityError("invalid generated-preflight completion target: $target"))
            end

            started = preflight_stage_started_path(; root)
            stage_fields = Dict{String,Any}(
                "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
                "red_capture_data_permitted" => false,
                "predecessor_receipt_authentication_permitted" => true,
            )
            if artifact_exists(started)
                isfile(started) || throw(IntegrityError(
                    "invalid generated-preflight stage-started target: $started"))
                ensure_stage_started(started, "preflight", stage_fields)
                error = IntegrityError(
                    "generated preflight started previously without completion; refusing to rerun")
                write_stage_failure(failure, "preflight", error, started)
                throw(error)
            end
            ensure_stage_started(started, "preflight", stage_fields)

            try
                provenance = verify_static_provenance()
                backend = load_backend(); R = backend.R
                # The archived EVAL module is included at run time, so even property lookup
                # must enter the newest world before calling its dynamically defined loader.
                paper_loader = Base.invokelatest(getproperty, R, :load_paper_support)
                paper = Base.invokelatest(paper_loader, runtime_root())
                records = Dict{String,Any}[]
                preflight_pilots = provenance.plan.pilots
                for pilot in preflight_pilots
                    record = Base.invokelatest(generated_layout_check, pilot, paper)
                    push!(records, record)
                end
                completion = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
                    "status" => "complete", "gate_passed" => true,
                    # Predecessor receipts are read only to authenticate attempt 002;
                    # no Red capture samples are opened by this generated-only gate.
                    "red_capture_data_opened" => false,
                    "predecessor_receipts_authenticated" => true,
                    "layouts" => records,
                    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                    "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
                    "captures" => [capture.index for capture in provenance.plan.captures],
                    "hydrophones" => copy(provenance.plan.hydrophones),
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => execution_identity(),
                    "finished_utc" => utc(),
                )
                atomic_toml(target, completion; refuse_existing=true)
                verify_generated_preflight(target; root)
                target
            catch error
                artifact_exists(target) ||
                    write_stage_failure(failure, "preflight", error, started)
                rethrow()
            end
        end
    end
end

function generated_layout_check(pilot::PilotSpec, paper)
    backend = load_backend(); R, C = backend.R, backend.C
    support = paper.support
    settings = support.read_configuration(pilot.path)
    R.check_geometry(settings)
    settings.seed == 4 && settings.frames == 47 && settings.nbits == pilot.payload_bits ||
        throw(IntegrityError("generated $(pilot.id) configuration semantics changed"))
    receivers = R.build_receivers_for_case(settings)
    layouts = R.CORE._frame_layouts(receivers.candidate, settings.fs)
    payload = rand(MersenneTwister(9_300 + pilot.payload_bits), Bool, settings.nbits)
    corrected = JadeJcade.modulate(receivers.jade, payload, settings.fc, settings.fs)
    noise_power = mean(abs2, corrected) * 1e-4
    corrected = corrected .+ sqrt(noise_power) .* randn(
        MersenneTwister(19_300 + pilot.payload_bits), ComplexF64, length(corrected))
    audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_generated_preflight)
    receivers.candidate.decoder_audit = audit
    problem = nothing
    try
        observations = R.CORE._frame_observations(receivers.candidate, corrected,
            length(layouts))
        acquisition = R.CORE._joint_cz_acquisition_candidates(receivers.candidate,
            layouts, observations)
        selected = acquisition[argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                       for item in acquisition])]
        problem = R.CORE._joint_cz_materialize_candidate(receivers.candidate,
            receivers.code, layouts, observations, R.CORE._joint_cz_problem, selected)
    finally
        receivers.candidate.decoder_audit = nothing
    end
    R.audit_zero(audit).zero || throw(IntegrityError("generated construction called decoder"))
    count(problem.fixed) == pilot.known_coordinates ||
        throw(IntegrityError("generated $(pilot.id) fixed-coordinate count changed"))
    pilot_tones = sum(length(layout.pilot_idx) for layout in layouts)
    pilot_tones == pilot.pilot_tones ||
        throw(IntegrityError("generated $(pilot.id) pilot-tone count changed"))
    plan = C.JC.prepare(problem)
    registered = registered_config(backend, problem, noise_power)
    bits = initial_bits(R, problem)
    solve_audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_generated_short_solve)
    receivers.candidate.decoder_audit = solve_audit
    result = try
        C.solve(problem, problem.C0, bits; plan, config=registered.config,
            iterations=1, channel_kkt_tolerance=TOLERANCE,
            nonincrease_tolerance=TOLERANCE,
            accept_word=word -> false, early_stop_on_accepted=true,
            audit_systems=false)
    finally
        receivers.candidate.decoder_audit = nothing
    end
    solve_forbidden = R.audit_zero(solve_audit)
    solve_forbidden.zero || throw(IntegrityError("generated short solve called decoder"))
    result.trace.update_attempts == 1 ||
        throw(IntegrityError("generated $(pilot.id) short solve did not attempt one update"))
    result.numerical_status === :passed || throw(IntegrityError(
        "generated $(pilot.id) short solve failed numerically: $(result.numerical_reason)"))
    channel_blocks = count(update -> get(update, :channel_ran, false),
        result.trace.updates)
    cache_ok = validate_cache(result.cache_counters, channel_blocks)
    cache_ok || throw(IntegrityError("generated $(pilot.id) cache invariants failed"))
    Dict{String,Any}("pilot_id" => pilot.id, "payload_bits" => pilot.payload_bits,
        "known_coordinates" => count(problem.fixed),
        "pilot_tones" => pilot_tones,
        "update_attempts" => result.trace.update_attempts,
        "numerical_status" => string(result.numerical_status),
        "prior_active" => C.JT.active_prior(registered.prior),
        "prior_valid" => all(isfinite, registered.prior.gain) &&
            all(value -> isfinite(value) && value > 0, registered.prior.precision),
        "cache_valid" => cache_ok, "forbidden_call_audit_zero" => solve_forbidden.zero,
        "shared_rx_identity" => C.RX === backend.EVAL.RX,
        "shared_jt_identity" => C.JT === backend.EVAL.JT,
        "shared_jc_identity" => C.JC === backend.EVAL.JC)
end

function verify_generated_preflight(path=preflight_completion_path();
                                    root=normpath(joinpath(dirname(path), "..")))
    failure = preflight_stage_failure_path(; root)
    reject_terminal_failure(failure, path, "generated preflight")
    isfile(path) || throw(IntegrityError(
        "generated preflight is absent; run `scripts/run_cajode.jl preflight`"))
    record = TOML.parsefile(path)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID && record["status"] == "complete" &&
        record["gate_passed"] === true &&
        record["red_capture_data_opened"] === false &&
        record["predecessor_receipts_authenticated"] === true &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        Int.(record["captures"]) == [1] && Int.(record["hydrophones"]) == [1] &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("generated preflight is invalid or stale"))
    started = preflight_stage_started_path(; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("generated preflight stage-started receipt changed"))
    layouts = record["layouts"]
    plan = campaign()
    expected_pilots = plan.pilots
    length(layouts) == length(expected_pilots) ||
        throw(IntegrityError("generated preflight is incomplete"))
    expected = Dict(pilot.id => pilot for pilot in expected_pilots)
    Set(String(row["pilot_id"]) for row in layouts) == Set(keys(expected)) ||
        throw(IntegrityError("generated preflight pilot IDs changed"))
    for row in layouts
        pilot = expected[String(row["pilot_id"])]
        row["payload_bits"] == pilot.payload_bits &&
            row["known_coordinates"] == pilot.known_coordinates &&
            row["pilot_tones"] == pilot.pilot_tones &&
            row["update_attempts"] == 1 && row["numerical_status"] == "passed" &&
            row["prior_active"] === true && row["prior_valid"] === true &&
            row["cache_valid"] === true && row["forbidden_call_audit_zero"] === true &&
            row["shared_rx_identity"] === true && row["shared_jt_identity"] === true &&
            row["shared_jc_identity"] === true || throw(IntegrityError(
                "generated preflight gate failed for $(pilot.id)"))
    end
    record
end

function anchor_case(plan=campaign())
    capture = only(item for item in plan.captures if item.index == 1)
    shard = ShardSpec(plan.anchor_pilot, capture, 1,
        "$(plan.anchor_pilot.id)-red1-h1")
    frame = 2
    payload_seed = 4 + 100_000 * capture.index + frame
    noise_seed = 4 + 10_000_000 + 100_000 * capture.index +
        1_000 * shard.hydrophone + frame
    CaseSpec(shard, 18.0, frame, payload_seed, noise_seed,
        "$(plan.anchor_pilot.id)-snr18-red1-h1-f02")
end

function anchor_fingerprint(result)
    backend = load_backend(); R = backend.R
    state = result.state
    history_io = IOBuffer()
    for word in result.hard_word_history
        write(history_io, UInt64(length(word))); write(history_io, UInt8.(word))
    end
    Dict{String,Any}(
        "word_sha256" => R.word_sha256(result.word),
        "hard_word_history_sha256" => bytes2hex(sha256(take!(history_io))),
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "accepted" => result.accepted, "syndrome" => result.syndrome,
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

function scientific_counters(counters)
    excluded = Set((:audit_assemblies, :system_audits, :system_audits_passed,
                    :solve_claimed))
    names = Tuple(name for name in propertynames(counters) if !(name in excluded))
    NamedTuple{names}(Tuple(getproperty(counters, name) for name in names))
end

function terminal_expected(result)
    state = result.state
    (; decision=anchor_fingerprint(result), word=copy(result.word),
       hard_word_history=copy.(result.hard_word_history), trace=result.trace,
       state=(; C=copy(state.C), b=copy(state.b), x=copy(state.x),
           parity=(; q=copy(state.parity.q), z=copy(state.parity.z),
               dual=copy(state.parity.dual),
               total_updates=state.parity.total_updates,
               projection_calls=state.parity.projection_calls,
               violated_facets=state.parity.violated_facets,
               bisection_steps=state.parity.bisection_steps), steps=state.steps),
       scientific_counters=scientific_counters(result.cache_counters))
end

terminal_expected_latest(result) = Base.invokelatest(terminal_expected, result)

function verify_anchor_record(path=joinpath(RESULT_ROOT, "anchor", "completion.toml");
                              root=normpath(joinpath(dirname(path), "..")))
    failure = anchor_stage_failure_path(; root)
    reject_terminal_failure(failure, path, "anchor")
    isfile(path) || throw(IntegrityError(
        "measured anchor is absent; run `scripts/run_cajode.jl run-anchor`"))
    record = TOML.parsefile(path)
    record["attempt_id"] == ATTEMPT_ID && record["status"] == "complete" &&
        record["gate_passed"] === true && record["full_terminal_reproduction"] === true &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        record["anchor_updates"] == 51 && record["anchor_update_attempts"] == 51 &&
        record["anchor_first_valid_iteration"] == 51 &&
        record["anchor_first_accepted_iteration"] == 51 &&
        record["scientific_budget_precedes_anchor_acceptance"] === true &&
        Int.(record["captures"]) == [1] && Int.(record["hydrophones"]) == [1] &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("anchor record is invalid or stale"))
    decision = record["decision"]
    decision["updates"] == 51 && decision["update_attempts"] == 51 &&
        decision["first_valid_iteration"] == 51 &&
        decision["first_accepted_iteration"] == 51 &&
        decision["accepted"] === true && decision["syndrome"] == 0 &&
        decision["known_bits_valid"] === true &&
        decision["word_sha256"] ==
            "40b04204bf80c95a4bb3b1c58049d082fa948923f96795db2743cf8e24199633" &&
        record["archived_expected_sha256"] == EXPECTED_ANCHOR_SHA256 &&
        record["archived_equivalence_sha256"] == EXPECTED_ANCHOR_EQUIVALENCE_SHA256 ||
        throw(IntegrityError("anchor decision evidence changed"))
    case = anchor_case()
    case_root = anchor_case_result_root(; root)
    completion = validate_case_completion(case; root=case_root,
        maximum_updates=ANCHOR_MAX_UPDATES)
    record["case_completion_sha256"] == completion.sha256 ||
        throw(IntegrityError("anchor case completion changed"))
    started = anchor_stage_started_path(; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("anchor stage-started receipt changed"))
    record
end

function run_anchor()
    verify_generated_preflight()
    verify_static_provenance(; verify_captures=true)
    with_route3_lock() do
        with_named_lock("campaign") do
            with_named_lock("anchor") do
            target = joinpath(RESULT_ROOT, "anchor", "completion.toml")
            failure = anchor_stage_failure_path()
            reject_terminal_failure(failure, target, "anchor")
            isfile(target) && return verify_anchor_record(target)
            artifact_exists(target) && throw(IntegrityError(
                "invalid anchor-completion target: $target"))
            plan = campaign(); case = anchor_case(plan)
            started = anchor_stage_started_path()
            ensure_stage_started(started, "anchor", Dict("case_id" => case.case_id))
            try
                case_root = anchor_case_result_root()
                ispath(case_started_path(case; root=case_root)) && throw(IntegrityError(
                    "anchor has already started without a terminal gate; refusing to rerun"))
                context = make_shard_context(case.shard, plan)
                mark_case_started(case; root=case_root,
                    maximum_updates=ANCHOR_MAX_UPDATES)
                outcome = Base.invokelatest(execute_case, context, case;
                    iterations=ANCHOR_MAX_UPDATES)
                outcome.solve === nothing && throw(IntegrityError("anchor acquisition failed"))
                expected_path = joinpath(speed_root(), "equivalence-48", "cases",
                    "red1-h1-f02", "candidate-expected.bin")
                equivalence_path = joinpath(speed_root(), "equivalence-48", "cases",
                    "red1-h1-f02", "equivalence.toml")
                sha_file(expected_path) == EXPECTED_ANCHOR_SHA256 ||
                    throw(IntegrityError("archived anchor changed"))
                sha_file(equivalence_path) == EXPECTED_ANCHOR_EQUIVALENCE_SHA256 ||
                    throw(IntegrityError("archived anchor equivalence changed"))
                expected = open(deserialize, expected_path)
                observed_terminal = terminal_expected_latest(outcome.solve.result)
                isequal(observed_terminal, expected) || throw(IntegrityError(
                    "CAJODE anchor full state/trace does not reproduce SPEED-S1-002"))
                observed = observed_terminal.decision
                observed["updates"] == 51 && observed["update_attempts"] == 51 &&
                    observed["first_valid_iteration"] == 51 &&
                    observed["first_accepted_iteration"] == 51 || throw(IntegrityError(
                        "authenticated anchor no longer accepts exactly at update 51"))
                equivalence = TOML.parsefile(equivalence_path)
                observed == equivalence["candidate_decision"] || throw(IntegrityError(
                    "CAJODE anchor decision record differs from SPEED-S1-002"))
                case_path = write_case_completion(case, outcome.row; root=case_root,
                    maximum_updates=ANCHOR_MAX_UPDATES)
                record = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
                    "status" => "complete", "gate_passed" => true,
                    "full_terminal_reproduction" => true,
                    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                    "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
                    "anchor_updates" => observed["updates"],
                    "anchor_update_attempts" => observed["update_attempts"],
                    "anchor_first_valid_iteration" =>
                        observed["first_valid_iteration"],
                    "anchor_first_accepted_iteration" =>
                        observed["first_accepted_iteration"],
                    "scientific_budget_precedes_anchor_acceptance" =>
                        SCIENTIFIC_MAX_UPDATES < observed["first_accepted_iteration"],
                    "captures" => [1], "hydrophones" => [1],
                    "case_id" => case.case_id,
                    "case_completion_sha256" => sha_file(case_path),
                    "archived_expected_sha256" => EXPECTED_ANCHOR_SHA256,
                    "archived_equivalence_sha256" => EXPECTED_ANCHOR_EQUIVALENCE_SHA256,
                    "decision" => observed,
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => execution_identity(),
                    "finished_utc" => utc(),
                )
                atomic_toml(target, record; refuse_existing=true)
                record
            catch error
                case_root = anchor_case_result_root()
                if isfile(case_started_path(case; root=case_root)) &&
                        !artifact_exists(case_failure_path(case; root=case_root)) &&
                        !artifact_exists(case_completion_path(case; root=case_root))
                    write_case_failure(case, error; root=case_root,
                        maximum_updates=ANCHOR_MAX_UPDATES)
                end
                artifact_exists(target) || write_stage_failure(
                    failure, "anchor", error, started,
                    Dict("case_id" => case.case_id))
                rethrow()
            end
            end
        end
    end
end

function with_named_lock(body::Function, name::AbstractString; root=RESULT_ROOT)
    directory = joinpath(root, ".locks")
    mkpath(directory)
    path = joinpath(directory, name * ".lock")
    io = open(path, "w")
    operation = 2 | 4 # LOCK_EX | LOCK_NB
    result = ccall(:flock, Cint, (Cint, Cint), fd(io), operation)
    result == 0 || (close(io); throw(IntegrityError("execution target is already locked: $name")))
    try
        body()
    finally
        close(io)
    end
end


with_shard_lock(body::Function, shard::ShardSpec; root=RESULT_ROOT) =
    with_named_lock(body, shard.id; root)

function with_route3_lock(body::Function)
    io = open(ROUTE3_LOCK_PATH, "w")
    operation = 2 | 4 # LOCK_EX | LOCK_NB
    result = ccall(:flock, Cint, (Cint, Cint), fd(io), operation)
    result == 0 || (close(io); throw(IntegrityError(
        "another Route-3 scientific receiver process holds $ROUTE3_LOCK_PATH")))
    try
        body()
    finally
        close(io)
    end
end

function case_set_sha256(cases, completion_sha256_by_case::AbstractDict)
    entries = String[]
    for case in cases
        haskey(completion_sha256_by_case, case.case_id) || throw(IntegrityError(
            "case digest is missing from shard set: $(case.case_id)"))
        push!(entries, "$(case.case_id)\t$(completion_sha256_by_case[case.case_id])")
    end
    sha_text(join(entries, '\n') * "\n")
end

function verified_case_set_sha256(cases; root=RESULT_ROOT,
                                  identity=execution_identity())
    digests = Dict{String,String}()
    for case in cases
        completion = validate_case_completion(case; root, identity)
        digests[case.case_id] = completion.sha256
    end
    case_set_sha256(cases, digests)
end

function validate_shard_completion_record(record::AbstractDict, shard::ShardSpec,
                                          cases, baseline_sha256::AbstractString,
                                          case_set_sha256::AbstractString;
                                          identity=execution_identity())
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["shard_id"] == shard.id &&
        record["pilot_id"] == shard.pilot.id &&
        record["capture"] == shard.capture.index &&
        record["hydrophone"] == shard.hydrophone &&
        record["status"] == "complete" &&
        record["case_count"] == length(cases) && length(cases) == 752 &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["baseline_manifest_sha256"] == baseline_sha256 &&
        record["case_completion_set_sha256"] == case_set_sha256 &&
        get(record, "stage_started_sha256", nothing) isa AbstractString &&
        length(record["stage_started_sha256"]) == 64 &&
        record["execution_identity_sha256"] == identity || throw(IntegrityError(
            "shard completion is invalid or stale: $(shard.id)"))
    true
end

function validate_shard_completion(shard::ShardSpec; plan=campaign(), root=RESULT_ROOT,
                                   identity=execution_identity())
    path = shard_completion_path(shard; root)
    failure = shard_stage_failure_path(shard; root)
    reject_terminal_failure(failure, path, "shard $(shard.id)")
    isfile(path) || throw(IntegrityError("shard completion is missing: $(shard.id)"))
    cases = cases_for(shard, plan)
    baseline_path = baseline_manifest_path(shard)
    isfile(baseline_path) || throw(IntegrityError(
        "baseline packet manifest is missing: $baseline_path"))
    baseline_sha256 = sha_file(baseline_path)
    case_set_sha256 = verified_case_set_sha256(cases; root, identity)
    record = TOML.parsefile(path)
    started = shard_stage_started_path(shard; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("shard stage-started receipt changed: $(shard.id)"))
    validate_shard_completion_record(record, shard, cases, baseline_sha256,
        case_set_sha256; identity)
    (; path, record, sha256=sha_file(path))
end

function run_shard(shard::ShardSpec)
    verify_generated_preflight(); verify_anchor_record()
    verify_static_provenance(; verify_captures=true)
    with_route3_lock() do
        with_named_lock("campaign") do
            with_shard_lock(shard) do
            plan = campaign()
            target = shard_completion_path(shard)
            failure = shard_stage_failure_path(shard)
            reject_terminal_failure(failure, target, "shard $(shard.id)")
            if isfile(target)
                return validate_shard_completion(shard; plan).record
            elseif artifact_exists(target)
                throw(IntegrityError("invalid shard-completion target: $target"))
            end
            started = shard_stage_started_path(shard)
            ensure_stage_started(started, "shard", Dict(
                "shard_id" => shard.id,
                "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES))
            cases = cases_for(shard, plan)
            identity = execution_identity()
            completed = 0
            try
                context = make_shard_context(shard, plan)
                for (index, case) in enumerate(cases)
                    path = case_completion_path(case)
                    case_failure = case_failure_path(case)
                    reject_terminal_failure(case_failure, path,
                        "case $(case.case_id)")
                    if isfile(path)
                        validate_case_completion(case; identity)
                        completed += 1
                        continue
                    elseif artifact_exists(path)
                        throw(IntegrityError(
                            "invalid case-completion target: $(case.case_id)"))
                    end
                    artifact_exists(case_started_path(case)) && throw(IntegrityError(
                        "$(case.case_id) started previously without completion; refusing to rerun"))
                    mark_case_started(case)
                    outcome = try
                        value = Base.invokelatest(execute_case, context, case;
                            iterations=SCIENTIFIC_MAX_UPDATES)
                        write_case_completion(case, value.row;
                            maximum_updates=SCIENTIFIC_MAX_UPDATES)
                        value
                    catch error
                        artifact_exists(case_completion_path(case)) ||
                            write_case_failure(case, error)
                        rethrow()
                    end
                    completed += 1
                    @printf("[%s] %d/%d %s %s\n", utc(), index, length(cases),
                        case.case_id, outcome.row["failure_class"])
                    flush(stdout)
                end
                record = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
                    "shard_id" => shard.id, "pilot_id" => shard.pilot.id,
                    "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
                    "status" => "complete", "case_count" => completed,
                    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                    "baseline_manifest_sha256" => context.reference_sha256,
                    "case_completion_set_sha256" => verified_case_set_sha256(cases; identity),
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => identity, "finished_utc" => utc(),
                )
                atomic_toml(target, record; refuse_existing=true)
                validate_shard_completion(shard; plan, identity).record
            catch error
                artifact_exists(target) || write_stage_failure(
                    failure, "shard", error, started,
                    Dict("shard_id" => shard.id))
                rethrow()
            end
            end
        end
    end
end

function run_all()
    verify_generated_preflight(); verify_anchor_record()
    plan = campaign()
    for (index, shard) in enumerate(plan.shards)
        @printf("[%s] shard %d/%d %s\n", utc(), index, length(plan.shards), shard.id)
        flush(stdout)
        run_shard(shard)
    end
    aggregate()
end

csv_cell(value) = begin
    text = string(value)
    occursin(r"[,\"\n]", text) ? "\"" * replace(text, "\"" => "\"\"") * "\"" : text
end

function atomic_text(path::AbstractString, text::AbstractString)
    mkpath(dirname(path)); temporary, io = mktemp(dirname(path); cleanup=false)
    try
        write(io, text); flush(io); close(io); mv(temporary, path; force=true)
    catch
        isopen(io) && close(io); ispath(temporary) && rm(temporary; force=true); rethrow()
    end
    path
end

function csv_text(rows, columns)
    io = IOBuffer(); println(io, join(columns, ','))
    for row in rows
        println(io, join((csv_cell(get(row, column, "")) for column in columns), ','))
    end
    String(take!(io))
end

json_escape(text) = replace(string(text), '\\' => "\\\\", '"' => "\\\"",
    '\n' => "\\n", '\r' => "\\r", '\t' => "\\t")
function json_value(value)
    value isa AbstractDict && return "{" * join(("\"$(json_escape(key))\":" *
        json_value(value[key]) for key in sort!(collect(keys(value)); by=string)), ",") * "}"
    value isa AbstractVector && return "[" * join(json_value.(value), ",") * "]"
    value isa AbstractString && return "\"$(json_escape(value))\""
    value isa Bool && return value ? "true" : "false"
    value === nothing && return "null"
    value isa Number && return string(value)
    error("unsupported JSON value: $(typeof(value))")
end

function require_complete_production_aggregate(is_primary_root::Bool,
                                               complete::Bool,
                                               missing_cases,
                                               missing_shards)
    is_primary_root && !complete && throw(IntegrityError(
        "production aggregate is incomplete: " *
        "$(length(missing_cases)) case(s) and $(length(missing_shards)) shard(s) missing"))
    true
end

function aggregate_unlocked(; root=RESULT_ROOT)
    plan = campaign(); identity = execution_identity()
    is_primary_root = normpath(abspath(root)) == normpath(abspath(RESULT_ROOT))
    anchor_completion_sha256 = ""
    if is_primary_root
        verify_anchor_record()
        anchor_completion_sha256 = sha_file(joinpath(RESULT_ROOT, "anchor", "completion.toml"))
    end
    rows = Dict{String,Any}[]; missing = String[]
    case_completion_sha256 = Dict{String,String}()
    for case in plan.cases
        path = case_completion_path(case; root)
        failure = case_failure_path(case; root)
        reject_terminal_failure(failure, path, "case $(case.case_id)")
        if isfile(path)
            verified = validate_case_completion(case; root, identity)
            push!(rows, verified.row)
            case_completion_sha256[case.case_id] = verified.sha256
        elseif artifact_exists(path)
            throw(IntegrityError("invalid case-completion target: $path"))
        else
            started = case_started_path(case; root)
            artifact_exists(started) && throw(IntegrityError(
                "$(case.case_id) started without completion; aggregate refuses it"))
            push!(missing, case.case_id)
        end
    end
    shard_completion_sha256 = Dict{String,String}()
    missing_shards = String[]
    for shard in plan.shards
        path = shard_completion_path(shard; root)
        failure = shard_stage_failure_path(shard; root)
        reject_terminal_failure(failure, path, "shard $(shard.id)")
        if isfile(path)
            shard_cases = cases_for(shard, plan)
            case_set = case_set_sha256(shard_cases, case_completion_sha256)
            baseline_path = baseline_manifest_path(shard)
            isfile(baseline_path) || throw(IntegrityError(
                "baseline packet manifest is missing: $baseline_path"))
            record = TOML.parsefile(path)
            started = shard_stage_started_path(shard; root)
            isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
                throw(IntegrityError("shard stage-started receipt changed: $(shard.id)"))
            validate_shard_completion_record(record, shard, shard_cases,
                sha_file(baseline_path), case_set; identity)
            shard_completion_sha256[shard.id] = sha_file(path)
        elseif artifact_exists(path)
            throw(IntegrityError("invalid shard-completion target: $path"))
        else
            push!(missing_shards, shard.id)
        end
    end
    shard_completion_set_sha256 = sha_text(join(
        ("$id\t$(shard_completion_sha256[id])" for id in sort!(collect(keys(
            shard_completion_sha256)))), '\n') * "\n")
    histogram = Dict{Tuple{Float64,Float64,Int},Int}()
    for row in rows
        row["scored"] === true || continue
        key = (Float64(row["pilot_percent"]), Float64(row["snr_db"]),
            Int(row["payload_errors"]))
        histogram[key] = get(histogram, key, 0) + 1
    end
    histogram_rows = Dict{String,Any}[]
    for ((pilot, snr, errors), count) in sort!(collect(histogram); by=first)
        payload = only(spec.payload_bits for spec in plan.pilots if spec.label_percent == pilot)
        push!(histogram_rows, Dict("receiver" => "cajode", "fft_length" => 1024,
            "pilot_percent" => pilot, "snr_db" => snr, "payload_bits" => payload,
            "bit_errors" => errors, "frames" => count))
    end
    histogram_columns = ["receiver", "fft_length", "pilot_percent", "snr_db",
        "payload_bits", "bit_errors", "frames"]
    histogram_path = joinpath(root, "receiver_frame_errors.csv")
    coverage_rows = Dict{String,Any}[]; cells = Dict{String,Any}()
    for pilot in plan.pilots
        attempted_map = Dict{String,Any}(); scored_map = Dict{String,Any}()
        unscored_map = Dict{String,Any}()
        for snr in plan.snrs
            selected = [row for row in rows if row["pilot_id"] == pilot.id &&
                row["snr_db"] == snr]
            attempted = length(selected); scored = count(row -> row["scored"] === true, selected)
            unscored = attempted - scored
            successes = count(row -> row["strict_packet_success"] === true, selected)
            snr_key = @sprintf("%g", snr)
            attempted_map[snr_key] = attempted; scored_map[snr_key] = scored
            unscored_map[snr_key] = unscored
            push!(coverage_rows, Dict("pilot_percent" => pilot.label_percent,
                "snr_db" => snr, "attempted" => attempted, "scored" => scored,
                "unscored" => unscored, "strict_packet_successes" => successes,
                "expected" => EXPECTED_ATTEMPTS_PER_CELL,
                "complete_cell" => attempted == EXPECTED_ATTEMPTS_PER_CELL))
        end
        key = "1024/$(@sprintf("%g", pilot.label_percent))/cajode"
        cells[key] = Dict("paths" => 1, "payload_bits" => pilot.payload_bits,
            "attempted_frames_per_snr" => attempted_map,
            "scored_frames_per_snr" => scored_map,
            "unscored_frames_per_snr" => unscored_map)
    end
    coverage_columns = ["pilot_percent", "snr_db", "attempted", "scored",
        "unscored", "strict_packet_successes", "expected", "complete_cell"]
    coverage_path = joinpath(root, "coverage.csv")
    scientific_anchor_case_id = anchor_case(plan).case_id
    scientific_anchor_case_included = count(
        row -> row["case_id"] == scientific_anchor_case_id, rows) == 1
    complete = isempty(missing) && isempty(missing_shards) &&
        length(shard_completion_sha256) == EXPECTED_SHARDS &&
        length(rows) == EXPECTED_CASES &&
        scientific_anchor_case_included &&
        all(row -> row["attempted"] == EXPECTED_ATTEMPTS_PER_CELL, coverage_rows)
    require_complete_production_aggregate(
        is_primary_root, complete, missing, missing_shards)

    # Nothing under the production aggregate namespace is written until the
    # complete case, shard, and per-cell coverage gate above has passed.
    frames_path = joinpath(root, "frames.csv")
    atomic_text(frames_path, csv_text(rows, FRAME_COLUMNS))
    atomic_text(histogram_path, csv_text(histogram_rows, histogram_columns))
    atomic_text(coverage_path, csv_text(coverage_rows, coverage_columns))
    metadata = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "receiver" => "cajode",
        "run_status" => complete ? "complete" : "incomplete",
        "dry_run" => false, "case_identity_verified" => complete,
        "protocol_id" => ATTEMPT_ID, "expected_cases" => EXPECTED_CASES,
        "completed_cases" => length(rows), "missing_cases" => length(missing),
        "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
        "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
        "captures" => [capture.index for capture in plan.captures],
        "hydrophones" => copy(plan.hydrophones),
        "expected_shards" => EXPECTED_SHARDS,
        "completed_shards" => length(shard_completion_sha256),
        "missing_shards" => length(missing_shards),
        "shard_completion_sha256" => shard_completion_sha256,
        "shard_completion_set_sha256" => shard_completion_set_sha256,
        "csv_sha256" => sha_file(histogram_path), "cells" => cells,
        "anchor_completion_sha256" => anchor_completion_sha256,
        "anchor_included_in_aggregate" => false,
        "scientific_anchor_case_id" => scientific_anchor_case_id,
        "scientific_anchor_case_included" => scientific_anchor_case_included,
        "execution_identity_sha256" => identity,
    )
    metadata_path = joinpath(root, "receiver_frame_errors.json")
    atomic_text(metadata_path, json_value(metadata) * "\n")
    completion = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "status" => complete ? "complete" : "incomplete",
        "gate_passed" => complete, "expected_cases" => EXPECTED_CASES,
        "completed_cases" => length(rows), "missing_cases" => length(missing),
        "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
        "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
        "captures" => [capture.index for capture in plan.captures],
        "hydrophones" => copy(plan.hydrophones),
        "missing_case_sample" => first(missing, min(20, length(missing))),
        "expected_shards" => EXPECTED_SHARDS,
        "completed_shards" => length(shard_completion_sha256),
        "missing_shards" => length(missing_shards),
        "missing_shard_ids" => missing_shards,
        "shard_completion_sha256" => shard_completion_sha256,
        "shard_completion_set_sha256" => shard_completion_set_sha256,
        "frames_sha256" => sha_file(frames_path),
        "histogram_sha256" => sha_file(histogram_path),
        "metadata_sha256" => sha_file(metadata_path),
        "coverage_sha256" => sha_file(coverage_path),
        "anchor_completion_sha256" => anchor_completion_sha256,
        "anchor_included_in_aggregate" => false,
        "scientific_anchor_case_id" => scientific_anchor_case_id,
        "scientific_anchor_case_included" => scientific_anchor_case_included,
        "execution_identity_sha256" => identity, "finished_utc" => utc(),
    )
    atomic_toml(joinpath(root, "completion.toml"), completion)
    completion
end

function validate_terminal_aggregate(root::AbstractString, record::AbstractDict)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["status"] == "complete" && record["gate_passed"] === true &&
        record["expected_cases"] == EXPECTED_CASES &&
        record["completed_cases"] == EXPECTED_CASES && record["missing_cases"] == 0 &&
        record["expected_shards"] == EXPECTED_SHARDS &&
        record["completed_shards"] == EXPECTED_SHARDS && record["missing_shards"] == 0 &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        Int.(record["captures"]) == [1] && Int.(record["hydrophones"]) == [1] &&
        record["anchor_included_in_aggregate"] === false &&
        record["scientific_anchor_case_id"] == anchor_case().case_id &&
        record["scientific_anchor_case_included"] === true &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("terminal aggregate record is invalid or stale"))
    expected_anchor = sha_file(joinpath(root, "anchor", "completion.toml"))
    record["anchor_completion_sha256"] == expected_anchor ||
        throw(IntegrityError("terminal aggregate anchor digest changed"))
    for (field, relative) in (
            ("frames_sha256", "frames.csv"),
            ("histogram_sha256", "receiver_frame_errors.csv"),
            ("metadata_sha256", "receiver_frame_errors.json"),
            ("coverage_sha256", "coverage.csv"))
        path = joinpath(root, relative)
        isfile(path) && record[field] == sha_file(path) || throw(IntegrityError(
            "terminal aggregate artifact changed: $relative"))
    end
    record
end

function aggregate(; root=RESULT_ROOT)
    with_named_lock("campaign"; root) do
        target = joinpath(root, "completion.toml")
        if isfile(target)
            previous = TOML.parsefile(target)
            if get(previous, "status", "") == "complete"
                return validate_terminal_aggregate(root, previous)
            end
            previous["attempt_id"] == ATTEMPT_ID &&
                previous["execution_identity_sha256"] == execution_identity() ||
                throw(IntegrityError("incomplete aggregate record is invalid or stale"))
        elseif ispath(target) || islink(target)
            throw(IntegrityError("invalid aggregate completion target: $target"))
        end
        aggregate_unlocked(; root)
    end
end

function usage(io=stdout)
    println(io, """usage:
  julia --startup-file=no --project=. scripts/run_cajode.jl preflight
  julia --startup-file=no --project=. scripts/run_cajode.jl list-shards
  julia --startup-file=no --project=. scripts/run_cajode.jl run-anchor
  julia --startup-file=no --project=. scripts/run_cajode.jl run-shard PILOT RED H
  julia --startup-file=no --project=. scripts/run_cajode.jl run-all
  julia --startup-file=no --project=. scripts/run_cajode.jl aggregate

Examples:
  scripts/run_cajode.jl run-shard p025 red1 h1

Optional external roots:
  CAJODE_SIM_SONIQUE_ROOT   pinned Sonique runtime checkout
  CAJODE_SIM_BASELINE_ROOT  pinned Sonique baseline-result checkout
  CAJODE_SIM_CAPTURE_ROOT   directory containing red_1.mat
  CAJODE_SIM_SOURCE_ROOT    frozen SPEED-S1-002 source archive
  CAJODE_SIM_SPEED_ROOT     frozen SPEED-S1-002 result root
`run-shard` never calls a baseline receiver. It refuses measured work until
the five-layout generated preflight and retained 200-update measured anchor pass.
Scientific shards use at most 50 updates; the excluded anchor uses at most 200.
""")
end

function main(args=ARGS)
    isempty(args) && (usage(stderr); return 2)
    command = first(args)
    if command in ("-h", "--help", "help")
        usage(); return 0
    elseif command == "list-shards"
        length(args) == 1 || error("list-shards takes no arguments")
        for shard in campaign().shards
            println(shard.id)
        end
    elseif command == "preflight"
        length(args) == 1 || error("preflight takes no arguments")
        path = generated_preflight(); println("PREFLIGHT-PASSED $path sha256=$(sha_file(path))")
    elseif command == "run-anchor"
        length(args) == 1 || error("run-anchor takes no arguments")
        record = run_anchor(); println("ANCHOR-PASSED $(record["case_id"])")
    elseif command == "run-shard"
        length(args) == 4 || error("run-shard requires PILOT RED H")
        shard = select_shard(args[2], args[3], args[4])
        record = run_shard(shard); println("SHARD-COMPLETE $(record["shard_id"])")
    elseif command == "run-all"
        length(args) == 1 || error("run-all takes no arguments")
        record = run_all(); println("CAMPAIGN-$(uppercase(record["status"])) " *
            "$(record["completed_cases"])/$(record["expected_cases"])")
    elseif command == "aggregate"
        length(args) == 1 || error("aggregate takes no arguments")
        record = aggregate(); println("AGGREGATE-$(uppercase(record["status"])) " *
            "$(record["completed_cases"])/$(record["expected_cases"])")
    else
        usage(stderr); error("unknown command: $command")
    end
    0
end

export PilotSpec, CaptureSpec, ShardSpec, CaseSpec, IntegrityError,
       manifest, campaign, cases_for, select_shard, parse_csv_line,
       baseline_manifest_path, baseline_references,
       git_untracked_including_ignored, source_archive_record,
       verify_source_archive, execution_identity,
       row_digest, write_case_completion, validate_case_completion,
       case_set_sha256, validate_shard_completion_record, validate_shard_completion,
       acquisition_failure_row, csv_text, json_value, aggregate,
       generated_preflight, verify_generated_preflight, anchor_case,
       verify_anchor_record, load_paper_support_latest, run_all, main, ATTEMPT_ID,
       EXPECTED_CASES, EXPECTED_SHARDS, ATTEMPT_001_COMMIT, attempt_001_blob,
       SCIENTIFIC_MAX_UPDATES, ANCHOR_MAX_UPDATES,
       slide09_attempt_001_root, slide09_attempt_002_root,
       verify_slide09_attempt_001, verify_slide09_attempt_002, sha256sum_tree,
       FRAME_COLUMNS

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(CAJODESlidesRunner.main())
end
