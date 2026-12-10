using Test, LinearAlgebra, SHA
include("ReceiverOverlay.jl")
using .IRISOFDMReceiverOverlay
include("receiver_fixture.jl")
BLAS.set_num_threads(1)
@testset "Complete native IRIS ICI candidate and opt-in overlay" begin
    @test verify_sources()
    for likelihood in (:legacy,:pilot_variance),(noise,width) in ((.03,1),(.45,1),(1.0,1),(1.0,0))
        fixture=receiver_fixture(;noise,likelihood)
        m_before=deepcopy(fixture.m);m_after=deepcopy(fixture.m)
        samples=deepcopy(fixture.observations)
        parameters=Runtime._ofdm_bp_feedback_ici_parameters(ici_half_width=width)
        expected=candidate(m_before,fixture.code,fixture.layouts,fixture.observations;
            payload_nbits=length(fixture.payload),parameters)
        actual=candidate(m_after,fixture.code,fixture.layouts,fixture.observations;
            optimize=true,payload_nbits=length(fixture.payload),parameters)
        @test keys(actual)==keys(expected)
        for field in keys(expected)
            @test isequal(getproperty(actual,field),getproperty(expected,field))
        end
        for field in fieldnames(typeof(m_before.bp_scratch))
            @test isequal(getproperty(m_after.bp_scratch,field),getproperty(m_before.bp_scratch,field))
        end
        @test fixture.observations==samples
        @test actual.decoder_calls<=4 && actual.decoder_iterations<=32
        @test actual.decoder_calls==length(actual.rounds)
        width==1 && @test all(round->length(round.fit_traces)==length(fixture.layouts),actual.rounds[2:end])
        if noise==.03
            @test actual.rounds[1].strict
        end
        if noise==1.0
            @test actual.decoder_calls==4
        end
    end
end
