using Test

module RebeccaGraphFixture
module JC
struct Plan{P,V}
    parity::P
    variable_edges::V
end
end
include("rebecca_speed_graph.jl")
end

@testset "Checked compact REBECCA Tanner incidence" begin
    g=RebeccaGraphFixture
    parity=(;nbits=6,edge_count=6,offsets=[1,4,5,7],variables=[1,3,6,2,1,2],max_degree=3)
    plan=g.JC.Plan(parity,[[1,5],[4,6],[2],Int[],Int[],[3]])
    for (V,E) in ((Int16,Int32),(Int32,Int32),(Int64,Int64))
        graph=g.RebeccaGraph(plan,V,E)
        @test eltype(graph.variables)===V
        @test eltype(graph.check_offsets)===E
        @test eltype(graph.variable_edges)===E
        @test graph.check_offsets==[1,4,5,7]
        @test graph.variables==[1,3,6,2,1,2]
        @test graph.variable_offsets==[1,3,5,6,6,6,7]
        @test graph.variable_edges==[1,5,4,6,2,3]
        @test g._rebecca_syndrome_weight(graph,Bool[1,0,1,0,0,0])==1
        @test graph.check_offsets!==parity.offsets && graph.variables!==parity.variables
        @test graph.variable_edges!==plan.variable_edges
    end
    @test g.RebeccaGraph(plan) isa g.RebeccaGraph{Int16,Int32}
    @test g._rebecca_index_types(10200,43350)==(Int16,Int32)
    @test g._rebecca_index_types(typemax(Int16),43350)==(Int16,Int32)
    @test g._rebecca_index_types(Int(typemax(Int16))+1,43350)==(Int32,Int32)
    @test g._rebecca_index_types(10200,Int(typemax(Int32))-1)==(Int16,Int32)
    @test g._rebecca_index_types(10200,Int(typemax(Int32)))==(Int64,Int64)
    @test g._rebecca_index_types(Int(typemax(Int32))+1,0)==(Int64,Int64)
    @test g._rebecca_check_widths(typemax(Int16),typemax(Int32)-1,Int16,Int32)===nothing
    @test_throws ArgumentError g._rebecca_check_widths(Int(typemax(Int16))+1,0,Int16,Int32)
    @test_throws ArgumentError g._rebecca_check_widths(1,typemax(Int32),Int16,Int32)
    for (bits,edges) in ((0,0),(-1,0),(1,-1),(typemax(Int),0),(1,typemax(Int)),
                         (big(typemax(Int))+1,0),(1,big(typemax(Int))+1))
        @test_throws ArgumentError g._rebecca_index_types(bits,edges)
    end
end
