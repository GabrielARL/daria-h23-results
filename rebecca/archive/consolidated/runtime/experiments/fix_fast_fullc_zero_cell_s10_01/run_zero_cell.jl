#!/usr/bin/env julia

module RunFixFastFullCZeroCellS1001

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML
using JadeJcade

# Reuse the authenticated anchor's I/O, frozen-replay loaders, and broad source
# closure. Its main guard does not fire when included here. The receiver itself
# remains the unchanged FIX-FAST-FULLC-01 source named below.
include(joinpath(@__DIR__, "..", "fix_fast_fullc_01", "run_anchor.jl"))
const Anchor = RunFixFastFullC01Anchor

const ATTEMPT_ID = "FIX-FAST-FULLC-ZERO-CELL-S10-01"
const RECEIVER_ATTEMPT_ID = "FIX-FAST-FULLC-01"
const CLOSEST_RETAINED_ATTEMPT_ID = "FIX-FAST-FULLC-ZERO-CELL-01"
const CONFIGURATION = "n1024-p15"
const PILOT_ID = "p15"
const PILOT_PERCENT = 15.0
const CAPTURE = 4
const HYDROPHONE = 1
const SNR_DB = 10.0
const FRAMES = collect(1:47)
const PAYLOAD_BITS = 1_004
const CODED_BITS = 10_200
const PILOTS_PER_SYMBOL = 153
const FIXED_BITS = 1_530
const OFDM_SYMBOLS = 5
const ACTIVE_OBSERVATIONS = 5_100
const PARITY_CHECKS = 7_650
const TANNER_EDGES = 43_350
const CHANNEL_SHAPE = (3, 1_024, 5)
const TIME_LIMIT_SECONDS = 5.0
const CHANNEL_KKT_TOLERANCE = 1e-10

const REBECCA_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const SUITE_ROOT = normpath(joinpath(REBECCA_ROOT, ".."))
const EXPERIMENT_ROOT = @__DIR__
const EXPERIMENT_CARD = joinpath(EXPERIMENT_ROOT, "EXPERIMENT_CARD.md")
const RECEIVER_SOURCE = joinpath(REBECCA_ROOT, "runtime", "experiments",
    "fix_fast_fullc_01", "fullc_nms_2pass.jl")
const REBECCA_ENVIRONMENT = joinpath(REBECCA_ROOT, "environment")
const FROZEN_LOCK = Anchor.FROZEN_LOCK
const FROZEN_ROOT = Anchor.FROZEN_ROOT
const FROZEN_SONIQUE = Anchor.FROZEN_SONIQUE
const REFERENCE_INDEX = Anchor.REFERENCE_INDEX
const DATA_ROOT = Anchor.DATA_ROOT
const DARIA_FRAMES =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/" *
    "r3-cajode-red4h1-ber-002-20261024/results/" *
    "cajode-red4-h1-ber-002/frames.csv"

const FROZEN_LOCK_SHA256 =
    "9cac486b73496d8f34b3360203747bfd66d0084a60c82531a7386fd9cf08a5b2"
const REFERENCE_INDEX_SHA256 =
    "535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19"
const DARIA_FRAMES_SHA256 =
    "03da6aae54b43dd4ae3ea47996215f1681c11ec395dc6f9a0682727f7d737eaf"
const CAPTURE_SHA256 =
    "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa"
const RECEIVER_SOURCE_SHA256 =
    "037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990"
const WARMED_RUNTIME_BUDGET_SECONDS = 0.3

const IDENTITY_FIELDS = (
    "case_id", "pilot_id", "capture", "hydrophone", "snr_db", "frame",
    "snapshot", "payload_seed", "noise_seed", "payload_bits",
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256",
)

sha_file(path) = Anchor.sha_file(path)
sha_bits(bits) = Anchor.sha_bits(bits)
save_toml(path, value) = Anchor.save_toml(path, value)
save_serialized(path, value) = Anchor.save_serialized(path, value)
field_present(value, name::Symbol) = Anchor.field_present(value, name)
field_required(value, name::Symbol) = Anchor.field_required(value, name)
numeric_values_finite(value) = Anchor.numeric_values_finite(value)
timing_record(measured) = Anchor.timing_record(measured)

function save_text(path, value::AbstractString)
    mkpath(dirname(path))
    open(path, "w") do io
        write(io, value)
        Anchor.sync_io(io)
    end
end

function utc_tag()
    Dates.format(now(UTC), dateformat"yyyymmddTHHMMSSsss") * "Z"
end

function case_identifier(frame::Integer)
    "p15-snr10-red4-h1-f$(lpad(Int(frame), 2, '0'))"
end

function parse_arguments(args)
    isempty(args) && return (;
        mode=:run,
        out=joinpath(EXPERIMENT_ROOT, "results", "cell_$(utc_tag())"),
    )
    length(args) == 1 && args[1] == "--self-check" && return (;
        mode=:self_check, out="")
    length(args) == 2 && args[1] == "--out" || error(
        "usage: run_zero_cell.jl [--self-check | --out OUTPUT_DIRECTORY]")
    isempty(args[2]) && error("--out must not be empty")
    (; mode=:run, out=abspath(args[2]))
end

function cpu_affinity()
    lines = filter(line -> startswith(line, "Cpus_allowed_list:"),
        readlines("/proc/self/status"))
    isempty(lines) ? "unknown" : strip(split(only(lines), ':'; limit=2)[2])
end

function require_execution_environment()
    VERSION == v"1.12.6" || error("transfer requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("transfer requires one Julia thread")
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    )
        get(ENV, name, "") == "1" || error("$name must be 1")
    end
    get(ENV, "OMP_DYNAMIC", "") == "FALSE" || error("OMP_DYNAMIC must be FALSE")
    get(ENV, "MKL_DYNAMIC", "") == "FALSE" || error("MKL_DYNAMIC must be FALSE")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("BLAS did not accept one-thread mode")
    FFTW.get_num_threads() == 1 || error("FFTW did not accept one-thread mode")
    active = dirname(Base.active_project())
    realpath(active) == realpath(REBECCA_ENVIRONMENT) || error(
        "transfer must use the Rebecca environment: $REBECCA_ENVIRONMENT")
    true
