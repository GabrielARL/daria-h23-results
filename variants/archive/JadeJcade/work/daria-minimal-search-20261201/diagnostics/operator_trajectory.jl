#!/usr/bin/env julia

module MajorizedOperatorTrajectory

using Serialization
using SHA
using Statistics
using TOML

const CASE_ID = "p05-snr30-red1-h1-f23"
const TRACE_RELATIVE = Dict(
    1 => "cases/$CASE_ID/repeat-1/trace.bin",
    2 => "cases/$CASE_ID/repeat-2/trace.bin",
)
const POSTERIOR_RELATIVE = Dict(
    1 => "cases/$CASE_ID/repeat-1/posterior.bin",
    2 => "cases/$CASE_ID/repeat-2/posterior.bin",
)

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function parse_args(args)
    values = Dict{String,String}()
    index = 1
    while index <= length(args)
        index == length(args) && error("missing value for $(args[index])")
        option = args[index]
        option in ("--anchor", "--toml", "--csv") || error(
            "usage: operator_trajectory.jl --anchor ROOT --toml REPORT --csv ROWS")
        key = option[3:end]
        haskey(values, key) && error("duplicate option $option")
        values[key] = args[index + 1]
        index += 2
    end
    all(haskey(values, key) for key in ("anchor", "toml", "csv")) || error(
        "usage: operator_trajectory.jl --anchor ROOT --toml REPORT --csv ROWS")
    anchor = realpath(abspath(values["anchor"]))
    toml = abspath(values["toml"])
    csv = abspath(values["csv"])
    isdir(anchor) || error("anchor root is not a directory: $anchor")
    ispath(toml) && error("refusing to replace existing output: $toml")
    ispath(csv) && error("refusing to replace existing output: $csv")
    dirname(toml) == dirname(csv) || error("TOML and CSV must share a directory")
    (; anchor, toml, csv)
end

function require_hash(path, expected, label)
    actual = sha_file(path)
    actual == expected || error("$label SHA-256 mismatch: $actual != $expected")
    actual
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

function metric_summary(values)
    data = Float64.(values)
    Dict{String,Any}(
        "count" => length(data),
        "minimum" => minimum(data),
        "median" => median(data),
        "mean" => mean(data),
        "maximum" => maximum(data),
        "sum" => sum(data),
        "first" => first(data),
        "last" => last(data),
    )
end

function row(update)
    actual = update.before_b - update.after_b
    predicted = update.before_b - update.bit_surrogate_after
    predicted > 0 || error("nonpositive surrogate decrease at update $(update.step)")
    maximum_initial = update.bit_initial_kkt.maximum_projected_residual
    rms_initial = update.bit_initial_kkt.projected_residual_rms
    violation_initial = update.bit_initial_kkt.maximum_kkt_violation
    free = update.bit_final_kkt.free_coordinates
    (
        step=update.step,
        actual_bit_decrease=actual,
        predicted_surrogate_decrease=predicted,
        majorant_gap=update.bit_majorant_gap,
        actual_to_predicted_ratio=actual / predicted,
        majorant_gap_fraction_of_actual=update.bit_majorant_gap / actual,
        initial_projected_kkt_max=maximum_initial,
        final_projected_kkt_max=update.bit_final_kkt.maximum_projected_residual,
        projected_kkt_max_contraction=update.bit_final_kkt.maximum_projected_residual /
            maximum_initial,
        initial_projected_kkt_rms=rms_initial,
        final_projected_kkt_rms=update.bit_final_kkt.projected_residual_rms,
        projected_kkt_rms_contraction=update.bit_final_kkt.projected_residual_rms /
            rms_initial,
        initial_maximum_kkt_violation=violation_initial,
        final_maximum_kkt_violation=update.bit_final_kkt.maximum_kkt_violation,
        maximum_kkt_violation_contraction=update.bit_final_kkt.maximum_kkt_violation /
            violation_initial,
        free_coordinates=free,
        changed_coordinates=update.bit_changed_coordinates,
        changed_fraction=update.bit_changed_coordinates / free,
        bit_kkt_converged=update.bit_kkt_converged,
        bit_certificate_passed=update.bit_certificate_passed,
        channel_decrease=update.before_C - update.after_C,
        channel_stationarity_passed=update.stationarity_passed,
        integrality_rms=update.integrality_rms,
        integrality_max=update.integrality_max,
        primal_rms=update.primal_rms,
        dual_rms=update.dual_rms,
        syndrome=update.syndrome,
        after_b_physical=update.after_b_terms.physical,
        after_b_anchor=update.after_b_terms.anchor,
        after_b_binary=update.after_b_terms.binary,
        after_b_consensus=update.after_b_terms.consensus,
        after_b_expected_variance=update.after_b_terms.expected_variance,
        after_C_physical=update.after_C_terms.physical,
        after_C_anchor=update.after_C_terms.anchor,
        after_C_binary=update.after_C_terms.binary,
        after_C_consensus=update.after_C_terms.consensus,
        after_C_expected_variance=update.after_C_terms.expected_variance,
        after_update_consensus=update.after_update_terms.consensus,
    )
