module SpeedRegressions
using Test,Random,LinearAlgebra,SparseArrays,SingleCarrierReceivers
const SC=SingleCarrierReceivers
const S2=SC.S2
const S1=S2.S1
const JC=SC.JC
const JR=SC.JR
const JT=SC.JT

@testset "Cached bit quadratic preserves sums, zeros and majorizers" begin
    for taps in (1,3,5)
        plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=12,taps=taps))
        frame=encode(plan,bitrand(MersenneTwister(8),payload_length(plan)))
        h=ComplexF64[1+.1im,.12+.03im,.06-.02im,.02im,.01][1:taps]
        sim=simulate(plan,frame,h;snr_db=18,seed=61)
        observation=prepare_observation(plan,sim.samples)
        raw=observation.problem;p=SC.optimized_problem(raw)
        other=SC.optimized_problem(raw)
        @test p.bit_pattern!==other.bit_pattern
        state=JC.initialize(raw,raw.C0,fill(.5,raw.nbits))
        before=S2.BitWorkspaceCache(raw);after=S2.BitWorkspaceCache(p)
        rng=MersenneTwister(42)
        for trial in 1:20
            for bit in eachindex(state.b)
                state.b[bit]=raw.fixed[bit] ? raw.fixed_bits[bit] : rand(rng)
                state.x[bit]=1-2state.b[bit]
            end
            if trial%3==0
                fill!(state.C,0.0+0.0im)
            else
                state.C .= raw.C0 .+ .03 .* (randn(rng,size(state.C)) .+ im .* randn(rng,size(state.C)))
            end
            weights=trial%4==0 ? zeros(length(before.residual)) : rand(rng,length(before.residual))
            a=S2.bit_workspace!(before,raw,state,weights;config=SC.ROBUST_CONFIG)
            b=S2.bit_workspace!(after,p,state,weights;config=SC.ROBUST_CONFIG)
            @test isequal(a.K.colptr,b.K.colptr)
            @test isequal(a.K.rowval,b.K.rowval)
            @test isequal(a.K.nzval,b.K.nzval)
            @test isequal(a.q,b.q)
            @test isequal(a.Kx,b.Kx)
            @test isequal(a.variance_concavity,b.variance_concavity)
            @test isequal(S2.majorizer!(before,a.K,a.variance_concavity,raw.fixed),
                          S2.majorizer!(after,b.K,b.variance_concavity,p.fixed))
            @test (p.bit_pattern[]===nothing)==(trial==1)
        end
    end
end

# Metadata structures contain owned arrays, so compare their fields rather
# than object identity. Factor ordering and numeric factors are checked too.
function exact_fields(a,b)
    if a isa SparseMatrixCSC
        return isequal(a.colptr,b.colptr) && isequal(a.rowval,b.rowval) && isequal(a.nzval,b.nzval)
    elseif a isa AbstractArray && !(eltype(a)<:Union{Number,Bool})
        return size(a)==size(b) && all(exact_fields(a[i],b[i]) for i in eachindex(a,b))
    elseif a isa Union{Number,Symbol,String,Nothing,AbstractArray,NamedTuple,Tuple}
        return isequal(a,b)
    end
    fieldnames(typeof(a))==fieldnames(typeof(b)) &&
        all(exact_fields(getfield(a,name),getfield(b,name)) for name in fieldnames(typeof(a)))
end

function exact_cache(a,b)
    all(exact_fields(getfield(a,name),getfield(b,name)) for name in fieldnames(typeof(a))
        if name ∉ (:problem,:factor)) &&
        isequal(a.factor.p,b.factor.p) && exact_fields(sparse(a.factor.L),sparse(b.factor.L))
end

