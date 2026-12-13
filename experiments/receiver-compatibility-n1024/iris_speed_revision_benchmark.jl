using LinearAlgebra, Statistics, SHA, TOML
import JadeJcade

const IRIS_REVISION_BEFORE_ROOT = abspath(ENV["IRIS_SPEED_BEFORE_ROOT"])
isfile(joinpath(IRIS_REVISION_BEFORE_ROOT,"iris_adapter.jl")) ||
    error("IRIS_SPEED_BEFORE_ROOT must contain the preserved pre-revision adapter")

module IRISRevisionBefore
include(joinpath(parentmodule(@__MODULE__).IRIS_REVISION_BEFORE_ROOT,"iris_adapter.jl"))
end

include("iris_adapter.jl")
include("iris_speed_receiver_fixture.jl")
BLAS.set_num_threads(1)

function revision_measure(run::F) where {F}
    @timed run()
end

function revision_measurement(measured)
    Dict{String,Any}("seconds"=>measured.time,"allocated_bytes"=>measured.bytes,
        "allocation_count"=>Base.gc_alloc_count(measured.gcstats),
        "gc_seconds"=>measured.gctime,
        "compile_seconds"=>hasproperty(measured,:compile_time) ? measured.compile_time : 0.0,
        "recompile_seconds"=>hasproperty(measured,:recompile_time) ? measured.recompile_time : 0.0)
end

function revision_assert_equal(reference,result,label)
    for field in (:raw_result,:word,:payload)
        isequal(getproperty(reference,field),getproperty(result,field)) ||
            error("$label differs from the native reference at $field")
    end
    result.numerical_valid || error("$label returned a nonfinite numerical result")
end

function revision_assert_scratch(reference,scratch,label)
    fieldnames(typeof(reference))==fieldnames(typeof(scratch)) ||
        error("$label BP scratch fields differ from native fields")
    for field in fieldnames(typeof(reference))
        isequal(getproperty(reference,field),getproperty(scratch,field)) ||
            error("$label native BP scratch differs at $field")
    end
end

function revision_schedule(result,payload)
    raw=result.raw_result
    selected=only(record for record in raw.rounds if record.round==raw.selected_round)
    fits=sum(length(foldset) for record in raw.rounds for foldset in record.fit_traces;init=0)
    steps=sum(fit.accepted_steps for record in raw.rounds for foldset in record.fit_traces
        for fit in foldset;init=0)
    Dict{String,Any}("decoder_calls"=>raw.decoder_calls,
        "decoder_iterations"=>raw.decoder_iterations,"feedback_updates"=>length(raw.rounds)-1,
        "channel_fits"=>fits,"accepted_gradient_steps"=>steps,"selected_round"=>raw.selected_round,
        "selected_syndrome"=>selected.syndrome,"strict"=>selected.strict,
        "payload_errors"=>count(result.payload .!= payload))
end

function revision_source_inventory(root,native_pins)
    helpers=filter(name->isfile(joinpath(root,name)),
        ["iris_adapter.jl","iris_speed_adapter.jl","iris_speed_kernels.jl","iris_speed_geometry.jl"])
    Dict{String,Any}("root"=>abspath(root),
        "helpers"=>Dict(name=>bytes2hex(sha256(read(joinpath(root,name)))) for name in helpers),
        "native"=>Dict(native_pins))
end

const REVISION_ORDERS=(
    (:native_reference,:before_optimized,:current_optimized),
    (:before_optimized,:current_optimized,:native_reference),
    (:current_optimized,:native_reference,:before_optimized),
    (:native_reference,:current_optimized,:before_optimized),
    (:current_optimized,:before_optimized,:native_reference),
    (:before_optimized,:native_reference,:current_optimized))

