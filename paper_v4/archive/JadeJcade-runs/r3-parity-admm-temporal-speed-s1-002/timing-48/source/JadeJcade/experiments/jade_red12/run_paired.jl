#!/usr/bin/env julia

using Dates
using FFTW
using LinearAlgebra
using Random
using SHA
using Statistics
using TOML
import JadeJcade

const HERE = @__DIR__
const REPOSITORY_ROOT = normpath(joinpath(HERE, "..", ".."))
const PLAN_PATH = joinpath(HERE, "plan.toml")
const PLAN = TOML.parsefile(PLAN_PATH)
const RECEIVER_NAMES = ("jade", "jcade")
const SUPPORTED_RECEIVER_NAMES = (RECEIVER_NAMES..., "documented_option_b")
const CURRENT_OPTION_NAMES = Dict(
    "jade_ici_half_width" => "joint_cz_ici_half_width",
    "joint_ici_half_width" => "joint_cz_ici_half_width",
    "jade_update_channel_response" => "projected_gradient_update_response",
    "receiver6_update_response" => "projected_gradient_update_response",
    "jade_update_relaxed_bits" => "projected_gradient_update_bits",
    "receiver6_update_bits" => "projected_gradient_update_bits",
    "jade_gradient_steps" => "projected_gradient_steps",
    "receiver6_steps" => "projected_gradient_steps",
    "jade_initial_step_size" => "projected_gradient_step_size",
    "receiver6_step_size" => "projected_gradient_step_size",
    "jade_feedback_rounds" => "iterative_refinement_rounds",
    "receiver6_rounds" => "iterative_refinement_rounds",
    "jade_parity_weight" => "parity_penalty_weight",
    "receiver6_parity_weight" => "parity_penalty_weight",
    "jade_binary_weight" => "binary_penalty_weight",
    "receiver6_binary_weight" => "binary_penalty_weight",
    "jade_channel_anchor_weight" => "channel_anchor_weight",
    "receiver6_channel_anchor" => "channel_anchor_weight",
    "jade_channel_smoothness_weight" => "channel_smoothness_weight",
    "receiver6_channel_smoothness" => "channel_smoothness_weight",
    "jade_feedback_damping" => "feedback_damping",
    "receiver6_feedback_damping" => "feedback_damping",
    "jade_residual_cfo_candidates" => "residual_cfo_candidates",
    "receiver6_cfo_candidates" => "residual_cfo_candidates",
    "jade_retained_cfo_count" => "residual_cfo_keep_count",
    "receiver6_cfo_keep" => "residual_cfo_keep_count",
    "jade_relaxation_temperatures" => "relaxed_bit_initialization_temperatures",
    "receiver6_temperatures" => "relaxed_bit_initialization_temperatures",
)
const SYMBOL_OPTIONS = Set((
    "sync_profile", "compatibility_profile", "ldpc_method",
    "pilot_placement", "ldpc_scope", "partial_fft_combiner",
    "baseline_likelihood", "joint_cz_algorithm", "candidate_selection",
    "decoding_route",
))
const TUPLE_OPTIONS = Set((
    "residual_cfo_candidates", "relaxed_bit_initialization_temperatures",
))

git_output(root, arguments...) =
    readchomp(pipeline(`git -C $root $arguments`; stderr=stderr))

function require_clean_revision(root, expected=nothing; label="repository")
    ispath(joinpath(root, ".git")) || error("$label is not a Git checkout: $root")
    head = git_output(root, "rev-parse", "HEAD")
    expected === nothing || head == expected ||
        error("$label must be at $expected, found $head")
    status = git_output(root, "status", "--porcelain=v1", "--untracked-files=all")
    isempty(status) || error("$label worktree must be clean before a replay run:\n$status")
    head
end

function load_paper_support(sonique_root)
    run_file = joinpath(sonique_root, "research", "jade", "experiments",
                        "two_lfm", "run.jl")
    isfile(run_file) || error("paper replay support not found: $run_file")
    Base.include(Main, run_file)
    campaign = getfield(Main, :TwoLFMCampaign)
    (; campaign, support=campaign.R, lfm=campaign.TwoLFM)
end

function receiver_options(modem)
    fields = Set(fieldnames(JadeJcade.ReceiverCore.Modulation))
    result = Dict{Symbol,Any}()
    for (raw_key, raw_value) in modem
        key = get(CURRENT_OPTION_NAMES, String(raw_key), String(raw_key))
        symbol = Symbol(key)
        symbol in fields || error("paper modem option has no standalone mapping: $raw_key")
        value = if key in SYMBOL_OPTIONS
            Symbol(raw_value)
        elseif key in TUPLE_OPTIONS && raw_value isa AbstractVector
            Tuple(raw_value)
        else
            raw_value
        end
        result[symbol] = value
    end
    result
