#!/usr/bin/env julia

module RunThreeLayoutAuthenticatedSmoke

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML
using JadeJcade

const ATTEMPT_ID = "R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001"
const SOURCE_ATTEMPT_ID = "R2-PHYSICAL-POINT-NMS-2PASS-P15-001"
const PACKAGE_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const RUNTIME_ROOT = joinpath(PACKAGE_ROOT, "runtime")
const EXPERIMENT_ROOT = @__DIR__
const A2_ROOT = joinpath(PACKAGE_ROOT, "runs",
    "r3-rebecca-droot-single-sweep-approx-red-curve-001-a2")
const FROZEN_ROOT = joinpath(A2_ROOT, "frozen")
const FROZEN_RUNTIME = joinpath(FROZEN_ROOT, "runtime")
const FROZEN_SONIQUE = joinpath(FROZEN_ROOT, "sonique")
const FROZEN_LOCK = joinpath(A2_ROOT, "frozen_sha256.csv")
const REFERENCE_INDEX = joinpath(FROZEN_ROOT, "evidence", "reference_index.csv")
const RECEIVER_SOURCE = joinpath(EXPERIMENT_ROOT, "receiver_extension.jl")
const TRACE_CONTRACT = joinpath(EXPERIMENT_ROOT, "trace_contract.toml")
const SOURCE_LIST = joinpath(EXPERIMENT_ROOT, "source_list.txt")
const DATA_ROOT =
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data"

const FROZEN_LOCK_SHA256 =
    "dd95f5b6aefc0714276d89777e7162decf6774e0fa408ab5e29140821efa303d"
const REFERENCE_INDEX_SHA256 =
    "535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19"
const CAPTURE_SHA256 =
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const TIME_LIMIT_SECONDS = 5.0

const SMOKE_CASES = (
    (configuration="n1024-p025", pilot="p025", payload_bits=2_284,
     pilots_per_symbol=25, fixed_bits=250,
     case_id="p025-snr18-red1-h1-f01"),
    (configuration="n1024-p05", pilot="p05", payload_bits=2_024,
     pilots_per_symbol=51, fixed_bits=510,
     case_id="p05-snr18-red1-h1-f01"),
    (configuration="n1024-p15", pilot="p15", payload_bits=1_004,
     pilots_per_symbol=153, fixed_bits=1_530,
     case_id="p15-snr18-red1-h1-f01"),
)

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

function parse_arguments(args)
    length(args) == 2 && args[1] == "--out" || error(
        "usage: run_three_layout_authenticated_smoke.jl --out OUTPUT_DIRECTORY")
    isempty(args[2]) && error("--out must not be empty")
    (; out=abspath(args[2]))
end

function cpu_affinity()
    line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
        readlines("/proc/self/status")))
    strip(split(line, ':'; limit=2)[2])
end

function lock_entries(path=FROZEN_LOCK)
    lines = readlines(path)
    !isempty(lines) && first(lines) == "sha256,bytes,relative_path" || error(
        "invalid frozen lock header")
    [(; sha256=fields[1], bytes=parse(Int, fields[2]), relative_path=fields[3])
     for line in lines[2:end]
     for fields in (split(line, ','; limit=3),)]
end

function verify_frozen(entries)
    for entry in entries
        path = joinpath(FROZEN_ROOT, entry.relative_path)
        isfile(path) && !islink(path) || error(
            "missing frozen file: $(entry.relative_path)")
        filesize(path) == entry.bytes || error(
            "frozen size changed: $(entry.relative_path)")
        sha_file(path) == entry.sha256 || error(
            "frozen hash changed: $(entry.relative_path)")
    end
    true
end

