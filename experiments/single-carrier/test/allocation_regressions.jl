module AllocationRegressions
using Test, Random, LinearAlgebra, SingleCarrierReceivers
const SC=SingleCarrierReceivers
const JC=SC.JC
const JR=SC.JR
const JT=SC.JT

module BenchmarkReference
include(joinpath(@__DIR__,"..","scripts","benchmark_allocations.jl"))
end
const Reference=BenchmarkReference.BaselineReceivers

function warm_bytes(f::F) where F
    f()
    @allocated f()
end

@testset "Allocation-specialized objectives preserve exact arithmetic" begin
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8))
    frame=encode(plan,bitrand(MersenneTwister(3),payload_length(plan)))
    sim=simulate(plan,frame,ComplexF64[.92+.12im,.20-.08im,.07+.04im];snr_db=18,seed=61)
    observation=prepare_observation(plan,sim.samples)
    raw=observation.problem
    p=SC.optimized_problem(raw)
    other=SC.optimized_problem(raw)
    @test p.raw===raw
    @test p.energy!==other.energy
    @test p.symbols[1]!==other.symbols[1]
    @test p.temporal_pairs[1]!==other.temporal_pairs[1]
    @test p.channel_solution!==other.channel_solution
    @test p.channel_residual!==other.channel_residual
    state=JC.initialize(raw,raw.C0,fill(.5,raw.nbits))
    parity_plan=JC.prepare(raw)
    rng=MersenneTwister(42)
    for sample in 1:3
        for bit in eachindex(state.b)
            state.b[bit]=raw.fixed[bit] ? raw.fixed_bits[bit] : rand(rng)
            state.x[bit]=1-2state.b[bit]
        end
        state.C .= raw.C0 .+ 0.03 .* (randn(rng,size(state.C)) .+ im .* randn(rng,size(state.C)))
        for delta in [.926,Inf],augmented in [true,false]
            config=JR.RobustConfig(SC.CHANNEL_CONFIG,delta)
            @test isequal(JC.objective(raw,state,parity_plan;config=config.jc,augmented),
                          JC.objective(p,state,parity_plan;config=config.jc,augmented))
            @test isequal(JR.weights(raw,state,config),JR.weights(p,state,config))
            @test isequal(JR.objective(raw,state,parity_plan;config,augmented),
                          JR.objective(p,state,parity_plan;config,augmented))
            weights=JR.weights(raw,state,config)
            frozen=copy(weights.w)
            @test isequal(JR.surrogate(raw,state,parity_plan,weights.w;config,augmented),
                          JR.surrogate(p,state,parity_plan,weights.w;config,augmented))
            @test weights.w==frozen
            @test isequal(JT.temporal_term(raw,state.C,observation.temporal_config.prior),
                          JT.temporal_term(p,state.C,observation.temporal_config.prior))
        end
    end
    @test warm_bytes(()->JC.objective(p,state,parity_plan;config=SC.CHANNEL_CONFIG))==0
    @test warm_bytes(()->JR.objective(p,state,parity_plan;config=SC.ROBUST_CONFIG))==0
    @test warm_bytes(()->JT.objective(p,state,parity_plan;config=observation.temporal_config))<=1024
    @test warm_bytes(()->SC._payload_crc_valid(plan,frame.codeword))==0
    @test warm_bytes(()->SC._certificate(plan,frame.codeword))==0
    workspace=SC.LikelihoodWorkspace(p)
    @test SC._channel_llrs!(workspace,p,state)==SC._channel_llrs(raw,state)
    @test warm_bytes(()->SC._channel_llrs!(workspace,p,state))==0
    for trial in 1:20
        word=bitrand(rng,plan.code.n)
        @test SC._certificate(plan,word)==Reference._certificate(plan,word)
    end
    @test SC._certificate(plan,frame.codeword)==Reference._certificate(plan,frame.codeword)
    for position in plan.payload_indices[end-15:end]
        wrong=copy(frame.codeword);wrong[position]=!wrong[position]
        @test SC._certificate(plan,wrong)==Reference._certificate(plan,wrong)
        @test !SC._payload_crc_valid(plan,wrong)
    end
end

@testset "Original and optimized complete receiver trajectories" begin
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8))
    incidence=copy(plan.parity_plan.parity.variables)
    frame=encode(plan,bitrand(MersenneTwister(3),payload_length(plan)))
    for snr in [Inf,25,8]
        sim=simulate(plan,frame,ComplexF64[.92+.12im,.20-.08im,.07+.04im];snr_db=snr,seed=61)
        observation=prepare_observation(plan,sim.samples)
        @test BenchmarkReference.verify_equivalence(
            Reference.decode_daria(observation;iterations=3,early_stop=false),
            decode_daria(observation;iterations=3,early_stop=false))
        @test BenchmarkReference.verify_equivalence(
            Reference.decode_rebecca_fast_full(observation;early_stop=false),
            decode_rebecca_fast_full(observation;early_stop=false))
        @test BenchmarkReference.verify_equivalence(
            Reference.decode_daria(observation),decode_daria(observation))
        @test BenchmarkReference.verify_equivalence(
            Reference.decode_rebecca_fast_full(observation),decode_rebecca_fast_full(observation))
    end
    @test plan.parity_plan.parity.variables==incidence
end

@testset "First channel assemblies retain CSC structure and reduction order" begin
    for h in [ComplexF64[1+.1im],ComplexF64[1+.1im,.12+.03im,.06-.02im,.02im,.01]]
        plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=12,taps=length(h)))
        frame=encode(plan,bitrand(MersenneTwister(8),payload_length(plan)))
        sim=simulate(plan,frame,h;snr_db=18,seed=61)
        observation=prepare_observation(plan,sim.samples)
        raw=observation.problem;p=SC.optimized_problem(raw)
        state=SC._initial_state(raw)
        for smooth in [0.0,0.2],expected_variance in [0.0,1.0]
            config=JR.RobustConfig(JC.Config(expected_variance_weight=expected_variance,
                channel_anchor_weight=4.0,channel_smoothness_weight=smooth,beta=.8,rho=3.0),.926)
            weights=JR.weights(raw,state,config)
            for block in 1:plan.config.blocks
                original=JR.assemble_channel_system(raw,state,weights.w,block,raw.locals[block];config)
                optimized=JR.assemble_channel_system(p,state,weights.w,block,p.locals[block];config)
                @test isequal(original.normal.colptr,optimized.normal.colptr)
                @test isequal(original.normal.rowval,optimized.normal.rowval)
                @test isequal(original.normal.nzval,optimized.normal.nzval)
                @test isequal(original.rhs,optimized.rhs)
                @test original.global_indices==optimized.global_indices
                @test original.variable_count==optimized.variable_count
            end
        end
    end
end
end
