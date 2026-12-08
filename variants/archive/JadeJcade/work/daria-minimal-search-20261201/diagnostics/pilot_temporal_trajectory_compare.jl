#!/usr/bin/env julia

module PilotTemporalTrajectoryCompare

using Serialization
using SHA
using Statistics
using TOML

const CASE_ID = "p05-snr30-red1-h1-f23"
const PARENT_ATTEMPT = "R3-LS-EV-SCALED-ANCHOR-MAJOR-RED-H1-001"
const TEMPORAL_ATTEMPT = "R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001"
const PARENT_SOURCE_SHA256 =
    "826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c"
const TEMPORAL_SOURCE_SHA256 =
    "d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8"

const TRACE_RELATIVE = Dict(repeat =>
    "cases/$CASE_ID/repeat-$repeat/trace.bin" for repeat in 1:2)
const POSTERIOR_RELATIVE = Dict(repeat =>
    "cases/$CASE_ID/repeat-$repeat/posterior.bin" for repeat in 1:2)
const RECEIPT_RELATIVE = "cases/$CASE_ID/receipt.toml"
const INPUT_RELATIVE = "cases/$CASE_ID/input.toml"

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function parse_args(args)
    values = Dict{String,String}()
    index = 1
    while index <= length(args)
        index == length(args) && error("missing value for $(args[index])")
        option = args[index]
        option in ("--parent", "--temporal", "--toml", "--csv") || error(
            "usage: pilot_temporal_trajectory_compare.jl --parent ROOT --temporal ROOT --toml REPORT --csv ROWS")
        key = option[3:end]
        haskey(values, key) && error("duplicate option $option")
        values[key] = args[index + 1]
        index += 2
    end
    all(haskey(values, key) for key in
        ("parent", "temporal", "toml", "csv")) || error(
        "usage: pilot_temporal_trajectory_compare.jl --parent ROOT --temporal ROOT --toml REPORT --csv ROWS")
    parent = realpath(abspath(values["parent"]))
    temporal = realpath(abspath(values["temporal"]))
    toml = abspath(values["toml"])
    csv = abspath(values["csv"])
    parent != temporal || error("parent and temporal roots must differ")
    isdir(parent) && isdir(temporal) || error("both anchor roots must exist")
    ispath(toml) && error("refusing to replace existing output: $toml")
    ispath(csv) && error("refusing to replace existing output: $csv")
    dirname(toml) == dirname(csv) || error("TOML and CSV must share a directory")
    (; parent, temporal, toml, csv)
end

function atomic_write(writer, path)
    mkpath(dirname(path))
    temporary, io = mktemp(dirname(path))
    completed = false
    try
        writer(io)
        flush(io)
        close(io)
        ispath(path) && error("refusing to replace existing output: $path")
        mv(temporary, path)
        completed = true
    finally
        isopen(io) && close(io)
        !completed && ispath(temporary) && rm(temporary)
    end
    path
end

function require_declared(root, completion, relative, label)
    path = joinpath(root, relative)
    expected = String(completion["artifact_sha256"][relative])
    actual = sha_file(path)
    actual == expected || error("$label SHA-256 mismatch: $actual != $expected")
    (; path, sha256=actual)
end

function normalized_input(input)
    normalized = deepcopy(input)
    for key in ("attempt_id", "candidate_source", "candidate_source_sha256",
                "candidate_config")
        delete!(normalized, key)
    end
    normalized
end