function load_reference_rows(path=REFERENCE_INDEX)
    lines = readlines(path)
    length(lines) == 9_025 || error(
        "reference index must contain 9,024 cases, found $(length(lines)-1)")
    header = String.(split(first(lines), ','))
    length(unique(header)) == length(header) || error(
        "duplicate reference-index columns")
    wanted = Set(case.case_id for case in SMOKE_CASES)
    rows = Dict{String,Dict{String,String}}()
    for line in lines[2:end]
        fields = String.(split(line, ','; keepempty=true))
        length(fields) == length(header) || error("malformed reference-index row")
        fields[1] in wanted || continue
        row = Dict(header[index] => fields[index] for index in eachindex(header))
        haskey(rows, row["case_id"]) && error(
            "duplicate smoke reference row: $(row["case_id"])")
        rows[row["case_id"]] = row
    end
    Set(keys(rows)) == wanted || error("reference index lacks a requested smoke case")
    rows
end

function source_files()
    files = String[]
    for raw in eachline(SOURCE_LIST)
        relative = strip(first(split(raw, '#'; limit=2)))
        isempty(relative) && continue
        isabspath(relative) && error("source-list entry must be runtime-relative")
        path = normpath(joinpath(RUNTIME_ROOT, relative))
        startswith(relpath(path, RUNTIME_ROOT), "..") && error(
            "source-list entry escapes runtime: $relative")
        push!(files, path)
    end
    append!(files, (
        @__FILE__,
        joinpath(RUNTIME_ROOT, "Project.toml"),
        joinpath(RUNTIME_ROOT, "Manifest.toml"),
    ))
    src = joinpath(RUNTIME_ROOT, "src")
    for (directory, _, names) in walkdir(src)
        for name in names
            endswith(name, ".jl") && push!(files, joinpath(directory, name))
        end
    end
    unique!(sort!(files))
    missing = filter(!isfile, files)
    isempty(missing) || error("source closure is incomplete: " * join(missing, ", "))
    files
end

source_hashes(files) =
    Dict(relpath(path, PACKAGE_ROOT) => sha_file(path) for path in files)

