#!/usr/bin/env julia
module JointGradientRed1H1Replay
using TOML, Dates, Random, Statistics, LinearAlgebra, FFTW
include(joinpath(@__DIR__, "..", "two_lfm", "run.jl"))
const T = TwoLFMCampaign
const R = T.R
const M = T.M
const RECEIVERS = ("receiver3", "receiver4", "receiver5")
const FACADES = Dict("receiver3" => :JunaReceiver3,
                     "receiver4" => :JunaReceiver4,
                     "receiver5" => :JunaReceiver5)
include(joinpath(@__DIR__, "replay_contract.jl"))

function corrected_samples(received, geometry, row)
    row["acquired"] || return zeros(ComplexF64, geometry.packet_samples)
    scale = row["time_scale"]
    drift = (scale - 1) * geometry.tail_start
    1 + drift / geometry.tail_start == scale || error("archived scale cannot be reproduced exactly")
    T.TwoLFM.correct(received, geometry,
        [row["timing_samples"], drift, row["frequency_offset_hz"]])
end

function make_receiver(name::String, modem)
    name in RECEIVERS || error("unsupported receiver $name")
    receiver = getfield(R.JunaCore, FACADES[name]).Modulation(; R.constructor_options(modem)...)
    receiver.mode == Symbol(name) || error("wrong receiver mode for $name")
    receiver.baseline_likelihood == :legacy || error("$name must retain the gradient receiver likelihood")
    isvalid(receiver, settings_fc[], settings_fs[]) || error("invalid $name geometry")
    receiver
end

const settings_fc = Ref{Float64}(NaN)
const settings_fs = Ref{Float64}(NaN)

