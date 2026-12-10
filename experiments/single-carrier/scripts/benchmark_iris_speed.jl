using SingleCarrierReceivers, LinearAlgebra, Random, Statistics, SHA, TOML

module BeforeIrisSpeed
include(joinpath(@__DIR__,"..","provenance","baseline_before_iris_speed","src","SingleCarrierReceivers.jl"))
end
const Before=BeforeIrisSpeed.SingleCarrierReceivers
const After=SingleCarrierReceivers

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

function main()
    BLAS.set_num_threads(1)
    plan=After.prepare()
    oldplan=Before.prepare()
    payload=bitrand(MersenneTwister(4),payload_length(plan))
    frame=encode(plan,payload)
    h=repeat(ComplexF64[.92+.12im,.20-.08im,.07+.04im],1,plan.config.blocks)
    for s in 1:plan.config.blocks
        h[:,s].*=cis(.04*(s-1))*(1+.015*(s-1))
    end
    sim=simulate(plan,frame,h;snr_db=25,seed=10004)
    observation=After.prepare_observation(plan,sim.samples)
    oldobservation=Before.prepare_observation(oldplan,sim.samples)
    y=copy(observation.problem.y);C0=copy(observation.problem.C0)
    assert_same(oldobservation.problem.y,y,"observation.y")
    assert_same(oldobservation.problem.C0,C0,"observation.C0")
    repetitions=12
    report=Dict{String,Any}("scope"=>"one fixed synthetic 10200-bit frame; no BER curve",
        "reference"=>"provenance/baseline_before_iris_speed/src/",
        "protocol"=>"12 alternating paired warmed fresh decodes; preparation and compilation excluded; full traces included",
        "repetitions"=>repetitions,"julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "machine"=>Sys.MACHINE,"julia_threads"=>Threads.nthreads(),
        "host_scope"=>"shared workstation; unrelated user processes may affect absolute timings",
        "blas_threads"=>BLAS.get_num_threads(),"code_n"=>plan.code.n,
        "payload_bits"=>length(payload),"snr_db"=>25,
        "received_sha256"=>bytes2hex(sha256(reinterpret(UInt8,sim.samples))))
    graph=plan.iris_graph
    wide=After.IrisBPGraph(plan.parity_plan,Int64,Int64)
    report["prepared_graph"]=Dict("bit_index_type"=>string(eltype(graph.variables)),
        "edge_index_type"=>string(eltype(graph.variable_edges)),
        "bytes"=>Base.summarysize(graph),"int64_flat_bytes"=>Base.summarysize(wide),
        "edges"=>length(graph.variables),
        "ownership"=>"additional shared read-only incidence in FramePlan; excluded from decode allocation measurements")
    for (name,early_stop) in (("iris_default",true),("iris_three_refits",false))
        before=()->Before.decode_iris_bp(oldobservation;early_stop)
        after=()->After.decode_iris_bp(observation;early_stop)
        expected=before();actual=after()
        assert_same(expected,actual)
        actual.accepted && actual.payload==payload || error("IRIS did not recover the payload")
        # Warm the typed measurement wrappers too, before recording samples.
        measure(before);measure(after)
        oldsamples=NamedTuple[];newsamples=NamedTuple[]
        for repetition in 1:repetitions
            if isodd(repetition)
                old=measure(before);new=measure(after)
            else
                new=measure(after);old=measure(before)
            end
            assert_same(old.result,new.result)
            push!(oldsamples,Base.structdiff(old,(;result=nothing)))
            push!(newsamples,Base.structdiff(new,(;result=nothing)))
        end
        old=summarize(oldsamples);new=summarize(newsamples)
        report[name]=Dict("before"=>old,"after"=>new,
            "speedup"=>old["seconds"]/new["seconds"],"bitwise_equivalent"=>true,
            "before_seconds"=>[s.seconds for s in oldsamples],
            "after_seconds"=>[s.seconds for s in newsamples],
            "accepted"=>actual.accepted,"payload_errors"=>0,
            "decoder_calls"=>actual.audit.decoder_calls,
            "decoder_iterations"=>actual.audit.decoder_iterations,
            "feedback_updates"=>actual.audit.feedback_updates,
            "channel_fits"=>actual.audit.channel_fits,
            "channel_gradient_steps"=>actual.audit.channel_gradient_steps,
            "selected_round"=>actual.audit.selected_round,
            "message_initializations"=>actual.audit.message_initializations,
            "message_replacements"=>actual.audit.message_replacements)
        println(name,": ",round(1000old["seconds"];digits=3)," → ",
            round(1000new["seconds"];digits=3)," ms; speedup=",
            round(old["seconds"]/new["seconds"];digits=3),"; allocations=",
            old["allocations"]," → ",new["allocations"],"; bytes=",
            old["bytes"]," → ",new["bytes"],"; all outputs/traces identical")
        flush(stdout)
    end
    assert_same(observation.problem.y,y,"unchanged.y")
    assert_same(observation.problem.C0,C0,"unchanged.C0")
    output=joinpath(@__DIR__,"..","results","iris_speed.toml")
    open(output,"w") do io
        TOML.print(io,report;sorted=true)
    end
    println("Saved ",output)
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
