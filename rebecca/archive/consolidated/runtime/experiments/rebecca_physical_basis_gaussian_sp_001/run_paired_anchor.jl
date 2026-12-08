#!/usr/bin/env julia

module RunPhysicalBasisGaussianSPPairedAnchor

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using Statistics
using TOML

include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01",
                 "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark

const ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-001"
const BASELINE_ATTEMPT_ID = "R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001"
const CASE_ID = P.CASE_ID
const ROOT = P.ROOT
const PACKAGE_ROOT = P.PACKAGE_ROOT
const EXPERIMENT_RELATIVE =
    joinpath("experiments", "rebecca_physical_basis_gaussian_sp_001")
const VENDORED_CHANNEL_SOURCE =
    joinpath("vendor", "JunaCore", "src", "FixedPathChannel.jl")
const BASELINE_EXPERIMENT_RELATIVE =
    joinpath("experiments", "rebecca_droot_single_sweep_approx_001")
const A2_ROOT = joinpath(PACKAGE_ROOT, "runs",
    "r3-rebecca-droot-single-sweep-approx-red-curve-001-a2", "frozen", "runtime")
const EVIDENCE_ROOT = joinpath(PACKAGE_ROOT, "evidence", "terminal")
const REQUIRED_PAIRS = 6
const TIME_LIMIT_SECONDS = 120.0
const REQUESTED_SWEEPS = 80

const EVIDENCE_FILES = (
    "config.toml",
    "input_identity.toml",
    joinpath("inputs", "acquired_samples.bin"),
    joinpath("truth", "transmitted_bits.bin"),
)

const BASELINE_EXPERIMENT_SOURCES = (
    joinpath(BASELINE_EXPERIMENT_RELATIVE, "receiver_extension.jl"),
    joinpath(BASELINE_EXPERIMENT_RELATIVE, "droot_single_sweep_approx.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp_newton.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp_coordinate.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp_analytic_newton.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp_fast_moments.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp_fast_lbfgs.jl"),
    joinpath("experiments", "jade_awgn", "bethe_cccp_anderson.jl"),
    joinpath("experiments", "jade_red12", "bethe_cccp_conditioning.jl"),
    joinpath("experiments", "jade_red12", "bethe_cccp_physical.jl"),
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))
sha_payload(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))

function save_toml(path, value)
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
    end
end

function parse_arguments(args)
    values = Dict(
        "out" => "",
        "pairs" => string(REQUIRED_PAIRS),
        "contention" => "true",
    )
    iseven(length(args)) || error("arguments must be --key value pairs")
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected option name")
        key = args[index][3:end]
        haskey(values, key) || error("unsupported option --$key")
        values[key] = args[index + 1]
    end
    isempty(values["out"]) && error("--out is required")
    pairs = parse(Int, values["pairs"])
    pairs == REQUIRED_PAIRS ||
        error("the frozen protocol requires exactly $REQUIRED_PAIRS pairs")
    contention = lowercase(values["contention"]) in ("true", "yes", "1")
    (; out=abspath(values["out"]), pairs, contention)
end

function julia_sources(root, relative_root)
    result = String[]
    directory = joinpath(root, relative_root)
    for (current, directories, files) in walkdir(directory)
        filter!(name -> name != "results", directories)
        for name in files
            endswith(name, ".jl") || continue
            push!(result, relpath(joinpath(current, name), root))
        end
    end
    sort!(result)
end

function candidate_source_names()
    names = Set{String}((
        "Project.toml",
        "Manifest.toml",
        joinpath("experiments", "rebecca_fast_exact_01",
                 "run_paired_benchmark.jl"),
    ))
    union!(names, julia_sources(ROOT, "src"))
    experiment = joinpath(ROOT, EXPERIMENT_RELATIVE)
    for name in readdir(experiment)
        path = joinpath(experiment, name)
        isfile(path) || continue
        extension = splitext(name)[2]
        extension in (".jl", ".md", ".toml") || continue
        push!(names, joinpath(EXPERIMENT_RELATIVE, name))
    end
    result = sort!(collect(names))
    all(relative -> isfile(joinpath(ROOT, relative)), result) ||
        error("candidate source closure is incomplete")
    result
