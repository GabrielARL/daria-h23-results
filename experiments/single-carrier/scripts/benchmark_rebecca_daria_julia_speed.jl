using SingleCarrierReceivers, LinearAlgebra, Random, Statistics, SHA, TOML

module BeforeRebeccaDariaJulia
include(joinpath(@__DIR__,"..","provenance","baseline_before_rebecca_daria_julia_speed","src","SingleCarrierReceivers.jl"))
end
const BeforeRD=BeforeRebeccaDariaJulia.SingleCarrierReceivers
const AfterRD=SingleCarrierReceivers

# Compare every saved numerical value, including the raw message state and
# unselected rounds. The reference has its own module-local state types.
function assert_same(a,b,path="result")
    if a isa AbstractArray && b isa AbstractArray
        axes(a)==axes(b) || error("shape differs at $path")
        if eltype(a)<:Number && eltype(b)<:Number
            isequal(a,b) || error("values differ at $path")
        else
            for i in eachindex(a,b)
                assert_same(a[i],b[i],"$path[$i]")
            end
        end
    elseif a isa NamedTuple && b isa NamedTuple
        keys(a)==keys(b) || error("fields differ at $path")
        for key in keys(a)
            assert_same(a[key],b[key],"$path.$key")
        end
    elseif a isa Tuple && b isa Tuple
        length(a)==length(b) || error("length differs at $path")
        for i in eachindex(a,b)
            assert_same(a[i],b[i],"$path[$i]")
        end
    elseif a isa Union{Number,Symbol,AbstractString,Nothing,Missing}
        isequal(a,b) || error("value differs at $path")
    else
        fieldnames(typeof(a))==fieldnames(typeof(b)) || error("state fields differ at $path")
        for key in fieldnames(typeof(a))
            assert_same(getfield(a,key),getfield(b,key),"$path.$key")
        end
    end
    nothing
end

function measure(f::F) where F
    GC.gc()
    sample=@timed f()
    (;result=sample.value,seconds=sample.time,bytes=sample.bytes,
      allocations=Base.gc_alloc_count(sample.gcstats),gc_seconds=sample.gctime)
end

function summarize(samples)
    Dict("seconds"=>median(s.seconds for s in samples),
        "minimum_seconds"=>minimum(s.seconds for s in samples),
        "bytes"=>round(Int,median(s.bytes for s in samples)),
        "allocations"=>round(Int,median(s.allocations for s in samples)),
        "gc_seconds"=>median(s.gc_seconds for s in samples))
end

function paired_case(reference::F,optimized::G,payload;repetitions=12) where {F,G}
    expected=reference();actual=optimized()
    assert_same(expected,actual)
    actual.accepted && actual.payload==payload || error("receiver did not recover payload")
    measure(reference);measure(optimized)
    before=NamedTuple[];after=NamedTuple[]
    for repetition in 1:repetitions
        if isodd(repetition)
            old=measure(reference);new=measure(optimized)
        else
            new=measure(optimized);old=measure(reference)
        end
        assert_same(old.result,new.result)
        push!(before,Base.structdiff(old,(;result=nothing)))
        push!(after,Base.structdiff(new,(;result=nothing)))
    end
    old=summarize(before);new=summarize(after)
    audit=actual.audit
    iterations=actual.algorithm===:daria ? audit.outer_iterations : audit.normalized_minsum_iterations
    Dict("before"=>old,"after"=>new,"speedup"=>old["seconds"]/new["seconds"],
        "before_seconds"=>[s.seconds for s in before],"after_seconds"=>[s.seconds for s in after],
        "bitwise_equivalent"=>true,"accepted"=>actual.accepted,"payload_errors"=>0,
        "channel_solves"=>audit.channel.linear_solves,"iterations"=>iterations,
        "parity_updates"=>audit.parity_updates,"parity_projections"=>audit.parity_projections,
        "message_initializations"=>audit.message_initializations,
        "message_replacements"=>audit.message_replacements)
end

function main()
    BLAS.set_num_threads(1)
    plan=AfterRD.prepare();oldplan=BeforeRD.prepare()
    payload=bitrand(MersenneTwister(4),AfterRD.payload_length(plan))
    frame=AfterRD.encode(plan,payload)
    oldframe=BeforeRD.encode(oldplan,payload)
    assert_same(frame.samples,oldframe.samples,"transmitted")
    h=repeat(ComplexF64[.92+.12im,.20-.08im,.07+.04im],1,plan.config.blocks)
    for s in 1:plan.config.blocks
        h[:,s].*=cis(.04*(s-1))*(1+.015*(s-1))
    end
    sim=AfterRD.simulate(plan,frame,h;snr_db=25,seed=10004)
    observation=AfterRD.prepare_observation(plan,sim.samples)
    oldobservation=BeforeRD.prepare_observation(oldplan,sim.samples)
    y=copy(observation.problem.y);C0=copy(observation.problem.C0)
    assert_same(oldobservation.problem.y,y,"observation.y")
    assert_same(oldobservation.problem.C0,C0,"observation.C0")
    report=Dict{String,Any}("scope"=>"one fixed synthetic 10200-bit frame; no BER curve",
        "reference"=>"provenance/baseline_before_rebecca_daria_julia_speed/src/",
        "protocol"=>"12 alternating paired warmed fresh decodes; preparation and compilation excluded; full traces included",
        "repetitions"=>12,"julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "machine"=>Sys.MACHINE,"julia_threads"=>Threads.nthreads(),
        "host_scope"=>"shared workstation; unrelated user processes may affect absolute timings",
        "blas_threads"=>BLAS.get_num_threads(),"code_n"=>plan.code.n,
        "payload_bits"=>length(payload),"snr_db"=>25,
        "received_sha256"=>bytes2hex(sha256(reinterpret(UInt8,sim.samples))))
    cases=[
        ("daria_default",()->BeforeRD.decode_daria(oldobservation),()->AfterRD.decode_daria(observation)),
        ("rebecca_default",()->BeforeRD.decode_rebecca_fast_full(oldobservation),()->AfterRD.decode_rebecca_fast_full(observation)),
        ("daria_50_updates",()->BeforeRD.decode_daria(oldobservation;iterations=50,early_stop=false),
            ()->AfterRD.decode_daria(observation;iterations=50,early_stop=false)),
        ("rebecca_3_plus_3",()->BeforeRD.decode_rebecca_fast_full(oldobservation;early_stop=false),
            ()->AfterRD.decode_rebecca_fast_full(observation;early_stop=false))]
    for (name,reference,optimized) in cases
        result=paired_case(reference,optimized,payload)
        report[name]=result
        println(name,": ",round(1000result["before"]["seconds"];digits=3)," → ",
            round(1000result["after"]["seconds"];digits=3)," ms; speedup=",
            round(result["speedup"];digits=3),"; allocations=",
            result["before"]["allocations"]," → ",result["after"]["allocations"],
            "; bytes=",result["before"]["bytes"]," → ",result["after"]["bytes"],
            "; all outputs/traces identical")
        flush(stdout)
    end
    assert_same(observation.problem.y,y,"unchanged.y")
    assert_same(observation.problem.C0,C0,"unchanged.C0")
    output=joinpath(@__DIR__,"..","results","rebecca_daria_julia_speed.toml")
    open(output,"w") do io
        TOML.print(io,report;sorted=true)
    end
    println("Saved ",output)
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
