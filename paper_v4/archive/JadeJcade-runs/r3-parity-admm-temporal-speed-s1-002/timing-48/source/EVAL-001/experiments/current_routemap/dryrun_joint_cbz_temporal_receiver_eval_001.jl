#!/usr/bin/env julia
# Generated-data dry run only.  Preflight hashes the Red capture files for
# provenance, but this script never loads or reconstructs a registered tuple.

include(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_eval_001.jl"))
const E = TEMPORALRXEVAL001Runner

length(ARGS) == 1 || error("usage: dryrun_joint_cbz_temporal_receiver_eval_001.jl OUTPUT_DIR")
output = E.T.resolve_destination(ARGS[1])
for (label, forbidden) in (
        ("registered result root", E.RESULT_ROOT),
        ("registered worktree", E.WORKTREE),
        ("measured data directory", E.T.EXPECTED_DATA_DIR),
        ("Sonique checkout", E.R.EXPECTED_SONIQUE_ROOT),
        ("Julia environment", E.ENVIRONMENT))
    E.T.path_within(output, forbidden) && error("dry-run output is inside the $label")
end
(ispath(output) || islink(output)) && error("dry-run output already exists")

E.preflight_common(require_result_absent=true)
mkdir(output)
started = E.utc()
try
    paper = E.R.load_paper_support(E.R.require_sonique())
    clean = Base.invokelatest(E.RXR.generated_clean_case, E.T.RED3, paper;
        payload_seed_offset=91_002)
    spec = E.EvaluationCaseSpec("generated-clean", 0, "generated_clean", 1, 1,
        18.0, clean.spec.payload_seed, clean.spec.noise_seed,
        "generated:clean-frame", repeat("0", 64), 0)
    case = merge(clean, (; spec))
    stage = joinpath(output, "generated-clean")
    mkdir(stage)
    completion = Base.invokelatest(E.run_case, stage, case)
    row = E.case_row(completion)
    E.audit_case_artifacts(stage, row; write_record=true)
    E.audit_case_artifacts(stage, row)
    gate = completion["integrity_passed"] === true &&
        completion["same_corrected_samples"] === true &&
        completion["candidate_ran_first"] === true &&
        completion["candidate_serialized_before_jade"] === true &&
        completion["candidate"]["forbidden_call_audit_zero"] === true
    E.write_toml(joinpath(output, "completion.toml"), Dict(
        "attempt_id" => E.ATTEMPT_ID, "dry_run" => true,
        "generated_samples_only" => true, "gate_passed" => gate,
        "started_utc" => started, "finished_utc" => E.utc(),
        "case_completion_sha256" => E.sha_file(joinpath(stage, "completion.toml"))))
    gate || error("generated-data dry run failed")
    println("generated-data dry run passed: ", output)
catch err
    if !ispath(joinpath(output, "completion.toml"))
        E.write_toml(joinpath(output, "completion.toml"), Dict(
            "attempt_id" => E.ATTEMPT_ID, "dry_run" => true,
            "generated_samples_only" => true, "gate_passed" => false,
            "error" => first(sprint(showerror, err), 8000),
            "started_utc" => started, "finished_utc" => E.utc()))
    end
    rethrow()
end
