#!/usr/bin/env julia

using SHA
using Test
using TOML

include("run_worker.jl")
include("prepare_campaign.jl")
include("receiver_adapter.jl")
const W = RunLSParityADMMRedH1CurveWorker
const P = PrepareLSParityADMMRedH1Campaign
const A = LSParityADMMRedH1Adapter

sha_file(path) = bytes2hex(open(SHA.sha256, path))

@testset "least-squares parity-ADMM Red/H1 campaign harness" begin
    @test W.ATTEMPT_ID == "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001"
    @test W.OUTER_UPDATES == 50
    @test W.LAMBDA == 4.0
    @test W.RHO == 3.0
    @test W.MAX_WARMED_SECONDS == 60.0
    @test W.MAX_WARMED_ALLOCATED_BYTES == 6 * 1024^3
    @test W.Generic.case_identifier("p15", 4, 30.0, 47, 1) ==
        "p15-snr30-red4-h1-f47"
    @test sha_file(joinpath(@__DIR__, "receiver.jl")) == P.RECEIVER_SHA256 ==
        W.RECEIVER_SOURCE_SHA256
    @test sha_file(joinpath(@__DIR__, "receiver_adapter.jl")) ==
        P.ADAPTER_SHA256 == W.ADAPTER_SOURCE_SHA256
    adapter_source = read(joinpath(@__DIR__, "receiver_adapter.jl"), String)
    @test occursin(
        "materialized = initialization = parity_plan = result = timed = nothing",
        adapter_source)

    contract = TOML.parsefile(joinpath(@__DIR__, "trace_contract.toml"))
    required = contract["required_trace"]
    @test required["iterations_requested"] == 50
    @test required["lambda"] == 4.0
    @test required["rho"] == 3.0
    @test required["early_stop_on_accepted"] === false
    @test required["fallback_calls"] == 0
    @test required["campaign_launch_authorized"] === false

    args = [
        "--out", "/tmp/out", "--runtime", "/tmp/runtime",
        "--sonique", "/tmp/sonique", "--environment", "/tmp/env",
        "--daria", "/tmp/daria", "--ls-source", "/tmp/ls.jl",
        "--data", "/tmp/data", "--reference-index", "/tmp/index.csv",
        "--reference-receipt", "/tmp/reference.toml",
        "--anchor-receipt", "/tmp/anchor.toml",
        "--workers", "2", "--time-limit", "60",
    ]
    parsed = P.parse_options(args)
    @test parsed["workers"] == "2"
    @test parsed["time-limit"] == "60"
    @test_throws ErrorException P.parse_options(args[1:end-2])

    source_list = Set(strip.(filter(line ->
        !isempty(strip(line)) && !startswith(strip(line), "#"),
        readlines(joinpath(@__DIR__, "source_list.txt")))))
    @test "experiments/ls_parity_admm_red_h1_curve_001/receiver_adapter.jl" in
        source_list
    @test "experiments/ls_parity_admm_red_h1_curve_001/run_anchor_with_time.sh" in
        source_list
    @test "experiments/rebecca_fast_full_red_curve_001/run_worker.jl" in
        source_list
    @test "experiments/rebecca_physical_point_nms_2pass_red_curve_001/fixed_path_channel.jl" in
        source_list

    worker_source = read(joinpath(@__DIR__, "run_worker.jl"), String)
    @test occursin("Harness.reconstruct_frame", worker_source)
    @test occursin("fresh_problem_parity_state_and_workspace_per_frame", worker_source)
    @test occursin("expected_cpu = parsed.worker == 1 ? \"0\" : \"2\"", worker_source)
    preflight_source = read(joinpath(@__DIR__, "run_preflight.jl"), String)
    @test occursin("six_reference_hashes_matched_before_decode", preflight_source)
    @test occursin("fresh_problem_parity_state_and_workspace_per_repeat", preflight_source)

    runtime = normpath(joinpath(@__DIR__, "..", ".."))
    ls_source =
        "/home/gabiel/Documents/GitHub/CAJODE-worktrees/ls-anchor-admm-20261130/src/least_squares_parity_admm.jl"
    mktempdir() do temporary
        time_path = joinpath(temporary, "resource-usage.time-v.txt")
        write(time_path,
            "\tMaximum resident set size (kbytes): 1024\n\tExit status: 0\n")
        time_hash = sha_file(time_path)
        receipt = Dict{String,Any}(
            "status" => "passed",
            "attempt_id" => P.ATTEMPT_ID,
            "case_id" => "p05-snr30-red1-h1-f23",
            "repeats" => 2,
            "deterministic_output" => true,
            "warmed_time_gate_passed" => true,
            "warmed_allocation_gate_passed" => true,
            "outer_updates" => 50,
            "lambda" => 4.0,
            "rho" => 3.0,
            "least_squares_source_sha256" => P.LS_SHA256,
            "receiver_adapter_source_sha256" => P.ADAPTER_SHA256,
            "timed_anchor_finalized" => true,
            "preflight_eligible" => true,
            "campaign_launch_authorized" => false,
            "runner_source_sha256" => sha_file(joinpath(@__DIR__,
                "run_anchor.jl")),
            "wrapper_source_sha256" => sha_file(joinpath(@__DIR__,
                "run_anchor_with_time.sh")),
            "experiment_card_sha256" => sha_file(joinpath(@__DIR__,
                "EXPERIMENT_CARD.md")),
            "measured_time_artifact" => basename(time_path),
            "measured_time_artifact_sha256" => time_hash,
            "measured_time_max_rss_kib" => 1024,
            "artifact_sha256" => Dict(basename(time_path) => time_hash),
        )
        receipt_path = joinpath(temporary, "receipt.toml")
        P.Generic.save_toml(receipt_path, receipt)
        verified = P.verify_anchor_receipt(receipt_path, runtime, ls_source)
        @test verified.artifact_path == time_path
        @test verified.digest == time_hash
        @test verified.max_rss == 1024
    end