end

function baseline_source_names()
    names = Set{String}(("Project.toml", "Manifest.toml",
                         BASELINE_EXPERIMENT_SOURCES...))
    union!(names, julia_sources(A2_ROOT, "src"))
    result = sort!(collect(names))
    all(relative -> isfile(joinpath(A2_ROOT, relative)), result) ||
        error("frozen A2 source closure is incomplete")
    result
end

hashes(root, names) =
    Dict(relative => sha_file(joinpath(root, relative)) for relative in names)

function assert_shared_runtime_matches_a2()
    live = julia_sources(ROOT, "src")
    frozen = julia_sources(A2_ROOT, "src")
    live == frozen || error("live and frozen A2 runtime source lists differ")
    for relative in live
        sha_file(joinpath(ROOT, relative)) == sha_file(joinpath(A2_ROOT, relative)) ||
            error("live runtime differs from frozen A2 at $relative")
    end
    nothing
end

function copy_checked(source, destination)
    isfile(source) || error("missing source: $source")
    mkpath(dirname(destination))
    cp(source, destination; force=false)
    sha_file(source) == sha_file(destination) ||
        error("archived copy changed: $source")
end

function archive_named(output, label, root, names)
    destination = joinpath(output, label)
    for relative in names
        copy_checked(joinpath(root, relative), joinpath(destination, relative))
    end
    destination
end

function load_receivers(candidate_root, baseline_root)
    candidate_container = Module(:PhysicalBasisGaussianSPFrozenCandidate)
    Base.include(candidate_container,
        joinpath(candidate_root, EXPERIMENT_RELATIVE, "receiver_extension.jl"))
    baseline_container = Module(:PhysicalBasisGaussianSPFrozenA2)
    Base.include(baseline_container,
        joinpath(baseline_root, BASELINE_EXPERIMENT_RELATIVE,
                 "receiver_extension.jl"))
    candidate = Base.invokelatest(
        getfield, candidate_container, :PhysicalBasisGaussianSPReceiver)
    baseline = Base.invokelatest(
        getfield, baseline_container, :DRootSingleSweepApproxReceiver)
    candidate, baseline
end

function cpu_affinity()
    line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
                       readlines("/proc/self/status")))
    strip(split(line, ':'; limit=2)[2])
end

function trace_integer(trace, name::Symbol, default::Int=0)
    hasproperty(trace, name) ? Int(getproperty(trace, name)) : default
end

function trace_string(trace, name::Symbol, default="")
    hasproperty(trace, name) ? string(getproperty(trace, name)) : default
end

function accepted_updates(trace)
    if hasproperty(trace, :audit) &&
       hasproperty(trace.audit, :sum_product_sweeps)
        return Int(trace.audit.sum_product_sweeps)
    end
    for name in (:sum_product_sweeps, :completed_sweeps,
                 :completed_iterations, :accepted_outer)
        hasproperty(trace, name) && return Int(getproperty(trace, name))
    end
    0
end

function solve_seconds(trace)
    hasproperty(trace, :solve_seconds) && return Float64(trace.solve_seconds)
    if hasproperty(trace, :records) && !isempty(trace.records)
        last_record = last(trace.records)
        hasproperty(last_record, :elapsed_s) &&
            return Float64(last_record.elapsed_s)
    end
    0.0
end