end

function check_geometry(settings)
    settings.fs == PLAN["environment"]["modem_sample_rate_hz"] ||
        error("wrong modem sample rate")
    settings.fc == PLAN["environment"]["carrier_frequency_hz"] ||
        error("wrong carrier frequency")
    settings.frames == PLAN["captures"]["frames_per_pair"] ||
        error("wrong frame count")
    settings.snrs == Float64.(PLAN["environment"]["snr_db"]) ||
        error("wrong SNR grid")
    modem = settings.modem
    modem["np"] == PLAN["environment"]["cyclic_prefix_samples"] ||
        error("wrong cyclic prefix")
    modem["bpc"] == 2 || error("the paired experiment requires QPSK")
    modem["pilot_placement"] == "before_encoding" ||
        error("wrong pilot placement")
    modem["ldpc_scope"] == "frame" && modem["ldpc_method"] == "frame_sparse" ||
        error("wrong LDPC scope or construction")
    modem["ldpc_npc"] == 14 || error("wrong LDPC message-column degree")
    modem["partial_fft_parts"] == 4 || error("wrong partial-FFT partition")
    ici = get(modem, "jade_ici_half_width", get(modem, "joint_ici_half_width", nothing))
    ici == 1 || error("wrong joint-CZ ICI half width")
    geometry_ok =
        (modem["nc"] == 1024 && modem["frame_ofdm_symbols"] == 5 &&
         modem["ldpc_n"] == 10200 && modem["ldpc_k"] in (2550, 5100)) ||
        (modem["nc"] == 2048 && modem["frame_ofdm_symbols"] == 3 &&
         modem["ldpc_n"] == 12240 && modem["ldpc_k"] in (3060, 6120))
    geometry_ok || error("configuration is outside the paper's N/rate matrix")
    modem["frame_duration_s"] == 1 || error("wrong frame duration")
end

function build_receivers(settings)
    options = receiver_options(settings.modem)
    jade = JadeJcade.Jade.Modulation(; options...)
    jcade = JadeJcade.Jcade.Modulation(; options...)
    documented_option_b = JadeJcade.DocumentedOptionB.Modulation(; options...)
    isvalid(jade, settings.fc, settings.fs) || error("invalid JADE geometry")
    isvalid(jcade, settings.fc, settings.fs) || error("invalid Jcade geometry")
    isvalid(documented_option_b, settings.fc, settings.fs) ||
        error("invalid Documented Option B geometry")
    jade.decoding_route === :bp_feedback || error("JADE route is not BP feedback")
    jcade.decoding_route === :jcade || error("Jcade route is not the audited Jcade path")
    documented_option_b.decoding_route === :lagrangian_soft ||
        error("Documented Option B route is not the soft-Lagrangian path")
    jade.projected_gradient_steps == PLAN["receivers"]["jade"]["projected_gradient_steps"] ||
        error("JADE projected-gradient profile changed")
    jade.parity_penalty_weight == PLAN["receivers"]["jade"]["parity_penalty_weight"] ||
        error("JADE parity penalty changed")
    jcade.projected_gradient_steps == PLAN["receivers"]["jcade"]["projected_gradient_steps"] ||
        error("Jcade projected-gradient profile changed")
    jcade.projected_gradient_step_size == PLAN["receivers"]["jcade"]["projected_gradient_step_size"] ||
        error("Jcade projected-gradient step size changed")
    jcade.parity_penalty_weight == PLAN["receivers"]["jcade"]["parity_penalty_weight"] ||
        error("Jcade parity penalty changed")
    jcade.binary_penalty_weight == PLAN["receivers"]["jcade"]["binary_penalty_weight"] ||
        error("Jcade binary penalty changed")
    option_b_plan = PLAN["receivers"]["documented_option_b"]
    documented_option_b.projected_gradient_steps ==
        option_b_plan["projected_gradient_steps"] ||
        error("Documented Option B projected-gradient profile changed")
    documented_option_b.projected_gradient_step_size ==
        option_b_plan["projected_gradient_step_size"] ||
        error("Documented Option B projected-gradient step size changed")
    documented_option_b.iterative_refinement_rounds ==
        option_b_plan["iterative_refinement_rounds"] ||
        error("Documented Option B outer-iteration count changed")
    documented_option_b.parity_penalty_weight ==
        option_b_plan["parity_penalty_weight"] ||
        error("Documented Option B parity penalty changed")
    documented_option_b.binary_penalty_weight ==
        option_b_plan["binary_penalty_weight"] ||
        error("Documented Option B binary penalty changed")
    documented_option_b.lagrangian_penalty == option_b_plan["lagrangian_penalty"] ||
        error("Documented Option B Lagrangian penalty changed")
    documented_option_b.feedback_damping == option_b_plan["feedback_damping"] ||
        error("Documented Option B feedback damping changed")
    collect(documented_option_b.relaxed_bit_initialization_temperatures) ==
        option_b_plan["relaxed_bit_initialization_temperatures"] ||
        error("Documented Option B initialization temperatures changed")
    (; jade, jcade, documented_option_b)
