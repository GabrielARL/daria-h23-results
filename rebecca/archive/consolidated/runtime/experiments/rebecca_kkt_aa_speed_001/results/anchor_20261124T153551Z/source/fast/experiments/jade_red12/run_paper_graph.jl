#!/usr/bin/env julia

# Selected receivers on the paper's own LDPC graph.  This runner keeps the
# configuration's irregular frame_sparse graph (npc 14) and decodes every
# selected receiver on the same acquired waveform.  The persistent-edge arm
# uses the frozen R2-V1 profile through the public Jade decoding route.

isdefined(@__MODULE__, :run_joint_persistent_bethe_gate) ||
    include(joinpath(@__DIR__, "run_joint_persistent_bethe_gate.jl"))

const FOUR_CONFIG_SHA256 = Dict(
    "n1024-p025.toml" => "ba46b7633d32e10bbc2f9100f7c220fc06a65e42b77bbda4970809d8fac00c4f",
    "n1024-p05.toml" => "fb7ebac0ec3c8dc4824538c03e0fe64ad7af4bdb6c7fc8588658bc9d290323cf",
    "n1024-p075.toml" => "911f9c742a1503bbb4e1d4a4e89e12c35d4ab46c58a924d690358951c3e6c600",
    "n1024-p12.toml" => "5c88a09cd93580693fe19278c7e86119ffc2246ac7e1cd9b5d59c10a03246211",
    "n1024-p15.toml" => "b9723183717cf0de4fb0ea54b9b3c2318fcdc87c9fd00072534e031e2dc995ef",
    "n1024-p20.toml" => "77b01844561bf3fb6c35106cf16cf32398c641a367c82374af2e3ac4459d8c08",
    "n2048-p025.toml" => "4ed84a63c68184d71bc52432477829f230b21200dcaf6d012602f3eab500b7f6",
    "n2048-p05.toml" => "c8e56dfab2d8fd0e13456542731c069e27ca4695d79e9f554bc9a50facf7e258",
    "n2048-p075.toml" => "2f5d7b9ca9185cc497253801c2fb9738881450b1a4676d5b91d24404912c23a2",
    "n2048-p12.toml" => "6b7b21b814e9f5cf653bc6c1c10e07ddb431dd14e3c5fc4ef71f473dfad4e665",
    "n2048-p15.toml" => "55c7f0ae0e532af2b78f12f5465c76f220405ffdcb3b5229151141f1925a4566",
    "n2048-p20.toml" => "198d34320ad44d6c5ffce7bd8647b55dc03f62b40d759df99b5edfa6b1bf84d6")
const FOUR_PAYLOAD_BITS = Dict("n1024-p025.toml" => 2284, "n1024-p05.toml" => 2024,
    "n1024-p075.toml" => 1774, "n1024-p12.toml" => 1314, "n1024-p15.toml" => 1004,
    "n1024-p20.toml" => 494,
    "n2048-p025.toml" => 2744, "n2048-p05.toml" => 2432, "n2048-p075.toml" => 2132,
    "n2048-p12.toml" => 1580, "n2048-p15.toml" => 1208, "n2048-p20.toml" => 596)
EXPECTED_CONFIG_SHA256 == FOUR_CONFIG_SHA256["n1024-p05.toml"] ||
    error("the paired runner's pinned 5 % configuration changed")
const PAPER_PERSISTENT_LABEL = "joint_persistent_normalized_min_sum"
const FOUR_RECEIVERS = (
    "standard", "partial_fft", "jade_bp", JCADE_LABEL,
    PAPER_PERSISTENT_LABEL)
const PAPER_SNRS = collect(0.0:2.0:30.0)
const PAPER_SELECTED = String[]      # filled from --receivers before the run
const PAPER_PERSISTENT_PARAMETERS = gate_r2_v1_parameters()
const PAPER_USAGE =
    "usage: run_paper_graph.jl CONFIG DATA_DIR OUTPUT --check-degree 4 " *
    "[--receivers LIST] [--capture N] [--hydrophone N] " *
    "[--frame-shard INDEX/COUNT] [--frames LIST] [--snrs LIST]"

