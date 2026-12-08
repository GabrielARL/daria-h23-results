#!/usr/bin/env julia
module JointGradientRed12Campaign

using Dates, Random, Statistics, LinearAlgebra, FFTW
include(joinpath(@__DIR__, "..", "two_lfm", "run.jl"))
const T = TwoLFMCampaign
const R = T.R
const M = T.M
const TwoLFM = T.TwoLFM
const RECEIVERS = ("receiver6","joint_cwz")
const FACADES = Dict("receiver6" => :JunaReceiver6, "joint_cwz" => :JunaJointCWZ)
const RECEIVER_ALIASES = Dict("joint_cz" => "receiver6", "joint-cz" => "receiver6", "joint_CZ" => "receiver6")

normalize_receiver_name(name) = get(RECEIVER_ALIASES, String(name), String(name))

function check_geometry(settings)
    settings.fs == 9600 && settings.fc == 25000 || error("wrong modem sampling or carrier frequency")
    settings.frames == 47 || error("wrong frame count")
    modem = settings.modem
    modem["ldpc_scope"] == "frame" && modem["ldpc_method"] == "frame_sparse" ||
        error("wrong coding scope or LDPC method")
    modem["ldpc_npc"] == 14 || error("wrong LDPC column degree")
    modem["partial_fft_combiner"] == "anchored" && modem["partial_fft_parts"] == 4 ||
        error("wrong partial FFT setting")
    modem["joint_ici_half_width"] == 1 || error("wrong joint ICI half width")
    modem["pilot_placement"] == "before_encoding" || error("wrong pilot placement")
    nc = modem["nc"]
    symbols = modem["frame_ofdm_symbols"]
    ldpc_n = modem["ldpc_n"]
    ldpc_k = modem["ldpc_k"]
    np = modem["np"]
    geometry_ok = (nc == 1024 && np == 512 && symbols == 5 && ldpc_n == 10200 && ldpc_k in (2550, 5100) && settings.snrs == collect(0.0:2.0:30.0)) ||
        (nc == 1536 && np == 384 && symbols == 4 && ldpc_n == 12240 && ldpc_k in (3060, 6120) && settings.snrs == [10.0, 20.0]) ||
        (nc == 2048 && np == 512 && symbols == 3 && ldpc_n == 12240 && ldpc_k in (3060, 6120) && settings.snrs == collect(0.0:2.0:30.0))
    geometry_ok && modem["frame_duration_s"] == 1 || error("wrong frame or SNR geometry")
end

function make_receiver(name::String, settings)
    name = normalize_receiver_name(name)
    name in RECEIVERS || error("unsupported receiver $name")
    receiver = getfield(R.JunaCore, FACADES[name]).Modulation(; R.constructor_options(settings.modem)...)
    receiver.mode == Symbol(name) || error("wrong receiver mode for $name")
    receiver.receiver6_algorithm == :joint_gradient || error("$name must use joint_gradient")
    receiver.receiver6_selection == :gradient || error("$name must use gradient candidate selection")
    receiver.baseline_likelihood == :pilot_variance || error("$name must use pilot-variance likelihoods")
    receiver.receiver6_update_response && receiver.receiver6_update_bits ||
        error("$name must update response and coded bits")
    isvalid(receiver, settings.fc, settings.fs) || error("invalid $name geometry")
    receiver
end

function observed_zero_ber(rows)
    !isempty(rows) && all(row -> row.evaluated && row.status == "decoded" &&
        row.decoded_bits == row.payload_bits && row.bit_errors == 0 && row.frame_success, rows)
end

