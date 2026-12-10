module IrisNativeBPTests
using Test, Random, SingleCarrierReceivers
const SC=SingleCarrierReceivers

# Execute the exact BP definitions from the hash-verified frozen IRIS source.
# Its original modulation/code interfaces can use the existing read-only graph.
module Native
import SingleCarrierReceivers
const RC=SingleCarrierReceivers.RC
const Modulation=RC.Modulation
const _Code=RC._Code
const _LLR_CLIP=20.0
const _BP_ALPHA=.8
const _apply_inner_clamps! = RC._apply_inner_clamps!
const source=joinpath(@__DIR__,"..","vendor","iris","reference","common.jl")
const original=read(source,String)
function section(first_marker,last_marker)
    left=first(findfirst(first_marker,original))
    right=first(findnext(last_marker,original,left))
    original[left:prevind(original,right)]
end
include_string(@__MODULE__,section("mutable struct _BPScratch\n","\nfunction Modulations.init"),source)
include_string(@__MODULE__,section("function _bp_check_normalized_min_sum!", "function _syndrome_weight"),source)
end

@testset "IRIS persistent BP is exact frozen native BP" begin
    rng=MersenneTwister(542)
    for n in (512,10200)
        plan=prepare(n==512 ? SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8) : SCConfig())
        modem=deepcopy(plan.modem)
        modem.bp_iterations=8
        modem.bp_scratch=nothing
        ours=SC.IrisBPState(plan)
        for round in 0:3
            metrics=clamp.(25randn(rng,n),-20,20)
            expected=round==0 ? Native._bp_decode(modem,plan.code,metrics) :
                Native._bp_decode_continue(modem,plan.code,metrics)
            actual=SC._iris_bp_pass!(ours,plan,metrics;continuation=round>0)
            bp=modem.bp_scratch
            @test isequal(actual.lpost_metric,expected.lpost_metric)
            @test actual.syndrome==expected.syndrome
            @test actual.iterations==expected.iterations
            @test actual.valid==expected.valid
            @test isequal(ours.lch,bp.lch)
            @test isequal(ours.lpost,bp.lpost)
            @test ours.bits==bp.bits
            @test all(isequal(ours.q[i],bp.q[i]) for i in eachindex(bp.q))
            @test all(isequal(ours.r[i],bp.r[i]) for i in eachindex(bp.r))
            @test isequal(actual.extrinsic,actual.posterior-actual.applied)
        end
        @test ours.rebases==3
        # Native IRIS allows check messages and known posteriors beyond ±20.
        payload=bitrand(rng,payload_length(plan))
        frame=encode(plan,payload)
        metrics=200.0 .* (2 .* Float64.(frame.codeword) .-1)
        actual=SC._iris_bp_pass!(ours,plan,metrics)
        expected=Native._bp_decode(modem,plan.code,metrics)
        @test isequal(actual.lpost_metric,expected.lpost_metric)
        @test maximum(abs,ours.r.data)>20
        @test any(abs(ours.lpost[bit])>20 for bit in findall(plan.fixed))
        @test actual.iterations==1 && actual.syndrome==0
        uninitialized=SC.IrisBPState(plan)
        @test_throws ArgumentError SC._iris_bp_pass!(uninitialized,plan,zeros(n);continuation=true)
        @test_throws ArgumentError SC._iris_bp_pass!(uninitialized,plan,fill(NaN,n))
        @test_throws DimensionMismatch SC._iris_bp_pass!(uninitialized,plan,zeros(n-1))
    end
end
end
