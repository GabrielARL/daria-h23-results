#!/usr/bin/env julia

module RunRebeccaFastLBFGSAnchor

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML

include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01",
    "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark

const ATTEMPT_ID = "R3-REBECCA-FAST-LBFGS-SPEED-001"
const CASE_ID = P.CASE_ID
const ROOT = P.ROOT
const DEFAULT_EVIDENCE = joinpath(P.PACKAGE_ROOT, "evidence", "terminal")
const INNER_LIMIT = 80
const TIME_LIMIT_SECONDS = 120.0

const REQUIRED_EXPERIMENT_SOURCES = (
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_awgn/bethe_cccp_coordinate.jl",
    "experiments/jade_awgn/bethe_cccp_analytic_newton.jl",
    "experiments/jade_awgn/bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/bethe_cccp_anderson.jl",
    "experiments/jade_awgn/bethe_cccp_fast_lbfgs.jl",
    "experiments/jade_awgn/test_bethe_cccp_analytic_newton.jl",
    "experiments/jade_awgn/test_bethe_cccp_coordinate.jl",
    "experiments/jade_awgn/test_bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/test_bethe_cccp_fast_lbfgs.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_coupled.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/jade_red12/bethe_cccp_receiver.jl",
    "experiments/jade_red12/test_bethe_cccp_coupled.jl",
    "experiments/jade_red12/test_bethe_cccp_receiver.jl",
    "experiments/rebecca_fast_exact_01/run_paired_benchmark.jl",
    "experiments/rebecca_fast_lbfgs_speed_001/EXPERIMENT_CARD.md",
    "experiments/rebecca_fast_lbfgs_speed_001/run_anchor.jl",
)

const EVIDENCE_FILES = (
    "config.toml",
    "input_identity.toml",
    joinpath("inputs", "acquired_samples.bin"),
    joinpath("truth", "transmitted_bits.bin"),
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function save_toml(path, value)
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
    end
end

function discover_sources()
    names = Set{String}(("Project.toml", "Manifest.toml",
        REQUIRED_EXPERIMENT_SOURCES...))
    source_root = joinpath(ROOT, "src")
    isdir(source_root) || error("runtime src directory is absent: $source_root")
    for (directory, _, files) in walkdir(source_root), name in files
        endswith(name, ".jl") || continue
        push!(names, relpath(joinpath(directory, name), ROOT))
    end
    result = sort!(collect(names))
    isempty(filter(name -> startswith(name, "src$(Base.Filesystem.path_separator)"),
        result)) && error("no live src/**/*.jl files discovered")
    for relative in result
        isfile(joinpath(ROOT, relative)) || error("missing source file: $relative")
    end
    result
end

source_hashes(names) = Dict(name => sha_file(joinpath(ROOT, name)) for name in names)

function copy_checked(source, destination)
    isfile(source) || error("missing file to archive: $source")
    mkpath(dirname(destination))
    cp(source, destination; force=false)
    sha_file(source) == sha_file(destination) || error("archive copy changed: $source")
end

function archive_sources(output, names)
    destination_root = joinpath(output, "source", "runtime")
    for relative in names
        copy_checked(joinpath(ROOT, relative), joinpath(destination_root, relative))
    end
    destination_root
end

function evidence_paths(root)
    Dict(relative => joinpath(root, relative) for relative in EVIDENCE_FILES)
end

function evidence_hashes(root)
    paths = evidence_paths(root)
    for (relative, path) in paths
        isfile(path) || error("missing anchor evidence: $relative")
    end
    Dict(relative => sha_file(path) for (relative, path) in paths)
end

function archive_evidence(output, evidence_root)
    destination_root = joinpath(output, "evidence")
    hashes = evidence_hashes(evidence_root)
    for relative in EVIDENCE_FILES
        copy_checked(joinpath(evidence_root, relative),
            joinpath(destination_root, relative))
    end
    evidence_hashes(destination_root) == hashes || error("archived evidence changed")
    destination_root, hashes
end

function load_candidate(source_root)
    receiver = joinpath(source_root, "experiments", "jade_red12",
        "bethe_cccp_receiver.jl")
    isfile(receiver) || error("archived candidate receiver is absent")
    container = Module(:RebeccaFastLBFGSAnchorCandidate)
    Base.include(container, receiver)
    Base.invokelatest(getfield, container, :BetheCCCPReceiver)
end

function cpu_affinity()
    line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
        readlines("/proc/self/status")))
    strip(split(line, ':'; limit=2)[2])
