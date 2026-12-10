using SingleCarrierReceivers, LinearAlgebra, Random, Statistics, SHA, TOML

function main()
    BLAS.set_num_threads(1)
    plan=prepare()
    payload=bitrand(MersenneTwister(4),payload_length(plan))
    frame=encode(plan,payload)
    h=repeat(ComplexF64[.92+.12im,.20-.08im,.07+.04im],1,plan.config.blocks)
    for s in 1:plan.config.blocks
        h[:,s].*=cis(.04*(s-1))*(1+.015*(s-1))
    end
    sim=simulate(plan,frame,h;snr_db=25,seed=10004)
    observation=prepare_observation(plan,sim.samples)
    before_y=copy(observation.problem.y);before_C0=copy(observation.problem.C0)
    report=Dict{String,Any}("scope"=>"single fixed synthetic frame; no BER curve",
        "protocol"=>"six warmed fresh decodes per case; preparation and compilation excluded; full traces included",
        "julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "code_n"=>plan.code.n,"payload_bits"=>length(payload),"snr_db"=>25,
        "received_sha256"=>bytes2hex(sha256(reinterpret(UInt8,sim.samples))))
    for (name,early_stop) in (("iris_default",true),("iris_three_refits",false))
        reference=decode_iris_bp(observation;early_stop)
        reference.accepted && reference.payload==payload || error("IRIS smoke did not recover payload")
        times=Float64[];bytes=Int[];allocations=Int[]
        for _ in 1:6
            GC.gc()
            sample=@timed decode_iris_bp(observation;early_stop)
            result=sample.value
            isequal(result.bits,reference.bits) && isequal(result.channel_normalized,reference.channel_normalized) &&
                isequal(result.audit,reference.audit) || error("IRIS decode is not deterministic")
            result.trace.rounds==reference.trace.rounds || error("IRIS round trace changed")
            push!(times,sample.time);push!(bytes,sample.bytes)
            push!(allocations,Base.gc_alloc_count(sample.gcstats))
        end
        audit=reference.audit
        audit.decoder_calls<=4 && audit.decoder_iterations<=32 || error("IRIS BP budget exceeded")
        audit.message_initializations==1 && audit.message_replacements==audit.feedback_updates ||
            error("IRIS persistence changed")
        !early_stop && audit.feedback_updates!=3 && error("IRIS forced refits were skipped")
        report[name]=Dict("seconds"=>median(times),"seconds_samples"=>times,
            "bytes"=>round(Int,median(bytes)),"allocations"=>round(Int,median(allocations)),
            "accepted"=>reference.accepted,"payload_errors"=>0,
            "decoder_calls"=>audit.decoder_calls,"decoder_iterations"=>audit.decoder_iterations,
            "feedback_updates"=>audit.feedback_updates,"channel_fits"=>audit.channel_fits,
            "channel_gradient_steps"=>audit.channel_gradient_steps,"selected_round"=>audit.selected_round,
            "message_initializations"=>audit.message_initializations,"message_replacements"=>audit.message_replacements)
        println(name,": ",round(1000median(times);digits=2)," ms; BP iterations=",audit.decoder_iterations,
            "; channel fits=",audit.channel_fits,"; selected round=",audit.selected_round,"; payload errors=0")
        flush(stdout)
    end
    observation.problem.y==before_y && observation.problem.C0==before_C0 || error("IRIS modified observation")
    open(joinpath(@__DIR__,"..","results","iris_benchmark.toml"),"w") do io
        TOML.print(io,report;sorted=true)
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
