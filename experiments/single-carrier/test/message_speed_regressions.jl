module MessageSpeedRegressions
using Test, Random, LinearAlgebra, SingleCarrierReceivers
const SC=SingleCarrierReceivers
const PE=SC.PE
const RC=SC.RC
const JC=SC.JC

function message_fields_equal(a,b)
    all(isequal(getfield(a,name),getfield(b,name)) for name in fieldnames(PE.MessageState))
end

# An independently constructed small Tanner graph exercises checks of degrees
# 1, 2, 3 and 5, repeated minimum magnitudes and fixed-variable messages.
function mixed_degree_problem()
    checks=[[1],[1,2],[2,3,4],[1,2,3,4,5]]
    variable_edges=[Tuple{Int,Int}[] for _ in 1:5]
    for (check,variables) in enumerate(checks),(edge,bit) in enumerate(variables)
        push!(variable_edges[bit],(check,edge))
    end
    code=RC._Code(1,5,1,"test",1,false,Int[],falses(0,0),falses(0,0),
        checks,variable_edges,collect(1:5))
    (;code,fixed=BitVector([true,false,false,false,true]),
      fixed_bits=BitVector([false,false,false,false,true]))
end

@testset "Flat persistent messages preserve every native update and diagnostic" begin
    problem=mixed_degree_problem()
    plan=JC.prepare(problem.code.check_vars,problem.code.n)
    expected=[[plan.parity.offsets[c]+e-1 for (c,e) in incident]
        for incident in problem.code.var_edges]
    @test expected==plan.variable_edges
    rng=MersenneTwister(824)
    likelihoods=[zeros(5),fill(-0.0,5),[20.,-20.,20.,-20.,20.],
        [0.,2.,-2.,2.,0.],randn(rng,5).*50]
    for ell in likelihoods
        native=PE._initialize_messages_applied(problem,ell)
        optimized=SC._rebecca_initialize_messages(problem,ell,plan)
        @test message_fields_equal(native,optimized)
        @test optimized.q.offsets===optimized.r.offsets
        @test optimized.q.offsets!==plan.parity.offsets
        for iteration in 1:6
            before=PE.message_sweep!(native,problem;check_rule=:normalized_min_sum,
                damping=1.0,normalized_minsum_alpha=.8,factor_counting_weight=1.0)
            after=SC._rebecca_message_sweep!(optimized,problem,plan)
            @test isequal(before,after)
            @test message_fields_equal(native,optimized)
            @test optimized.syndrome==RC._syndrome_weight(problem.code,optimized.bits)
            if iteration==3
                replacement=randn(rng,5).*20
                retained=copy(optimized.r.data)
                PE._rebase_applied_messages!(native,problem,replacement;
                    retention=1.0,factor_counting_weight=1.0)
                SC._rebecca_rebase_messages!(optimized,problem,replacement,plan)
                @test message_fields_equal(native,optimized)
                @test isequal(retained,optimized.r.data)
            end
        end
    end
    @test_throws DimensionMismatch SC._rebecca_initialize_messages(problem,zeros(4),plan)
    @test_throws ArgumentError SC._rebecca_initialize_messages(problem,fill(NaN,5),plan)

    # The full p05 graph retains precisely the upstream variable-edge order.
    full_plan=prepare()
    expected=[[full_plan.parity_plan.parity.offsets[c]+e-1 for (c,e) in incident]
        for incident in full_plan.code.var_edges]
    @test expected==full_plan.parity_plan.variable_edges
end

@testset "Reused likelihood products preserve causal boundaries and uncertainty" begin
    rng=MersenneTwister(825)
    for taps in (1,3,5,9)
        plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,
            pilot_symbols=max(8,taps+2),taps=taps))
        frame=encode(plan,bitrand(rng,payload_length(plan)))
        h=ComplexF64[.8+.1im;[.1cis(.2l)/l for l in 2:taps]]
        simulated=simulate(plan,frame,h;snr_db=15,seed=110)
        observation=prepare_observation(plan,simulated.samples)
        p=SC.optimized_problem(observation.problem)
        state=SC._initial_state(p)
        native=SC.LikelihoodWorkspace(p);optimized=SC.LikelihoodWorkspace(p)
        for trial in 1:6
            state.C .= randn(rng,ComplexF64,size(state.C))
            state.x .= 2rand(rng,length(state.x)).-1
            trial==1 && (state.C .= 0)
            trial==2 && (state.x .= 0)
            for gamma in (0.0,1.0,1.3)
                PE._channel_llrs!(native.raw,native.assigned,native.symbols,
                    native.sufficient,p.raw,state;variance_weight=gamma)
                PE._channel_llrs!(optimized.raw,optimized.assigned,optimized.symbols,
                    optimized.sufficient,p,state;variance_weight=gamma)
                @test isequal(native.raw,optimized.raw)
                @test isequal(native.sufficient,optimized.sufficient)
                @test isequal(native.symbols,optimized.symbols)
                @test native.assigned==optimized.assigned
            end
        end
        @test_throws ArgumentError PE._channel_llrs!(optimized.raw,optimized.assigned,
            optimized.symbols,optimized.sufficient,p,state;variance_weight=-1.)
    end
end
end
