#!/usr/bin/env julia

module RunPhysicalBasisGaussianSPP15Xfer

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML
using JadeJcade

const ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001"
const RECEIVER_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-SPEED-002"
const SOURCE_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-001"
const CASE_ID = "p15-snr10-red1-h1-f36"
const REQUESTED_SWEEPS = 80
const TIME_LIMIT_SECONDS = 120.0
const PAYLOAD_BITS = 1004
const PACKAGE_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const RUNTIME_ROOT = joinpath(PACKAGE_ROOT, "runtime")
const EXPERIMENT = @__DIR__
const A2_ROOT = joinpath(PACKAGE_ROOT, "runs",
    "r3-rebecca-droot-single-sweep-approx-red-curve-001-a2")
const FROZEN_ROOT = joinpath(A2_ROOT, "frozen")
const FROZEN_RUNTIME = joinpath(FROZEN_ROOT, "runtime")
const FROZEN_SONIQUE = joinpath(FROZEN_ROOT, "sonique")
const FROZEN_ENVIRONMENT = joinpath(FROZEN_ROOT, "environment")
const FROZEN_LOCK = joinpath(A2_ROOT, "frozen_sha256.csv")
const REFERENCE_INDEX = joinpath(FROZEN_ROOT, "evidence", "reference_index.csv")
const CONFIG_RELATIVE = joinpath("sonique", "research", "jade", "experiments",
    "two_lfm", "configs", "n1024-p15.toml")
const DATA_ROOT = "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data"

const FROZEN_LOCK_SHA256 =
    "dd95f5b6aefc0714276d89777e7162decf6774e0fa408ab5e29140821efa303d"
const REFERENCE_INDEX_SHA256 =
    "535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19"
const CONFIG_SHA256 =
    "b9723183717cf0de4fb0ea54b9b3c2318fcdc87c9fd00072534e031e2dc995ef"
const GRAPH_SHA256 =
    "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const CAPTURE_SHA256 =
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const PAYLOAD_SHA256 =
    "1d5555f0c3ae4fdff03aa7b46524c182302ebc688a3412d9995ecd556146022e"
const TRANSMITTED_SHA256 =
    "af55ef11a987505b5feac2344ad5a51ea3683152c769fe0a9b1f28e39c5bd00c"
const REPLAYED_SHA256 =
    "e8809ef2cc0c39a2f0d7978feaf1d6bc764c533dc338c30688edee4fd83fb10d"
const NOISE_SHA256 =
    "750be92890b27c92c6740cae3d45aac6c8985a132c0cda5e33d21d2e0f87d282"
const RECEIVED_SHA256 =
    "240fefc4af653e4feaab45f016d43cae1e9f7018ee3837adb1febc3050655a42"
const CORRECTED_SHA256 =
    "4308b0010089797c3badfb0e880e3a9b675fa4d53edbd2440fa70f638389b1e8"
const EXPECTED_SNAPSHOT = 3415
const EXPECTED_PAYLOAD_SEED = 100040
const EXPECTED_NOISE_SEED = 10101040

const SPEED_CORE_SHA256 =
    "b703db0f9e4c2a7b3c4bb74b38464286f1b2c303b92f96a411d630068100c10b"
const SPEED_WRAPPER_SHA256 =
    "a5397d9b9b8b9bad7400a24469e54bafe079bfb5df8f72f67c3e9c96758c0c88"
const REFERENCE_CORE_SHA256 =
    "d59256492c9672fdf6fc2a7cc3eeae4931d2a58c9fd5287ffb45411629a1b9b0"
const FIXED_PATH_SHA256 =
    "585676077e55e6c29c3c31208b6066860dc33754491fc503e808c3c6b5e4655b"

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

function sha_array(values::AbstractArray)
    if eltype(values) <: Union{Float64,ComplexF64,Int,Int64}
        return bytes2hex(SHA.sha256(reinterpret(UInt8, vec(values))))
    end
    bytes2hex(SHA.sha256(UInt8.(vec(values))))
end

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
    values = Dict("out" => "", "contention" => "true")
    iseven(length(args)) || error("arguments must be --key value pairs")
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected option name")
        key = args[index][3:end]
        haskey(values, key) || error("unsupported option --$key")
        values[key] = args[index + 1]
    end
    isempty(values["out"]) && error("--out is required")
    contention = lowercase(values["contention"]) in ("true", "yes", "1")
    (; out=abspath(values["out"]), contention)
end

function lock_entries(path=FROZEN_LOCK)
    lines = readlines(path)
    !isempty(lines) && first(lines) == "sha256,bytes,relative_path" ||
        error("invalid frozen lock header")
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

