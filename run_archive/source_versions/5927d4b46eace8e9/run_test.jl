using Test
include(joinpath(@__DIR__, "replay_contract.jl"))
using .Receiver67Contract

@testset "Receiver 6/7 replay contracts" begin
    @test Receiver67Contract.source_archive("JunaCore/src/JunaCore.jl") == "source/JunaCore/src/JunaCore.jl"
    @test Receiver67Contract.source_archive("JunaCore\\tools\\ldpc\\make-ldpc") == "source/JunaCore/tools/ldpc/make-ldpc"
    @test Receiver67Contract.source_archive("experiments/red12_four_receivers/run.jl") == "source/experiment/run.jl"
    @test Receiver67Contract.source_archive("experiments\\red12_four_receivers\\replay.jl") == "source/experiment/replay.jl"
    @test_throws ArgumentError Receiver67Contract.source_archive("../JunaCore/src/JunaCore.jl")
    @test_throws ArgumentError Receiver67Contract.source_archive("JunaCore/../../escape")
    @test_throws ArgumentError Receiver67Contract.source_archive("other/file.jl")
    row = Dict("snapshot"=>12, "payload_seed"=>3, "noise_seed"=>4,
        "payload_sha256"=>"payload", "transmitted_sha256"=>"tx", "replayed_sha256"=>"clean", "reference_power"=>0.2)
    group = [copy(row), copy(row)]
    @test Receiver67Contract.replay_fields_match(group)
    for field in keys(row)
        changed = deepcopy(group)
        changed[2][field] = field in ("snapshot","payload_seed","noise_seed") ? 99 :
            field == "reference_power" ? 0.3 : "changed"
        @test_throws ArgumentError Receiver67Contract.replay_fields_match(changed)
    end
    @test_throws ArgumentError Receiver67Contract.replay_fields_match(Dict[])
end