function paper_source_state(support)
    base = gate_source_state(support)
    files = copy(base.files)
    relative_path = joinpath(
        "experiments", "jade_red12", "run_paper_graph.jl")
    if all(file.relative_path != relative_path for file in files)
        path = joinpath(REPOSITORY_ROOT, relative_path)
        isfile(path) || error("missing paper-graph source: $path")
        push!(files, (; path, relative_path,
            sha256=support.sha_file(path),
            archive=joinpath("source", "JadeJcade", relative_path)))
    end
    sort!(files; by=file -> file.relative_path)
    (; head=base.head, dirty=base.dirty, status=base.status, files)
end

function paper_graph_evidence(code)
    check_degrees = length.(code.check_vars)
    variable_degrees = zeros(Int, code.n)
    for vars in code.check_vars, v in vars
        variable_degrees[v] += 1
    end
    (; method=code.method, npc=code.npc, n=code.n, k=code.k, seed=code.seed,
       checks=length(code.check_vars), edges=sum(check_degrees),
       check_degree_min=minimum(check_degrees), check_degree_max=maximum(check_degrees),
       check_degree_mean=mean(check_degrees),
       column_degree_distribution="$(code.method) npc $(code.npc)",
       variable_degree_min=minimum(variable_degrees),
       variable_degree_max=maximum(variable_degrees),
       variable_degree_mean=mean(variable_degrees),
       parity_sha256=sha_indices(reduce(vcat, [[length(v); v] for v in code.check_vars])))
end

# JADE, scalar-bit Jcade and the persistent-edge route on the configuration's
# own graph.  Jcade takes the published profile from the JCADE_* environment;
# the persistent receiver takes the package's frozen R2-V1 profile.
function build_paper_receivers(settings)
    options = receiver_options(settings.modem)
    jade = JadeJcade.Jade.Modulation(; options...)
    persistent = JadeJcade.Jade.Modulation(;
        options..., decoding_route=:persistent_edges)
    jcade_options = copy(options)
    jcade_options[:parity_penalty_shape] = JCADE_PARITY_SHAPE
    jcade_options[:parity_root_smoothing] = JCADE_ROOT_SMOOTHING
    jcade_options[:parity_preconditioner] = JCADE_PARITY_PRECONDITIONER
    jcade_options[:parity_gradient_model] = JCADE_PARITY_GRADIENT_MODEL
    jcade_options[:parity_gradient_regularization] =
        JCADE_PARITY_GRADIENT_REGULARIZATION
    jcade_options[:parity_gradient_exponent] = JCADE_PARITY_GRADIENT_EXPONENT
    jcade_options[:parity_gradient_mix] = JCADE_PARITY_GRADIENT_MIX
    jcade_options[:parity_gradient_scope] = JCADE_PARITY_GRADIENT_SCOPE
    jcade_options[:parity_gradient_warmup_exponent] =
        JCADE_PARITY_GRADIENT_WARMUP_EXPONENT
    jcade_options[:parity_gradient_warmup_steps] =
        JCADE_PARITY_GRADIENT_WARMUP_STEPS
    jcade_options[:parity_vertex_margin_mix] = JCADE_PARITY_VERTEX_MARGIN_MIX
    jcade_options[:parity_penalty_weight] = JCADE_PARITY_WEIGHT
    jcade_options[:projected_gradient_steps] = JCADE_PROJECTED_GRADIENT_STEPS
    JCADE_INITIALIZATION_TEMPERATURES === nothing ||
        (jcade_options[:relaxed_bit_initialization_temperatures] =
            JCADE_INITIALIZATION_TEMPERATURES)
    jcade_options[:jcade_crc_early_exit] = JCADE_CRC_EARLY_EXIT
    jcade = JadeJcade.Jcade.Modulation(; jcade_options...)
    code = DEGREE_CORE._code(jade)
    jcade.code = code
    persistent.code = code
    code.method == "frame_sparse" && code.npc == 14 || error("the configuration's graph changed")
    isvalid(jade, settings.fc, settings.fs) || error("invalid JADE geometry")
    isvalid(jcade, settings.fc, settings.fs) || error("invalid Jcade geometry")
    isvalid(persistent, settings.fc, settings.fs) ||
        error("invalid persistent-edge geometry")
    jade.decoding_route === :bp_feedback || error("JADE is not using BP feedback")
    jcade.decoding_route === :jcade || error("Jcade route changed")
    persistent.decoding_route === :persistent_edges ||
        error("persistent-edge route changed")
    DEGREE_CORE._code(jcade) === code || error("receivers do not share one code object")
    DEGREE_CORE._code(persistent) === code ||
        error("persistent receiver does not share the paper graph")
    (; jade, jcade, persistent, code, construction=nothing)
