#!/usr/bin/env julia

using Test
using TOML

include("prepare_campaign.jl")
include("run_worker.jl")

const P = PrepareRebeccaRedCampaign
const W = RunRebeccaRedCurveWorker

module HarnessCandidate
decode_candidate() = :decoded
warm_candidate(; kwargs...) = :warmed
end

function option_arguments(; warmup=false)
    values = [
        "out" => "/tmp/out",
        "runtime" => "/tmp/runtime",
        "sonique" => "/tmp/sonique",
        "environment" => "/tmp/environment",
        "data" => "/tmp/data",
        "reference-index" => "/tmp/reference.csv",
        "reference-receipt" => "/tmp/reference.toml",
        "speed-receipt" => "/tmp/speed.toml",
        "decoder-file" => "candidate.jl",
        "decoder-module" => "HarnessCandidate",
        "decoder-symbol" => "decode_candidate",
        "decoder-attempt" => "ATTEMPT",
        "workers" => "1",
        "time-limit" => "120",
    ]
    warmup && push!(values, "warmup-symbol" => "warm_candidate")
    reduce(vcat, (["--$key", value] for (key, value) in values))
end

function write_speed_receipt(path, source_hash; medians=true)
    measured = medians ? Dict{String,Any}(
        "median_end_to_end_seconds" => 0.842,
        "median_seconds_per_1000_payload_bits" => 0.416,
    ) : Dict{String,Any}(
        "end_to_end_seconds" => 0.842,
        "seconds_per_1000_payload_bits" => 0.416,
    )
    merge!(measured, Dict(
        "attempt_id" => "ATTEMPT",
        "launch_eligible" => true,
        "frame_gate_passed" => true,
        "normalized_gate_passed" => true,
    ))
    record = Dict(
        "status" => "passed",
        "source_unchanged" => true,
        "failure" => "",
        "attempt_id" => "ATTEMPT",
        "result" => measured,
        "source_hashes" => Dict("candidate.jl" => source_hash),
    )
    open(path, "w") do io
        TOML.print(io, record; sorted=true)
    end
end

@testset "campaign harness compatibility" begin
    @testset "hydrophone-derived identities retain H1 defaults" begin
        @test W.case_identifier("p05", 2, 8.0, 7) ==
            "p05-snr08-red2-h1-f07"
        @test W.case_identifier("p05", 2, 8.0, 7, 2) ==
            "p05-snr08-red2-h2-f07"
        @test endswith(W.case_directory(
            "/tmp/campaign", "p05", 2, 8.0, 7, 3),
            joinpath("p05", "red2", "h3", "s08", "f07"))
        @test W.campaign_hydrophone(Dict(
            "population" => Dict("hydrophone" => 3))) == 3
    end

    @testset "low-level warmup is optional" begin
        options = P.parse_options(option_arguments())
        @test !haskey(options, "warmup-symbol")
        @test P.parse_options(option_arguments(; warmup=true))["warmup-symbol"] ==
            "warm_candidate"

        contract = Dict(
            "module" => "HarnessCandidate",
            "symbol" => "decode_candidate",
            "warmup_symbol" => "",
        )
        entrypoints = W.resolve_decoder_entrypoints(@__MODULE__, contract)
        @test entrypoints.decode() == :decoded
        @test entrypoints.warmup === nothing
        contract["warmup_symbol"] = "warm_candidate"
        entrypoints = W.resolve_decoder_entrypoints(@__MODULE__, contract)
        @test entrypoints.warmup() == :warmed
    end

    @testset "speed receipt median timing fields" begin
        mktempdir() do runtime
            candidate = joinpath(runtime, "candidate.jl")
            write(candidate, "# frozen candidate\n")
            digest = P.sha_file(candidate)
            for medians in (true, false)
                receipt = joinpath(runtime, medians ? "median.toml" : "legacy.toml")
                write_speed_receipt(receipt, digest; medians)
                verified = P.verify_speed_receipt(
                    receipt, runtime, "candidate.jl", "ATTEMPT")
                @test verified.frame_seconds == 0.842
                @test verified.normalized_seconds == 0.416
                @test verified.source_hashes["candidate.jl"] == digest
            end
        end
    end

    @testset "candidate trace contract" begin
        contract = Dict("trace_contract" => Dict(
            "required_trace" => Dict(
                "update_operator" => "droot_single_sweep_approx",
                "outer_limit" => 80,
            ),
            "required_accepted_record" => Dict(
                "check_messages_equal_edges" => true,
                "channel_accepted" => true,
            ),
        ))
        trace = (
            update_operator=:droot_single_sweep_approx,
            outer_limit=80,
            edges=12,
            records=[(
                accepted=true,
                update=(
                    sweep=(check_messages=12,),
                    channel=(accepted=true,),
                ),
            )],
        )
        @test W.verify_trace_contract(trace, contract)
        bad_trace = merge(trace, (;outer_limit=79))
        @test_throws ErrorException W.verify_trace_contract(bad_trace, contract)
    end


    @testset "all registered Red captures are required" begin
        mktempdir() do root
            data = joinpath(root, "data")
            mkpath(data)
            rows = String[]
            for capture in 1:4
                path = joinpath(data, "red_$(capture).mat")
                write(path, "capture-$capture")
                push!(rows, "$capture,$(P.sha_file(path))")
            end
            index = joinpath(root, "reference_index.csv")
            write(index, "capture,capture_sha256\n" * join(rows, "\n") * "\n")
            verified = P.verify_data_captures(data, index)
            @test length(verified) == 4
            @test verified["red_4.mat"] == P.sha_file(joinpath(data, "red_4.mat"))
            rm(joinpath(data, "red_4.mat"))
            @test_throws ErrorException P.verify_data_captures(data, index)
        end
    end
end
