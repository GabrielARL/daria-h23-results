#!/usr/bin/env julia

module RunPhysicalPointNMS2PassP15Speed

using Dates
using FFTW
using LinearAlgebra
using Serialization
using Statistics
using TOML
using JadeJcade

# Reuse only the authenticated input, frozen-source, durable-I/O, and CPU
# receipt helpers from the retained p15 transfer runner.  Its receiver and
# scoring entry points are never called here.
include(joinpath(@__DIR__, "..",
    "rebecca_physical_basis_gaussian_sp_p15_xfer_001", "run_p15_xfer.jl"))
const H = RunPhysicalBasisGaussianSPP15Xfer

const ATTEMPT_ID = "R2-PHYSICAL-POINT-NMS-2PASS-P15-001"
const SOURCE_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001"
const RECEIVER_SOURCE_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-SPEED-002"
const CASE_ID = H.CASE_ID
const PAYLOAD_BITS = H.PAYLOAD_BITS
const TIME_LIMIT_SECONDS = 120.0
const WARMUP_CALLS = 2
const TIMED_CALLS = 5
const SPEED_LIMIT_SECONDS = 0.1004
const SPEED_LIMIT_SECONDS_PER_1000_PAYLOAD_BITS = 0.1
const REQUIRED_CPU = 2
const EXPECTED_DELAYS = repeat([0.0, 2.5, 7.0, 10.0]; inner=3)
const EXPECTED_DOPPLERS = repeat([-0.5, 0.0, 0.5]; outer=4)

const PACKAGE_ROOT = H.PACKAGE_ROOT
const RUNTIME_ROOT = H.RUNTIME_ROOT
const EXPERIMENT = @__DIR__
const FROZEN_ROOT = H.FROZEN_ROOT
const FROZEN_ENVIRONMENT = H.FROZEN_ENVIRONMENT
const FROZEN_LOCK = H.FROZEN_LOCK
const REFERENCE_INDEX = H.REFERENCE_INDEX

sha_file(path) = H.sha_file(path)
sha_bits(bits) = H.sha_bits(bits)
sha_array(values) = H.sha_array(values)
save_toml(path, value) = H.save_toml(path, value)
save_serialized(path, value) = H.save_serialized(path, value)

function parse_arguments(args)
    values = Dict("out" => "", "contention" => "true")
    iseven(length(args)) || error("arguments must be --key value pairs")
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected option name")
        key = args[index][3:end]
        haskey(values, key) || error("unsupported option --$key")
        values[key] = args[index + 1]
    end
    isempty(values["out"]) && error("--out is required")
    contention = lowercase(values["contention"]) in ("true", "yes", "1")
    (; out=abspath(values["out"]), contention)
end

function _source_tree_files(root)
    files = String[]
    isdir(root) || error("missing source directory: $root")
    for (directory, directories, names) in walkdir(root)
        filter!(name -> name != "results", directories)
        for name in names
            path = joinpath(directory, name)
            isfile(path) && !islink(path) && push!(files, path)
        end
    end
    files
end

"""Return the complete mutable source closure used by this runner."""
function local_source_files()
    files = String[
        joinpath(RUNTIME_ROOT, "Project.toml"),
        joinpath(RUNTIME_ROOT, "Manifest.toml"),
        joinpath(PACKAGE_ROOT, "vendor", "JunaCore", "src",
                 "FixedPathChannel.jl"),
    ]
    for name in (
        "rebecca_physical_basis_gaussian_sp_001",
        "rebecca_physical_basis_gaussian_sp_speed_002",
        "rebecca_physical_basis_gaussian_sp_p15_xfer_001",
        "rebecca_physical_point_nms_2pass_p15_001",
    )
        append!(files, _source_tree_files(joinpath(RUNTIME_ROOT, "experiments", name)))
    end
    unique!(sort!(files))
    all(isfile, files) || error("local source closure is incomplete")
    files
end

function load_receiver(current_archive)
    container = Module(:PhysicalPointNMS2PassP15FrozenReceiver)
    Base.include(container, joinpath(current_archive, "runtime", "experiments",
        "rebecca_physical_point_nms_2pass_p15_001", "receiver_extension.jl"))
    Base.invokelatest(getfield, container, :PhysicalPointNMS2PassReceiver)
end

function _required_property(value, name::Symbol)
    hasproperty(value, name) || error("receiver output is missing `$name`")
    getproperty(value, name)
end

function _first_property(objects, names::Tuple)
    for object in objects
        object === nothing && continue
        for name in names
            hasproperty(object, name) && return (true, getproperty(object, name), name)
        end
    end
    (false, nothing, first(names))
end

function _require_counter!(issues, objects, names::Tuple, expected, label)
    found, value, name = _first_property(objects, names)
    if !found
        push!(issues, "missing audit counter for $label")
    elseif value != expected
        push!(issues, "$label counter `$name` is $value, expected $expected")
    end
    nothing
end