function target_reference(path=REFERENCE_INDEX)
    found = Dict{String,String}[]
    open(path, "r") do io
        eof(io) && error("empty reference index")
        header = String.(split(readline(io), ','))
        length(unique(header)) == length(header) || error("duplicate reference columns")
        for line in eachline(io)
            startswith(line, CASE_ID * ",") || continue
            fields = String.(split(line, ','; keepempty=true))
            length(fields) == length(header) || error("malformed target reference row")
            push!(found, Dict(header[index] => fields[index] for index in eachindex(header)))
        end
    end
    length(found) == 1 || error("expected one target reference row, found $(length(found))")
    only(found)
end

function local_source_files()
    files = [
        joinpath(RUNTIME_ROOT, "Project.toml"),
        joinpath(RUNTIME_ROOT, "Manifest.toml"),
        joinpath(PACKAGE_ROOT, "vendor", "JunaCore", "src", "FixedPathChannel.jl"),
        joinpath(RUNTIME_ROOT, "experiments", "rebecca_physical_basis_gaussian_sp_001",
                 "physical_basis_gaussian_sp.jl"),
        joinpath(RUNTIME_ROOT, "experiments", "rebecca_physical_basis_gaussian_sp_speed_002",
                 "physical_basis_gaussian_sp_speed.jl"),
        joinpath(RUNTIME_ROOT, "experiments", "rebecca_physical_basis_gaussian_sp_speed_002",
                 "receiver_extension.jl"),
        joinpath(EXPERIMENT, "EXPERIMENT_CARD.md"),
        joinpath(EXPERIMENT, "run_p15_xfer.jl"),
        joinpath(EXPERIMENT, "test_p15_xfer.jl"),
    ]
    all(isfile, files) || error("local source closure is incomplete")
    sort!(files)
end

source_hashes(files) = Dict(relpath(path, PACKAGE_ROOT) => sha_file(path) for path in files)

function verify_receiver_source_hashes()
    sha_file(joinpath(RUNTIME_ROOT, "experiments",
        "rebecca_physical_basis_gaussian_sp_speed_002",
        "physical_basis_gaussian_sp_speed.jl")) == SPEED_CORE_SHA256 ||
        error("speed core changed")
    sha_file(joinpath(RUNTIME_ROOT, "experiments",
        "rebecca_physical_basis_gaussian_sp_speed_002",
        "receiver_extension.jl")) == SPEED_WRAPPER_SHA256 ||
        error("speed wrapper changed")
    sha_file(joinpath(RUNTIME_ROOT, "experiments",
        "rebecca_physical_basis_gaussian_sp_001",
        "physical_basis_gaussian_sp.jl")) == REFERENCE_CORE_SHA256 ||
        error("reference core changed")
    sha_file(joinpath(PACKAGE_ROOT, "vendor", "JunaCore", "src",
        "FixedPathChannel.jl")) == FIXED_PATH_SHA256 || error("fixed-path source changed")
    true
end

function copy_checked(source, destination)
    isfile(source) || error("missing source: $source")
    mkpath(dirname(destination))
    cp(source, destination; force=false)
    sha_file(source) == sha_file(destination) || error("archived copy changed: $source")
end

function archive_sources(output, local_files, entries)
    current = joinpath(output, "source", "current")
    for source in local_files
        relative = relpath(source, PACKAGE_ROOT)
        startswith(relative, "..") && error("local source outside package root")
        copy_checked(source, joinpath(current, relative))
    end
    frozen = joinpath(output, "source", "frozen")
    for entry in entries
        copy_checked(joinpath(FROZEN_ROOT, entry.relative_path),
                     joinpath(frozen, entry.relative_path))
    end
    copy_checked(FROZEN_LOCK, joinpath(output, "source", "frozen_sha256.csv"))
    (; current, frozen)
end

function load_receiver(current_archive)
    container = Module(:PhysicalBasisGaussianSPP15FrozenReceiver)
    Base.include(container, joinpath(current_archive, "runtime", "experiments",
        "rebecca_physical_basis_gaussian_sp_speed_002", "receiver_extension.jl"))
    Base.invokelatest(getfield, container, :PhysicalBasisGaussianSPSpeedReceiver)
end