function run(config_path, cases_path, data_dir, output; verify_only=false)
    reference = TOML.parsefile(cases_path)
    receiver_name = reference["receiver"]
    if !verify_only
        get(reference, "launch_authorized", false) &&
            get(ENV, "JUNA_JOINT_GRADIENT_LAUNCH_AUTHORIZED", "false") == "true" ||
            error("joint-gradient launch is not authorized; use the queue launcher after publication")
    end
    receiver_name in RECEIVERS || error("unsupported receiver $receiver_name")
    VERSION == v"1.12.6" || error("joint-gradient comparison requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("joint-gradient comparison requires one Julia thread")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    cross_platform = reference["reference_kernel"] != string(Sys.KERNEL)
    rows = reference["cases"]
    length(rows) == 752 || error("reference must contain 47 frames and 16 SNR values")
    length(Set((r["frame"], r["snr_db"]) for r in rows)) == 752 || error("duplicate reference cases")
    Set((r["frame"], r["snr_db"]) for r in rows) == Set(Iterators.product(1:47, 0:2:30)) ||
        error("wrong reference frame/SNR matrix")
    settings = R.read_configuration(config_path)
    settings.configuration_sha256 == reference["reference_hashes"]["config.toml"] || error("reference configuration hash differs")
    all(row["payload_bits"] == settings.nbits && row["capture"] == reference["capture"] &&
        row["hydrophone"] == reference["hydrophone"] for row in rows) || error("reference row geometry differs")
    modem = settings.modem
    (modem["nc"], modem["np"], modem["ldpc_n"], modem["ldpc_k"], modem["ldpc_npc"],
     modem["frame_ofdm_symbols"], modem["frame_duration_s"]) == (1024,512,10200,2550,14,5,1) ||
        error("queued comparison must retain the archived N1024R3 geometry")
    settings_fc[] = settings.fc; settings_fs[] = settings.fs
    receiver = make_receiver(receiver_name, modem)
    T.check_ldpc_identity(R.code_evidence(receiver))
    inputs = R.check_inputs(data_dir)
    capture_id, hydrophone = reference["capture"], reference["hydrophone"]
    capture_id == 1 && hydrophone == 1 || error("this queue is only Red 1 / hydrophone 1")
    capture = R.capture_from_dict(R.capture_data(inputs[capture_id].path);
        receiver=hydrophone, name="red_$capture_id")
    lfm = settings.config["lfm"]
    geometry = T.TwoLFM.Geometry(; fs=settings.fs, chirp_samples=lfm["chirp_samples"],
        guard_samples=lfm["guard_samples"], bandwidth=lfm["bandwidth_fraction"])
    verify_only && (rows = rows[1:1])
    output = R.make_output(output)
    source = R.source_evidence()
    portable_files = [merge(entry, (; archive=JointGradientRed1H1Contract.source_archive(
        replace(relpath(entry.path, source.repository), '\\' => '/')))) for entry in source.files]
    source = merge(source, (; files=portable_files))
    source = merge(source, (; commit=get(ENV,"JUNA_TWO_LFM_SOURCE_COMMIT",source.commit),
        dirty_state=get(ENV,"JUNA_TWO_LFM_SOURCE_DIRTY",source.dirty_state)))
    environment = R.environment_evidence()
    own = [(; path=joinpath(@__DIR__, file), sha256=R.sha_file(joinpath(@__DIR__, file)),
        archive="source/joint_gradient_red1_h1/" * file)
        for file in ("run.jl", "replay_contract.jl", "queue.py", "compare.py", "plan.json", "QUEUE.md", "baseline_reference.csv")]
    for file in ("run.jl", "frontend.jl", "receiver5_queue.py", "publish_incremental.py")
        path = joinpath(@__DIR__, "..", "two_lfm", file)
        push!(own, (; path, sha256=R.sha_file(path), archive="source/two_lfm/" * file))
    end
    tracking = joinpath(@__DIR__, "..", "receiver_diagnostics", "tracking.jl")
    push!(own, (; path=tracking, sha256=R.sha_file(tracking), archive="source/receiver_diagnostics/tracking.jl"))
    R.archive_files(output, [source.files; environment.files; own])
    cp(config_path, joinpath(output,"config.toml")); cp(cases_path, joinpath(output,"reference_cases.toml"))
    records = NamedTuple[]
    warmup = NamedTuple[]
    if !verify_only
        warmbits = rand(MersenneTwister(26091235 + parse(Int, receiver_name[end:end])), Bool, settings.nbits)
        clean = M.modulate(receiver, warmbits, settings.fc, settings.fs)
        outcome = R.decode(receiver, warmbits, copy(clean), settings)
        outcome.frame_success || error("$receiver_name clean payload roundtrip failed")
        push!(warmup, (; receiver=receiver_name, errors=outcome.bit_errors))
    end
    open(joinpath(output,"frames.csv"), "w") do io
        for frame in sort(unique(r["frame"] for r in rows))
            group = filter(r -> r["frame"] == frame, rows)
            JointGradientRed1H1Contract.replay_fields_match(group)
            first_row = first(group)
            bits = rand(MersenneTwister(first_row["payload_seed"]), Bool, settings.nbits)
            payload = M.modulate(receiver, bits, settings.fc, settings.fs)
            tx = T.TwoLFM.wrap(payload, geometry)
            channel_input = R.channel_input(tx, capture.fs, settings.fs)
            guarded = R.apply_capture(capture, channel_input; snapshot=first_row["snapshot"])
            clean = R.modem_output(guarded, capture.fs, settings.fs)
            power = mean(abs2, clean)
            unit = randn(MersenneTwister(first_row["noise_seed"]), ComplexF64, length(clean))
            for archived in group
                snr = archived["snr_db"]
                noise = sqrt(power / 10^(snr/10)) * unit
                received = clean + noise
                corrected = corrected_samples(received, geometry, archived)
                hashes = (; payload_sha256=R.sha_payload(bits), transmitted_sha256=R.sha_signal(tx),
                    replayed_sha256=R.sha_signal(clean), noise_sha256=R.sha_signal(noise),
                    received_sha256=R.sha_signal(received), corrected_sha256=R.sha_signal(corrected))
                for (name, value) in pairs(hashes)
                    value == archived[string(name)] || (cross_platform && name != :payload_sha256) ||
                        error("same-platform reference sample mismatch: $name, frame $frame, SNR $snr")
                end
                isapprox(power, archived["reference_power"]; rtol=1e-12, atol=1e-30) || error("replay power differs")
                isapprox(mean(abs2,noise), archived["noise_power"]; rtol=1e-12, atol=1e-30) || error("noise power differs")
                sample_hashes_match = all(value == archived[string(name)] for (name,value) in pairs(hashes))
                reference_samples = (; (Symbol("reference_", name) => archived[string(name)] for name in keys(hashes))...)
                if verify_only
                    println("Verified replay samples for $receiver_name without decoding; exact hashes: $sample_hashes_match")
                    continue
                end
                outcome = archived["acquired"] ? R.decode(receiver,bits,copy(corrected),settings) :
                    (; status="acquisition_error", bit_errors=nothing, decoded_bits=0, frame_success=false,
                       decode_seconds=0.0, cfo=nothing, error="archived common LFM acquisition failed")
                trace_path = "traces/f$(frame)_s$(Int(snr))_$(receiver_name).json"
                mkpath(joinpath(output,"traces"))
                if archived["acquired"]
                    R.record_trace(receiver,receiver_name,outcome,joinpath(output,trace_path))
                else
                    R.write_json(joinpath(output,trace_path),(; status="acquisition_error"))
                end
                row = (; capture=capture_id, hydrophone, frame, snr_db=snr, receiver=receiver_name,
                    snapshot=archived["snapshot"], payload_seed=archived["payload_seed"], noise_seed=archived["noise_seed"],
                    payload_bits=settings.nbits, hashes..., reference_samples..., sample_hashes_match,
                    transmit_samples=length(tx), transmit_seconds=length(tx)/settings.fs, received_samples=length(received),
                    reference_power=power, noise_power=mean(abs2,noise), acquired=archived["acquired"],
                    timing_samples=archived["timing_samples"], time_scale=archived["time_scale"],
                    frequency_offset_hz=archived["frequency_offset_hz"], reference_trace_sha256=archived["trace_sha256"],
                    receiver_trace=trace_path, receiver_trace_sha256=R.sha_file(joinpath(output,trace_path)), outcome...)
                isempty(records) && R.write_row(io, keys(row))
                R.write_row(io, values(row)); push!(records,row)
            end
            flush(io)
            println("$receiver_name only: red$capture_id h$hydrophone frame $frame; $(length(records))/752"); flush(stdout)
        end
    end
    verify_only && return
    length(records) == 752 || error("incomplete receiver matrix")
    manifest = (; schema_version=1, study="joint_gradient_red1_h1", scope="full", machine=gethostname(),
        configuration=settings.config, configuration_sha256=settings.configuration_sha256,
        matrix=(; capture=capture_id, hydrophone, receivers=[receiver_name], frame_indices=collect(1:47),
            snr_db=collect(0:2:30), frame_rows=752), source, environment, frontend_source=own, inputs, warmup,
        reference_job=reference["job_id"], reference_hashes=reference["reference_hashes"],
        reference_cases_sha256=R.sha_file(cases_path), reference_kernel=reference["reference_kernel"],
        comparison_reuse=["standard", "partial_fft"],
        acquisition="Archived common LFM acquisition decision, timing, scale and CFO are reused.",
        sample_identity="Same-platform sample hashes must match. Different-platform mismatches retain both hashes and an explicit flag.",
        limitations="Different-platform hash differences do not bound per-sample error. Replay and noise powers agree within relative tolerance 1e-12. Replay windows overlap.",
        created_utc=string(now(UTC)))
    R.write_json(joinpath(output,"manifest.json"),manifest)
    aggregate = R.aggregate(records)
    open(joinpath(output,"aggregate.csv"), "w") do io
        R.write_row(io, keys(first(aggregate)))
        foreach(row -> R.write_row(io,values(row)), aggregate)
    end
    for entry in [source.files; environment.files; own; inputs]
        R.sha_file(entry.path) == entry.sha256 || error("source or input changed during run")
    end
    R.sha_file(config_path) == settings.configuration_sha256 || error("configuration changed during run")
    R.sha_file(cases_path) == manifest.reference_cases_sha256 || error("reference changed during run")
    R.write_json(joinpath(output,"completion.json"), (; status="complete", frame_rows=length(records),
        aggregate_rows=length(aggregate), finished_utc=string(now(UTC)),
        manifest_sha256=R.sha_file(joinpath(output,"manifest.json")), frames_sha256=R.sha_file(joinpath(output,"frames.csv")),
        aggregate_sha256=R.sha_file(joinpath(output,"aggregate.csv"))))
end

if abspath(PROGRAM_FILE) == @__FILE__
    positional = filter(!=("--verify-only"), ARGS)
    length(positional) == 4 || error("usage: run.jl CONFIG CASES DATA_DIR OUTPUT [--verify-only]")
    run(positional...; verify_only="--verify-only" in ARGS)
end
end
