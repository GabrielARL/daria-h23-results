using Test
include(joinpath(@__DIR__,"h3_half_verified_state.jl"))
root=joinpath(@__DIR__,"..","outputs","daria-s2log-h3-r05-canonical-20261212-002")
case="p025-snr00-red1-h3-f01"
digest="7c7d6157926e83a06ea0afdcd52720ee66a98fbb676d7bbe66d84bd94ad85833"
@testset "Authenticate checkpoint bytes before deserialization" begin
    good=read_verified_state(joinpath(root,"execution-001","smoke-states",case*".jls"),digest)
    @test good.case_id==case
    @test_throws ErrorException read_verified_state(joinpath(root,"execution-002","smoke-states",case*".jls"),digest)
end