function _require_zero_counters!(issues, objects, names::Tuple, label)
    found = false
    for object in objects
        object === nothing && continue
        for name in names
            hasproperty(object, name) || continue
            found = true
            value = getproperty(object, name)
            value == 0 || push!(issues, "$label counter `$name` is $value, expected 0")
        end
    end
    found || push!(issues, "missing audit counter for $label")
    nothing
end

function _require_setting!(issues, objects, names::Tuple, expected, label;
                           atol=0.0)
    found, value, name = _first_property(objects, names)
    if !found
        push!(issues, "missing traced setting for $label")
    elseif expected isa Real && value isa Real
        isapprox(Float64(value), Float64(expected); atol, rtol=0.0) ||
            push!(issues, "$label setting `$name` is $value, expected $expected")
    elseif value != expected
        push!(issues, "$label setting `$name` is $value, expected $expected")
    end
    nothing
end

_all_finite(value::Number) = isfinite(value)
_all_finite(value::AbstractArray) = all(_all_finite, value)
_all_finite(value::Tuple) = all(_all_finite, value)
_all_finite(value::NamedTuple) = all(_all_finite, values(value))
_all_finite(value) = false

function _finite_named_arrays!(issues, objects, names, label)
    found_any = false
    for object in objects
        object === nothing && continue
        for name in names
            hasproperty(object, name) || continue
            found_any = true
            value = getproperty(object, name)
            _all_finite(value) ||
                push!(issues, "nonfinite or unauditable $label field `$name`")
        end
    end
    found_any || push!(issues, "missing finite $label state")
    nothing
end

function _hard_word(outcome)
    if hasproperty(outcome, :decoder_bits)
        return BitVector(getproperty(outcome, :decoder_bits))
    elseif hasproperty(outcome, :hard_bits)
        return BitVector(getproperty(outcome, :hard_bits))
    elseif hasproperty(outcome, :messages) &&
           hasproperty(getproperty(outcome, :messages), :bits)
        return BitVector(getproperty(getproperty(outcome, :messages), :bits))
    end
    nothing
end

function validate_prepared_plan(plan)
    plan.payload_length == PAYLOAD_BITS || error("prepared payload length changed")
    plan.fc == 25000.0 && plan.fs == 9600.0 ||
        error("prepared modem frequencies changed")
    plan.modem.residual_cfo_candidates == (0.0,) &&
        plan.modem.residual_cfo_keep_count == 1 ||
        error("prepared zero-CFO restriction changed")
    plan.code.n == 10200 || error("prepared code length changed")
    count(plan.physical.fixed) == 1530 ||
        error("prepared fixed-coordinate count changed")
    length(plan.physical.observations) == 5100 ||
        error("prepared active-observation count changed")
    length(plan.code.check_vars) == 7650 ||
        error("prepared parity-check count changed")
    sum(length, plan.code.check_vars; init=0) == 43350 ||
        error("prepared Tanner-edge count changed")
    size(plan.physical.basis.atoms) == (12, 3, 5100) ||
        error("prepared physical basis shape changed")
    plan.physical.basis.delays_samples == EXPECTED_DELAYS ||
        error("prepared delay grid changed")
    plan.physical.basis.dopplers_bins == EXPECTED_DOPPLERS ||
        error("prepared Doppler grid changed")
    length(plan.physical.prior_mean) == 12 && all(iszero, plan.physical.prior_mean) ||
        error("prepared point-channel prior mean changed")
    prior = plan.physical.prior_covariance
    size(prior) == (12, 12) || error("prepared channel-prior shape changed")
    expected_prior = 10.0 .* Matrix{ComplexF64}(I, 12, 12)
    prior == expected_prior || error("prepared CN(0,10I) channel prior changed")
    true
end

function scrub_issues(plan)
    issues = String[]
    all(parts -> all(iszero, parts), plan.observations) ||
        push!(issues, "observation FFT workspaces survived the call")
    all(iszero, plan.fft_chunk) || push!(issues, "FFT chunk survived the call")
    all(parts -> all(iszero, parts), plan.full_ffts) ||
        push!(issues, "full FFTs survived the call")
    all(parts -> all(iszero, parts), plan.pilot_responses) ||
        push!(issues, "pilot responses survived the call")
    all(parts -> all(iszero, parts), plan.pilot_response_errors) ||
        push!(issues, "pilot-response errors survived the call")
    all(parts -> all(iszero, parts), plan.interpolated_responses) ||
        push!(issues, "interpolated responses survived the call")
    for name in (:normalized_y, :scales, :noise_variances, :pilot_scores,
                 :point_response, :point_llrs, :applied_llrs, :assigned_bits,
                 :symbol_workspace, :sufficient_workspace)
        all(iszero, getproperty(plan, name)) ||
            push!(issues, "dynamic plan field `$name` survived the call")
    end
    for (name, value) in (
        (:physical_observations, plan.physical.observations),
        (:physical_noise_variances, plan.physical.noise_variances),
        (:scaled_physical_atoms, plan.physical.basis.atoms),
    )
        all(iszero, value) || push!(issues, "dynamic field `$name` survived the call")
    end
    for name in fieldnames(typeof(plan.workspace))
        value = getfield(plan.workspace, name)
        value isa AbstractArray || continue
        all(iszero, value) || push!(issues, "workspace field `$name` survived the call")
    end
    isempty(plan.workspace.touched_bits) ||
        push!(issues, "workspace touched-bit list survived the call")
    plan.belief.updates == 0 || push!(issues, "channel update count survived the call")
    all(iszero, plan.belief.mean) || push!(issues, "channel mean survived the call")
    plan.modem.decoder_audit === nothing ||
        push!(issues, "decoder audit survived the call")
    issues