end

function read_csv(path; expected_rows=nothing)
    lines = readlines(path)
    isempty(lines) && error("empty CSV: $path")
    expected_rows === nothing || length(lines) == expected_rows + 1 || error(
        "$(basename(path)) must contain $expected_rows rows, found $(length(lines)-1)")
    header = String.(split(first(lines), ','; keepempty=true))
    length(unique(header)) == length(header) || error("duplicate CSV columns: $path")
    rows = Dict{String,String}[]
    sizehint!(rows, length(lines) - 1)
    for line in lines[2:end]
        fields = String.(split(line, ','; keepempty=true))
        length(fields) == length(header) || error("malformed CSV row in $path")
        push!(rows, Dict(header[index] => fields[index] for index in eachindex(header)))
    end
    (; header, rows)
end

function selected_cell_rows(table)
    filter(table.rows) do row
        get(row, "pilot_id", "") == PILOT_ID &&
        get(row, "capture", "") == string(CAPTURE) &&
        get(row, "hydrophone", "") == string(HYDROPHONE) &&
        get(row, "snr_db", "") == string(SNR_DB)
    end
end

function sorted_cell_rows(rows, label)
    length(rows) == length(FRAMES) || error(
        "$label must contain 47 selected rows, found $(length(rows))")
    frames = Int[]
    case_ids = String[]
    for row in rows
        push!(frames, parse(Int, row["frame"]))
        push!(case_ids, row["case_id"])
    end
    length(unique(case_ids)) == length(FRAMES) || error("duplicate $label case IDs")
    sort(frames) == FRAMES || error("$label does not contain frames 1:47 exactly")
    sorted = sort(rows; by=row -> parse(Int, row["frame"]))
    for (frame, row) in zip(FRAMES, sorted)
        row["case_id"] == case_identifier(frame) || error(
            "$label case ID changed at frame $frame")
    end
    sorted
end

function validate_control_population(reference_rows, daria_rows)
    references = sorted_cell_rows(reference_rows, "reference index")
    controls = sorted_cell_rows(daria_rows, "DARIA control")
    reference_by_id = Dict(row["case_id"] => row for row in references)
    for row in references
        expected = Dict(
            "configuration" => CONFIGURATION,
            "pilot_id" => PILOT_ID,
            "capture" => string(CAPTURE),
            "hydrophone" => string(HYDROPHONE),
            "snr_db" => string(SNR_DB),
            "payload_bits" => string(PAYLOAD_BITS),
            "capture_sha256" => CAPTURE_SHA256,
        )
        for (name, value) in expected
            row[name] == value || error(
                "reference $(row["case_id"]) $name=$(row[name]), expected $value")
        end
    end
    total_errors = 0
    total_coded_errors = 0
    codeword_exact = 0
    syndrome_valid = 0
    crc_valid = 0
    strict_success = 0
    for row in controls
        reference = reference_by_id[row["case_id"]]
        for name in IDENTITY_FIELDS
            row[name] == reference[name] || error(
                "DARIA/reference identity mismatch at $(row["case_id"]) for $name")
        end
        row["pilot_percent"] == string(PILOT_PERCENT) || error(
            "DARIA pilot percentage changed at $(row["case_id"])")
        row["scored"] == "true" || error("DARIA row is unscored: $(row["case_id"])")
        row["acquisition_succeeded"] == "true" || error(
            "DARIA acquisition failed: $(row["case_id"])")
        row["numerical_status"] == "passed" || error(
            "DARIA numerical status changed: $(row["case_id"])")
        row["payload_bits"] == string(PAYLOAD_BITS) || error(
            "DARIA payload geometry changed: $(row["case_id"])")
        total_errors += parse(Int, row["payload_errors"])
        total_coded_errors += parse(Int, row["coded_errors"])
        codeword_exact += row["codeword_exact"] == "true"
        syndrome_valid += row["syndrome_valid"] == "true"
        crc_valid += row["crc_valid"] == "true"
        strict_success += row["strict_packet_success"] == "true"
    end
    total_errors == 0 || error(
        "selected DARIA control must have zero errors, found $total_errors")
    total_coded_errors == 0 || error(
        "selected DARIA control has $total_coded_errors coded-bit errors")
    for (label, count) in (("codeword-exact", codeword_exact),
                           ("syndrome-valid", syndrome_valid),
                           ("CRC-valid", crc_valid),
                           ("strict-success", strict_success))
        count == length(FRAMES) || error(
            "selected DARIA control has $count/$(length(FRAMES)) $label frames")
    end
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "receiver_control" => "DARIA",
        "daria_attempt_id" => only(unique(
            [row["attempt_id"] for row in controls])),
        "case_count" => length(controls),
        "frames" => FRAMES,
        "configuration" => CONFIGURATION,
        "pilot_id" => PILOT_ID,
        "pilot_percent" => PILOT_PERCENT,
        "capture" => CAPTURE,
        "hydrophone" => HYDROPHONE,
        "snr_db" => SNR_DB,
        "payload_bits_per_frame" => PAYLOAD_BITS,
        "total_payload_bits" => length(FRAMES) * PAYLOAD_BITS,
        "total_payload_errors" => total_errors,
        "payload_ber" => 0.0,
        "total_coded_errors" => total_coded_errors,
        "codeword_exact_frames" => codeword_exact,
        "syndrome_valid_frames" => syndrome_valid,
        "crc_valid_frames" => crc_valid,
        "strict_success_frames" => strict_success,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "daria_frames_sha256" => DARIA_FRAMES_SHA256,
    ), references, controls
end

