using SingleCarrierReceivers
using LinearAlgebra
using Random
using Statistics
using SHA
using TOML

const SC=SingleCarrierReceivers

# The pre-optimization adapter calls the unchanged generic vendor methods.
module BaselineReceivers
import SingleCarrierReceivers
const SC=SingleCarrierReceivers
for name in (:RC,:PE,:S2,:JT,:JR,:JC,:Parity,:FramePlan,:Observation,
             :DARIA_ITERATIONS,:KKT_TOLERANCE,:ROBUST_CONFIG,
             :EXTRINSIC_LLR_CLIP,:FIRST_SWEEPS,:SECOND_SWEEPS,:NMS_ALPHA,
             :payload_length,:prepare_observation)
    @eval const $name=getfield(SC,$(QuoteNode(name)))
end
include(joinpath(@__DIR__,"..","provenance","baseline_before_allocations","receivers.jl"))
end

function verify_equivalence(reference,optimized)
    for name in (:bits,:payload,:channel,:channel_normalized,:decision_values,
                 :posterior_llrs,:soft_bits,:accepted,:numerical_valid,:syndrome,
                 :crc_valid,:known_bits_valid,:audit)
        isequal(getproperty(reference,name),getproperty(optimized,name)) ||
            error("reference mismatch in $name")
    end
    if optimized.algorithm===:daria
        isequal(reference.trace.trace,optimized.trace.trace) || error("DARIA trace changed")
        isequal(reference.trace.hard_word_history,optimized.trace.hard_word_history) ||
            error("DARIA decisions changed")
    else
        for name in (:steps,:channel_likelihoods,:channel_states,:feedback,
                     :retained_before,:retained_after)
            isequal(getproperty(reference.trace,name),getproperty(optimized.trace,name)) ||
                error("REBECCA trace changed in $name")
        end
        for name in fieldnames(typeof(optimized.trace.messages))
            isequal(getproperty(reference.trace.messages,name),getproperty(optimized.trace.messages,name)) ||
                error("REBECCA messages changed in $name")
        end
    end
    true
end

function measure_call(f)
    measured=@timed f()
    (;bytes=measured.bytes,seconds=measured.time,gc_seconds=measured.gctime,
      allocations=Base.gc_alloc_count(measured.gcstats))
end

function benchmark_case(reference,optimized,repetitions,payload)
    expected=reference() # warm both methods, outside measurement
    actual=optimized()
    verify_equivalence(expected,actual)
    reference_samples=NamedTuple[];optimized_samples=NamedTuple[]
    for repetition in 1:repetitions
        GC.gc()
        if isodd(repetition)
            push!(reference_samples,measure_call(reference))
            push!(optimized_samples,measure_call(optimized))
        else
            push!(optimized_samples,measure_call(optimized))
            push!(reference_samples,measure_call(reference))
        end
    end
    summarize(samples)=Dict("bytes"=>round(Int,median(s.bytes for s in samples)),
        "allocations"=>round(Int,median(s.allocations for s in samples)),
        "seconds"=>median(s.seconds for s in samples),
        "gc_seconds"=>median(s.gc_seconds for s in samples))
    before=summarize(reference_samples);after=summarize(optimized_samples)
    work=actual.algorithm===:daria ?
        Dict("outer_iterations"=>actual.audit.outer_iterations) :
        Dict("message_iterations"=>actual.audit.normalized_minsum_iterations)
    Dict("reference"=>before,"optimized"=>after,"work"=>work,
         "channel_solves"=>actual.audit.channel.linear_solves,
         "accepted"=>actual.accepted,
         "payload_errors"=>count(actual.payload.!=payload),
         "heap_bytes_reduction_fraction"=>1-after["bytes"]/before["bytes"],
         "bitwise_equivalent"=>true)
end

function main()
    BLAS.set_num_threads(1)
    repetitions=6
    plan=prepare()
    frame=encode(plan,bitrand(MersenneTwister(4),payload_length(plan)))
    taps=ComplexF64[.92+.12im,.20-.08im,.07+.04im]
    channel=repeat(taps,1,plan.config.blocks)
    for block in 1:plan.config.blocks
        channel[:,block].*=cis(.04*(block-1))*(1+.015*(block-1))
    end
    sim=simulate(plan,frame,channel;snr_db=25,seed=10004)
    observation=prepare_observation(plan,sim.samples)
    report=Dict{String,Any}("julia_version"=>string(VERSION),
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "repetitions"=>repetitions,"summary"=>"median warmed fresh decode; fixed frame plan, setup and compilation excluded",
        "code_n"=>plan.code.n,"payload_bits"=>payload_length(plan),"snr_db"=>25,
        "input_sha256"=>bytes2hex(sha256(reinterpret(UInt8,sim.samples))))
    for (name,reference,optimized) in [
        ("daria_default",()->BaselineReceivers.decode_daria(observation),()->decode_daria(observation)),
        ("rebecca_default",()->BaselineReceivers.decode_rebecca_fast_full(observation),()->decode_rebecca_fast_full(observation)),
        ("daria_50_updates",()->BaselineReceivers.decode_daria(observation;iterations=50,early_stop=false),
                            ()->decode_daria(observation;iterations=50,early_stop=false)),
        ("rebecca_3_plus_3",()->BaselineReceivers.decode_rebecca_fast_full(observation;early_stop=false),
                             ()->decode_rebecca_fast_full(observation;early_stop=false))]
        result=benchmark_case(reference,optimized,repetitions,frame.payload)
        report[name]=result
        println(name,": ",result["reference"]["bytes"]," → ",result["optimized"]["bytes"],
            " bytes; ",round(100*result["heap_bytes_reduction_fraction"];digits=1),
            "% less; bitwise equivalent")
        flush(stdout)
    end
    mkpath(joinpath(@__DIR__,"..","results"))
    open(joinpath(@__DIR__,"..","results","allocations.toml"),"w") do io
        TOML.print(io,report;sorted=true)
    end
end

abspath(PROGRAM_FILE)==(@__FILE__) && main()
