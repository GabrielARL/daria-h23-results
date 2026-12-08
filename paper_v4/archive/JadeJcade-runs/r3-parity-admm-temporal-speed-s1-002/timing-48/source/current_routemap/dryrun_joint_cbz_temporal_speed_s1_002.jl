#!/usr/bin/env julia
# Generated-data-only dry run of SPEED-S1's equivalence writer and stage
# handoff.  It never reconstructs or opens a Red capture and never creates the
# registered result root.

using FFTW, LinearAlgebra, TOML

length(ARGS) == 1 || error(
    "usage: dryrun_joint_cbz_temporal_speed_s1_002.jl /tmp/OUTPUT")
include(joinpath(@__DIR__, "run_joint_cbz_temporal_speed_s1_002.jl"))
const H = TEMPORALSPEEDS1002Runner
const OUT = abspath(only(ARGS))
startswith(OUT, "/tmp/") || error("dry-run output must be under /tmp: $OUT")
(ispath(OUT) || islink(OUT)) && error("dry-run output already exists: $OUT")
(ispath(H.RESULT_ROOT) || islink(H.RESULT_ROOT)) &&
    error("registered result root already exists before the dry run")
(ispath(H.PREVIOUS_RESULT_ROOT) || islink(H.PREVIOUS_RESULT_ROOT)) &&
    error("frozen SPEED-S1-001 result root unexpectedly exists")

