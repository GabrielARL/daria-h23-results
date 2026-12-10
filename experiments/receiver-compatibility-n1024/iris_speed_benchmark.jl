using LinearAlgebra, Statistics, SHA, TOML
import JadeJcade
include("iris_adapter.jl")
include("iris_speed_receiver_fixture.jl")
BLAS.set_num_threads(1)

function iris_speed_benchmark(;repetitions=8)
    report=Dict{String,Any}("julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "protocol"=>"eight alternating warmed pairs; GC before each pair; code/layout/module/JIT preparation excluded",
        "boundary"=>"existing IRIS adapter corrected waveform through native OFDM frontend, feedback, BP, returned traces, word and payload extraction",
        "scope"=>"fixed synthetic frames and implementation equivalence; no BER or replay throughput claim",
        "bp"=>"native cold-start and continuation unchanged")
    for (label,noise) in (("round0_accept",.03),("three_updates",1.)),likelihood in (:legacy,:pilot_variance)
        fixture=iris_receiver_fixture(JadeJcade.ReceiverCore;full=true,noise)
        context=fixture.context
        prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,context)
        report["source_pin_inventory"]=Dict("helpers"=>prepared.source_pin_inventory.helper_sha256,
            "native"=>prepared.source_pin_inventory.native_sha256)
        prepared.modem.baseline_likelihood=likelihood
        call(optimized)=CompatibleIRISAdapter.decode_variant(:iris_bp,context;optimized)
        reference=call(false); optimized=call(true)
        isequal(reference.raw_result,optimized.raw_result) || error("warm candidate differs")
        native_times=Float64[]; optimized_times=Float64[]
        native_bytes=Int[]; optimized_bytes=Int[]
        for repetition in 1:repetitions
            GC.gc()
            results=Dict{Bool,Any}(); scratch=Dict{Bool,Any}()
            for arm in (isodd(repetition) ? (false,true) : (true,false))
                measured=@timed call(arm)
                results[arm]=measured.value
                scratch[arm]=deepcopy(prepared.modem.bp_scratch)
                push!(arm ? optimized_times : native_times,measured.time)
                push!(arm ? optimized_bytes : native_bytes,measured.bytes)
            end
            isequal(results[false].raw_result,results[true].raw_result) || error("candidate trace differs")
            isequal(results[false].word,results[true].word) || error("candidate word differs")
            isequal(results[false].payload,results[true].payload) || error("payload differs")
            for name in fieldnames(typeof(scratch[false]))
                isequal(getproperty(scratch[false],name),getproperty(scratch[true],name)) ||
                    error("native BP scratch differs at $name")
            end
        end
        raw=reference.raw_result
        selected=only(round for round in raw.rounds if round.round==raw.selected_round)
        fits=sum(length(foldset) for round in raw.rounds for foldset in round.fit_traces;init=0)
        steps=sum(fit.accepted_steps for round in raw.rounds for foldset in round.fit_traces for fit in foldset;init=0)
        name=label*"_"*string(likelihood)
        report[name]=Dict("code_n"=>prepared.code.n,"payload_bits"=>context.payload_length,
            "waveform_sha256"=>fixture.input_hash,"paired_repetitions"=>repetitions,
            "native_seconds_samples"=>native_times,"optimized_seconds_samples"=>optimized_times,
            "native_seconds"=>median(native_times),"optimized_seconds"=>median(optimized_times),
            "native_bytes"=>median(native_bytes),"optimized_bytes"=>median(optimized_bytes),
            "speedup"=>median(native_times)/median(optimized_times),
            "all_returned_candidate_fields_bitwise_equal"=>true,"bp_scratch_fields_exact"=>true,
            "decoder_calls"=>raw.decoder_calls,"decoder_iterations"=>raw.decoder_iterations,
            "feedback_updates"=>length(raw.rounds)-1,"channel_fits"=>fits,"accepted_gradient_steps"=>steps,
            "selected_round"=>raw.selected_round,"selected_syndrome"=>selected.syndrome,
            "strict"=>selected.strict,"payload_errors"=>count(reference.payload .!= fixture.payload))
        println(name,": ",round(1e3median(native_times);digits=3)," -> ",
            round(1e3median(optimized_times);digits=3)," ms; ",
            round(median(native_times)/median(optimized_times);digits=3),"x; exact=true")
        flush(stdout)
    end
    output=get(ENV,"IRIS_SPEED_BENCHMARK_RECEIPT",joinpath(@__DIR__,"validation","iris_speed_benchmark.toml"))
    mkpath(dirname(output))
    open(output,"w") do io
        TOML.print(io,report;sorted=true)
    end
    println("IRIS existing-runner benchmark: ",output)
end

iris_speed_benchmark()
