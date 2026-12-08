#!/usr/bin/env julia
using Dates, Random, Statistics, LinearAlgebra, FFTW

repo = abspath(ARGS[1])
config_path = abspath(ARGS[2])
data_dir = abspath(ARGS[3])
output_arg = abspath(ARGS[4])
receiver_name = ARGS[5]
capture_id = parse(Int, ARGS[6])
hydrophone = parse(Int, ARGS[7])
frames = [parse(Int, x) for x in split(ARGS[8], ",") if !isempty(x)]

include(joinpath(repo, "experiments", "joint_gradient_red12", "run.jl"))
const JG = Main.JointGradientRed12Campaign
const T = JG.T
const R = JG.R
const M = JG.M
const TwoLFM = JG.TwoLFM

VERSION == v"1.12.6" || error("repair run requires Julia 1.12.6")
Threads.nthreads() == 1 || error("repair run requires one Julia thread")
BLAS.set_num_threads(1); FFTW.set_num_threads(1)

settings = R.read_configuration(config_path)
config_id = splitext(basename(String(config_path)))[1]
JG.check_geometry(settings)
receiver = JG.make_receiver(receiver_name, settings)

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
warm_result.frame_success || error("$(receiver_name) clean two-LFM roundtrip failed")
T.check_ldpc_identity(R.code_evidence(receiver))

inputs = R.check_inputs(data_dir)
data = R.capture_data(inputs[capture_id].path)
capture = R.capture_from_dict(data; receiver=hydrophone, name="red_$(capture_id)")
channel_samples = length(R.channel_input(warm_tx, capture.fs, settings.fs))
schedule = R.snapshots(capture, channel_samples, settings.frames)
all(1 .<= frames .<= settings.frames) || error("frame outside matrix")

source = R.source_evidence()
environment = R.environment_evidence()
source = merge(source, (; commit=get(ENV, "JUNA_JOINT_GRADIENT_RED12_SOURCE_COMMIT", source.commit),
    dirty_state=get(ENV, "JUNA_JOINT_GRADIENT_RED12_SOURCE_DIRTY", source.dirty_state)))

output = R.make_output(output_arg)
cp(config_path, joinpath(output, "config.toml"))

pilot = R.pilot_evidence(receiver)
code = R.code_evidence(receiver)
manifest = (; schema_version=1, study="joint_gradient_red12_frame_repair", scope="subset",
    created_utc=string(now(UTC)), machine=gethostname(), configuration=settings.config,
    configuration_sha256=settings.configuration_sha256, source, environment, inputs,
    geometry=(; fs=geometry.fs, packet_samples=geometry.packet_samples, frame_seconds=1.0,
        chirp_samples_each=geometry.chirp_samples, guard_samples_each=geometry.guard_samples,
        payload_start=geometry.payload_start, payload_samples=geometry.payload_samples,
        tail_start=geometry.tail_start, lfm_bandwidth_hz=geometry.bandwidth * geometry.fs,
        chirps=["up", "down"], envelope="Hann", lfm_mean_power="same as occupied OFDM payload",
        ofdm_symbols=settings.modem["frame_ofdm_symbols"], ofdm_pilot_fraction=pilot.coded_pilot_fraction,
        payload_bits=settings.nbits),
    pilot_layout=pilot, ldpc_code=code,
    matrix=(; configuration=config_id, capture=capture_id, hydrophone, receiver=String(receiver_name),
        frame_indices=frames, snr_db=settings.snrs, frame_rows=length(frames) * length(settings.snrs)),
    schedule, acquisition=(; candidate_selector="excluded_frequency_pilots", relative_margin=0.0,
        uses_payload_decisions=false, uses_decoder_feedback=false),
    receiver_origin="subset repair replay; LFM acquisition uses fixed pilot tones to choose among chirp candidates",
    noise_reference="mean noiseless complete guarded replay power including chirps, guards and channel tail",
    metrics="payload BER over returned bits; acquisition and decode failures are erasures",
    limitations="subset rows only; merge into compact package for full matrix validation",
    command=copy(ARGS))
