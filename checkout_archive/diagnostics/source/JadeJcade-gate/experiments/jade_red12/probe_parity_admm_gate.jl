#!/usr/bin/env julia

include(joinpath(@__DIR__, "run_paired.jl"))
include(joinpath(@__DIR__, "parity_admm_decoder.jl"))
include(joinpath(@__DIR__, "affine_codeword_decoder.jl"))

using .ParityADMMDecoder
using .AffineCodewordDecoder

const GATE_SOURCE_COMMIT = "e295c7d9945532c492ac37807f484197b38d4a4f"
const GATE_SONIQUE_COMMIT = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const GATE_CAPTURE_SHA256 =
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"

function gate_values(name, default, convert)
    raw = get(ENV, name, default)
    values = [convert(strip(value)) for value in split(raw, ',') if !isempty(strip(value))]
    isempty(values) && error("$name must contain at least one value")
    values
end

function float_vector_sha256(values::Vector{Float64})
    bytes2hex(SHA.sha256(reinterpret(UInt8, values)))
end

function measured_call(call; repeats::Integer)
    repeats > 0 || throw(ArgumentError("timing repeats must be positive"))
    call()
    samples = NamedTuple[]
    for _ in 1:Int(repeats)
        GC.gc()
        local result
        started = time_ns()
        allocated = @allocated result = call()
        seconds = (time_ns() - started) / 1e9
        push!(samples, (; result, seconds, allocated_bytes=allocated))
    end
    (; result=last(samples).result,
       seconds_median=median(sample.seconds for sample in samples),
       seconds_minimum=minimum(sample.seconds for sample in samples),
       allocated_bytes_median=median(sample.allocated_bytes for sample in samples),
       repeats=Int(repeats))
end

function payload_indices(receiver, code)
    parity_bits = code.n - code.k
    indices = Int[]
    for message_bit in 1:code.k
        JadeJcade.ReceiverCore._message_is_pilot(receiver, message_bit, code.k) &&
            continue
        push!(indices, code.invperm[parity_bits + message_bit])
    end
    indices
end

function decoded_metrics_evidence(receiver, code, lpost_metric, payload_bits,
                                  transmitted)
    indices = payload_indices(receiver, code)
    framed = BitVector(lpost_metric[indices] .> 0)
    required = payload_bits + receiver.frame_crc_bits
    length(framed) >= required || error("decoded nonpilot message is too short")
    decoded = @view framed[1:payload_bits]
    (; bit_errors=count(decoded .!= transmitted), decoded_bits=payload_bits,
       frame_success=all(decoded .== transmitted),
       crc_valid=JadeJcade.ReceiverCore._frame_crc_valid(
           @view(framed[1:required]), receiver.frame_crc_bits),
       word=BitVector(lpost_metric .> 0), indices)
end

function decoded_word_evidence(receiver, code, word::AbstractVector{Bool},
                               payload_bits, transmitted, indices)
    framed = BitVector(word[indices])
    required = payload_bits + receiver.frame_crc_bits
    length(framed) >= required || error("decoded nonpilot message is too short")
    decoded = @view framed[1:payload_bits]
    (; bit_errors=count(decoded .!= transmitted), decoded_bits=payload_bits,
       frame_success=all(decoded .== transmitted),
       crc_valid=JadeJcade.ReceiverCore._frame_crc_valid(
           @view(framed[1:required]), receiver.frame_crc_bits))
end

function capture_selected_likelihood(receiver, code, layouts, observations)
    core = JadeJcade.ReceiverCore
    captured = NamedTuple[]
    function recording_channel_likelihoods(problem, state)
        raw = core._joint_cz_channel_llrs(problem, state)
        applied = clamp.(raw, -core._LLR_CLIP, core._LLR_CLIP)
        core._apply_inner_clamps!(receiver, code, applied)
        push!(captured, (; problem, applied=copy(applied)))
        raw
    end

    receiver.receiver_trace = nothing
    candidate = core._joint_cz_candidate_bp_feedback(
        receiver, code, layouts, observations;
        channel_llrs=recording_channel_likelihoods)
    trace = only(JadeJcade.receiver_trace(receiver))
    length(captured) == length(trace.candidates) || error(
        "captured likelihood count differs from JADE candidate count")
    1 <= trace.selected_candidate <= length(captured) ||
        error("JADE selected candidate is out of range")
    selected = captured[trace.selected_candidate]
    replay = core._bp_decode(receiver, code, -selected.applied)
    replay.lpost_metric == candidate.lpost_metric ||
        error("terminal normalized-min-sum replay differs from JADE output")
    replay.valid == candidate.valid && replay.syndrome == candidate.syndrome ||
        error("terminal normalized-min-sum replay status differs from JADE output")
    (; candidate, trace, selected, replay,
       likelihood_sha256=float_vector_sha256(selected.applied))