function validate_baseline(outcome, frozen)
    trace = outcome.trace
    trace.attempt_id == BASELINE_ATTEMPT_ID ||
        error("A2 attempt identity changed")
    trace.outer_limit == REQUESTED_SWEEPS && trace.sweeps_per_outer == 1 &&
        trace.channel_steps_per_outer == 1 || error("A2 schedule changed")
    trace.update_operator === :droot_single_sweep_approx ||
        error("A2 update operator changed")
    !trace.exact_inner_consistency_required &&
        !trace.monotone_bethe_bound_required &&
        trace.post_sweep_residual_passes == 0 ||
        error("A2 approximation boundary changed")
    trace.checks == 7452 && trace.edges == 36012 ||
        error("A2 conditioned graph changed")
    trace.multiplier_initializations == 1 && trace.multiplier_resets == 0 ||
        error("A2 multiplier persistence changed")
    trace.bp_calls == 0 && trace.minsum_calls == 0 &&
        trace.decoder_derivative_calls == 0 && trace.fallback_outputs == 0 &&
        trace.decoder_audit.bp_calls == 0 &&
        all(iszero, values(trace.decoder_audit.work)) ||
        error("A2 invoked forbidden decoder work")
    outcome.usable_output && outcome.numerical_valid &&
        outcome.payload !== nothing && length(outcome.payload) == frozen.settings.nbits ||
        error("A2 returned no usable payload")
    outcome.status === :certified_exit && outcome.syndrome == 0 &&
        outcome.known_bits_valid && outcome.crc_valid ||
        error("A2 hard certificate failed")
    nothing
end

function validate_candidate(outcome, frozen)
    trace = outcome.trace
    audit = trace.audit
    trace.attempt_id == ATTEMPT_ID || error("candidate attempt identity changed")
    trace.update_operator === :physical_basis_gaussian_sum_product ||
        error("candidate update operator changed")
    trace.core_update_operator ===
        :gaussian_moment_update_then_exact_sum_product ||
        error("candidate core update operator changed")
    audit.requested_sweeps == REQUESTED_SWEEPS ||
        error("candidate sweep budget changed")
    0 < audit.sum_product_sweeps <= REQUESTED_SWEEPS ||
        error("invalid sum-product sweep count")
    audit.gaussian_channel_updates == audit.sum_product_sweeps ||
        error("candidate did not perform one Gaussian channel update per sweep")
    audit.covariance_aware_llr_evaluations >= audit.sum_product_sweeps ||
        error("candidate omitted covariance-aware likelihood updates")
    audit.parity_check_to_variable_message_updates > 0 &&
        audit.parity_check_to_variable_message_updates ==
            audit.parity_variable_to_check_message_updates ||
        error("candidate parity-message work count changed")
    audit.observation_factor_updates > 0 ||
        error("candidate observation-factor work count is missing")
    (audit.message_state_initializations == 1 &&
        audit.message_state_resets == 0) ||
        error("candidate message persistence changed")
    solve_seconds(trace) > 0 ||
        error("candidate solve timing is missing")
    trace.delay_count == 4 && trace.doppler_count == 3 &&
        trace.channel_parameter_count == 12 ||
        error("candidate physical-basis dimension changed")
    length(String(trace.basis_sha256)) == 64 ||
        error("candidate basis identity is missing")
    for name in (:point_channel_updates, :channel_gradient_steps, :cccp_updates,
                 :droot_updates, :normalized_minsum_calls,
                 :decoder_fallback_calls, :decoder_entrypoint_calls)
        getproperty(audit, name) == 0 ||
            error("candidate used forbidden operation $name")
    end
    trace.no_external_decoder && trace.no_decoder_derivative &&
        trace.no_fallback_output && !trace.truth_dependent_selection ||
        error("candidate wrapper audit changed")
    trace.decoder_audit.bp_calls == 0 &&
        all(iszero, values(trace.decoder_audit.work)) ||
        error("candidate invoked an external decoder")
    outcome.usable_output && outcome.numerical_valid &&
        outcome.payload !== nothing && length(outcome.payload) == frozen.settings.nbits ||
        error("candidate returned no usable payload")
    all(isfinite, outcome.posterior) && all(isfinite, outcome.channel_mean) &&
        all(isfinite, outcome.channel_covariance) ||
        error("candidate returned nonfinite beliefs")
    outcome.status === :certified_exit && outcome.certificate_valid &&
        outcome.syndrome == 0 && outcome.known_bits_valid && outcome.crc_valid ||
        error("candidate hard certificate failed")
    nothing
end

function candidate_state(outcome)
    (; messages=outcome.messages, posterior=outcome.posterior,
       channel_mean=outcome.channel_mean,
       channel_covariance=outcome.channel_covariance)
end