end

function merge_scrub_inspection(inspection, issues)
    combined = vcat(inspection.integrity_issues, issues)
    (; numerical_gate_passed=inspection.numerical_gate_passed,
       integrity_gate_passed=isempty(combined),
       numerical_issues=inspection.numerical_issues,
       integrity_issues=combined)
end

function discrete_signature(outcome)
    payload = BitVector(_required_property(outcome, :payload))
    hard = _hard_word(outcome)
    hard === nothing && error("receiver output does not expose its complete hard word")
    Dict{String,Any}(
        "payload_sha256" => sha_bits(payload),
        "hard_word_sha256" => sha_bits(hard),
        "status" => string(_required_property(outcome, :status)),
        "syndrome" => Int(_required_property(outcome, :syndrome)),
        "known_bits_valid" => Bool(_required_property(outcome, :known_bits_valid)),
        "crc_valid" => string(_required_property(outcome, :crc_valid)),
        "certificate_valid" => Bool(_required_property(outcome, :certificate_valid)),
    )
end

function state_hashes(outcome)
    result = Dict{String,Any}("payload_sha256" =>
        sha_bits(BitVector(_required_property(outcome, :payload))))
    for name in (:posterior, :channel_mean, :channel_llr,
                 :initial_channel_mean, :refit_channel_mean,
                 :initial_channel_llr, :refit_channel_llr)
        hasproperty(outcome, name) || continue
        value = getproperty(outcome, name)
        value isa AbstractArray || continue
        result[string(name, "_sha256")] = sha_array(value)
    end
    if hasproperty(outcome, :messages)
        messages = getproperty(outcome, :messages)
        for name in (:q, :r)
            hasproperty(messages, name) || continue
            value = getproperty(messages, name)
            data = hasproperty(value, :data) ? getproperty(value, :data) : value
            data isa AbstractArray || continue
            result[string(name, "_sha256")] = sha_array(data)
        end
    end
    merge!(result, discrete_signature(outcome))
    result
end