function revision_arms(;noise,code_rate,likelihood)
    native_fixture=iris_receiver_fixture(JadeJcade.ReceiverCore;full=true,noise,code_rate)
    before_fixture=iris_receiver_fixture(JadeJcade.ReceiverCore;full=true,noise,code_rate)
    current_fixture=iris_receiver_fixture(JadeJcade.ReceiverCore;full=true,noise,code_rate)
    fixtures=(native_fixture,before_fixture,current_fixture)
    all(fixture->fixture.input_hash==native_fixture.input_hash,fixtures) || error("fixture waveforms differ")
    all(fixture->isequal(fixture.payload,native_fixture.payload),fixtures) || error("fixture payloads differ")
    for left in 1:2,right in left+1:3
        fixtures[left].context.cache!==fixtures[right].context.cache || error("arm caches alias")
        fixtures[left].context.receiver!==fixtures[right].context.receiver || error("fixture modems alias")
    end
    native_prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,native_fixture.context)
    before_prepared=IRISRevisionBefore.CompatibleIRISAdapter.prepare_variant!(:iris_bp,before_fixture.context)
    current_prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,current_fixture.context)
    prepared=(native_prepared,before_prepared,current_prepared)
    for left in 1:2,right in left+1:3
        prepared[left].modem!==prepared[right].modem || error("native arm modems alias")
    end
    for item in prepared
        item.modem.baseline_likelihood=likelihood
    end
    native_run=()->CompatibleIRISAdapter.decode_variant(:iris_bp,native_fixture.context;optimized=false)
    before_run=()->IRISRevisionBefore.CompatibleIRISAdapter.decode_variant(:iris_bp,before_fixture.context;optimized=true)
    current_run=()->CompatibleIRISAdapter.decode_variant(:iris_bp,current_fixture.context;optimized=true)
    arms=(native_reference=(;run=native_run,prepared=native_prepared,fixture=native_fixture),
        before_optimized=(;run=before_run,prepared=before_prepared,fixture=before_fixture),
        current_optimized=(;run=current_run,prepared=current_prepared,fixture=current_fixture))
    (;arms,fixture=native_fixture)
end

function revision_condition(;noise,code_rate,likelihood,repetitions)
    setup=revision_arms(;noise,code_rate,likelihood)
    arms=setup.arms
    # Compile each exact timed closure, including its measurement wrapper.
    # Each arm owns its modem, context cache and BP scratch.
    for _ in 1:2
        warmed=map(arm->revision_measure(arm.run).value,arms)
        revision_assert_equal(warmed.native_reference,warmed.before_optimized,"warm before optimized")
        revision_assert_equal(warmed.native_reference,warmed.current_optimized,"warm current optimized")
        revision_assert_scratch(arms.native_reference.prepared.modem.bp_scratch,
            arms.before_optimized.prepared.modem.bp_scratch,"warm before optimized")
        revision_assert_scratch(arms.native_reference.prepared.modem.bp_scratch,
            arms.current_optimized.prepared.modem.bp_scratch,"warm current optimized")
    end
    samples=Dict(string(label)=>Dict{String,Any}[] for label in keys(arms))
    orders=Vector{String}[]
    reference=nothing
    for repetition in 1:repetitions
        order=REVISION_ORDERS[mod1(repetition,length(REVISION_ORDERS))]
        measured=Dict{Symbol,Any}()
        GC.gc()
        for label in order
            measured[label]=revision_measure(getproperty(arms,label).run)
        end
        native=measured[:native_reference].value
        reference===nothing || revision_assert_equal(reference,native,"native repeat")
        for label in order
            revision_assert_equal(native,measured[label].value,string(label))
            revision_assert_scratch(arms.native_reference.prepared.modem.bp_scratch,
                getproperty(arms,label).prepared.modem.bp_scratch,string(label))
            push!(samples[string(label)],revision_measurement(measured[label]))
        end
        reference=deepcopy(native)
        push!(orders,string.(collect(order)))
    end
    summaries=Dict{String,Any}()
    for (label,values) in samples
        summaries[label]=Dict("median_seconds"=>median([value["seconds"] for value in values]),
            "median_allocated_bytes"=>median([value["allocated_bytes"] for value in values]),
            "median_allocation_count"=>median([value["allocation_count"] for value in values]),
            "median_gc_seconds"=>median([value["gc_seconds"] for value in values]),
            "samples"=>values)
    end
    before=summaries["before_optimized"];current=summaries["current_optimized"]
    native=summaries["native_reference"]
    schedule=revision_schedule(reference,setup.fixture.payload)
    report=Dict{String,Any}("code_n"=>arms.current_optimized.prepared.code.n,
        "code_k"=>arms.current_optimized.prepared.code.k,
        "payload_bits"=>setup.fixture.context.payload_length,
        "known_message_pilot_bits"=>count(setup.fixture.context.fixed),
        "waveform_sha256"=>setup.fixture.input_hash,"noise_standard_deviation"=>noise,
        "likelihood"=>string(likelihood),"triplets"=>repetitions,"orders"=>orders,
        "measurements"=>summaries,"schedule"=>schedule,
        "all_candidate_fields_words_payloads_exact"=>true,"all_bp_scratch_fields_exact"=>true,
        "current_vs_before_speedup"=>before["median_seconds"]/current["median_seconds"],
        "current_vs_native_speedup"=>native["median_seconds"]/current["median_seconds"],
        "current_vs_before_allocated_byte_ratio"=>current["median_allocated_bytes"]/before["median_allocated_bytes"])
    println("rate=",code_rate," noise=",noise," ",likelihood,": native/before/current ms = ",
        round(1e3native["median_seconds"];digits=3)," / ",
        round(1e3before["median_seconds"];digits=3)," / ",
        round(1e3current["median_seconds"];digits=3),"; current vs before = ",
        round(report["current_vs_before_speedup"];digits=3),"x; exact=true")
    flush(stdout)
    (;report,runtime=arms.current_optimized.prepared.runtime)
