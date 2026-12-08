#!/usr/bin/env julia

using Test
using TOML

include("run_worker.jl")
include("prepare_campaign.jl")
const W = RunRebeccaFastFullRedCurveWorker
const P = PrepareRebeccaFastFullRedCampaign

@testset "REBECCA fast-full campaign harness" begin
    @test W.Generic.case_identifier("p15", 4, 10.0, 47) ==
        "p15-snr10-red4-h1-f47"
    @test length(W.REGISTERED) == 3
    @test prod(W.CHANNEL_SHAPE) == 15_360
    @test P.sha_file(joinpath(@__DIR__, "..", "fix_fast_fullc_01",
        "fullc_nms_2pass.jl")) == P.RECEIVER_SHA256

    nested = (audit=(full_channel_updates=2,),
              cache_record=(pattern_intact=true,))
    @test W.nested_value(nested, "audit.full_channel_updates") == 2
    @test W.nested_value(nested, "cache_record.pattern_intact") === true

    args = [
        "--out", "/tmp/out", "--runtime", "/tmp/runtime",
        "--sonique", "/tmp/sonique", "--environment", "/tmp/env",
        "--daria", "/tmp/daria", "--data", "/tmp/data",
        "--reference-index", "/tmp/index.csv",
        "--reference-receipt", "/tmp/receipt.toml",
        "--workers", "2", "--time-limit", "5",
    ]
    @test P.parse_options(args)["workers"] == "2"
    @test_throws ErrorException P.parse_options(args[1:end-2])

    contract = TOML.parsefile(joinpath(@__DIR__, "trace_contract.toml"))
    @test contract["required_nested"]["audit.full_channel_updates"] == 2
    @test contract["required_trace"]["campaign_launch_authorized"] === false

    source_list = Set(strip.(filter(!isempty,
        readlines(joinpath(@__DIR__, "source_list.txt")))))
    @test "experiments/rebecca_physical_point_nms_2pass_red_curve_001/fixed_path_channel.jl" in source_list

    preflight_source = read(joinpath(@__DIR__, "run_preflight.jl"), String)
    @test occursin("Base.invokelatest(run_layout", preflight_source)
end

