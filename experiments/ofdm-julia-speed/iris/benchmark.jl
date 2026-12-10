using LinearAlgebra, Statistics, SHA, TOML
include("ReceiverOverlay.jl")
using .IRISOFDMJuliaSpeed, .IRISOFDMReceiverOverlay
include("fixtures.jl")
include("receiver_fixture.jl")
function sample(f)
    s=@timed f()
    (;seconds=s.time,bytes=s.bytes,allocations=Base.gc_alloc_count(s.gcstats),value=s.value)
end
function paired(name,before,after;repetitions=12)
    reference=before();actual=after()
    isequal(reference,actual) || error("$name changed native output")
    old=NamedTuple[];new=NamedTuple[]
    for pair in 1:repetitions
        GC.gc()
        if isodd(pair)
            a=sample(before);b=sample(after)
        else
            b=sample(after);a=sample(before)
        end
        isequal(a.value,reference) && isequal(b.value,reference) || error("$name output is not exact and deterministic")
        push!(old,(;a.seconds,a.bytes,a.allocations));push!(new,(;b.seconds,b.bytes,b.allocations))
    end
    oldtime=median(s.seconds for s in old);newtime=median(s.seconds for s in new)
    println(name,": ",round(1000oldtime;digits=3)," → ",round(1000newtime;digits=3)," ms; speedup=",round(oldtime/newtime;digits=3))
    flush(stdout)
    (Dict("native_seconds"=>oldtime,"optimized_seconds"=>newtime,"speedup"=>oldtime/newtime,
        "native_bytes"=>round(Int,median(s.bytes for s in old)),"optimized_bytes"=>round(Int,median(s.bytes for s in new)),
        "native_allocations"=>round(Int,median(s.allocations for s in old)),"optimized_allocations"=>round(Int,median(s.allocations for s in new)),
        "native_seconds_samples"=>[s.seconds for s in old],"optimized_seconds_samples"=>[s.seconds for s in new],
        "paired_repetitions"=>repetitions,"outputs_bitwise_equal"=>true),actual)
end
function main()
    BLAS.set_num_threads(1)
    report=Dict{String,Any}("julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "protocol"=>"12 alternating warmed pairs; GC before each pair; compilation and code/layout preparation excluded; complete returned traces included",
        "scope"=>"synthetic OFDM ICI kernel and complete synchronized carrier-domain candidate tests; no BER curve or replay throughput claim",
        "native_source_sha256"=>IRISOFDMJuliaSpeed.SOURCE_SHA256,
        "bp_implementation"=>"native IRIS BP unchanged, including cold-start/continuation rules")
    f=iris_fixture(n=1024,blocks=5)
    oldmetrics=()->Native._ofdm_bp_feedback_ici_channel_metrics(f.m,f.code,f.problems,f.responses,f.softs)
    newmetrics=()->channel_metrics!(zeros(f.code.n),falses(f.code.n),f.m,f.code,f.kernels,f.responses,f.softs)
    report["likelihood_5_symbols"],_=paired("likelihood_5_symbols",oldmetrics,newmetrics)
    parameters=Native._ofdm_bp_feedback_ici_parameters()
    oldfit=()->Native._ofdm_bp_feedback_ici_crossfit(f.problems[1],f.responses[1],f.softs[1];data_weight_cap=.5,parameters)
    newfit=()->crossfit!(f.kernels[1],f.responses[1],f.softs[1];data_weight_cap=.5,parameters)
    report["three_fold_fit_1_symbol"],_=paired("three_fold_fit_1_symbol",oldfit,newfit)
    for likelihood in (:legacy,:pilot_variance),(case_name,noise) in (("candidate_round0_accept",.03),("candidate_three_refits",1.0))
        name=string(case_name,"_",likelihood)
        fixture=receiver_fixture(full=true,noise=noise,likelihood=likelihood)
        oldmodem=deepcopy(fixture.m);newmodem=deepcopy(fixture.m)
        before=()->candidate(oldmodem,fixture.code,fixture.layouts,fixture.observations;payload_nbits=length(fixture.payload))
        after=()->candidate(newmodem,fixture.code,fixture.layouts,fixture.observations;optimize=true,payload_nbits=length(fixture.payload))
        entry,actual=paired(name,before,after)
        expected_messages=oldmodem.bp_scratch;actual_messages=newmodem.bp_scratch
        all(isequal(getproperty(expected_messages,field),getproperty(actual_messages,field)) for field in fieldnames(typeof(expected_messages))) || error("native BP message state changed")
        entry["code_n"]=fixture.code.n;entry["payload_bits"]=length(fixture.payload)
        entry["likelihood"]=string(likelihood)
        entry["input_sha256"]=fixture.input_hash;entry["decoder_calls"]=actual.decoder_calls
        entry["decoder_iterations"]=actual.decoder_iterations;entry["feedback_updates"]=length(actual.rounds)-1
        entry["channel_fits"]=(length(actual.rounds)-1)*length(fixture.layouts)*3
        entry["accepted_gradient_steps"]=sum(t.accepted_steps for r in actual.rounds[2:end] for block in r.fit_traces for t in block;init=0)
        entry["selected_round"]=actual.selected_round
        selected=only(filter(r->r.round==actual.selected_round,actual.rounds))
        entry["strict"]=selected.strict;entry["selected_syndrome"]=selected.syndrome
        decoded=Runtime._payload_from_metrics(fixture.m,fixture.code,actual.selected_lpost_metric)
        entry["payload_errors"]=count(i->decoded[i]!=fixture.payload[i],eachindex(fixture.payload))
        case_name=="candidate_round0_accept" && !selected.strict && error("round-zero fixture did not accept")
        case_name=="candidate_three_refits" && actual.decoder_calls!=4 && error("feedback fixture skipped native refits")
        report[name]=entry
    end
    open(joinpath(@__DIR__,"results","benchmark.toml"),"w") do io
        TOML.print(io,report;sorted=true)
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
