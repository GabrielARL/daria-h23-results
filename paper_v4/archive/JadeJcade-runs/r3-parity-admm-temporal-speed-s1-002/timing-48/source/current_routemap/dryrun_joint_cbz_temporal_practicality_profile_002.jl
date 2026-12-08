#!/usr/bin/env julia
# Generated-data-only dry run of the PROFILE-002 harness, after freezing, with
# the registered thread settings.  It exercises:
#   - the generated case through the registered latest-world boundary;
#   - the one-update compile and the registered five-update generated
#     characterization (uninstrumented control, CPU profile, allocation
#     profile, fingerprints, both profile writers);
#   - the acceptance branch of the Red-4 stage against a cross-process oracle:
#     the frozen Red-4 receiver dry run's archived candidate and TOML
#     completion for the same generated frame (seed offset 90,305, noise 0.01),
#     written by another process through the latest world; a fresh
#     CRC-accepting solve here must reproduce its fingerprint bitwise, and the
#     characterization then runs with that archived fingerprint;
#   - the archive and update-count guards refusing a changed fingerprint and a
#     changed count;
#   - the TOML serializability of the registered manifest and completion
#     structures, written as previews.
# It does not run the preflight, the source archive, the registered
# `run_profile` sequence itself, a second Sonique include (the test file covers
# that in a fresh process), or the Red-4 input.  It never opens a Red capture
# and never creates the registered result root.
#
#   SONIQUE_ROOT=... julia --startup-file=no --project=<env> \
#     experiments/current_routemap/dryrun_joint_cbz_temporal_practicality_profile_002.jl /tmp/OUTPUT

using LinearAlgebra, FFTW, Serialization, TOML

length(ARGS) == 1 || error("usage: dryrun_joint_cbz_temporal_practicality_profile_002.jl /tmp/OUTPUT")
include(joinpath(@__DIR__, "run_joint_cbz_temporal_practicality_profile_002.jl"))
const P = TEMPORALPRACTICALITYPROFILE002Runner
const OUT = abspath(ARGS[1])
startswith(OUT, "/tmp/") || error("dry-run output must be under /tmp: $OUT")
(ispath(OUT) || islink(OUT)) && error("output already exists: $OUT")

const ORACLE_STAGE =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001-dryrun/faithful"
const ORACLE_CANDIDATE_SHA256 =
    "224be22256eb276cf409a2e0cd93120470c01a0431c0ae30bb2032fafa63971f"
const ORACLE_COMPLETION_SHA256 =
    "1f704f19accb07036a0ee1b28791cddfdf642041d336a15cb11a3a7fd1228c2e"

function refuses(f, needle)
    try
        f()
        false
    catch err
        occursin(needle, sprint(showerror, err))
    end
end