end

function select_summary(rows, name)
    metric_summary(getproperty.(rows, name))
end

function window_report(rows, range)
    selected = rows[range]
    bit = sum(row.actual_bit_decrease for row in selected)
    channel = sum(row.channel_decrease for row in selected)
    Dict{String,Any}(
        "first_update" => first(range),
        "last_update" => last(range),
        "actual_bit_decrease_sum" => bit,
        "channel_decrease_sum" => channel,
        "bit_fraction_of_within_block_decrease" => bit / (bit + channel),
        "actual_to_predicted_ratio_median" =>
            median(row.actual_to_predicted_ratio for row in selected),
        "projected_kkt_max_contraction_median" =>
            median(row.projected_kkt_max_contraction for row in selected),
        "projected_kkt_rms_contraction_median" =>
            median(row.projected_kkt_rms_contraction for row in selected),
        "maximum_kkt_violation_contraction_median" =>
            median(row.maximum_kkt_violation_contraction for row in selected),
        "changed_coordinates_median" =>
            median(row.changed_coordinates for row in selected),
        "changed_fraction_median" =>
            median(row.changed_fraction for row in selected),
    )
end

function checkpoint(row)
    Dict{String,Any}(String(name) => getproperty(row, name) for name in (
        :step, :actual_bit_decrease, :predicted_surrogate_decrease,
        :majorant_gap, :actual_to_predicted_ratio,
        :final_projected_kkt_max, :final_projected_kkt_rms,
        :final_maximum_kkt_violation, :changed_coordinates,
        :changed_fraction, :channel_decrease, :integrality_rms,
        :integrality_max, :primal_rms, :dual_rms, :syndrome,
        :after_b_physical, :after_b_anchor, :after_b_binary,
        :after_b_consensus, :after_b_expected_variance,
    ))
end

function write_csv(path, rows)
    names = propertynames(first(rows))
    atomic_write(path) do io
        println(io, join(String.(names), ','))
        for row in rows
            println(io, join((string(getproperty(row, name)) for name in names), ','))
        end
    end
end