end

function sha_indices(values)
    bytes2hex(SHA.sha256(join(Int.(vec(values)), ",")))
end

function code_evidence(receiver, support)
    code = JadeJcade.ReceiverCore._code(receiver)
    (; k=code.k, n=code.n, npc=code.npc, method=code.method, seed=code.seed,
       no4cycle=code.no4cycle, parity_sha256=support.sha_payload(vec(code.H)),
       generator_sha256=support.sha_payload(vec(code.gen)),
       systematic_permutation_sha256=sha_indices(code.icols),
       inverse_systematic_permutation_sha256=sha_indices(code.invperm))
end

function layout_evidence(receiver, fs, support)
    layouts = JadeJcade.ReceiverCore._frame_layouts(receiver, fs)
    [(
        symbol=index,
        active_sha256=sha_indices(layout.active),
        pilot_indices_sha256=sha_indices(layout.pilot_idx),
        pilot_symbols_sha256=support.sha_signal(layout.pilot_syms),
        bit_indices_sha256=sha_indices(layout.bit_indices),
    ) for (index, layout) in enumerate(layouts)]
end

function acquisition_guard(receiver, settings, lfm)
    layouts = JadeJcade.ReceiverCore._frame_layouts(receiver, settings.fs)
    lfm.pilot_candidate_guard(
        nc=Int(settings.modem["nc"]), np=Int(settings.modem["np"]),
        pilot_carriers=[copy(layout.pilot_idx) for layout in layouts],
        pilot_symbols=[copy(layout.pilot_syms) for layout in layouts])
end

function audit_trace(name, trace)
    if name == "jade"
        trace.decoder_calls > 0 || error("JADE trace reports no BP decoder calls")
        trace.feedback === :damped_extrinsic_initialization ||
            error("JADE trace does not report BP-feedback initialization")
        return
    end
    if name == "jcade"
        trace.decoding_route === :jcade || error("Jcade trace changed decoding route")
        trace.selected_kind === :jcade || error("Jcade selected a non-Jcade candidate")
        trace.output_source === :jcade_projected_gradient_word ||
            error("Jcade output source changed")
        trace.message_passing === :none || error("Jcade used message passing")
        trace.total_bp_calls == 0 || error("Jcade called BP")
        trace.total_minsum_calls == 0 || error("Jcade called min-sum")
        !trace.fallback_used || error("Jcade used a fallback decoder")
        trace.output_codeword_valid ==
            (trace.output_codeword_syndrome == 0 && trace.output_known_bits_valid) ||
            error("Jcade syndrome validity bookkeeping is inconsistent")
        for key in (
            :internal_forward_check_to_variable_message_updates,
            :internal_forward_variable_to_check_message_updates,
            :internal_forward_directed_message_updates,
        )
            hasproperty(trace, key) && getproperty(trace, key) == 0 ||
                error("Jcade trace has nonzero or missing $key")
        end
        return
    end
    name == "documented_option_b" || error("unknown receiver trace: $name")
    option_b_plan = PLAN["receivers"]["documented_option_b"]
    trace.decoding_route === :lagrangian_soft ||
        error("Documented Option B trace changed decoding route")
    trace.selected_kind === :lagrangian_soft ||
        error("Documented Option B selected the wrong candidate kind")
    trace.objective === :unnormalized_soft_minsum_augmented_lagrangian ||
        error("Documented Option B objective changed")
    trace.output_source === :soft_lagrangian_decoded_word ||
        error("Documented Option B output source changed")
    trace.message_passing === Symbol(option_b_plan["required_message_passing"]) ||
        error("Documented Option B message passing changed")
    trace.internal_normalized_minsum_calls > 0 ||
        error("Documented Option B trace reports no internal min-sum calls")
    trace.internal_normalized_minsum_sweeps >=
        trace.internal_normalized_minsum_calls ||
        error("Documented Option B min-sum sweep accounting is inconsistent")
    trace.internal_forward_directed_message_updates > 0 ||
        error("Documented Option B trace reports no forward message updates")
    trace.total_bp_calls == option_b_plan["required_total_bp_calls"] ||
        error("Documented Option B called external BP")
    trace.external_bp_calls == 0 || error("Documented Option B called external BP")
    trace.terminal_bp_calls == 0 || error("Documented Option B called terminal BP")
    !trace.fallback_used || error("Documented Option B used a fallback decoder")
    trace.message_work_accounting === :forward_certificate_and_reverse_vjp_separate ||
        error("Documented Option B message-work accounting changed")
    1 <= trace.selected_candidate <= length(trace.candidates) ||
        error("Documented Option B selected candidate is out of range")
    selected = trace.candidates[trace.selected_candidate]
    (!option_b_plan["required_decoder_vjp"] || selected.message_work.vjp_calls > 0) ||
        error("Documented Option B selected candidate made no decoder VJP calls")
    trace.output_codeword_valid ==
        (trace.output_codeword_syndrome == 0 && selected.known_bits_valid) ||
        error("Documented Option B syndrome validity bookkeeping is inconsistent")