end

function revision_native_fold_grid(fold_function::F,layout,n) where {F}
    data_fold=zeros(Int,n)
    for k in layout.coded_idx
        data_fold[k]=fold_function(layout,k)
    end
    data_fold
end

function revision_fold_benchmark(runtime;repetitions)
    fold_function=Base.invokelatest(getfield,runtime,:_ofdm_bp_feedback_ici_fold)
    layout_type=Base.invokelatest(getfield,runtime,:_Layout)
    results=Dict{String,Any}()
    for n in (1024,2048,4096)
        active=Int[k for k in 2:n-1 if k!=n÷2 && k!=n÷2+1]
        pilots=active[1:10:end]
        layout=Base.invokelatest(layout_type,(),active,pilots,setdiff(active,pilots),
            ones(ComplexF64,length(pilots)),Vector{Int}[],zeros(Int,n),zeros(Int,n),
            copy(active),reshape(collect(1:2length(active)),2,:))
        native_run=()->Base.invokelatest(revision_native_fold_grid,fold_function,layout,n)
        current_run=()->Base.invokelatest(CompatibleIRISGeometry.data_folds,layout,n)
        expected=native_run()
        isequal(expected,current_run()) || error("fold grid differs at N=$n")
        revision_measure(native_run);revision_measure(current_run)
        samples=Dict("native"=>Dict{String,Any}[],"one_pass"=>Dict{String,Any}[])
        for repetition in 1:repetitions
            order=isodd(repetition) ? (("native",native_run),("one_pass",current_run)) :
                (("one_pass",current_run),("native",native_run))
            measured=Dict{String,Any}()
            GC.gc()
            for (label,run) in order
                measured[label]=revision_measure(run)
            end
            for (label,_) in order
                isequal(expected,measured[label].value) || error("fold grid differs at N=$n in $label")
                push!(samples[label],revision_measurement(measured[label]))
            end
        end
        native_seconds=median([value["seconds"] for value in samples["native"]])
        current_seconds=median([value["seconds"] for value in samples["one_pass"]])
        results[string(n)]=Dict("fft_size"=>n,"coded_tones"=>length(active),
            "pilot_tones"=>length(pilots),"samples"=>samples,"all_values_exact"=>true,
            "speedup"=>native_seconds/current_seconds,
            "native_median_seconds"=>native_seconds,"one_pass_median_seconds"=>current_seconds)
    end
    results
