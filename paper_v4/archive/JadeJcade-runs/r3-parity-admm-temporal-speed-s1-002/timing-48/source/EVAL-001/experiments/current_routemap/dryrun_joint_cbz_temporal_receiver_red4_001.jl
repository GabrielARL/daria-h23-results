#!/usr/bin/env julia
# Generated-data-only dry run of the complete registered contingent-receiver
# stage body (RECEIVER-001's frozen `anchor_body` plus this card's annotations)
# on a clean frame of the registered p075 modem under a Red-4-shaped
# specification: once faithfully, with the clean frame's own codeword as the
# truth, which must pass every gate; and once with a swapped truth (the
# frame's neighbour-1978 word), which exercises the wrong-word evaluation, the
# failure mode and the closing stop rule.  It never opens a Red capture, never
# creates a registered result root, never reads a measured record and never
# reads the Red-4 ranking's records.
#
#   SONIQUE_ROOT=... julia --startup-file=no --project=<env> \
#     experiments/current_routemap/dryrun_joint_cbz_temporal_receiver_red4_001.jl OUTPUT_DIRECTORY

using JadeJcade
using Random
using Statistics
using TOML

length(ARGS) == 1 || error("usage: dryrun_joint_cbz_temporal_receiver_red4_001.jl OUTPUT_DIRECTORY")
include(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_red4_001.jl"))
const BR = TEMPORALRXRED4001Runner
const OUT = BR.assert_dryrun_output_path(abspath(ARGS[1]))
(ispath(OUT) || islink(OUT)) && error("output already exists: $OUT")
const RXR = BR.RXR
const T = BR.T
const R = BR.R
const B = BR.B

function main()
    paper = R.load_paper_support(R.require_sonique())
    mkpath(OUT)
    case = Base.invokelatest(RXR.generated_clean_case, BR.RED4, paper)
    case.spec.capture == 4 && case.spec.name == "clean_red_4" || error("the generated case is not Red-4-shaped")
    warm = Base.invokelatest(RXR.warmup, case)
    # Faithful: the clean frame's own codeword is the truth; every gate must pass.
    faithful = joinpath(OUT, "faithful")
    mkpath(faithful)
    started = time()
    completion = Base.invokelatest(BR.stage_body, faithful, case, warm)
    completion["elapsed_seconds"] = time() - started
    completion["output_sha256"] = BR.hash_outputs(faithful)
    BR.write_toml(joinpath(faithful, "completion.toml"), completion)
    completion["gate_passed"] === true || error("the faithful clean-frame receiver did not pass every gate")
    completion["prior_reproduction"].checked === false || error("the dry run must not check a measured prior")
    completion["seen_case"] === false && completion["transfer_claimed"] === false ||
        error("the Red-4 annotations are absent")
    completion["failure_mode"] == "none" && completion["blind_end_to_end_decode_one_frame"] === true ||
        error("a passing stage must record no failure mode")
    completion["stop_rule"] == BR.stop_rule_text(true, "none") || error("unexpected stop-rule text")
    completion["case"]["selection_rule"] == BR.RED4_SELECTION_RULE ||
        error("the Red-4 selection rule is not recorded")
    completion["descriptive_overrides"]["original"]["seen_case"] === true ||
        error("the frozen body's original flag was not preserved")
    completion["xfer_winning_neighbour_diagnostic_applicable"] === false ||
        error("the XFER diagnostic must be marked inapplicable")
    # Swapped: the frame's neighbour-1978 word as the truth exercises the wrong-word branch.
    swapped = joinpath(OUT, "swapped")
    mkpath(swapped)
    structure = B.check_structure(case.problem)
    truth = R.full_codeword(case.candidate, case.code, case.payload).word
    other = B.flipped(truth, B.codeword_flips(structure, (RXR.XFER_WINNING_NEIGHBOUR,)))
    swapped_completion = Base.invokelatest(BR.stage_body, swapped, case, warm; truth_override=other)
    swapped_completion["output_sha256"] = BR.hash_outputs(swapped)
    BR.write_toml(joinpath(swapped, "completion.toml"), swapped_completion)
    expected_errors = count(other .!= truth)
    swapped_completion["gate_passed"] === false &&
        swapped_completion["accepted"] === true &&
        swapped_completion["correctness_gate_passed"] === false &&
        swapped_completion["evaluation"].coded_errors == expected_errors > 0 &&
        swapped_completion["failure_mode"] == "a wrong word passed the CRC and was returned" &&
        swapped_completion["blind_end_to_end_decode_one_frame"] === false &&
        swapped_completion["stop_rule"] == BR.stop_rule_text(false, swapped_completion["failure_mode"]) &&
        haskey(swapped_completion["post_run_profiles"], "returned") ||
        error("the swapped-truth stage did not exercise the wrong-word branch as registered")
    BR.write_toml(joinpath(OUT, "dryrun_summary.toml"), Dict(
        "attempt_id" => BR.ATTEMPT_ID,
        "generated_data_only" => true,
        "red_captures_opened" => false,
        "registered_result_root_created" => false,
        "measured_records_read" => false,
        "ranking_records_read" => false,
        "faithful" => Dict(
            "gate_passed" => completion["gate_passed"],
            "numerical_gate_passed" => completion["numerical_gate_passed"],
            "correctness_gate_passed" => completion["correctness_gate_passed"],
            "updates_run" => completion["updates_run"],
            "first_valid_update" => completion["first_valid_update"],
            "clean_first_word" => completion["clean_first_word"],
            "failure_mode" => completion["failure_mode"],
            "candidate_elapsed_seconds" => completion["candidate_elapsed_seconds"],
            "elapsed_seconds" => completion["elapsed_seconds"]),
        "swapped" => Dict(
            "gate_passed" => swapped_completion["gate_passed"],
            "coded_errors" => swapped_completion["evaluation"].coded_errors,
            "failure_mode" => swapped_completion["failure_mode"],
            "post_run_profiles" => collect(keys(swapped_completion["post_run_profiles"])),
            "returned_profiled_gap" => swapped_completion["post_run_profiles"]["returned"]["profiled_gap"])))
    println("dry run complete: faithful_gate_passed=", completion["gate_passed"],
        " updates=", completion["updates_run"],
        " swapped_failure_mode=", swapped_completion["failure_mode"],
        " receiver_seconds=", round(completion["candidate_elapsed_seconds"]; digits=1))
end

main()