end

function decode_condition(name, receiver, bits, waveform, settings)
    receiver.receiver_trace = nothing
    started = time_ns()
    try
        working = copy(waveform)
        metrics, cfo = JadeJcade.demodulate(
            receiver, length(bits), working, settings.fc, settings.fs)
        elapsed = (time_ns() - started) / 1e9
        working == waveform || error("$name modified its input waveform")
        length(metrics) == length(bits) || error("$name returned the wrong metric count")
        all(isfinite, metrics) && isfinite(cfo) || error("$name returned nonfinite output")
        trace = only(JadeJcade.receiver_trace(receiver))
        audit_trace(name, trace)
        errors = count((metrics .> 0) .!= bits)
        (; status="decoded", bit_errors=errors, decoded_bits=length(bits),
           frame_success=errors == 0, decode_seconds=elapsed, cfo=Float64(cfo),
           error="", trace)
    catch exception
        exception isa InterruptException && rethrow()
        (; status="decode_error", bit_errors=nothing, decoded_bits=0,
           frame_success=false, decode_seconds=(time_ns() - started) / 1e9,
           cfo=nothing, error=sprint(showerror, exception), trace=nothing)
    end
end

property_or(value, name, default=nothing) =
    hasproperty(value, name) ? getproperty(value, name) : default

function selected_capture(data_dir, capture_id, support)
    1 <= capture_id <= 4 || error("capture must be in 1:4")
    filename = PLAN["captures"]["filenames"][capture_id]
    expected = PLAN["captures"]["sha256"][capture_id]
    path = abspath(joinpath(data_dir, filename))
    isfile(path) && !islink(path) || error("missing regular capture file: $path")
    digest = support.sha_file(path)
    digest == expected || error("capture hash differs for $path: $digest")
    (; capture=capture_id, path, sha256=digest, bytes=filesize(path))
end

function source_entries(support)
    relative = (
        "README.md", "plan.toml", "run_paired.jl", "queue.py", "summarize.py",
        "summarize_4272.py", "plot_ber_curve.py", "check_option_b_curve.py",
        "check_paired_option_b_curve.py", "compare_option_b_optimization.py",
        "setup_environment.jl",
        joinpath("environment", "Project.toml"),
    )
    [(; path=joinpath(HERE, path), sha256=support.sha_file(joinpath(HERE, path)),
       archive=joinpath("source", "jade_red12", path)) for path in relative]
end

function inside(path, root)
    normalized_path = lowercase(normpath(path))
    normalized_root = lowercase(normpath(root))
    separator = Sys.iswindows() ? "\\" : "/"
    normalized_path == normalized_root ||
        startswith(normalized_path, normalized_root * separator)
end

function make_output(path, forbidden_roots)
    output = abspath(path)
    ispath(output) && error("output already exists: $output")
    ancestor = output
    while !ispath(ancestor)
        parent = dirname(ancestor)
        parent == ancestor && error("cannot resolve output ancestor for $output")
        ancestor = parent
    end
    resolved = joinpath(realpath(ancestor), relpath(output, ancestor))
    any(root -> inside(resolved, realpath(root)), forbidden_roots) &&
        error("experiment output must be outside the source repositories")
    mkpath(output)
    mkpath(joinpath(output, "traces"))
    output
end