end

function revision_write_receipt(output,report)
    ispath(output) && error("refusing to overwrite existing benchmark receipt: $output")
    mkpath(dirname(output))
    temporary,io=mktemp(dirname(output))
    try
        TOML.print(io,report;sorted=true)
        close(io)
        ispath(output) && error("refusing to overwrite existing benchmark receipt: $output")
        mv(temporary,output;force=false)
    finally
        isopen(io) && close(io)
        isfile(temporary) && rm(temporary)
    end
end

function iris_speed_revision_benchmark(;repetitions=6)
    repetitions in (6,8) || throw(ArgumentError("use six or eight rotated triplets"))
    output=abspath(get(ENV,"IRIS_SPEED_REVISION_BENCHMARK_RECEIPT",
        joinpath(@__DIR__,"validation","iris_speed_revision_benchmark.toml")))
    ispath(output) && error("refusing to overwrite existing benchmark receipt: $output")
    before_pins=revision_source_inventory(IRIS_REVISION_BEFORE_ROOT,IRISRevisionBefore.CompatibleIRIS.SOURCE_HASHES)
    current_pins=revision_source_inventory(@__DIR__,CompatibleIRIS.SOURCE_HASHES)
    isequal(before_pins["native"],current_pins["native"]) || error("native source pins differ")
    IRISRevisionBefore.CompatibleIRIS.verify_sources()
    CompatibleIRIS.verify_sources()
    report=Dict{String,Any}("schema"=>"iris-three-arm-revision-benchmark-1",
        "julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "protocol"=>"two warm calls per arm; six or eight rotating triplets; GC once before each triplet; independent arm modems, context caches and BP scratch",
        "boundary"=>"existing IRIS adapter corrected waveform through native OFDM frontend, feedback, BP, returned traces, word and payload extraction; immutable code/layout/module/JIT preparation excluded",
        "scope"=>"synthetic implementation speed and allocation measurements only; no BER, replay-throughput or peak-memory claim",
        "bp"=>"native cold-start, continuation, budgets, acceptance and selected-round rules unchanged",
        "before_sources"=>before_pins,"current_sources"=>current_pins,
        "benchmark_sha256"=>bytes2hex(sha256(read(@__FILE__))),
        "fixture_sha256"=>bytes2hex(sha256(read(joinpath(@__DIR__,"iris_speed_receiver_fixture.jl")))))
    conditions=Dict{String,Any}()
    runtime=nothing
    for code_rate in (1//4,1//2),(label,noise) in (("round0_accept",.03),("three_updates",1.)),
        likelihood in (:legacy,:pilot_variance)
        condition=revision_condition(;noise,code_rate,likelihood,repetitions)
        name="rate_"*string(numerator(code_rate))*"_"*string(denominator(code_rate))*"_"*label*"_"*string(likelihood)
        conditions[name]=condition.report
        runtime=condition.runtime
    end
    report["conditions"]=conditions
    report["fold_grid_microbenchmark"]=revision_fold_benchmark(runtime;repetitions)
    isequal(before_pins,revision_source_inventory(IRIS_REVISION_BEFORE_ROOT,IRISRevisionBefore.CompatibleIRIS.SOURCE_HASHES)) ||
        error("before source files changed during benchmark")
    isequal(current_pins,revision_source_inventory(@__DIR__,CompatibleIRIS.SOURCE_HASHES)) ||
        error("current source files changed during benchmark")
    IRISRevisionBefore.CompatibleIRIS.verify_sources()
    CompatibleIRIS.verify_sources()
    revision_write_receipt(output,report)
    println("IRIS three-arm revision benchmark: ",output)
end

iris_speed_revision_benchmark()
