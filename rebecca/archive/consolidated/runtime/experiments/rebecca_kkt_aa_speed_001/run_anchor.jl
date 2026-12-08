#!/usr/bin/env julia

module RunRebeccaKKTAAAnchor

using Dates, FFTW, LinearAlgebra, Serialization, SHA, TOML
include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01", "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark

const ATTEMPT_ID = "R3-REBECCA-KKT-AA-SPEED-001"
const ROOT = P.ROOT
const EXTRA_SOURCES = (
    "experiments/jade_awgn/bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/bethe_cccp_anderson.jl",
    "experiments/jade_awgn/test_bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/test_bethe_cccp_anderson.jl",
    "experiments/rebecca_kkt_aa_speed_001/EXPERIMENT_CARD.md",
    "experiments/rebecca_kkt_aa_speed_001/run_anchor.jl",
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

function total_field(trace,field)
    sum(record -> hasproperty(record.bit,field) ? getproperty(record.bit,field) : 0,
        trace.records;init=0)
end

function call_candidate(candidate,frozen,output,label;measured)
    decoder = Base.invokelatest(getfield,candidate,:decode_rebecca_kkt_aa)
    GC.gc(true)
    before = copy(frozen.waveform)
    timed = @timed Base.invokelatest(decoder,frozen.modem,frozen.waveform,
        frozen.settings.nbits,frozen.settings.fc,frozen.settings.fs;
        time_limit=120.0,anderson_inner_limit=80)
    frozen.waveform == before || error("candidate modified the frozen waveform")
    outcome = timed.value
    directory = joinpath(output,measured ? "measured" : "warmup")
    mkpath(directory)
    trace_path = joinpath(directory,"trace.bin")
    payload_path = joinpath(directory,"payload.bin")
    serialize(trace_path,outcome.trace)
    serialize(payload_path,outcome.payload)

    trace = outcome.trace
    trace.attempt_id == ATTEMPT_ID || error("attempt identity changed")
    trace.inner_solver === :anderson_kkt || error("wrong inner solver")
    trace.penalty_beta == 0.0 && trace.temperature == 1.0 &&
        trace.centered_dual === true || error("pure REBECCA objective changed")
    outcome.usable_output && outcome.numerical_valid && outcome.payload !== nothing ||
        error("candidate did not return a usable output: $(outcome.status)")
    outcome.status === :certified_exit && outcome.syndrome == 0 &&
        outcome.known_bits_valid && outcome.crc_valid ||
        error("candidate failed its hard-word certificate")
    P.validate_trace(:candidate,outcome)
    all(record -> record.bit.inner_solver === :anderson_kkt &&
        record.bit.residual <= 1e-7 && record.bit.bp_calls == 0 &&
        record.bit.minsum_calls == 0,trace.records) ||
        error("a belief block violated the exact Anderson contract")

    kkt_maps = total_field(trace,:kkt_maps)
    accepted_outer = trace.accepted_outer
    row = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "label" => label,
        "measured" => measured,
        "status" => String(outcome.status),
        "end_to_end_seconds" => timed.time,
        "solve_seconds" => last(trace.records).elapsed_s,
        "seconds_per_1000_payload_bits" => timed.time*1000/frozen.settings.nbits,
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "accepted_outer" => accepted_outer,
        "initial_objective" => trace.initial_objective,
        "final_objective" => trace.final_objective,
        "payload_sha256" => P.sha_payload(outcome.payload),
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "kkt_maps" => kkt_maps,
        "mean_kkt_maps_per_outer" => kkt_maps/max(accepted_outer,1),
        "kkt_root_iterations" => total_field(trace,:kkt_root_iterations),
        "kkt_check_messages" => total_field(trace,:kkt_check_messages),
        "product_check_messages" => total_field(trace,:product_check_messages),
        "aggregate_fallback_checks" => total_field(trace,:aggregate_fallback_checks),
        "direct_check_fallbacks" => total_field(trace,:direct_check_fallbacks),
        "anderson_attempts" => total_field(trace,:anderson_attempts),
        "anderson_accepted" => total_field(trace,:anderson_accepted),
        "anderson_backtracks" => total_field(trace,:anderson_backtracks),
        "anderson_safeguard_rejections" =>
            total_field(trace,:anderson_safeguard_rejections),
        "anderson_history_resets" => total_field(trace,:anderson_history_resets),
        "fast_moment_safe_checks" => total_field(trace,:fast_moment_safe_checks),
        "fast_moment_fallback_checks" => total_field(trace,:fast_moment_fallback_checks),
        "analytic_evaluations" => total_field(trace,:analytic_evaluations),
        "pattern_evaluations" => total_field(trace,:pattern_evaluations),
    )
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
            belief_solver=:anderson_kkt,belief_inner_limit=80)
        warm,_ = call_candidate(candidate,frozen,output,"warmup";measured=false)
        measured,payload = call_candidate(candidate,frozen,output,"measured";measured=true)
        # Truth is read only after the measured output and trace are durable.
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
            "map_count_hypothesis_passed" =>
                measured["mean_kkt_maps_per_outer"] <= 20.0,
            "claim_boundary" =>
                "one authenticated Red anchor; no BER or population-speed claim",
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
    println("REBECCA exact KKT/Anderson anchor: $status; $output")
    isempty(failure) || println(stderr,failure)
    status == "passed" ? 0 : 2
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaKKTAAAnchor.main())
end