function run(config_path, data_dir, output, receiver_name; capture_id=1, hydrophone=1, smoke=false)
    receiver_name = normalize_receiver_name(receiver_name)
    VERSION == v"1.12.6" || error("joint-gradient Red12 queue requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("joint-gradient Red12 queue requires one Julia thread")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    settings = R.read_configuration(config_path)
    config_id = splitext(basename(String(config_path)))[1]
    check_geometry(settings)
    1 <= capture_id <= 4 && 1 <= hydrophone <= 3 || error("invalid Red path")
    receiver = make_receiver(String(receiver_name), settings)

    lfm = settings.config["lfm"]
    geometry = TwoLFM.Geometry(; fs=settings.fs, chirp_samples=Int(lfm["chirp_samples"]),
        guard_samples=Int(lfm["guard_samples"]), bandwidth=Float64(lfm["bandwidth_fraction"]))

    warmbits = rand(MersenneTwister(settings.seed + 1700 + capture_id * 10 + hydrophone), Bool, settings.nbits)
    warm_payload = M.modulate(receiver, warmbits, settings.fc, settings.fs)
    pilot_guard = T.acquisition_guard(receiver, settings)
    warm_tx = TwoLFM.wrap(warm_payload, geometry)
    warm = TwoLFM.acquire([zeros(ComplexF64, 40); warm_tx; zeros(ComplexF64, 256)], geometry;
        fc=settings.fc, pilot_guard=pilot_guard)
    warm.diagnostics.acquired || error("clean LFM acquisition failed")
    warm_result = R.decode(receiver, warmbits, copy(warm.waveform), settings)
    warm_result.frame_success || error("$receiver_name clean two-LFM roundtrip failed")
    T.check_ldpc_identity(R.code_evidence(receiver))

    inputs = R.check_inputs(data_dir)
    data = R.capture_data(inputs[capture_id].path)
    capture = R.capture_from_dict(data; receiver=hydrophone, name="red_$capture_id")
    channel_samples = length(R.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = R.snapshots(capture, channel_samples, settings.frames)
    frames = smoke ? [1] : collect(1:settings.frames)
    snrs = smoke ? [0.0, 10.0, 30.0] : settings.snrs

    source = R.source_evidence()
    environment = R.environment_evidence()
    source = merge(source, (; commit=get(ENV, "JUNA_JOINT_GRADIENT_RED12_SOURCE_COMMIT", source.commit),
        dirty_state=get(ENV, "JUNA_JOINT_GRADIENT_RED12_SOURCE_DIRTY", source.dirty_state)))
    own_files = ("run.jl", "queue.py", "validate.py", "publish.py", "plan.json",
        "plan_n2048_receiver6.json", "plan_n1024_joint_cwz.json",
        "plan_n2048_joint_cwz.json", "plan_v7_unfinished_highest_priority_joint.json",
        "plan_n1024_rate05_receiver6.json",
        "plan_n1024_rate05_joint_cwz.json", "plan_n2048_rate05_receiver6.json",
        "plan_n2048_rate05_joint_cwz.json", "plan_n1536_10_20_joint.json",
        "QUEUE.md", "N2048_RECEIVER6_QUEUE.md",
        "CWZ_QUEUE.md", "N2048_CWZ_QUEUE.md")
    own = [(; path=joinpath(@__DIR__, file), sha256=R.sha_file(joinpath(@__DIR__, file)),
        archive="source/joint_gradient_red12/" * file)
        for file in own_files]
    for file in ("frontend.jl", "run.jl")
        path = joinpath(@__DIR__, "..", "two_lfm", file)
        push!(own, (; path, sha256=R.sha_file(path), archive="source/two_lfm/" * file))
    end
    tracking = joinpath(@__DIR__, "..", "receiver_diagnostics", "tracking.jl")
    push!(own, (; path=tracking, sha256=R.sha_file(tracking), archive="source/receiver_diagnostics/tracking.jl"))

    output = R.make_output(output)
    R.archive_files(output, source.files)
    R.archive_files(output, environment.files)
    R.archive_files(output, own)
    cp(config_path, joinpath(output, "config.toml"))

    pilot = R.pilot_evidence(receiver)
    code = R.code_evidence(receiver)
    expected = length(frames) * length(snrs)
    manifest = (; schema_version=1, study="joint_gradient_red12", scope=smoke ? "smoke" : "full",
        created_utc=string(now(UTC)), machine=gethostname(), configuration=settings.config,
        configuration_sha256=settings.configuration_sha256, source, frontend_source=own, environment, inputs,
        geometry=(; fs=geometry.fs, packet_samples=geometry.packet_samples, frame_seconds=1.0,
            chirp_samples_each=geometry.chirp_samples, guard_samples_each=geometry.guard_samples,
            payload_start=geometry.payload_start, payload_samples=geometry.payload_samples,
            tail_start=geometry.tail_start, lfm_bandwidth_hz=geometry.bandwidth * geometry.fs,
            chirps=["up", "down"], envelope="Hann", lfm_mean_power="same as occupied OFDM payload",
            ofdm_symbols=settings.modem["frame_ofdm_symbols"], ofdm_pilot_fraction=pilot.coded_pilot_fraction,
            payload_bits=settings.nbits),
        pilot_layout=pilot, ldpc_code=code,
        matrix=(; configuration=config_id, capture=capture_id,
            hydrophone, receiver=String(receiver_name), frame_indices=frames, snr_db=snrs,
            frame_rows=expected),
        schedule, acquisition=(; candidate_selector="excluded_frequency_pilots",
            relative_margin=0.0, uses_payload_decisions=false, uses_decoder_feedback=false),
        receiver_origin="complete guarded replay; LFM acquisition uses fixed pilot tones to choose among chirp candidates",
        noise_reference="mean noiseless complete guarded replay power including chirps, guards and channel tail",
        metrics="payload BER over returned bits; acquisition and decode failures are erasures; higher SNRs after the first all-frame zero-BER point are explicitly marked assumptions",
        early_stop=(; enabled=!smoke, criterion="all scheduled frames decoded with zero payload bit errors",
            action="assume zero BER at every higher configured SNR while retaining marked rows"),
        limitations="one constant scale and CFO per frame; fixed OFDM pilots only select among chirp-derived acquisition candidates; replay windows overlap; zero-BER early stopping assumes monotonic performance above the stopping SNR",
        command=copy(ARGS))
    R.write_json(joinpath(output, "manifest.json"), manifest)

    records = NamedTuple[]
    contexts = NamedTuple[]
    for frame in frames
        payload_seed = settings.seed + 100_000 * capture_id + frame
        noise_seed = settings.seed + 10_000_000 + 100_000 * capture_id + 1000 * hydrophone + frame
        bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
        payload = M.modulate(receiver, bits, settings.fc, settings.fs)
        tx = TwoLFM.wrap(payload, geometry)
        input = R.channel_input(tx, capture.fs, settings.fs)
        guarded = R.apply_capture(capture, input; snapshot=schedule.starts[frame])
        clean = R.modem_output(guarded, capture.fs, settings.fs)
        power = mean(abs2, clean)
        power > 0 && isfinite(power) || error("invalid replay energy")
        unit = randn(MersenneTwister(noise_seed), ComplexF64, length(clean))
        push!(contexts, (; frame, payload_seed, noise_seed, bits, tx, clean, power, unit,
            payload_sha256=R.sha_payload(bits), transmitted_sha256=R.sha_signal(tx),
            replayed_sha256=R.sha_signal(clean)))
    end

    zero_ber_snr = nothing
    open(joinpath(output, "frames.csv"), "w") do io
        for snr in snrs
            snr_records = NamedTuple[]
            for context in contexts
                frame = context.frame
                trace_file = "traces/f$(frame)_s$(Int(snr))_lfm.json"
                receiver_trace = "traces/f$(frame)_s$(Int(snr))_$(receiver_name).json"
                if zero_ber_snr !== nothing
                    assumption = (; status="assumed_zero_ber", evaluated=false,
                        assumed_from_snr_db=zero_ber_snr, target_snr_db=snr)
                    R.write_json(joinpath(output, trace_file), assumption)
                    R.write_json(joinpath(output, receiver_trace),
                        merge(assumption, (; receiver=String(receiver_name))))
                    row = (; configuration=config_id, capture=capture_id, hydrophone,
                        snr_db=snr, frame, receiver=String(receiver_name), snapshot=schedule.starts[frame],
                        payload_seed=context.payload_seed, noise_seed=context.noise_seed,
                        payload_bits=settings.nbits, payload_sha256=context.payload_sha256,
                        transmitted_sha256=context.transmitted_sha256, received_sha256=nothing,
                        corrected_sha256=nothing, noise_sha256=nothing,
                        replayed_sha256=context.replayed_sha256, transmit_samples=length(context.tx),
                        transmit_seconds=length(context.tx) / settings.fs,
                        received_samples=length(context.clean), reference_power=context.power,
                        noise_power=context.power / 10^(snr / 10), acquisition_seconds=0.0,
                        acquired=true, timing_samples=nothing, time_scale=nothing,
                        frequency_offset_hz=nothing, selected_candidate_id="assumed_zero_ber",
                        data_pilots_used=true, trace_file,
                        trace_sha256=R.sha_file(joinpath(output, trace_file)), receiver_trace,
                        receiver_trace_sha256=R.sha_file(joinpath(output, receiver_trace)),
                        evaluated=false, assumed_from_snr_db=zero_ber_snr,
                        status="decoded", bit_errors=0, decoded_bits=settings.nbits,
                        frame_success=true, decode_seconds=0.0, cfo=nothing, error=nothing)
                else
                    noise = sqrt(context.power / 10^(snr / 10)) * context.unit
                    received = context.clean + noise
                started = time_ns()
                acquired = TwoLFM.acquire(received, geometry; fc=settings.fc, pilot_guard=pilot_guard)
                acquisition_seconds = (time_ns() - started) / 1e9
                R.write_json(joinpath(output, trace_file), acquired.diagnostics)
                outcome = if acquired.diagnostics.acquired
                        R.decode(receiver, context.bits, copy(acquired.waveform), settings)
                else
                    (; status="acquisition_error", bit_errors=nothing, decoded_bits=0,
                       frame_success=false, decode_seconds=0.0, cfo=nothing,
                       error="two LFM scores below threshold or search bound reached")
                end
                if acquired.diagnostics.acquired
                    R.record_trace(receiver, String(receiver_name), outcome, joinpath(output, receiver_trace))
                else
                    R.write_json(joinpath(output, receiver_trace), (; status="acquisition_error"))
                end
                row = (; configuration=config_id, capture=capture_id, hydrophone,
                    snr_db=snr, frame, receiver=String(receiver_name), snapshot=schedule.starts[frame],
                        payload_seed=context.payload_seed, noise_seed=context.noise_seed,
                        payload_bits=settings.nbits, payload_sha256=context.payload_sha256,
                        transmitted_sha256=context.transmitted_sha256, received_sha256=R.sha_signal(received),
                    corrected_sha256=R.sha_signal(acquired.waveform), noise_sha256=R.sha_signal(noise),
                        replayed_sha256=context.replayed_sha256, transmit_samples=length(context.tx),
                        transmit_seconds=length(context.tx) / settings.fs, received_samples=length(received),
                        reference_power=context.power, noise_power=mean(abs2, noise), acquisition_seconds,
                    acquired=acquired.diagnostics.acquired, timing_samples=acquired.diagnostics.timing_samples,
                    time_scale=acquired.diagnostics.time_scale,
                    frequency_offset_hz=acquired.diagnostics.frequency_offset_hz,
                    selected_candidate_id=acquired.diagnostics.selected_candidate_id,
                    data_pilots_used=acquired.diagnostics.data_pilots_used,
                    trace_file, trace_sha256=R.sha_file(joinpath(output, trace_file)), receiver_trace,
                        receiver_trace_sha256=R.sha_file(joinpath(output, receiver_trace)),
                        evaluated=true, assumed_from_snr_db=nothing, outcome...)
                end
                isempty(records) && R.write_row(io, keys(row))
                R.write_row(io, values(row)); push!(records, row); push!(snr_records, row)
                flush(io)
            end
            if !smoke && snr != last(snrs) && zero_ber_snr === nothing && observed_zero_ber(snr_records)
                zero_ber_snr = snr
                println("$(receiver_name): $(config_id) red$capture_id h$hydrophone reached zero BER at $(Int(snr)) dB; higher SNRs will be assumed zero")
            end
            println("$(receiver_name): $(config_id) red$capture_id h$hydrophone SNR $(Int(snr)) dB; $(length(records))/$expected rows")
            flush(stdout)
        end
    end
    length(records) == expected || error("incomplete joint-gradient Red12 run")
    for entry in [source.files; own; environment.files]
        R.sha_file(entry.path) == entry.sha256 || error("source changed during run")
    end
    for entry in inputs
        R.sha_file(entry.path) == entry.sha256 || error("input changed during run")
    end
    R.sha_file(config_path) == settings.configuration_sha256 || error("config changed during run")
    aggregate = [begin
        group = filter(r -> (r.capture, r.hydrophone, r.snr_db, r.receiver) ==
            (row.capture, row.hydrophone, row.snr_db, row.receiver), records)
        merge(row, (; evaluated_frames=count(r -> r.evaluated, group),
            assumed_zero_ber_frames=count(r -> !r.evaluated, group)))
    end for row in R.aggregate(records)]
    open(joinpath(output, "aggregate.csv"), "w") do io
        R.write_row(io, keys(first(aggregate)))
        foreach(row -> R.write_row(io, values(row)), aggregate)
    end
    R.write_json(joinpath(output, "completion.json"), (; status="complete", frame_rows=length(records),
        aggregate_rows=length(aggregate), acquisition_failures=count(r -> !r.acquired, records),
        evaluated_rows=count(r -> r.evaluated, records),
        assumed_zero_ber_rows=count(r -> !r.evaluated, records), zero_ber_snr,
        finished_utc=string(now(UTC)), manifest_sha256=R.sha_file(joinpath(output, "manifest.json")),
        frames_sha256=R.sha_file(joinpath(output, "frames.csv")),
        aggregate_sha256=R.sha_file(joinpath(output, "aggregate.csv"))))
    println("Completed: $output")
end

function main(args=ARGS)
    smoke = "--smoke" in args
    values = filter(!=("--smoke"), args)
    length(values) == 6 || error("usage: run.jl CONFIG DATA_DIR OUTPUT CAPTURE HYDROPHONE RECEIVER [--smoke]")
    run(values[1], values[2], values[3], values[6];
        capture_id=parse(Int, values[4]), hydrophone=parse(Int, values[5]), smoke)
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end

end