function raw_row(timed, outcome, arm, label, directory, payload_bits)
    trace_path = joinpath(directory, "trace.bin")
    payload_path = joinpath(directory, "payload.bin")
    state_path = joinpath(directory, "state.bin")
    serialize(trace_path, outcome.trace)
    serialize(payload_path, outcome.payload)
    serialize(state_path, arm === :candidate ? candidate_state(outcome) :
              outcome.final_multipliers)
    trace = outcome.trace
    row = Dict{String,Any}(
        "attempt_id" => arm === :candidate ? ATTEMPT_ID : BASELINE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "label" => label,
        "arm" => String(arm),
        "status" => String(outcome.status),
        "end_to_end_seconds" => timed.time,
        "seconds_per_1000_payload_bits" => timed.time * 1000 / payload_bits,
        "solve_seconds" => solve_seconds(trace),
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "accepted_updates" => accepted_updates(trace),
        "syndrome" => outcome.syndrome,
        "known_bits_valid" => outcome.known_bits_valid,
        "crc_valid" => outcome.crc_valid,
        "certificate_valid" => outcome.syndrome == 0 &&
            outcome.known_bits_valid && outcome.crc_valid,
        "payload_sha256" => outcome.payload === nothing ? "" :
            sha_payload(outcome.payload),
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "state_artifact_sha256" => sha_file(state_path),
        "channel_parameter_count" => trace_integer(
            trace, :channel_parameter_count, -1),
        "basis_sha256" => trace_string(trace, :basis_sha256),
        "sum_product_sweeps" => hasproperty(trace, :audit) ?
            trace_integer(trace.audit, :sum_product_sweeps) : 0,
        "parity_check_to_variable_message_updates" =>
            hasproperty(trace, :audit) ? trace_integer(
                trace.audit, :parity_check_to_variable_message_updates) : 0,
        "parity_variable_to_check_message_updates" =>
            hasproperty(trace, :audit) ? trace_integer(
                trace.audit, :parity_variable_to_check_message_updates) : 0,
        "parity_message_updates" => hasproperty(trace, :audit) ?
            trace_integer(trace.audit, :parity_check_to_variable_message_updates) +
            trace_integer(trace.audit, :parity_variable_to_check_message_updates) : 0,
        "observation_factor_updates" => hasproperty(trace, :audit) ?
            trace_integer(trace.audit, :observation_factor_updates) : 0,
        "gaussian_channel_updates" => hasproperty(trace, :audit) ?
            trace_integer(trace.audit, :gaussian_channel_updates) : 0,
        "covariance_aware_llr_evaluations" => hasproperty(trace, :audit) ?
            trace_integer(trace.audit, :covariance_aware_llr_evaluations) : 0,
    )
    save_toml(joinpath(directory, "raw_measurement.toml"), row)
    row
end

function call_arm(candidate, baseline, arm::Symbol, frozen, output, label;
                  measured::Bool)
    decoder = arm === :candidate ?
        Base.invokelatest(getfield, candidate,
                         :decode_physical_basis_gaussian_sp) :
        Base.invokelatest(getfield, baseline,
                         :decode_droot_single_sweep_approx)
    directory = joinpath(output, measured ? "measured" : "warmup", label)
    mkpath(directory)
    GC.gc(true)
    before = copy(frozen.waveform)
    timed = @timed Base.invokelatest(
        decoder, frozen.modem, frozen.waveform, frozen.settings.nbits,
        frozen.settings.fc, frozen.settings.fs; time_limit=TIME_LIMIT_SECONDS)
    outcome = timed.value
    # Raw decoder output and timing become durable before validation or truth access.
    row = raw_row(timed, outcome, arm, label, directory, frozen.settings.nbits)
    frozen.waveform == before || error("$arm modified the frozen waveform")
    arm === :candidate ? validate_candidate(outcome, frozen) :
        validate_baseline(outcome, frozen)
    validated = copy(row)
    validated["structural_validation_passed"] = true
    save_toml(joinpath(directory, "validated_measurement.toml"), validated)
    row, outcome
end

