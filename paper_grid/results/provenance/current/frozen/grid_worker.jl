#!/usr/bin/env julia
# EXP-04 bounded worker. The case function is byte-identical to the benchmark.
using SHA, TOML, Random, Statistics
length(ARGS) == 4 || error("usage: grid_worker.jl SOURCE DATA_ROOT JOB_TOML CASE_ROOT")
const SOURCE, DATA_ROOT, JOB_FILE, OUTPUT = abspath.(ARGS)
const RUNNER = joinpath(SOURCE, "scripts/run_paper_curve_completion.jl")
const RUNNER_SHA = "5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611"
bytes2hex(open(sha256, RUNNER)) == RUNNER_SHA || error("runner changed")
include(RUNNER)
const P = PaperCurveCompletion
const JOB_SHA = P.sha_file(JOB_FILE)
const WORKER_SHA = P.sha_file(@__FILE__)
const MEMORY_OVERLAY_PATH = joinpath(@__DIR__, "memory_overlay.jl")
const MEMORY_OVERLAY_SHA = P.sha_file(MEMORY_OVERLAY_PATH)
include(MEMORY_OVERLAY_PATH)
const MEMORY_INSTALLATION = Ref{Any}(nothing)
const ALLOWED_CONFIGS = Set(["n1024-r05-p025", "n1024-r05-p05", "n1024-r05-p15",
    "n2048-p025", "n2048-p05", "n2048-p15", "n2048-r05-p025",
    "n2048-r05-p05", "n2048-r05-p15"])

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

function run_job(backend, paper, source, job)
    if MEMORY_INSTALLATION[] === nothing
        MEMORY_INSTALLATION[] = EXP04MemoryOverlay.install!(backend)
    end
    id = String(job["configuration"])
    id in ALLOWED_CONFIGS || error("configuration outside EXP-04")
    capture, hydrophone = Int(job["capture"]), Int(job["hydrophone"])
    capture in 1:4 && hydrophone in 1:3 || error("invalid capture/hydrophone")
    curve_id = "$id-red$capture-h$hydrophone"
    curve_id == job["curve_id"] || error("curve identity changed")
    spec = P.CONFIGS[id]
    spec.config_sha256 == job["configuration_sha256"] || error("configuration changed")
    cases = [(Int(pair[1]), Float64(pair[2])) for pair in job["cases"]]
    length(unique(cases)) == length(cases) || error("duplicate cases")
    all(pair -> pair[1] in 1:47 && pair[2] in 0.0:2.0:30.0, cases) || error("case outside grid")
    state = P.receiver_state(id, paper, backend)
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
    packet = get(job, "baseline_packet", "")
    references = isempty(packet) ? nothing : P.standard_references(packet)
    policy = isempty(packet) ? "unavailable" : P.baseline_signal_policy(packet)
    if !isempty(packet)
        row = (; config=id, capture, hydrophone, curve_id, cases=752)
        P.verify_baseline_packet(row, packet) == job["baseline_hashes"] || error("baseline changed")
    end
    for (frame, snr) in cases
        directory = joinpath(OUTPUT, curve_id, "f$(frame)_s$(Int(snr))")
        ispath(directory) && error("refusing to overwrite case: $directory")
        mkpath(directory)
        println("START $curve_id frame=$frame snr=$snr"); flush(stdout)
        outcome = Base.invokelatest(run_case, backend, paper, state, spec, measured, geometry, schedule,
            pilot_guard, capture, hydrophone, frame, snr, directory)
        metrics = outcome.metrics
        if references !== nothing
            P.assert_baseline_identity(references[(snr, frame)], outcome.identity, policy)
        end
        merge!(metrics, Dict("status"=>"complete", "curve_id"=>curve_id, "configuration"=>id,
            "configuration_sha256"=>spec.config_sha256, "capture"=>capture, "hydrophone"=>hydrophone,
            "capture_sha256"=>capture_entry.sha256, "baseline_signal_policy"=>policy,
            "source_commit"=>source.commit, "source_runner_sha256"=>RUNNER_SHA,
            "worker_sha256"=>WORKER_SHA, "memory_overlay_sha256"=>MEMORY_OVERLAY_SHA,
            "job_sha256"=>JOB_SHA, "origin"=>"new"))
        GC.gc(true)
        metrics["rss_after_gc_kib"] = rss_kib()
        open(joinpath(directory, "trace.json"), "r") do io
            P.fsync_file(io, "trace.json")
        end
        P.atomic_terminal_toml(joinpath(directory, "completion.toml"), metrics)
        println("DONE $curve_id frame=$frame snr=$snr seconds=$(metrics["decode_seconds"]) rss_kib=$(metrics["rss_after_gc_kib"])")
        flush(stdout)
    end
    length(cases)
end

source = P.source_record()
job_file = TOML.parsefile(JOB_FILE)
job_file["worker_sha256"] == WORKER_SHA || error("worker differs from job")
job_file["source_commit"] == source.commit || error("source differs from job")
completed = P.with_paper_fill_route3_lock() do
    backend = Base.invokelatest(P.Frozen.load_backend)
    paper = Base.invokelatest(P.Frozen.load_paper_support_latest)
    count = 0
    for job in job_file["jobs"]
        count += Base.invokelatest(run_job, backend, paper, source, job)
        GC.gc(true)
    end
    count
end
P.source_record() == source || error("source changed")
P.sha_file(JOB_FILE) == JOB_SHA || error("job changed")
P.sha_file(@__FILE__) == WORKER_SHA || error("worker changed")
P.sha_file(MEMORY_OVERLAY_PATH) == MEMORY_OVERLAY_SHA || error("memory overlay changed")
P.atomic_terminal_toml(JOB_FILE * ".completion.toml", Dict(
    "status"=>"complete", "cases"=>completed, "maximum_updates"=>50,
    "job_sha256"=>JOB_SHA, "worker_sha256"=>WORKER_SHA,
    "memory_overlay_sha256"=>MEMORY_OVERLAY_SHA,
    "source"=>P.source_dict(source), "finished_utc"=>P.utc()))
