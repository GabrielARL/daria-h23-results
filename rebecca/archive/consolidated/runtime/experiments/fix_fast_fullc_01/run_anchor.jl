#!/usr/bin/env julia

module RunFixFastFullC01Anchor

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML
using JadeJcade

const ATTEMPT_ID = "FIX-FAST-FULLC-01"
const CASE_ID = "p05-snr30-red1-h1-f23"
const CONFIGURATION = "n1024-p05"
const PILOT_ID = "p05"
const CAPTURE = 1
const HYDROPHONE = 1
const SNR_DB = 30.0
const FRAME = 23
const PAYLOAD_BITS = 2_024
const PILOTS_PER_SYMBOL = 51
const FIXED_BITS = 510
const SNAPSHOT = 2_147
const PAYLOAD_SEED = 100_027
const NOISE_SEED = 10_101_027
const TIME_LIMIT_SECONDS = 5.0
const RUNTIME_GATE_SECONDS = 0.3
const CHANNEL_KKT_TOLERANCE = 1e-10

const REBECCA_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const SUITE_ROOT = normpath(joinpath(REBECCA_ROOT, ".."))
const EXPERIMENT_ROOT = @__DIR__
const RECEIVER_SOURCE = joinpath(EXPERIMENT_ROOT, "fullc_nms_2pass.jl")
const EXPERIMENT_CARD = joinpath(EXPERIMENT_ROOT, "EXPERIMENT_CARD.md")
const DARIA_ROOT = joinpath(SUITE_ROOT, "daria")
const DARIA_SOURCE = joinpath(DARIA_ROOT, "runtime", "src", "CAJODE.jl")
const DARIA_ENVIRONMENT = joinpath(DARIA_ROOT, "environment")

const BASELINE_RUN = joinpath(REBECCA_ROOT, "runs",
    "r2-physical-point-nms-2pass-red-curve-001-a1")
const FROZEN_ROOT = joinpath(BASELINE_RUN, "frozen")
const FROZEN_RUNTIME = joinpath(FROZEN_ROOT, "runtime")
const FROZEN_SONIQUE = joinpath(FROZEN_ROOT, "sonique")
const FROZEN_LOCK = joinpath(BASELINE_RUN, "frozen_sha256.csv")
const REFERENCE_INDEX = joinpath(FROZEN_ROOT, "evidence", "reference_index.csv")
const BASELINE_CASE = joinpath(BASELINE_RUN, "cases", "p05", "red1", "h1",
    "s30", "f23")
const BASELINE_INPUT = joinpath(BASELINE_CASE, "input.toml")
const BASELINE_RESULT = joinpath(BASELINE_CASE, "result.toml")
const BASELINE_COMPLETION = joinpath(BASELINE_CASE, "completion.toml")
const DARIA_FRAMES =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/" *
    "r3-cajode-p0-slide-009-003-20261018/results/" *
    "cajode-slide09-003/frames.csv"
const DATA_ROOT =
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/" *
    "2026-08-01-red-lite-search/data"

const FROZEN_LOCK_SHA256 =
    "9cac486b73496d8f34b3360203747bfd66d0084a60c82531a7386fd9cf08a5b2"
const REFERENCE_INDEX_SHA256 =
    "535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19"
const CAPTURE_SHA256 =
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const BASELINE_INPUT_SHA256 =
    "c20119e1ef5079bd60997bb38d5af0d29c194db4e55fc1db787db355e3585139"
const BASELINE_RESULT_SHA256 =
    "c4188c05769f8e75830ef59abea4f6c4314437461916b9c20e07449b4feed619"
const BASELINE_COMPLETION_SHA256 =
    "0071e9f11f99f5fe450cd7aa670b8e25acbc6f29c1338c654154ed0fe8b6047a"
const DARIA_FRAMES_SHA256 =
    "6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850"

const CORAL_ENV = Dict(
    "JCADE_PARITY_SHAPE" => "product",
    "JCADE_ROOT_SMOOTHING" => "1e-6",
    "JCADE_PARITY_PRECONDITIONER" => "degree_bound",
    "JCADE_PARITY_GRADIENT_MODEL" => "regularized_power",
    "JCADE_PARITY_GRADIENT_REGULARIZATION" => "0.001",
    "JCADE_PARITY_GRADIENT_EXPONENT" => "0.0665",
    "JCADE_PARITY_GRADIENT_MIX" => "1.0",
    "JCADE_PARITY_GRADIENT_SCOPE" => "violated_checks",
    "JCADE_PARITY_GRADIENT_WARMUP_EXPONENT" => "1.0",
    "JCADE_PARITY_GRADIENT_WARMUP_STEPS" => "0",
    "JCADE_PARITY_VERTEX_MARGIN_MIX" => "0.0",
    "JCADE_PARITY_WEIGHT" => "8.0",
    "JCADE_PROJECTED_GRADIENT_STEPS" => "170",
    "JCADE_INITIALIZATION_TEMPERATURES" => "4,1",
    "JCADE_CRC_EARLY_EXIT" => "true",
    "EDGE_BELIEF_ENABLED" => "false",
    "EDGE_GRADIENT_ADAPTER" => "none",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))
sha_bits(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))

function sync_io(io)
    flush(io)
    ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error("fsync failed")
end

function save_toml(path, value)
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        sync_io(io)
    end
end

function save_serialized(path, value)
    mkpath(dirname(path))
    open(path, "w") do io
        serialize(io, value)
        sync_io(io)
    end
end

function utc_tag()
    Dates.format(now(UTC), dateformat"yyyymmddTHHMMSSsss") * "Z"
end

