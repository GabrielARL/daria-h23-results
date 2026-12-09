#!/usr/bin/env julia
# EXP-04 execution-only adapter. Receiver calls and physical-input generation
# follow the pinned run_paper_curve_completion.jl; no numerical source is edited.
using SHA, TOML, Random, Statistics

length(ARGS) == 4 || error("usage: warm_benchmark.jl SOURCE HISTORICAL_RUN DATA_ROOT OUTPUT")
const SOURCE, HISTORICAL, DATA_ROOT, OUTPUT = abspath.(ARGS)
const RUNNER = joinpath(SOURCE, "scripts/run_paper_curve_completion.jl")
const RUNNER_SHA = "5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611"
const PLAN_SHA = "ce15720450b1896321e35d2aa8159df71cfff43a6f6c7dc8db52b79098d754d3"
bytes2hex(open(sha256, RUNNER)) == RUNNER_SHA || error("runner changed")
bytes2hex(open(sha256, joinpath(HISTORICAL, "plan/manifest.toml"))) == PLAN_SHA || error("plan changed")
include(RUNNER)
const P = PaperCurveCompletion
const ANCHORS = ("n1024-r05-p15-red1-h2", "n2048-p025-red1-h1", "n2048-r05-p15-red1-h3")
# First case warms each configuration. The other cases cover both frames and
# low/high SNR without changing the original 50-update limit or stopping rule.
const CASES = ((1, 18.0), (1, 0.0), (1, 30.0), (2, 0.0), (2, 18.0), (2, 30.0))

function rss_kib()
    line = only(filter(x -> startswith(x, "VmRSS:"), readlines("/proc/self/status")))
    parse(Int, split(line)[2])
end