function receiver_profile(receiver)
    (; decoding_route=receiver.decoding_route,
       projected_gradient_steps=receiver.projected_gradient_steps,
       projected_gradient_step_size=receiver.projected_gradient_step_size,
       iterative_refinement_rounds=receiver.iterative_refinement_rounds,
       parity_penalty_weight=receiver.parity_penalty_weight,
       parity_penalty_shape=receiver.parity_penalty_shape,
       parity_root_smoothing=receiver.parity_root_smoothing,
       parity_preconditioner=receiver.parity_preconditioner,
       parity_gradient_model=receiver.parity_gradient_model,
       parity_gradient_regularization=receiver.parity_gradient_regularization,
       parity_gradient_exponent=receiver.parity_gradient_exponent,
       parity_gradient_mix=receiver.parity_gradient_mix,
       parity_gradient_scope=receiver.parity_gradient_scope,
       parity_gradient_warmup_exponent=
           receiver.parity_gradient_warmup_exponent,
       parity_gradient_warmup_steps=receiver.parity_gradient_warmup_steps,
       parity_vertex_margin_mix=receiver.parity_vertex_margin_mix,
       binary_penalty_weight=receiver.binary_penalty_weight,
       channel_anchor_weight=receiver.channel_anchor_weight,
       channel_smoothness_weight=receiver.channel_smoothness_weight,
       expected_qpsk_variance_weight=
           receiver.expected_qpsk_variance_weight,
       feedback_damping=receiver.feedback_damping,
       lagrangian_penalty=receiver.lagrangian_penalty,
       bp_iterations=receiver.bp_iterations,
       residual_cfo_candidates=collect(receiver.residual_cfo_candidates),
       residual_cfo_keep_count=receiver.residual_cfo_keep_count,
       relaxed_bit_initialization_temperatures=
           collect(receiver.relaxed_bit_initialization_temperatures),
       jcade_crc_early_exit=receiver.jcade_crc_early_exit)
end

function aggregate(records)
    rows = NamedTuple[]
    keys = sort(unique((row.snr_db, row.receiver) for row in records))
    for (snr_db, receiver) in keys
        group = filter(row -> (row.snr_db, row.receiver) == (snr_db, receiver), records)
        scheduled_bits = sum(row.payload_bits for row in group)
        decoded_bits = sum(row.decoded_bits for row in group)
        bit_errors = sum(something(row.bit_errors, 0) for row in group)
        successes = count(row.frame_success for row in group)
        airtime = sum(row.transmit_seconds for row in group)
        times = [row.decode_seconds for row in group]
        push!(rows, (; snr_db, receiver, frames=length(group),
            decoded_frames=count(row.status == "decoded" for row in group),
            acquisition_failures=count(!row.acquired for row in group),
            decode_errors=count(row.status == "decode_error" for row in group),
            scheduled_bits, decoded_bits, bit_errors,
            payload_ber=decoded_bits == 0 ? nothing : bit_errors / decoded_bits,
            exact_frames=successes, packet_success_rate=successes / length(group),
            delivered_payload_bps=sum(row.frame_success ? row.payload_bits : 0
                                      for row in group) / airtime,
            decode_seconds_mean=mean(times), decode_seconds_median=median(times),
            decode_seconds_max=maximum(times)))
    end
    rows
end

