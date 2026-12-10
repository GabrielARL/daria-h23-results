module DariaJuliaSpeedRegressions
using Test, Random, LinearAlgebra, SingleCarrierReceivers
const SC=SingleCarrierReceivers
const JC=SC.JC
const JR=SC.JR
const JT=SC.JT
const S2=SC.S2

function fixture()
    plan=prepare(SCConfig(code_n=512,code_k=128,code_degree=4,
        blocks=2,pilot_symbols=8))
    frame=encode(plan,bitrand(MersenneTwister(1211),payload_length(plan)))
    sim=simulate(plan,frame,ComplexF64[.92+.12im,.20-.08im,.07+.04im];
        snr_db=15,seed=12111)
    plan,prepare_observation(plan,sim.samples)
end

@testset "Shared robust square root preserves finite and extreme energy reductions" begin
    _,observation=fixture()
    p=SC.optimized_problem(observation.problem)
    energies=(0.0,-0.0,eps(Float64),floatmin(Float64),1e-300,1e-12,
        1.0,1e12,floatmax(Float64),Inf)
    for row in eachindex(p.energy)
        p.energy[row]=energies[mod1(row,length(energies))]
        row%11==0 && (p.active[row]=false)
    end
    for delta in (.926,Inf,floatmin(Float64))
        config=JR.RobustConfig(SC.CHANNEL_CONFIG,delta)
        stats=SC._objective_weight_stats(p,config)
        expected=if isinf(delta)
            123.0
        else
            value=0.0
            for row in eachindex(p.energy)
                p.active[row] || continue
                value+=JR.huber_fit(p.energy[row],delta)
            end
            value
        end
        actual=SC._objective_fit_stats(p,config,123.0)
        @test isequal(actual.robust_fit,expected)
        @test isequal(actual.weight_mean,stats.weight_mean)
        @test isequal(actual.weight_min,stats.weight_min)
        @test actual.weights_below_half == stats.weights_below_half
    end
end

@testset "Solve-owned weights preserve frozen stages and native statistics" begin
    plan,observation=fixture()
    raw=observation.problem
    p=SC.optimized_problem(raw;parity_graph=plan.iris_graph)
    other=SC.optimized_problem(raw;parity_graph=plan.iris_graph)
    @test p.daria_weights !== other.daria_weights
    @test isempty(p.daria_weights)
    state=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
    rng=MersenneTwister(42)
    for variance in (0.0,.25,1.0), delta in (.926,Inf)
        config=JR.RobustConfig(JC.Config(expected_variance_weight=variance,
            channel_anchor_weight=4.0,channel_smoothness_weight=.2,beta=.8,rho=3.0),delta)
        state.C .= raw.C0 .+ .04 .* randn(rng,ComplexF64,size(state.C))
        for bit in eachindex(state.b)
            state.b[bit]=raw.fixed[bit] ? raw.fixed_bits[bit] : rand(rng)
            state.x[bit]=1-2state.b[bit]
        end
        expected=JR.weights(raw,state,config)
        actual=SC._solve_weights!(p,state,config)
        @test isequal(actual,expected)
        @test actual.w !== actual.E
        @test actual.w === p.daria_weights
        frozen=copy(actual.w)
        state.x .*= .7
        JC.objective(p,state,plan.parity_plan;config=config.jc)
        @test isequal(actual.w,frozen)
        expected=JR.weights(raw,state,config)
        ready=SC._solve_weights!(p,state,config;energy_ready=true)
        @test ready.w === actual.w
        @test isequal(ready,expected)
        public=JR.weights(p,state,config)
        @test public.w !== p.daria_weights && public.E !== p.energy
        @test isequal(public,expected)
    end
end

