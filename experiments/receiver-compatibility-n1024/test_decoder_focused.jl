using Test, TOML, SHA, Dates
const ADAPTER_SHA=bytes2hex(sha256(read(joinpath(@__DIR__,"decoder_adapter.jl"))))
badsyntax(x)=x isa Expr && (x.head in (:error,:incomplete) || any(badsyntax,x.args))
for file in filter(f->endswith(f,".jl"),readdir(@__DIR__;join=true))
    @test !badsyntax(Meta.parseall(read(file,String);filename=file))
end
include("decoder_adapter.jl")
using .CompatibleDecoders
const CD=CompatibleDecoders

function focused()
    schedule=Dict("rho"=>[3.0,3.0],"gamma"=>[1.0,1.0],"tau"=>1.0)
    checks=vcat([[1] for _ in 1:3],[collect(2:5) for _ in 1:3])
    ctx=(llr=[.5,-.2,.7,-.4,.3],check_vars=checks,fixed=falses(5),fixed_bits=falses(5),
         cache=Dict{Symbol,Any}(),decoder_schedule=schedule,
         decoder_options=(iterations=2,early_stop_on_accepted=false))
    @test CD.verify_source_files()
    @testset "two-update mixed-degree inference and fixed pilots" begin
        for id in ("factorial-111","parity-admm")
            base=CD.decode_variant(id,ctx)
            fast=CD.decode_variant(id,ctx;optimized=true)
            @test base.word==fast.word
            @test base.soft≈fast.soft atol=1e-12 rtol=1e-12
            @test base.iterations==2
            @test base.soft[1]==0.0
            mask=falses(5);mask[2]=true
            bits=falses(5);bits[2]=true
            pinned=merge(ctx,(fixed=mask,fixed_bits=bits))
            hard=CD.decode_variant(id,pinned;optimized=true)
            @test hard.word[2]
            @test hard.soft[2]==1.0
        end
    end
    @testset "in-place graph edits invalidate cached plans" begin
        before=CD.prepare_variant!("factorial-111",ctx;optimized=true)
        checks[4][4]=1
        changed=CD.prepare_variant!("factorial-111",ctx;optimized=true)
        @test before.key!=changed.key
        @test changed.plans.factorial.edge_bits[7]==1
        @test before.plans.factorial.edge_bits[7]==5
        checks[4][4]=5
        @test CD.prepare_variant!("factorial-111",ctx;optimized=true).key==before.key
    end
    open(joinpath(@__DIR__,"decoder_focused_validation.toml"),"w") do io
        TOML.print(io,Dict("schema_version"=>1,"status"=>"pass","correctness_only"=>true,
            "scope"=>"two updates; mixed check degrees1/4; factorial111 and parityADMM; fixed pilots; mutable graph cache",
            "full_schedule_validated"=>false,"canonical_fixture_validated"=>false,
            "adapter_sha256"=>ADAPTER_SHA,"julia_version"=>string(VERSION),"created_utc"=>string(now(UTC)));sorted=true)
    end
    println("DECODER_FOCUSED_PASS");flush(stdout)
end
Base.invokelatest(focused)