"""Inspect the numerical and mechanism gates without using payload truth."""
function inspect_outcome(outcome)
    numerical_issues = String[]
    integrity_issues = String[]
    payload = BitVector(_required_property(outcome, :payload))
    length(payload) == PAYLOAD_BITS ||
        push!(integrity_issues, "payload length is $(length(payload)), expected $PAYLOAD_BITS")

    usable = Bool(_required_property(outcome, :usable_output))
    numerical_flag = Bool(_required_property(outcome, :numerical_valid))
    usable || push!(numerical_issues, "usable_output is false")
    numerical_flag || push!(numerical_issues, "numerical_valid is false")
    trace = _required_property(outcome, :trace)
    audit = _required_property(trace, :audit)
    objects = (audit, trace)

    _finite_named_arrays!(numerical_issues, (outcome, trace), (:posterior,), "posterior")
    _finite_named_arrays!(numerical_issues, (outcome, trace),
        (:channel_mean, :channel_means, :initial_channel_mean,
         :refit_channel_mean, :channel_mean_history), "channel")
    _finite_named_arrays!(numerical_issues, (outcome, trace),
        (:channel_llr, :channel_llrs, :initial_channel_llr,
         :refit_channel_llr, :channel_llr_history, :likelihoods), "likelihood")

    trace_attempt = _required_property(trace, :attempt_id)
    string(trace_attempt) == ATTEMPT_ID ||
        push!(integrity_issues, "trace attempt ID is $trace_attempt")
    hasproperty(trace, :source_attempt_id) &&
        string(trace.source_attempt_id) == RECEIVER_SOURCE_ATTEMPT_ID ||
        push!(integrity_issues, "trace source-attempt identity changed")
    for (name, expected, label) in (
        (:formulation, :prepared_physical_point_map_persistent_normalized_min_sum,
         "formulation"),
        (:update_operator, :point_map_three_nms_coded_cavity_refit_three_nms,
         "update operator"),
        (:implementation, :prepared_unscaled_basis_and_reusable_workspaces,
         "implementation"),
        (:check_rule, :normalized_min_sum, "check rule"),
        (:channel_representation, :shared_12_complex_delay_doppler_point_map,
         "channel representation"),
    )
        hasproperty(trace, name) && getproperty(trace, name) == expected ||
            push!(integrity_issues, "$label changed")
    end
    _require_setting!(integrity_issues, objects,
        (:channel_parameter_count,), 12, "channel parameter count")
    _require_setting!(integrity_issues, objects,
        (:delays_samples,), EXPECTED_DELAYS, "delay grid")
    _require_setting!(integrity_issues, objects,
        (:dopplers_bins,), EXPECTED_DOPPLERS, "Doppler grid")
    _require_setting!(integrity_issues, objects,
        (:residual_cfo_subcarriers, :residual_cfo, :selected_cfo,
         :cfo_subcarriers), 0.0, "residual CFO";
        atol=0.0)
    _require_setting!(integrity_issues, objects,
        (:normalized_minsum_alpha, :nms_alpha, :normalization_alpha, :alpha),
        0.8, "NMS alpha";
        atol=1e-15)
    _require_setting!(integrity_issues, objects,
        (:message_damping, :nms_damping, :damping), 1.0, "message damping";
        atol=1e-15)
    _require_setting!(integrity_issues, objects,
        (:check_to_variable_retention, :message_retention, :retention), 1.0,
        "check-message retention"; atol=1e-15)
    _require_setting!(integrity_issues, objects,
        (:factor_counting_weight,), 1.0, "factor-counting weight"; atol=1e-15)
    _require_setting!(integrity_issues, objects,
        (:applied_llr_clip, :llr_clip), 50.0, "LLR clip"; atol=1e-15)
    _require_setting!(integrity_issues, objects,
        (:cfo_candidate_count,), 1, "CFO-candidate count")

    _require_counter!(integrity_issues, objects,
        (:point_channel_updates, :map_channel_updates), 2, "point-MAP updates")
    _require_counter!(integrity_issues, objects,
        (:gaussian_channel_updates,), 2, "Gaussian point-MAP solves")
    _require_counter!(integrity_issues, objects,
        (:point_likelihood_passes, :point_channel_likelihood_passes,
         :channel_likelihood_passes, :llr_refreshes), 2,
        "point-likelihood passes")
    _require_counter!(integrity_issues, objects,
        (:message_state_initializations,), 1, "message-state initializations")
    _require_counter!(integrity_issues, objects,
        (:message_rebases, :message_state_rebases), 1, "retained rebases")
    _require_counter!(integrity_issues, objects,
        (:normalized_minsum_sweeps, :normalized_minsum_calls), 6,
        "normalized-min-sum sweeps")
    _require_counter!(integrity_issues, objects,
        (:coded_cavity_refits, :decision_directed_refits, :code_extrinsic_refits), 1,
        "decision-directed refits")
    _require_counter!(integrity_issues, objects,
        (:likelihood_refreshes,), 2, "likelihood refreshes")
    _require_counter!(integrity_issues, objects,
        (:parity_check_to_variable_message_updates,), 43350 * 6,
        "check-to-variable edge updates")
    _require_counter!(integrity_issues, objects,
        (:parity_variable_to_check_message_updates,), 43350 * 6,
        "variable-to-check edge updates")
    _require_counter!(integrity_issues, objects,
        (:observation_factor_updates,), 5100 * 2,
        "observation-factor updates")

    for (names, label) in (
        ((:sum_product_sweeps,), "exact sum-product sweeps"),
        ((:covariance_aware_llr_evaluations,), "covariance-aware LLR evaluations"),
        ((:channel_gradient_steps,), "channel-gradient steps"),
        ((:cccp_updates,), "CCCP updates"),
        ((:droot_updates,), "D-root updates"),
        ((:decoder_entrypoint_calls, :external_decoder_calls),
         "external decoder calls"),
        ((:decoder_fallback_calls, :fallback_calls), "fallback calls"),
    )
        _require_zero_counters!(integrity_issues, objects, names, label)
    end

    hard = _hard_word(outcome)
    hard === nothing && push!(integrity_issues, "complete hard word is not exposed")
    hard !== nothing && length(hard) != 10200 &&
        push!(integrity_issues, "hard-word length is $(length(hard)), expected 10200")
    hasproperty(outcome, :posterior) && length(outcome.posterior) != 10200 &&
        push!(integrity_issues, "posterior length is $(length(outcome.posterior)), expected 10200")
    hasproperty(outcome, :channel_mean) && length(outcome.channel_mean) != 12 &&
        push!(integrity_issues, "terminal channel-mean length is $(length(outcome.channel_mean)), expected 12")
    hasproperty(outcome, :channel_llr) && length(outcome.channel_llr) != 10200 &&
        push!(integrity_issues, "channel-LLR length is $(length(outcome.channel_llr)), expected 10200")
    if hasproperty(outcome, :messages)
        messages = getproperty(outcome, :messages)
        hasproperty(messages, :sweeps) && getproperty(messages, :sweeps) != 6 &&
            push!(integrity_issues, "message state did not retain six sweeps")
        hasproperty(messages, :rebases) && getproperty(messages, :rebases) != 1 &&
            push!(integrity_issues, "message state did not retain one rebase")
    end
    for name in (:syndrome_history, :known_bits_history, :crc_history,
                 :certificate_history, :posterior_rms_history,
                 :message_change_history)
        hasproperty(trace, name) && length(getproperty(trace, name)) == 6 ||
            push!(integrity_issues, "six-entry `$name` trace is missing")
    end
    hasproperty(trace, :covariance_used_in_likelihood) &&
        trace.covariance_used_in_likelihood === false ||
        push!(integrity_issues, "covariance entered the point likelihood")
    hasproperty(trace, :truth_dependent_selection) &&
        trace.truth_dependent_selection === false ||
        push!(integrity_issues, "truth-dependent selection flag changed")
    hasproperty(trace, :no_external_decoder) && trace.no_external_decoder ||
        push!(integrity_issues, "external-decoder boundary changed")
    hasproperty(trace, :no_decoder_derivative) && trace.no_decoder_derivative ||
        push!(integrity_issues, "decoder-derivative boundary changed")
    hasproperty(trace, :no_fallback_output) && trace.no_fallback_output ||
        push!(integrity_issues, "fallback boundary changed")
    if hasproperty(trace, :decoder_audit)
        decoder_audit = trace.decoder_audit
        decoder_audit.bp_calls == 0 && all(iszero, values(decoder_audit.work)) ||
            push!(integrity_issues, "external decoder audit is nonzero")
    else
        push!(integrity_issues, "external decoder audit is missing")
    end
    hasproperty(trace, :status) && getproperty(trace, :status) !=
        _required_property(outcome, :status) &&
        push!(integrity_issues, "trace and outcome status disagree")

    (; numerical_gate_passed=isempty(numerical_issues),
       integrity_gate_passed=isempty(integrity_issues),
       numerical_issues, integrity_issues)