function load_anchor(root, expected_attempt, expected_source_sha)
    completion_path = joinpath(root, "completion.toml")
    completion = TOML.parsefile(completion_path)
    completion["attempt_id"] == expected_attempt || error(
        "anchor names $(completion["attempt_id"]), expected $expected_attempt")
    completion["candidate_source_sha256"] == expected_source_sha || error(
        "recorded candidate source SHA-256 changed")
    source_path = realpath(String(completion["candidate_source"]))
    source_sha = sha_file(source_path)
    source_sha == expected_source_sha || error(
        "candidate source no longer matches the recorded SHA-256")
    completion["status"] == "complete_rejected" || error(
        "expected the durable rejected anchor")

    traces = Dict{Int,Any}()
    posteriors = Dict{Int,Any}()
    trace_inputs = Dict{Int,Any}()
    posterior_inputs = Dict{Int,Any}()
    for repeat in 1:2
        trace_inputs[repeat] = require_declared(root, completion,
            TRACE_RELATIVE[repeat], "$expected_attempt repeat-$repeat trace")
        posterior_inputs[repeat] = require_declared(root, completion,
            POSTERIOR_RELATIVE[repeat], "$expected_attempt repeat-$repeat posterior")
        traces[repeat] = deserialize(trace_inputs[repeat].path)
        posteriors[repeat] = deserialize(posterior_inputs[repeat].path)
    end
    traces[1].updates == traces[2].updates || error(
        "$expected_attempt repeat scientific update records differ")
    posteriors[1] == posteriors[2] || error(
        "$expected_attempt repeat posteriors differ")
    length(traces[1].updates) == 50 || error(
        "$expected_attempt does not contain 50 updates")
    all(update -> update.completed && update.numerical_status == :passed,
        traces[1].updates) || error("$expected_attempt has an incomplete update")
    all(update -> update.bit_certificate_passed,
        traces[1].updates) || error("$expected_attempt has a failed bit certificate")
    all(update -> update.stationarity_passed,
        traces[1].updates) || error("$expected_attempt has a failed channel certificate")

    receipt_input = require_declared(root, completion, RECEIPT_RELATIVE,
        "$expected_attempt receipt")
    case_input = require_declared(root, completion, INPUT_RELATIVE,
        "$expected_attempt input")
    receipt = TOML.parsefile(receipt_input.path)
    input = TOML.parsefile(case_input.path)
    (; root, completion_path, completion, source_path, source_sha,
       traces, posteriors, trace_inputs, posterior_inputs,
       receipt_path=receipt_input.path, receipt_sha=receipt_input.sha256,
       receipt, input_path=case_input.path, input_sha=case_input.sha256, input)
end

temporal_value(terms) = hasproperty(terms, :temporal) ?
    Float64(terms.temporal) : 0.0

function trajectory_row(update)
    actual = update.before_b - update.after_b
    predicted = update.before_b - update.bit_surrogate_after
    predicted > 0 || error("nonpositive predicted decrease at update $(update.step)")
    actual > 0 || error("nonpositive actual decrease at update $(update.step)")
    initial = update.bit_initial_kkt
    final = update.bit_final_kkt
    free = final.free_coordinates
    (
        step=update.step,
        actual_bit_decrease=actual,
        predicted_bit_decrease=predicted,
        majorant_gap=update.bit_majorant_gap,
        actual_to_predicted=actual / predicted,
        majorant_gap_fraction=update.bit_majorant_gap / actual,
        initial_kkt_max=initial.maximum_projected_residual,
        final_kkt_max=final.maximum_projected_residual,
        kkt_max_contraction=final.maximum_projected_residual /
            initial.maximum_projected_residual,
        initial_kkt_rms=initial.projected_residual_rms,
        final_kkt_rms=final.projected_residual_rms,
        kkt_rms_contraction=final.projected_residual_rms /
            initial.projected_residual_rms,
        initial_raw_kkt_max=initial.maximum_kkt_violation,
        final_raw_kkt_max=final.maximum_kkt_violation,
        raw_kkt_contraction=final.maximum_kkt_violation /
            initial.maximum_kkt_violation,
        free_coordinates=free,
        changed_coordinates=update.bit_changed_coordinates,
        changed_fraction=update.bit_changed_coordinates / free,
        bit_kkt_converged=update.bit_kkt_converged,
        channel_decrease=update.before_C - update.after_C,
        channel_relative_kkt=update.maximum_relative_kkt,
        physical_after_b=update.after_b_terms.physical,
        expected_variance_after_b=update.after_b_terms.expected_variance,
        anchor_after_b=update.after_b_terms.anchor,
        binary_after_b=update.after_b_terms.binary,
        consensus_after_b=update.after_b_terms.consensus,
        temporal_after_b=temporal_value(update.after_b_terms),
        base_after_b=update.after_b_terms.physical +
            update.after_b_terms.expected_variance +
            update.after_b_terms.anchor + update.after_b_terms.binary +
            update.after_b_terms.consensus,
        physical_after_C=update.after_C_terms.physical,
        expected_variance_after_C=update.after_C_terms.expected_variance,
        anchor_after_C=update.after_C_terms.anchor,
        binary_after_C=update.after_C_terms.binary,
        consensus_after_C=update.after_C_terms.consensus,
        temporal_after_C=temporal_value(update.after_C_terms),
        base_after_C=update.after_C_terms.physical +
            update.after_C_terms.expected_variance +
            update.after_C_terms.anchor + update.after_C_terms.binary +
            update.after_C_terms.consensus,
        primal_rms=update.primal_rms,
        dual_rms=update.dual_rms,
        integrality_rms=update.integrality_rms,
        integrality_max=update.integrality_max,
        maximum_abs_b_minus_z=update.maximum_abs_b_minus_z,
        syndrome=update.syndrome,
    )