function run_case(backend, paper, state, spec, measured, geometry, schedule,
                  pilot_guard, capture, hydrophone, frame, snr, directory)
    started = time()
    support, lfm = paper.support, paper.lfm
    payload_seed = 4 + 100_000 * capture + frame
    noise_seed = 4 + 10_000_000 + 100_000 * capture + 1_000 * hydrophone + frame
    payload = rand(MersenneTwister(payload_seed), Bool, state.settings.nbits)
    transmitted = lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,
        payload, state.settings.fc, state.settings.fs), geometry)
    channel_input = support.channel_input(transmitted, measured.fs, state.settings.fs)
    guarded = support.apply_capture(measured, channel_input; snapshot=schedule.starts[frame])
    replayed = support.modem_output(guarded, measured.fs, state.settings.fs)
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise_power = mean(abs2, replayed) / 10.0^(snr / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = lfm.acquire(received, geometry; fc=state.settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("acquisition failed")
    corrected = acquired.waveform
    identity = (; payload_sha256=support.sha_payload(payload),
        transmitted_sha256=support.sha_signal(transmitted),
        replayed_sha256=support.sha_signal(replayed), noise_sha256=support.sha_signal(noise),
        received_sha256=support.sha_signal(received), corrected_sha256=support.sha_signal(corrected),
        snapshot=schedule.starts[frame], payload_seed, noise_seed, payload_bits=spec.payload)
    problem = P.Support.make_problem(backend, state, corrected, spec.known)
    solved = P.Support.solve_problem(backend, state, problem, noise_power,
        spec.payload; updates=50)
    result = solved.result
    truth = backend.R.full_codeword(state.receivers.candidate, state.code, payload).word
    decoded = backend.R.payload_and_framed(state.receivers.candidate,
        state.code, result.word, spec.payload)
    truth_decoded = backend.R.payload_and_framed(state.receivers.candidate,
        state.code, truth, spec.payload)
    errors = count(decoded.payload .!= truth_decoded.payload)
    crc = backend.R.acceptance_predicate(state.receivers.candidate,
        state.code, result.word, spec.payload)
    fixed = all(result.word[problem.fixed] .== problem.fixed_bits[problem.fixed])
    trace = "trace.json"
    support.write_json(joinpath(directory, trace), P.Support.json_safe(result.trace))
    metrics = Dict{String,Any}(string(k) => v for (k, v) in pairs(identity))
    merge!(metrics, Dict("frame"=>frame, "snr_db"=>snr, "bit_errors"=>errors,
        "decoded_bits"=>spec.payload, "payload_ber"=>errors/spec.payload,
        "frame_success"=>errors==0, "crc_valid"=>crc, "syndrome_valid"=>result.syndrome==0,
        "known_bits_valid"=>fixed, "strict_accepted"=>errors==0 && crc && result.syndrome==0 && fixed && result.numerical_status===:passed,
        "maximum_updates"=>50, "updates"=>result.trace.iterations_run,
        "update_attempts"=>result.trace.update_attempts,
        "numerical_status"=>string(result.numerical_status), "numerical_reason"=>string(result.numerical_reason),
        "termination_reason"=>string(result.termination_reason),
        "decode_seconds"=>solved.seconds, "allocated_bytes"=>solved.bytes,
        "cache_valid"=>solved.cache_valid, "decoder_calls"=>0,
        "trace_sha256"=>P.sha_file(joinpath(directory, trace)),
        "case_seconds"=>time()-started, "rss_after_case_kib"=>rss_kib()))
    (; metrics, identity)
end

function run_curve(backend, paper, source, curve_id)
    manifest = TOML.parsefile(joinpath(HISTORICAL, "plan/manifest.toml"))
    P.same_source(manifest["source"], source)
    P.verify_registered_plan(manifest)
    job = only(filter(x -> x["curve_id"] == curve_id, manifest["jobs"]))
    id = job["configuration"]
    capture, hydrophone = Int(job["capture"]), Int(job["hydrophone"])
    packet = realpath(job["baseline_packet"])
    row = (; config=id, capture, hydrophone, curve_id, cases=752)
    P.verify_baseline_packet(row, packet) == job["baseline_hashes"] || error("baseline changed")
    references = P.standard_references(packet)
    policy = P.baseline_signal_policy(packet)
    state = P.receiver_state(id, paper, backend)
    spec = P.CONFIGS[id]
    support, lfm = paper.support, paper.lfm
    capture_entry = backend.R.selected_capture(DATA_ROOT, capture, support)
    capture_entry.sha256 == P.CAPTURE_SHA256[capture] || error("capture changed")
    lfm_config = state.settings.config["lfm"]
    geometry = lfm.Geometry(fs=state.settings.fs, chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]), bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = backend.R.acquisition_guard(state.receivers.jade, state.settings, lfm)
    measured = support.capture_from_dict(support.capture_data(capture_entry.path);
        receiver=hydrophone, name="red_$(capture)")
    probe = lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,
        falses(state.settings.nbits), state.settings.fc, state.settings.fs), geometry)
    channel_samples = length(support.channel_input(probe, measured.fs, state.settings.fs))
    schedule = support.snapshots(measured, channel_samples, state.settings.frames)
    expected = only(P.Frozen.read_csv(joinpath(HISTORICAL, "gates/anchors", curve_id, "frames.csv")))
    for (index, (frame, snr)) in enumerate(CASES)
        directory = joinpath(OUTPUT, curve_id, "f$(frame)_s$(Int(snr))")
        mkpath(directory)
        println("START $curve_id frame=$frame snr=$snr"); flush(stdout)
        outcome = run_case(backend, paper, state, spec, measured, geometry, schedule,
            pilot_guard, capture, hydrophone, frame, snr, directory)
        metrics = outcome.metrics
        P.assert_baseline_identity(references[(snr, frame)], outcome.identity, policy)
        if index == 1
            for (key, value) in metrics
                key in ("decode_seconds", "allocated_bytes", "case_seconds", "rss_after_case_kib") && continue
                haskey(expected, key) || error("unverified anchor field $key")
                string(value) == expected[key] || error("anchor differs at $key")
            end
        end
        merge!(metrics, Dict("curve_id"=>curve_id, "configuration"=>id,
            "capture"=>capture, "hydrophone"=>hydrophone,
            "warmup"=>index==1, "historical_anchor_verified"=>index==1,
            "baseline_signal_policy"=>policy))
        # Drop all case arrays at the function boundary; collect between cases.
        GC.gc(true)
        metrics["rss_after_gc_kib"] = rss_kib()
        P.atomic_terminal_toml(joinpath(directory, "completion.toml"), metrics)
        println("DONE $curve_id frame=$frame snr=$snr seconds=$(metrics["decode_seconds"]) rss_kib=$(metrics["rss_after_gc_kib"])")
        flush(stdout)
    end
    P.verify_baseline_packet(row, packet) == job["baseline_hashes"] || error("baseline changed")
end

ispath(OUTPUT) && error("refusing existing output")
mkpath(OUTPUT)
source = P.source_record()
P.with_paper_fill_route3_lock() do
    backend = Base.invokelatest(P.Frozen.load_backend)
    paper = Base.invokelatest(P.Frozen.load_paper_support_latest)
    for curve_id in ANCHORS
        Base.invokelatest(run_curve, backend, paper, source, curve_id)
        GC.gc(true)
    end
end
P.source_record() == source || error("source changed")
P.atomic_terminal_toml(joinpath(OUTPUT, "completion.toml"), Dict(
    "status"=>"complete", "cases"=>18, "maximum_updates"=>50,
    "runner_sha256"=>RUNNER_SHA, "adapter_sha256"=>P.sha_file(@__FILE__),
    "source"=>P.source_dict(source), "finished_utc"=>P.utc()))