R.write_json(joinpath(output, "manifest.json"), manifest)

records = NamedTuple[]
open(joinpath(output, "frames.csv"), "w") do io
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
        for snr in settings.snrs
            noise = sqrt(power / 10^(snr / 10)) * unit
            received = clean + noise
            started = time_ns()
            acquired = TwoLFM.acquire(received, geometry; fc=settings.fc, pilot_guard=pilot_guard)
            acquisition_seconds = (time_ns() - started) / 1e9
            trace_file = "traces/f$(frame)_s$(Int(snr))_lfm.json"
            R.write_json(joinpath(output, trace_file), acquired.diagnostics)
            outcome = if acquired.diagnostics.acquired
                R.decode(receiver, bits, copy(acquired.waveform), settings)
            else
                (; status="acquisition_error", bit_errors=nothing, decoded_bits=0,
                   frame_success=false, decode_seconds=0.0, cfo=nothing,
                   error="two LFM scores below threshold or search bound reached")
            end
            receiver_trace = "traces/f$(frame)_s$(Int(snr))_$(receiver_name).json"
            if acquired.diagnostics.acquired
                R.record_trace(receiver, String(receiver_name), outcome, joinpath(output, receiver_trace))
            else
                R.write_json(joinpath(output, receiver_trace), (; status="acquisition_error"))
            end
            row = (; configuration=config_id, capture=capture_id, hydrophone,
                snr_db=snr, frame, receiver=String(receiver_name), snapshot=schedule.starts[frame],
                payload_seed, noise_seed, payload_bits=settings.nbits, payload_sha256=R.sha_payload(bits),
                transmitted_sha256=R.sha_signal(tx), received_sha256=R.sha_signal(received),
                corrected_sha256=R.sha_signal(acquired.waveform), noise_sha256=R.sha_signal(noise),
                replayed_sha256=R.sha_signal(clean), transmit_samples=length(tx),
                transmit_seconds=length(tx) / settings.fs, received_samples=length(received),
                reference_power=power, noise_power=mean(abs2, noise), acquisition_seconds,
                acquired=acquired.diagnostics.acquired, timing_samples=acquired.diagnostics.timing_samples,
                time_scale=acquired.diagnostics.time_scale,
                frequency_offset_hz=acquired.diagnostics.frequency_offset_hz,
                selected_candidate_id=acquired.diagnostics.selected_candidate_id,
                data_pilots_used=acquired.diagnostics.data_pilots_used,
                trace_file, trace_sha256=R.sha_file(joinpath(output, trace_file)), receiver_trace,
                receiver_trace_sha256=R.sha_file(joinpath(output, receiver_trace)), outcome...)
            isempty(records) && R.write_row(io, keys(row))
            R.write_row(io, values(row)); push!(records, row)
            println("$(receiver_name): $(config_id) red$(capture_id) h$(hydrophone) frame $(frame) snr $(snr); bit_errors=$(row.bit_errors); foff=$(row.frequency_offset_hz); cand=$(row.selected_candidate_id)")
            flush(stdout)
        end
    end
end
aggregate = R.aggregate(records)
open(joinpath(output, "aggregate.csv"), "w") do io
    R.write_row(io, keys(first(aggregate)))
    foreach(row -> R.write_row(io, values(row)), aggregate)
end
R.write_json(joinpath(output, "completion.json"), (; status="complete", frame_rows=length(records),
    aggregate_rows=length(aggregate), acquisition_failures=count(r -> !r.acquired, records),
    finished_utc=string(now(UTC)), manifest_sha256=R.sha_file(joinpath(output, "manifest.json")),
    frames_sha256=R.sha_file(joinpath(output, "frames.csv")),
    aggregate_sha256=R.sha_file(joinpath(output, "aggregate.csv"))))
println("Completed repair rows: $output")
