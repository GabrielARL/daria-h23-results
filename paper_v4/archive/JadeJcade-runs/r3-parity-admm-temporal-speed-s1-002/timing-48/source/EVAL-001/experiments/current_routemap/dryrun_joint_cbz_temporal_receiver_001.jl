#!/usr/bin/env julia
# Generated-data-only dry run of the complete registered anchor body on a
# clean frame of the registered p075 modem (the runner's generated clean case:
# payload seed = configuration seed + 90,305, a clean delay channel with a
# little noise): once faithfully, with
# the clean frame's own codeword as the truth, which must pass every gate; and
# once with a swapped truth (the frame's XFER-style neighbour 1978 word), which
# exercises the wrong-word evaluation and the post-run profiles.  It never
# opens a Red capture, never creates a registered result root and never reads
# TEMPORAL-001's archived prior.
#
#   SONIQUE_ROOT=... julia --startup-file=no --project=<env> \
#     experiments/current_routemap/dryrun_joint_cbz_temporal_receiver_001.jl OUTPUT_DIRECTORY

using JadeJcade
using Random
using Statistics
using TOML

length(ARGS) == 1 || error("usage: dryrun_joint_cbz_temporal_receiver_001.jl OUTPUT_DIRECTORY")
include(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_001.jl"))
const RXR = TEMPORALRX001Runner
const OUT = RXR.assert_dryrun_output_path(abspath(ARGS[1]))
(ispath(OUT) || islink(OUT)) && error("output already exists: $OUT")
const T = RXR.T
const R = RXR.R
const B = RXR.B
const CORE = RXR.CORE

function main()
    paper = R.load_paper_support(R.require_sonique())
    mkpath(OUT)
    case = Base.invokelatest(RXR.generated_clean_case, T.RED2, paper)
    warm = Base.invokelatest(RXR.warmup, case)
    # Faithful: the clean frame's own codeword is the truth; every gate must pass.
    faithful = joinpath(OUT, "faithful")
    mkpath(faithful)
    started = time()
    completion = Base.invokelatest(RXR.anchor_body, faithful, case, warm)
    completion["elapsed_seconds"] = time() - started
    completion["output_sha256"] = RXR.hash_outputs(faithful)
    RXR.write_toml(joinpath(faithful, "completion.toml"), completion)
    completion["gate_passed"] === true || error("the faithful clean-frame anchor did not pass every gate")
    completion["prior_reproduction"].checked === false || error("the dry run must not check the measured prior")
    # Swapped: the frame's neighbour-1978 word as the truth exercises the wrong-word branch.
    swapped = joinpath(OUT, "swapped")
    mkpath(swapped)
    structure = B.check_structure(case.problem)
    truth = R.full_codeword(case.candidate, case.code, case.payload).word
    other = B.flipped(truth, B.codeword_flips(structure, (RXR.XFER_WINNING_NEIGHBOUR,)))
    swapped_completion = Base.invokelatest(RXR.anchor_body, swapped, case, warm; truth_override=other)
    swapped_completion["output_sha256"] = RXR.hash_outputs(swapped)
    RXR.write_toml(joinpath(swapped, "completion.toml"), swapped_completion)
    # The returned word is the clean frame's own codeword; against the swapped
    # truth it differs at every coordinate where neighbour 1978's word differs
    # from the truth (the message bit and the parity bits of its column).
    expected_errors = count(other .!= truth)
    swapped_completion["gate_passed"] === false &&
        swapped_completion["accepted"] === true &&
        swapped_completion["correctness_gate_passed"] === false &&
        swapped_completion["evaluation"].coded_errors == expected_errors > 0 &&
        haskey(swapped_completion["post_run_profiles"], "returned") &&
        haskey(swapped_completion["post_run_profiles"], "terminal") ||
        error("the swapped-truth anchor did not exercise the wrong-word branch as registered")
    RXR.write_toml(joinpath(OUT, "dryrun_summary.toml"), Dict(
        "attempt_id" => RXR.ATTEMPT_ID,
        "generated_data_only" => true,
        "red_captures_opened" => false,
        "registered_result_root_created" => false,
        "measured_prior_read" => false,
        "faithful" => Dict(
            "gate_passed" => completion["gate_passed"],
            "numerical_gate_passed" => completion["numerical_gate_passed"],
            "correctness_gate_passed" => completion["correctness_gate_passed"],
            "updates_run" => completion["updates_run"],
            "first_valid_update" => completion["first_valid_update"],
            "clean_first_word" => completion["clean_first_word"],
            "candidate_elapsed_seconds" => completion["candidate_elapsed_seconds"],
            "elapsed_seconds" => completion["elapsed_seconds"]),
        "swapped" => Dict(
            "gate_passed" => swapped_completion["gate_passed"],
            "coded_errors" => swapped_completion["evaluation"].coded_errors,
            "post_run_profiles" => collect(keys(swapped_completion["post_run_profiles"])),
            "returned_profiled_gap" => swapped_completion["post_run_profiles"]["returned"]["profiled_gap"])))
    println("dry run complete: faithful_gate_passed=", completion["gate_passed"],
        " updates=", completion["updates_run"],
        " swapped_coded_errors=", swapped_completion["evaluation"].coded_errors,
        " receiver_seconds=", round(completion["candidate_elapsed_seconds"]; digits=1))
end

main()
