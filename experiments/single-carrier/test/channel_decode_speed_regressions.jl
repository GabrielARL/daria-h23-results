module ChannelDecodeSpeedRegressions
using Test, Random, LinearAlgebra, SparseArrays, SingleCarrierReceivers
const SC=SingleCarrierReceivers
const S1=SC.S2.S1
const JC=SC.JC
const JR=SC.JR
const JT=SC.JT
const exact_cache=getproperty(parentmodule(@__MODULE__),:SpeedRegressions).exact_cache
const exact_fields=getproperty(parentmodule(@__MODULE__),:SpeedRegressions).exact_fields

function observation(;taps=3,blocks=2)
    plan=prepare(SCConfig(code_n=256*blocks,code_k=64*blocks,
        blocks=blocks,pilot_symbols=8,taps=taps))
    frame=encode(plan,bitrand(MersenneTwister(9),payload_length(plan)))
    h=ComplexF64[.9+.12im;fill(.04-.01im,taps-1)]
    sim=simulate(plan,frame,h;snr_db=18,seed=55)
    prepare_observation(plan,sim.samples)
end

@testset "Causal channel refills preserve native reduction and complete metadata" begin
    rng=MersenneTwister(54)
    for taps in (1,3,5),blocks in (2,3),smooth in (0.0,.2),prior_case in 1:2
        obs=observation(;taps,blocks)
        raw=obs.problem;p=SC.optimized_problem(raw)
        state=SC._initial_state(p)
        gains=copy(obs.temporal_config.prior.gain)
        precisions=copy(obs.temporal_config.prior.precision)
        if prior_case==2
            gains[end]=0.0+0.0im
            blocks==3 && (precisions[1]=0.0)
        end
        config=JT.TemporalConfig(JR.RobustConfig(JC.Config(
            expected_variance_weight=prior_case==1 ? 1.0 : 0.0,
            channel_anchor_weight=4.0,channel_smoothness_weight=smooth,
            beta=.8,rho=3.0),.926),JT.TemporalPrior(gains,precisions))
        weights=ones(length(p.y))
        ca=S1.CacheCounters();cb=S1.CacheCounters()
        a=S1.build_channel_cache(raw,state,weights;config,counters=ca)
        b=S1.build_channel_cache(p,state,weights;config,counters=cb)
        @test p.causal_geometry[]
        @test exact_cache(a,b)
        for trial in 1:4
            state.x .= 2 .* rand(rng,length(state.x)) .-1
            trial>=3 && fill!(state.x,0.0)
            state.x[p.fixed] .= 1 .- 2 .* p.fixed_bits[p.fixed]
            state.b .= (1 .-state.x)./2
            weights .= rand(rng,length(weights))
            iseven(trial) && fill!(weights,0.0)
            S1.refill!(a,raw,state,weights;config,counters=ca)
            SC._refill_causal_channel!(b,p,state,weights;config,counters=cb)
            @test exact_cache(a,b)
            @test exact_fields(ca,cb)
        end
    end
end

@testset "Decode-owned CHOLMOD numeric storage preserves conversion, factors and solves" begin
    obs=observation()
    raw=obs.problem;p=SC.optimized_problem(raw);other=SC.optimized_problem(raw)
    state=SC._initial_state(p)
    weights=JR.weights(raw,state,obs.temporal_config.robust).w
    config=obs.temporal_config
    cache=S1.build_channel_cache(p,state,weights;config)
    storage=p.channel_numeric[]
    @test storage isa SC.ChannelNumericStorage
    @test storage.normal===cache.normal
    @test p.channel_numeric!==other.channel_numeric
    @test other.channel_numeric[]===nothing
    original=cholesky(Hermitian(cache.normal))
    @test isequal(original.p,cache.factor.p)
    @test exact_fields(sparse(original.L),sparse(cache.factor.L))
    rng=MersenneTwister(74)
    for trial in 1:6
        state.x .= rand(rng,length(state.x)) .*2 .-1
        weights .= rand(rng,length(weights))
        trial==6 && fill!(weights,0.0)
        SC._refill_causal_channel!(cache,p,state,weights;config)
        # Hermitian conversion must discard even a nonzero imaginary diagonal,
        # and force its imaginary signed zero to positive zero.
        for (j,pointer) in enumerate(storage.diagonal_pointers)
            value=cache.normal.nzval[pointer]
            cache.normal.nzval[pointer]=complex(real(value),isodd(j) ? -0.0 : 1e-14)
        end
        GC.gc()
        expected=SparseArrays.CHOLMOD.Sparse(Hermitian(cache.normal))
        refreshed=SC._refresh_channel_numeric!(storage)
        @test refreshed===storage.matrix
        @test exact_fields(parent(sparse(expected)),parent(sparse(refreshed)))
        reference=cholesky(Hermitian(cache.normal))
        SC._refactor_channel_factor!(p,cache.factor,cache.normal)
        @test p.channel_numeric[]===storage
        @test isequal(reference.p,cache.factor.p)
        @test exact_fields(sparse(reference.L),sparse(cache.factor.L))
        @test isequal(reference\cache.rhs,cache.factor\cache.rhs)
    end
    # Reusing an owned problem with another cache replaces storage by normal
    # identity, including when returning to the first cache afterward.
    first_normal=cache.normal
    second=S1.build_channel_cache(p,state,weights;config)
    second_storage=p.channel_numeric[]
    @test second_storage!==storage
    @test second_storage.normal===second.normal
    SC._refactor_channel_factor!(p,cache.factor,first_normal)
    @test p.channel_numeric[].normal===first_normal
    @test p.channel_numeric[]!==second_storage
    reference=cholesky(Hermitian(first_normal))
    @test exact_fields(sparse(reference.L),sparse(cache.factor.L))

    # A previously validated causal problem must relinquish its flag if its
    # valid smoothness terms later use the generic supported ordering.
    reverse!(raw.locals[1].smooth_edges)
    @test SC.fast_build_channel_cache(p,state,weights;config)===nothing
    @test !p.causal_geometry[]
    generic=S1.build_channel_cache(p,state,weights;config)
    native=S1.build_channel_cache(raw,state,weights;config)
    @test exact_cache(generic,native)
    @test p.channel_numeric[].normal===generic.normal
    @test !p.causal_geometry[]

    # A valid CSC may retain unused storage beyond its last active entry.
    # CHOLMOD allocates only nnz(normal); refresh must copy only that prefix.
    extra=SparseMatrixCSC(2,2,[1,3,5],[1,2,1,2,2,2],
        ComplexF64[4,-1im,1im,3,99,99])
    storage=SC.ChannelNumericStorage(extra)
    extra.nzval[1]=5
    extra.nzval[4]=4
    GC.gc()
    refreshed=SC._refresh_channel_numeric!(storage)
    @test exact_fields(parent(sparse(SparseArrays.CHOLMOD.Sparse(Hermitian(extra)))),
                       parent(sparse(refreshed)))
    expected=cholesky(Hermitian(extra))
    actual=cholesky(refreshed)
    @test exact_fields(sparse(expected.L),sparse(actual.L))
    @test isequal(expected\ComplexF64[1,2],actual\ComplexF64[1,2])
end
end