function main(args=ARGS)
    VERSION == v"1.12.6" || error("trajectory diagnostic requires Julia 1.12.6")
    parsed = parse_args(args)
    completion_path = joinpath(parsed.anchor, "completion.toml")
    completion = TOML.parsefile(completion_path)
    declared = completion["artifact_sha256"]

    trace_paths = Dict(repeat => joinpath(parsed.anchor, relative)
        for (repeat, relative) in TRACE_RELATIVE)
    posterior_paths = Dict(repeat => joinpath(parsed.anchor, relative)
        for (repeat, relative) in POSTERIOR_RELATIVE)
    trace_hashes = Dict{Int,String}()
    posterior_hashes = Dict{Int,String}()
    for repeat in 1:2
        trace_hashes[repeat] = require_hash(trace_paths[repeat],
            String(declared[TRACE_RELATIVE[repeat]]), "repeat-$repeat trace")
        posterior_hashes[repeat] = require_hash(posterior_paths[repeat],
            String(declared[POSTERIOR_RELATIVE[repeat]]), "repeat-$repeat posterior")
    end

    traces = Dict(repeat => deserialize(trace_paths[repeat]) for repeat in 1:2)
    posteriors = Dict(repeat => deserialize(posterior_paths[repeat]) for repeat in 1:2)
    traces[1].updates == traces[2].updates || error(
        "repeat scientific update records differ")
    posteriors[1] == posteriors[2] || error("repeat posteriors differ")
    updates = traces[1].updates
    length(updates) == 50 || error("expected 50 updates, found $(length(updates))")
    all(update -> update.completed && update.numerical_status == :passed,
        updates) || error("not every stored update is complete and numerically passed")
    all(update -> update.bit_certificate_passed, updates) || error(
        "not every stored bit certificate passed")
    all(update -> update.stationarity_passed, updates) || error(
        "not every stored channel stationarity certificate passed")
    all(update -> !update.bit_kkt_gate, updates) || error(
        "unexpected bit KKT gate in stored trace")

    rows = row.(updates)
    all(row -> row.majorant_gap >= -updates[row.step].bit_majorization.tolerance,
        rows) || error("a majorant gap exceeds its registered tolerance")

    posterior = posteriors[1]
    bits = (posterior .+ 1.0) ./ 2.0
    fixed = traces[1].returned_fixed_mask
    length(bits) == length(fixed) || error("posterior/fixed-mask length mismatch")
    free_indices = findall(.!fixed)
    bound_tolerance = 64eps(Float64)
    free_exact_zero = count(index -> bits[index] == 0.0, free_indices)
    free_exact_one = count(index -> bits[index] == 1.0, free_indices)
    free_interior = count(index -> bound_tolerance < bits[index] < 1.0 - bound_tolerance,
        free_indices)
    free_within_001 = count(index -> min(bits[index], 1.0 - bits[index]) <= 0.01,
        free_indices)

    bit_sum = sum(row.actual_bit_decrease for row in rows)
    predicted_sum = sum(row.predicted_surrogate_decrease for row in rows)
    gap_sum = sum(row.majorant_gap for row in rows)
    channel_sum = sum(row.channel_decrease for row in rows)
    report = Dict{String,Any}(
        "schema_version" => 1,
        "scope" => "offline analysis of existing authenticated update traces; no receiver, channel profile, decoder, or state update called",
        "attempt_id" => String(traces[1].attempt_id),
        "case_id" => CASE_ID,
        "source" => Dict(
            "path" => realpath(@__FILE__),
            "sha256" => sha_file(@__FILE__),
        ),
        "inputs" => Dict(
            "anchor_root" => parsed.anchor,
            "anchor_completion_path" => completion_path,
            "anchor_completion_sha256" => sha_file(completion_path),
            "repeat_1_trace_path" => trace_paths[1],
            "repeat_1_trace_sha256" => trace_hashes[1],
            "repeat_2_trace_path" => trace_paths[2],
            "repeat_2_trace_sha256" => trace_hashes[2],
            "repeat_1_posterior_sha256" => posterior_hashes[1],
            "repeat_2_posterior_sha256" => posterior_hashes[2],
        ),
        "validation" => Dict(
            "repeat_scientific_updates_exactly_equal" => true,
            "repeat_posteriors_exactly_equal" => true,
            "updates" => length(rows),
            "all_updates_complete" => true,
            "all_bit_certificates_passed" => true,
            "all_channel_stationarity_certificates_passed" => true,
            "bit_kkt_gate_enabled" => false,
            "bit_kkt_converged_updates" => count(row -> row.bit_kkt_converged, rows),
        ),
        "definitions" => Dict(
            "actual_bit_decrease" => "before_b - after_b",
            "predicted_surrogate_decrease" => "before_b - bit_surrogate_after",
            "majorant_gap" => "bit_surrogate_after - after_b; nonnegative in exact arithmetic",
            "projected_kkt_contraction" => "final divided by initial for the same frozen-C,z,u bit block",
            "changed_fraction" => "bit_changed_coordinates divided by free_coordinates",
            "channel_decrease" => "before_C - after_C for the exact conditional channel solve",
        ),
        "aggregate" => Dict(
            "actual_bit_decrease" => select_summary(rows, :actual_bit_decrease),
            "predicted_surrogate_decrease" =>
                select_summary(rows, :predicted_surrogate_decrease),
            "majorant_gap" => select_summary(rows, :majorant_gap),
            "actual_to_predicted_ratio" =>
                select_summary(rows, :actual_to_predicted_ratio),
            "majorant_gap_fraction_of_actual" =>
                select_summary(rows, :majorant_gap_fraction_of_actual),
            "initial_projected_kkt_max" =>
                select_summary(rows, :initial_projected_kkt_max),
            "final_projected_kkt_max" =>
                select_summary(rows, :final_projected_kkt_max),
            "projected_kkt_max_contraction" =>
                select_summary(rows, :projected_kkt_max_contraction),
            "projected_kkt_rms_contraction" =>
                select_summary(rows, :projected_kkt_rms_contraction),
            "maximum_kkt_violation_contraction" =>
                select_summary(rows, :maximum_kkt_violation_contraction),
            "changed_coordinates" => select_summary(rows, :changed_coordinates),
            "changed_fraction" => select_summary(rows, :changed_fraction),
            "channel_decrease" => select_summary(rows, :channel_decrease),
            "integrality_rms" => select_summary(rows, :integrality_rms),
            "integrality_max" => select_summary(rows, :integrality_max),
            "primal_rms" => select_summary(rows, :primal_rms),
            "dual_rms" => select_summary(rows, :dual_rms),
            "syndrome" => select_summary(rows, :syndrome),
            "actual_bit_decrease_sum" => bit_sum,
            "predicted_surrogate_decrease_sum" => predicted_sum,
            "majorant_gap_sum" => gap_sum,
            "predicted_fraction_of_actual_bit_decrease" => predicted_sum / bit_sum,
            "majorant_gap_fraction_of_actual_bit_decrease" => gap_sum / bit_sum,
            "channel_decrease_sum" => channel_sum,
            "bit_fraction_of_all_within_block_decrease" =>
                bit_sum / (bit_sum + channel_sum),
            "syndrome_decrease_steps" =>
                count(index -> rows[index].syndrome < rows[index - 1].syndrome, 2:50),
            "syndrome_increase_steps" =>
                count(index -> rows[index].syndrome > rows[index - 1].syndrome, 2:50),
            "integrality_rms_decrease_steps" => count(index ->
                rows[index].integrality_rms < rows[index - 1].integrality_rms, 2:50),
            "integrality_rms_increase_steps" => count(index ->
                rows[index].integrality_rms > rows[index - 1].integrality_rms, 2:50),
        ),
        "windows" => [window_report(rows, range) for range in
            (1:10, 11:25, 26:40, 41:50)],
        "checkpoints" => [checkpoint(rows[index]) for index in
            (1, 2, 5, 10, 25, 40, 50)],
        "terminal_free_bit_occupancy" => Dict(
            "free_coordinates" => length(free_indices),
            "exact_zero" => free_exact_zero,
            "exact_one" => free_exact_one,
            "interior_beyond_64eps" => free_interior,
            "within_0p01_of_an_endpoint" => free_within_001,
        ),
        "availability" => Dict(
            "changed_coordinates_per_update_available" => true,
            "clipped_coordinates_per_update_available" => false,
            "clipping_note" => "the operator computes clipped_coordinates internally but the frozen trace schema stores only bit_changed_coordinates; terminal endpoint occupancy is not a reconstruction of per-update clipping",
        ),
        "interpretation_boundaries" => [
            "certified surrogate and actual descent do not establish conditional bit stationarity",
            "after_update and after_b augmented values across outer updates are not one monotone scalar sequence because the parity replicas and scaled duals change and the scaled-dual constant is omitted",
            "the syndrome belongs to thresholded soft bits and is a feasibility diagnostic, not an objective term",
            "this trace alone does not test omitted frequency, temporal, or robust objective mechanisms",
        ],
        "csv" => Dict("path" => parsed.csv),
    )

    write_csv(parsed.csv, rows)
    report["csv"]["sha256"] = sha_file(parsed.csv)
    atomic_write(parsed.toml) do io
        TOML.print(io, report; sorted=true)
    end
    println("operator trajectory written: $(parsed.toml)")
    println("rows written: $(parsed.csv)")
    nothing
end

isinteractive() || main()

end # module