function distribution(values)
    numbers = Float64.(values)
    Dict(
        "minimum" => minimum(numbers),
        "q1" => quantile(numbers, 0.25),
        "median" => median(numbers),
        "q3" => quantile(numbers, 0.75),
        "maximum" => maximum(numbers),
        "mean" => mean(numbers),
    )
end

function comparison(rows, pairs)
    time_ratios = Float64[]
    solve_ratios = Float64[]
    allocation_ratios = Float64[]
    for pair in 1:pairs
        baseline = only(filter(row -> row["pair"] == pair &&
            row["arm"] == "baseline_a2", rows))
        candidate = only(filter(row -> row["pair"] == pair &&
            row["arm"] == "candidate", rows))
        push!(time_ratios,
              baseline["end_to_end_seconds"] / candidate["end_to_end_seconds"])
        push!(solve_ratios,
              baseline["solve_seconds"] / candidate["solve_seconds"])
        push!(allocation_ratios,
              baseline["allocated_bytes"] / candidate["allocated_bytes"])
    end
    Dict(
        "paired_a2_over_candidate_time_ratio" => distribution(time_ratios),
        "paired_a2_over_candidate_solve_ratio" => distribution(solve_ratios),
        "paired_a2_over_candidate_allocation_ratio" =>
            distribution(allocation_ratios),
        "candidate_faster_pairs" => count(>(1.0), time_ratios),
    )
end

function csv_escape(value)
    text = string(value)
    occursin(r"[\",\n]", text) ?
        "\"" * replace(text, "\"" => "\"\"") * "\"" : text
end

function save_runs_csv(path, rows)
    columns = (
        "pair", "order", "arm", "label", "status",
        "end_to_end_seconds", "seconds_per_1000_payload_bits", "solve_seconds",
        "allocated_bytes", "gc_seconds", "compile_seconds", "accepted_updates",
        "payload_errors", "syndrome", "known_bits_valid", "crc_valid",
        "certificate_valid", "payload_sha256", "channel_parameter_count",
        "basis_sha256", "sum_product_sweeps",
        "parity_check_to_variable_message_updates",
        "parity_variable_to_check_message_updates", "parity_message_updates",
        "observation_factor_updates", "gaussian_channel_updates",
        "covariance_aware_llr_evaluations", "trace_sha256",
        "payload_artifact_sha256", "state_artifact_sha256",
    )
    open(path, "w") do io
        println(io, join(columns, ','))
        for row in rows
            println(io, join((csv_escape(row[column]) for column in columns), ','))
        end
    end
end

function arm_summary(rows, arm)
    selected = filter(row -> row["arm"] == arm, rows)
    Dict(
        "end_to_end_seconds" =>
            distribution(getindex.(selected, "end_to_end_seconds")),
        "seconds_per_1000_payload_bits" =>
            distribution(getindex.(selected, "seconds_per_1000_payload_bits")),
        "solve_seconds" => distribution(getindex.(selected, "solve_seconds")),
        "allocated_bytes" => distribution(getindex.(selected, "allocated_bytes")),
        "gc_seconds" => distribution(getindex.(selected, "gc_seconds")),
        "compile_seconds" => distribution(getindex.(selected, "compile_seconds")),
        "accepted_updates" => distribution(getindex.(selected, "accepted_updates")),
    )
end