function parse_arguments(args)
    if isempty(args)
        return (; out=joinpath(EXPERIMENT_ROOT, "results", "anchor_$(utc_tag())"))
    end
    length(args) == 2 && args[1] == "--out" || error(
        "usage: run_anchor.jl [--out OUTPUT_DIRECTORY]")
    isempty(args[2]) && error("--out must not be empty")
    (; out=abspath(args[2]))
end

function cpu_affinity()
    lines = filter(line -> startswith(line, "Cpus_allowed_list:"),
        readlines("/proc/self/status"))
    isempty(lines) ? "unknown" : strip(split(only(lines), ':'; limit=2)[2])
end

function field_present(value, name::Symbol)
    value isa AbstractDict && return haskey(value, name) || haskey(value, String(name))
    hasproperty(value, name)
end

function field_required(value, name::Symbol)
    if value isa AbstractDict
        haskey(value, name) && return value[name]
        haskey(value, String(name)) && return value[String(name)]
    elseif hasproperty(value, name)
        return getproperty(value, name)
    end
    error("required field `$name` is absent")
end

function numeric_values_finite(value)
    value isa Number && return isfinite(value)
    value isa AbstractArray && return all(numeric_values_finite, value)
    value isa Tuple && return all(numeric_values_finite, value)
    value isa NamedTuple && return all(numeric_values_finite, values(value))
    value isa AbstractDict && return all(numeric_values_finite, values(value))
    true
end

function timing_record(measured)
    record = Dict{String,Any}(
        "end_to_end_seconds" => measured.time,
        "allocated_bytes" => measured.bytes,
        "gc_seconds" => measured.gctime,
    )
    hasproperty(measured, :gcstats) &&
        (record["allocation_count"] = Base.gc_alloc_count(measured.gcstats))
    hasproperty(measured, :compile_time) &&
        (record["compile_seconds"] = measured.compile_time)
    hasproperty(measured, :recompile_time) &&
        (record["recompile_seconds"] = measured.recompile_time)
    record
end

function load_csv_row(path, case_id; expected_rows=nothing)
    lines = readlines(path)
    expected_rows === nothing || length(lines) == expected_rows + 1 || error(
        "$(basename(path)) must contain $expected_rows rows, found $(length(lines)-1)")
    isempty(lines) && error("empty CSV: $path")
    header = String.(split(first(lines), ','; keepempty=true))
    length(unique(header)) == length(header) || error("duplicate CSV columns: $path")
    case_column = findfirst(==("case_id"), header)
    case_column === nothing && error("CSV lacks case_id column: $path")
    matches = Dict{String,String}[]
    for line in lines[2:end]
        fields = String.(split(line, ','; keepempty=true))
        length(fields) == length(header) || error("malformed CSV row in $path")
        fields[case_column] == case_id || continue
        push!(matches, Dict(header[i] => fields[i] for i in eachindex(header)))
    end
    length(matches) == 1 || error(
        "expected one row for $case_id in $path, found $(length(matches))")
    only(matches)
end

function frozen_entries()
    lines = readlines(FROZEN_LOCK)
    !isempty(lines) && first(lines) == "sha256,bytes,relative_path" || error(
        "invalid frozen-lock header")
    [(; sha256=fields[1], bytes=parse(Int, fields[2]), relative_path=fields[3])
     for line in lines[2:end]
     for fields in (split(line, ','; limit=3),)]
end

function verify_frozen(entries)
    for entry in entries
        path = joinpath(FROZEN_ROOT, entry.relative_path)
        isfile(path) && !islink(path) || error("missing frozen file: $(entry.relative_path)")
        filesize(path) == entry.bytes || error("frozen size changed: $(entry.relative_path)")
        sha_file(path) == entry.sha256 || error("frozen hash changed: $(entry.relative_path)")
    end
    true
end

function source_files()
    files = String[@__FILE__, RECEIVER_SOURCE, EXPERIMENT_CARD,
        joinpath(DARIA_ENVIRONMENT, "Project.toml"),
        joinpath(DARIA_ENVIRONMENT, "Manifest.toml")]
    directories = (
        joinpath(DARIA_ROOT, "runtime", "src"),
        joinpath(REBECCA_ROOT, "runtime", "src"),
        joinpath(REBECCA_ROOT, "runtime", "experiments",
            "rebecca_physical_basis_gaussian_sp_001"),
        joinpath(REBECCA_ROOT, "runtime", "experiments",
            "rebecca_physical_basis_gaussian_sp_speed_002"),
        joinpath(REBECCA_ROOT, "runtime", "experiments",
            "rebecca_physical_point_nms_2pass_p15_001"),
        joinpath(REBECCA_ROOT, "runtime", "experiments",
            "rebecca_physical_point_nms_2pass_red_curve_001"),
    )
    for directory in directories
        isdir(directory) || error("missing source directory: $directory")
        for (root, _, names) in walkdir(directory), name in names
            endswith(name, ".jl") && push!(files, joinpath(root, name))
        end
    end
    unique!(sort!(files))
    missing = filter(!isfile, files)
    isempty(missing) || error("source closure is incomplete: " * join(missing, ", "))
    files
end

source_hashes(files) =
    Dict(relpath(path, SUITE_ROOT) => sha_file(path) for path in files)

