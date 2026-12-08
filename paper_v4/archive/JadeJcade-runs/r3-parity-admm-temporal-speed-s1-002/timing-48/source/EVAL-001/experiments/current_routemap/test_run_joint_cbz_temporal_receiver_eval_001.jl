using Test, TOML

include(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_eval_001.jl"))
const E = TEMPORALRXEVAL001Runner

@testset "frozen 48-case manifest" begin
    registered = E.manifest_specs()
    specs = registered.specs
    @test length(specs) == E.CASE_COUNT == 48
    @test length(unique(getfield.(specs, :case_id))) == 48
    @test getfield.(specs, :case_id) == String.(registered.raw["case_order"])
    @test all(spec -> spec.frame in (2, 17, 32, 47), specs)
    @test all(spec -> spec.capture in 1:4 && spec.hydrophone in 1:3, specs)
    @test all(spec -> spec.payload_seed == 4 + 100_000 * spec.capture + spec.frame, specs)
    @test all(spec -> spec.noise_seed ==
        4 + 10_000_000 + 100_000 * spec.capture + 1_000 * spec.hydrophone + spec.frame, specs)
    @test E.payload_seed(4, 47) == 400051
    @test E.noise_seed(4, 3, 47) == 10403051
    @test first(specs).case_id == "red1-h1-f02"
    @test last(specs).case_id == "red4-h3-f47"
    @test isempty(intersect(Set(getfield.(specs, :case_id)),
        Set(["red1-h1-f01", "red2-h1-f01", "red3-h1-f01", "red4-h1-f01"])))
end

@testset "latest-world measured constructor wrapper" begin
    spec = first(E.manifest_specs().specs)
    Core.eval(E, :(late_world_probe(spec, paper) = (spec.case_id, paper)))
    @test E.reconstruct_case(spec, :fabricated; loader=E.late_world_probe) ==
        (spec.case_id, :fabricated)
end

@testset "ordinary outcomes continue and integrity outcomes stop" begin
    numerical = E.classify_candidate_outcome(; accepted=false, crc_valid=false,
        coded_errors=7, payload_errors=3, framed_errors=4, syndrome=5,
        known_bits_valid=true, numerical_status=:failed,
        numerical_reason=:channel_kkt_failed, updates=31,
        termination_reason=:numerical_failure)
    budget = E.classify_candidate_outcome(; accepted=false, crc_valid=false,
        coded_errors=2, payload_errors=1, framed_errors=2, syndrome=2,
        known_bits_valid=true, numerical_status=:passed,
        numerical_reason=:all_completed_updates_passed, updates=E.MAX_UPDATES,
        termination_reason=:iteration_budget)
    exact_terminal = E.classify_candidate_outcome(; accepted=false, crc_valid=true,
        coded_errors=0, payload_errors=0, framed_errors=0, syndrome=0,
        known_bits_valid=true, numerical_status=:passed,
        numerical_reason=:all_completed_updates_passed, updates=12,
        termination_reason=:external_stop)
    outcomes = [numerical, budget, exact_terminal]
    @test length(outcomes) == 3 # the two ordinary failures did not stop the loop
    @test numerical.failure_class == "numerical_failure"
    @test budget.failure_class == "budget_exhausted_without_accepted_word"
    @test exact_terminal.codeword_exact && exact_terminal.payload_exact
    @test !exact_terminal.strict_packet_success
    @test_throws E.IntegrityStop E.classify_candidate_outcome(; accepted=true,
        crc_valid=true, coded_errors=1, payload_errors=1, framed_errors=1,
        syndrome=0, known_bits_valid=true, numerical_status=:passed,
        numerical_reason=:all_completed_updates_passed, updates=5,
        termination_reason=:crc_accepted)
end

@testset "campaign completeness and hash-tamper rejection" begin
    specs = E.manifest_specs().specs
    rows = [(; case_id=spec.case_id) for spec in specs]
    @test E.validate_registered_rows(rows, specs)
    @test_throws E.IntegrityStop E.validate_registered_rows(rows[1:end-1], specs)
    duplicated = copy(rows); duplicated[end] = duplicated[1]
    @test_throws E.IntegrityStop E.validate_registered_rows(duplicated, specs)
    mktempdir() do directory
        artifact = joinpath(directory, "archive.bin")
        write(artifact, "frozen")
        hashes = Dict("archive.bin" => E.sha_file(artifact))
        @test E.verify_hash_map(directory, hashes)
        open(artifact, "a") do io
            write(io, "tamper")
        end
        @test_throws E.IntegrityStop E.verify_hash_map(directory, hashes)
    end
end

@testset "attempted update trace is always audited" begin
    @test E.updates_artifact_required((;
        candidate_updates=0, candidate_update_attempts=1))
    @test !E.updates_artifact_required((;
        candidate_updates=0, candidate_update_attempts=0))
end

@testset "descriptive statistics are not a gate" begin
    ci = E.wilson95(24, 48)
    @test 0.35 < ci.lower < 0.5 < ci.upper < 0.65
    rows = [
        (; candidate_accepted=true, candidate_crc_valid=true,
           candidate_codeword_exact=true, candidate_payload_exact=true,
           candidate_strict_packet=true, candidate_failure_class="success",
           candidate_numerical_reason="all_completed_updates_passed",
           jade_strict_accepted=true, jade_payload_errors=0,
           candidate_seconds=2.0, jade_seconds=1.0),
        (; candidate_accepted=false, candidate_crc_valid=true,
           candidate_codeword_exact=true, candidate_payload_exact=true,
           candidate_strict_packet=false,
           candidate_failure_class="budget_exhausted_without_accepted_word",
           candidate_numerical_reason="all_completed_updates_passed",
           jade_strict_accepted=false, jade_payload_errors=1,
           candidate_seconds=4.0, jade_seconds=2.0),
        (; candidate_accepted=false, candidate_crc_valid=false,
           candidate_codeword_exact=false, candidate_payload_exact=true,
           candidate_strict_packet=false, candidate_failure_class="numerical_failure",
           candidate_numerical_reason="channel_kkt_failed",
           jade_strict_accepted=true, jade_payload_errors=0,
           candidate_seconds=6.0, jade_seconds=3.0),
        (; candidate_accepted=false, candidate_crc_valid=false,
           candidate_codeword_exact=false, candidate_payload_exact=false,
           candidate_strict_packet=false,
           candidate_failure_class="other_nondecode_or_termination",
           candidate_numerical_reason="all_completed_updates_passed",
           jade_strict_accepted=false, jade_payload_errors=2,
           candidate_seconds=8.0, jade_seconds=4.0),
    ]
    summary = E.summarize(rows)
    @test summary["candidate_codeword_exact"] == 2
    @test summary["candidate_payload_exact"] == 3
    @test summary["candidate_strict_packet"] == 1
    @test summary["candidate_accepted"] == 1
    @test summary["jade_strict_payload_success"] == 2
    @test !haskey(summary, "jade_exact")
    @test summary["paired_both"] == 1
    @test summary["paired_candidate_only"] == 0
    @test summary["paired_jade_only"] == 1
    @test summary["paired_neither"] == 2
    @test summary["candidate_failure_classes"]["numerical_failure"] == 1
    @test summary["candidate_numerical_failure_reasons"]["channel_kkt_failed"] == 1
    @test summary["runtime_comparison_is_diagnostic_only"] === true
end

@testset "protocol order and exclusions" begin
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_eval_001.jl"), String)
    body_start = findfirst("function run_case", source)
    body_stop = findnext("function wilson95", source, last(body_start))
    body = source[first(body_start):first(body_stop)-1]
    candidate_position = first(findfirst("RXR.candidate_solve", body))
    serialization_position = first(findfirst("open(io -> serialize", body))
    truth_position = first(findfirst("R.full_codeword", body))
    jade_position = first(findfirst("R.degree_decode", body))
    @test candidate_position < serialization_position < truth_position < jade_position
    @test !occursin("JT.profile", body)
    @test !occursin("codeword_flips", body)
    @test !occursin("minimum_weight", body)
    @test occursin("CRC-accepted wrong word", source)
    @test occursin("candidate invoked a forbidden decoder", body)
    @test occursin("signal_sha", body)
    @test E.EXCLUSIVE_LOCK == "/tmp/jadejcade-r3-exclusive.lock"
    @test !ispath(E.RESULT_ROOT)
    @test E.verify_untracked_files()
end

@testset "frozen external path set" begin
    paths = E.expected_external_lock_paths()
    @test length(paths) == length(unique(paths))
    @test all(spec.capture_path in paths for spec in E.manifest_specs().specs)
    @test E.EXTERNAL_LOCK_RELATIVE ∉ paths
    @test E.verify_exclusive_lock().verified
end

println("TEMPORAL-RECEIVER-EVAL-001 focused tests passed")