function run(config_path, data_dir, output_path, capture_id, hydrophone;
             phase="full", frame_shard=(1, 1))
    VERSION == VersionNumber(PLAN["julia_version"]) ||
        error("experiment requires Julia $(PLAN["julia_version"]), found $VERSION")
    Threads.nthreads() == 1 || error("experiment requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)

    sonique_root = abspath(get(ENV, "SONIQUE_ROOT", ""))
    isempty(sonique_root) && error("set SONIQUE_ROOT to the pinned Sonique checkout")
    sonique_commit = require_clean_revision(
        sonique_root, PLAN["paper_source_commit"]; label="Sonique")
    repository_commit = require_clean_revision(REPOSITORY_ROOT; label="JadeJcade")
    paper = load_paper_support(sonique_root)
    Base.invokelatest(
        run_loaded, config_path, data_dir, output_path, capture_id, hydrophone,
        paper, sonique_root, sonique_commit, repository_commit; phase, frame_shard)
end

function run_loaded(config_path, data_dir, output_path, capture_id, hydrophone,
                    paper, sonique_root, sonique_commit, repository_commit;
                    phase="full", frame_shard=(1, 1))
    support, lfm = paper.support, paper.lfm

    config_path = abspath(config_path)
    settings = support.read_configuration(config_path)
    check_geometry(settings)
    1 <= hydrophone <= 3 || error("hydrophone must be in 1:3")
    capture_entry = selected_capture(data_dir, capture_id, support)
    config_id = splitext(basename(config_path))[1]
    haskey(PLAN["phases"], phase) || error("undeclared experiment phase: $phase")
    phase_plan = PLAN["phases"][phase]
    config_id in phase_plan["configs"] ||
        error("configuration is not declared for phase $phase: $config_id")
    capture_id in Int.(phase_plan["captures"]) ||
        error("capture is not declared for phase $phase: $capture_id")
    hydrophone in Int.(phase_plan["hydrophones"]) ||
        error("hydrophone is not declared for phase $phase: $hydrophone")
    frame_spec = phase_plan["frames"]
    frames = if haskey(phase_plan, "frames_by_capture")
        frame_map = phase_plan["frames_by_capture"]
        capture_key = string(capture_id)
        haskey(frame_map, capture_key) ||
            error("phase $phase has no frame list for capture $capture_id")
        Int.(frame_map[capture_key])
    elseif frame_spec == "all"
        collect(1:settings.frames)
    else
        Int.(frame_spec)
    end
    declared_shards = Int(get(phase_plan, "frame_shards", 1))
    shard_index, shard_count = frame_shard
    shard_count == declared_shards ||
        error("phase $phase requires $declared_shards frame shards, got $shard_count")
    1 <= shard_index <= shard_count || error("invalid frame shard $shard_index/$shard_count")
    frames = frames[shard_index:shard_count:end]
    !isempty(frames) || error("frame shard $shard_index/$shard_count is empty")
    length(unique(frames)) == length(frames) ||
        error("phase $phase contains duplicate frames")
    snr_spec = phase_plan["snr_db"]
    snrs = snr_spec == "all" ? settings.snrs : Float64.(snr_spec)
    all(frame -> 1 <= frame <= settings.frames, frames) ||
        error("phase $phase contains an out-of-range frame")
    all(snr -> snr in settings.snrs, snrs) ||
        error("phase $phase contains an SNR outside the paper grid")

    receiver_names = haskey(phase_plan, "receivers") ?
        Tuple(String.(phase_plan["receivers"])) : RECEIVER_NAMES
    !isempty(receiver_names) && length(unique(receiver_names)) == length(receiver_names) ||
        error("phase $phase has empty or duplicate receivers")
    all(name -> name in SUPPORTED_RECEIVER_NAMES, receiver_names) ||
        error("phase $phase contains an unknown receiver")

    receivers = build_receivers(settings)
    jade, jcade = receivers.jade, receivers.jcade
    documented_option_b = receivers.documented_option_b
    selected_receivers = filter(pair -> first(pair) in receiver_names,
        (("jade", jade), ("jcade", jcade),
         ("documented_option_b", documented_option_b)))
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(
        fs=settings.fs, chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))

    warm_bits = rand(MersenneTwister(settings.seed + 1700 + capture_id * 10 + hydrophone),
                     Bool, settings.nbits)
    warm_payload = JadeJcade.modulate(jade, warm_bits, settings.fc, settings.fs)
    JadeJcade.modulate(jcade, warm_bits, settings.fc, settings.fs) == warm_payload ||
        error("receivers changed the shared transmitted waveform")
    JadeJcade.modulate(documented_option_b, warm_bits, settings.fc, settings.fs) ==
        warm_payload || error("Documented Option B changed the shared transmitted waveform")
    jade_code = code_evidence(jade, support)
    jcade_code = code_evidence(jcade, support)
    option_b_code = code_evidence(documented_option_b, support)
    jade_code == jcade_code || error("receivers constructed different LDPC codes")
    jade_code == option_b_code || error("Documented Option B constructed a different LDPC code")
    jade_layout = layout_evidence(jade, settings.fs, support)
    jcade_layout = layout_evidence(jcade, settings.fs, support)
    option_b_layout = layout_evidence(documented_option_b, settings.fs, support)
    jade_layout == jcade_layout || error("receivers constructed different pilot/layout maps")
    jade_layout == option_b_layout ||
        error("Documented Option B constructed a different pilot/layout map")
    jcade.code = JadeJcade.ReceiverCore._code(jade)
    documented_option_b.code = JadeJcade.ReceiverCore._code(jade)

    pilot_guard = acquisition_guard(jade, settings, lfm)
    warm_tx = lfm.wrap(warm_payload, geometry)
    warm = lfm.acquire([zeros(ComplexF64, 40); warm_tx; zeros(ComplexF64, 256)],
                       geometry; fc=settings.fc, pilot_guard)
    warm.diagnostics.acquired || error("clean two-LFM acquisition failed")
    for (name, receiver) in selected_receivers
        result = decode_condition(name, receiver, warm_bits, warm.waveform, settings)
        result.status == "decoded" && result.frame_success ||
            error("$name clean two-LFM roundtrip failed: $(result.error)")
    end

    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=hydrophone, name="red_$capture_id")
    channel_samples = length(support.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)

    environment = support.environment_evidence()
    files = source_entries(support)
    output = make_output(output_path, (REPOSITORY_ROOT, sonique_root))
    support.archive_files(output, files)
    support.archive_files(output, environment.files)
    cp(config_path, joinpath(output, "config.toml"))

    expected = length(frames) * length(snrs) * length(receiver_names)
    manifest = (;
        schema_version=PLAN["schema_version"], study=PLAN["name"],
        scope=phase, created_utc=string(now(UTC)),
        paper_url=PLAN["paper_url"], paper_source_commit=sonique_commit,
        jadejcade_commit=repository_commit,
        jcade_source_commit=PLAN["jcade_source_commit"],
        configuration=settings.config,
        configuration_sha256=support.sha_file(config_path),
        environment, source_files=files, input=capture_entry,
        matrix=(; configuration=config_id, capture=capture_id, hydrophone,
                  frames, snr_db=snrs, receivers=collect(receiver_names),
                  frame_rows=expected,
                  frame_shard=(; index=shard_index, count=shard_count)),
        receiver_profiles=(; jade=receiver_profile(jade), jcade=receiver_profile(jcade),
            documented_option_b=receiver_profile(documented_option_b)),
        ldpc_code=jade_code, frame_layout=jade_layout,
        replay=(; channel="Red measured replay", capture_fs=capture.fs,
                  modem_fs=settings.fs, carrier_frequency_hz=settings.fc,
                  lfm_samples_each=geometry.chirp_samples,
                  guard_samples_each=geometry.guard_samples,
                  paired_received_waveform=true, early_stop=false,
                  schedule_starts=schedule.starts,
                  overlapping_windows=schedule.overlapping_windows),
        seeds=(; payload="seed + 100000*capture + frame",
                 noise="seed + 10000000 + 100000*capture + 1000*hydrophone + frame"),
        metrics=(; ber="payload bit errors / returned payload bits",
                   psr="exact payloads / scheduled frames",
                   delivered_rate="exact payload bits / transmitted seconds"),
        command=copy(ARGS))
    manifest_path = joinpath(output, "manifest.json")
    support.write_json(manifest_path, manifest)

    columns = (
        :configuration, :capture, :hydrophone, :snr_db, :frame, :receiver,
        :snapshot, :payload_seed, :noise_seed, :payload_bits, :payload_sha256,
        :transmitted_sha256, :replayed_sha256, :noise_sha256, :received_sha256,
        :corrected_sha256, :transmit_samples, :transmit_seconds, :received_samples,
        :reference_power, :noise_power, :acquired, :timing_samples, :time_scale,
        :frequency_offset_hz, :selected_candidate_id, :data_pilots_used,
        :status, :bit_errors, :decoded_bits, :frame_success, :decode_seconds,
        :cfo, :decoder_trace, :decoder_trace_sha256, :error,
    )
    records = NamedTuple[]
    frames_path = joinpath(output, "frames.csv")
    open(frames_path, "w") do io
        support.write_row(io, columns)
        contexts = NamedTuple[]
        for frame in frames
            payload_seed = settings.seed + 100_000 * capture_id + frame
            noise_seed = settings.seed + 10_000_000 + 100_000 * capture_id +
                         1_000 * hydrophone + frame
            bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
            payload = JadeJcade.modulate(jade, bits, settings.fc, settings.fs)
            JadeJcade.modulate(jcade, bits, settings.fc, settings.fs) == payload ||
                error("receivers changed the shared waveform on frame $frame")
            JadeJcade.modulate(documented_option_b, bits, settings.fc, settings.fs) ==
                payload || error("Documented Option B changed the shared waveform on frame $frame")
            tx = lfm.wrap(payload, geometry)
            input = support.channel_input(tx, capture.fs, settings.fs)
            guarded = support.apply_capture(capture, input; snapshot=schedule.starts[frame])
            clean = support.modem_output(guarded, capture.fs, settings.fs)
            power = mean(abs2, clean)
            isfinite(power) && power > 0 || error("invalid replay energy")
            unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(clean))
            push!(contexts, (; frame, payload_seed, noise_seed, bits, tx, clean, power,
                unit_noise, payload_sha256=support.sha_payload(bits),
                transmitted_sha256=support.sha_signal(tx),
                replayed_sha256=support.sha_signal(clean)))
        end

        for snr in snrs, context in contexts
            noise_power = context.power / 10^(snr / 10)
            noise = sqrt(noise_power) .* context.unit_noise
            received = context.clean + noise
            acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
            lfm_trace = "traces/f$(context.frame)_s$(Int(snr))_lfm.json"
            support.write_json(joinpath(output, lfm_trace), acquired.diagnostics)
            common = (;
                configuration=config_id, capture=capture_id, hydrophone,
                snr_db=snr, frame=context.frame, snapshot=schedule.starts[context.frame],
                payload_seed=context.payload_seed, noise_seed=context.noise_seed,
                payload_bits=settings.nbits, payload_sha256=context.payload_sha256,
                transmitted_sha256=context.transmitted_sha256,
                replayed_sha256=context.replayed_sha256,
                noise_sha256=support.sha_signal(noise),
                received_sha256=support.sha_signal(received),
                corrected_sha256=acquired.diagnostics.acquired ?
                    support.sha_signal(acquired.waveform) : nothing,
                transmit_samples=length(context.tx),
                transmit_seconds=length(context.tx) / settings.fs,
                received_samples=length(received), reference_power=context.power,
                noise_power, acquired=Bool(acquired.diagnostics.acquired),
                timing_samples=property_or(acquired.diagnostics, :timing_samples),
                time_scale=property_or(acquired.diagnostics, :time_scale),
                frequency_offset_hz=property_or(acquired.diagnostics, :frequency_offset_hz),
                selected_candidate_id=property_or(acquired.diagnostics, :selected_candidate_id),
                data_pilots_used=property_or(acquired.diagnostics, :data_pilots_used, false))

            for (name, receiver) in selected_receivers
                decoder_trace = "traces/f$(context.frame)_s$(Int(snr))_$(name).json"
                outcome = if acquired.diagnostics.acquired
                    decode_condition(name, receiver, context.bits, acquired.waveform, settings)
                else
                    (; status="acquisition_error", bit_errors=nothing, decoded_bits=0,
                       frame_success=false, decode_seconds=0.0, cfo=nothing,
                       error="two-LFM acquisition failed", trace=nothing)
                end
                if outcome.trace === nothing
                    support.write_json(joinpath(output, decoder_trace),
                        (; receiver=name, status=outcome.status, error=outcome.error,
                           lfm_trace))
                else
                    support.write_json(joinpath(output, decoder_trace), outcome.trace)
                end
                row = (; common..., receiver=name, status=outcome.status,
                    bit_errors=outcome.bit_errors, decoded_bits=outcome.decoded_bits,
                    frame_success=outcome.frame_success,
                    decode_seconds=outcome.decode_seconds, cfo=outcome.cfo,
                    decoder_trace,
                    decoder_trace_sha256=support.sha_file(joinpath(output, decoder_trace)),
                    error=outcome.error)
                support.write_row(io, Tuple(getproperty(row, key) for key in columns))
                push!(records, row)
            end
            flush(io)
            println("$config_id red$capture_id h$hydrophone frame $(context.frame) ",
                    "SNR $(Int(snr)) dB; $(length(records))/$expected rows")
            flush(stdout)
        end
    end
    length(records) == expected || error("incomplete paired job")

    aggregates = aggregate(records)
    aggregate_path = joinpath(output, "aggregate.csv")
    open(aggregate_path, "w") do io
        support.write_row(io, keys(first(aggregates)))
        foreach(row -> support.write_row(io, values(row)), aggregates)
    end

    require_clean_revision(sonique_root, sonique_commit; label="Sonique")
    require_clean_revision(REPOSITORY_ROOT, repository_commit; label="JadeJcade")
    support.sha_file(config_path) == manifest.configuration_sha256 ||
        error("configuration changed during the run")
    support.sha_file(capture_entry.path) == capture_entry.sha256 ||
        error("capture changed during the run")
    for file in files
        support.sha_file(file.path) == file.sha256 ||
            error("experiment source changed during the run: $(file.path)")
    end

    support.write_json(joinpath(output, "completion.json"), (;
        status="complete", finished_utc=string(now(UTC)), frame_rows=length(records),
        aggregate_rows=length(aggregates),
        manifest_sha256=support.sha_file(manifest_path),
        frames_sha256=support.sha_file(frames_path),
        aggregate_sha256=support.sha_file(aggregate_path)))
    println("Completed paired job: $output")
    output