end

function run_gate(config_path, data_dir, output_path;
                  capture_id::Integer=1, hydrophone::Integer=1,
                  frame::Integer=1, snr_db::Real=6.0,
                  timing_repeats::Integer=5)
    VERSION == VersionNumber(PLAN["julia_version"]) || error(
        "gate requires Julia $(PLAN["julia_version"]), found $VERSION")
    Threads.nthreads() == 1 || error("gate requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)

    repository_commit = git_output(REPOSITORY_ROOT, "rev-parse", "HEAD")
    repository_commit == GATE_SOURCE_COMMIT || error(
        "gate source must be based on $GATE_SOURCE_COMMIT, found $repository_commit")
    sonique_root = abspath(get(ENV, "SONIQUE_ROOT", ""))
    isempty(sonique_root) && error("set SONIQUE_ROOT to the pinned Sonique checkout")
    sonique_commit = require_clean_revision(
        sonique_root, GATE_SONIQUE_COMMIT; label="Sonique")
    paper = load_paper_support(sonique_root)
    Base.invokelatest(run_gate_loaded, config_path, data_dir, output_path, paper,
        repository_commit, sonique_commit; capture_id, hydrophone, frame, snr_db,
        timing_repeats)
end

function run_gate_loaded(config_path, data_dir, output_path, paper,
                         repository_commit, sonique_commit;
                         capture_id, hydrophone, frame, snr_db, timing_repeats)
    support, lfm = paper.support, paper.lfm
    config_path = abspath(config_path)
    settings = support.read_configuration(config_path)
    check_geometry(settings)
    basename(config_path) == "n1024-p05.toml" ||
        error("this gate is fixed to n1024-p05")
    capture_id == 1 || error("this gate is fixed to Red capture 1")
    hydrophone == 1 || error("this gate is fixed to hydrophone 1")
    1 <= frame <= settings.frames || error("frame is out of range")
    Float64(snr_db) in settings.snrs || error("SNR is outside the configured grid")

    capture_entry = selected_capture(data_dir, capture_id, support)
    capture_entry.sha256 == GATE_CAPTURE_SHA256 || error("wrong Red-1 input")
    receiver = JadeJcade.Jade.Modulation(; receiver_options(settings.modem)...)
    receiver.decoding_route === :bp_feedback || error("JADE route changed")
    receiver.bp_iterations == 8 || error("terminal normalized-min-sum budget changed")
    code = JadeJcade.ReceiverCore._code(receiver)
    layouts = JadeJcade.ReceiverCore._frame_layouts(receiver, settings.fs)
    plan = ParityADMMDecoder.prepare(code.check_vars, code.n)
    local affine_plan
    GC.gc()
    affine_prepare_started = time_ns()
    affine_prepare_allocated = @allocated affine_plan =
        AffineCodewordDecoder.prepare(receiver, code, settings.nbits)
    affine_prepare_seconds = (time_ns() - affine_prepare_started) / 1e9

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(
        fs=settings.fs, chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = acquisition_guard(receiver, settings, lfm)

    payload_seed = settings.seed + 100_000 * capture_id + frame
    noise_seed = settings.seed + 10_000_000 + 100_000 * capture_id +
                 1_000 * hydrophone + frame
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = JadeJcade.modulate(receiver, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, geometry)
    capture_data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(
        capture_data; receiver=hydrophone, name="red_$capture_id")
    channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
    schedule = support.snapshots(capture, length(channel_input), settings.frames)
    replayed_guarded = support.apply_capture(
        capture, channel_input; snapshot=schedule.starts[frame])
    replayed = support.modem_output(replayed_guarded, capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 || error("invalid replay power")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise = sqrt(reference_power / 10^(Float64(snr_db) / 10)) .* unit_noise
    received = replayed + noise
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("two-LFM acquisition failed")
    observations = JadeJcade.ReceiverCore._frame_observations(
        receiver, acquired.waveform, length(layouts))

    captured = capture_selected_likelihood(receiver, code, layouts, observations)
    likelihood = captured.selected.applied
    fixed_mask = BitVector(captured.selected.problem.fixed)
    fixed_bits = BitVector(captured.selected.problem.fixed_bits)
    all(captured.replay.lpost_metric .== captured.candidate.lpost_metric) ||
        error("JADE replay identity failed")

    jade_evidence = decoded_metrics_evidence(
        receiver, code, captured.replay.lpost_metric,
        settings.nbits, bits)
    jade_evidence.word == BitVector(captured.replay.lpost_metric .> 0) ||
        error("JADE hard-decision bookkeeping differs")

    terminal_bp = measured_call(; repeats=timing_repeats) do
        JadeJcade.ReceiverCore._bp_decode(receiver, code, -likelihood)
    end
    terminal_bp.result.lpost_metric == captured.replay.lpost_metric ||
        error("timed terminal BP differs from captured terminal BP")

    function plain_jade_candidate()
        receiver.receiver_trace = nothing
        JadeJcade.ReceiverCore._joint_cz_candidate_bp_feedback(
            receiver, code, layouts, observations)
    end
    jade_core = measured_call(plain_jade_candidate; repeats=timing_repeats)
    jade_core.result.lpost_metric == captured.candidate.lpost_metric ||
        error("timed JADE candidate differs from captured candidate")
    common_seconds = max(0.0,
        jade_core.seconds_median - terminal_bp.seconds_median)

    indices = jade_evidence.indices
    required = settings.nbits + receiver.frame_crc_bits
    accept_word = function (word)
        framed = BitVector(word[indices])
        JadeJcade.ReceiverCore._frame_crc_valid(
            @view(framed[1:required]), receiver.frame_crc_bits)
    end
    rhos = gate_values("ADMM_GATE_RHOS", "3", value -> parse(Float64, value))
    alphas = gate_values("ADMM_GATE_ALPHAS", "0,0.6", value -> parse(Float64, value))
    iteration_counts = gate_values(
        "ADMM_GATE_ITERATIONS", "8,16,32", value -> parse(Int, value))
    trials = vec([(; rho, alpha, iterations)
                  for rho in rhos, alpha in alphas, iterations in iteration_counts])
    trial_results = NamedTuple[]
    for trial in trials
        decoder_call = () -> ParityADMMDecoder.decode(
            plan, likelihood; rho=trial.rho, alpha=trial.alpha,
            iterations=trial.iterations, fixed_mask, fixed_bits,
            early_stop_on_accepted=true, accept_word)
        measured = measured_call(decoder_call; repeats=timing_repeats)
        result = measured.result
        result.bp_calls == 0 && result.minsum_calls == 0 ||
            error("ADMM decoder reported hidden BP or min-sum work")
        decoded = decoded_word_evidence(
            receiver, code, result.word, settings.nbits, bits, indices)
        estimated_end_to_end = common_seconds + measured.seconds_median
        push!(trial_results, (; trial...,
            bit_errors=decoded.bit_errors, decoded_bits=decoded.decoded_bits,
            ber=decoded.bit_errors / decoded.decoded_bits,
            frame_success=decoded.frame_success, crc_valid=decoded.crc_valid,
            syndrome=result.syndrome, codeword_valid=result.codeword_valid,
            fixed_bits_valid=result.fixed_bits_valid,
            accepted=result.accepted,
            first_valid_iteration=result.first_valid_iteration,
            first_accepted_iteration=result.first_accepted_iteration,
            iterations_run=result.iterations_run,
            primal_residual_rms=result.primal_residual_rms,
            dual_residual_rms=result.dual_residual_rms,
            integrality_rms=result.integrality_rms,
            integrality_max=result.integrality_max,
            integral=result.integral, admm_converged=result.admm_converged,
            objective=result.objective,
            decode_seconds_median=measured.seconds_median,
            decode_seconds_minimum=measured.seconds_minimum,
            allocated_bytes_median=measured.allocated_bytes_median,
            timing_repeats=measured.repeats,
            estimated_end_to_end_seconds=estimated_end_to_end,
            estimated_end_to_end_ratio=estimated_end_to_end /
                jade_core.seconds_median,
            bp_calls=result.bp_calls, minsum_calls=result.minsum_calls,
            message_passing=String(result.message_passing)))
    end

    bp_initial_payload = BitVector(
        captured.replay.lpost_metric[indices[1:settings.nbits]] .> 0)
    affine_trials = NamedTuple[]
    for (initialization, initial_payload, requires_terminal_bp) in (
            ("channel_hard_payload", nothing, false),
            ("normalized_minsum_payload", bp_initial_payload, true))
        decoder_call = () -> AffineCodewordDecoder.greedy_decode(
            affine_plan, likelihood; initial_payload)
        measured = measured_call(decoder_call; repeats=timing_repeats)
        result = measured.result
        result.bp_calls == 0 && result.minsum_calls == 0 ||
            error("affine decoder reported hidden BP or min-sum work")
        decoded = decoded_word_evidence(
            receiver, code, result.word, settings.nbits, bits, indices)
        syndrome = ParityADMMDecoder.syndrome_weight(code.check_vars, result.word)
        fixed_bits_valid = all(result.word[fixed_mask] .== fixed_bits[fixed_mask])
        syndrome == 0 && decoded.crc_valid && fixed_bits_valid ||
            error("affine decoder left the CRC-constrained codebook")
        estimated_end_to_end = (requires_terminal_bp ?
            jade_core.seconds_median : common_seconds) + measured.seconds_median
        push!(affine_trials, (;
            initialization, requires_terminal_bp,
            bit_errors=decoded.bit_errors, decoded_bits=decoded.decoded_bits,
            ber=decoded.bit_errors / decoded.decoded_bits,
            frame_success=decoded.frame_success, crc_valid=decoded.crc_valid,
            syndrome, fixed_bits_valid,
            flips=result.flips, candidates=result.candidates,
            status=String(result.status), objective=result.objective,
            initial_objective=result.initial_objective,
            one_flip_optimal=result.status === :local_minimum,
            decode_seconds_median=measured.seconds_median,
            decode_seconds_minimum=measured.seconds_minimum,
            allocated_bytes_median=measured.allocated_bytes_median,
            timing_repeats=measured.repeats,
            estimated_end_to_end_seconds=estimated_end_to_end,
            estimated_end_to_end_ratio=estimated_end_to_end /
                jade_core.seconds_median,
            bp_calls=result.bp_calls, minsum_calls=result.minsum_calls,
            message_passing=String(result.message_passing)))
    end

    result = (;
        schema_version=1,
        label="non-BP terminal decoder gates on JADE likelihoods",
        limitation="JADE channel estimation and selection still use BP feedback",
        created_utc=string(now(UTC)),
        source=(; jadejcade_base_commit=repository_commit,
            sonique_commit,
            decoder_sha256=support.sha_file(joinpath(@__DIR__, "parity_admm_decoder.jl")),
            runner_sha256=support.sha_file(@__FILE__),
            julia_version=string(VERSION), threads=Threads.nthreads()),
        input=(; configuration="n1024-p05", configuration_path=config_path,
            configuration_sha256=support.sha_file(config_path),
            capture=capture_id, hydrophone, capture_path=capture_entry.path,
            capture_sha256=capture_entry.sha256, frame, snr_db=Float64(snr_db),
            snapshot=schedule.starts[frame], payload_seed, noise_seed,
            payload_sha256=support.sha_payload(bits),
            transmitted_sha256=support.sha_signal(transmitted),
            replayed_sha256=support.sha_signal(replayed),
            received_sha256=support.sha_signal(received),
            corrected_sha256=support.sha_signal(acquired.waveform)),
        shared_likelihood=(; sha256=captured.likelihood_sha256,
            length=length(likelihood), polarity="positive favors bit zero",
            selected_candidate=captured.trace.selected_candidate,
            selected_kind=String(captured.trace.selected_kind),
            selected_cfo_subcarriers=captured.trace.selected_cfo_subcarriers,
            exact_terminal_bp_replay=true,
            fixed_bits=count(fixed_mask)),
        jade_terminal=(; decoder="eight-sweep normalized min-sum",
            bit_errors=jade_evidence.bit_errors,
            decoded_bits=jade_evidence.decoded_bits,
            ber=jade_evidence.bit_errors / jade_evidence.decoded_bits,
            frame_success=jade_evidence.frame_success,
            crc_valid=jade_evidence.crc_valid,
            syndrome=captured.replay.syndrome,
            codeword_valid=captured.replay.valid,
            decoder_iterations=captured.replay.iterations,
            decode_seconds_median=terminal_bp.seconds_median,
            decode_seconds_minimum=terminal_bp.seconds_minimum,
            allocated_bytes_median=terminal_bp.allocated_bytes_median,
            timing_repeats=terminal_bp.repeats),
        jade_core_timing=(;
            scope="joint-CZ candidate estimation, selection, and terminal decoding",
            seconds_median=jade_core.seconds_median,
            seconds_minimum=jade_core.seconds_minimum,
            allocated_bytes_median=jade_core.allocated_bytes_median,
            timing_repeats=jade_core.repeats,
            estimated_common_seconds=common_seconds),
        affine_precomputation=(;
            scope="once per code and payload geometry; excluded from per-frame timing",
            seconds=affine_prepare_seconds,
            allocated_bytes=affine_prepare_allocated,
            payload_columns=length(affine_plan.columns),
            changed_coordinates=sum(length, affine_plan.columns)),
        affine_trials,
        admm_grid=(; rhos, alphas, iterations=iteration_counts),
        admm_trials=trial_results)

    output_path = abspath(output_path)
    ispath(output_path) && error("output already exists: $output_path")
    mkpath(dirname(output_path))
    support.write_json(output_path, result)
    support.sha_file(output_path) == support.sha_file(output_path) ||
        error("output hash changed while reading")
    println("wrote ", output_path)
    println("likelihood_sha256=", captured.likelihood_sha256)
    println("JADE errors=", jade_evidence.bit_errors,
            " syndrome=", captured.replay.syndrome,
            " terminal_s=", terminal_bp.seconds_median)
    for trial in trial_results
        println("ADMM rho=", trial.rho, " alpha=", trial.alpha,
                " iterations=", trial.iterations,
                " errors=", trial.bit_errors,
                " syndrome=", trial.syndrome,
                " crc=", trial.crc_valid,
                " terminal_s=", trial.decode_seconds_median,
                " estimated_e2e_ratio=", trial.estimated_end_to_end_ratio)
    end
    for trial in affine_trials
        println("AFFINE initialization=", trial.initialization,
                " errors=", trial.bit_errors,
                " syndrome=", trial.syndrome,
                " crc=", trial.crc_valid,
                " flips=", trial.flips,
                " terminal_s=", trial.decode_seconds_median,
                " estimated_e2e_ratio=", trial.estimated_end_to_end_ratio)
    end
    output_path
end

function parse_gate_args(args)
    length(args) == 3 || error(
        "usage: probe_parity_admm_gate.jl CONFIG DATA_DIR OUTPUT_JSON")
    frame = parse(Int, get(ENV, "ADMM_GATE_FRAME", "1"))
    snr_db = parse(Float64, get(ENV, "ADMM_GATE_SNR_DB", "6"))
    timing_repeats = parse(Int, get(ENV, "ADMM_GATE_TIMING_REPEATS", "5"))
    (; config_path=args[1], data_dir=args[2], output_path=args[3],
       frame, snr_db, timing_repeats)
end

if abspath(PROGRAM_FILE) == @__FILE__
    arguments = parse_gate_args(ARGS)
    run_gate(arguments.config_path, arguments.data_dir, arguments.output_path;
             frame=arguments.frame, snr_db=arguments.snr_db,
             timing_repeats=arguments.timing_repeats)
end
