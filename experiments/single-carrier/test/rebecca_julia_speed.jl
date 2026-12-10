module RebeccaJuliaSpeedRegressions
using Test,Random,SingleCarrierReceivers
const SC=SingleCarrierReceivers
const RC=SC.RC
const PE=SC.PE
const JC=SC.JC

function fields_equal(a,b)
    all(isequal(getfield(a,name),getfield(b,name)) for name in fieldnames(PE.MessageState))
end

function mixed_problem()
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

@testset "REBECCA compact incidence preserves all messages and diagnostics" begin
    rng=MersenneTwister(1842)
    problems=Any[mixed_problem()]
    for n in (512,10200)
        frame_plan=prepare(n==512 ? SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8) : SCConfig())
        push!(problems,(;code=frame_plan.code,fixed=frame_plan.fixed,fixed_bits=frame_plan.fixed_bits))
    end
    for problem in problems
        plan=JC.prepare(problem.code.check_vars,problem.code.n)
        n=problem.code.n
        likelihoods=[zeros(n),fill(-0.0,n),randn(rng,n).*50]
        for (V,E) in ((Int16,Int32),(Int32,Int32),(Int64,Int64))
            graph=SC.IrisBPGraph(plan,V,E)
            before=(copy(graph.check_offsets),copy(graph.variables),
                copy(graph.variable_offsets),copy(graph.variable_edges))
            for likelihood in likelihoods
                reference=SC._rebecca_initialize_messages(problem,likelihood,plan)
                compact=SC._rebecca_initialize_messages(problem,likelihood,plan,graph)
                @test fields_equal(reference,compact)
                @test compact.q.offsets===compact.r.offsets && compact.q.offsets!==plan.parity.offsets
                for iteration in 1:6
                    expected=SC._rebecca_message_sweep!(reference,problem,plan)
                    actual=SC._rebecca_message_sweep!(compact,problem,plan,graph)
                    @test isequal(actual,expected)
                    @test fields_equal(reference,compact)
                    if iteration==3
                        replacement=randn(rng,n).*20
                        retained=copy(compact.r.data)
                        SC._rebecca_rebase_messages!(reference,problem,replacement,plan)
                        SC._rebecca_rebase_messages!(compact,problem,replacement,plan,graph)
                        @test fields_equal(reference,compact)
                        @test isequal(retained,compact.r.data)
                    end
                end
                @test compact.sweeps==6 && compact.rebases==1
            end
            @test isequal(before,(graph.check_offsets,graph.variables,
                graph.variable_offsets,graph.variable_edges))
        end
    end
end

@testset "REBECCA compact kernels preserve exceptional damping and clipping values" begin
    problem=mixed_problem()
    plan=JC.prepare(problem.code.check_vars,problem.code.n)
    graph=SC.IrisBPGraph(plan)
    rng=MersenneTwister(1843)
    values=[0.0,-0.0,nextfloat(0.0),prevfloat(0.0),20.0,-20.0,200.0,-200.0,Inf,-Inf,NaN]
    for trial in 1:32
        reference=SC._rebecca_initialize_messages(problem,zeros(problem.code.n),plan)
        reference.q.data .= rand(rng,values,length(reference.q.data))
        reference.r.data .= rand(rng,values,length(reference.r.data))
        compact=deepcopy(reference)
        expected=SC._rebecca_message_sweep!(reference,problem,plan)
        actual=SC._rebecca_message_sweep!(compact,problem,plan,graph)
        @test isequal(actual,expected)
        @test fields_equal(reference,compact)
    end
    @test_throws DimensionMismatch SC._rebecca_initialize_messages(problem,zeros(4),plan,graph)
    @test_throws ArgumentError SC._rebecca_initialize_messages(problem,fill(NaN,5),plan,graph)
    messages=SC._rebecca_initialize_messages(problem,zeros(5),plan,graph)
    @test_throws DimensionMismatch SC._rebecca_rebase_messages!(messages,problem,zeros(4),plan,graph)
    @test_throws ArgumentError SC._rebecca_rebase_messages!(messages,problem,fill(Inf,5),plan,graph)
    empty!(messages.check_buffer)
    @test_throws DimensionMismatch SC._rebecca_message_sweep!(messages,problem,plan,graph)
end
end
