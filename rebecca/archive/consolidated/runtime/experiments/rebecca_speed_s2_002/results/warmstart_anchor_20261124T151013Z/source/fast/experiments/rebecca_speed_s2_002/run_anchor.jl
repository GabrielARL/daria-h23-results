#!/usr/bin/env julia

module RunRebeccaSpeedS2Anchor

using Dates, FFTW, LinearAlgebra, Serialization, SHA, TOML
include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01", "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark

const ATTEMPT_ID = "R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002"
const ROOT = P.ROOT
const EXTRA_SOURCES = (
    "experiments/rebecca_speed_s2_002/EXPERIMENT_CARD.md",
    "experiments/rebecca_speed_s2_002/run_anchor.jl",
)

sha_file(path) = bytes2hex(open(SHA.sha256,path))

function save_toml(path,value)
    open(path,"w") do io
        TOML.print(io,value;sorted=true)
    end
end

function archive_extra_sources(output)
    for relative in EXTRA_SOURCES
        source = joinpath(ROOT,relative)
        destination = joinpath(output,"source","fast",relative)
        mkpath(dirname(destination))
        cp(source,destination)
        sha_file(source) == sha_file(destination) ||
            error("source copy changed: $relative")
    end
end

function call_candidate(candidate,frozen,output,label;measured)
    decoder = Base.invokelatest(getfield,candidate,:decode_rebecca_speed_s2)
    GC.gc(true)
    before = copy(frozen.waveform)
    timed = @timed Base.invokelatest(decoder,frozen.modem,frozen.waveform,
        frozen.settings.nbits,frozen.settings.fc,frozen.settings.fs;time_limit=120.0)
    frozen.waveform == before || error("candidate modified the frozen waveform")
    outcome = timed.value
    directory = joinpath(output,measured ? "measured" : "warmup")
    mkpath(directory)
    trace_path = joinpath(directory,"trace.bin")
    payload_path = joinpath(directory,"payload.bin")
    serialize(trace_path,outcome.trace)
    serialize(payload_path,outcome.payload)

    outcome.trace.attempt_id == ATTEMPT_ID || error("attempt identity changed")
    outcome.trace.inner_solver === :analytic_sp_newton || error("wrong inner solver")
    outcome.trace.analytic_warm_sweeps == 1 || error("warm-start schedule changed")
    outcome.usable_output && outcome.numerical_valid && outcome.payload !== nothing ||
        error("candidate did not return a usable output: $(outcome.status)")
    outcome.status === :certified_exit && outcome.syndrome == 0 &&
        outcome.known_bits_valid && outcome.crc_valid ||
        error("candidate failed its hard-word certificate")
    P.validate_trace(:candidate,outcome)
    all(record -> record.bit.warm_coordinate_sweeps == 1,outcome.trace.records) ||
        error("a belief block omitted its registered warm-start sweep")
    all(record -> record.bit.bp_calls == 0 && record.bit.minsum_calls == 0,
        outcome.trace.records) || error("candidate invoked hidden decoder work")

    solve_seconds = last(outcome.trace.records).elapsed_s
    work = P.work_totals(outcome.trace)
    warm_messages = sum(record.bit.warm_coordinate_check_messages
        for record in outcome.trace.records)
    warm_roots = sum(record.bit.warm_coordinate_root_iterations
        for record in outcome.trace.records)
    row = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "label" => label,
        "measured" => measured,
        "status" => String(outcome.status),
        "end_to_end_seconds" => timed.time,
        "solve_seconds" => solve_seconds,
        "seconds_per_1000_payload_bits" => timed.time*1000/frozen.settings.nbits,
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "accepted_outer" => outcome.trace.accepted_outer,
        "initial_objective" => outcome.trace.initial_objective,
        "final_objective" => outcome.trace.final_objective,
        "payload_sha256" => P.sha_payload(outcome.payload),
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "warm_coordinate_check_messages" => warm_messages,
        "warm_coordinate_root_iterations" => warm_roots,
    )
    merge!(row,work)
    row,outcome.payload
end

function main(args=ARGS)
    length(args) == 2 && args[1] == "--out" ||
        error("usage: run_anchor.jl --out NEW_OUTPUT_DIRECTORY")
    VERSION == v"1.12.6" && Threads.nthreads() == 1 ||
        error("Julia 1.12.6 and one Julia thread required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    affinity = strip(split(only(filter(line -> startswith(line,"Cpus_allowed_list:"),
        readlines("/proc/self/status"))),':';limit=2)[2])
    occursin(r"^\d+$",affinity) || error("anchor must be pinned to one logical CPU")
    output = abspath(args[2])
    ispath(output) && error("refusing to replace existing output: $output")
    mkpath(output)
    sources = (P.SOURCES...,EXTRA_SOURCES...)
    before_hashes = Dict(name => sha_file(joinpath(ROOT,name)) for name in sources)
    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()
    started = now(UTC)
    try
        P.archive_sources(output,P.DEFAULT_BASELINE_ROOT)
        archive_extra_sources(output)
        _,candidate = P.load_modules(output)
        options = (;out=output,
            evidence=abspath(joinpath(P.PACKAGE_ROOT,"evidence","terminal")),
            baseline=abspath(P.DEFAULT_BASELINE_ROOT),pairs=2,contention=true)
        frozen = P.load_frozen_case(options)
        Base.invokelatest(getfield(candidate,:warmup_cccp);penalty_beta=0.0,
            belief_solver=:analytic_sp_newton,belief_inner_limit=80)
        warm,_ = call_candidate(candidate,frozen,output,"warmup";measured=false)
        measured,payload = call_candidate(candidate,frozen,output,"measured";measured=true)
        # Read truth only after the measured output and trace are durable.
        truth = deserialize(frozen.truth_file)
        P.sha_payload(truth) == P.PAYLOAD_SHA256 || error("truth identity changed")
        errors = count(payload .!= truth)
        errors == 0 || error("candidate returned $errors payload errors")
        frame_gate = measured["end_to_end_seconds"] < 2.0
        normalized_gate = measured["seconds_per_1000_payload_bits"] < 1.0
        result = Dict(
            "warmup" => warm,
            "measured" => measured,
            "payload_errors" => errors,
            "frame_gate_passed" => frame_gate,
            "normalized_gate_passed" => normalized_gate,
            "launch_eligible" => frame_gate || normalized_gate,
            "claim_boundary" => "one authenticated Red anchor; no BER or population-speed claim",
        )
        status = "passed"
    catch err
        failure = sprint(showerror,err,catch_backtrace())
    end
    source_unchanged = Dict(name => sha_file(joinpath(ROOT,name)) for name in sources) ==
        before_hashes
    source_unchanged || (status = "source_changed")
    manifest = Dict(
        "attempt_id" => ATTEMPT_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "omp_threads" => get(ENV,"OMP_NUM_THREADS","unset"),
        "cpu_affinity" => affinity,
        "contention_disclosed" => true,
        "contention_note" => "unrelated Red-curve production worker may be active",
        "source_hashes" => before_hashes,
        "result" => result,
    )
    save_toml(joinpath(output,"manifest.toml"),manifest)
    completion = Dict(
        "attempt_id" => ATTEMPT_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "manifest_sha256" => sha_file(joinpath(output,"manifest.toml")),
    )
    save_toml(joinpath(output,"completion.toml"),completion)
    println("REBECCA S2 warm-start anchor: $status; $output")
    isempty(failure) || println(stderr,failure)
    status == "passed" ? 0 : 2
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaSpeedS2Anchor.main())
end