end

function bit_total(trace, field)
    hasproperty(trace, :records) || return 0
    total = 0
    for record in trace.records
        hasproperty(record, :bit) || continue
        bit = record.bit
        hasproperty(bit, field) || continue
        total += try
            Int(getproperty(bit, field))
        catch
            0
        end
    end
    total
end

function bit_maximum(trace, field; default=0.0)
    hasproperty(trace, :records) || return default
    found = false
    result = -Inf
    for record in trace.records
        hasproperty(record, :bit) || continue
        bit = record.bit
        hasproperty(bit, field) || continue
        value = try
            Float64(getproperty(bit, field))
        catch
            continue
        end
        result = max(result, value)
        found = true
    end
    found ? result : default
end

function safe_property(convert, object, field, default)
    hasproperty(object, field) || return default
    try
        convert(getproperty(object, field))
    catch
        default
    end
end

function safe_payload_hash(payload)
    payload === nothing && return ""
    try
        P.sha_payload(payload)
    catch
        "unavailable"
    end
end

function last_solve_seconds(records)
    isempty(records) && return 0.0
    safe_property(Float64, last(records), :elapsed_s, 0.0)
end

function raw_measurement(timed, outcome, trace_path, payload_path, payload_bits,
                         label, measured)
    trace = hasproperty(outcome, :trace) ? outcome.trace : nothing
    payload = hasproperty(outcome, :payload) ? outcome.payload : nothing
    records = trace === nothing || !hasproperty(trace, :records) ? () : trace.records
    Dict{String,Any}(
        "attempt_id" => trace === nothing ? "" :
            safe_property(String, trace, :attempt_id, ""),
        "case_id" => CASE_ID,
        "label" => label,
        "measured" => measured,
        "decoder_status" => safe_property(String, outcome, :status, "missing"),
        "usable_output" => safe_property(Bool, outcome, :usable_output, false),
        "numerical_valid" => safe_property(Bool, outcome, :numerical_valid, false),
        "syndrome" => safe_property(Int, outcome, :syndrome, -1),
        "known_bits_valid" => safe_property(Bool, outcome, :known_bits_valid, false),
        "crc_valid" => safe_property(Bool, outcome, :crc_valid, false),
        "end_to_end_seconds" => timed.time,
        "seconds_per_1000_payload_bits" => timed.time * 1000 / payload_bits,
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "solve_seconds" => last_solve_seconds(records),
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "payload_output_sha256" => safe_payload_hash(payload),
        "inner_solver" => trace === nothing ? "" :
            safe_property(String, trace, :inner_solver, ""),
        "accepted_outer" => trace === nothing ? 0 :
            safe_property(Int, trace, :accepted_outer, 0),
        "initial_objective" => trace === nothing ? 0.0 :
            safe_property(Float64, trace, :initial_objective, 0.0),
        "final_objective" => trace === nothing ? 0.0 :
            safe_property(Float64, trace, :final_objective, 0.0),
        "max_marginal_residual" => trace === nothing ? Inf :
            bit_maximum(trace, :residual; default=Inf),
        "max_gradient_norm" => trace === nothing ? Inf :
            bit_maximum(trace, :gradient_norm; default=Inf),
        "inner_iterations" => trace === nothing ? 0 : bit_total(trace, :inner_iterations),
        "dual_evaluations" => trace === nothing ? 0 : bit_total(trace, :dual_evaluations),
        "analytic_evaluations" => trace === nothing ? 0 :
            bit_total(trace, :analytic_evaluations),
        "pattern_evaluations" => trace === nothing ? 0 :
            bit_total(trace, :pattern_evaluations),
        "warm_coordinate_sweeps" => trace === nothing ? 0 :
            bit_total(trace, :warm_coordinate_sweeps),
        "warm_coordinate_root_iterations" => trace === nothing ? 0 :
            bit_total(trace, :warm_coordinate_root_iterations),
        "warm_coordinate_check_messages" => trace === nothing ? 0 :
            bit_total(trace, :warm_coordinate_check_messages),
        "fast_moment_safe_checks" => trace === nothing ? 0 :
            bit_total(trace, :fast_moment_safe_checks),
        "fast_moment_fallback_checks" => trace === nothing ? 0 :
            bit_total(trace, :fast_moment_fallback_checks),
        "lbfgs_stored_pairs" => trace === nothing ? 0 :
            bit_total(trace, :lbfgs_stored_pairs),
        "lbfgs_history_resets" => trace === nothing ? 0 :
            bit_total(trace, :lbfgs_history_resets),
        "lbfgs_line_search_backtracks" => trace === nothing ? 0 :
            bit_total(trace, :lbfgs_line_search_backtracks),
    )
