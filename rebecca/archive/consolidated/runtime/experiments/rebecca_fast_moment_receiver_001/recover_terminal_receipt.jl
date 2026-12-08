#!/usr/bin/env julia

module RecoverRebeccaFastMomentReceiverReceipt

using Dates
using Serialization
using SHA
using TOML

const ATTEMPT_ID = "R3-REBECCA-FAST-MOMENT-RECEIVER-001"
const CASE_ID = "p05-snr10-red1-h1-f36"
const EXPECTED_PAYLOAD_BITS = 2024
const EXPECTED_TRUTH_SHA256 =
    "dd58f66736bebb7a90e008615b64a0cbff46e85b0896811b45f5b947543e5075"

sha_file(path) = bytes2hex(open(SHA.sha256,path))
sha_payload(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))
sha_multipliers(values) = bytes2hex(SHA.sha256(reinterpret(UInt8,values)))

function save_toml(path,value)
    open(path,"w") do io
        TOML.print(io,value;sorted=true)
        flush(io)
    end
end

function require_equal(actual,expected,label)
    actual == expected || error("$label changed: $actual != $expected")
end

function total(trace,field)
    sum(record -> record.accepted && hasproperty(record.bit,field) ?
        Int(getproperty(record.bit,field)) : 0,trace.records;init=0)
end

function validate_original_receipt(output,manifest,completion)
    require_equal(manifest["attempt_id"],ATTEMPT_ID,"manifest attempt")
    require_equal(manifest["case_id"],CASE_ID,"manifest case")
    require_equal(manifest["status"],"execution_failed","original status")
    require_equal(completion["status"],"execution_failed","completion status")
    occursin("Collection has multiple elements",completion["failure"]) ||
        error("original failure is not the known post-processing-only bug")
    occursin("run_anchor.jl:325",completion["failure"]) ||
        error("original failure location changed")
    manifest["source_unchanged"] === true || error("source changed during execution")
    manifest["evidence_unchanged"] === true || error("evidence changed during execution")
    manifest["retained_receipt_unchanged"] === true ||
        error("retained receipt changed during execution")
    completion["source_unchanged"] === true || error("completion reports source change")
    completion["evidence_unchanged"] === true || error("completion reports evidence change")
    completion["retained_receipt_unchanged"] === true ||
        error("completion reports retained receipt change")
    require_equal(sha_file(joinpath(output,"manifest.toml")),
                  completion["manifest_sha256"],"original manifest hash")
    for (relative,expected) in completion["artifact_hashes"]
        require_equal(sha_file(joinpath(output,relative)),expected,
                      "original artifact $relative")
    end
    for (relative,expected) in manifest["source_hashes"]
        require_equal(sha_file(joinpath(output,"source","runtime",relative)),
                      expected,"frozen source $relative")
    end
    for (relative,expected) in manifest["evidence_hashes"]
        require_equal(sha_file(joinpath(output,"evidence",relative)),expected,
                      "frozen evidence $relative")
    end
    for (relative,expected) in manifest["retained_receipt_hashes"]
        require_equal(sha_file(joinpath(output,"retained_exact_receipt",relative)),
                      expected,"retained receipt $relative")
    end
    nothing
end

