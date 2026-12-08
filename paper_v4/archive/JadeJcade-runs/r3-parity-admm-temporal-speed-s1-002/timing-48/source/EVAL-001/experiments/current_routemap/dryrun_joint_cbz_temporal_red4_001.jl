#!/usr/bin/env julia
# Generated-data-only dry run of the complete registered Red-4 ranking stage
# body (TEMPORAL-001's frozen `ranking_body` plus this card's annotations) on a
# clean frame of the registered p075 modem (payload seed = configuration seed
# + 90,305, a clean delay channel with a little noise), under a Red-4-shaped
# specification.  Every gate must pass and every annotation must be present.
# It never opens a Red capture, never creates a registered result root and
# never reads a measured record.
#
#   SONIQUE_ROOT=... julia --startup-file=no --project=<env> \
#     experiments/current_routemap/dryrun_joint_cbz_temporal_red4_001.jl OUTPUT_DIRECTORY

using JadeJcade
using Random
using Statistics
using TOML

length(ARGS) == 1 || error("usage: dryrun_joint_cbz_temporal_red4_001.jl OUTPUT_DIRECTORY")
include(joinpath(@__DIR__, "run_joint_cbz_temporal_red4_001.jl"))
const A = TEMPORALRED4001Runner
const OUT = A.assert_dryrun_output_path(abspath(ARGS[1]))
(ispath(OUT) || islink(OUT)) && error("output already exists: $OUT")
const T = A.T
const R = A.R

function main()
    paper = R.load_paper_support(R.require_sonique())
    mkpath(OUT)
    case = Base.invokelatest(A.generated_clean_case, A.RED4, paper)
    case.spec.capture == 4 && case.spec.name == "clean_red_4" && case.spec.stage == "red4" ||
        error("the generated case is not Red-4-shaped")
    stage = joinpath(OUT, "red4")
    mkpath(stage)
    started = time()
    completion = Base.invokelatest(A.stage_body, stage, case)
    completion["elapsed_seconds"] = time() - started
    completion["output_sha256"] = A.hash_outputs(stage)
    A.write_toml(joinpath(stage, "completion.toml"), completion)
    completion["gate_passed"] === true || error("the clean-frame ranking did not pass every gate")
    completion["failure_class"] == "none" || error("the clean-frame ranking recorded a failure class")
    completion["word_identities"]["registered_rows"] == 1850 ||
        error("the clean-frame ranking did not profile the registered 1,850 rows")
    completion["objective_blind_to_scoring"] === true && completion["seen_case"] === false ||
        error("the Red-4 annotations are absent")
    completion["next_stage_authorized"] === true && completion["receiver_authorized"] === true ||
        error("a passing ranking must authorize the contingent receiver")
    completion["stop_rule"] == A.stop_rule_text(true, "none") || error("unexpected stop-rule text")
    completion["descriptive_overrides"]["original"]["objective_blind_to_scoring"] === false ||
        error("the frozen body's original flag was not preserved")
    completion["contingent_receiver_attempt_id"] == A.CONTINGENT_RECEIVER_ATTEMPT_ID ||
        error("the contingent receiver card is not named")
    completion["receiver_run"] === false && completion["stopped_before_receiver"] === true ||
        error("the ranking body must not run a receiver")
    haskey(completion, "baseline_fails_on_this_case") || error("the baseline diagnostic is absent")
    for name in ("prior.toml", "prerequisite.toml", "neighbours.csv", "competitors.csv",
                 "xfer_reproduction.toml", "enumeration.toml", "start_independence.toml")
        isfile(joinpath(stage, name)) || error("the registered output $name is missing")
    end
    A.write_toml(joinpath(OUT, "dryrun_summary.toml"), Dict(
        "attempt_id" => A.ATTEMPT_ID,
        "generated_data_only" => true,
        "red_captures_opened" => false,
        "registered_result_root_created" => false,
        "measured_records_read" => false,
        "red4" => Dict(
            "gate_passed" => completion["gate_passed"],
            "failure_class" => completion["failure_class"],
            "registered_rows" => completion["word_identities"]["registered_rows"],
            "minimum_temporal_profiled_gap" => completion["minimum_temporal_profiled_gap"],
            "minimum_robust_profiled_gap" => completion["minimum_robust_profiled_gap"],
            "baseline_fails_on_this_case" => completion["baseline_fails_on_this_case"],
            "objective_blind_to_scoring" => completion["objective_blind_to_scoring"],
            "next_stage_authorized" => completion["next_stage_authorized"],
            "maximum_temporal_iterations" => completion["neighbours"]["maximum_temporal_iterations"],
            "prior_precision" => completion["prior"]["precision"],
            "elapsed_seconds" => completion["elapsed_seconds"])))
    println("dry run complete: gate_passed=", completion["gate_passed"],
        " rows=", completion["word_identities"]["registered_rows"],
        " min_temporal_gap=", completion["minimum_temporal_profiled_gap"],
        " seconds=", round(completion["elapsed_seconds"]; digits=1))
end

main()