end

function strict_validate(outcome, frozen)
    hasproperty(outcome, :trace) || error("candidate returned no trace")
    trace = outcome.trace
    trace.attempt_id == ATTEMPT_ID || error("attempt identity changed")
    trace.inner_solver === :fast_lbfgs || error("wrong inner solver")
    trace.penalty_beta == 0.0 && trace.temperature == 1.0 &&
        trace.centered_dual === true || error("pure REBECCA objective changed")
    trace.analytic_warm_sweeps == 1 || error("coordinate warm-start schedule changed")
    outcome.usable_output && outcome.numerical_valid && outcome.payload !== nothing ||
        error("candidate did not return a usable output: $(outcome.status)")
    outcome.status === :certified_exit && outcome.syndrome == 0 &&
        outcome.known_bits_valid && outcome.crc_valid ||
        error("candidate failed its hard-word certificate")
    length(outcome.payload) == frozen.settings.nbits || error("payload length changed")

    trace.bp_calls == 0 && trace.minsum_calls == 0 &&
        trace.decoder_derivative_calls == 0 ||
        error("candidate trace reports forbidden decoder work")
    trace.decoder_audit.bp_calls == 0 && all(iszero, values(trace.decoder_audit.work)) ||
        error("decoder audit reports hidden message work")
    P.validate_trace(:candidate, outcome)
    all(record -> record.accepted && record.bit.inner_solver === :fast_lbfgs &&
        record.bit.residual <= 1e-7 && record.bit.pattern_evaluations >= 1 &&
        record.bit.bp_calls == 0 && record.bit.minsum_calls == 0 &&
        (!hasproperty(record.bit, :decoder_derivative_calls) ||
            record.bit.decoder_derivative_calls == 0) &&
        (!hasproperty(record.bit, :fallback_outputs) ||
            record.bit.fallback_outputs == 0), trace.records) ||
        error("a retained belief block violated the exact L-BFGS contract")
    nothing
end

function call_candidate(candidate, frozen, output, label; measured)
    decoder = Base.invokelatest(getfield, candidate, :decode_rebecca_fast_lbfgs)
    directory = joinpath(output, measured ? "measured" : "warmup")
    mkpath(directory)
    GC.gc(true)
    before = copy(frozen.waveform)
    timed = @timed Base.invokelatest(decoder, frozen.modem, frozen.waveform,
        frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs;
        time_limit=TIME_LIMIT_SECONDS, lbfgs_inner_limit=INNER_LIMIT)
    outcome = timed.value

    # Returned output is durable before any certificate, input-mutation, or
    # truth check.  This preserves timing evidence even for a failed attempt.
    trace_path = joinpath(directory, "trace.bin")
    payload_path = joinpath(directory, "payload.bin")
    serialize(trace_path, hasproperty(outcome, :trace) ? outcome.trace : nothing)
    serialize(payload_path, hasproperty(outcome, :payload) ? outcome.payload : nothing)
    raw = raw_measurement(timed, outcome, trace_path, payload_path,
        frozen.settings.nbits, label, measured)
    save_toml(joinpath(directory, "raw_measurement.toml"), raw)

    frozen.waveform == before || error("candidate modified the frozen waveform")
    strict_validate(outcome, frozen)
    validated = copy(raw)
    validated["strict_validation_passed"] = true
    save_toml(joinpath(directory, "validated_measurement.toml"), validated)
    validated, outcome.payload, outcome.trace