end

function parse_args(args)
    phase = "full"
    frame_shard = (1, 1)
    values = String[]
    index = 1
    while index <= length(args)
        argument = args[index]
        if argument == "--phase"
            index < length(args) || error("--phase requires a value")
            phase = args[index + 1]
            index += 2
        elseif argument == "--frame-shard"
            index < length(args) || error("--frame-shard requires INDEX/COUNT")
            parts = split(args[index + 1], "/")
            length(parts) == 2 || error("--frame-shard requires INDEX/COUNT")
            frame_shard = (parse(Int, parts[1]), parse(Int, parts[2]))
            index += 2
        elseif argument == "--smoke"
            phase = "smoke"
            index += 1
        else
            push!(values, argument)
            index += 1
        end
    end
    length(values) == 5 || error(
        "usage: run_paired.jl CONFIG DATA_DIR OUTPUT CAPTURE HYDROPHONE " *
        "[--phase NAME] [--frame-shard INDEX/COUNT]")
    (; config=values[1], data_dir=values[2], output=values[3],
       capture=parse(Int, values[4]), hydrophone=parse(Int, values[5]), phase,
       frame_shard)
end

function main(args=ARGS)
    parsed = parse_args(args)
    run(parsed.config, parsed.data_dir, parsed.output, parsed.capture,
        parsed.hydrophone; phase=parsed.phase, frame_shard=parsed.frame_shard)
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
