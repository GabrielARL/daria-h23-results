module RebeccaDariaJuliaComparison
include(joinpath(@__DIR__,"..","scripts","benchmark_rebecca_daria_julia_speed.jl"))
end

# Other regression files reuse this exact immediate-baseline namespace.
const RD_JULIA_BEFORE=RebeccaDariaJuliaComparison.BeforeRD

function rd_julia_frame_pair(n,taps)
    before=RD_JULIA_BEFORE
    after=RebeccaDariaJuliaComparison.AfterRD
    parameters=(;code_n=n,code_k=n==512 ? 128 : 2550,
        blocks=n==512 ? 2 : 5,pilot_symbols=n==512 ? 8 : 51,taps)
    plan=after.prepare(after.SCConfig(;parameters...))
    oldplan=before.prepare(before.SCConfig(;parameters...))
    payload=bitrand(MersenneTwister(n==10200 ? 4 : 700+taps),after.payload_length(plan))
    frame=after.encode(plan,payload)
    oldframe=before.encode(oldplan,payload)
    channel=repeat(ComplexF64[.92+.12im,.20-.08im,.07+.04im,.02im,.01][1:taps],
        1,plan.config.blocks)
    for block in 1:plan.config.blocks
        channel[:,block].*=cis(.04*(block-1))*(1+.015*(block-1))
    end
    (;plan,oldplan,payload,frame,oldframe,channel)
end

function rd_julia_observation_pair(fixture,snr,seed)
    before=RD_JULIA_BEFORE
    after=RebeccaDariaJuliaComparison.AfterRD
    simulation=after.simulate(fixture.plan,fixture.frame,fixture.channel;
        snr_db=snr,seed)
    observation=after.prepare_observation(fixture.plan,simulation.samples)
    oldobservation=before.prepare_observation(fixture.oldplan,simulation.samples)
    (;observation,oldobservation,simulation,
      samples=copy(simulation.samples),y=copy(observation.problem.y),C0=copy(observation.problem.C0))
end

@testset "Whole single-carrier Julia optimizations preserve immediate baseline" begin
    before=RD_JULIA_BEFORE
    after=RebeccaDariaJuliaComparison.AfterRD
    compare=RebeccaDariaJuliaComparison.assert_same
    for taps in (1,2,3,5)
        fixture=rd_julia_frame_pair(512,taps)
        @test isequal(fixture.frame.samples,fixture.oldframe.samples)
        @test isequal(fixture.frame.codeword,fixture.oldframe.codeword)
        for snr in (-3.0,18.0)
            pair=rd_julia_observation_pair(fixture,snr,7300+20taps+Int(snr))
            @test isequal(pair.observation.problem.y,pair.oldobservation.problem.y)
            @test isequal(pair.observation.problem.C0,pair.oldobservation.problem.C0)
            expected=before.decode_daria(pair.oldobservation;iterations=3,early_stop=false)
            actual=after.decode_daria(pair.observation;iterations=3,early_stop=false)
            @test compare(expected,actual,"DARIA taps=$taps snr=$snr")===nothing
            @test actual.audit.outer_iterations==3 && actual.audit.parity_updates==3
            expected=before.decode_rebecca_fast_full(pair.oldobservation;early_stop=false)
            actual=after.decode_rebecca_fast_full(pair.observation;early_stop=false)
            @test compare(expected,actual,"Rebecca taps=$taps snr=$snr")===nothing
            @test actual.audit.normalized_minsum_iterations==6 && actual.audit.channel.linear_solves==2
            @test isequal(pair.simulation.samples,pair.samples)
            @test isequal(pair.observation.problem.y,pair.y) && isequal(pair.oldobservation.problem.y,pair.y)
            @test isequal(pair.observation.problem.C0,pair.C0) && isequal(pair.oldobservation.problem.C0,pair.C0)
        end
    end

    # Use the same full p05 frame as the paired benchmark, including the exact
    # default and forced schedules. Compare every result, trace and state field.
    fixture=rd_julia_frame_pair(10200,3)
    pair=rd_julia_observation_pair(fixture,25.0,10004)
    @test isequal(fixture.frame.samples,fixture.oldframe.samples)
    @test isequal(fixture.frame.codeword,fixture.oldframe.codeword)
    @test isequal(pair.observation.problem.y,pair.oldobservation.problem.y)
    @test isequal(pair.observation.problem.C0,pair.oldobservation.problem.C0)
    cases=(
        (:daria_default,()->before.decode_daria(pair.oldobservation),
            ()->after.decode_daria(pair.observation)),
        (:rebecca_default,()->before.decode_rebecca_fast_full(pair.oldobservation),
            ()->after.decode_rebecca_fast_full(pair.observation)),
        (:daria_50_updates,()->before.decode_daria(pair.oldobservation;iterations=50,early_stop=false),
            ()->after.decode_daria(pair.observation;iterations=50,early_stop=false)),
        (:rebecca_3_plus_3,()->before.decode_rebecca_fast_full(pair.oldobservation;early_stop=false),
            ()->after.decode_rebecca_fast_full(pair.observation;early_stop=false)))
    for (name,reference,optimized) in cases
        expected=reference();actual=optimized()
        @test compare(expected,actual,string(name))===nothing
        @test actual.accepted && actual.payload==fixture.payload
        name===:daria_50_updates && @test actual.audit.outer_iterations==50 && actual.audit.parity_updates==50
        name===:rebecca_3_plus_3 && @test actual.audit.normalized_minsum_iterations==6 && actual.audit.channel.linear_solves==2
    end
    @test isequal(pair.simulation.samples,pair.samples)
    @test isequal(pair.observation.problem.y,pair.y) && isequal(pair.oldobservation.problem.y,pair.y)
    @test isequal(pair.observation.problem.C0,pair.C0) && isequal(pair.oldobservation.problem.C0,pair.C0)
end

@testset "Retained check equality preserves rowwise equality semantics" begin
    after=RebeccaDariaJuliaComparison.AfterRD
    offsets=Int[1,3,4,8]
    cases=[
        Float64[0.0,-0.0,1.0,-1.0,2.0,-2.0,3.0],
        fill(-0.0,7),
        Float64[Inf,-Inf,0.0,-0.0,2.0,-2.0,3.0],
        Float64[NaN,0.0,-0.0,Inf,-Inf,2.0,-2.0]]
    for values in cases
        original=after.PE._EdgeRows(copy(values),copy(offsets))
        changed=copy(values);changed[end]=17.0
        toggled=map(value->iszero(value) ? -value : value,values)
        alternatives=(after.PE._EdgeRows(copy(values),copy(offsets)),
            after.PE._EdgeRows(changed,copy(offsets)),
            after.PE._EdgeRows(toggled,copy(offsets)),original)
        for replacement in alternatives
            expected=all(original[check]==replacement[check] for check in eachindex(original))
            @test after._same_check_messages(original,replacement)==expected
        end
    end
    positive=after.PE._EdgeRows(zeros(7),copy(offsets))
    negative=after.PE._EdgeRows(fill(-0.0,7),copy(offsets))
    nan_before=after.PE._EdgeRows(fill(NaN,7),copy(offsets))
    nan_after=after.PE._EdgeRows(fill(NaN,7),copy(offsets))
    @test after._same_check_messages(positive,negative)
    @test !after._same_check_messages(nan_before,nan_after)
    changed=after.PE._EdgeRows(Float64[0,0,0,0,0,0,1],copy(offsets))
    @test !after._same_check_messages(positive,changed)
end