function main()
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    Threads.nthreads() == 1 || error("one Julia thread required")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    BLAS.get_num_threads() == FFTW.get_num_threads() == 1 ||
        error("one BLAS and FFTW thread required")
    predecessor = H.verify_previous_attempt()
    predecessor.result_root_absent || error("SPEED-S1-001 result root is not absent")
    H.verify_worktree()

    started = time()
    stage = joinpath(OUT, "equivalence-generated")
    mkpath(joinpath(stage, "cases"))
    paper = H.R.load_paper_support(H.R.require_sonique())
    case = H.generated_case(paper)
    case.spec.capture == 4 && case.spec.name == "clean_red_4" ||
        error("dry run did not build PROFILE-002's generated fixture")
    summary = Base.invokelatest(H.equivalence_case,
        joinpath(stage, "cases", H.GENERATED_CASE_ID), H.GENERATED_CASE_ID, case;
        iterations=H.GENERATED_UPDATES, acceptance=false,
        archive_check=H.generated_archive_reproduction)
    aggregate = H.aggregate_equivalence([summary])
    aggregate["reference_archive_reproduction_passed"] === true ||
        error("generated reference did not reproduce PROFILE-002")
    aggregate["archive_full_reproduction_gate_passed"] === true ||
        error("generated full archive reproduction gate failed")
    aggregate["exact_discrete_trajectory_passed"] === true ||
        error("generated discrete trajectory gate failed")
    aggregate["continuous_trajectory_passed"] === true ||
        error("generated continuous trajectory gate failed")
    aggregate["system_exact_gate_passed"] === true ||
        error("generated same-state system audit failed")
    aggregate["system_nzval_exact_gate_passed"] === true ||
        error("generated system nzval exact gate failed")
    aggregate["system_rhs_exact_gate_passed"] === true ||
        error("generated system RHS exact gate failed")
    aggregate["system_permutation_exact_gate_passed"] === true ||
        error("generated CHOLMOD permutation exact gate failed")
    aggregate["implementation_counters_passed"] === true ||
        error("generated cache counter gate failed")
    aggregate["full_reproduction_gate_passed"] === true ||
        error("generated full reproduction gate failed")

    H.write_toml(joinpath(stage, "manifest.toml"), Dict{String,Any}(
        "attempt_id" => H.ATTEMPT_ID, "stage" => "equivalence-generated",
        "status" => "dry-run", "generated_data_only" => true,
        "previous_stage" => "none", "previous_completion_path" => "",
        "previous_completion_sha256" => "",
        "ledger_path" => H.LEDGER, "ledger_sha256" => predecessor.ledger_sha256,
        "predecessor_attempt" => "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001",
        "predecessor_result_root_absent" => predecessor.result_root_absent,
        "predecessor_ledger_entry_present" => predecessor.ledger_entry_present,
        "predecessor_failure_signature_present" => predecessor.failure_signature_present,
        "predecessor_registration_ledger_sha256" => predecessor.ledger_sha256,
        "predecessor_file_sha256" => predecessor.files,
        "red_captures_opened" => false, "registered_result_root_created" => false))
    completion = Dict{String,Any}(
        "attempt_id" => H.ATTEMPT_ID, "stage" => "equivalence-generated",
        "status" => "complete", "gate_passed" => true,
        "next_stage_authorized" => "equivalence-red4",
        "previous_stage" => "none", "previous_completion_path" => "",
        "previous_completion_sha256" => "",
        "ledger_path" => H.LEDGER, "ledger_sha256" => predecessor.ledger_sha256,
        "predecessor_attempt" => "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001",
        "predecessor_result_root_absent" => predecessor.result_root_absent,
        "predecessor_ledger_entry_present" => predecessor.ledger_entry_present,
        "predecessor_failure_signature_present" => predecessor.failure_signature_present,
        "predecessor_registration_ledger_sha256" => predecessor.ledger_sha256,
        "predecessor_file_sha256" => predecessor.files,
        "case_count" => 1, "case_order" => [H.GENERATED_CASE_ID],
        "case_order_unique" => true,
        "reference_archive_reproduction_passed" => true,
        "archive_full_reproduction_gate_passed" => true,
        "exact_discrete_trajectory_passed" => true,
        "continuous_trajectory_passed" => true,
        "continuous_tolerance" => H.TOLERANCE,
        "maximum_state_absolute_difference" =>
            aggregate["maximum_state_absolute_difference"],
        "maximum_trace_absolute_difference" =>
            aggregate["maximum_trace_absolute_difference"],
        "system_exact_gate_passed" => true,
        "system_nzval_exact_gate_passed" => true,
        "system_rhs_exact_gate_passed" => true,
        "system_permutation_exact_gate_passed" => true,
        "system_audits" => aggregate["system_audits"],
        "implementation_counters_passed" => true,
        "certificates_passed" => true,
        "forbidden_call_audits_zero" => true,
        "full_reproduction_gate_passed" => true,
        "generated_data_only" => true, "red_captures_opened" => false,
        "started_utc" => H.utc(), "finished_utc" => H.utc(),
        "output_sha256" => H.output_hashes(stage))
    H.write_toml(joinpath(stage, "completion.toml"), completion)
    H.verify_declared_outputs(stage, TOML.parsefile(joinpath(stage, "completion.toml")))
    handoff = H.verify_previous_stage(OUT, "equivalence-red4")
    handoff.completion["next_stage_authorized"] == "equivalence-red4" ||
        error("generated completion did not authorize the next stage")

    # Positive tamper control on a disposable copy: a changed declared output
    # must be rejected by the same verifier used between registered stages.
    tamper_refused = mktempdir() do directory
        cp(stage, joinpath(directory, "stage"))
        target = joinpath(directory, "stage", "manifest.toml")
        open(target, "a") do io
            println(io, "# tamper")
        end
        try
            H.verify_declared_outputs(joinpath(directory, "stage"),
                TOML.parsefile(joinpath(directory, "stage", "completion.toml")))
            false
        catch
            true
        end
    end
    tamper_refused || error("inter-stage output tamper was not refused")

    H.write_toml(joinpath(OUT, "dryrun-summary.toml"), Dict{String,Any}(
        "attempt_id" => H.ATTEMPT_ID, "generated_data_only" => true,
        "corrected_git_preflight_passed" => true,
        "predecessor_result_root_absent" => predecessor.result_root_absent,
        "red_captures_opened" => false,
        "registered_result_root_created" => ispath(H.RESULT_ROOT),
        "reference_archive_reproduced" => true,
        "archive_full_reproduction_gate_passed" => true,
        "exact_discrete_trajectory_passed" => true,
        "continuous_trajectory_passed" => true,
        "maximum_state_absolute_difference" =>
            aggregate["maximum_state_absolute_difference"],
        "maximum_trace_absolute_difference" =>
            aggregate["maximum_trace_absolute_difference"],
        "system_audits" => aggregate["system_audits"],
        "system_exact_gate_passed" => true,
        "system_nzval_exact_gate_passed" => true,
        "system_rhs_exact_gate_passed" => true,
        "system_permutation_exact_gate_passed" => true,
        "implementation_counters_passed" => true,
        "full_reproduction_gate_passed" => true,
        "handoff_verified" => true, "tamper_refused" => tamper_refused,
        "elapsed_seconds" => time() - started,
        "output_sha256" => H.output_hashes(OUT)))
    (ispath(H.RESULT_ROOT) || islink(H.RESULT_ROOT)) &&
        error("dry run created the registered result root")
    (ispath(H.PREVIOUS_RESULT_ROOT) || islink(H.PREVIOUS_RESULT_ROOT)) &&
        error("dry run created the predecessor result root")
    println("SPEED-S1 generated dry run passed: system audits ",
        aggregate["system_audits"], ", max state difference ",
        aggregate["maximum_state_absolute_difference"], ", seconds ",
        round(time() - started; digits=1))
end

main()