end

function metric_summary(values)
    data = Float64.(values)
    Dict{String,Any}(
        "count" => length(data),
        "minimum" => minimum(data),
        "minimum_step" => argmin(data),
        "median" => median(data),
        "mean" => mean(data),
        "maximum" => maximum(data),
        "maximum_step" => argmax(data),
        "sum" => sum(data),
        "first" => first(data),
        "last" => last(data),
    )
end

function summarize(rows)
    names = (
        :actual_bit_decrease, :predicted_bit_decrease, :majorant_gap,
        :actual_to_predicted, :majorant_gap_fraction,
        :initial_kkt_max, :final_kkt_max, :kkt_max_contraction,
        :initial_kkt_rms, :final_kkt_rms, :kkt_rms_contraction,
        :initial_raw_kkt_max, :final_raw_kkt_max, :raw_kkt_contraction,
        :changed_coordinates, :changed_fraction,
        :channel_decrease, :channel_relative_kkt,
        :primal_rms, :dual_rms, :integrality_rms, :integrality_max,
        :maximum_abs_b_minus_z, :syndrome,
        :physical_after_b, :expected_variance_after_b, :anchor_after_b,
        :binary_after_b, :consensus_after_b, :temporal_after_b, :base_after_b,
        :physical_after_C, :expected_variance_after_C, :anchor_after_C,
        :binary_after_C, :consensus_after_C, :temporal_after_C, :base_after_C,
    )
    result = Dict{String,Any}(String(name) =>
        metric_summary(getproperty.(rows, name)) for name in names)
    bit_sum = sum(row.actual_bit_decrease for row in rows)
    predicted_sum = sum(row.predicted_bit_decrease for row in rows)
    gap_sum = sum(row.majorant_gap for row in rows)
    channel_sum = sum(row.channel_decrease for row in rows)
    result["predicted_fraction_of_actual_bit_decrease"] = predicted_sum / bit_sum
    result["majorant_gap_fraction_of_actual_bit_decrease"] = gap_sum / bit_sum
    result["bit_fraction_of_within_block_decrease"] =
        bit_sum / (bit_sum + channel_sum)
    result["bit_kkt_converged_updates"] =
        count(row -> row.bit_kkt_converged, rows)
    result["syndrome_decrease_steps"] = count(index ->
        rows[index].syndrome < rows[index - 1].syndrome, 2:length(rows))
    result["syndrome_increase_steps"] = count(index ->
        rows[index].syndrome > rows[index - 1].syndrome, 2:length(rows))
    result
end

function first_divergence(parent_rows, temporal_rows, name;
                          atol=1e-12, rtol=1e-12)
    for index in eachindex(parent_rows, temporal_rows)
        parent = getproperty(parent_rows[index], name)
        temporal = getproperty(temporal_rows[index], name)
        if parent isa Integer && temporal isa Integer
            parent == temporal || return index
        elseif !isapprox(parent, temporal; atol, rtol)
            return index
        end
    end
    0
end

function first_at_or_below(rows, threshold)
    found = findfirst(row -> row.syndrome <= threshold, rows)
    found === nothing ? 0 : Int(found)
end

