module DecodeSpeedRegressions
using Test, Random, LinearAlgebra, SingleCarrierReceivers
const SC=SingleCarrierReceivers
const S2=SC.S2
const JC=SC.JC
const JR=SC.JR
const JT=SC.JT

@testset "Shared evaluations preserve every scalar and changed consensus" begin
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8))
    frame=encode(plan,bitrand(MersenneTwister(7),payload_length(plan)))
    sim=simulate(plan,frame,ComplexF64[.9+.1im,.2-.08im,.06+.02im];snr_db=15,seed=83)
    observation=prepare_observation(plan,sim.samples)
    raw=observation.problem;p=SC.optimized_problem(raw)
    rng=MersenneTwister(98)
    state=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
    for delta in (.926,Inf),variance in (0.0,1.0),rho in (1.7,3.0),active in (false,true)
        config=JT.TemporalConfig(JR.RobustConfig(JC.Config(
            expected_variance_weight=variance,channel_anchor_weight=4.0,
            channel_smoothness_weight=.2,beta=.8,rho=rho),delta),
            active ? observation.temporal_config.prior : JT.zero_prior(raw))
        state.C .= raw.C0 .+ .02 .* (randn(rng,size(state.C)) .+ im .* randn(rng,size(state.C)))
        for bit in eachindex(state.b)
            state.b[bit]=raw.fixed[bit] ? raw.fixed_bits[bit] : rand(rng)
            state.x[bit]=1-2state.b[bit]
        end
        state.parity.z .= rand(rng,length(state.parity.z))
        state.parity.dual .= randn(rng,length(state.parity.dual))
        w=JR.weights(raw,state,config.robust).w
        expected=JT.objective(raw,state,plan.parity_plan;config)
        surrogate=JT.surrogate(raw,state,plan.parity_plan,w;config)
        combined=SC._bit_objective_and_surrogate(p,state,plan.parity_plan,w;config)
        @test isequal(combined.objective,expected.loss)
        @test isequal(combined.surrogate,surrogate)
        # Only the native consensus operation runs between these evaluations.
        before_C=copy(state.C);before_b=copy(state.b);before_x=copy(state.x)
        JC.consensus_update!(raw,state,plan.parity_plan;config=config.robust.jc)
        @test isequal(state.C,before_C) && isequal(state.b,before_b) && isequal(state.x,before_x)
        reused=SC._consensus_evaluation(p,state,plan.parity_plan,expected;config)
        @test isequal(reused,JT.objective(raw,state,plan.parity_plan;config))
    end
end

@testset "Complete optimized steps retain native diagnostics and failure gates" begin
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8))
    frame=encode(plan,bitrand(MersenneTwister(19),payload_length(plan)))
    for noise in (8,25),delta in (.926,Inf)
        sim=simulate(plan,frame,ComplexF64[.9+.1im,.2-.08im,.06+.02im];snr_db=noise,seed=23)
        observation=prepare_observation(plan,sim.samples)
        raw=observation.problem;p=SC.optimized_problem(raw)
        config=JT.TemporalConfig(JR.RobustConfig(JC.Config(
            expected_variance_weight=1.0,channel_anchor_weight=4.0,
            channel_smoothness_weight=.2,beta=.8,rho=1.7),delta),observation.temporal_config.prior)
        a=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
        b=deepcopy(a);ca=S2.SolveCache();cb=S2.SolveCache()
        for _ in 1:4
            reference=S2.step!(raw,a,plan.parity_plan,ca;config,audit_systems=true)
            actual=S2.step!(p,b,plan.parity_plan,cb;config,audit_systems=true)
            @test isequal(reference,actual)
            @test isequal(a.C,b.C) && isequal(a.b,b.b) && isequal(a.x,b.x)
            @test isequal(a.parity.z,b.parity.z) && isequal(a.parity.dual,b.parity.dual)
            @test isequal(S2.cache_record(ca),S2.cache_record(cb))
            @test isequal(S2.workspace_record(ca),S2.workspace_record(cb))
            reference.completed || break
        end
        # A zero KKT tolerance exposes a real floating-point residual and must
        # stop before parity/dual updates, with the same diagnostic record.
        a=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
        b=deepcopy(a);ca=S2.SolveCache();cb=S2.SolveCache()
        reference=S2.step!(raw,a,plan.parity_plan,ca;config,channel_kkt_tolerance=0.0)
        actual=S2.step!(p,b,plan.parity_plan,cb;config,channel_kkt_tolerance=0.0)
        @test isequal(reference,actual)
        @test reference.stopped_after===:channel_block && !reference.completed
        @test a.steps==b.steps==0 && isequal(a.parity.z,b.parity.z) && isequal(a.parity.dual,b.parity.dual)
    end
end
end
