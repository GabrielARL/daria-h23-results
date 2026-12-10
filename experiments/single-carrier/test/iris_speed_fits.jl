# The complete pre-optimization adapter is loaded by iris_speed_decoder.jl.
# Share that namespace so the two regression files compile one reference copy.
module IrisSpeedFitRegressions
using Test, Random, LinearAlgebra, SingleCarrierReceivers
const SC=SingleCarrierReceivers
const Before=getfield(parentmodule(@__MODULE__),:IRIS_SPEED_BEFORE)

function fit_fixture(taps)
    config=(;code_n=512,code_k=128,blocks=2,
        pilot_symbols=max(8,taps+2),taps)
    plan=SC.prepare(SC.SCConfig(;config...))
    oldplan=Before.prepare(Before.SCConfig(;config...))
    frame=SC.encode(plan,bitrand(MersenneTwister(31),SC.payload_length(plan)))
    h=ComplexF64[.92+.12im,.20-.08im,.07+.04im,.02im,.01][1:taps]
    simulation=SC.simulate(plan,frame,h;snr_db=18,seed=3307)
    observation=SC.prepare_observation(plan,simulation.samples)
    original=Before.prepare_observation(oldplan,simulation.samples)
    llr=2randn(MersenneTwister(13),plan.code.n)
    (;observation,original,soft=SC.iris_soft_symbols(observation,llr),
        oldsoft=Before.iris_soft_symbols(original,llr))
end

@testset "IRIS fit storage is prepared only when needed and only once" begin
    for taps in (1,3,5)
        fixture=fit_fixture(taps)
        observation=fixture.observation
        eager=SC.IrisKernelWorkspace(observation)
        lazy=SC.IrisKernelWorkspace(observation;prepare_fits=false)
        @test isempty(lazy.fits)
        @test length(eager.fits)==observation.plan.config.blocks
        @test SC._iris_prepare_fits!(lazy)===lazy
        @test length(lazy.fits)==length(eager.fits)
        retained=copy(lazy.fits)
        @test SC._iris_prepare_fits!(lazy)===lazy
        @test all(lazy.fits[block]===retained[block] for block in eachindex(retained))
        @test isequal(lazy.data_fold,eager.data_fold) && isequal(lazy.assigned,eager.assigned)
        for block in eachindex(eager.fits)
            @test all(isequal(getfield(lazy.fits[block],name),
                getfield(eager.fits[block],name)) for name in
                (:current,:trial,:gradient,:trial_gradient,:curvature,:direction))
            @test all(getfield(lazy.fits[block],name)!==getfield(eager.fits[block],name)
                for name in (:current,:trial,:gradient,:trial_gradient,:curvature,:direction))
        end
    end
end

@testset "IRIS cached curvature preserves fits, backtracking and all scratch values" begin
    backtracking_exercised=false
    parameters=SC._iris_parameters()
    for taps in (1,3,5)
        fixture=fit_fixture(taps)
        kernel=SC.IrisKernelWorkspace(fixture.observation)
        reference=Before.IrisKernelWorkspace(fixture.original)
        # Reuse each workspace across fits: the first objective must refresh the
        # cached scaling when the cap or the held-out fold changes.
        for cap in (0.0,.1,1.0),fold in (nothing,1,3),step in (.2,8.0),block in 1:2
            fit_parameters=merge(parameters,(;channel_step_size=step))
            initial=copy(fixture.observation.problem.C0[:,:,block])
            expected=Before._iris_fit!(reference,block,initial,fixture.oldsoft[block],
                cap,fold,fit_parameters)
            actual=SC._iris_fit!(kernel,block,initial,fixture.soft[block],
                cap,fold,fit_parameters)
            @test isequal(actual,expected)
            for name in (:current,:trial,:gradient,:trial_gradient,:curvature,:direction)
                @test isequal(getfield(kernel.fits[block],name),
                    getfield(reference.fits[block],name))
            end
            @test all(isequal(getfield(kernel.fits[block].effective,name),
                getfield(reference.fits[block].effective,name)) for name in
                (:mean,:uncertainty,:source,:pilot))
            backtracking_exercised |= any(accepted_step->accepted_step<step,
                actual.trace.step_sizes)
        end
    end
    @test backtracking_exercised
end
end