function control_tables()
    sha_file(RECEIVER_SOURCE) == RECEIVER_SOURCE_SHA256 || error(
        "unchanged FIX receiver source changed")
    sha_file(FROZEN_LOCK) == FROZEN_LOCK_SHA256 || error("frozen lock changed")
    sha_file(REFERENCE_INDEX) == REFERENCE_INDEX_SHA256 || error(
        "reference index changed")
    sha_file(DARIA_FRAMES) == DARIA_FRAMES_SHA256 || error("DARIA frame table changed")
    entries = Anchor.frozen_entries()
    Anchor.verify_frozen(entries)
    reference_table = read_csv(REFERENCE_INDEX; expected_rows=9_024)
    daria_table = read_csv(DARIA_FRAMES; expected_rows=3_760)
    summary, references, controls = validate_control_population(
        selected_cell_rows(reference_table), selected_cell_rows(daria_table))
    (; entries, summary, references, controls)
end

function source_files()
    files = Anchor.source_files()
    append!(files, (
        @__FILE__, EXPERIMENT_CARD, RECEIVER_SOURCE,
        joinpath(REBECCA_ENVIRONMENT, "Project.toml"),
        joinpath(REBECCA_ENVIRONMENT, "Manifest.toml"),
    ))
    unique!(sort!(files))
    missing = filter(!isfile, files)
    isempty(missing) || error("source closure is incomplete: " * join(missing, ", "))
    files
end

source_hashes(files) =
    Dict(relpath(path, SUITE_ROOT) => sha_file(path) for path in files)

function compare_reference(actual, expected, case_id)
    issues = String[]
    for (name, value) in pairs(actual)
        key = String(name)
        haskey(expected, key) || (push!(issues, "reference lacks $key"); continue)
        string(value) == expected[key] || push!(issues,
            "$key=$(value), expected $(expected[key])")
    end
    isempty(issues) || error(
        "physical identity mismatch at $case_id: " * join(issues, "; "))
    true
end