function main()
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must equal 1")
    end
    Threads.nthreads() == 1 || error("one Julia thread required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 && FFTW.get_num_threads() == 1 || error("one BLAS and FFTW thread required")
    mkpath(OUT)
    started = time()
    paper = P.R.load_paper_support(P.R.require_sonique())
    generated = P.generated_case(paper)
    generated.spec.capture == 4 && generated.spec.name == "clean_red_4" ||
        error("the generated case is not the Red-4-shaped registered fixture")
    plan = P.JC.prepare(generated.problem)
    prior = P.T.registered_prior(generated.problem, generated.noise_power)
    compiled = P.solve_call(generated, plan, prior.config; iterations=1, acceptance=false)
    P.require_result(compiled.result, 1)

    # The registered generated characterization, into the dry-run root.
    generated_summary = P.characterize_case("generated", generated;
        iterations=P.GENERATED_UPDATES, acceptance=false, root=OUT)

    # The acceptance branch against the cross-process oracle.
    candidate_path = joinpath(ORACLE_STAGE, "candidate.bin")
    completion_path = joinpath(ORACLE_STAGE, "completion.toml")
    P.sha_file(candidate_path) == ORACLE_CANDIDATE_SHA256 || error("oracle candidate changed")
    P.sha_file(completion_path) == ORACLE_COMPLETION_SHA256 || error("oracle completion changed")
    oracle_completion = TOML.parsefile(completion_path)
    oracle_completion["case"]["truth_word_sha256"] == generated.spec.truth_word_sha256 &&
        oracle_completion["case"]["C0_sha256"] == generated.spec.C0_sha256 &&
        oracle_completion["case"]["observations_sha256"] == generated.spec.y_sha256 ||
        error("the oracle is not this generated frame")
    oracle_fingerprint = P.archive_fingerprint(open(deserialize, candidate_path), oracle_completion)
    full = P.solve_call(generated, plan, prior.config; iterations=P.RXR.MAX_UPDATES, acceptance=true)
    live_fingerprint = P.result_fingerprint(full.result)
    cross_process_equal = live_fingerprint == oracle_fingerprint
    if !cross_process_equal
        differing = sort([key for key in keys(live_fingerprint)
                          if get(oracle_fingerprint, key, nothing) != live_fingerprint[key]])
        error("a fresh solve does not reproduce the oracle archive bitwise: $differing")
    end
    accepted_updates = full.result.trace.iterations_run
    accepted_updates == oracle_completion["updates_run"] || error("oracle update count differs")
    standin_summary = P.characterize_case("terminal_standin", generated;
        iterations=P.RXR.MAX_UPDATES, acceptance=true, archived_fingerprint=oracle_fingerprint,
        root=OUT, expected_accepted_updates=accepted_updates)

    # The guards refuse a different archive and a different update count.
    tampered = copy(oracle_fingerprint)
    tampered["word_sha256"] = repeat("0", 64)
    archive_guard = refuses("differs from terminal archive") do
        P.characterize_case("terminal_mismatch", generated; iterations=P.RXR.MAX_UPDATES,
            acceptance=true, archived_fingerprint=tampered, root=OUT,
            expected_accepted_updates=accepted_updates)
    end
    count_guard = refuses("expected $(accepted_updates + 1)") do
        P.characterize_case("terminal_count", generated; iterations=P.RXR.MAX_UPDATES,
            acceptance=true, archived_fingerprint=oracle_fingerprint, root=OUT,
            expected_accepted_updates=accepted_updates + 1)
    end
    archive_guard || error("the archive guard did not refuse a mismatched fingerprint")
    count_guard || error("the update-count guard did not refuse a different count")

    for (label, summary) in (("generated", generated_summary), ("terminal_standin", standin_summary))
        summary["fingerprints_equal"] === true || error("$label fingerprints differ")
        summary["decoder_audit_zero"] === true || error("$label decoder audit is not zero")
        summary["cpu"]["source_rows"] > 0 || error("$label CPU profile attributed no source")
        summary["allocation"]["source_rows"] > 0 || error("$label allocation profile attributed no source")
        for name in ("cpu_profile_flat.txt", "cpu_hotspots.csv", "allocation_profile_flat.txt",
                     "allocation_hotspots.csv", "fingerprint.toml", "profile.toml")
            isfile(joinpath(OUT, label, name)) || error("$label output $name is missing")
        end
    end
    standin_summary["archive_fingerprint_checked"] === true &&
        standin_summary["archive_fingerprint_equal"] === true ||
        error("the stand-in archive check did not run")

    # The registered manifest and completion structures serialize as TOML.
    lock = P.verify_external_lock()
    previous = P.verify_previous_attempt()
    preflight_like = (; lineage=P.verify_lineage(), lock,
        inherited_lock=(; fd=-1, path="dry run: no inherited lock"), previous)
    sources_like = Dict(name => P.sha_file(joinpath(P.HERE, name))
        for name in sort(vcat(collect(keys(P.FROZEN_LINEAGE_SHA256)), collect(keys(P.PREVIOUS_HARNESS_SHA256)))))
    P.write_toml(joinpath(OUT, "manifest_preview.toml"),
        P.manifest_record(preflight_like, sources_like, P.utc()))
    P.write_toml(joinpath(OUT, "completion_preview.toml"), Dict{String,Any}(
        "attempt_id" => P.ATTEMPT_ID, "status" => "complete", "started_utc" => P.utc(),
        "finished_utc" => P.utc(), "characterization_passed" => true,
        "runtime_is_diagnostic_only" => true, "speed_claimed" => false, "decoding_claimed" => false,
        "unknown_or_held_out_input_used" => false, "terminal_red4_disclosed_as_seen" => true,
        "generated" => generated_summary, "red4_seen" => standin_summary,
        "post_run_conflicting_processes" => String[], "overlap_detected" => false,
        "measurement_discarded" => false, "optimization_implemented" => false,
        "next_step" => "preview", "output_sha256" => P.hash_outputs(OUT)))
    TOML.parsefile(joinpath(OUT, "manifest_preview.toml"))["repeat_of"]["attempt_id"] ==
        P.PREVIOUS_ATTEMPT_ID || error("manifest preview did not round-trip")
    TOML.parsefile(joinpath(OUT, "completion_preview.toml"))["generated"]["label"] == "generated" ||
        error("completion preview did not round-trip")

    P.write_toml(joinpath(OUT, "dryrun_summary.toml"), Dict{String,Any}(
        "attempt_id" => P.ATTEMPT_ID,
        "generated_data_only" => true,
        "red_captures_opened" => false,
        "registered_result_root_created" => ispath(P.RESULT_ROOT),
        "oracle_candidate_sha256" => ORACLE_CANDIDATE_SHA256,
        "oracle_completion_sha256" => ORACLE_COMPLETION_SHA256,
        "cross_process_fingerprint_equal" => cross_process_equal,
        "standin_accepted_updates" => accepted_updates,
        "standin_archive_fingerprint_equal" => standin_summary["archive_fingerprint_equal"],
        "archive_guard_refused" => archive_guard,
        "count_guard_refused" => count_guard,
        "generated_control_seconds" => generated_summary["control_seconds"],
        "manifest_and_completion_previews_round_trip" => true,
        "elapsed_seconds" => time() - started,
        "output_sha256" => P.hash_outputs(OUT)))
    ispath(P.RESULT_ROOT) && error("the dry run created the registered result root")
    println("dry run complete: cross-process fingerprint equal ", cross_process_equal,
        "; stand-in accepted at update ", accepted_updates,
        "; guards refused: ", archive_guard && count_guard,
        "; seconds ", round(time() - started; digits=1))
end

main()
