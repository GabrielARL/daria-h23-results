using Test
include(joinpath(@__DIR__,"h3_half_worker_protocol.jl"))
@testset "Command completion accepts native result types" begin
    for (kind,result) in (("smoke",Dict("cases"=>4)),("register",Dict("registered"=>true)),
                        ("benchmark",Dict("cases"=>8,"wall_seconds"=>12.5)),
                        ("campaign",Dict("cases"=>750,"checkpoints_audited"=>750)))
        original=copy(result)
        completed=finish_command(result,Dict("kind"=>kind,"token"=>"test"),"2026-12-13T00:00:00Z")
        @test completed["status"]=="passed"
        @test completed["kind"]==kind && completed["token"]=="test"
        @test all(completed[k]===v for (k,v) in result)
        @test result==original
    end
    paused=finish_command(Dict("paused"=>true,"cases"=>0),Dict("kind"=>"campaign","token"=>"pause"),"now")
    @test paused["status"]=="paused" && paused["cases"]==0
end