end

@testset "production _decode_loaded regression" begin
    base_campaign =
        "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3"
    ls_source =
        "/home/gabiel/Documents/GitHub/CAJODE-worktrees/ls-anchor-admm-20261130/src/least_squares_parity_admm.jl"
    campaign_record = TOML.parsefile(joinpath(base_campaign, "campaign.toml"))
    entries = W.Generic.source_lock_entries(base_campaign, campaign_record)
    W.Generic.verify_frozen(base_campaign, entries)
    reference = W.Generic.load_reference(joinpath(base_campaign,
        campaign_record["paths"]["reference_index"]))
    runtime = joinpath(base_campaign,
        campaign_record["paths"]["frozen_runtime"])
    modules = W.Harness.load_modules(runtime, campaign_record["decoder"])
    sonique = joinpath(base_campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = W.Generic.load_support_latest(sonique)
    context = W.Harness.configuration_context(
        base_campaign, campaign_record, modules, paper, "n1024-p05")
    capture = W.Harness.capture_context(
        campaign_record, modules, paper, context, 1)
    case = W.Harness.reconstruct_frame(
        modules, paper, context, capture, reference, 30.0, 23)
    @test case.case_id == "p05-snr30-red1-h1-f23"

    waveform = copy(case.waveform)
    before = copy(waveform)
    outcome = Base.invokelatest(A.decode_prepared,
        modules.candidate.CAJODE.CoordinateADMM, ls_source,
        context.plan, waveform;
        noise_power=case.noise_power,
        time_limit=60.0)
    @test waveform == before
    @test outcome.numerical_valid
    @test outcome.usable_output
    @test outcome.trace.iterations_run == 50
    @test outcome.trace.update_attempts == 50
    @test outcome.trace.early_stop_on_accepted === false
    @test outcome.trace.independently_recomputed_syndrome == outcome.syndrome
    @test outcome.trace.independently_recomputed_known_bits_valid ==
        outcome.known_bits_valid
    @test outcome.trace.independently_recomputed_crc_valid == outcome.crc_valid
    @test outcome.trace.no_external_decoder === true
    @test outcome.trace.fallback_calls == 0
    @test isempty(Base.invokelatest(modules.scrub, context.plan))
end