function window_summary(rows, range)
    selected = rows[range]
    Dict{String,Any}(
        "first_update" => first(range),
        "last_update" => last(range),
        "syndrome_first" => first(selected).syndrome,
        "syndrome_last" => last(selected).syndrome,
        "syndrome_minimum" => minimum(row.syndrome for row in selected),
        "actual_bit_decrease_sum" =>
            sum(row.actual_bit_decrease for row in selected),
        "predicted_bit_decrease_sum" =>
            sum(row.predicted_bit_decrease for row in selected),
        "majorant_gap_sum" => sum(row.majorant_gap for row in selected),
        "majorant_gap_fraction_of_actual" =>
            sum(row.majorant_gap for row in selected) /
            sum(row.actual_bit_decrease for row in selected),
        "actual_to_predicted_median" =>
            median(row.actual_to_predicted for row in selected),
        "final_kkt_max_median" => median(row.final_kkt_max for row in selected),
        "kkt_max_contraction_median" =>
            median(row.kkt_max_contraction for row in selected),
        "changed_coordinates_median" =>
            median(row.changed_coordinates for row in selected),
        "primal_rms_last" => last(selected).primal_rms,
        "dual_rms_last" => last(selected).dual_rms,
        "integrality_rms_last" => last(selected).integrality_rms,
    )
end

function checkpoint(parent, temporal, index)
    Dict{String,Any}(
        "step" => index,
        "parent_syndrome" => parent.syndrome,
        "temporal_syndrome" => temporal.syndrome,
        "syndrome_delta_temporal_minus_parent" =>
            temporal.syndrome - parent.syndrome,
        "parent_final_kkt_max" => parent.final_kkt_max,
        "temporal_final_kkt_max" => temporal.final_kkt_max,
        "parent_majorant_gap_fraction" => parent.majorant_gap_fraction,
        "temporal_majorant_gap_fraction" => temporal.majorant_gap_fraction,
        "parent_changed_coordinates" => parent.changed_coordinates,
        "temporal_changed_coordinates" => temporal.changed_coordinates,
        "parent_primal_rms" => parent.primal_rms,
        "temporal_primal_rms" => temporal.primal_rms,
        "parent_dual_rms" => parent.dual_rms,
        "temporal_dual_rms" => temporal.dual_rms,
        "parent_integrality_rms" => parent.integrality_rms,
        "temporal_integrality_rms" => temporal.integrality_rms,
        "parent_base_after_C" => parent.base_after_C,
        "temporal_base_after_C" => temporal.base_after_C,
        "temporal_term_after_C" => temporal.temporal_after_C,
    )
end

function terminal_occupancy(anchor)
    posterior = anchor.posteriors[1]
    bits = (posterior .+ 1.0) ./ 2.0
    fixed = anchor.traces[1].returned_fixed_mask
    free = findall(.!fixed)
    tolerance = 64eps(Float64)
    Dict{String,Any}(
        "free_coordinates" => length(free),
        "exact_zero" => count(index -> bits[index] == 0.0, free),
        "exact_one" => count(index -> bits[index] == 1.0, free),
        "interior_beyond_64eps" => count(index ->
            tolerance < bits[index] < 1.0 - tolerance, free),
        "within_0p01_of_endpoint" => count(index ->
            min(bits[index], 1.0 - bits[index]) <= 0.01, free),
    )
end

function comparison_row(parent, temporal)
    values = Any[parent.step]
    names = propertynames(parent)[2:end]
    for name in names
        push!(values, getproperty(parent, name))
        push!(values, getproperty(temporal, name))
        parent_value = getproperty(parent, name)
        temporal_value = getproperty(temporal, name)
        if parent_value isa Bool
            push!(values, Int(temporal_value) - Int(parent_value))
        else
            push!(values, temporal_value - parent_value)
        end
    end
    names, values
end

function write_csv(path, parent_rows, temporal_rows)
    names = propertynames(first(parent_rows))[2:end]
    atomic_write(path) do io
        header = String["step"]
        for name in names
            append!(header, ("parent_$(name)", "temporal_$(name)",
                "delta_$(name)"))
        end
        println(io, join(header, ','))
        for index in eachindex(parent_rows, temporal_rows)
            _, values = comparison_row(parent_rows[index], temporal_rows[index])
            println(io, join(string.(values), ','))
        end
    end