end

function timing_record(measured, outcome=nothing)
    solve_seconds = if outcome !== nothing && hasproperty(outcome, :trace) &&
                       hasproperty(outcome.trace, :solve_seconds)
        try
            Float64(outcome.trace.solve_seconds)
        catch
            -1.0
        end
    else
        -1.0
    end
    Dict{String,Any}(
        "end_to_end_seconds" => measured.time,
        "solve_seconds" => solve_seconds,
        "allocated_bytes" => measured.bytes,
        "allocation_count" => Base.gc_alloc_count(measured.gcstats),
        "gc_seconds" => measured.gctime,
        "gc_allocd" => measured.gcstats.allocd,
        "gc_malloc" => measured.gcstats.malloc,
        "gc_realloc" => measured.gcstats.realloc,
        "gc_poolalloc" => measured.gcstats.poolalloc,
        "gc_bigalloc" => measured.gcstats.bigalloc,
        "gc_freecall" => measured.gcstats.freecall,
        "gc_total_time_ns" => measured.gcstats.total_time,
        "gc_pause_count" => measured.gcstats.pause,
        "gc_full_sweep_count" => measured.gcstats.full_sweep,
        "compile_seconds" => measured.compile_time,
        "recompile_seconds" => measured.recompile_time,
        "lock_conflicts" => measured.lock_conflicts,
    )
end

"""Fsync an unvalidated receiver return before any payload-truth access."""
function persist_raw_call(output, group, index, outcome, measured)
    directory = joinpath(output, group, "call_$(lpad(index, 2, '0'))")
    state_path = joinpath(directory, "raw_outcome.bin")
    trace_path = joinpath(directory, "raw_trace.bin")
    payload_path = joinpath(directory, "raw_payload.bin")
    timing_path = joinpath(directory, "raw_timing.toml")
    save_serialized(state_path, outcome)
    save_serialized(trace_path,
        hasproperty(outcome, :trace) ? outcome.trace : nothing)
    save_serialized(payload_path,
        hasproperty(outcome, :payload) ? outcome.payload : nothing)
    timing = timing_record(measured, outcome)
    timing["call_index"] = index
    timing["warmup"] = group == "warmup"
    save_toml(timing_path, timing)
    hashes = Dict(
        "raw_outcome_sha256" => sha_file(state_path),
        "raw_trace_sha256" => sha_file(trace_path),
        "raw_payload_artifact_sha256" => sha_file(payload_path),
        "raw_timing_sha256" => sha_file(timing_path),
    )
    (; directory, timing, hashes)
end

function call_receiver(decoder, plan, waveform)
    Base.invokelatest(decoder, plan, waveform;
        time_limit=TIME_LIMIT_SECONDS, observer=nothing)
end

function require_environment()
    topology = H.require_environment()
    topology.allowed_cpu == REQUIRED_CPU && topology.cpus_allowed_list ==
        string(REQUIRED_CPU) || error("runner must be pinned to logical CPU $REQUIRED_CPU")
    topology