function validate_candidate(output,row,trace,payload,multipliers)
    require_equal(row["attempt_id"],ATTEMPT_ID,"measurement attempt")
    require_equal(row["case_id"],CASE_ID,"measurement case")
    row["strict_validation_passed"] === true || error("strict validation missing")
    row["measured"] === true || error("candidate is not measured")
    require_equal(row["status"],"certified_exit","candidate status")
    row["usable_output"] === true && row["numerical_valid"] === true ||
        error("candidate output is not usable and numerical")
    row["syndrome"] == 0 && row["known_bits_valid"] === true &&
        row["crc_valid"] === true || error("hard certificate failed")
    length(payload) == EXPECTED_PAYLOAD_BITS || error("payload length changed")
    length(multipliers) == 36012 && all(isfinite,multipliers) ||
        error("final multipliers are invalid")
    require_equal(sha_payload(payload),row["payload_output_sha256"],
                  "payload output hash")
    require_equal(sha_multipliers(multipliers),row["multiplier_output_sha256"],
                  "multiplier output hash")
    require_equal(trace.final_multiplier_sha256,row["multiplier_output_sha256"],
                  "trace multiplier hash")
    trace.attempt_id == Symbol(ATTEMPT_ID) || trace.attempt_id == ATTEMPT_ID ||
        error("trace attempt changed")
    trace.status === :certified_exit && trace.usable_output && trace.numerical_valid ||
        error("trace certificate failed")
    trace.inner_solver === :fast_moment_newton || error("wrong inner solver")
    trace.penalty_beta == 0.0 && trace.temperature == 1.0 &&
        trace.centered_dual === true || error("objective changed")
    trace.schwarz_bit_weight == 8.0 && trace.schwarz_check_weight == 1.0 ||
        error("Schwarz weights changed")
    trace.multiplier_initializations == 1 && trace.multiplier_resets == 0 ||
        error("multiplier persistence changed")
    trace.checks == 7452 && trace.edges == 36012 || error("graph changed")
    trace.bp_calls == 0 && trace.minsum_calls == 0 &&
        trace.decoder_derivative_calls == 0 && trace.decoder_audit.bp_calls == 0 &&
        all(iszero,values(trace.decoder_audit.work)) ||
        error("forbidden decoder work detected")
    length(trace.records) == trace.accepted_outer == row["accepted_outer"] ||
        error("outer record count changed")

    maximum_joint_increase = -Inf
    maximum_belief_increase = -Inf
    maximum_channel_increase = -Inf
    for record in trace.records
        record.accepted || error("rejected outer record retained")
        bit=record.bit
        bit.inner_solver === :fast_moment_newton || error("wrong bit solver")
        bit.residual <= 1e-7 && bit.normalization_error <= 1e-7 ||
            error("belief feasibility tolerance exceeded")
        bit.pattern_evaluations >= 1 && bit.warm_coordinate_sweeps == 1 ||
            error("exact pattern/warm-sweep contract changed")
        bit.bp_calls == 0 && bit.minsum_calls == 0 &&
            bit.decoder_derivative_calls == 0 && bit.fallback_outputs == 0 ||
            error("forbidden bit-block fallback detected")
        allowance=1e-10*(1+max(abs(record.objective_before),
                               abs(record.objective_after)))
        record.objective_after <= record.objective_before+allowance ||
            error("joint objective increased")
        bit.objective <= bit.prior_objective+allowance ||
            error("belief objective increased")
        record.channel.accepted || error("channel step rejected")
        record.channel.after <= record.channel.before+allowance ||
            error("channel objective increased")
        maximum_joint_increase=max(maximum_joint_increase,
            record.objective_after-record.objective_before)
        maximum_belief_increase=max(maximum_belief_increase,
            bit.objective-bit.prior_objective)
        maximum_channel_increase=max(maximum_channel_increase,
            record.channel.after-record.channel.before)
    end
    isapprox(trace.final_objective,row["final_objective"];atol=0,rtol=0) ||
        error("trace and timing final objectives differ")
    isapprox(trace.initial_objective,row["initial_objective"];atol=0,rtol=0) ||
        error("trace and timing initial objectives differ")
    Dict{String,Any}(
        "objective_monotonicity_verified"=>true,
        "maximum_joint_objective_increase"=>maximum_joint_increase,
        "maximum_belief_objective_increase"=>maximum_belief_increase,
        "maximum_channel_objective_increase"=>maximum_channel_increase,
        "final_multiplier_sha256"=>trace.final_multiplier_sha256,
        "final_multiplier_norm"=>trace.final_multiplier_norm,
    )
end

