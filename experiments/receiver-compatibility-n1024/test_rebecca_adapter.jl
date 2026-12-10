using Test
include(joinpath(@__DIR__,"rebecca_adapter.jl"))
using .CompatibleRebecca

@testset "Reusable waveform guard preserves checking and cleans failure paths" begin
    guard=GuardWorkspace()
    waveform=ComplexF64[1+2im,3-4im]
    @test guarded_call!(() -> :ok,guard,waveform)===:ok
    buffer=guard.buffer
    @test all(iszero,buffer)
    @test verify_guard_workspace!(guard)
    @test guarded_call!(() -> sum(waveform),guard,waveform)==4-2im
    @test guard.buffer===buffer
    @test verify_guard_workspace!(guard)
    @test_throws ErrorException guarded_call!(() -> error("receiver failed"),guard,waveform)
    @test verify_guard_workspace!(guard)
    @test_throws ErrorException guarded_call!(() -> (waveform[1]=0),guard,waveform)
    @test verify_guard_workspace!(guard)
    longer=zeros(ComplexF64,3)
    @test guarded_call!(() -> :resized,guard,longer)===:resized
    @test length(guard.buffer)==3
    @test verify_guard_workspace!(guard)
end

noop_guard_operation()=nothing
@testset "Warmed guard removes a full waveform allocation" begin
    guard=GuardWorkspace()
    waveform=zeros(ComplexF64,65536)
    guarded_call!(noop_guard_operation,guard,waveform)
    guarded_call!(noop_guard_operation,guard,waveform)
    @allocated guarded_call!(noop_guard_operation,guard,waveform)
    reuse_bytes=@allocated guarded_call!(noop_guard_operation,guard,waveform)
    copy_bytes=@allocated copy(waveform)
    @test reuse_bytes < copy_bytes
    @test copy_bytes-reuse_bytes >= sizeof(waveform)-1024
    @test verify_guard_workspace!(guard)
end

@testset "All named full-receiver variants retain source artifacts" begin
    @test length(available_variants())==14
    for id in available_variants()
        @test isfile(CompatibleRebecca.source_path(id))
    end
end

"""Call from the common fixture integration test after its modules are loaded.

Checks successful outputs, not just return types: both directions reuse the
same scrubbed plan and must agree in decoded bits, channel estimates, LLRs,
status, iteration counts and channel objective diagnostics.
"""
function test_rebecca_fixture(context; variants=(:rebecca_point_nms2pass,:rebecca_fast_full))
    @testset "REBECCA complete-boundary optimized equivalence" begin
        for id in variants
            println("REBECCA equivalence: warming ",id);flush(stdout)
            # Compile both public boundaries before asserting equality; deadline
            # behavior during a cold Julia compilation is not a solver change.
            decode_variant(id,context;optimized=false)
            decode_variant(id,context;optimized=true)
            println("REBECCA equivalence: comparing ",id);flush(stdout)
            original=decode_variant(id,context;optimized=false)
            optimized=decode_variant(id,context;optimized=true)
            repeated=decode_variant(id,context;optimized=true)
            @test original.word==optimized.word==repeated.word
            @test original.payload==optimized.payload==repeated.payload
            @test original.syndrome==optimized.syndrome==repeated.syndrome
            @test original.numerical_status==optimized.numerical_status==repeated.numerical_status
            @test original.iterations_run==optimized.iterations_run==repeated.iterations_run
            for field in (:posterior,:channel_mean,:channel_llr)
                if hasproperty(original.raw_result,field)
                    @test getproperty(original.raw_result,field)==getproperty(optimized.raw_result,field)
                    @test getproperty(optimized.raw_result,field)==getproperty(repeated.raw_result,field)
                end
            end
            @test verify_guard_workspace!(CompatibleRebecca.state(context).guards[id])
            @test isempty(context.modules.candidate.dynamic_scrub_issues(context.plan))
        end
    end
end