function prepare_context(replay, paper)
    support, lfm = paper.support, paper.lfm
    config_path = joinpath(FROZEN_SONIQUE, "research", "jade", "experiments",
        "two_lfm", "configs", "$CONFIGURATION.toml")
    isfile(config_path) || error("missing frozen p15 configuration")
    config_sha256 = support.sha_file(config_path)
    config_sha256 == replay.FOUR_CONFIG_SHA256[basename(config_path)] || error(
        "frozen p15 configuration hash changed")
    settings = support.read_configuration(config_path)
    replay.check_geometry(settings)
    settings.nbits == PAYLOAD_BITS || error("p15 payload geometry changed")
    settings.seed == 4 && settings.fc == 25_000.0 && settings.fs == 9_600.0 ||
        error("modem settings changed")

    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    graph = replay.paper_graph_evidence(code)
    base_modem = receivers.jade
    receiver = replay.JadeJcade.Jade.Modulation(;
        replay.receiver_options(settings.modem)...)
    receiver.code = code
    receiver.receiver_trace = nothing
    layouts = replay.JadeJcade.ReceiverCore._frame_layouts(receiver, settings.fs)
    length(layouts) == OFDM_SYMBOLS || error("OFDM-symbol count changed")
    all(length(layout.pilot_idx) == PILOTS_PER_SYMBOL for layout in layouts) ||
        error("p15 pilot layout changed")
    code.n == CODED_BITS && length(code.check_vars) == PARITY_CHECKS &&
        sum(length, code.check_vars; init=0) == TANNER_EDGES || error(
            "paper graph dimensions changed")

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = replay.acquisition_guard(base_modem, settings, lfm)
    capture_entry = replay.selected_capture(DATA_ROOT, CAPTURE, support)
    capture_entry.sha256 == CAPTURE_SHA256 || error("Red-4 capture hash changed")
    capture_data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(capture_data;
        receiver=HYDROPHONE, name="red_4")
    warm_payload = replay.JadeJcade.modulate(
        base_modem, falses(settings.nbits), settings.fc, settings.fs)
    warm_tx = lfm.wrap(warm_payload, geometry)
    channel_samples = length(support.channel_input(
        warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    length(schedule.starts) >= last(FRAMES) || error("Red-4 snapshot schedule is short")
    (; replay, paper, support, lfm, settings, code, graph, base_modem,
       receiver, geometry, pilot_guard, capture_entry, capture, schedule,
       config_sha256)
end

function reconstruct_frame(context, reference, control)
    replay, support, lfm = context.replay, context.support, context.lfm
    settings, frame = context.settings, parse(Int, reference["frame"])
    case_id = case_identifier(frame)
    reference["case_id"] == case_id || error("reference case ID changed")
    control["case_id"] == case_id || error("DARIA case ID changed")
    snapshot = context.schedule.starts[frame]
    payload_seed = replay.gate_payload_seed(settings.seed, CAPTURE, frame)
    noise_seed = replay.gate_noise_seed(settings.seed, CAPTURE, HYDROPHONE, frame)
    bits = BitVector(rand(MersenneTwister(payload_seed), Bool, settings.nbits))
    payload = replay.JadeJcade.modulate(
        context.base_modem, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, context.geometry)
    channel_input = support.channel_input(
        transmitted, context.capture.fs, settings.fs)
    guarded = support.apply_capture(
        context.capture, channel_input; snapshot)
    replayed = support.modem_output(
        guarded, context.capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 || error(
        "invalid replay power at $case_id")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise_power = reference_power / 10.0^(SNR_DB / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = lfm.acquire(received, context.geometry;
        fc=settings.fc, pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error(
        "two-arrival acquisition failed at $case_id")

    actual = (;
        snapshot, payload_seed, noise_seed, payload_bits=settings.nbits,
        capture_sha256=context.capture_entry.sha256,
        payload_sha256=support.sha_payload(bits),
        transmitted_sha256=support.sha_signal(transmitted),
        replayed_sha256=support.sha_signal(replayed),
        noise_sha256=support.sha_signal(noise),
        received_sha256=support.sha_signal(received),
        corrected_sha256=support.sha_signal(acquired.waveform),
    )
    compare_reference(actual, reference, case_id)
    (; case_id, frame, bits, waveform=ComplexF64.(acquired.waveform),
       diagnostics=acquired.diagnostics, actual, reference, control,
       reference_power, noise_power)
end

function plan_gate(plan, api)
    issues = String[]
    plan.payload_length == PAYLOAD_BITS || push!(issues,
        "plan payload length=$(plan.payload_length), expected $PAYLOAD_BITS")
    Int(plan.modem.nc) == 1_024 || push!(issues, "plan FFT length changed")
    plan.modem.bpc == 2 || push!(issues, "plan modulation is not QPSK")
    plan.modem.mode === :joint_cz || push!(issues, "plan mode is not joint_cz")
    plan.modem.ldpc_scope === :frame || push!(issues, "plan LDPC scope is not frame")
    Int(plan.modem.joint_cz_ici_half_width) == 1 || push!(issues,
        "plan ICI half-width changed")
    length(plan.layouts) == OFDM_SYMBOLS || push!(issues,
        "plan OFDM-symbol count changed")
    all(length(layout.pilot_idx) == PILOTS_PER_SYMBOL for layout in plan.layouts) ||
        push!(issues, "plan pilot count changed")
    plan.code.n == CODED_BITS || push!(issues, "plan coded-bit count changed")
    length(plan.code.check_vars) == PARITY_CHECKS || push!(issues,
        "plan parity-check count changed")
    sum(length, plan.code.check_vars; init=0) == TANNER_EDGES || push!(issues,
        "plan Tanner-edge count changed")
    count(plan.physical.fixed) == FIXED_BITS || push!(issues,
        "plan fixed-coordinate count changed")
    length(plan.physical.observations) == ACTIVE_OBSERVATIONS || push!(issues,
        "plan active-observation count changed")
    scrub = Base.invokelatest(
        getfield(api.receiver, :dynamic_scrub_issues), plan)
    append!(issues, scrub)
    Dict{String,Any}(
        "passed" => isempty(issues),
        "issues" => issues,
        "payload_bits" => plan.payload_length,
        "coded_bits" => plan.code.n,
        "pilots_per_symbol" => length(first(plan.layouts).pilot_idx),
        "fixed_coordinates" => count(plan.physical.fixed),
        "active_observations" => length(plan.physical.observations),
        "parity_checks" => length(plan.code.check_vars),
        "tanner_edges" => sum(length, plan.code.check_vars; init=0),
        "ici_half_width" => Int(plan.modem.joint_cz_ici_half_width),
    )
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
    field_required(trace, :attempt_id) == RECEIVER_ATTEMPT_ID || push!(issues,
        "receiver trace attempt ID changed")
    registered = field_required(trace, :registered_configuration)
    registered in (:p15, "p15") || push!(issues,
        "registered configuration is $registered, expected p15")
    Int(field_required(trace, :registered_payload_bits)) == PAYLOAD_BITS || push!(issues,
        "registered payload-bit count changed")
    Int(field_required(trace, :registered_pilots_per_symbol)) ==
        PILOTS_PER_SYMBOL || push!(issues, "registered pilot count changed")
    Int(field_required(trace, :registered_fixed_coordinate_count)) ==
        FIXED_BITS || push!(issues, "registered fixed-coordinate count changed")
    shape = Tuple(Int.(collect(field_required(trace, :channel_shape))))
    shape == CHANNEL_SHAPE || push!(issues, "channel shape is $shape")
    Int(field_required(trace, :channel_parameter_count)) == prod(CHANNEL_SHAPE) ||
        push!(issues, "channel parameter count changed")
    Int(field_required(trace, :ici_half_width)) == 1 || push!(issues,
        "ICI half-width is not K=1")
    Int(field_required(trace, :fixed_coordinate_count)) == FIXED_BITS || push!(issues,
        "fixed-coordinate count changed")
    Int(field_required(trace, :active_observation_count)) ==
        ACTIVE_OBSERVATIONS || push!(issues, "active-observation count changed")
    Int(field_required(trace, :parity_check_count)) == PARITY_CHECKS || push!(issues,
        "parity-check count changed")
    Int(field_required(trace, :tanner_edge_count)) == TANNER_EDGES || push!(issues,
        "Tanner-edge count changed")

    for (name, expected) in ((:normalized_minsum_alpha, 0.8),
                             (:message_damping, 1.0),
                             (:message_retention, 1.0),
                             (:factor_counting_weight, 1.0),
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
    initializations == 1 || push!(issues,
        "message initializations=$initializations, expected 1")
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
    Bool(field_required(cache, :poisoned)) && push!(issues,
        "channel cache is poisoned")
    Bool(field_required(cache, :pattern_intact)) || push!(issues,
        "channel cache pattern is not intact")
    workspace = field_required(trace, :workspace_record)
    Int(field_required(workspace, :bit_workspace_builds)) == 0 || push!(issues,
        "DARIA bit workspace was built")
    Int(field_required(workspace, :bit_workspace_refills)) == 0 || push!(issues,
        "DARIA bit workspace was refilled")

    kkt_gate!(issues, field_required(trace, :first_channel_update),
        "first channel update")
    kkt_gate!(issues, field_required(trace, :second_channel_update),
        "second channel update")
    numeric_values_finite(field_required(trace, :prior_records)) || push!(issues,
        "nonfinite temporal-prior record")
    noises = Float64.(collect(field_required(trace, :pilot_noise_variances)))
    !isempty(noises) && all(value -> isfinite(value) && value > 0, noises) ||
        push!(issues, "pilot-derived noise variances are not finite and positive")
    numeric_values_finite(field_required(trace, :prior_gain)) || push!(issues,
        "nonfinite temporal gains")
    precisions = Float64.(collect(field_required(trace, :prior_precision)))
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
    Int(field_required(decoder, :minsum_calls)) == 0 || push!(issues,
        "external min-sum entry point was called")
    Int(field_required(decoder, :decoder_derivative_calls)) == 0 || push!(issues,
        "decoder derivative was called")
    all(iszero, values(field_required(decoder, :work))) || push!(issues,
        "external decoder work is nonzero")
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
        "receiver authorized a campaign")

    Dict{String,Any}(
        "passed" => isempty(issues),
        "issues" => issues,
        "registered_configuration" => string(registered),
        "registered_payload_bits" => PAYLOAD_BITS,
        "registered_pilots_per_symbol" => PILOTS_PER_SYMBOL,
        "registered_fixed_coordinates" => FIXED_BITS,
        "channel_shape" => collect(shape),
        "channel_parameter_count" => prod(shape),
        "channel_updates" => updates,
        "normalized_minsum_sweeps" => sweeps,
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
    Bool(field_required(outcome, :usable_output)) || push!(issues,
        "usable_output=false")
    Bool(field_required(outcome, :numerical_valid)) || push!(issues,
        "numerical_valid=false")
    payload = BitVector(field_required(outcome, :payload))
    length(payload) == PAYLOAD_BITS || push!(issues,
        "payload length=$(length(payload)), expected $PAYLOAD_BITS")
    for name in (:posterior, :terminal_channel, :terminal_channel_llr)
        numeric_values_finite(field_required(outcome, name)) || push!(issues,
            "nonfinite $name")
    end
    terminal_shape = size(field_required(outcome, :terminal_channel))
    terminal_shape == CHANNEL_SHAPE || push!(issues,
        "terminal channel shape is $terminal_shape")
    Dict{String,Any}(
        "passed" => isempty(issues),
        "issues" => issues,
        "usable_output" => Bool(field_required(outcome, :usable_output)),
        "numerical_valid" => Bool(field_required(outcome, :numerical_valid)),
        "payload_returned" => length(payload) == PAYLOAD_BITS,
    )
end

certificate_gate(outcome) = Anchor.certificate_gate(outcome)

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
    timing["seconds_per_1000_payload_bits"] =
        measured.time * 1_000 / PAYLOAD_BITS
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

function case_artifact_hashes(directory)
    result = Dict{String,String}()
    for (root, _, names) in walkdir(directory), name in names
        path = joinpath(root, name)
        relative = relpath(path, directory)
        relative == "completion.toml" && continue
        result[relative] = sha_file(path)
    end
    result
end

function input_record(case, context)
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "case_id" => case.case_id,
        "configuration" => CONFIGURATION,
        "pilot_id" => PILOT_ID,
        "pilot_percent" => PILOT_PERCENT,
        "capture" => CAPTURE,
        "hydrophone" => HYDROPHONE,
        "snr_db" => SNR_DB,
        "frame" => case.frame,
        "snapshot" => case.actual.snapshot,
        "payload_seed" => case.actual.payload_seed,
        "noise_seed" => case.actual.noise_seed,
        "payload_bits" => PAYLOAD_BITS,
        "capture_sha256" => case.actual.capture_sha256,
        "payload_sha256" => case.actual.payload_sha256,
        "transmitted_sha256" => case.actual.transmitted_sha256,
        "replayed_sha256" => case.actual.replayed_sha256,
        "noise_sha256" => case.actual.noise_sha256,
        "received_sha256" => case.actual.received_sha256,
        "corrected_sha256" => case.actual.corrected_sha256,
        "config_sha256" => context.config_sha256,
        "graph_sha256" => context.graph.parity_sha256,
        "reference_power" => case.reference_power,
        "noise_power" => case.noise_power,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "daria_frames_sha256" => DARIA_FRAMES_SHA256,
        "receiver_source_sha256" => RECEIVER_SOURCE_SHA256,
        "all_hashes_checked_before_decode" => true,
        "truth_not_used_by_receiver" => true,
    )
end

function exception_case_result(case, context, staging, failure)
    save_toml(joinpath(staging, "raw", "failure.toml"), Dict(
        "raw_failure_durable_before_truth_scoring" => true,
        "failure" => failure,
        "completed_utc" => string(now(UTC)),
    ))
    result = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "case_id" => case.case_id,
        "status" => "decoder_exception",
        "failure" => failure,
        "execution_succeeded" => false,
        "identity_passed" => true,
        "numerical_passed" => false,
        "mechanism_passed" => false,
        "certificate_valid" => false,
        "ber_eligible" => false,
        "strict_accepted" => false,
        "payload_errors" => -1,
        "decoded_bits" => 0,
        "syndrome" => -1,
        "known_bits_valid" => false,
        "crc_valid" => false,
        "decode_seconds" => -1.0,
        "allocated_bytes" => -1,
        "graph_sha256" => context.graph.parity_sha256,
        "raw_output_was_durable_before_truth_scoring" => true,
        "truth_scored" => false,
        "completed_utc" => string(now(UTC)),
    )
    save_toml(joinpath(staging, "result.toml"), result)
    result
end

function run_case(output, case, context, plan, api)
    final = joinpath(output, "cases", "f$(lpad(case.frame, 2, '0'))")
    parent = dirname(final)
    mkpath(parent)
    staging = joinpath(parent,
        ".staging-$(basename(final))-p$(getpid())-$(time_ns())")
    ispath(final) && error("case output already exists: $final")
    ispath(staging) && error("case staging collision: $staging")
    mkpath(staging)
    save_toml(joinpath(staging, "input", "identity.toml"),
        input_record(case, context))
    save_toml(joinpath(staging, "input", "reference_row.toml"), case.reference)
    save_toml(joinpath(staging, "input", "daria_control_row.toml"), case.control)
    save_serialized(joinpath(staging, "input", "corrected_samples.bin"),
        case.waveform)
    save_serialized(joinpath(staging, "input", "lfm_trace.bin"),
        case.diagnostics)

    measured_waveform = copy(case.waveform)
    before = copy(measured_waveform)
    measured = nothing
    outcome = nothing
    failure = ""
    try
        GC.gc(true)
        measured = @timed Base.invokelatest(api.decode,
            plan, measured_waveform;
            noise_power=case.noise_power,
            time_limit=TIME_LIMIT_SECONDS,
            observer=nothing)
        outcome = measured.value
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    result = if outcome === nothing
        exception_case_result(case, context, staging, failure)
    else
        waveform_unchanged = measured_waveform == before
        # The fsync-completed receipt is written before the first comparison
        # between a returned payload and the transmitted payload.
        receipt = raw_receipt(
            staging, outcome, measured, waveform_unchanged)

        numerical = Dict{String,Any}()
        mechanism = Dict{String,Any}()
        certificate = Dict{String,Any}()
        audit_failure = ""
        try
            numerical = numerical_gate(outcome)
            mechanism = mechanism_gate(field_required(outcome, :trace))
            certificate = certificate_gate(outcome)
            waveform_unchanged || push!(mechanism["issues"],
                "receiver changed authenticated corrected samples")
            mechanism["passed"] = isempty(mechanism["issues"])
        catch err
            audit_failure = sprint(showerror, err, catch_backtrace())
            numerical = Dict{String,Any}(
                "passed" => false, "issues" => [audit_failure],
                "usable_output" => false, "numerical_valid" => false,
                "payload_returned" => false)
            mechanism = Dict{String,Any}(
                "passed" => false, "issues" => [audit_failure])
            certificate = Dict{String,Any}(
                "passed" => false, "internally_consistent" => false,
                "syndrome" => -1, "syndrome_valid" => false,
                "known_bits_valid" => false, "crc_valid" => false,
                "reported_certificate_valid" => false,
                "recomputed_certificate_valid" => false)
        end
        save_toml(joinpath(staging, "gates", "numerical.toml"), numerical)
        save_toml(joinpath(staging, "gates", "mechanism.toml"), mechanism)
        save_toml(joinpath(staging, "gates", "certificate.toml"), certificate)

        # Truth becomes an explicit artifact only after the durable raw receipt.
        save_serialized(joinpath(staging, "scoring", "transmitted_bits.bin"),
            case.bits)
        payload = try
            BitVector(field_required(outcome, :payload))
        catch
            BitVector()
        end
        payload_returned = length(payload) == PAYLOAD_BITS
        payload_errors = payload_returned ? count(payload .!= case.bits) : -1
        ber_eligible = Bool(get(numerical, "passed", false)) &&
            Bool(get(mechanism, "passed", false)) && payload_returned
        certificate_valid = Bool(get(certificate, "passed", false))
        strict_accepted = ber_eligible && certificate_valid && payload_errors == 0
        ber = Dict{String,Any}(
            "passed" => ber_eligible,
            "ber_eligible" => ber_eligible,
            "payload_returned" => payload_returned,
            "payload_errors" => payload_errors,
            "decoded_bits" => payload_returned ? PAYLOAD_BITS : 0,
            "payload_ber" => payload_returned ? payload_errors / PAYLOAD_BITS : -1.0,
            "payload_exact" => payload_returned && payload_errors == 0,
            "certificate_used_as_ber_filter" => false,
            "truth_sha256" => sha_bits(case.bits),
            "raw_output_was_durable_before_truth_scoring" =>
                receipt["raw_output_durable_before_truth_scoring"],
        )
        save_toml(joinpath(staging, "gates", "ber.toml"), ber)

        case_result = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID,
            "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
            "case_id" => case.case_id,
            "status" => ber_eligible ? "decoded" : "decoder_ineligible",
            "failure" => failure,
            "audit_failure" => audit_failure,
            "execution_succeeded" => true,
            "identity_passed" => true,
            "numerical_passed" => Bool(get(numerical, "passed", false)),
            "mechanism_passed" => Bool(get(mechanism, "passed", false)),
            "certificate_valid" => certificate_valid,
            "ber_eligible" => ber_eligible,
            "strict_accepted" => strict_accepted,
            "payload_errors" => payload_errors,
            "decoded_bits" => payload_returned ? PAYLOAD_BITS : 0,
            "syndrome" => Int(get(certificate, "syndrome", -1)),
            "known_bits_valid" => Bool(get(certificate, "known_bits_valid", false)),
            "crc_valid" => Bool(get(certificate, "crc_valid", false)),
            "decode_seconds" => measured.time,
            "seconds_per_1000_payload_bits" =>
                measured.time * 1_000 / PAYLOAD_BITS,
            "allocated_bytes" => measured.bytes,
            "gc_seconds" => measured.gctime,
            "compile_seconds" => measured.compile_time,
            "payload_output_sha256" => payload_returned ? sha_bits(payload) : "",
            "graph_sha256" => context.graph.parity_sha256,
            "raw_output_was_durable_before_truth_scoring" => true,
            "truth_scored" => payload_returned,
            "completed_utc" => string(now(UTC)),
        )
        save_toml(joinpath(staging, "result.toml"), case_result)
        case_result
    end

    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => case.case_id,
        "status" => result["status"],
        "atomic_complete" => true,
        "artifact_sha256" => case_artifact_hashes(staging),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(staging, "completion.toml"), completion)
    ispath(final) && error("case path appeared during execution: $final")
    mv(staging, final)
    result
end

function run_warmup(output, case, plan, api)
    waveform = copy(case.waveform)
    before = copy(waveform)
    GC.gc(true)
    measured = @timed Base.invokelatest(api.decode,
        plan, waveform;
        noise_power=case.noise_power,
        time_limit=120.0,
        observer=nothing)
    outcome = measured.value
    unchanged = waveform == before
    receipt = raw_receipt(output, outcome, measured, unchanged)
    numerical = numerical_gate(outcome)
    mechanism = mechanism_gate(field_required(outcome, :trace))
    unchanged || push!(mechanism["issues"],
        "warm-up changed authenticated corrected samples")
    mechanism["passed"] = isempty(mechanism["issues"])
    record = Dict{String,Any}(
        "kind" => "unscored compilation warm-up; excluded from cell statistics",
        "case_id" => case.case_id,
        "truth_scored" => false,
        "waveform_unchanged" => unchanged,
        "numerical_passed" => numerical["passed"],
        "mechanism_passed" => mechanism["passed"],
        "decode_seconds" => measured.time,
        "allocated_bytes" => measured.bytes,
        "raw_completion_sha256" =>
            sha_file(joinpath(output, "raw", "completion.toml")),
        "completed_utc" => string(now(UTC)),
    )
    save_toml(joinpath(output, "gates", "numerical.toml"), numerical)
    save_toml(joinpath(output, "gates", "mechanism.toml"), mechanism)
    save_toml(joinpath(output, "receipt.toml"), record)
    numerical["passed"] && mechanism["passed"] || error(
        "unscored warm-up failed numerical or mechanism gate")
    record
end

function aggregate_results(results)
    length(results) == length(FRAMES) || error(
        "cell aggregation requires 47 results, found $(length(results))")
    case_ids = String.(getindex.(results, "case_id"))
    case_ids == case_identifier.(FRAMES) || error(
        "cell result order or population changed")
    eligible = Bool.(getindex.(results, "ber_eligible"))
    all_eligible = all(eligible)
    eligible_count = count(identity, eligible)
    observed_errors = sum(
        max(0, Int(result["payload_errors"])) for result in results; init=0)
    decoded_bits = sum(Int(result["decoded_bits"]) for result in results; init=0)
    total_errors = all_eligible ? observed_errors : -1
    total_bits = all_eligible ? length(FRAMES) * PAYLOAD_BITS : decoded_bits
    times = Float64[
        Float64(result["decode_seconds"]) for result in results
        if Float64(result["decode_seconds"]) >= 0
    ]
    allocations = Float64[
        Float64(result["allocated_bytes"]) for result in results
        if Int(result["allocated_bytes"]) >= 0
    ]
    isempty(times) && error("cell has no timing records")
    isempty(allocations) && error("cell has no allocation records")
    timing_budget_passed = length(times) == length(FRAMES) &&
        all(value -> value <= WARMED_RUNTIME_BUDGET_SECONDS, times)
    accuracy_passed = all_eligible && total_errors == 0
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "classification" => "unchanged-receiver one-cell protocol transfer",
        "configuration" => CONFIGURATION,
        "pilot_id" => PILOT_ID,
        "pilot_percent" => PILOT_PERCENT,
        "capture" => CAPTURE,
        "hydrophone" => HYDROPHONE,
        "snr_db" => SNR_DB,
        "cases_expected" => length(FRAMES),
        "cases_completed" => length(results),
        "ber_eligible_cases" => eligible_count,
        "all_cases_ber_eligible" => all_eligible,
        "payload_bits_per_frame" => PAYLOAD_BITS,
        "total_payload_bits" => total_bits,
        "candidate_payload_errors" => total_errors,
        "candidate_observed_errors_in_returned_payloads" => observed_errors,
        "candidate_payload_ber" =>
            all_eligible ? total_errors / (length(FRAMES) * PAYLOAD_BITS) : -1.0,
        "candidate_exact_payload_frames" => count(
            result -> Int(result["payload_errors"]) == 0, results),
        "zero_syndrome_frames" => count(
            result -> Int(result["syndrome"]) == 0, results),
        "known_coordinate_valid_frames" => count(
            result -> Bool(result["known_bits_valid"]), results),
        "crc_valid_frames" => count(
            result -> Bool(result["crc_valid"]), results),
        "certificate_valid_frames" => count(
            result -> Bool(result["certificate_valid"]), results),
        "strict_accepted_frames" => count(
            result -> Bool(result["strict_accepted"]), results),
        "matched_daria_payload_errors" => 0,
        "matched_daria_payload_ber" => 0.0,
        "accuracy_primary_passed" => accuracy_passed,
        "candidate_matches_daria_zero_error_cell" => accuracy_passed,
        "warmed_runtime_budget_seconds_per_frame" =>
            WARMED_RUNTIME_BUDGET_SECONDS,
        "timing_budget_is_separate_from_accuracy" => true,
        "timing_budget_passed_all_frames" => timing_budget_passed,
        "warmed_decode_seconds_minimum" => minimum(times),
        "warmed_decode_seconds_mean" => mean(times),
        "warmed_decode_seconds_median" => median(times),
        "warmed_decode_seconds_p95" => quantile(times, 0.95),
        "warmed_decode_seconds_maximum" => maximum(times),
        "allocated_bytes_mean" => mean(allocations),
        "allocated_bytes_median" => median(allocations),
        "finished_utc" => string(now(UTC)),
    )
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

function self_check()
    require_execution_environment()
    controls = control_tables()
    files = source_files()
    hashes = source_hashes(files)
    length(controls.references) == 47 || error("reference self-check population changed")
    length(controls.controls) == 47 || error("DARIA self-check population changed")
    controls.summary["total_payload_errors"] == 0 || error(
        "DARIA self-check is not zero-error")
    controls.summary["total_coded_errors"] == 0 || error(
        "DARIA self-check has coded-bit errors")
    controls.summary["strict_success_frames"] == length(FRAMES) || error(
        "DARIA self-check is not 47/47 strict")
    get(hashes, relpath(RECEIVER_SOURCE, SUITE_ROOT), "") ==
        RECEIVER_SOURCE_SHA256 || error("receiver hash absent from source closure")
    println("self-check passed: id=$ATTEMPT_ID cases=47 " *
            "daria_payload_errors=0 daria_coded_errors=0 daria_strict=47/47 " *
            "source_files=$(length(files)) receiver_sha256=$RECEIVER_SOURCE_SHA256")
    0
end

function run_transfer(options)
    ispath(options.out) && error("refusing to replace existing output: $(options.out)")
    require_execution_environment()
    controls = control_tables()
    files = source_files()
    before_hashes = source_hashes(files)
    mkpath(options.out)
    save_toml(joinpath(options.out, "prelaunch_manifest.toml"), Dict(
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "closest_retained_attempt" => CLOSEST_RETAINED_ATTEMPT_ID,
        "causal_mechanism_difference" => "none; protocol transfer only",
        "kind" => "one authenticated 47-frame cell; not a BER campaign",
        "configuration" => CONFIGURATION,
        "pilot_id" => PILOT_ID,
        "pilot_percent" => PILOT_PERCENT,
        "capture" => CAPTURE,
        "hydrophone" => HYDROPHONE,
        "snr_db" => SNR_DB,
        "frames" => FRAMES,
        "scientific_cases" => length(FRAMES),
        "payload_bits_per_frame" => PAYLOAD_BITS,
        "total_payload_bits" => length(FRAMES) * PAYLOAD_BITS,
        "daria_control_payload_errors" => 0,
        "receiver_source_sha256" => RECEIVER_SOURCE_SHA256,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "frozen_lock_sha256" => FROZEN_LOCK_SHA256,
        "daria_frames_sha256" => DARIA_FRAMES_SHA256,
        "capture_sha256" => CAPTURE_SHA256,
        "maximum_nms_sweeps_per_frame" => 6,
        "maximum_full_c_solves_per_frame" => 2,
        "warmed_runtime_budget_seconds_per_frame" =>
            WARMED_RUNTIME_BUDGET_SECONDS,
        "accuracy_is_primary" => true,
        "timing_is_separate" => true,
        "cpu_affinity" => cpu_affinity(),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "fftw_threads" => FFTW.get_num_threads(),
        "source_hashes_before" => before_hashes,
        "adjacent_cell_launch_authorized" => false,
        "parameter_tuning_authorized" => false,
        "started_utc" => string(now(UTC)),
    ))
    save_toml(joinpath(options.out, "controls", "daria_zero_cell.toml"),
        controls.summary)
    save_toml(joinpath(options.out, "controls", "daria_rows.toml"),
        Dict("rows" => controls.controls))
    save_toml(joinpath(options.out, "controls", "reference_rows.toml"),
        Dict("rows" => controls.references))

    failure = ""
    aggregate = Dict{String,Any}()
    results = Dict{String,Any}[]
    try
        replay = Anchor.load_replay()
        paper = Anchor.load_paper_support()
        api = Anchor.load_receiver()
        source_module = Anchor.source_module_gate(api)
        source_module["passed"] || error("source/module gate failed")
        source_module["receiver_source_sha256"] = sha_file(RECEIVER_SOURCE)
        save_toml(joinpath(options.out, "gates", "source_module.toml"),
            source_module)

        context = Base.invokelatest(prepare_context, replay, paper)
        cases = Any[]
        sizehint!(cases, length(FRAMES))
        for index in eachindex(FRAMES)
            case = Base.invokelatest(reconstruct_frame, context,
                controls.references[index], controls.controls[index])
            push!(cases, case)
        end
        length(cases) == length(FRAMES) || error(
            "complete 47-frame reconstruction did not finish")
        reconstruction = Dict{String,Any}(
            "passed" => true,
            "all_completed_before_receiver_call" => true,
            "case_count" => length(cases),
            "case_ids" => [case.case_id for case in cases],
            "frames" => [case.frame for case in cases],
            "corrected_sha256" =>
                [case.actual.corrected_sha256 for case in cases],
            "graph_sha256" => context.graph.parity_sha256,
            "config_sha256" => context.config_sha256,
            "capture_sha256" => context.capture_entry.sha256,
            "completed_utc" => string(now(UTC)),
        )
        save_toml(joinpath(options.out, "gates", "reconstruction.toml"),
            reconstruction)

        GC.gc(true)
        plan_measured = @timed Base.invokelatest(api.prepare,
            deepcopy(context.receiver), PAYLOAD_BITS,
            context.settings.fc, context.settings.fs)
        plan = plan_measured.value
        plan === nothing && error("registered p15 plan preparation returned nothing")
        plan_result = plan_gate(plan, api)
        plan_result["passed"] || error("dynamic p15 plan gate failed")
        plan_record = timing_record(plan_measured)
        plan_record["plan_type"] = string(typeof(plan))
        plan_record["receiver_source_sha256"] = RECEIVER_SOURCE_SHA256
        save_toml(joinpath(options.out, "plan", "timing.toml"), plan_record)
        save_toml(joinpath(options.out, "plan", "geometry_gate.toml"), plan_result)

        run_warmup(joinpath(options.out, "warmup"), first(cases), plan, api)

        for case in cases
            result = run_case(options.out, case, context, plan, api)
            push!(results, result)
            println("cell case=$(case.case_id) status=$(result["status"]) " *
                    "errors=$(result["payload_errors"]) " *
                    "seconds=$(result["decode_seconds"])")
            flush(stdout)
        end
        aggregate = aggregate_results(results)
        save_toml(joinpath(options.out, "aggregate.toml"), aggregate)
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    after_hashes = source_hashes(files)
    source_unchanged = before_hashes == after_hashes
    frozen_unchanged = try
        Anchor.verify_frozen(controls.entries)
    catch
        false
    end
    receiver_unchanged = sha_file(RECEIVER_SOURCE) == RECEIVER_SOURCE_SHA256
    execution_valid = isempty(failure) && length(results) == length(FRAMES) &&
        !isempty(aggregate) && Bool(aggregate["all_cases_ber_eligible"]) &&
        source_unchanged && frozen_unchanged && receiver_unchanged
    summary = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "status" => execution_valid ? "completed" : "failed",
        "failure" => failure,
        "cases_requested" => length(FRAMES),
        "cases_completed" => length(results),
        "execution_valid" => execution_valid,
        "accuracy_primary_passed" =>
            execution_valid ? Bool(aggregate["accuracy_primary_passed"]) : false,
        "timing_budget_passed_all_frames" =>
            execution_valid ? Bool(aggregate["timing_budget_passed_all_frames"]) : false,
        "source_unchanged" => source_unchanged,
        "frozen_source_unchanged" => frozen_unchanged,
        "receiver_source_unchanged" => receiver_unchanged,
        "receiver_source_sha256" => sha_file(RECEIVER_SOURCE),
        "source_hashes_after" => after_hashes,
        "adjacent_cell_launched" => false,
        "parameters_tuned" => false,
        "artifact_sha256" => artifact_hashes(options.out),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(options.out, "summary.toml"), summary)
    isempty(failure) || error(failure)
    execution_valid || error("zero-cell transfer was not a valid complete execution")
    println("zero-cell transfer completed: $(options.out) " *
            "errors=$(aggregate["candidate_payload_errors"]) " *
            "ber=$(aggregate["candidate_payload_ber"])")
    0
end

function main(args=ARGS)
    options = parse_arguments(args)
    options.mode === :self_check ? self_check() : run_transfer(options)
end

end # module RunFixFastFullCZeroCellS1001

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunFixFastFullCZeroCellS1001.main())
end