function main(args=ARGS)
    length(args)==2 && args[1]=="--out" ||
        error("usage: recover_terminal_receipt.jl --out EXISTING_OUTPUT_DIRECTORY")
    output=abspath(args[2])
    isdir(output) || error("missing retained output: $output")
    terminal_result=joinpath(output,"terminal_result.toml")
    terminal_completion=joinpath(output,"terminal_completion.toml")
    recovery_scoring=joinpath(output,"recovery_scoring.toml")
    any(ispath,(terminal_result,terminal_completion,recovery_scoring)) &&
        error("refusing to replace an existing recovery receipt")

    original_manifest_path=joinpath(output,"manifest.toml")
    original_completion_path=joinpath(output,"completion.toml")
    original_manifest_sha=sha_file(original_manifest_path)
    original_completion_sha=sha_file(original_completion_path)
    manifest=TOML.parsefile(original_manifest_path)
    completion=TOML.parsefile(original_completion_path)
    validate_original_receipt(output,manifest,completion)

    measured_root=joinpath(output,"measured")
    calls=sort(filter(name->isdir(joinpath(measured_root,name)),readdir(measured_root)))
    require_equal(calls,["call-01"],"durable measured-call set")
    call_root=joinpath(measured_root,"call-01")
    row=TOML.parsefile(joinpath(call_root,"validated_measurement.toml"))
    trace=deserialize(joinpath(call_root,"trace.bin"))
    payload=deserialize(joinpath(call_root,"payload.bin"))
    multipliers=deserialize(joinpath(call_root,"multipliers.bin"))
    diagnostics=validate_candidate(output,row,trace,payload,multipliers)

    retained_manifest=TOML.parsefile(joinpath(output,"retained_exact_receipt",
                                               "manifest.toml"))
    retained=retained_manifest["result"]["measured"]
    retained_payload=deserialize(joinpath(output,"retained_exact_receipt",
                                           "measured","payload.bin"))
    require_equal(payload,retained_payload,"candidate/retained payload")
    require_equal(sha_payload(payload),retained["payload_sha256"],
                  "candidate/retained payload hash")
    objective_delta=abs(row["final_objective"]-retained["final_objective"])
    objective_tolerance=1e-7*(1+abs(retained["final_objective"]))
    objective_delta <= objective_tolerance ||
        error("terminal objective differs from retained receipt")
    row["accepted_outer"] == retained["accepted_outer"] ||
        error("accepted outer count differs from retained receipt")

    # This is the first truth deserialization in the recovered terminal path.
    # The candidate payload, trace, multiplier vector and raw timing already
    # existed in the immutable execution-failed receipt before this script ran.
    truth=deserialize(joinpath(output,"evidence","truth","transmitted_bits.bin"))
    require_equal(sha_payload(truth),EXPECTED_TRUTH_SHA256,"truth identity")
    payload_errors=count(payload .!= truth)
    payload_errors == 0 || error("candidate returned $payload_errors payload errors")
    scoring=Dict{String,Any}(
        "attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
        "truth_payload_sha256"=>EXPECTED_TRUTH_SHA256,
        "truth_opened_utc"=>string(now(UTC)),
        "truth_policy"=>
            "opened only in recovery after the sole selected measured payload, trace, multipliers, and timing were durable",
        "payload_errors"=>payload_errors,
        "payload_bits"=>length(payload),
        "no_additional_candidate_call"=>true,
    )
    save_toml(recovery_scoring,scoring)

    elapsed=Float64(row["end_to_end_seconds"])
    normalized=Float64(row["seconds_per_1000_payload_bits"])
    retained_elapsed=Float64(retained["end_to_end_seconds"])
    result=Dict{String,Any}(
        "schema_version"=>1,"attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
        "status"=>"completed_clear_miss",
        "original_execution_status"=>"execution_failed",
        "original_failure_class"=>"post-processing-only payload collection bug",
        "original_manifest_sha256"=>original_manifest_sha,
        "original_completion_sha256"=>original_completion_sha,
        "original_execution_receipt_retained"=>true,
        "frozen_source_closure_verified"=>true,
        "execution_source_unchanged"=>true,
        "execution_evidence_unchanged"=>true,
        "execution_retained_receipt_unchanged"=>true,
        "measured_call_count"=>1,
        "no_additional_candidate_call"=>true,
        "stopped_after_first_call_at_or_above_five_seconds"=>true,
        "end_to_end_seconds"=>elapsed,
        "seconds_per_1000_payload_bits"=>normalized,
        "solve_seconds"=>Float64(row["solve_seconds"]),
        "frame_gate_passed"=>false,
        "normalized_gate_passed"=>false,
        "launch_eligible"=>false,
        "gate_reason"=>
            "sole measured call was at least five seconds; protocol stopped and three-call median was not formed",
        "strict_validation_passed"=>true,
        "exact_certificate_verified"=>true,
        "payload_errors"=>payload_errors,
        "syndrome"=>Int(row["syndrome"]),
        "known_bits_valid"=>Bool(row["known_bits_valid"]),
        "crc_valid"=>Bool(row["crc_valid"]),
        "initial_objective"=>Float64(row["initial_objective"]),
        "final_objective"=>Float64(row["final_objective"]),
        "accepted_outer"=>Int(row["accepted_outer"]),
        "max_marginal_residual"=>Float64(row["max_marginal_residual"]),
        "max_gradient_norm"=>Float64(row["max_gradient_norm"]),
        "inner_iterations"=>Int(row["inner_iterations"]),
        "analytic_evaluations"=>Int(row["analytic_evaluations"]),
        "dual_evaluations"=>Int(row["dual_evaluations"]),
        "hessian_products"=>Int(row["hessian_products"]),
        "cg_iterations"=>Int(row["cg_iterations"]),
        "line_search_backtracks"=>Int(row["line_search_backtracks"]),
        "fast_moment_safe_checks"=>Int(row["fast_moment_safe_checks"]),
        "fast_moment_fallback_checks"=>Int(row["fast_moment_fallback_checks"]),
        "objective_monotonicity"=>diagnostics,
        "retained_comparison"=>Dict{String,Any}(
            "attempt_id"=>String(retained_manifest["attempt_id"]),
            "end_to_end_seconds"=>retained_elapsed,
            "speedup"=>retained_elapsed/elapsed,
            "payloads_identical"=>true,
            "accepted_outer"=>Int(retained["accepted_outer"]),
            "final_objective"=>Float64(retained["final_objective"]),
            "objective_absolute_difference"=>objective_delta,
            "objective_tolerance"=>objective_tolerance,
            "inner_iterations"=>Int(retained["inner_iterations"]),
            "analytic_evaluations"=>Int(retained["analytic_evaluations"]),
            "hessian_products"=>Int(retained["hessian_products"]),
            "multiplier_comparison"=>
                "unavailable: retained exact receipt contains no multiplier vector",
        ),
        "contention_disclosed"=>Bool(manifest["contention_disclosed"]),
        "contention_note"=>String(manifest["contention_note"]),
        "claim_boundary"=>
            "one authenticated Red anchor and one measured call; no BER, population-speed, or campaign claim",
    )
    save_toml(terminal_result,result)
    terminal=Dict{String,Any}(
        "schema_version"=>1,"attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
        "status"=>"completed_clear_miss","launch_eligible"=>false,
        "original_execution_receipt_retained"=>true,
        "original_manifest_sha256"=>original_manifest_sha,
        "original_completion_sha256"=>original_completion_sha,
        "no_additional_candidate_call"=>true,
        "artifact_hashes"=>Dict(
            "recovery_scoring.toml"=>sha_file(recovery_scoring),
            "terminal_result.toml"=>sha_file(terminal_result),
            "completion.toml"=>original_completion_sha,
            "manifest.toml"=>original_manifest_sha,
            "measured/call-01/raw_measurement.toml"=>
                sha_file(joinpath(call_root,"raw_measurement.toml")),
            "measured/call-01/validated_measurement.toml"=>
                sha_file(joinpath(call_root,"validated_measurement.toml")),
            "measured/call-01/trace.bin"=>sha_file(joinpath(call_root,"trace.bin")),
            "measured/call-01/payload.bin"=>sha_file(joinpath(call_root,"payload.bin")),
            "measured/call-01/multipliers.bin"=>
                sha_file(joinpath(call_root,"multipliers.bin")),
        ),
    )
    save_toml(terminal_completion,terminal)
    println("REBECCA fast-moment recovery: completed_clear_miss; $output")
    0
end

end

if abspath(PROGRAM_FILE)==@__FILE__
    exit(RecoverRebeccaFastMomentReceiverReceipt.main())
end