end

function paper_baselines(settings, code)
    options = receiver_options(settings.modem)
    standard = JadeJcade.ReceiverCore.Modulation(; options..., mode=:standard)
    partial = JadeJcade.ReceiverCore.Modulation(; options..., mode=:pfft)
    for m in (standard, partial)
        m.code = code
        isvalid(m, settings.fc, settings.fs) || error("invalid baseline geometry")
        m.sync && error("baseline receiver-internal sync must be off")
        DEGREE_CORE._code(m) === code || error("baseline does not share the graph")
    end
    partial.partial_fft_combiner === :anchored || error("Partial FFT combiner changed")
    (standard, partial)
end

# Standard OFDM and Partial FFT built from the same configuration and the same
# graph object as JADE and Jcade.
function four_baselines(settings, check_degree, code)
    options = degree_options(settings, check_degree)
    standard = JadeJcade.ReceiverCore.Modulation(; options..., mode=:standard)
    partial = JadeJcade.ReceiverCore.Modulation(; options..., mode=:pfft)
    for m in (standard, partial)
        m.code = code
        isvalid(m, settings.fc, settings.fs) || error("invalid baseline geometry")
        m.sync && error("baseline receiver-internal sync must be off")
        DEGREE_CORE._code(m) === code || error("baseline does not share the graph")
    end
    partial.partial_fft_combiner === :anchored || error("Partial FFT combiner changed")
    (standard, partial)
end

function four_decode(name, receiver, bits, waveform, settings)
    name == PAPER_PERSISTENT_LABEL && return joint_gate_decode(
        receiver, bits, waveform, settings, PAPER_PERSISTENT_PARAMETERS)
    name in ("jade_bp", JCADE_LABEL) &&
        return degree_decode(name, receiver, bits, waveform, settings)
    receiver.receiver_trace = nothing
    working = copy(waveform)
    timed = @timed JadeJcade.demodulate(receiver, length(bits), working, settings.fc, settings.fs)
    working == waveform || error("$name modified its input waveform")
    metrics, cfo = timed.value
    length(metrics) == length(bits) || error("$name returned the wrong metric count")
    all(isfinite, metrics) && isfinite(cfo) || error("$name returned nonfinite output")
    trace = only(JadeJcade.receiver_trace(receiver))
    trace.mode === (name == "standard" ? :standard : :pfft) || error("$name trace reports another mode")
    syndrome = Int(trace.decoder_syndrome)
    decoded = metrics .> 0
    errors = count(decoded .!= bits)
    crc_valid = Bool(trace.crc_valid)
    # The baseline trace does not report the pilot coordinates of the decoded
    # word, so their known-bit check is left empty rather than assumed.
    (; decoded, errors, crc_valid, syndrome, codeword_valid=Bool(trace.decoder_valid),
       known_bits_valid="", trace, cfo=Float64(cfo), seconds=timed.time,
       allocated_bytes=timed.bytes,
       strict_accepted=(errors == 0 && crc_valid && Bool(trace.decoder_valid) && syndrome == 0))
end

function four_aggregate(rows)
    result = NamedTuple[]
    for snr in sort(unique(row.snr_db for row in rows)),
        receiver in PAPER_SELECTED
        group = filter(row -> row.snr_db == snr && row.receiver == receiver, rows)
        isempty(group) && continue
        decoded_bits = sum(row.decoded_bits for row in group)
        bit_errors = sum(row.bit_errors for row in group)
        times = [row.decode_seconds for row in group]
        allocations = [row.allocated_bytes for row in group]
        push!(result, (; check_degree=only(unique(row.check_degree for row in group)),
            variable_degree=only(unique(row.variable_degree for row in group)),
            snr_db=snr, receiver, frames=length(group), bit_errors,
            decoded_bits, payload_ber=bit_errors/decoded_bits,
            exact_frames=count(row.frame_success for row in group),
            packet_success_rate=count(row.frame_success for row in group)/length(group),
            crc_valid_frames=count(row.crc_valid for row in group),
            syndrome_valid_frames=count(row.syndrome_valid for row in group),
            strict_accepted_frames=count(row.strict_accepted for row in group),
            strict_packet_success_rate=count(row.strict_accepted for row in group)/length(group),
            decode_seconds_mean=mean(times), decode_seconds_median=median(times),
            allocated_bytes_mean=mean(allocations),
            allocated_bytes_median=median(allocations)))
    end
    result