function load_replay(frozen_archive)
    replay = Module(:PhysicalBasisGaussianSPP15FrozenReplay)
    Core.eval(replay, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    withenv((key => value for (key, value) in CORAL_ENV)...) do
        Base.include(replay, joinpath(frozen_archive, "runtime", "experiments",
            "jade_red12", "run_paper_graph.jl"))
    end
    replay
end

function load_paper_support(frozen_archive)
    container = Module(:PhysicalBasisGaussianSPP15FrozenSonique)
    Core.eval(container, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    Base.include(container, joinpath(frozen_archive, "sonique", "research", "jade",
        "experiments", "two_lfm", "run.jl"))
    campaign = Base.invokelatest(getfield, container, :TwoLFMCampaign)
    (; campaign, support=Base.invokelatest(getfield, campaign, :R),
       lfm=Base.invokelatest(getfield, campaign, :TwoLFM))
end

function compare_reference(actual, expected)
    for (name, value) in pairs(actual)
        string(value) == expected[String(name)] || error(
            "physical identity mismatch for $name: $(value) != $(expected[String(name)])")
    end
    true
end

function generate_case(replay, paper, frozen_archive, expected)
    support, lfm = paper.support, paper.lfm
    config = joinpath(frozen_archive, CONFIG_RELATIVE)
    sha_file(config) == CONFIG_SHA256 || error("p15 configuration changed")
    settings = support.read_configuration(config)
    replay.check_geometry(settings)
    settings.nbits == PAYLOAD_BITS || error("p15 payload length changed")
    settings.seed == 4 && settings.fc == 25000.0 && settings.fs == 9600.0 ||
        error("p15 modem settings changed")
    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    graph = replay.paper_graph_evidence(code)
    graph.parity_sha256 == GRAPH_SHA256 || error("paper graph changed")
    graph.n == 10200 && graph.k == 2550 && graph.npc == 14 ||
        error("paper graph dimensions changed")
    base_modem = receivers.jade
    receiver = replay.JadeJcade.Jade.Modulation(;
        replay.receiver_options(settings.modem)...)
    receiver.code = code
    receiver.mode === :joint_cz && receiver.ldpc_scope === :frame && !receiver.sync ||
        error("physical receiver geometry changed")
    receiver.decoder_feedback_adapter === nothing ||
        error("physical receiver unexpectedly has a feedback adapter")
    layouts = replay.JadeJcade.ReceiverCore._frame_layouts(receiver, settings.fs)
    length(layouts) == 5 && all(length(layout.pilot_idx) == 153 for layout in layouts) &&
        sum(length(layout.pilot_idx) for layout in layouts) == 765 ||
        error("p15 pilot geometry changed")

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = replay.acquisition_guard(base_modem, settings, lfm)
    capture_entry = replay.selected_capture(DATA_ROOT, 1, support)
    capture_entry.sha256 == CAPTURE_SHA256 || error("Red-1 capture changed")
    capture_data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(capture_data; receiver=1, name="red_1")
    warm_payload = replay.JadeJcade.modulate(base_modem, falses(settings.nbits),
        settings.fc, settings.fs)
    warm_tx = lfm.wrap(warm_payload, geometry)
    channel_samples = length(support.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    snapshot = schedule.starts[36]
    payload_seed = replay.gate_payload_seed(settings.seed, 1, 36)
    noise_seed = replay.gate_noise_seed(settings.seed, 1, 1, 36)
    snapshot == EXPECTED_SNAPSHOT || error("frame snapshot changed")
    payload_seed == EXPECTED_PAYLOAD_SEED || error("payload seed changed")
    noise_seed == EXPECTED_NOISE_SEED || error("noise seed changed")
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = replay.JadeJcade.modulate(base_modem, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, geometry)
    channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
    guarded = support.apply_capture(capture, channel_input; snapshot)
    replayed = support.modem_output(guarded, capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 || error("invalid replay power")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise_power = reference_power / 10.0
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
    compare_reference(actual, expected)
    actual.payload_sha256 == PAYLOAD_SHA256 || error("payload hash changed")
    actual.transmitted_sha256 == TRANSMITTED_SHA256 || error("transmitted hash changed")
    actual.replayed_sha256 == REPLAYED_SHA256 || error("replay hash changed")
    actual.noise_sha256 == NOISE_SHA256 || error("noise hash changed")
    actual.received_sha256 == RECEIVED_SHA256 || error("received hash changed")
    actual.corrected_sha256 == CORRECTED_SHA256 || error("corrected hash changed")
    (; settings, receiver, bits=BitVector(bits), waveform=ComplexF64.(acquired.waveform),
       diagnostics=acquired.diagnostics, graph, actual, reference_power, noise_power)
end

function validate_outcome(outcome)
    outcome.usable_output && outcome.numerical_valid || error("receiver returned nonfinite output")
    length(outcome.payload) == PAYLOAD_BITS || error("receiver payload length changed")
    trace = outcome.trace
    trace.attempt_id == RECEIVER_ATTEMPT_ID || error("receiver attempt identity changed")
    trace.source_attempt_id == SOURCE_ATTEMPT_ID || error("source attempt identity changed")
    trace.update_operator === :physical_basis_gaussian_sum_product_heap_optimized ||
        error("wrapper update operator changed")
    trace.core_update_operator === :gaussian_moment_update_then_exact_sum_product ||
        error("core update operator changed")
    trace.formulation === :binary_sum_product_full_covariance_gaussian_physical_channel ||
        error("receiver formulation changed")
    trace.implementation === :preallocated_heap_workspace ||
        error("receiver implementation identity changed")
    trace.check_rule === :sum_product || error("check rule changed")
    trace.channel_representation ===
        :shared_proper_complex_gaussian_natural_parameters ||
        error("channel representation changed")
    trace.channel_parameter_count == 12 && trace.delay_count == 4 &&
        trace.doppler_count == 3 && trace.channel_precision_shape == (12, 12) ||
        error("physical channel representation changed")
    trace.delays_samples == repeat([0.0, 2.5, 7.0, 10.0]; inner=3) ||
        error("expanded delay grid changed")
    trace.dopplers_bins == repeat([-0.5, 0.0, 0.5]; outer=4) ||
        error("expanded Doppler grid changed")
    trace.no_external_decoder && trace.no_decoder_derivative &&
        trace.no_fallback_output || error("receiver audit boundary changed")
    trace.truth_dependent_selection === false || error("truth-dependent selection occurred")
    trace.cfo_selection == "pilot score before optimization; no decoder-based selection" ||
        error("residual-frequency selection rule changed")
    !isempty(trace.acquisition_candidates) &&
        count(candidate -> candidate.selected, trace.acquisition_candidates) == 1 &&
        all(candidate -> isfinite(candidate.cfo_subcarriers) &&
                         isfinite(candidate.pilot_score),
            trace.acquisition_candidates) ||
        error("pilot-only residual-frequency selection trace changed")
    trace.no_point_channel_gradient && trace.no_cccp_or_droot &&
        trace.no_decoder_fallback || error("core mechanism boundary changed")
    audit = trace.audit
    audit.requested_sweeps == REQUESTED_SWEEPS || error("sweep budget changed")
    0 < audit.sum_product_sweeps <= REQUESTED_SWEEPS || error("invalid sweep count")
    audit.gaussian_channel_updates == audit.sum_product_sweeps ||
        error("Gaussian/sum-product schedule changed")
    audit.message_state_initializations == 1 && audit.message_state_resets == 0 ||
        error("persistent-message initialization changed")
    audit.normalized_minsum_calls == 0 && audit.decoder_fallback_calls == 0 &&
        audit.decoder_entrypoint_calls == 0 || error("forbidden decoder work occurred")
    audit.point_channel_updates == 0 && audit.channel_gradient_steps == 0 &&
        audit.cccp_updates == 0 && audit.droot_updates == 0 ||
        error("forbidden point-channel or REBECCA update occurred")
    sweeps = audit.sum_product_sweeps
    trace.iterations == sweeps || error("trace iteration count changed")
    trace.status === outcome.status || error("trace/wrapper status disagreement")
    trace.valid == outcome.certificate_valid ||
        error("trace/wrapper certificate disagreement")
    audit.parity_check_to_variable_message_updates == 43350 * sweeps &&
        audit.parity_variable_to_check_message_updates == 43350 * sweeps ||
        error("Tanner-edge work count changed")
    audit.observation_factor_updates == 5100 * sweeps ||
        error("observation-factor work count changed")
    audit.covariance_aware_llr_evaluations == 61120 * sweeps ||
        error("conditional-likelihood work count changed")
    trace.decoder_audit.bp_calls == 0 && all(iszero, values(trace.decoder_audit.work)) ||
        error("external decoder audit is nonzero")
    histories = (
        trace.syndrome_history, trace.known_bits_history, trace.crc_history,
        trace.posterior_rms_history, trace.message_change_history,
        trace.precision_change_history, trace.information_change_history,
        trace.covariance_trace_history, trace.covariance_offdiagonal_history,
    )
    all(length(history) == sweeps for history in histories) ||
        error("per-sweep history length changed")
    last(trace.syndrome_history) == outcome.syndrome ||
        error("terminal syndrome history disagrees")
    last(trace.known_bits_history) == outcome.known_bits_valid ||
        error("terminal known-bit history disagrees")
    last(trace.crc_history) == outcome.crc_valid ||
        error("terminal CRC history disagrees")
    for history in (trace.posterior_rms_history, trace.message_change_history,
                    trace.precision_change_history, trace.information_change_history,
                    trace.covariance_trace_history,
                    trace.covariance_offdiagonal_history)
        all(isfinite, history) || error("nonfinite per-sweep diagnostic")
    end
    true
end

function validate_materialized_problem(problem)
    length(problem.fixed) == 10200 && length(problem.fixed_bits) == 10200 ||
        error("p15 fixed-bit vectors changed")
    count(problem.fixed) == 1530 || error("p15 fixed-bit count changed")
    length(problem.observations) == 5100 || error("observation count changed")
    size(problem.basis.atoms) == (12, 3, 5100) || error("physical basis shape changed")
    length(problem.code.check_vars) == 7650 || error("parity-check count changed")
    sum(length, problem.code.check_vars; init=0) == 43350 ||
        error("Tanner-edge count changed")
    true
end

function message_snapshot(messages)
    (; lch=copy(messages.lch), posterior=copy(messages.posterior),
       bits=BitVector(messages.bits), q=copy(messages.q.data),
       q_offsets=copy(messages.q.offsets), r=copy(messages.r.data),
       r_offsets=copy(messages.r.offsets),
       check_buffer=copy(messages.check_buffer), syndrome=messages.syndrome,
       sweeps=messages.sweeps, rebases=messages.rebases)
end

function output_snapshot(outcome)
    (; payload=BitVector(outcome.payload), messages=message_snapshot(outcome.messages),
       posterior=copy(outcome.posterior), channel_mean=copy(outcome.channel_mean),
       channel_covariance=copy(outcome.channel_covariance), status=outcome.status,
       syndrome=outcome.syndrome, known_bits_valid=outcome.known_bits_valid,
       crc_valid=outcome.crc_valid, certificate_valid=outcome.certificate_valid,
       numerical_valid=outcome.numerical_valid, trace=outcome.trace)
end

function state_hashes(outcome)
    Dict(
        "payload_sha256" => sha_bits(outcome.payload),
        "posterior_sha256" => sha_array(outcome.posterior),
        "q_sha256" => sha_array(outcome.messages.q.data),
        "r_sha256" => sha_array(outcome.messages.r.data),
        "channel_mean_sha256" => sha_array(outcome.channel_mean),
        "channel_covariance_sha256" => sha_array(outcome.channel_covariance),
        "basis_sha256" => outcome.trace.basis_sha256,
        "status" => String(outcome.status),
        "syndrome" => outcome.syndrome,
        "known_bits_valid" => outcome.known_bits_valid,
        "crc_valid" => outcome.crc_valid,
        "certificate_valid" => outcome.certificate_valid,
        "completed_sweeps" => outcome.trace.audit.sum_product_sweeps,
    )
end

function raw_timing_record(measured, outcome)
    solve_seconds = if hasproperty(outcome, :trace) &&
                       hasproperty(outcome.trace, :solve_seconds)
        try
            Float64(outcome.trace.solve_seconds)
        catch
            -1.0
        end
    else
        -1.0
    end
    Dict{String,Any}(
        "end_to_end_seconds" => measured.time,
        "solve_seconds" => solve_seconds,
        "allocated_bytes" => measured.bytes,
        "allocation_count" => Base.gc_alloc_count(measured.gcstats),
        "gc_seconds" => measured.gctime,
        "gc_allocd" => measured.gcstats.allocd,
        "gc_malloc" => measured.gcstats.malloc,
        "gc_realloc" => measured.gcstats.realloc,
        "gc_poolalloc" => measured.gcstats.poolalloc,
        "gc_bigalloc" => measured.gcstats.bigalloc,
        "gc_freecall" => measured.gcstats.freecall,
        "gc_total_time_ns" => measured.gcstats.total_time,
        "gc_pause_count" => measured.gcstats.pause,
        "gc_full_sweep_count" => measured.gcstats.full_sweep,
        "compile_seconds" => measured.compile_time,
        "recompile_seconds" => measured.recompile_time,
        "lock_conflicts" => measured.lock_conflicts,
        "timed_full_candidate_calls" => 1,
        "untimed_full_warmups" => 1,
    )
end

"""Persist the unvalidated measured return before any scientific gate or truth use."""
function persist_raw_measured(output, outcome, measured)
    state_path = joinpath(output, "measured", "raw_state.bin")
    trace_path = joinpath(output, "measured", "raw_trace.bin")
    payload_path = joinpath(output, "measured", "raw_payload.bin")
    timing_path = joinpath(output, "measured", "raw_timing.toml")
    save_serialized(state_path, outcome)
    save_serialized(trace_path,
        hasproperty(outcome, :trace) ? outcome.trace : nothing)
    save_serialized(payload_path,
        hasproperty(outcome, :payload) ? outcome.payload : nothing)
    timing = raw_timing_record(measured, outcome)
    save_toml(timing_path, timing)
    artifacts = Dict(
        "raw_state_sha256" => sha_file(state_path),
        "raw_trace_sha256" => sha_file(trace_path),
        "raw_payload_artifact_sha256" => sha_file(payload_path),
        "raw_timing_sha256" => sha_file(timing_path),
    )
    (; timing, artifacts, state_path, trace_path, payload_path, timing_path)
end

function parse_cpu_list(text)
    result = Int[]
    for part in split(strip(text), ',')
        isempty(part) && continue
        if occursin('-', part)
            bounds = split(part, '-'; limit=2)
            length(bounds) == 2 || error("invalid CPU range: $part")
            append!(result, parse(Int, bounds[1]):parse(Int, bounds[2]))
        else
            push!(result, parse(Int, part))
        end
    end
    sort!(unique!(result))
end

function cpu_topology(affinity=cpu_affinity();
                      sys_cpu_root="/sys/devices/system/cpu")
    occursin(r"^\d+$", affinity) || error("runner must be pinned to one logical CPU")
    cpu = parse(Int, affinity)
    topology_root = joinpath(sys_cpu_root, "cpu$cpu", "topology")
    paths = Dict(
        "core_id" => joinpath(topology_root, "core_id"),
        "package_id" => joinpath(topology_root, "physical_package_id"),
        "thread_siblings_list" => joinpath(topology_root, "thread_siblings_list"),
    )
    all(isfile(path) for path in Base.values(paths)) ||
        error("CPU topology files are unavailable for CPU $cpu")
    core_id = parse(Int, strip(read(paths["core_id"], String)))
    package_id = parse(Int, strip(read(paths["package_id"], String)))
    siblings_text = strip(read(paths["thread_siblings_list"], String))
    sibling_cpus = parse_cpu_list(siblings_text)
    cpu in sibling_cpus || error("allowed CPU is absent from its sibling list")
    (; allowed_cpu=cpu, cpus_allowed_list=affinity, core_id, package_id,
       thread_siblings_list=siblings_text, sibling_cpus)
end

function process_snapshot(output, topology)
    text = read(`ps -eo pid,ppid,psr,stat,etimes,comm,args --sort=pid`, String)
    path = joinpath(output, "process_snapshot.txt")
    open(path, "w") do io
        write(io, text)
        sync_io(io)
    end
    competitors = String[]
    physical_core_competitors = String[]
    physical_core_competing_pids = Int[]
    self = string(getpid())
    for line in split(text, '\n')
        stripped = strip(line)
        isempty(stripped) && continue
        fields = split(stripped; limit=7)
        isempty(fields) && continue
        fields[1] == self && continue
        if occursin(r"(?i)(julia|cajode|rebecca|jade)", stripped)
            push!(competitors, stripped)
        end
        length(fields) >= 3 || continue
        pid = tryparse(Int, fields[1])
        ppid = tryparse(Int, fields[2])
        psr = tryparse(Int, fields[3])
        ppid == getpid() && continue # Exclude the `ps` child making this receipt.
        if pid !== nothing && psr !== nothing && psr in topology.sibling_cpus
            push!(physical_core_competitors, stripped)
            push!(physical_core_competing_pids, pid)
        end
    end
    (; path, sha256=sha_file(path), competitors, physical_core_competitors,
       physical_core_competing_pids=sort!(unique!(physical_core_competing_pids)))
end

function cpu_affinity()
    line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
                       readlines("/proc/self/status")))
    strip(split(line, ':'; limit=2)[2])
end

function artifact_hashes(output)
    result = Dict{String,String}()
    for (directory, _, files) in walkdir(output), name in sort(files)
        relative = relpath(joinpath(directory, name), output)
        relative == "completion.toml" && continue
        result[relative] = sha_file(joinpath(directory, name))
    end
    result
end

function require_environment()
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    for name in ("JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
                 "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
                 "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS",
                 "FFTW_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must be 1")
    end
    get(ENV, "OMP_DYNAMIC", "") == "FALSE" || error("OMP_DYNAMIC must be FALSE")
    get(ENV, "MKL_DYNAMIC", "") == "FALSE" || error("MKL_DYNAMIC must be FALSE")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    realpath(dirname(Base.active_project())) == realpath(FROZEN_ENVIRONMENT) ||
        error("runner must use the frozen A2 environment")
    realpath(pathof(JadeJcade)) == realpath(joinpath(FROZEN_RUNTIME, "src", "JadeJcade.jl")) ||
        error("JadeJcade was not loaded from the frozen runtime")
    cpu_topology()
end

function main(args=ARGS)
    options = parse_arguments(args)
    topology = require_environment()
    ispath(options.out) && error("refusing to replace existing output: $(options.out)")
    sha_file(FROZEN_LOCK) == FROZEN_LOCK_SHA256 || error("frozen lock changed")
    sha_file(REFERENCE_INDEX) == REFERENCE_INDEX_SHA256 || error("reference index changed")
    verify_receiver_source_hashes()
    entries = lock_entries()
    verify_frozen(entries)
    expected = target_reference()
    expected["configuration"] == "n1024-p15" && expected["pilot_id"] == "p15" &&
        expected["capture"] == "1" && expected["hydrophone"] == "1" &&
        expected["snr_db"] == "10.0" && expected["frame"] == "36" &&
        expected["payload_bits"] == string(PAYLOAD_BITS) ||
        error("target reference coordinates changed")
    local_files = local_source_files()
    before_hashes = source_hashes(local_files)
    mkpath(options.out)
    started = now(UTC)
    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()
    try
        archives = archive_sources(options.out, local_files, entries)
        replay = load_replay(archives.frozen)
        paper = load_paper_support(archives.frozen)
        receiver_module = load_receiver(archives.current)
        decoder = Base.invokelatest(getfield, receiver_module,
            :decode_physical_basis_gaussian_sp_speed)
        core = Base.invokelatest(getfield, receiver_module, :PB)
        option_type = Base.invokelatest(getfield, core, :Options)
        receiver_options = Base.invokelatest(option_type; iterations=REQUESTED_SWEEPS)
        case = Base.invokelatest(generate_case, replay, paper, archives.frozen, expected)
        save_serialized(joinpath(options.out, "input", "acquired_samples.bin"),
                        case.waveform)
        save_serialized(joinpath(options.out, "input", "lfm_trace.bin"),
                        case.diagnostics)
        save_toml(joinpath(options.out, "input", "identity.toml"), Dict(
            "case_id" => CASE_ID,
            "configuration" => "n1024-p15",
            "capture" => 1,
            "hydrophone" => 1,
            "snr_db" => 10.0,
            "frame" => 36,
            "payload_bits" => PAYLOAD_BITS,
            "snapshot" => case.actual.snapshot,
            "payload_seed" => case.actual.payload_seed,
            "noise_seed" => case.actual.noise_seed,
            "reference_power" => case.reference_power,
            "noise_power" => case.noise_power,
            "graph_sha256" => case.graph.parity_sha256,
            "capture_sha256" => case.actual.capture_sha256,
            "payload_sha256" => case.actual.payload_sha256,
            "transmitted_sha256" => case.actual.transmitted_sha256,
            "replayed_sha256" => case.actual.replayed_sha256,
            "noise_sha256" => case.actual.noise_sha256,
            "received_sha256" => case.actual.received_sha256,
            "corrected_sha256" => case.actual.corrected_sha256,
            "reference_match" => true,
        ))

        warm_problem = Ref{Any}(nothing)
        warm_observer = function(stage, data)
            stage === :solved && (warm_problem[] = data.problem)
            nothing
        end
        before = copy(case.waveform)
        warmup = Base.invokelatest(decoder, case.receiver, case.waveform,
            PAYLOAD_BITS, case.settings.fc, case.settings.fs;
            options=receiver_options, time_limit=TIME_LIMIT_SECONDS,
            observer=warm_observer)
        case.waveform == before || error("warmup changed authenticated waveform")
        warm_problem[] === nothing && error("warmup observer missed the materialized problem")
        validate_materialized_problem(warm_problem[])
        validate_outcome(warmup)
        warmup_hashes = state_hashes(warmup)
        save_serialized(joinpath(options.out, "warmup", "state.bin"),
                        output_snapshot(warmup))
        save_toml(joinpath(options.out, "warmup", "receipt.toml"), warmup_hashes)

        save_toml(joinpath(options.out, "cpu_topology.toml"), Dict(
            "allowed_cpu" => topology.allowed_cpu,
            "cpus_allowed_list" => topology.cpus_allowed_list,
            "core_id" => topology.core_id,
            "package_id" => topology.package_id,
            "thread_siblings_list" => topology.thread_siblings_list,
            "sibling_cpus" => topology.sibling_cpus,
        ))
        process = process_snapshot(options.out, topology)
        GC.gc(true)
        before = copy(case.waveform)
        measured = @timed Base.invokelatest(decoder, case.receiver, case.waveform,
            PAYLOAD_BITS, case.settings.fc, case.settings.fs;
            options=receiver_options, time_limit=TIME_LIMIT_SECONDS)
        outcome = measured.value
        case.waveform == before || error("measured call changed authenticated waveform")
        raw = persist_raw_measured(options.out, outcome, measured)
        validate_outcome(outcome)
        measured_hashes = state_hashes(outcome)
        measured_hashes == warmup_hashes || error("warmup/measured receiver state differs")

        # The normalized snapshot is additional; raw state is already durable.
        validated_path = joinpath(options.out, "measured", "validated_snapshot.bin")
        save_serialized(validated_path, output_snapshot(outcome))
        raw_timing = raw.timing
        raw_artifacts = merge(raw.artifacts, Dict(
            "validated_snapshot_sha256" => sha_file(validated_path)))

        # Truth scoring starts only after all raw measured artifacts exist.
        errors = count(outcome.payload .!= case.bits)
        truth_path = joinpath(options.out, "scoring", "transmitted_bits.bin")
        save_serialized(truth_path, case.bits)
        strict_accepted = errors == 0 && outcome.syndrome == 0 &&
            outcome.known_bits_valid && outcome.crc_valid === true &&
            outcome.certificate_valid
        result = merge(raw_timing, measured_hashes, raw_artifacts, Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID,
            "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
            "source_attempt_id" => SOURCE_ATTEMPT_ID,
            "case_id" => CASE_ID,
            "payload_errors" => errors,
            "decoded_bits" => PAYLOAD_BITS,
            "payload_ber" => errors / PAYLOAD_BITS,
            "seconds_per_1000_payload_bits" => measured.time * 1000 / PAYLOAD_BITS,
            "ber_eligible" => outcome.usable_output && outcome.numerical_valid,
            "strict_accepted" => strict_accepted,
            "scientific_gate_passed" => strict_accepted,
            "stop_required" => !strict_accepted,
            "output_durable_before_truth_scoring" => true,
            "truth_artifact_sha256" => sha_file(truth_path),
            "truth_payload_sha256" => sha_bits(case.bits),
            "numerical_valid" => outcome.numerical_valid,
            "cpu_affinity" => topology.cpus_allowed_list,
            "cpu_allowed" => topology.allowed_cpu,
            "cpu_core_id" => topology.core_id,
            "cpu_package_id" => topology.package_id,
            "cpu_thread_siblings" => topology.thread_siblings_list,
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "fftw_threads" => 1,
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
            "contention_disclosed" => options.contention,
            "active_competing_processes" => process.competitors,
            "physical_core_competing_pids" => process.physical_core_competing_pids,
            "physical_core_competing_processes" => process.physical_core_competitors,
            "physical_core_competitor_scope" =>
                "instantaneous ps PSR snapshot over the allowed CPU's thread siblings; not scheduler history",
            "process_snapshot_sha256" => process.sha256,
            "campaign_launch_authorized" => false,
            "execution_status_meaning" => "completed means execution and scoring completed, not that the scientific gate passed",
            "claim_boundary" => "one noncausal p15 Red-frame transfer diagnostic with no receiver baseline; not a BER curve or population estimate",
        ))
        save_toml(joinpath(options.out, "result.toml"), result)
        status = "completed"
    catch error
        failure = sprint(showerror, error, catch_backtrace())
    end

    source_unchanged = try
        source_hashes(local_files) == before_hashes && verify_frozen(entries)
    catch
        false
    end
    source_unchanged || begin
        status = "source_changed"
        isempty(failure) && (failure = "source closure changed during run")
    end
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "source_attempt_id" => SOURCE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "source_hashes" => before_hashes,
        "source_unchanged" => source_unchanged,
        "frozen_lock_sha256" => FROZEN_LOCK_SHA256,
        "reference_index_sha256" => REFERENCE_INDEX_SHA256,
        "configuration_sha256" => CONFIG_SHA256,
        "graph_sha256" => GRAPH_SHA256,
        "corrected_waveform_sha256" => CORRECTED_SHA256,
        "truth_policy" => "receiver output, trace, state, payload, and raw timing fsynced before truth comparison",
        "timing_protocol" => "one untimed full target warmup; GC outside timing; exactly one timed full receiver call",
        "iteration_budget" => REQUESTED_SWEEPS,
        "time_limit_seconds" => TIME_LIMIT_SECONDS,
        "campaign_launch_authorized" => false,
        "cpu_topology" => Dict(
            "allowed_cpu" => topology.allowed_cpu,
            "cpus_allowed_list" => topology.cpus_allowed_list,
            "core_id" => topology.core_id,
            "package_id" => topology.package_id,
            "thread_siblings_list" => topology.thread_siblings_list,
            "sibling_cpus" => topology.sibling_cpus,
        ),
        "scientific_gate_passed" => get(result, "scientific_gate_passed", false),
        "stop_required" => get(result, "stop_required", true),
        "result" => result,
    )
    save_toml(joinpath(options.out, "manifest.toml"), manifest)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "scientific_gate_passed" => get(result, "scientific_gate_passed", false),
        "stop_required" => get(result, "stop_required", true),
        "manifest_sha256" => sha_file(joinpath(options.out, "manifest.toml")),
        "artifact_hashes" => artifact_hashes(options.out),
    )
    save_toml(joinpath(options.out, "completion.toml"), completion)
    println("physical-basis Gaussian-SP p15 transfer: $status; $(options.out)")
    isempty(failure) || println(stderr, failure)
    status == "completed" ? 0 : 2
end

end # module RunPhysicalBasisGaussianSPP15Xfer

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunPhysicalBasisGaussianSPP15Xfer.main())
end