function load_replay()
    replay = Module(:ThreeLayoutSmokeReplay)
    Core.eval(replay, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    withenv((key => value for (key, value) in CORAL_ENV)...) do
        Base.include(replay, joinpath(FROZEN_RUNTIME, "experiments", "jade_red12",
            "run_paper_graph.jl"))
    end
    replay
end

function load_paper_support()
    container = Module(:ThreeLayoutSmokeSonique)
    Core.eval(container, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    Base.include(container, joinpath(FROZEN_SONIQUE, "research", "jade",
        "experiments", "two_lfm", "run.jl"))
    campaign = Base.invokelatest(getfield, container, :TwoLFMCampaign)
    (; campaign,
       support=Base.invokelatest(getfield, campaign, :R),
       lfm=Base.invokelatest(getfield, campaign, :TwoLFM))
end

function load_receiver()
    container = Module(:ThreeLayoutSmokeReceiver)
    Base.include(container, RECEIVER_SOURCE)
    receiver = Base.invokelatest(
        getfield, container, :PhysicalPointNMS2PassRedCurveReceiver)
    prepare = Base.invokelatest(
        getfield, receiver, :prepare_physical_point_nms_2pass)
    decode = Base.invokelatest(
        getfield, receiver, :decode_physical_point_nms_2pass)
    core = Base.invokelatest(getfield, receiver, :Core)
    (; receiver, prepare, decode, core)
end

function compare_reference(actual, expected, case_id)
    mismatches = String[]
    for (name, value) in pairs(actual)
        key = String(name)
        expected_value = get(expected, key, nothing)
        expected_value === nothing && push!(mismatches, "reference lacks $key")
        expected_value === nothing && continue
        string(value) == expected_value || push!(mismatches,
            "$key=$(value), expected $expected_value")
    end
    isempty(mismatches) || error(
        "physical identity mismatch at $case_id: " * join(mismatches, "; "))
    true
end

function reconstruct_case(spec, expected, replay, paper, capture_entry, capture)
    support, lfm = paper.support, paper.lfm
    config_path = joinpath(FROZEN_SONIQUE, "research", "jade", "experiments",
        "two_lfm", "configs", "$(spec.configuration).toml")
    isfile(config_path) || error("missing frozen configuration: $(spec.configuration)")
    support.sha_file(config_path) == replay.FOUR_CONFIG_SHA256[basename(config_path)] ||
        error("frozen configuration hash changed: $(spec.configuration)")
    settings = support.read_configuration(config_path)
    replay.check_geometry(settings)
    settings.nbits == spec.payload_bits || error("payload geometry changed")
    settings.seed == 4 && settings.fc == 25_000.0 && settings.fs == 9_600.0 ||
        error("modem settings changed")
    expected["configuration"] == spec.configuration &&
        expected["pilot_id"] == spec.pilot &&
        expected["capture"] == "1" && expected["hydrophone"] == "1" &&
        expected["snr_db"] == "18.0" && expected["frame"] == "1" &&
        expected["payload_bits"] == string(spec.payload_bits) || error(
            "reference coordinates changed for $(spec.case_id)")

    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    graph = replay.paper_graph_evidence(code)
    base_modem = receivers.jade
    receiver = replay.JadeJcade.Jade.Modulation(;
        replay.receiver_options(settings.modem)...)
    receiver.code = code
    receiver.receiver_trace = nothing

    layouts = replay.JadeJcade.ReceiverCore._frame_layouts(receiver, settings.fs)
    length(layouts) == 5 || error("OFDM-symbol count changed")
    all(length(layout.pilot_idx) == spec.pilots_per_symbol for layout in layouts) ||
        error("pilot layout changed for $(spec.pilot)")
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

    frame = 1
    snapshot = schedule.starts[frame]
    payload_seed = replay.gate_payload_seed(settings.seed, 1, frame)
    noise_seed = replay.gate_noise_seed(settings.seed, 1, 1, frame)
    bits = BitVector(rand(MersenneTwister(payload_seed), Bool, settings.nbits))
    payload = replay.JadeJcade.modulate(
        base_modem, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, geometry)
    channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
    guarded = support.apply_capture(capture, channel_input; snapshot)
    replayed = support.modem_output(guarded, capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 || error("invalid replay power")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise_power = reference_power / 10.0^(18.0 / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error(
        "two-arrival acquisition failed at $(spec.case_id)")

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
    compare_reference(actual, expected, spec.case_id)
    capture_entry.sha256 == CAPTURE_SHA256 || error("Red-1 capture hash changed")
    (; settings, receiver, bits,
       waveform=ComplexF64.(acquired.waveform),
       diagnostics=acquired.diagnostics, graph, actual,
       reference_power, noise_power,
       config_sha256=support.sha_file(config_path))
end

function property_required(value, name::Symbol)
    hasproperty(value, name) || error("required property `$name` is absent")
    getproperty(value, name)
end

function finite_value(value)
    value isa Number && return isfinite(value)
    value isa AbstractArray && return all(finite_value, value)
    value isa Tuple && return all(finite_value, value)
    value isa NamedTuple && return all(finite_value, values(value))
    false
end

function numerical_gate(outcome, payload_bits)
    issues = String[]
    Bool(property_required(outcome, :usable_output)) || push!(issues,
        "usable_output is false")
    Bool(property_required(outcome, :numerical_valid)) || push!(issues,
        "numerical_valid is false")
    payload = BitVector(property_required(outcome, :payload))
    length(payload) == payload_bits || push!(issues,
        "payload length is $(length(payload)), expected $payload_bits")
    for name in (
        :posterior, :channel_mean, :channel_llr,
        :initial_channel_mean, :refit_channel_mean,
        :initial_channel_llr, :refit_channel_llr,
    )
        hasproperty(outcome, name) || continue
        finite_value(getproperty(outcome, name)) || push!(issues,
            "nonfinite `$name`")
    end
    Dict{String,Any}(
        "passed" => isempty(issues),
        "issues" => issues,
        "usable_output" => Bool(property_required(outcome, :usable_output)),
        "numerical_valid" => Bool(property_required(outcome, :numerical_valid)),
        "payload_returned" => length(payload) == payload_bits,
    )
end

function trace_gate(outcome, trace, spec)
    issues = String[]
    checks = (
        (:attempt_id, ATTEMPT_ID),
        (:source_attempt_id, SOURCE_ATTEMPT_ID),
        (:registered_configuration, Symbol(spec.pilot)),
        (:registered_payload_bits, spec.payload_bits),
        (:registered_pilots_per_symbol, spec.pilots_per_symbol),
        (:registered_fixed_coordinate_count, spec.fixed_bits),
    )
    for (name, expected) in checks
        if !hasproperty(trace, name)
            push!(issues, "missing trace field `$name`")
        elseif getproperty(trace, name) != expected
            push!(issues, "$name=$(getproperty(trace, name)), expected $expected")
        end
    end
    if hasproperty(trace, :status) &&
            getproperty(trace, :status) != property_required(outcome, :status)
        push!(issues, "trace and outcome status differ")
    end
    for name in (
        :syndrome_history, :known_bits_history, :crc_history,
        :certificate_history, :posterior_rms_history, :message_change_history,
    )
        if !hasproperty(trace, name)
            push!(issues, "missing `$name`")
        elseif length(getproperty(trace, name)) != 6
            push!(issues, "$name has $(length(getproperty(trace, name))) entries")
        end
    end
    Dict{String,Any}(
        "passed" => isempty(issues),
        "issues" => issues,
        "attempt_id" => string(getproperty(trace, :attempt_id)),
        "source_attempt_id" => string(getproperty(trace, :source_attempt_id)),
        "status" => string(property_required(outcome, :status)),
    )
end

trace_value_matches(actual, expected) =
    actual isa Symbol && expected isa AbstractString ? string(actual) == expected :
    actual isa Tuple && expected isa AbstractVector ? collect(actual) == expected :
    actual == expected

function mechanism_gate(trace, plan, core, contract)
    issues = String[]
    required = contract["required_trace"]
    observed = Dict{String,Any}()
    for (name, expected) in required
        symbol = Symbol(name)
        if !hasproperty(trace, symbol)
            push!(issues, "missing mechanism field `$name`")
            continue
        end
        actual = getproperty(trace, symbol)
        observed[name] = actual isa Symbol ? string(actual) : actual
        trace_value_matches(actual, expected) || push!(issues,
            "$name=$(actual), expected $expected")
    end
    scrub_issues = String.(Base.invokelatest(
        getfield(core, :dynamic_scrub_issues), plan))
    append!(issues, scrub_issues)
    if hasproperty(trace, :decoder_audit)
        audit = trace.decoder_audit
        hasproperty(audit, :bp_calls) && audit.bp_calls == 0 || push!(issues,
            "external decoder audit is nonzero or malformed")
        if hasproperty(audit, :work)
            all(iszero, values(audit.work)) || push!(issues,
                "external decoder work audit is nonzero")
        else
            push!(issues, "external decoder work audit is absent")
        end
    else
        push!(issues, "external decoder audit is absent")
    end
    Dict{String,Any}(
        "passed" => isempty(issues),
        "issues" => issues,
        "dynamic_scrub_issues" => scrub_issues,
        "observed" => observed,
    )
end

function certificate_gate(outcome)
    syndrome = Int(property_required(outcome, :syndrome))
    known_bits_valid = Bool(property_required(outcome, :known_bits_valid))
    crc_raw = property_required(outcome, :crc_valid)
    crc_valid = crc_raw === true
    reported = Bool(property_required(outcome, :certificate_valid))
    recomputed = syndrome == 0 && known_bits_valid && crc_valid
    Dict{String,Any}(
        "passed" => reported,
        "internally_consistent" => reported == recomputed,
        "syndrome" => syndrome,
        "syndrome_valid" => syndrome == 0,
        "known_bits_valid" => known_bits_valid,
        "crc_valid" => crc_valid,
        "reported_certificate_valid" => reported,
        "recomputed_certificate_valid" => recomputed,
    )
end

function timing_record(measured)
    Dict{String,Any}(
        "end_to_end_seconds" => measured.time,
        "allocated_bytes" => measured.bytes,
        "allocation_count" => Base.gc_alloc_count(measured.gcstats),
        "gc_seconds" => measured.gctime,
        "compile_seconds" => measured.compile_time,
        "recompile_seconds" => measured.recompile_time,
    )
end

function input_record(spec, case)
    Dict{String,Any}(
        "case_id" => spec.case_id,
        "configuration" => spec.configuration,
        "pilot_id" => spec.pilot,
        "capture" => 1,
        "hydrophone" => 1,
        "snr_db" => 18.0,
        "frame" => 1,
        "snapshot" => case.actual.snapshot,
        "payload_seed" => case.actual.payload_seed,
        "noise_seed" => case.actual.noise_seed,
        "payload_bits" => spec.payload_bits,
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
        "all_input_hashes_checked_before_decode" => true,
        "reference_match" => true,
    )
end

function raw_artifact_receipt(directory, outcome, measured, waveform_unchanged)
    raw = joinpath(directory, "raw")
    outcome_path = joinpath(raw, "outcome.bin")
    trace_path = joinpath(raw, "trace.bin")
    payload_path = joinpath(raw, "payload.bin")
    timing_path = joinpath(raw, "timing.toml")
    save_serialized(outcome_path, outcome)
    save_serialized(trace_path, property_required(outcome, :trace))
    save_serialized(payload_path, property_required(outcome, :payload))
    timing = timing_record(measured)
    timing["waveform_unchanged"] = waveform_unchanged
    save_toml(timing_path, timing)
    artifacts = Dict(
        "outcome.bin" => sha_file(outcome_path),
        "trace.bin" => sha_file(trace_path),
        "payload.bin" => sha_file(payload_path),
        "timing.toml" => sha_file(timing_path),
    )
    receipt = Dict{String,Any}(
        "raw_output_durable_before_truth_scoring" => true,
        "waveform_unchanged" => waveform_unchanged,
        "artifact_sha256" => artifacts,
        "completed_utc" => string(now(UTC)),
    )
    save_toml(joinpath(raw, "completion.toml"), receipt)
    receipt
end

function case_artifact_hashes(directory)
    result = Dict{String,String}()
    for (root, _, names) in walkdir(directory)
        for name in names
            path = joinpath(root, name)
            relative = relpath(path, directory)
            relative == "completion.toml" && continue
            result[relative] = sha_file(path)
        end
    end
    result
end

function run_case(output, spec, expected, replay, paper, receiver_api,
                  capture_entry, capture, contract)
    final = joinpath(output, "cases", spec.pilot)
    staging = joinpath(output, ".staging-$(spec.pilot)-$(getpid())-$(time_ns())")
    ispath(final) && error("smoke case output already exists: $final")
    mkpath(staging)

    # Reconstruction and all reference comparisons finish before the receiver
    # is prepared or called.  An identity failure therefore cannot become a
    # decoder result.
    case = reconstruct_case(
        spec, expected, replay, paper, capture_entry, capture)
    save_toml(joinpath(staging, "input", "identity.toml"),
        input_record(spec, case))
    save_toml(joinpath(staging, "input", "reference_row.toml"), expected)
    save_serialized(joinpath(staging, "input", "corrected_samples.bin"),
        case.waveform)
    save_serialized(joinpath(staging, "input", "lfm_trace.bin"),
        case.diagnostics)

    GC.gc(true)
    plan_measured = @timed Base.invokelatest(receiver_api.prepare,
        deepcopy(case.receiver), spec.payload_bits,
        case.settings.fc, case.settings.fs)
    plan = plan_measured.value
    plan === nothing && error("receiver preparation returned nothing")
    plan_record = timing_record(plan_measured)
    plan_record["plan_type"] = string(typeof(plan))
    plan_record["payload_bits"] = spec.payload_bits
    plan_record["fixed_coordinates"] = count(plan.physical.fixed)
    plan_record["active_observations"] = length(plan.physical.observations)
    plan_record["checks"] = length(plan.code.check_vars)
    plan_record["edges"] = sum(length, plan.code.check_vars; init=0)
    save_toml(joinpath(staging, "plan.toml"), plan_record)

    before = copy(case.waveform)
    GC.gc(true)
    measured = @timed Base.invokelatest(receiver_api.decode,
        plan, case.waveform; time_limit=TIME_LIMIT_SECONDS, observer=nothing)
    outcome = measured.value
    waveform_unchanged = case.waveform == before

    # This fsync-completed receipt precedes the first payload/truth comparison.
    raw_receipt = raw_artifact_receipt(
        staging, outcome, measured, waveform_unchanged)

    trace = property_required(outcome, :trace)
    numerical = numerical_gate(outcome, spec.payload_bits)
    trace_result = trace_gate(outcome, trace, spec)
    mechanism = mechanism_gate(trace, plan, receiver_api.core, contract)
    certificate = certificate_gate(outcome)
    waveform_unchanged || push!(mechanism["issues"],
        "receiver changed authenticated corrected samples")
    mechanism["passed"] = isempty(mechanism["issues"])
    save_toml(joinpath(staging, "gates", "numerical.toml"), numerical)
    save_toml(joinpath(staging, "gates", "trace.toml"), trace_result)
    save_toml(joinpath(staging, "gates", "mechanism.toml"), mechanism)
    save_toml(joinpath(staging, "gates", "certificate.toml"), certificate)

    # Payload truth is serialized and opened for comparison only after every
    # raw decoder artifact above has a durable completion receipt.
    truth_path = joinpath(staging, "scoring", "transmitted_bits.bin")
    save_serialized(truth_path, case.bits)
    payload = BitVector(property_required(outcome, :payload))
    payload_returned = length(payload) == spec.payload_bits
    errors = payload_returned ? count(payload .!= case.bits) : -1
    ber_eligible = numerical["passed"] && trace_result["passed"] &&
        mechanism["passed"] && payload_returned
    ber = Dict{String,Any}(
        "passed" => ber_eligible,
        "ber_eligible" => ber_eligible,
        "payload_returned" => payload_returned,
        "payload_errors" => errors,
        "decoded_bits" => payload_returned ? spec.payload_bits : 0,
        "payload_ber" => payload_returned ? errors / spec.payload_bits : -1.0,
        "payload_exact" => payload_returned && errors == 0,
        "certificate_used_as_ber_filter" => false,
        "truth_sha256" => sha_bits(case.bits),
        "raw_completion_sha256" =>
            sha_file(joinpath(staging, "raw", "completion.toml")),
        "raw_output_was_durable_before_truth_scoring" =>
            raw_receipt["raw_output_durable_before_truth_scoring"],
    )
    save_toml(joinpath(staging, "gates", "ber.toml"), ber)

    prelaunch_passed = numerical["passed"] && trace_result["passed"] &&
        mechanism["passed"] && certificate["internally_consistent"] &&
        ber["ber_eligible"]
    completion = Dict{String,Any}(
        "case_id" => spec.case_id,
        "configuration" => spec.configuration,
        "identity_passed" => true,
        "numerical_gate_passed" => numerical["passed"],
        "trace_gate_passed" => trace_result["passed"],
        "mechanism_gate_passed" => mechanism["passed"],
        "certificate_valid" => certificate["passed"],
        "certificate_internally_consistent" =>
            certificate["internally_consistent"],
        "ber_eligible" => ber["ber_eligible"],
        "prelaunch_passed" => prelaunch_passed,
        "artifact_sha256" => case_artifact_hashes(staging),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(staging, "completion.toml"), completion)
    mkpath(dirname(final))
    mv(staging, final)
    completion
end

function main(args=ARGS)
    options = parse_arguments(args)
    ispath(options.out) && error("refusing to replace existing output: $(options.out)")
    VERSION == v"1.12.6" || error("smoke runner requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("smoke runner requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    sha_file(FROZEN_LOCK) == FROZEN_LOCK_SHA256 || error("frozen lock changed")
    sha_file(REFERENCE_INDEX) == REFERENCE_INDEX_SHA256 || error(
        "reference index changed")
    entries = lock_entries()
    verify_frozen(entries)
    reference = load_reference_rows()
    files = source_files()
    before_hashes = source_hashes(files)
    contract = TOML.parsefile(TRACE_CONTRACT)

    mkpath(options.out)
    save_toml(joinpath(options.out, "prelaunch_manifest.toml"), Dict(
        "attempt_id" => ATTEMPT_ID,
        "kind" => "three-layout authenticated smoke; not a BER campaign",
        "scientific_cases" => 3,
        "case_ids" => [case.case_id for case in SMOKE_CASES],
        "capture" => 1,
        "hydrophone" => 1,
        "snr_db" => 18.0,
        "frame" => 1,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "frozen_lock_sha256" => FROZEN_LOCK_SHA256,
        "cpu_affinity" => cpu_affinity(),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "fftw_threads" => FFTW.get_num_threads(),
        "source_hashes_before" => before_hashes,
        "started_utc" => string(now(UTC)),
    ))

    failure = ""
    completions = Dict{String,Any}[]
    try
        replay = load_replay()
        paper = load_paper_support()
        receiver_api = load_receiver()
        selected_capture = Base.invokelatest(
            getfield, replay, :selected_capture)
        capture_entry = Base.invokelatest(
            selected_capture, DATA_ROOT, 1, paper.support)
        capture_entry.sha256 == CAPTURE_SHA256 || error("Red-1 capture changed")
        capture_data = Base.invokelatest(
            Base.invokelatest(getfield, paper.support, :capture_data),
            capture_entry.path)
        capture = Base.invokelatest(
            Base.invokelatest(getfield, paper.support, :capture_from_dict),
            capture_data; receiver=1, name="red_1")
        for spec in SMOKE_CASES
            completion = Base.invokelatest(run_case, options.out, spec,
                reference[spec.case_id], replay, paper, receiver_api,
                capture_entry, capture, contract)
            push!(completions, completion)
            prelaunch = completion["prelaunch_passed"]
            certificate = completion["certificate_valid"]
            eligible = completion["ber_eligible"]
            println("smoke case=$(spec.case_id) prelaunch=$prelaunch " *
                "certificate=$certificate ber_eligible=$eligible")
            flush(stdout)
        end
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
    passed = isempty(failure) && length(completions) == 3 &&
        all(record -> Bool(record["prelaunch_passed"]), completions) &&
        source_unchanged && frozen_unchanged
    summary = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "status" => passed ? "passed" : "failed",
        "failure" => failure,
        "cases_requested" => 3,
        "cases_completed" => length(completions),
        "all_input_identities_passed" => length(completions) == 3 &&
            all(record -> Bool(record["identity_passed"]), completions),
        "all_trace_gates_passed" => length(completions) == 3 &&
            all(record -> Bool(record["trace_gate_passed"]), completions),
        "all_mechanism_gates_passed" => length(completions) == 3 &&
            all(record -> Bool(record["mechanism_gate_passed"]), completions),
        "all_ber_outputs_eligible" => length(completions) == 3 &&
            all(record -> Bool(record["ber_eligible"]), completions),
        "certificate_valid_by_case" => Dict(
            record["case_id"] => record["certificate_valid"] for record in completions),
        "source_unchanged" => source_unchanged,
        "frozen_source_unchanged" => frozen_unchanged,
        "source_hashes_after" => after_hashes,
        "full_campaign_launched" => false,
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(options.out, "summary.toml"), summary)
    isempty(failure) || error(failure)
    passed || error("three-layout authenticated smoke failed; see $(options.out)")
    println("three-layout authenticated smoke passed: $(options.out)")
    0
end

end # module RunThreeLayoutAuthenticatedSmoke

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunThreeLayoutAuthenticatedSmoke.main())
end
