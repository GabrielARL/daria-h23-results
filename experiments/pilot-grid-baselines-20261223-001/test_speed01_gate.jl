using Test
include("speed01_gate.jl")

@testset "SPEED-01 compares scientific state, not just decisions" begin
    raw=(;metrics=[0.0,-1.0],cfo=0.0,trace=(;mode=:standard,iterations=8),
        word=Bool[false,true],channel_llr=[1.0,-2.0],posterior_llr=[1.0,-3.0],
        seconds=1.0,allocated_bytes=20,gc_seconds=0.1)
    @test exact_raw(raw,raw) === nothing
    @test exact_raw(raw,merge(raw,(;seconds=9.0,allocated_bytes=999,gc_seconds=0.8))) === nothing
    @test_throws ErrorException exact_raw(raw,merge(raw,(;metrics=[-0.0,-1.0])))
    @test_throws ErrorException exact_raw(raw,merge(raw,(;cfo=-0.0)))
    @test_throws ErrorException exact_raw(raw,merge(raw,(;trace=(;mode=:standard,iterations=7))))
    @test_throws ErrorException exact_raw(raw,merge(raw,(;word=Bool[true,true])))
    @test_throws ErrorException exact_raw(raw,merge(raw,(;channel_llr=[2.0,-2.0])))
    @test_throws ErrorException exact_raw(raw,merge(raw,(;posterior_llr=[1.0,-4.0])))
    @test propertynames(scientific_raw(raw)) == SCIENTIFIC_RAW_FIELDS
end
