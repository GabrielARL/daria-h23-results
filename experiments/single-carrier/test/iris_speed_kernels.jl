# Compare the compact graph kernels with the hash-verified frozen BP source.
# iris_native_bp.jl supplies IrisNativeBPTests.Native before this file runs.

function iris_speed_count_only_plan(nbits,edges)
    # Width guards inspect these counts before any allocation or incidence
    # access. This exercises Int32 overflow without allocating billions of
    # graph entries; the incidence is deliberately only a one-edge sentinel.
    parity=SC.Parity.ParityPlan(nbits,Int[1,2],Int[1],Int[1],edges,1)
    JC.Plan(parity,Vector{Int}[])
end

@testset "IRIS compact incidence and persistent native BP" begin
    native=IrisNativeBPTests.Native
    rng=MersenneTwister(8543)
    for n in (512,10200)
        plan=prepare(n==512 ? SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8) : SCConfig())
        parity=plan.parity_plan.parity
        expected_offsets=[1;cumsum(length.(plan.parity_plan.variable_edges)).+1]
        expected_edges=vcat(plan.parity_plan.variable_edges...)
        untouched=(copy(parity.offsets),copy(parity.variables),deepcopy(plan.parity_plan.variable_edges))
        compact=SC.IrisBPGraph(plan.parity_plan)
        @test compact isa SC.IrisBPGraph{Int16,Int32}
        @test Base.summarysize(compact)<Base.summarysize(SC.IrisBPGraph(plan.parity_plan,Int64,Int64))
        for (V,E) in ((Int16,Int32),(Int32,Int32),(Int64,Int64))
            graph=SC.IrisBPGraph(plan.parity_plan,V,E)
            @test graph.check_offsets==parity.offsets
            @test graph.variables==parity.variables
            @test graph.variable_offsets==expected_offsets
            @test graph.variable_edges==expected_edges
            @test eltype(graph.variables)==V && eltype(graph.variable_edges)==E
            graph_before=(copy(graph.check_offsets),copy(graph.variables),
                copy(graph.variable_offsets),copy(graph.variable_edges))
            modem=deepcopy(plan.modem)
            modem.bp_iterations=8;modem.bp_scratch=nothing
            ours=SC.IrisBPState(plan)
            total_iterations=0
            for round in 0:3
                metrics=clamp.(25randn(rng,n),-20,20)
                expected=round==0 ? native._bp_decode(modem,plan.code,metrics) :
                    native._bp_decode_continue(modem,plan.code,metrics)
                if round==0
                    SC._iris_bp_initialize!(ours,plan,metrics)
                else
                    SC._iris_apply_likelihoods!(ours.lpost,plan,metrics)
                    SC._iris_flat_rebase_messages!(ours.q.data,ours.lch,ours.lpost,graph)
                    ours.rebases+=1
                end
                syndrome=typemax(Int);iterations=0
                for iteration in 1:8
                    SC._iris_flat_check_update!(ours.r.data,ours.q.data,graph)
                    SC._iris_flat_variable_update!(ours,graph)
                    ours.sweeps+=1;iterations=iteration
                    syndrome=SC._iris_flat_syndrome_weight(graph,ours.bits)
                    syndrome==0 && break
                end
                total_iterations+=iterations
                reference=modem.bp_scratch
                @test isequal(-ours.lpost,expected.lpost_metric)
                @test syndrome==expected.syndrome
                @test iterations==expected.iterations
                @test isequal(ours.lch,reference.lch)
                @test isequal(ours.lpost,reference.lpost)
                @test ours.bits==reference.bits
                @test all(isequal(ours.q[i],reference.q[i]) for i in eachindex(reference.q))
                @test all(isequal(ours.r[i],reference.r[i]) for i in eachindex(reference.r))
            end
            @test ours.rebases==3 && ours.sweeps==total_iterations
            @test isequal(graph_before,(graph.check_offsets,graph.variables,
                graph.variable_offsets,graph.variable_edges))
        end
        @test isequal(untouched,(parity.offsets,parity.variables,plan.parity_plan.variable_edges))
    end
end

@testset "IRIS compact index widths and sentinel overflow" begin
    # The last bit index may equal typemax(V); edge offsets additionally need
    # to represent edge_count+1, so equality is insufficient for edge storage.
    for n in (Int(typemax(Int16)),Int(typemax(Int16))+1)
        plan=JC.prepare([collect(1:n)],n)
        graph=SC.IrisBPGraph(plan)
        @test graph isa (n==typemax(Int16) ? SC.IrisBPGraph{Int16,Int32} :
            SC.IrisBPGraph{Int32,Int32})
        @test graph.variables[end]==n && graph.variable_offsets[end]==n+1
        n>typemax(Int16) && @test_throws ArgumentError SC.IrisBPGraph(plan,Int16,Int32)
    end
    edges=Int(typemax(Int16))-1
    plan=JC.prepare(fill(Int[1],edges),1)
    graph=SC.IrisBPGraph(plan,Int16,Int16)
    @test graph.check_offsets[end]==typemax(Int16)
    @test graph.variable_offsets[end]==typemax(Int16)
    @test graph.variable_edges==collect(1:edges)
    @test_throws ArgumentError SC.IrisBPGraph(iris_speed_count_only_plan(1,Int(typemax(Int16))),Int16,Int16)
    @test_throws ArgumentError SC.IrisBPGraph(iris_speed_count_only_plan(Int(typemax(Int32))+1,1),Int32,Int32)
    @test_throws ArgumentError SC.IrisBPGraph(iris_speed_count_only_plan(1,Int(typemax(Int32))),Int32,Int32)
end

@testset "IRIS min-sum special floating values preserve native outputs" begin
    rng=MersenneTwister(5354)
    values=[0.0,-0.0,1.0,-1.0,Inf,-Inf,NaN,20.0,-20.0,
        prevfloat(0.0),nextfloat(0.0),floatmax(Float64),-floatmax(Float64)]
    for degree in 0:30
        # Aggregate independent cases per degree while retaining isequal's
        # distinction between signed zeros and its defined NaN comparison.
        cases=[rand(rng,values,degree) for _ in 1:16]
        append!(cases,[fill(value,degree) for value in (0.0,-0.0,Inf,-Inf,NaN)])
        @test all(cases) do q
            expected=fill(471.0,degree);actual=copy(expected)
            graph=SC.IrisBPGraph(Int32[1,degree+1],Int16.(1:degree),Int32[1],Int32[])
            RC._bp_check_normalized_min_sum!(expected,q)
            SC._iris_flat_check_update!(actual,q,graph)
            isequal(expected,actual)
        end
    end
end
