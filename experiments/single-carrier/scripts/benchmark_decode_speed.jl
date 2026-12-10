using SingleCarrierReceivers,LinearAlgebra,Random,Statistics,SHA,TOML

module SpeedReference
include(joinpath(@__DIR__,"..","provenance","baseline_before_decode_speed","src","SingleCarrierReceivers.jl"))
end
const BeforeDecodeSpeed=SpeedReference.SingleCarrierReceivers

module Comparison
include(joinpath(@__DIR__,"benchmark_allocations.jl"))
end

function sample_call(f::F) where F
    t=@timed f()
    (;seconds=t.time,bytes=t.bytes,allocations=Base.gc_alloc_count(t.gcstats),
      gc_seconds=t.gctime)
end

function paired_case(reference,optimized,payload;repetitions=8)
    expected=reference();actual=optimized()
    Comparison.verify_equivalence(expected,actual)
    isequal(expected.initial_taps,actual.initial_taps) || error("initial taps changed")
    for name in (:C,:b,:x,:steps)
        isequal(getproperty(expected.state,name),getproperty(actual.state,name)) ||
            error("final state changed in $name")
    end
    if actual.algorithm===:daria
        for name in fieldnames(typeof(actual.state.parity))
            isequal(getproperty(expected.state.parity,name),getproperty(actual.state.parity,name)) ||
                error("final parity state changed in $name")
        end
    else
        isequal(expected.trace.channel_records,actual.trace.channel_records) ||
            error("channel diagnostics changed")
    end
    count(actual.payload.!=payload)==0 || error("unexpected payload errors")
    before=NamedTuple[];after=NamedTuple[]
    sizehint!(before,repetitions);sizehint!(after,repetitions)
    for sample in 1:repetitions
        GC.gc()
        if isodd(sample)
            push!(before,sample_call(reference));push!(after,sample_call(optimized))
        else
            push!(after,sample_call(optimized));push!(before,sample_call(reference))
        end
    end
    summarize(values)=Dict("seconds"=>median(x.seconds for x in values),
        "minimum_seconds"=>minimum(x.seconds for x in values),
        "bytes"=>round(Int,median(x.bytes for x in values)),
        "allocations"=>round(Int,median(x.allocations for x in values)),
        "gc_seconds"=>median(x.gc_seconds for x in values))
    baseline=summarize(before);optimized=summarize(after)
    Dict("before"=>baseline,"after"=>optimized,
        "speedup"=>baseline["seconds"]/optimized["seconds"],
        "bitwise_equivalent"=>true,"accepted"=>actual.accepted,
        "payload_errors"=>0,"channel_solves"=>actual.audit.channel.linear_solves,
        "iterations"=>actual.algorithm===:daria ? actual.audit.outer_iterations :
            actual.audit.normalized_minsum_iterations,
        "before_seconds"=>[s.seconds for s in before],
        "after_seconds"=>[s.seconds for s in after])
end

function main()
    BLAS.set_num_threads(1)
    plan=prepare();reference_plan=BeforeDecodeSpeed.prepare()
    payload=bitrand(MersenneTwister(4),payload_length(plan))
    frame=encode(plan,payload)
    reference_frame=BeforeDecodeSpeed.encode(reference_plan,payload)
    frame.samples==reference_frame.samples || error("transmitter mismatch")
    h=repeat(ComplexF64[.92+.12im,.20-.08im,.07+.04im],1,plan.config.blocks)
    for s in 1:plan.config.blocks
        h[:,s].*=cis(.04*(s-1))*(1+.015*(s-1))
    end
    sim=simulate(plan,frame,h;snr_db=25,seed=10004)
    observation=prepare_observation(plan,sim.samples)
    reference_observation=BeforeDecodeSpeed.prepare_observation(reference_plan,sim.samples)
    report=Dict{String,Any}("julia_version"=>string(VERSION),
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "cpu"=>Sys.CPU_NAME,"machine"=>Sys.MACHINE,"repetitions"=>8,
        "reference"=>"source immediately before decode-speed work",
        "protocol"=>"median warmed fresh decode; fixed frame plan; alternating order; setup and compilation excluded",
        "code_n"=>plan.code.n,"payload_bits"=>length(payload),"snr_db"=>25,
        "received_sha256"=>bytes2hex(sha256(reinterpret(UInt8,sim.samples))))
    cases=[
        ("daria_default",()->BeforeDecodeSpeed.decode_daria(reference_observation),()->decode_daria(observation)),
        ("rebecca_default",()->BeforeDecodeSpeed.decode_rebecca_fast_full(reference_observation),()->decode_rebecca_fast_full(observation)),
        ("daria_50_updates",()->BeforeDecodeSpeed.decode_daria(reference_observation;iterations=50,early_stop=false),
                            ()->decode_daria(observation;iterations=50,early_stop=false)),
        ("rebecca_3_plus_3",()->BeforeDecodeSpeed.decode_rebecca_fast_full(reference_observation;early_stop=false),
                             ()->decode_rebecca_fast_full(observation;early_stop=false))]
    for (name,reference,optimized) in cases
        result=paired_case(reference,optimized,payload)
        report[name]=result
        println(name,": ",round(1000*result["before"]["seconds"];digits=2),
            " → ",round(1000*result["after"]["seconds"];digits=2)," ms; ",
            round(result["speedup"];digits=2),"×; bitwise equivalent")
        flush(stdout)
    end
    open(joinpath(@__DIR__,"..","results","decode_speed.toml"),"w") do io
        TOML.print(io,report;sorted=true)
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