@testset "Compact Jacobi update preserves native coordinate arithmetic" begin
    plan,observation=fixture()
    raw=observation.problem
    state=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
    rng=MersenneTwister(43)
    for (V,E) in ((Int16,Int32),(Int32,Int32),(Int64,Int64))
        graph=SC.IrisBPGraph(plan.parity_plan,V,E)
        for trial in 1:8
            state.parity.z .= rand(rng,length(state.parity.z))
            state.parity.dual .= 2 .* randn(rng,length(state.parity.dual))
            initial=rand(rng,raw.nbits)
            g=20 .* randn(rng,raw.nbits)
            h=1 .+ 20 .* rand(rng,raw.nbits)
            a=copy(initial);b=copy(initial)
            rho=iseven(trial) ? 1.7 : 3.0
            beta=trial%3==0 ? 0.0 : .8
            expected=S2.RX.bit_update!(a,initial,g,h,plan.parity_plan,state.parity,
                raw.fixed,raw.fixed_bits;rho,beta)
            actual=SC._daria_bit_update!(b,initial,g,h,graph,state.parity,
                raw.fixed,raw.fixed_bits;rho,beta)
            @test isequal(a,b)
            @test isequal(actual,expected)
            @test b[raw.fixed] == raw.fixed_bits[raw.fixed]
        end
    end
end

@testset "Compact parity updates retain native projections, duals and certificates" begin
    plan,observation=fixture()
    raw=observation.problem
    rng=MersenneTwister(44)
    for (V,E) in ((Int16,Int32),(Int32,Int32),(Int64,Int64))
        graph=SC.IrisBPGraph(plan.parity_plan,V,E)
        p=SC.optimized_problem(raw;parity_graph=graph)
        a=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
        a.parity.dual .= .6 .* randn(rng,length(a.parity.dual))
        b=deepcopy(a)
        for trial in 1:6
            for bit in eachindex(a.b)
                a.b[bit]=raw.fixed[bit] ? raw.fixed_bits[bit] : rand(rng)
                a.x[bit]=1-2a.b[bit]
            end
            copyto!(b.b,a.b);copyto!(b.x,a.x)
            expected=JC.consensus_update!(raw,a,plan.parity_plan;config=SC.CHANNEL_CONFIG)
            actual=JC.consensus_update!(p,b,plan.parity_plan;config=SC.CHANNEL_CONFIG)
            @test isequal(actual,expected)
            @test isequal(a.C,b.C) && isequal(a.b,b.b) && isequal(a.x,b.x)
            for field in fieldnames(typeof(a.parity))
                @test isequal(getproperty(a.parity,field),getproperty(b.parity,field))
            end
        end
        @test a.parity.violated_facets > 0
        @test a.parity.bisection_steps > 0
    end
end

@testset "Complete DARIA updates retain every native diagnostic with compact incidence" begin
    plan,observation=fixture()
    raw=observation.problem
    for delta in (.926,Inf)
        config=JT.TemporalConfig(JR.RobustConfig(SC.CHANNEL_CONFIG,delta),
            observation.temporal_config.prior)
        p=SC.optimized_problem(raw;parity_graph=plan.iris_graph)
        a=JC.initialize(raw,raw.C0,fill(.5,raw.nbits);plan=plan.parity_plan)
        b=deepcopy(a)
        ca=S2.SolveCache();cb=S2.SolveCache()
        for _ in 1:4
            expected=S2.step!(raw,a,plan.parity_plan,ca;config,audit_systems=true)
            actual=S2.step!(p,b,plan.parity_plan,cb;config,audit_systems=true)
            @test isequal(actual,expected)
            @test isequal(a.C,b.C) && isequal(a.b,b.b) && isequal(a.x,b.x)
            for field in fieldnames(typeof(a.parity))
                @test isequal(getproperty(a.parity,field),getproperty(b.parity,field))
            end
            @test isequal(S2.cache_record(ca),S2.cache_record(cb))
            @test isequal(S2.workspace_record(ca),S2.workspace_record(cb))
            expected.completed || break
        end
    end
end
end
