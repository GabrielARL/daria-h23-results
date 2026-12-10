using Test, TOML
include("fixtures.jl")
include("decoder_adapter.jl")
using .CompatibleN1024Fixtures, .CompatibleDecoders

function integration(runtime)
    fixture=authenticated_fixture(runtime)
    context=decoder_context(fixture)
    initial_digest=input_digest(context)
    ids=isempty(ARGS) ? ["factorial-111","smooth-product-1110","smooth-exact-1111",
        "smooth-metric-NN","predictor-corrector","parity-admm","terminal-nms8",
        "affine-hard","affine-nms"] : ARGS
    records=Dict{String,Any}[]
    for id in ids
        println("DECODER_FIXTURE_START ",id); flush(stdout)
        # Registered ADMM64/.6 is sufficient for the integration gate; shared
        # context LLR and accept_word callback remain identical to other methods.
        ctx=merge(context,(decoder_options=(iterations=64,rho=3.0,alpha=0.6),))
        base=decode_variant(id,ctx)
        fast=decode_variant(id,ctx;optimized=true)
        @test base.word==fast.word
        @test base.syndrome==fast.syndrome
        @test base.fixed_bits_valid && fast.fixed_bits_valid
        @test input_digest(context)==initial_digest
        if base.soft!==nothing
            @test base.soft≈fast.soft atol=1e-10 rtol=1e-10
        end
        before=@timed decode_variant(id,ctx)
        after=@timed decode_variant(id,ctx;optimized=true)
        score=score_word(fixture,context,fast.word)
        push!(records,Dict("variant_id"=>id,"reference_seconds"=>before.time,
            "optimized_seconds"=>after.time,"reference_bytes"=>before.bytes,
            "optimized_bytes"=>after.bytes,"equal_word"=>true,
            "syndrome"=>score.syndrome,"known_bits_valid"=>score.known_bits_valid,
            "payload_errors"=>score.payload_errors,"payload_bits"=>score.payload_bits,
            "crc_valid"=>score.crc_valid))
        println("DECODER_FIXTURE_PASS ",id); flush(stdout)
    end
    record=Dict("schema_version"=>1,"case_id"=>context.case_id,
        "input_sha256"=>initial_digest,"scope"=>"terminal decoder only, common clipped LLR",
        "records"=>records)
    open(joinpath(@__DIR__,"decoder_fixture_validation.toml"),"w") do io
        TOML.print(io,record;sorted=true)
    end
    println("DECODER_FIXTURE_ALL_PASS ",length(records))
end

runtime=load_runtime()
Base.invokelatest(integration,runtime)