end

function input_identity(case)
    Dict{String,Any}(
        "case_id" => CASE_ID,
        "configuration" => "n1024-p15",
        "capture" => 1,
        "hydrophone" => 1,
        "snr_db" => 10.0,
        "frame" => 36,
        "payload_bits" => PAYLOAD_BITS,
        "snapshot" => case.actual.snapshot,
        "payload_seed" => case.actual.payload_seed,
        "noise_seed" => case.actual.noise_seed,
        "reference_power" => case.reference_power,
        "noise_power" => case.noise_power,
        "graph_sha256" => case.graph.parity_sha256,
        "capture_sha256" => case.actual.capture_sha256,
        "payload_sha256" => case.actual.payload_sha256,
        "transmitted_sha256" => case.actual.transmitted_sha256,
        "replayed_sha256" => case.actual.replayed_sha256,
        "noise_sha256" => case.actual.noise_sha256,
        "received_sha256" => case.actual.received_sha256,
        "corrected_sha256" => case.actual.corrected_sha256,
        "reference_match" => true,
    )
end

function main(args=ARGS)
    options = parse_arguments(args)
    options.contention || error("--contention must remain true for this disclosed run")
    topology = require_environment()
    ispath(options.out) && error("refusing to replace existing output: $(options.out)")
    sha_file(FROZEN_LOCK) == H.FROZEN_LOCK_SHA256 || error("frozen lock changed")
    sha_file(REFERENCE_INDEX) == H.REFERENCE_INDEX_SHA256 ||
        error("reference index changed")
    H.verify_receiver_source_hashes()
    entries = H.lock_entries()
    H.verify_frozen(entries)
    expected = H.target_reference()
    expected["configuration"] == "n1024-p15" && expected["pilot_id"] == "p15" &&
        expected["capture"] == "1" && expected["hydrophone"] == "1" &&
        expected["snr_db"] == "10.0" && expected["frame"] == "36" &&
        expected["payload_bits"] == string(PAYLOAD_BITS) ||
        error("target reference coordinates changed")

    local_files = local_source_files()
    before_hashes = H.source_hashes(local_files)
    mkpath(options.out)
    started = now(UTC)
    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()

    try
        archives = H.archive_sources(options.out, local_files, entries)
        replay = H.load_replay(archives.frozen)
        paper = H.load_paper_support(archives.frozen)
        receiver_module = load_receiver(archives.current)
        prepare = Base.invokelatest(getfield, receiver_module,
            :prepare_physical_point_nms_2pass)
        decoder = Base.invokelatest(getfield, receiver_module,
            :decode_physical_point_nms_2pass)
        case = Base.invokelatest(H.generate_case, replay, paper, archives.frozen, expected)

        save_serialized(joinpath(options.out, "input", "acquired_samples.bin"),
                        case.waveform)
        save_serialized(joinpath(options.out, "input", "lfm_trace.bin"),
                        case.diagnostics)
        save_toml(joinpath(options.out, "input", "identity.toml"), input_identity(case))

        GC.gc(true)
        plan_measured = @timed Base.invokelatest(prepare, deepcopy(case.receiver),
            PAYLOAD_BITS, case.settings.fc, case.settings.fs)
        plan = plan_measured.value
        plan === nothing && error("receiver preparation returned nothing")
        validate_prepared_plan(plan)
        plan_timing = timing_record(plan_measured)
        plan_timing["plan_type"] = string(typeof(plan))
        plan_timing["timing_boundary"] =
            "static receiver preparation only; excluded from per-frame decode time"
        save_toml(joinpath(options.out, "plan", "raw_timing.toml"), plan_timing)

        warmup_signatures = Dict{String,Any}[]
        for index in 1:WARMUP_CALLS
            before = copy(case.waveform)
            measured = @timed call_receiver(decoder, plan, case.waveform)
            outcome = measured.value
            persist_raw_call(options.out, "warmup", index, outcome, measured)
            case.waveform == before || error("warmup $index changed authenticated waveform")
            inspection = merge_scrub_inspection(
                inspect_outcome(outcome), scrub_issues(plan))
            inspection.numerical_gate_passed || error(
                "warmup $index numerical gate failed: " *
                join(inspection.numerical_issues, "; "))
            inspection.integrity_gate_passed || error(
                "warmup $index integrity gate failed: " *
                join(inspection.integrity_issues, "; "))
            signature = discrete_signature(outcome)
            push!(warmup_signatures, signature)
            save_toml(joinpath(options.out, "warmup",
                "call_$(lpad(index, 2, '0'))", "validated_receipt.toml"),
                merge(state_hashes(outcome), signature))
        end
        all(signature -> signature == first(warmup_signatures), warmup_signatures) ||
            error("the two warmups returned different discrete outputs")

        save_toml(joinpath(options.out, "cpu_topology.toml"), Dict(
            "allowed_cpu" => topology.allowed_cpu,
            "cpus_allowed_list" => topology.cpus_allowed_list,
            "core_id" => topology.core_id,
            "package_id" => topology.package_id,
            "thread_siblings_list" => topology.thread_siblings_list,
            "sibling_cpus" => topology.sibling_cpus,
        ))
        process = H.process_snapshot(options.out, topology)
        a2_competitors = filter(line -> occursin(H.A2_ROOT, line),
                                process.competitors)

        outcomes = Any[]
        timings = Dict{String,Any}[]
        inspections = Any[]
        signatures = Dict{String,Any}[]
        raw_artifacts = Dict{String,Any}[]
        waveform_unchanged = Bool[]
        for index in 1:TIMED_CALLS
            GC.gc(true)
            before = copy(case.waveform)
            measured = @timed call_receiver(decoder, plan, case.waveform)
            outcome = measured.value
            push!(waveform_unchanged, case.waveform == before)
            raw = persist_raw_call(options.out, "measured", index, outcome, measured)
            inspection = merge_scrub_inspection(
                inspect_outcome(outcome), scrub_issues(plan))
            signature = discrete_signature(outcome)
            push!(outcomes, outcome)
            push!(timings, raw.timing)
            push!(inspections, inspection)
            push!(signatures, signature)
            push!(raw_artifacts, raw.hashes)
            validated = merge(state_hashes(outcome), signature, Dict(
                "numerical_gate_passed" => inspection.numerical_gate_passed,
                "integrity_gate_passed" => inspection.integrity_gate_passed,
                "numerical_issues" => inspection.numerical_issues,
                "integrity_issues" => inspection.integrity_issues,
                "waveform_unchanged" => last(waveform_unchanged),
            ))
            save_toml(joinpath(raw.directory, "validated_receipt.toml"), validated)
        end
        length(outcomes) == TIMED_CALLS && length(timings) == TIMED_CALLS &&
            length(inspections) == TIMED_CALLS && length(signatures) == TIMED_CALLS &&
            length(raw_artifacts) == TIMED_CALLS &&
            length(waveform_unchanged) == TIMED_CALLS ||
            error("timed-call receipt cardinality changed")

        # Every raw outcome, trace, payload and timing receipt is durable before
        # this first use of the transmitted payload truth.
        truth_path = joinpath(options.out, "scoring", "transmitted_bits.bin")
        save_serialized(truth_path, case.bits)
        call_results = Dict{String,Any}[]
        for index in 1:TIMED_CALLS
            outcome = outcomes[index]
            payload = BitVector(_required_property(outcome, :payload))
            length(payload) == PAYLOAD_BITS || error(
                "timed call $index returned an unscorable payload length")
            errors = count(payload .!= case.bits)
            seconds = Float64(timings[index]["end_to_end_seconds"])
            push!(call_results, merge(timings[index], signatures[index],
                raw_artifacts[index], Dict{String,Any}(
                    "call_index" => index,
                    "payload_errors" => errors,
                    "decoded_bits" => PAYLOAD_BITS,
                    "payload_ber" => errors / PAYLOAD_BITS,
                    "seconds_per_1000_payload_bits" =>
                        seconds * 1000 / PAYLOAD_BITS,
                    "numerical_gate_passed" =>
                        inspections[index].numerical_gate_passed,
                    "integrity_gate_passed" =>
                        inspections[index].integrity_gate_passed,
                    "numerical_issues" => inspections[index].numerical_issues,
                    "integrity_issues" => inspections[index].integrity_issues,
                    "waveform_unchanged" => waveform_unchanged[index],
                )))
        end

        seconds = Float64[call["end_to_end_seconds"] for call in call_results]
        median_seconds = median(seconds)
        median_per_1000 = median_seconds * 1000 / PAYLOAD_BITS
        speed_gate = median_seconds <= SPEED_LIMIT_SECONDS &&
            median_per_1000 <= SPEED_LIMIT_SECONDS_PER_1000_PAYLOAD_BITS
        numerical_gate = all(call["numerical_gate_passed"] for call in call_results)
        integrity_gate = all(call["integrity_gate_passed"] for call in call_results) &&
            all(waveform_unchanged)
        deterministic_gate = all(signature -> signature == first(warmup_signatures),
                                 signatures)
        result = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID,
            "source_attempt_id" => SOURCE_ATTEMPT_ID,
            "case_id" => CASE_ID,
            "payload_bits" => PAYLOAD_BITS,
            "warmup_calls" => WARMUP_CALLS,
            "timed_calls" => TIMED_CALLS,
            "plan_end_to_end_seconds" => plan_timing["end_to_end_seconds"],
            "plan_allocated_bytes" => plan_timing["allocated_bytes"],
            "plan_allocation_count" => plan_timing["allocation_count"],
            "median_end_to_end_seconds" => median_seconds,
            "median_seconds_per_1000_payload_bits" => median_per_1000,
            "speed_limit_seconds" => SPEED_LIMIT_SECONDS,
            "speed_limit_seconds_per_1000_payload_bits" =>
                SPEED_LIMIT_SECONDS_PER_1000_PAYLOAD_BITS,
            "speed_gate_passed" => speed_gate,
            "numerical_gate_passed" => numerical_gate,
            "integrity_gate_passed" => integrity_gate,
            "deterministic_discrete_output_gate_passed" => deterministic_gate,
            "scientific_gate_passed" => speed_gate && numerical_gate &&
                integrity_gate && deterministic_gate,
            "raw_ber_reported" => true,
            "payload_errors_per_call" =>
                Int[call["payload_errors"] for call in call_results],
            "payload_ber_per_call" =>
                Float64[call["payload_ber"] for call in call_results],
            "syndrome_per_call" =>
                Int[call["syndrome"] for call in call_results],
            "crc_valid_per_call" =>
                String[call["crc_valid"] for call in call_results],
            "certificate_valid_per_call" =>
                Bool[call["certificate_valid"] for call in call_results],
            "calls" => call_results,
            "truth_artifact_sha256" => sha_file(truth_path),
            "truth_payload_sha256" => sha_bits(case.bits),
            "output_durable_before_truth_scoring" => true,
            "cpu_affinity" => topology.cpus_allowed_list,
            "cpu_allowed" => topology.allowed_cpu,
            "cpu_core_id" => topology.core_id,
            "cpu_package_id" => topology.package_id,
            "cpu_thread_siblings" => topology.thread_siblings_list,
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "fftw_threads" => 1,
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
            "contention_disclosed" => options.contention,
            "active_competing_processes" => process.competitors,
            "active_a2_processes" => a2_competitors,
            "physical_core_competing_pids" => process.physical_core_competing_pids,
            "physical_core_competing_processes" => process.physical_core_competitors,
            "physical_core_competitor_scope" =>
                "instantaneous ps PSR snapshot over CPU 2 and its sibling; not scheduler history",
            "process_snapshot_sha256" => process.sha256,
            "campaign_launch_authorized" => false,
            "stop_required" => true,
            "claim_boundary" =>
                "one authenticated p15 speed-biased diagnostic; not a BER curve, population estimate, or campaign authorization",
        )
        save_toml(joinpath(options.out, "result.toml"), result)
        status = "completed"
    catch error
        failure = sprint(showerror, error, catch_backtrace())
    end

    source_unchanged = try
        H.source_hashes(local_files) == before_hashes && H.verify_frozen(entries)
    catch
        false
    end
    source_unchanged || begin
        status = "source_changed"
        isempty(failure) && (failure = "source closure changed during run")
    end
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "source_attempt_id" => SOURCE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "source_hashes" => before_hashes,
        "source_unchanged" => source_unchanged,
        "frozen_lock_sha256" => H.FROZEN_LOCK_SHA256,
        "reference_index_sha256" => H.REFERENCE_INDEX_SHA256,
        "configuration_sha256" => H.CONFIG_SHA256,
        "graph_sha256" => H.GRAPH_SHA256,
        "corrected_waveform_sha256" => H.CORRECTED_SHA256,
        "truth_policy" =>
            "all five raw outcomes, traces, payloads, timings, and allocation receipts fsynced before payload-truth access",
        "timing_protocol" =>
            "plan construction reported separately; two same-specialization warmups; GC outside each of five timed full calls",
        "time_limit_seconds" => TIME_LIMIT_SECONDS,
        "warmup_calls" => WARMUP_CALLS,
        "timed_calls" => TIMED_CALLS,
        "required_cpu" => REQUIRED_CPU,
        "campaign_launch_authorized" => false,
        "stop_required" => true,
        "cpu_topology" => Dict(
            "allowed_cpu" => topology.allowed_cpu,
            "cpus_allowed_list" => topology.cpus_allowed_list,
            "core_id" => topology.core_id,
            "package_id" => topology.package_id,
            "thread_siblings_list" => topology.thread_siblings_list,
            "sibling_cpus" => topology.sibling_cpus,
        ),
        "scientific_gate_passed" => get(result, "scientific_gate_passed", false),
        "result" => result,
    )
    save_toml(joinpath(options.out, "manifest.toml"), manifest)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "scientific_gate_passed" => get(result, "scientific_gate_passed", false),
        "speed_gate_passed" => get(result, "speed_gate_passed", false),
        "campaign_launch_authorized" => false,
        "stop_required" => true,
        "manifest_sha256" => sha_file(joinpath(options.out, "manifest.toml")),
        "artifact_hashes" => H.artifact_hashes(options.out),
    )
    save_toml(joinpath(options.out, "completion.toml"), completion)
    println("physical-point two-pass NMS p15 speed diagnostic: $status; $(options.out)")
    isempty(failure) || println(stderr, failure)
    status == "completed" ? 0 : 2
end

end # module RunPhysicalPointNMS2PassP15Speed

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunPhysicalPointNMS2PassP15Speed.main())
end