end

function input_difference_keys(parent, temporal)
    keys_union = union(keys(parent), keys(temporal))
    sort!(String[key for key in keys_union
        if get(parent, key, nothing) != get(temporal, key, nothing)])
end

function main(args=ARGS)
    VERSION == v"1.12.6" || error("diagnostic requires Julia 1.12.6")
    parsed = parse_args(args)
    parent = load_anchor(parsed.parent, PARENT_ATTEMPT, PARENT_SOURCE_SHA256)
    temporal = load_anchor(parsed.temporal, TEMPORAL_ATTEMPT,
        TEMPORAL_SOURCE_SHA256)

    normalized_input(parent.input) == normalized_input(temporal.input) || error(
        "anchors do not share the same physical case and harness settings")
    parent.completion["artifact_sha256"]["cases/$CASE_ID/lfm_trace.bin"] ==
        temporal.completion["artifact_sha256"]["cases/$CASE_ID/lfm_trace.bin"] ||
        error("anchors do not share the same LFM trace")

    parent_trace = parent.traces[1]
    temporal_trace = temporal.traces[1]
    for name in (:problem_materialization, :initialization_rule,
                 :initialization_bits_sha256, :initialization_llr_min,
                 :initialization_llr_max, :initialization_llr_rms,
                 :exact_replay_noise_power, :objective_variances,
                 :problem_variances, :selected_candidate,
                 :acquisition_candidates, :returned_fixed_mask,
                 :returned_fixed_bits)
        getproperty(parent_trace, name) == getproperty(temporal_trace, name) ||
            error("trace input identity differs at $name")
    end

    parent_rows = trajectory_row.(parent_trace.updates)
    temporal_rows = trajectory_row.(temporal_trace.updates)
    all(row -> row.majorant_gap >= -1e-8, parent_rows) || error(
        "parent has a negative majorant gap beyond numerical tolerance")
    all(row -> row.majorant_gap >= -1e-8, temporal_rows) || error(
        "temporal candidate has a negative majorant gap beyond numerical tolerance")

    thresholds = (1000, 500, 200, 100, 50, 20, 11, 0)
    windows = (1:10, 11:25, 26:40, 41:50)
    checkpoint_indices = (1, 2, 3, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50)
    syndrome_less = count(index ->
        temporal_rows[index].syndrome < parent_rows[index].syndrome, 1:50)
    syndrome_equal = count(index ->
        temporal_rows[index].syndrome == parent_rows[index].syndrome, 1:50)
    syndrome_greater = 50 - syndrome_less - syndrome_equal

    report = Dict{String,Any}(
        "schema_version" => 1,
        "scope" => "offline comparison of two existing authenticated 50-update traces; no receiver, objective profile, decoder, truth-conditioned fit, state update, or additional iteration called",
        "source" => Dict(
            "path" => realpath(@__FILE__),
            "sha256" => sha_file(@__FILE__),
        ),
        "authentication" => Dict(
            "case_id" => CASE_ID,
            "normalized_case_inputs_exactly_equal" => true,
            "input_differences_before_normalization" =>
                input_difference_keys(parent.input, temporal.input),
            "lfm_trace_sha256" => String(get(
                parent.completion["artifact_sha256"],
                "cases/$CASE_ID/lfm_trace.bin", "")),
            "trace_input_identity_exactly_equal" => true,
            "parent_attempt" => PARENT_ATTEMPT,
            "parent_completion_path" => parent.completion_path,
            "parent_completion_sha256" => sha_file(parent.completion_path),
            "parent_receipt_path" => parent.receipt_path,
            "parent_receipt_sha256" => parent.receipt_sha,
            "parent_source_path" => parent.source_path,
            "parent_source_sha256" => parent.source_sha,
            "parent_trace_1_sha256" => parent.trace_inputs[1].sha256,
            "parent_trace_2_sha256" => parent.trace_inputs[2].sha256,
            "parent_repeat_updates_exactly_equal" => true,
            "parent_repeat_posteriors_exactly_equal" => true,
            "temporal_attempt" => TEMPORAL_ATTEMPT,
            "temporal_completion_path" => temporal.completion_path,
            "temporal_completion_sha256" => sha_file(temporal.completion_path),
            "temporal_receipt_path" => temporal.receipt_path,
            "temporal_receipt_sha256" => temporal.receipt_sha,
            "temporal_source_path" => temporal.source_path,
            "temporal_source_sha256" => temporal.source_sha,
            "temporal_trace_1_sha256" => temporal.trace_inputs[1].sha256,
            "temporal_trace_2_sha256" => temporal.trace_inputs[2].sha256,
            "temporal_repeat_updates_exactly_equal" => true,
            "temporal_repeat_posteriors_exactly_equal" => true,
        ),
        "terminal" => Dict(
            "parent_payload_errors" => parent.receipt["payload_errors"][1],
            "temporal_payload_errors" => temporal.receipt["payload_errors"][1],
            "parent_syndrome" => parent.receipt["syndrome"][1],
            "temporal_syndrome" => temporal.receipt["syndrome"][1],
            "parent_crc_valid" => parent.receipt["crc_valid"][1],
            "temporal_crc_valid" => temporal.receipt["crc_valid"][1],
            "parent_occupancy" => terminal_occupancy(parent),
            "temporal_occupancy" => terminal_occupancy(temporal),
        ),
        "parent" => summarize(parent_rows),
        "temporal" => summarize(temporal_rows),
        "divergence" => Dict(
            "first_syndrome_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :syndrome),
            "first_changed_coordinate_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :changed_coordinates),
            "first_final_kkt_max_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :final_kkt_max),
            "first_primal_rms_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :primal_rms),
            "first_dual_rms_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :dual_rms),
            "first_integrality_rms_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :integrality_rms),
            "first_physical_after_b_divergence_update" =>
                first_divergence(parent_rows, temporal_rows, :physical_after_b),
            "syndrome_temporal_less_steps" => syndrome_less,
            "syndrome_equal_steps" => syndrome_equal,
            "syndrome_temporal_greater_steps" => syndrome_greater,
            "syndrome_sum_parent" => sum(row.syndrome for row in parent_rows),
            "syndrome_sum_temporal" => sum(row.syndrome for row in temporal_rows),
        ),
        "threshold_crossings" => Dict(string(threshold) => Dict(
            "parent_first_update" => first_at_or_below(parent_rows, threshold),
            "temporal_first_update" => first_at_or_below(temporal_rows, threshold),
        ) for threshold in thresholds),
        "windows" => [Dict(
            "first_update" => first(range),
            "last_update" => last(range),
            "parent" => window_summary(parent_rows, range),
            "temporal" => window_summary(temporal_rows, range),
        ) for range in windows],
        "checkpoints" => [checkpoint(parent_rows[index], temporal_rows[index], index)
            for index in checkpoint_indices],
        "availability" => Dict(
            "per_update_syndrome_available" => true,
            "per_update_payload_errors_available" => false,
            "per_update_hard_words_available" => false,
            "per_update_clipping_available" => false,
            "terminal_payload_errors_available" => true,
        ),
        "interpretation_boundaries" => [
            "the temporal candidate and parent minimize different channel objectives, so absolute objective totals and channel-decrease magnitudes are not cross-objective rankings",
            "a passed majorization/descent certificate is not a bit-stationarity certificate; bit KKT remains diagnostic only",
            "syndrome is computed from thresholded soft bits and is not an objective term",
            "the two-error syndrome-11 endpoint is parity-infeasible; its payload-error count does not identify a final feasible wrong codeword",
            "terminal payload errors cannot be assigned to a particular update because per-update hard words were not stored",
            "this comparison isolates the recorded temporal intervention relative to its immediate parent but cannot attribute the remaining gap to any one omitted old-DARIA mechanism",
        ],
        "csv" => Dict("path" => parsed.csv),
    )

    write_csv(parsed.csv, parent_rows, temporal_rows)
    report["csv"]["sha256"] = sha_file(parsed.csv)
    atomic_write(parsed.toml) do io
        TOML.print(io, report; sorted=true)
    end
    println("pilot-temporal trajectory comparison written: $(parsed.toml)")
    println("rows written: $(parsed.csv)")
    nothing
end

isinteractive() || main()

end # module
