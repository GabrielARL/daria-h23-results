#!/usr/bin/env julia

using Test
using TOML

include(joinpath(@__DIR__, "..", "scripts", "run_cajode.jl"))
const Runner = CAJODESlidesRunner

@testset "registered campaign matrix" begin
    plan = Runner.campaign()
    @test length(plan.pilots) == 5
    @test length(plan.captures) == 4
    @test plan.hydrophones == collect(1:3)
    @test plan.snrs == Float64.(0:2:30)
    @test plan.frames == collect(1:47)
    @test length(plan.shards) == 60
    @test length(plan.cases) == 45_120
    @test length(unique(case.case_id for case in plan.cases)) == 45_120
    @test all(length(Runner.cases_for(shard, plan)) == 752 for shard in plan.shards)

    first_case = first(plan.cases)
    @test first_case.case_id == "p025-snr00-red1-h1-f01"
    @test first_case.payload_seed == 100_005
    @test first_case.noise_seed == 10_101_005
    @test last(plan.cases).case_id == "p15-snr30-red4-h3-f47"
    @test Runner.anchor_case(plan).case_id == "p075-snr18-red1-h1-f02"

    covered = Set{String}()
    for shard in plan.shards, case in Runner.cases_for(shard, plan)
        @test case.shard.id == shard.id
        @test !(case.case_id in covered)
        push!(covered, case.case_id)
    end
    @test length(covered) == 45_120
end

@testset "CSV parser and baseline identity manifests" begin
    @test Runner.parse_csv_line("a,b,c") == ["a", "b", "c"]
    @test Runner.parse_csv_line("a,\"b,c\",\"d\"\"e\"") == ["a", "b,c", "d\"e"]
    plan = Runner.campaign()
    shard = Runner.select_shard("p075", "red1", "h1", plan)
    references = Runner.baseline_references(shard, plan)
    @test length(references.references) == 752
    row = references.references[(18.0, 2)]
    @test row["receiver"] == "standard"
    @test parse(Int, row["payload_bits"]) == 1774
    @test parse(Int, row["payload_seed"]) == 100_006
    @test parse(Int, row["noise_seed"]) == 10_101_006
end

function identity_row(case)
    Dict{String,Any}(
        "attempt_id" => Runner.ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "pilot_id" => case.shard.pilot.id,
        "pilot_percent" => case.shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => case.shard.capture.index,
        "hydrophone" => case.shard.hydrophone, "frame" => case.frame,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => case.shard.pilot.payload_bits,
        "known_coordinates" => case.shard.pilot.known_coordinates,
        "pilot_tones" => case.shard.pilot.pilot_tones,
        "coded_bits" => 10200, "code_rate" => 0.25,
        "scored" => false, "strict_packet_success" => false,
    )
end

@testset "authenticated once-only resume" begin
    case = first(Runner.campaign().cases)
    mktempdir() do root
        started = Runner.mark_case_started(case; root)
        @test isfile(started)
        row = identity_row(case)
        completion = Runner.write_case_completion(case, row; root)
        @test isfile(completion)
        verified = Runner.validate_case_completion(case; root)
        @test verified.row == row
        @test_throws Runner.IntegrityError Runner.mark_case_started(case; root)
        @test_throws Runner.IntegrityError Runner.write_case_completion(case, row; root)

        raw = TOML.parsefile(completion)
        raw["row"]["snr_db"] = 2.0
        Runner.atomic_toml(completion, raw)
        @test_throws Runner.IntegrityError Runner.validate_case_completion(case; root)
    end

    mktempdir() do root
        Runner.mark_case_started(case; root)
        @test_throws Runner.IntegrityError Runner.mark_case_started(case; root)
        @test !isfile(Runner.case_completion_path(case; root))
    end

    mktempdir() do root
        Runner.mark_case_started(case; root)
        try
            Runner.write_case_completion(case, Dict{String,Any}(); root)
        catch error
            Runner.write_case_failure(case, error; root)
        end
        @test isfile(Runner.case_failure_path(case; root))
        @test_throws Runner.IntegrityError Runner.mark_case_started(case; root)
    end
end