function load_replay()
    replay = Module(:FixFastFullC01AnchorReplay)
    Core.eval(replay, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    withenv((key => value for (key, value) in CORAL_ENV)...) do
        Base.include(replay, joinpath(FROZEN_RUNTIME, "experiments", "jade_red12",
            "run_paper_graph.jl"))
    end
    replay
end

function load_paper_support()
    container = Module(:FixFastFullC01AnchorSonique)
    Core.eval(container, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    Base.include(container, joinpath(FROZEN_SONIQUE, "research", "jade",
        "experiments", "two_lfm", "run.jl"))
    campaign = Base.invokelatest(getfield, container, :TwoLFMCampaign)
    (; campaign,
       support=Base.invokelatest(getfield, campaign, :R),
       lfm=Base.invokelatest(getfield, campaign, :TwoLFM))
end

function load_receiver()
    isfile(RECEIVER_SOURCE) || error("missing receiver source: $RECEIVER_SOURCE")
    container = Module(:FixFastFullC01AnchorReceiver)
    Base.include(container, RECEIVER_SOURCE)
    receiver = Base.invokelatest(getfield, container, :FixFastFullC01)
    prepare = Base.invokelatest(getfield, receiver, :prepare_registered_plan)
    decode = Base.invokelatest(getfield, receiver, :decode_prepared)
    (; receiver, prepare, decode)
end

function validate_reference_row(row)
    expected = Dict(
        "case_id" => CASE_ID, "configuration" => CONFIGURATION,
        "pilot_id" => PILOT_ID, "capture" => string(CAPTURE),
        "hydrophone" => string(HYDROPHONE), "snr_db" => string(SNR_DB),
        "frame" => string(FRAME), "snapshot" => string(SNAPSHOT),
        "payload_seed" => string(PAYLOAD_SEED), "noise_seed" => string(NOISE_SEED),
        "payload_bits" => string(PAYLOAD_BITS), "capture_sha256" => CAPTURE_SHA256,
        "payload_sha256" => "49067158e98f209b27ff6329bb28d609ccb6e91fd1ad966d95e1ba709c12a4c4",
        "transmitted_sha256" => "452d61d8679810bc7f815554e8fa3f5f821070a493bf24d528b0816f828b6475",
        "replayed_sha256" => "dac11d901cdd1cef65834b2cd94499105bb27c481b8426a7f3272dbf805e346f",
        "noise_sha256" => "f17d78bfd8f5a841116da1b940682621970316ce6ef9185382caf8f5c72d521c",
        "received_sha256" => "6bca189915dcaf477b3bc990205fcc5a1e51d189d2ca444bccb62aeeae803ce7",
        "corrected_sha256" => "867b5bf6630687f701a65272a46c1ea296308d036edbe58bcdd2c2e0afbf2e80",
    )
    for (key, value) in expected
        get(row, key, nothing) == value || error(
            "reference row $key=$(get(row, key, nothing)), expected $value")
    end
    true
end

function validate_imported_controls(reference)
    sha_file(BASELINE_INPUT) == BASELINE_INPUT_SHA256 || error("baseline input changed")
    sha_file(BASELINE_RESULT) == BASELINE_RESULT_SHA256 || error("baseline result changed")
    sha_file(BASELINE_COMPLETION) == BASELINE_COMPLETION_SHA256 || error(
        "baseline completion changed")
    baseline_input = TOML.parsefile(BASELINE_INPUT)
    baseline_result = TOML.parsefile(BASELINE_RESULT)
    baseline_completion = TOML.parsefile(BASELINE_COMPLETION)
    baseline_result["case_id"] == CASE_ID || error("baseline case changed")
    baseline_result["payload_errors"] == 1_081 || error("baseline error count changed")
    baseline_result["syndrome"] == 3_296 || error("baseline syndrome changed")
    baseline_result["decode_seconds"] == 0.056708739 || error("baseline timing changed")
    for key in ("case_id", "configuration", "capture", "hydrophone", "snr_db",
                "frame", "snapshot", "payload_seed", "noise_seed", "payload_bits",
                "capture_sha256", "payload_sha256", "transmitted_sha256",
                "replayed_sha256", "noise_sha256", "received_sha256",
                "corrected_sha256")
        string(baseline_input[key]) == reference[key] || error(
            "baseline input differs from reference at $key")
    end
    artifacts = baseline_completion["artifact_sha256"]
    artifacts["input.toml"] == BASELINE_INPUT_SHA256 || error(
        "baseline completion input receipt changed")
    artifacts["result.toml"] == BASELINE_RESULT_SHA256 || error(
        "baseline completion result receipt changed")

    sha_file(DARIA_FRAMES) == DARIA_FRAMES_SHA256 || error("DARIA frame table changed")
    daria = load_csv_row(DARIA_FRAMES, CASE_ID)
    for key in ("case_id", "pilot_id", "capture", "hydrophone", "snr_db", "frame",
                "snapshot", "payload_seed", "noise_seed", "payload_bits",
                "capture_sha256", "payload_sha256", "transmitted_sha256",
                "replayed_sha256", "noise_sha256", "received_sha256",
                "corrected_sha256")
        daria[key] == reference[key] || error("DARIA row differs at $key")
    end
    parse(Int, daria["payload_errors"]) == 1 || error("DARIA anchor error count changed")
    parse(Int, daria["syndrome"]) == 0 || error("DARIA anchor syndrome changed")
    (; baseline_input, baseline_result, baseline_completion, daria)
end

function compare_reference(actual, expected)
    issues = String[]
    for (name, value) in pairs(actual)
        key = String(name)
        haskey(expected, key) || (push!(issues, "reference lacks $key"); continue)
        string(value) == expected[key] || push!(issues,
            "$key=$(value), expected $(expected[key])")
    end
    isempty(issues) || error("physical identity mismatch: " * join(issues, "; "))
    true
end

function reconstruct_case(reference, replay, paper, capture_entry, capture)
    support, lfm = paper.support, paper.lfm
    config_path = joinpath(FROZEN_SONIQUE, "research", "jade", "experiments",
        "two_lfm", "configs", "$CONFIGURATION.toml")
    isfile(config_path) || error("missing frozen configuration")
    config_hash = support.sha_file(config_path)
    config_hash == replay.FOUR_CONFIG_SHA256[basename(config_path)] || error(
        "frozen p05 configuration hash changed")
    settings = support.read_configuration(config_path)
    replay.check_geometry(settings)
    settings.nbits == PAYLOAD_BITS || error("payload geometry changed")
    settings.seed == 4 && settings.fc == 25_000.0 && settings.fs == 9_600.0 ||
        error("modem settings changed")

    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    graph = replay.paper_graph_evidence(code)
    base_modem = receivers.jade
    receiver = replay.JadeJcade.Jade.Modulation(; replay.receiver_options(settings.modem)...)
    receiver.code = code
    receiver.receiver_trace = nothing
    layouts = replay.JadeJcade.ReceiverCore._frame_layouts(receiver, settings.fs)
    length(layouts) == 5 || error("OFDM-symbol count changed")
    all(length(layout.pilot_idx) == PILOTS_PER_SYMBOL for layout in layouts) ||
        error("p05 pilot layout changed")
    code.n == 10_200 && length(code.check_vars) == 7_650 &&
        sum(length, code.check_vars; init=0) == 43_350 || error(
        "paper graph dimensions changed")

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = replay.acquisition_guard(base_modem, settings, lfm)
    warm_payload = replay.JadeJcade.modulate(
        base_modem, falses(settings.nbits), settings.fc, settings.fs)
    warm_tx = lfm.wrap(warm_payload, geometry)
    channel_samples = length(support.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    snapshot = schedule.starts[FRAME]
    snapshot == SNAPSHOT || error("anchor snapshot changed")

    payload_seed = replay.gate_payload_seed(settings.seed, 1, FRAME)
    noise_seed = replay.gate_noise_seed(settings.seed, 1, 1, FRAME)
    payload_seed == PAYLOAD_SEED && noise_seed == NOISE_SEED || error(
        "anchor seeds changed")
    bits = BitVector(rand(MersenneTwister(payload_seed), Bool, settings.nbits))
    payload = replay.JadeJcade.modulate(base_modem, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, geometry)
    channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
    guarded = support.apply_capture(capture, channel_input; snapshot)
    replayed = support.modem_output(guarded, capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 || error("invalid replay power")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise_power = reference_power / 10.0^(SNR_DB / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("two-arrival acquisition failed")

    actual = (;
        snapshot, payload_seed, noise_seed, payload_bits=settings.nbits,
        capture_sha256=capture_entry.sha256,
        payload_sha256=support.sha_payload(bits),
        transmitted_sha256=support.sha_signal(transmitted),
        replayed_sha256=support.sha_signal(replayed),
        noise_sha256=support.sha_signal(noise),
        received_sha256=support.sha_signal(received),
        corrected_sha256=support.sha_signal(acquired.waveform),
    )
    compare_reference(actual, reference)
    capture_entry.sha256 == CAPTURE_SHA256 || error("Red-1 capture hash changed")
    (; settings, receiver, bits, waveform=ComplexF64.(acquired.waveform),
       diagnostics=acquired.diagnostics, graph, actual, reference_power,
       noise_power, config_sha256=config_hash)
end

function input_record(case)
    Dict{String,Any}(
        "case_id" => CASE_ID, "configuration" => CONFIGURATION,
        "pilot_id" => PILOT_ID, "capture" => CAPTURE,
        "hydrophone" => HYDROPHONE, "snr_db" => SNR_DB, "frame" => FRAME,
        "snapshot" => case.actual.snapshot, "payload_seed" => case.actual.payload_seed,
        "noise_seed" => case.actual.noise_seed, "payload_bits" => PAYLOAD_BITS,
        "capture_sha256" => case.actual.capture_sha256,
        "payload_sha256" => case.actual.payload_sha256,
        "transmitted_sha256" => case.actual.transmitted_sha256,
        "replayed_sha256" => case.actual.replayed_sha256,
        "noise_sha256" => case.actual.noise_sha256,
        "received_sha256" => case.actual.received_sha256,
        "corrected_sha256" => case.actual.corrected_sha256,
        "config_sha256" => case.config_sha256,
        "graph_sha256" => case.graph.parity_sha256,
        "reference_power" => case.reference_power,
        "noise_power" => case.noise_power,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "all_hashes_checked_before_decode" => true,
    )
end

function source_module_gate(api)
    issues = String[]
    nameof(api.receiver) == :FixFastFullC01 || push!(issues, "module name changed")
    checks = (
        (:ATTEMPT_ID, ATTEMPT_ID),
        (:FIRST_SWEEPS, 3),
        (:SECOND_SWEEPS, 3),
        (:TOTAL_SWEEPS, 6),
        (:NMS_ALPHA, 0.8),
        (:KERNEL_HALF_WIDTH, 1),
    )
    observed = Dict{String,Any}()
    for (name, expected) in checks
        if !isdefined(api.receiver, name)
            push!(issues, "module constant $name is absent")
            continue
        end
        actual = getfield(api.receiver, name)
        observed[String(name)] = actual
        actual == expected || push!(issues, "$name=$actual, expected $expected")
    end
    source_text = read(RECEIVER_SOURCE, String)
    for forbidden in ("S2.solve(", "S2.step!(", "CAJODE.solve(", "CAJODE.step!(")
        occursin(forbidden, source_text) && push!(issues,
            "receiver source contains forbidden full-solver call `$forbidden`")
    end
    Dict{String,Any}("passed" => isempty(issues), "issues" => issues,
        "module" => string(nameof(api.receiver)), "observed_constants" => observed)
end

function kkt_gate!(issues, update, label)
    Bool(field_required(update, :stationarity_passed)) || push!(issues,
        "$label stationarity failed")
    relative = Float64(field_required(update, :maximum_relative_kkt))
    isfinite(relative) && relative <= CHANNEL_KKT_TOLERANCE || push!(issues,
        "$label relative KKT $relative exceeds $CHANNEL_KKT_TOLERANCE")
    Bool(field_required(update, :conditional_exact)) || push!(issues,
        "$label is not conditionally exact")
    Bool(field_required(update, :coupled)) || push!(issues, "$label is not coupled")
end

function mechanism_gate(trace)
    issues = String[]
    field_required(trace, :attempt_id) == ATTEMPT_ID || push!(issues,
        "trace attempt ID changed")
    shape = Tuple(Int.(collect(field_required(trace, :channel_shape))))
    shape == (3, 1_024, 5) || push!(issues, "channel shape is $shape")
    Int(field_required(trace, :channel_parameter_count)) == prod(shape) || push!(issues,
        "channel parameter count changed")
    Int(field_required(trace, :ici_half_width)) == 1 || push!(issues,
        "ICI half-width is not K=1")
    Int(field_required(trace, :fixed_coordinate_count)) == FIXED_BITS || push!(issues,
        "fixed-coordinate count changed")
    Int(field_required(trace, :active_observation_count)) == 5_100 || push!(issues,
        "active-observation count changed")
    Int(field_required(trace, :parity_check_count)) == 7_650 || push!(issues,
        "parity-check count changed")
    Int(field_required(trace, :tanner_edge_count)) == 43_350 || push!(issues,
        "Tanner-edge count changed")
    for (name, expected) in ((:normalized_minsum_alpha, 0.8),
                             (:expected_variance_weight, 1.0),
                             (:channel_anchor_weight, 4.0),
                             (:channel_smoothness_weight, 0.2),
                             (:robust_delta, 0.926),
                             (:kkt_tolerance, CHANNEL_KKT_TOLERANCE))
        Float64(field_required(trace, name)) == expected || push!(issues,
            "$name=$(field_required(trace, name)), expected $expected")
    end
    updates = Int(field_required(trace, :channel_updates))
    sweeps = Int(field_required(trace, :normalized_minsum_sweeps))
    initializations = Int(field_required(trace, :message_state_initializations))
    rebases = Int(field_required(trace, :message_rebases))
    updates == 2 || push!(issues, "channel updates=$updates, expected 2")
    1 <= sweeps <= 6 || push!(issues, "normalized-min-sum sweeps=$sweeps")
    initializations == 1 || push!(issues, "message initializations=$initializations")
    rebases == 1 || push!(issues, "message rebases=$rebases, expected 1")

    cache = field_required(trace, :cache_record)
    cache_checks = (
        (:pattern_builds, 1), (:symbolic_analyses, 1),
        (:numeric_factorizations, updates), (:linear_solves, updates),
        (:numeric_refills, updates - 1), (:pattern_mismatches, 0),
        (:pattern_fallbacks, 0),
    )
    for (name, expected) in cache_checks
        Int(field_required(cache, name)) == expected || push!(issues,
            "cache $name=$(field_required(cache, name)), expected $expected")
    end
    Bool(field_required(cache, :poisoned)) && push!(issues, "channel cache is poisoned")
    Bool(field_required(cache, :pattern_intact)) || push!(issues,
        "channel cache pattern is not intact")
    workspace = field_required(trace, :workspace_record)
    Int(field_required(workspace, :bit_workspace_builds)) == 0 || push!(issues,
        "DARIA bit workspace was built")
    Int(field_required(workspace, :bit_workspace_refills)) == 0 || push!(issues,
        "DARIA bit workspace was refilled")

    kkt_gate!(issues, field_required(trace, :first_channel_update), "first channel update")
    kkt_gate!(issues, field_required(trace, :second_channel_update),
        "second channel update")
    priors = field_required(trace, :prior_records)
    numeric_values_finite(priors) || push!(issues, "nonfinite temporal-prior record")
    noises = Float64.(collect(field_required(trace, :pilot_noise_variances)))
    !isempty(noises) && all(value -> isfinite(value) && value > 0, noises) || push!(issues,
        "pilot-derived noise variances are not finite and positive")
    gains = collect(field_required(trace, :prior_gain))
    precisions = Float64.(collect(field_required(trace, :prior_precision)))
    numeric_values_finite(gains) || push!(issues, "nonfinite temporal gains")
    !isempty(precisions) && all(value -> isfinite(value) && value > 0, precisions) ||
        push!(issues, "temporal precisions are not finite and positive")
    for name in (:first_weight_min, :first_weight_mean,
                 :second_weight_min, :second_weight_mean)
        value = Float64(field_required(trace, name))
        isfinite(value) && 0 < value <= 1 || push!(issues,
            "$name=$value is outside (0,1]")
    end

    for name in (:syndrome_history, :known_bits_history, :crc_history,
                 :certificate_history, :posterior_rms_history,
                 :message_change_history)
        length(field_required(trace, name)) == sweeps || push!(issues,
            "$name length differs from sweep count")
    end
    decoder = field_required(trace, :decoder_audit)
    Int(field_required(decoder, :bp_calls)) == 0 || push!(issues,
        "external BP entry point was called")
    if field_present(decoder, :decoder_derivative_calls)
        Int(field_required(decoder, :decoder_derivative_calls)) == 0 || push!(issues,
            "decoder derivative was called")
    end
    work = field_required(decoder, :work)
    all(iszero, values(work)) || push!(issues, "external decoder work is nonzero")
    audit = field_required(trace, :audit)
    numeric_values_finite(audit) || push!(issues, "nonfinite mechanism audit")
    for name in (:fallback_calls, :daria_joint_steps, :daria_bit_workspace_builds,
                 :daria_parity_updates,
                 :daria_parity_projections_after_initialization,
                 :daria_initialization_projection_calls,
                 :decoder_entrypoint_calls, :point_channel_updates,
                 :gaussian_channel_updates, :sum_product_sweeps,
                 :channel_gradient_steps, :cccp_updates, :droot_updates)
        field_present(audit, name) || (push!(issues, "audit field $name is absent"); continue)
        Int(field_required(audit, name)) == 0 || push!(issues, "$name is nonzero")
    end
    Int(field_required(audit, :full_channel_updates)) == 2 || push!(issues,
        "audit full-channel update count changed")
    Int(field_required(audit, :full_channel_likelihood_passes)) == 2 || push!(issues,
        "audit full-channel likelihood count changed")
    Int(field_required(audit, :message_state_initializations)) == 1 || push!(issues,
        "audit message-state initialization count changed")
    Int(field_required(audit, :message_rebases)) == 1 || push!(issues,
        "audit message rebase count changed")
    Int(field_required(audit, :normalized_minsum_sweeps)) == sweeps || push!(issues,
        "audit normalized-min-sum sweep count changed")
    Bool(field_required(trace, :truth_dependent_selection)) && push!(issues,
        "truth-dependent selection was enabled")
    Bool(field_required(trace, :campaign_launch_authorized)) && push!(issues,
        "campaign launch was authorized inside the anchor receiver")
    Dict{String,Any}(
        "passed" => isempty(issues), "issues" => issues,
        "channel_shape" => collect(shape), "channel_parameter_count" => prod(shape),
        "channel_updates" => updates, "normalized_minsum_sweeps" => sweeps,
        "message_state_initializations" => initializations,
        "message_rebases" => rebases,
        "cache_pattern_builds" => Int(field_required(cache, :pattern_builds)),
        "cache_symbolic_analyses" => Int(field_required(cache, :symbolic_analyses)),
        "cache_numeric_factorizations" =>
            Int(field_required(cache, :numeric_factorizations)),
        "cache_linear_solves" => Int(field_required(cache, :linear_solves)),
        "cache_numeric_refills" => Int(field_required(cache, :numeric_refills)),
        "daria_bit_workspace_builds" =>
            Int(field_required(workspace, :bit_workspace_builds)),
    )
end

function numerical_gate(outcome)
    issues = String[]
    Bool(field_required(outcome, :usable_output)) || push!(issues, "usable_output=false")
    Bool(field_required(outcome, :numerical_valid)) || push!(issues, "numerical_valid=false")
    payload = BitVector(field_required(outcome, :payload))
    length(payload) == PAYLOAD_BITS || push!(issues,
        "payload length=$(length(payload)), expected $PAYLOAD_BITS")
    for name in (:posterior, :terminal_channel, :terminal_channel_llr)
        numeric_values_finite(field_required(outcome, name)) || push!(issues,
            "nonfinite $name")
    end
    terminal_shape = size(field_required(outcome, :terminal_channel))
    terminal_shape == (3, 1_024, 5) || push!(issues,
        "terminal channel shape is $terminal_shape")
    Dict{String,Any}("passed" => isempty(issues), "issues" => issues,
        "usable_output" => Bool(field_required(outcome, :usable_output)),
        "numerical_valid" => Bool(field_required(outcome, :numerical_valid)),
        "payload_returned" => length(payload) == PAYLOAD_BITS)
end

function certificate_gate(outcome)
    syndrome = Int(field_required(outcome, :syndrome))
    known = Bool(field_required(outcome, :known_bits_valid))
    crc = field_required(outcome, :crc_valid) === true
    reported = Bool(field_required(outcome, :certificate_valid))
    recomputed = syndrome == 0 && known && crc
    Dict{String,Any}(
        "passed" => reported && recomputed,
        "internally_consistent" => reported == recomputed,
        "syndrome" => syndrome, "syndrome_valid" => syndrome == 0,
        "known_bits_valid" => known, "crc_valid" => crc,
        "reported_certificate_valid" => reported,
        "recomputed_certificate_valid" => recomputed,
    )
end

function raw_receipt(directory, outcome, measured, waveform_unchanged)
    raw = joinpath(directory, "raw")
    outcome_path = joinpath(raw, "outcome.bin")
    trace_path = joinpath(raw, "trace.bin")
    payload_path = joinpath(raw, "payload.bin")
    timing_path = joinpath(raw, "timing.toml")
    save_serialized(outcome_path, outcome)
    save_serialized(trace_path, field_required(outcome, :trace))
    save_serialized(payload_path, field_required(outcome, :payload))
    timing = timing_record(measured)
    timing["waveform_unchanged"] = waveform_unchanged
    timing["seconds_per_1000_payload_bits"] = measured.time * 1_000 / PAYLOAD_BITS
    save_toml(timing_path, timing)
    receipt = Dict{String,Any}(
        "raw_output_durable_before_truth_scoring" => true,
        "waveform_unchanged" => waveform_unchanged,
        "outcome_sha256" => sha_file(outcome_path),
        "trace_sha256" => sha_file(trace_path),
        "payload_sha256" => sha_file(payload_path),
        "timing_sha256" => sha_file(timing_path),
        "completed_utc" => string(now(UTC)),
    )
    save_toml(joinpath(raw, "completion.toml"), receipt)
    receipt
end

function artifact_hashes(directory)
    result = Dict{String,String}()
    for (root, _, names) in walkdir(directory), name in names
        path = joinpath(root, name)
        relative = relpath(path, directory)
        relative == "summary.toml" && continue
        result[relative] = sha_file(path)
    end
    result
end

function main(args=ARGS)
    options = parse_arguments(args)
    ispath(options.out) && error("refusing to replace existing output: $(options.out)")
    VERSION == v"1.12.6" || error("anchor runner requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("anchor runner requires one Julia thread")
    ENV["OMP_NUM_THREADS"] = "1"
    ENV["OPENBLAS_NUM_THREADS"] = "1"
    ENV["MKL_NUM_THREADS"] = "1"
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("BLAS did not accept one-thread mode")
    sha_file(FROZEN_LOCK) == FROZEN_LOCK_SHA256 || error("frozen lock changed")
    sha_file(REFERENCE_INDEX) == REFERENCE_INDEX_SHA256 || error(
        "reference index changed")
    entries = frozen_entries()
    verify_frozen(entries)
    reference = load_csv_row(REFERENCE_INDEX, CASE_ID; expected_rows=9_024)
    validate_reference_row(reference)
    controls = validate_imported_controls(reference)
    files = source_files()
    before_hashes = source_hashes(files)

    mkpath(options.out)
    save_toml(joinpath(options.out, "prelaunch_manifest.toml"), Dict(
        "attempt_id" => ATTEMPT_ID,
        "kind" => "one authenticated frozen-anchor gate; not a campaign",
        "case_id" => CASE_ID, "scientific_cases" => 1,
        "capture" => CAPTURE, "hydrophone" => HYDROPHONE,
        "snr_db" => SNR_DB, "frame" => FRAME,
        "runtime_gate_seconds" => RUNTIME_GATE_SECONDS,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "frozen_lock_sha256" => FROZEN_LOCK_SHA256,
        "daria_frames_sha256" => DARIA_FRAMES_SHA256,
        "baseline_result_sha256" => BASELINE_RESULT_SHA256,
        "cpu_affinity" => cpu_affinity(), "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(), "fftw_threads" => 1,
        "source_hashes_before" => before_hashes,
        "full_campaign_authorized" => false,
        "started_utc" => string(now(UTC)),
    ))
    save_toml(joinpath(options.out, "controls", "point_baseline.toml"),
        controls.baseline_result)
    save_toml(joinpath(options.out, "controls", "daria.toml"), controls.daria)
    save_toml(joinpath(options.out, "input", "reference_row.toml"), reference)

    failure = ""
    gate_summary = Dict{String,Any}()
    try
        replay = load_replay()
        paper = load_paper_support()
        selected_capture = Base.invokelatest(getfield, replay, :selected_capture)
        capture_entry = Base.invokelatest(selected_capture, DATA_ROOT, CAPTURE,
            paper.support)
        capture_entry.sha256 == CAPTURE_SHA256 || error("Red-1 capture changed")
        capture_data = Base.invokelatest(
            Base.invokelatest(getfield, paper.support, :capture_data),
            capture_entry.path)
        capture = Base.invokelatest(
            Base.invokelatest(getfield, paper.support, :capture_from_dict),
            capture_data; receiver=HYDROPHONE, name="red_1")
        # `replay` and `paper` are loaded into fresh modules above.  Enter the
        # latest world before calling their methods (Julia 1.12 enforces this
        # boundary for dynamically defined global bindings).
        case = Base.invokelatest(
            reconstruct_case, reference, replay, paper, capture_entry, capture)
        case.graph.parity_sha256 == controls.baseline_input["graph_sha256"] || error(
            "graph hash differs from matched point baseline")
        save_toml(joinpath(options.out, "input", "identity.toml"), input_record(case))
        save_serialized(joinpath(options.out, "input", "corrected_samples.bin"),
            case.waveform)
        save_serialized(joinpath(options.out, "input", "lfm_trace.bin"),
            case.diagnostics)

        api = load_receiver()
        module_gate = source_module_gate(api)
        save_toml(joinpath(options.out, "gates", "source_module.toml"), module_gate)
        module_gate["passed"] || error("source/module gate failed")

        GC.gc(true)
        plan_measured = @timed Base.invokelatest(api.prepare,
            deepcopy(case.receiver), PAYLOAD_BITS, case.settings.fc, case.settings.fs)
        plan = plan_measured.value
        plan === nothing && error("registered plan preparation returned nothing")
        plan_record = timing_record(plan_measured)
        plan_record["plan_type"] = string(typeof(plan))
        plan_record["payload_bits"] = PAYLOAD_BITS
        save_toml(joinpath(options.out, "plan.toml"), plan_record)

        warm_waveform = copy(case.waveform)
        warm_before = copy(warm_waveform)
        warm = Base.invokelatest(api.decode, plan, warm_waveform;
            noise_power=case.noise_power, time_limit=120.0,
            observer=nothing)
        warm_unchanged = warm_waveform == warm_before
        warm_unchanged || error("warm-up decode changed authenticated samples")
        save_serialized(joinpath(options.out, "warmup", "outcome.bin"), warm)
        save_toml(joinpath(options.out, "warmup", "receipt.toml"), Dict(
            "completed" => true, "waveform_unchanged" => true,
            "outcome_sha256" => sha_file(joinpath(options.out, "warmup", "outcome.bin")),
            "truth_scored" => false, "completed_utc" => string(now(UTC))))

        measured_waveform = copy(case.waveform)
        measured_before = copy(measured_waveform)
        GC.gc(true)
        measured = @timed Base.invokelatest(api.decode, plan, measured_waveform;
            noise_power=case.noise_power, time_limit=TIME_LIMIT_SECONDS,
            observer=nothing)
        outcome = measured.value
        waveform_unchanged = measured_waveform == measured_before

        # This fsync-completed receipt is written before the first comparison
        # between a returned payload and the transmitted payload.
        receipt = raw_receipt(options.out, outcome, measured, waveform_unchanged)
        save_serialized(joinpath(options.out, "scoring", "transmitted_bits.bin"),
            case.bits)

        numerical = numerical_gate(outcome)
        mechanism = mechanism_gate(field_required(outcome, :trace))
        certificate = certificate_gate(outcome)
        waveform_unchanged || push!(mechanism["issues"],
            "receiver changed authenticated corrected samples")
        mechanism["passed"] = isempty(mechanism["issues"])
        payload = BitVector(field_required(outcome, :payload))
        warm_payload = BitVector(field_required(warm, :payload))
        repeat_deterministic = payload == warm_payload
        length(payload) == PAYLOAD_BITS || error("cannot truth-score malformed payload")
        payload_errors = count(payload .!= case.bits)
        daria_errors = parse(Int, controls.daria["payload_errors"])
        accuracy_passed = payload_errors <= daria_errors && certificate["passed"]
        performance_passed = isfinite(measured.time) && measured.time <= RUNTIME_GATE_SECONDS
        ber = Dict{String,Any}(
            "passed" => numerical["passed"] && mechanism["passed"],
            "payload_errors" => payload_errors,
            "payload_bits" => PAYLOAD_BITS,
            "payload_ber" => payload_errors / PAYLOAD_BITS,
            "payload_exact" => payload_errors == 0,
            "truth_sha256" => sha_bits(case.bits),
            "raw_output_was_durable_before_truth_scoring" =>
                receipt["raw_output_durable_before_truth_scoring"],
            "certificate_used_as_ber_filter" => false,
        )
        accuracy = Dict{String,Any}(
            "passed" => accuracy_passed,
            "candidate_payload_errors" => payload_errors,
            "matched_daria_payload_errors" => daria_errors,
            "candidate_no_worse_than_daria" => payload_errors <= daria_errors,
            "point_baseline_payload_errors" => controls.baseline_result["payload_errors"],
            "syndrome_zero" => certificate["syndrome_valid"],
            "fixed_coordinates_valid" => certificate["known_bits_valid"],
            "crc_valid" => certificate["crc_valid"],
            "certificate_valid" => certificate["passed"],
        )
        performance = Dict{String,Any}(
            "passed" => performance_passed,
            "warmed_end_to_end_seconds" => measured.time,
            "runtime_gate_seconds" => RUNTIME_GATE_SECONDS,
            "seconds_per_1000_payload_bits" => measured.time * 1_000 / PAYLOAD_BITS,
            "allocated_bytes" => measured.bytes,
        )
        repeat_gate = Dict{String,Any}(
            "passed" => repeat_deterministic,
            "warm_and_measured_payload_equal" => repeat_deterministic,
            "warm_waveform_unchanged" => warm_unchanged,
            "measured_waveform_unchanged" => waveform_unchanged,
        )
        save_toml(joinpath(options.out, "gates", "numerical.toml"), numerical)
        save_toml(joinpath(options.out, "gates", "mechanism.toml"), mechanism)
        save_toml(joinpath(options.out, "gates", "certificate.toml"), certificate)
        save_toml(joinpath(options.out, "gates", "ber.toml"), ber)
        save_toml(joinpath(options.out, "gates", "accuracy.toml"), accuracy)
        save_toml(joinpath(options.out, "gates", "performance.toml"), performance)
        save_toml(joinpath(options.out, "gates", "repeatability.toml"), repeat_gate)
        gate_summary = Dict{String,Any}(
            "identity_passed" => true,
            "source_module_passed" => module_gate["passed"],
            "numerical_passed" => numerical["passed"],
            "mechanism_passed" => mechanism["passed"],
            "certificate_passed" => certificate["passed"],
            "ber_eligible" => ber["passed"],
            "accuracy_passed" => accuracy_passed,
            "performance_passed" => performance_passed,
            "repeatability_passed" => repeat_deterministic,
            "payload_errors" => payload_errors,
            "decode_seconds" => measured.time,
        )
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    after_hashes = source_hashes(files)
    source_unchanged = before_hashes == after_hashes
    frozen_unchanged = try
        verify_frozen(entries)
    catch
        false
    end
    all_gates_passed = isempty(failure) && source_unchanged && frozen_unchanged &&
        !isempty(gate_summary) && all(Bool(gate_summary[key]) for key in (
            "identity_passed", "source_module_passed", "numerical_passed",
            "mechanism_passed", "certificate_passed", "ber_eligible",
            "accuracy_passed", "performance_passed", "repeatability_passed"))
    summary = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "case_id" => CASE_ID,
        "status" => all_gates_passed ? "passed" : "failed",
        "failure" => failure, "source_unchanged" => source_unchanged,
        "frozen_source_unchanged" => frozen_unchanged,
        "source_hashes_after" => after_hashes,
        "full_campaign_launched" => false,
        "gate_summary" => gate_summary,
        "artifact_sha256" => artifact_hashes(options.out),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(options.out, "summary.toml"), summary)
    isempty(failure) || error(failure)
    all_gates_passed || error("frozen anchor gate failed; see $(options.out)")
    println("frozen anchor gate passed: $(options.out)")
    0
end

end # module RunFixFastFullC01Anchor

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunFixFastFullC01Anchor.main())
end