@testset "Direct causal channel graph preserves complete cache and factorization" begin
    for taps in (1,3,5),blocks in (2,3),smooth in (0.0,.2)
        plan=prepare(SCConfig(code_n=256*blocks,code_k=64*blocks,blocks=blocks,pilot_symbols=8,taps=taps))
        frame=encode(plan,bitrand(MersenneTwister(4),payload_length(plan)))
        h=ComplexF64[.8+.2im;fill(.05+.03im,taps-1)]
        sim=simulate(plan,frame,h;snr_db=18,seed=47)
        observation=prepare_observation(plan,sim.samples)
        raw=observation.problem;p=SC.optimized_problem(raw)
        state=SC._initial_state(p)
        rng=MersenneTwister(5)
        for bit in eachindex(state.x)
            state.x[bit]=p.fixed[bit] ? SC.PE._fixed_bipolar(p,bit) : 2rand(rng)-1
            state.b[bit]=(1-state.x[bit])/2
        end
        state.C .+= .04 .* randn(rng,size(state.C)) .+ .04im .* randn(rng,size(state.C))
        gains=copy(observation.temporal_config.prior.gain)
        precisions=copy(observation.temporal_config.prior.precision)
        blocks==3 && (precisions[1]=0.0)
        gains[end]=0.0+0.0im
        config=JT.TemporalConfig(JR.RobustConfig(JC.Config(expected_variance_weight=1.0,
            channel_anchor_weight=4.0,channel_smoothness_weight=smooth,beta=.8,rho=3.0),.926),
            JT.TemporalPrior(gains,precisions))
        weights=JR.weights(raw,state,config.robust).w
        ca=S1.CacheCounters();cb=S1.CacheCounters()
        a=S1.build_channel_cache(raw,state,weights;config,counters=ca)
        b=SC.fast_build_channel_cache(p,state,weights;config,counters=cb)
        @test b!==nothing
        @test exact_cache(a,b)
        @test exact_fields(ca,cb)
        @test isequal(a.factor\a.rhs,b.factor\b.rhs)
        S1.refill!(a,raw,state,weights;config,counters=ca)
        S1.refill!(b,p,state,weights;config,counters=cb)
        @test exact_cache(a,b)
        @test exact_fields(ca,cb)
    end
end

@testset "Fused observation energies and generic geometry fallback" begin
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8))
    frame=encode(plan,bitrand(MersenneTwister(3),payload_length(plan)))
    sim=simulate(plan,frame,ComplexF64[.92+.12im,.20-.08im,.07+.04im];snr_db=18,seed=61)
    observation=prepare_observation(plan,sim.samples)
    raw=observation.problem;p=SC.optimized_problem(raw)
    state=JC.initialize(raw,raw.C0,fill(.5,raw.nbits))
    parity_plan=plan.parity_plan
    for variance_weight in (0.0,.25,1.0)
        config=JC.Config(expected_variance_weight=variance_weight,
            channel_anchor_weight=4.0,channel_smoothness_weight=.2,beta=.8,rho=3.0)
        @test isequal(JC.objective(raw,state,parity_plan;config),JC.objective(p,state,parity_plan;config))
        energy=JR.observation_energies!(zeros(length(p.energy)),raw,state.C,state.x,variance_weight)
        @test isequal(p.energy,energy)
        robust=JR.RobustConfig(config,.926)
        fill!(p.energy,NaN)
        SC._objective_weight_stats!(p,state,robust)
        @test isequal(p.energy,energy)
    end
    # A valid alternate ordering of smoothness terms uses the existing generic
    # builder and keeps its own arithmetic order.
    reverse!(raw.locals[1].smooth_edges)
    counters=S1.CacheCounters()
    weights=JR.weights(raw,state,SC.ROBUST_CONFIG).w
    config=observation.temporal_config
    @test SC.fast_build_channel_cache(p,state,weights;config,counters)===nothing
    @test counters.pattern_builds==0
    reference=S1.build_channel_cache(raw,state,weights;config)
    fallback=S1.build_channel_cache(p,state,weights;config)
    @test exact_cache(reference,fallback)
end
end