@testset "strict generated-preflight reuse" begin
    layouts = Dict{String,Any}[]
    for pilot in Runner.campaign().pilots
        push!(layouts, Dict{String,Any}(
            "pilot_id" => pilot.id, "payload_bits" => pilot.payload_bits,
            "known_coordinates" => pilot.known_coordinates,
            "pilot_tones" => pilot.pilot_tones, "update_attempts" => 1,
            "numerical_status" => "passed", "prior_active" => true,
            "prior_valid" => true, "cache_valid" => true,
            "forbidden_call_audit_zero" => true, "shared_rx_identity" => true,
            "shared_jt_identity" => true, "shared_jc_identity" => true))
    end
    record = Dict{String,Any}(
        "schema_version" => 1, "attempt_id" => Runner.ATTEMPT_ID,
        "status" => "complete", "gate_passed" => true,
        "measured_data_opened" => false, "layouts" => layouts,
        "execution_identity_sha256" => Runner.execution_identity(),
        "finished_utc" => "generated-test")
    mktempdir() do root
        path = joinpath(root, "completion.toml")
        Runner.atomic_toml(path, record)
        @test Runner.verify_generated_preflight(path)["gate_passed"] === true
        tampered = deepcopy(record)
        tampered["layouts"][3]["cache_valid"] = false
        Runner.atomic_toml(path, tampered)
        @test_throws Runner.IntegrityError Runner.verify_generated_preflight(path)
    end
end

@testset "shard completion record validation" begin
    plan = Runner.campaign()
    shard = first(plan.shards)
    cases = Runner.cases_for(shard, plan)
    identity = Runner.execution_identity()
    record = Dict{String,Any}(
        "schema_version" => 1, "attempt_id" => Runner.ATTEMPT_ID,
        "shard_id" => shard.id, "pilot_id" => shard.pilot.id,
        "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
        "status" => "complete", "case_count" => 752,
        "baseline_manifest_sha256" => "baseline-digest",
        "case_completion_set_sha256" => "case-set-digest",
        "execution_identity_sha256" => identity)
    @test Runner.validate_shard_completion_record(record, shard, cases,
        "baseline-digest", "case-set-digest"; identity)
    record["case_count"] = 751
    @test_throws Runner.IntegrityError Runner.validate_shard_completion_record(
        record, shard, cases, "baseline-digest", "case-set-digest"; identity)
end

@testset "aggregate refuses a started-only measured case" begin
    case = first(Runner.campaign().cases)
    mktempdir() do root
        Runner.mark_case_started(case; root)
        @test_throws Runner.IntegrityError Runner.aggregate(; root)
    end
end

@testset "partial aggregate requires shard completions" begin
    mktempdir() do root
        record = Runner.aggregate(; root)
        @test record["status"] == "incomplete"
        @test record["gate_passed"] === false
        @test record["completed_shards"] == 0
        @test record["missing_shards"] == 60
        @test length(record["missing_shard_ids"]) == 60
        @test haskey(record, "shard_completion_set_sha256")
    end
end

@testset "ignored-file inventory regression" begin
    mktempdir() do root
        run(`git -C $root init -q`)
        write(joinpath(root, ".gitignore"), "*.log\n")
        write(joinpath(root, "ordinary.txt"), "ordinary\n")
        write(joinpath(root, "ignored.log"), "ignored\n")
        inventory = Runner.git_untracked_including_ignored(root)
        @test ".gitignore" in inventory
        @test "ordinary.txt" in inventory
        @test "ignored.log" in inventory
    end
end

@testset "transitive source archive tamper detection" begin
    mktempdir() do stage
        source = joinpath(stage, "source")
        runtime = joinpath(stage, "runtime", "JadeJcade")
        mkpath(source); mkpath(runtime)
        write(joinpath(source, "a.jl"), "alpha\n")
        write(joinpath(runtime, "b.jl"), "beta\n")
        frozen = Runner.source_archive_record(stage)
        @test frozen.file_count == 2
        @test Runner.verify_source_archive(stage, frozen.sha256;
            expected_file_count=2).hashes == frozen.hashes
        write(joinpath(source, "a.jl"), "tampered\n")
        @test_throws Runner.IntegrityError Runner.verify_source_archive(
            stage, frozen.sha256; expected_file_count=2)
    end
end

@testset "frozen module stack without Red data" begin
    provenance = Runner.verify_static_provenance()
    @test provenance.captures_verified == false
    @test provenance.verified_archive.file_count == 167
    @test provenance.verified_archive.sha256 ==
        "af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181"
    backend = Runner.load_backend()
    @test backend.C.RX === backend.EVAL.RX
    @test backend.C.JT === backend.EVAL.JT
    @test backend.C.JC === backend.EVAL.JC
end

@testset "measured shard entry point compiles" begin
    @test Base.precompile(Runner.run_shard, (Runner.ShardSpec,))
end

if get(ENV, "CAJODE_RUN_GENERATED_TESTS", "0") == "1"
    @testset "five generated layouts, no Red data" begin
        path = Runner.generated_preflight()
        record = Runner.verify_generated_preflight(path)
        @test record["gate_passed"] === true
        @test record["measured_data_opened"] === false
    end
end