end

function run_four(config_path, data_dir, output_path, check_degree;
                          frame_shard=(1, 1), frames=DEGREE_FRAMES,
                          snrs=PAPER_SNRS, capture_id=1, hydrophone=1)
    check_degree == 4 || error(
        "paper-graph runner requires legacy --check-degree 4 and does not " *
        "override the configuration's graph")
    expected_julia = VersionNumber(PLAN["julia_version"])
    VERSION == expected_julia ||
        error("degree comparison requires Julia $expected_julia, found $VERSION")
    Threads.nthreads() == 1 || error("degree comparison requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    runtime_root = realpath(dirname(dirname(pathof(JadeJcade))))
    runtime_root == realpath(REPOSITORY_ROOT) || error(
        "loaded JadeJcade from $runtime_root, expected $(realpath(REPOSITORY_ROOT))")
    repository_commit = require_clean_revision(
        REPOSITORY_ROOT; label="JadeJcade")
    isempty(EXPECTED_SOURCE_BASE) && error(
        "set JADEJCADE_SOURCE_BASE to the exact clean JadeJcade commit")
    repository_commit == EXPECTED_SOURCE_BASE ||
        error("source base differs from $EXPECTED_SOURCE_BASE")
    sonique_value = get(ENV, "SONIQUE_ROOT", "")
    isempty(sonique_value) &&
        error("set SONIQUE_ROOT to the pinned Sonique checkout")
    sonique_root = abspath(sonique_value)
    sonique_commit = require_clean_revision(
        sonique_root, EXPECTED_SONIQUE; label="Sonique")
    paper = load_paper_support(sonique_root)
    Base.invokelatest(run_four_loaded, config_path, data_dir,
        output_path, check_degree, paper, sonique_root, sonique_commit;
        frame_shard, frames, snrs, capture_id, hydrophone)
end

function run_four_loaded(config_path, data_dir, output_path,
        check_degree, paper, sonique_root, sonique_commit;
        frame_shard, frames, snrs, capture_id=1, hydrophone=1)
    # Capture and hydrophone options added 9 Oct 2026 for the twelve-path replay; seeds
    # follow the support code's rules (payload 100000 per capture; noise 100000 per
    # capture and 1000 per hydrophone), so capture 1 with hydrophone 1 is unchanged.
    capture_id in (1, 2, 3, 4) || error("capture must be 1, 2, 3 or 4")
    hydrophone in (1, 2, 3) || error("hydrophone must be 1, 2 or 3")
    support, lfm = paper.support, paper.lfm
    spec = degree_spec(check_degree)
    config_path = abspath(config_path)
    settings = support.read_configuration(config_path)
    check_geometry(settings)
    configuration_name = basename(config_path)
    haskey(FOUR_CONFIG_SHA256, configuration_name) ||
        error("four-receiver run accepts only the six N=1024 and six N=2048 rate-1/4 pilot configurations")
    support.sha_file(config_path) == FOUR_CONFIG_SHA256[configuration_name] ||
        error("configuration hash changed")
    settings.nbits == FOUR_PAYLOAD_BITS[configuration_name] || error("payload size changed")
    capture_entry = selected_capture(data_dir, capture_id, support)
    capture_id != 1 || capture_entry.sha256 == EXPECTED_CAPTURE_SHA256 || error("wrong Red-1 capture")

    requested_frames = sort!(unique(Int.(collect(frames))))
    requested_snrs = sort!(unique(Float64.(collect(snrs))))
    !isempty(requested_frames) && all(frame -> frame in DEGREE_FRAMES,
        requested_frames) || error("frames must be a nonempty subset of 1:47")
    !isempty(requested_snrs) && all(snr -> snr in PAPER_SNRS,
        requested_snrs) || error("SNRs must be a nonempty subset of 0:2:18")
    shard_index, shard_count = frame_shard
    1 <= shard_index <= shard_count || error("invalid frame shard")
    shard_frames = requested_frames[shard_index:shard_count:end]
    !isempty(shard_frames) || error("frame shard is empty")

    source = paper_source_state(support)
    receivers = build_paper_receivers(settings)
    jade, jcade, persistent, code = receivers.jade, receivers.jcade,
        receivers.persistent, receivers.code
    standard, partial = paper_baselines(settings, code)
    four_modems = Dict("standard" => standard, "partial_fft" => partial,
                       "jade_bp" => jade, JCADE_LABEL => jcade,
                       PAPER_PERSISTENT_LABEL => persistent)
    graph = paper_graph_evidence(code)
    jade_layout = layout_evidence(jade, settings.fs, support)
    jcade_layout = layout_evidence(jcade, settings.fs, support)
    persistent_layout = layout_evidence(persistent, settings.fs, support)
    jade_layout == jcade_layout || error("paired bit layouts differ")
    jade_layout == persistent_layout ||
        error("persistent receiver bit layout differs")
    physical_layout = physical_layout_evidence(jade, settings.fs, support)

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = acquisition_guard(jade, settings, lfm)
    warmup_seed = settings.seed + 17_200 + spec.check_degree
    warm_bits = rand(MersenneTwister(warmup_seed), Bool, settings.nbits)
    warm_payload = JadeJcade.modulate(jade, warm_bits, settings.fc, settings.fs)
    JadeJcade.modulate(jcade, warm_bits, settings.fc, settings.fs) == warm_payload ||
        error("paired receivers changed the clean transmitted waveform")
    JadeJcade.modulate(persistent, warm_bits, settings.fc, settings.fs) ==
        warm_payload || error(
        "persistent receiver changed the clean transmitted waveform")
    length(warm_payload) == 9_600 || error("modem waveform length changed")
    warm_tx = lfm.wrap(warm_payload, geometry)
    warm = lfm.acquire([zeros(ComplexF64, 40); warm_tx;
        zeros(ComplexF64, 256)], geometry; fc=settings.fc, pilot_guard)
    warm.diagnostics.acquired || error("clean two-LFM acquisition failed")
    for name in PAPER_SELECTED
        outcome = four_decode(name, four_modems[name], warm_bits, warm.waveform, settings)
        outcome.errors == 0 && outcome.crc_valid && outcome.syndrome == 0 &&
            outcome.codeword_valid || error("$name clean roundtrip failed")
    end

    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=hydrophone, name="red_$(capture_id)")
    channel_samples = length(support.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    contexts = NamedTuple[]
    for frame in shard_frames
        payload_seed = gate_payload_seed(settings.seed, capture_id, frame)
        noise_seed = gate_noise_seed(
            settings.seed, capture_id, hydrophone, frame)
        bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
        payload = JadeJcade.modulate(jade, bits, settings.fc, settings.fs)
        JadeJcade.modulate(jcade, bits, settings.fc, settings.fs) == payload ||
            error("paired receivers changed the waveform on frame $frame")
        JadeJcade.modulate(persistent, bits, settings.fc, settings.fs) == payload ||
            error("persistent receiver changed the waveform on frame $frame")
        transmitted = lfm.wrap(payload, geometry)
        channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
        guarded = support.apply_capture(
            capture, channel_input; snapshot=schedule.starts[frame])
        replayed = support.modem_output(guarded, capture.fs, settings.fs)
        reference_power = mean(abs2, replayed)
        isfinite(reference_power) && reference_power > 0 ||
            error("invalid replay power")
        unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
                           length(replayed))
        push!(contexts, (; frame, payload_seed, noise_seed, bits,
            transmitted, replayed, reference_power, unit_noise,
            payload_sha256=support.sha_payload(bits),
            transmitted_sha256=support.sha_signal(transmitted),
            replayed_sha256=support.sha_signal(replayed)))
    end

    output = make_output(output_path, (REPOSITORY_ROOT, sonique_root))
    support.archive_files(output, source.files)
    environment = support.environment_evidence()
    support.archive_files(output, environment.files)
    cp(config_path, joinpath(output, "config.toml"))
    manifest = (; schema_version=3,
        study="paper-graph-$(join(PAPER_SELECTED, "+"))-$(replace(configuration_name, ".toml" => ""))-red$(capture_id)-h$(hydrophone)",
        created_utc=string(now(UTC)), source,
        paper_source_commit=sonique_commit, input=capture_entry,
        base_configuration=basename(config_path),
        base_configuration_sha256=support.sha_file(config_path),
        declared_override=(; ldpc_graph="the configuration's own graph (no override)",
            jcade_parity_penalty_shape=JCADE_PARITY_SHAPE,
            jcade_parity_root_smoothing=JCADE_ROOT_SMOOTHING,
            jcade_parity_preconditioner=JCADE_PARITY_PRECONDITIONER,
            jcade_parity_gradient_model=JCADE_PARITY_GRADIENT_MODEL,
            jcade_parity_gradient_regularization=
                JCADE_PARITY_GRADIENT_REGULARIZATION,
            jcade_parity_gradient_exponent=JCADE_PARITY_GRADIENT_EXPONENT,
            jcade_parity_gradient_mix=JCADE_PARITY_GRADIENT_MIX,
            jcade_parity_gradient_scope=JCADE_PARITY_GRADIENT_SCOPE,
            jcade_parity_gradient_warmup_exponent=
                JCADE_PARITY_GRADIENT_WARMUP_EXPONENT,
            jcade_parity_gradient_warmup_steps=
                JCADE_PARITY_GRADIENT_WARMUP_STEPS,
            jcade_parity_vertex_margin_mix=JCADE_PARITY_VERTEX_MARGIN_MIX,
            jcade_parity_penalty_weight=JCADE_PARITY_WEIGHT,
            jcade_projected_gradient_steps=JCADE_PROJECTED_GRADIENT_STEPS,
            jcade_initialization_temperatures=
                collect(jcade.relaxed_bit_initialization_temperatures),
            jcade_crc_early_exit=JCADE_CRC_EARLY_EXIT,
            persistent_decoding_route=:persistent_edges,
            persistent_profile=:r2_v1,
            persistent_profile_parameters=
                JointPersistentBethe._r2_v1_trace_parameters(
                    JointPersistentBethe._PERSISTENT_EDGE_R2_V1_PROFILE)),
        matrix=(; ldpc_method=graph.method, ldpc_npc=graph.npc, capture=capture_id, hydrophone,
            frames=shard_frames, population_frames=requested_frames,
            snr_db=requested_snrs, receivers=copy(PAPER_SELECTED),
            expected_rows=length(shard_frames)*length(requested_snrs)*length(PAPER_SELECTED),
            frame_shard=(; index=shard_index, count=shard_count),
            payload_bits=settings.nbits),
        graph,
        receiver_profiles=Dict(name => receiver_profile(four_modems[name]) for name in PAPER_SELECTED),
        trace_audit=PAPER_PERSISTENT_LABEL in PAPER_SELECTED ?
            gate_trace_audit_contract(PAPER_PERSISTENT_PARAMETERS) : nothing,
        frame_layout=jade_layout, physical_layout,
        replay=(; channel="Red measured replay", capture_fs=capture.fs,
            modem_fs=settings.fs, carrier_frequency_hz=settings.fc,
            schedule_starts=schedule.starts,
            paired_received_waveform=true,
            shared_unit_noise_across_snr=true,
            same_payload_snapshot_noise_seeds_across_receiver_arms=true,
            waveform_identity_across_receiver_arms=true,
            jcade_early_stop=JCADE_CRC_EARLY_EXIT,
            jcade_early_stop_certificate=JCADE_CRC_EARLY_EXIT ?
                "zero syndrome, valid fixed bits, and valid CRC-16" : "none"),
        seeds=(; warmup=warmup_seed,
            payload="seed + 100000 * capture + frame",
            noise="seed + 10000000 + 100000 * capture + " *
                "1000 * hydrophone + frame"),
        comparison_boundary=(;
            within_run="identical transmitted, replayed, noisy, and acquired samples",
            graph="every selected receiver shares the exact graph object",
            previous_baseline="irregular frame_sparse graph; check degrees 1:15, mean 5.666666666666667"),
        runtime=(; julia_version=string(VERSION),
            julia_executable=joinpath(Sys.BINDIR, Base.julia_exename()),
            active_project=Base.active_project(), julia_threads=Threads.nthreads()),
        environment, command=copy(ARGS))
    manifest_path = joinpath(output, "manifest.json")
    support.write_json(manifest_path, manifest)

    columns = (
        :check_degree, :variable_degree, :compatibility_npc,
        :column_degree_distribution, :variable_degree_min,
        :variable_degree_max, :variable_degree_mean,
        :configuration, :capture, :hydrophone,
        :snr_db, :frame, :receiver, :snapshot, :payload_seed, :noise_seed,
        :payload_bits, :payload_sha256, :transmitted_sha256, :replayed_sha256,
        :noise_sha256, :received_sha256, :corrected_sha256, :transmit_samples,
        :transmit_seconds, :received_samples, :reference_power, :noise_power,
        :acquired, :timing_samples, :time_scale, :frequency_offset_hz,
        :selected_candidate_id, :data_pilots_used, :status, :bit_errors,
        :decoded_bits, :frame_success, :crc_valid, :syndrome_valid,
        :output_syndrome, :codeword_valid, :known_bits_valid,
        :strict_accepted, :decode_seconds, :allocated_bytes, :cfo,
        :decoder_trace, :decoder_trace_sha256, :lfm_trace,
        :lfm_trace_sha256, :error)
    rows = NamedTuple[]
    frames_path = joinpath(output, "frames.csv")
    expected = manifest.matrix.expected_rows
    open(frames_path, "w") do io
        support.write_row(io, columns)
        for snr in requested_snrs, context in contexts
            noise_power = context.reference_power / 10^(snr/10)
            noise = sqrt(noise_power) .* context.unit_noise
            received = context.replayed + noise
            acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
            acquired.diagnostics.acquired || error(
                "two-LFM acquisition failed on frame $(context.frame), SNR $snr")
            lfm_trace = "traces/f$(context.frame)_s$(Int(snr))_lfm.json"
            support.write_json(joinpath(output, lfm_trace), acquired.diagnostics)
            common = (; check_degree="irregular",
                variable_degree=graph.variable_degree_mean,
                compatibility_npc=graph.npc,
                column_degree_distribution=graph.column_degree_distribution,
                variable_degree_min=graph.variable_degree_min,
                variable_degree_max=graph.variable_degree_max,
                variable_degree_mean=graph.variable_degree_mean,
                configuration=replace(configuration_name, ".toml" => ""), capture=capture_id, hydrophone,
                snr_db=snr, frame=context.frame,
                snapshot=schedule.starts[context.frame],
                payload_seed=context.payload_seed, noise_seed=context.noise_seed,
                payload_bits=settings.nbits,
                payload_sha256=context.payload_sha256,
                transmitted_sha256=context.transmitted_sha256,
                replayed_sha256=context.replayed_sha256,
                noise_sha256=support.sha_signal(noise),
                received_sha256=support.sha_signal(received),
                corrected_sha256=support.sha_signal(acquired.waveform),
                transmit_samples=length(context.transmitted),
                transmit_seconds=length(context.transmitted)/settings.fs,
                received_samples=length(received),
                reference_power=context.reference_power, noise_power,
                acquired=true,
                timing_samples=property_or(acquired.diagnostics, :timing_samples),
                time_scale=property_or(acquired.diagnostics, :time_scale),
                frequency_offset_hz=property_or(
                    acquired.diagnostics, :frequency_offset_hz),
                selected_candidate_id=property_or(
                    acquired.diagnostics, :selected_candidate_id),
                data_pilots_used=property_or(
                    acquired.diagnostics, :data_pilots_used, false))
            forward_order = ["standard", "partial_fft", JCADE_LABEL,
                PAPER_PERSISTENT_LABEL, "jade_bp"]
            order = filter(in(PAPER_SELECTED),
                isodd(context.frame + Int(snr/2) + spec.check_degree) ?
                forward_order : reverse(forward_order))
            outcomes = Dict{String,Any}()
            for name in order
                outcomes[name] = four_decode(
                    name, four_modems[name], context.bits, acquired.waveform, settings)
            end
            for name in PAPER_SELECTED
                outcome = outcomes[name]
                trace_path = "traces/f$(context.frame)_s$(Int(snr))_$(name).json"
                support.write_json(joinpath(output, trace_path), outcome.trace)
                row = (; common..., receiver=name, status="decoded",
                    bit_errors=outcome.errors, decoded_bits=length(context.bits),
                    frame_success=outcome.errors == 0,
                    crc_valid=outcome.crc_valid,
                    syndrome_valid=outcome.syndrome == 0,
                    output_syndrome=outcome.syndrome,
                    codeword_valid=outcome.codeword_valid,
                    known_bits_valid=outcome.known_bits_valid,
                    strict_accepted=outcome.strict_accepted,
                    decode_seconds=outcome.seconds,
                    allocated_bytes=outcome.allocated_bytes,
                    cfo=outcome.cfo, decoder_trace=trace_path,
                    decoder_trace_sha256=support.sha_file(
                        joinpath(output, trace_path)), lfm_trace,
                    lfm_trace_sha256=support.sha_file(joinpath(output, lfm_trace)),
                    error="")
                support.write_row(io,
                    Tuple(getproperty(row, column) for column in columns))
                push!(rows, row)
            end
            println("dc=$(spec.check_degree) frame=$(context.frame) " *
                "SNR=$(Int(snr)) dB; $(length(rows))/$expected rows")
            flush(stdout)
        end
    end
    length(rows) == expected || error("incomplete degree-comparison shard")
    aggregates = four_aggregate(rows)
    aggregate_path = joinpath(output, "aggregate.csv")
    open(aggregate_path, "w") do io
        support.write_row(io, keys(first(aggregates)))
        foreach(row -> support.write_row(io, values(row)), aggregates)
    end

    final_source = paper_source_state(support)
    final_source == source || error("numerical source changed during the run")
    require_clean_revision(sonique_root, sonique_commit; label="Sonique")
    support.sha_file(config_path) == FOUR_CONFIG_SHA256[configuration_name] ||
        error("configuration changed during the run")
    support.sha_file(capture_entry.path) == capture_entry.sha256 ||
        error("capture changed during the run")
    completion = (; status="complete", finished_utc=string(now(UTC)),
        ldpc_method=graph.method, ldpc_npc=graph.npc,
        rows=length(rows), aggregate_rows=length(aggregates),
        frames=shard_frames, snr_db=requested_snrs,
        graph_sha256=graph.parity_sha256,
        trace_audit=PAPER_PERSISTENT_LABEL in PAPER_SELECTED ?
            (; passed=true, receiver=PAPER_PERSISTENT_LABEL,
               audited_rows=count(
                   row.receiver == PAPER_PERSISTENT_LABEL for row in rows),
               warmup_invocations=1,
               contract=manifest.trace_audit) : nothing,
        manifest_sha256=support.sha_file(manifest_path),
        frames_sha256=support.sha_file(frames_path),
        aggregate_sha256=support.sha_file(aggregate_path), source=final_source)
    support.write_json(joinpath(output, "completion.json"), completion)
    println("Completed dc=$(spec.check_degree) shard: $output")
    output
end

function parse_paper_graph_receiver_args(args)
    arguments = copy(args)
    position = findfirst(==("--receivers"), arguments)
    if position !== nothing
        position < length(arguments) || error("--receivers requires a value")
    end
    selected = position === nothing ? [JCADE_LABEL] :
        String.(split(arguments[position + 1], ','))
    position === nothing || deleteat!(arguments, position:position + 1)
    all(in(FOUR_RECEIVERS), selected) && !isempty(selected) ||
        error("unknown receiver in $selected")
    ordered = [name for name in FOUR_RECEIVERS if name in selected]
    (; arguments, selected=ordered)
end

if abspath(PROGRAM_FILE) == @__FILE__
    receiver_args = parse_paper_graph_receiver_args(ARGS)
    append!(PAPER_SELECTED, receiver_args.selected)
    parsed = parse_degree_args(receiver_args.arguments)
    if parsed.help
        println(PAPER_USAGE)
    else
        run_four(parsed.config, parsed.data_dir, parsed.output,
            parsed.check_degree; frame_shard=parsed.frame_shard,
            frames=parsed.frames, snrs=parsed.snrs,
            capture_id=parsed.capture_id, hydrophone=parsed.hydrophone)
    end
end