function run_loaded(options, candidate, baseline, frozen, output)
    warm_baseline, warm_baseline_outcome = call_arm(
        candidate, baseline, :baseline_a2, frozen, output, "baseline-a2";
        measured=false)
    warm_candidate, warm_candidate_outcome = call_arm(
        candidate, baseline, :candidate, frozen, output, "candidate";
        measured=false)
    save_toml(joinpath(output, "warmup", "measurements.toml"), Dict(
        "baseline_a2" => warm_baseline,
        "candidate" => warm_candidate,
        "payload_hashes_equal" =>
            warm_baseline["payload_sha256"] == warm_candidate["payload_sha256"],
        "certificates_valid" => warm_baseline["certificate_valid"] &&
            warm_candidate["certificate_valid"],
    ))
    # Retain references until after warmup artifacts are serialized.
    warm_baseline_outcome = nothing
    warm_candidate_outcome = nothing

    rows = Dict{String,Any}[]
    payloads = Dict{Tuple{Int,String},BitVector}()
    for pair in 1:options.pairs
        order = isodd(pair) ? (:baseline_a2, :candidate) :
                              (:candidate, :baseline_a2)
        for (position, arm) in enumerate(order)
            label = "pair-$(lpad(pair, 2, '0'))-$(String(arm))"
            row, outcome = call_arm(
                candidate, baseline, arm, frozen, output, label; measured=true)
            row["pair"] = pair
            row["order"] = position
            payloads[(pair, String(arm))] = copy(outcome.payload)
            push!(rows, row)
        end
    end

    # Payload truth is first deserialized after every raw measured output,
    # trace, state and timing record is durable.
    truth = deserialize(frozen.truth_file)
    P.sha_payload(truth) == P.PAYLOAD_SHA256 || error("truth identity changed")
    for row in rows
        payload = payloads[(row["pair"], row["arm"])]
        row["payload_errors"] = count(payload .!= truth)
    end
    save_toml(joinpath(output, "scoring.toml"), Dict(
        "truth_payload_sha256" => P.sha_payload(truth),
        "calls" => rows,
    ))
    save_runs_csv(joinpath(output, "runs.csv"), rows)

    all_certificates = all(row -> row["certificate_valid"], rows)
    all_zero_error = all(row -> row["payload_errors"] == 0, rows)
    repeated = all(arm -> length(unique(row["payload_sha256"] for row in rows
        if row["arm"] == arm)) == 1, ("baseline_a2", "candidate"))
    candidate_rows = filter(row -> row["arm"] == "candidate", rows)
    candidate_frame_median = median(
        Float64.(getindex.(candidate_rows, "end_to_end_seconds")))
    candidate_normalized_median = median(
        Float64.(getindex.(candidate_rows, "seconds_per_1000_payload_bits")))
    result = Dict(
        "attempt_id" => ATTEMPT_ID,
        "baseline_attempt_id" => BASELINE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "pairs" => options.pairs,
        "all_certificates_valid" => all_certificates,
        "all_payloads_zero_error" => all_zero_error,
        "outputs_repeatable_within_arm" => repeated,
        "candidate_below_2_seconds_per_frame" => candidate_frame_median < 2.0,
        "candidate_below_1_second_per_1000_payload_bits" =>
            candidate_normalized_median < 1.0,
        "correctness_gate_passed" =>
            all_certificates && all_zero_error && repeated,
        "baseline_a2" => arm_summary(rows, "baseline_a2"),
        "candidate" => arm_summary(rows, "candidate"),
        "comparison" => comparison(rows, options.pairs),
        "claim_boundary" =>
            "one paired authenticated Red anchor; no BER, population-speed, or campaign-launch claim",
    )
    save_toml(joinpath(output, "summary.toml"), result)
    result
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
    options = parse_arguments(args)
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    get(ENV, "OMP_NUM_THREADS", "") == "1" ||
        error("OMP_NUM_THREADS=1 required")
    get(ENV, "OPENBLAS_NUM_THREADS", "") == "1" ||
        error("OPENBLAS_NUM_THREADS=1 required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    affinity = cpu_affinity()
    occursin(r"^\d+$", affinity) ||
        error("benchmark must be pinned to one logical CPU, got $affinity")
    ispath(options.out) &&
        error("refusing to replace existing output: $(options.out)")

    assert_shared_runtime_matches_a2()
    candidate_names = candidate_source_names()
    baseline_names = baseline_source_names()
    candidate_before = hashes(ROOT, candidate_names)
    vendor_source = joinpath(PACKAGE_ROOT, VENDORED_CHANNEL_SOURCE)
    vendor_before = sha_file(vendor_source)
    baseline_before = hashes(A2_ROOT, baseline_names)
    evidence_before = hashes(EVIDENCE_ROOT, collect(EVIDENCE_FILES))
    mkpath(options.out)
    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()
    started = now(UTC)
    try
        candidate_root = archive_named(
            options.out, joinpath("source", "candidate"), ROOT, candidate_names)
        copy_checked(vendor_source,
            joinpath(options.out, "source", VENDORED_CHANNEL_SOURCE))
        baseline_root = archive_named(
            options.out, joinpath("source", "baseline_a2"), A2_ROOT,
            baseline_names)
        evidence_root = archive_named(
            options.out, "evidence", EVIDENCE_ROOT, collect(EVIDENCE_FILES))
        candidate, baseline = load_receivers(candidate_root, baseline_root)
        frozen_options = (;
            out=options.out,
            evidence=evidence_root,
            baseline=P.DEFAULT_BASELINE_ROOT,
            pairs=options.pairs,
            contention=options.contention,
        )
        frozen = P.load_frozen_case(frozen_options)
        P.sha_signal(frozen.waveform) == P.CORRECTED_WAVEFORM_SHA256 ||
            error("corrected waveform changed")
        result = Base.invokelatest(
            run_loaded, options, candidate, baseline, frozen, options.out)
        status = result["correctness_gate_passed"] ? "passed" : "gate_failed"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    candidate_unchanged = try
        hashes(ROOT, candidate_names) == candidate_before
    catch
        false
    end
    vendor_unchanged = try
        sha_file(vendor_source) == vendor_before
    catch
        false
    end
    baseline_unchanged = try
        hashes(A2_ROOT, baseline_names) == baseline_before
    catch
        false
    end
    evidence_unchanged = try
        hashes(EVIDENCE_ROOT, collect(EVIDENCE_FILES)) == evidence_before
    catch
        false
    end
    if !(candidate_unchanged && vendor_unchanged && baseline_unchanged &&
         evidence_unchanged)
        status = "source_changed"
        isempty(failure) &&
            (failure = "candidate, vendor, baseline, or evidence changed")
    end
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "baseline_attempt_id" => BASELINE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "candidate_source_root" => ROOT,
        "candidate_source_hashes" => candidate_before,
        "candidate_source_unchanged" => candidate_unchanged,
        "vendored_channel_source" => vendor_source,
        "vendored_channel_sha256" => vendor_before,
        "vendored_channel_unchanged" => vendor_unchanged,
        "baseline_source_root" => A2_ROOT,
        "baseline_source_hashes" => baseline_before,
        "baseline_source_unchanged" => baseline_unchanged,
        "evidence_hashes" => evidence_before,
        "evidence_unchanged" => evidence_unchanged,
        "configuration_sha256" => P.CONFIG_SHA256,
        "graph_sha256" => P.GRAPH_SHA256,
        "corrected_waveform_sha256" => P.CORRECTED_WAVEFORM_SHA256,
        "truth_payload_sha256" => P.PAYLOAD_SHA256,
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "fftw_threads" => 1,
        "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
        "cpu_affinity" => affinity,
        "pairs" => options.pairs,
        "order" => "alternating baseline-candidate / candidate-baseline",
        "full_receiver_warmup_per_arm" => true,
        "wall_clock_limit_seconds_per_call" => TIME_LIMIT_SECONDS,
        "contention_disclosed" => options.contention,
        "truth_policy" =>
            "truth deserialized only after all measured payload, trace, state, and raw timing artifacts were durable",
        "timing_boundary" =>
            "complete decode call including per-frame acquisition, problem and basis construction, message initialization, sweeps, certificate, and payload reconstruction",
        "campaign_launch_authorized" => false,
        "result" => result,
    )
    save_toml(joinpath(options.out, "manifest.toml"), manifest)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "candidate_source_unchanged" => candidate_unchanged,
        "vendored_channel_unchanged" => vendor_unchanged,
        "baseline_source_unchanged" => baseline_unchanged,
        "evidence_unchanged" => evidence_unchanged,
        "manifest_sha256" => sha_file(joinpath(options.out, "manifest.toml")),
        "artifact_hashes" => artifact_hashes(options.out),
    )
    save_toml(joinpath(options.out, "completion.toml"), completion)
    println("physical-basis Gaussian-SP paired anchor: $status; $(options.out)")
    isempty(failure) || println(stderr, failure)
    status == "passed" ? 0 : 2
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunPhysicalBasisGaussianSPPairedAnchor.main())
end