end

function artifact_hashes(output)
    result = Dict{String,String}()
    for (directory, _, files) in walkdir(output), name in sort(files)
        relative = relpath(joinpath(directory, name), output)
        relative == "completion.toml" && continue
        result[relative] = sha_file(joinpath(directory, name))
    end
    result
end

function main(args=ARGS)
    length(args) == 2 && args[1] == "--out" ||
        error("usage: run_anchor.jl --out NEW_OUTPUT_DIRECTORY")
    VERSION == v"1.12.6" || error("Julia 1.12.6 required, found $VERSION")
    Threads.nthreads() == 1 || error("one Julia thread required")
    get(ENV, "OMP_NUM_THREADS", "") == "1" || error("OMP_NUM_THREADS must be 1")
    get(ENV, "OPENBLAS_NUM_THREADS", "") == "1" ||
        error("OPENBLAS_NUM_THREADS must be 1")
    BLAS.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    FFTW.set_num_threads(1)
    FFTW.get_num_threads() == 1 || error("one FFTW thread required")
    affinity = cpu_affinity()
    occursin(r"^\d+$", affinity) ||
        error("anchor must be pinned to one logical CPU, found $affinity")

    output = abspath(args[2])
    ispath(output) && error("refusing to replace existing output: $output")
    source_names = discover_sources()
    before_source_hashes = source_hashes(source_names)
    evidence_root = abspath(DEFAULT_EVIDENCE)
    before_evidence_hashes = evidence_hashes(evidence_root)
    mkpath(output)

    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()
    archived_evidence_hashes = Dict{String,String}()
    started = now(UTC)
    try
        archived_source = archive_sources(output, source_names)
        archived_evidence, archived_evidence_hashes =
            archive_evidence(output, evidence_root)
        candidate = load_candidate(archived_source)
        options = (; out=output, evidence=archived_evidence,
            baseline=abspath(P.DEFAULT_BASELINE_ROOT), pairs=2, contention=true)
        frozen = P.load_frozen_case(options)
        P.sha_signal(frozen.waveform) == P.CORRECTED_WAVEFORM_SHA256 ||
            error("corrected waveform identity changed")

        warmup = Base.invokelatest(getfield, candidate, :warmup_cccp)
        Base.invokelatest(warmup; penalty_beta=0.0,
            belief_solver=:fast_lbfgs, belief_inner_limit=INNER_LIMIT)
        warm, warm_payload, warm_trace =
            call_candidate(candidate, frozen, output, "warmup"; measured=false)
        measured, measured_payload, measured_trace =
            call_candidate(candidate, frozen, output, "measured"; measured=true)

        warm["payload_output_sha256"] == measured["payload_output_sha256"] ||
            error("warm and measured payloads differ")
        objective_tolerance = 1e-9 * (1 + abs(warm_trace.final_objective))
        abs(warm_trace.final_objective - measured_trace.final_objective) <=
            objective_tolerance || error("warm and measured objectives differ")

        # Truth is deserialized only after both returned traces and payloads,
        # including their raw timing receipts, are durable.
        truth = deserialize(frozen.truth_file)
        P.sha_payload(truth) == P.PAYLOAD_SHA256 || error("truth identity changed")
        warm_errors = count(warm_payload .!= truth)
        measured_errors = count(measured_payload .!= truth)
        warm_errors == 0 || error("warm-up returned $warm_errors payload errors")
        measured_errors == 0 || error("measured call returned $measured_errors payload errors")
        scoring = Dict(
            "case_id" => CASE_ID,
            "truth_payload_sha256" => P.sha_payload(truth),
            "warm_payload_errors" => warm_errors,
            "measured_payload_errors" => measured_errors,
            "warm_payload_sha256" => P.sha_payload(warm_payload),
            "measured_payload_sha256" => P.sha_payload(measured_payload),
        )
        save_toml(joinpath(output, "scoring.toml"), scoring)

        frame_gate = measured["end_to_end_seconds"] < 2.0
        normalized_gate = measured["seconds_per_1000_payload_bits"] < 1.0
        result = Dict(
            "attempt_id" => ATTEMPT_ID,
            "case_id" => CASE_ID,
            "warmup" => warm,
            "measured" => measured,
            "payload_errors" => measured_errors,
            "frame_gate_passed" => frame_gate,
            "normalized_gate_passed" => normalized_gate,
            "launch_eligible" => frame_gate || normalized_gate,
            "claim_boundary" =>
                "one authenticated Red anchor; passing authorizes the registered canary, not a BER result",
        )
        status = "passed"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    after_source_names = try
        discover_sources()
    catch
        String[]
    end
    after_source_hashes = try
        source_hashes(after_source_names)
    catch
        Dict{String,String}()
    end
    source_unchanged = after_source_names == source_names &&
        after_source_hashes == before_source_hashes
    after_evidence_hashes = try
        evidence_hashes(evidence_root)
    catch
        Dict{String,String}()
    end
    evidence_source_unchanged = after_evidence_hashes == before_evidence_hashes
    if !source_unchanged || !evidence_source_unchanged
        status = "source_changed"
        drift = !source_unchanged && !evidence_source_unchanged ?
            "runtime source and evidence changed during execution" :
            !source_unchanged ? "runtime source changed during execution" :
            "anchor evidence changed during execution"
        failure = isempty(failure) ? drift : "$failure\n$drift"
    end

    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "evidence_source_unchanged" => evidence_source_unchanged,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "source_root" => ROOT,
        "evidence_source_root" => evidence_root,
        "source_file_count" => length(source_names),
        "source_hashes" => before_source_hashes,
        "input_hashes" => before_evidence_hashes,
        "archived_input_hashes" => archived_evidence_hashes,
        "configuration_sha256" => P.CONFIG_SHA256,
        "graph_sha256" => P.GRAPH_SHA256,
        "serialized_waveform_sha256" => P.SERIALIZED_WAVEFORM_SHA256,
        "serialized_truth_sha256" => P.SERIALIZED_TRUTH_SHA256,
        "corrected_waveform_sha256" => P.CORRECTED_WAVEFORM_SHA256,
        "truth_payload_sha256" => P.PAYLOAD_SHA256,
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "fftw_threads_requested" => 1,
        "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
        "openblas_threads_environment" => get(ENV, "OPENBLAS_NUM_THREADS", "unset"),
        "cpu_affinity" => affinity,
        "wall_clock_limit_seconds_per_call" => TIME_LIMIT_SECONDS,
        "full_receiver_warmup" => true,
        "truth_policy" =>
            "truth deserialized only after warm and measured output, trace, and raw timing receipts were durable",
        "contention_disclosed" => true,
        "contention_note" => "unrelated Red-curve production worker may be active",
        "result" => result,
    )
    save_toml(joinpath(output, "manifest.toml"), manifest)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "evidence_source_unchanged" => evidence_source_unchanged,
        "manifest_sha256" => sha_file(joinpath(output, "manifest.toml")),
        "artifact_hashes" => artifact_hashes(output),
    )
    save_toml(joinpath(output, "completion.toml"), completion)
    println("REBECCA exact fast L-BFGS anchor: $status; $output")
    isempty(failure) || println(stderr, failure)
    status == "passed" ? 0 : 2
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaFastLBFGSAnchor.main())
end

