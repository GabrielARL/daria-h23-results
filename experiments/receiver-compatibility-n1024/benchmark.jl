using Dates, SHA, TOML
include("fixtures.jl")
using .CompatibleN1024Fixtures

function arguments(args)
    options=Dict("family"=>"daria","variant"=>"normalized","pilot"=>"p05",
        "hydrophone"=>"2","capture"=>"1","snr"=>"18","frame"=>"1",
        "repetitions"=>"2","output"=>joinpath(@__DIR__,"local-results","paired.toml"))
    iseven(length(args)) || error("Options require --name value pairs")
    for i in 1:2:length(args)
        startswith(args[i],"--") || error("Expected --option")
        name=args[i][3:end]
        haskey(options,name) || error("Unknown option: $name")
        options[name]=args[i+1]
    end
    options["family"] in ("daria","rebecca","iris","decoder") || error("Unknown family")
    parse(Int,options["repetitions"])>=1 || error("At least one repetition required")
    options
end

function atomic_receipt(path,record)
    mkpath(dirname(abspath(path)))
    open(path*".tmp","w") do io
        TOML.print(io,record;sorted=true)
    end
    mv(path*".tmp",path;force=true)
end

toml_value(x::NamedTuple)=Dict(string(k)=>toml_value(v) for (k,v) in pairs(x))
toml_value(x::AbstractDict)=Dict(string(k)=>toml_value(v) for (k,v) in x)
toml_value(x::Union{AbstractArray,Tuple})=[toml_value(v) for v in x]
toml_value(x::Symbol)=string(x)
toml_value(::Nothing)="not_reported"
toml_value(x)=x

function validation_state(result)
    raw=hasproperty(result,:raw_result) ? result.raw_result : nothing
    arrays=Dict{String,Any}()
    if raw!==nothing && hasproperty(raw,:state)
        for name in (:C,:x)
            hasproperty(raw.state,name) && (arrays[string(name)]=copy(getproperty(raw.state,name)))
        end
    end
    hasproperty(result,:soft) && result.soft!==nothing && (arrays["soft"]=copy(result.soft))
    for array in values(arrays)
        all(isfinite,array) || error("Nonfinite decoder state")
    end
    status=hasproperty(result,:numerical_status) ? string(result.numerical_status) : "finite_state_checked"
    iterations=hasproperty(result,:iterations_run) ? result.iterations_run :
               hasproperty(result,:iterations) ? result.iterations : -1
    valid=hasproperty(result,:numerical_valid) ? Bool(result.numerical_valid) :
          !occursin(r"fail|nonfinite|invalid|error",lowercase(status))
    # IRIS exposes native candidate histories, fit responses and selection as
    # immutable nested records. Keep all of them for the paired comparison.
    candidate=raw!==nothing && hasproperty(raw,:selected_lpost_metric) ? deepcopy(raw) : nothing
    (;word=copy(result.word),arrays,status,iterations,valid,candidate)
end

function make_context(fixture,family,variant,cache)
    family in ("rebecca","iris") && return receiver_context(fixture;cache)
    ctx=decoder_context(fixture;cache)
    family=="daria" && return merge(ctx,(iterations=CompatibleDARIA.recommended_iterations(Symbol(variant),ctx),))
    ctx
end

function prepare(family,variant,ctx,optimized)
    if family=="daria"
        CompatibleDARIA.load_variant!(Symbol(variant),ctx;optimized)
    elseif family=="rebecca"
        CompatibleRebecca.prepare_variant!(Symbol(variant),ctx;optimized)
    elseif family=="iris"
        CompatibleIRISAdapter.prepare_variant!(Symbol(variant),ctx;optimized)
    else
        CompatibleDecoders.prepare_variant!(variant,ctx;optimized)
    end
end

function decode(family,variant,ctx,optimized)
    family=="daria" && return CompatibleDARIA.decode_variant(Symbol(variant),ctx;optimized)
    family=="rebecca" && return CompatibleRebecca.decode_variant(Symbol(variant),ctx;optimized)
    family=="iris" && return CompatibleIRISAdapter.decode_variant(Symbol(variant),ctx;optimized)
    CompatibleDecoders.decode_variant(variant,ctx;optimized)
end

function benchmark(options,runtime)
    family=options["family"];variant=options["variant"];cache=Dict{Symbol,Any}()
    println("Reconstructing authenticated fixture for $family/$variant");flush(stdout)
    fixture=authenticated_fixture(runtime;pilot=options["pilot"],
        hydrophone=parse(Int,options["hydrophone"]),capture=parse(Int,options["capture"]),
        snr_db=parse(Int,options["snr"]),frame=parse(Int,options["frame"]))
    record=Dict{String,Any}("schema_version"=>1,"status"=>"warming",
        "created_utc"=>string(now(UTC)),"family"=>family,"variant"=>variant,
        "case_id"=>fixture.case.case_id,"configuration"=>fixture.context.configuration,
        "N"=>1024,"rate_numerator"=>1,"rate_denominator"=>4,"julia_version"=>string(VERSION),
        "julia_threads"=>Threads.nthreads(),
        "heap_size_hint"=>get(ENV,"JULIA_HEAP_SIZE_HINT","Julia default"),
        "scope"=>"paired single-frame validation; not a BER campaign or population speed ranking",
        "boundary"=>"post-acquisition adapter plus per-frame frontend; module load and immutable geometry preparation excluded",
        "waveform_sha256"=>bytes2hex(sha256(reinterpret(UInt8,fixture.case.waveform))),
        "rows"=>Any[])
    record["runner_source_sha256"]=Dict(name=>bytes2hex(open(sha256,joinpath(@__DIR__,name)))
        for name in ("benchmark.jl","fixtures.jl","runtime_compatibility.jl",
                     "run_julia.sh","Project.toml","Manifest.toml"))
    family=="decoder" && (record["terminal_llr_clip"]=20.0)
    atomic_receipt(options["output"],record)
    for optimized in (false,true)
        println("Warming $family/$variant optimized=$optimized");flush(stdout)
        ctx=make_context(fixture,family,variant,cache)
        prepare(family,variant,ctx,optimized)
        before=input_digest(ctx)
        decode(family,variant,ctx,optimized)
        input_digest(ctx)==before || error("Warm-up mutated decoder inputs")
    end
    record["status"]="running"
    for repetition in 1:parse(Int,options["repetitions"])
        returned=Dict{Bool,Any}()
        for optimized in (isodd(repetition) ? (false,true) : (true,false))
            setup=@timed make_context(fixture,family,variant,cache)
            ctx=setup.value;before=input_digest(ctx)
            measured=@timed decode(family,variant,ctx,optimized)
            result=measured.value
            input_digest(ctx)==before || error("Decode mutated decoder inputs")
            result.word===nothing && error("Variant did not expose its returned codeword")
            score=score_word(fixture,ctx,result.word)
            returned[optimized]=validation_state(result)
            row=Dict{String,Any}("repetition"=>repetition,"optimized"=>optimized,
                "complete_adapter_seconds"=>setup.time+measured.time,
                "complete_allocated_bytes"=>setup.bytes+measured.bytes,
                "complete_gc_seconds"=>setup.gctime+measured.gctime,
                "frontend_seconds"=>setup.time,"decode_seconds"=>measured.time,
                "payload_errors"=>score.payload_errors,"payload_bits"=>score.payload_bits,
                "syndrome"=>score.syndrome,"crc_valid"=>score.crc_valid,
                "known_bits_valid"=>score.known_bits_valid,"input_sha256"=>before,
                "numerically_valid"=>returned[optimized].valid,
                "word_sha256"=>bytes2hex(sha256(UInt8.(result.word))))
            # Native IRIS reports fixed-bit validity in its certificate; it
            # does not force returned decisions. Preserve that native result.
            family=="iris" || score.known_bits_valid || error("Returned word violates known pilots")
            for name in (:solve_seconds,:source_sha256,:source_path,:numerical_status,:iterations_run,
                         :iterations,:requested_iterations,:effective_config,:allocated_bytes,
                         :gc_seconds,:setup_seconds,:setup_allocated_bytes,:optimization,
                         :iteration_unit,:requested_iteration_unit,:source_closure,
                         :implementation_revision,:implementation_source_sha256,
                         :effective_source_sha256,:archive_source_sha256)
                if hasproperty(result,name) && getproperty(result,name)!==nothing
                    value=getproperty(result,name)
                    row[string(name)]=toml_value(value)
                end
            end
            push!(record["rows"],row)
            atomic_receipt(options["output"],record)
            println("Completed $family/$variant repetition=$repetition optimized=$optimized errors=$(score.payload_errors)");flush(stdout)
        end
        a=returned[false];b=returned[true]
        a.word==b.word || error("Original and optimized codewords differ")
        a.status==b.status && a.iterations==b.iterations || error("Optimization changed solver status or update count")
        keys(a.arrays)==keys(b.arrays) || error("Returned numerical state differs")
        for name in keys(a.arrays)
            isapprox(a.arrays[name],b.arrays[name];rtol=1e-9,atol=1e-10) || error("Optimization changed $name")
        end
        isequal(a.candidate,b.candidate) || error("Optimization changed native candidate histories or selection")
    end
    record["status"]=all(row["numerically_valid"] for row in record["rows"]) ? "complete" : "complete_with_numerical_failure"
    record["paired_codewords_equal"]=true;record["paired_status_iterations_state_equal"]=true
    record["completed_utc"]=string(now(UTC))
    atomic_receipt(options["output"],record)
    println("Receipt: ",options["output"])
end

if abspath(PROGRAM_FILE)==@__FILE__
    options=arguments(ARGS)
    include(options["family"]*"_adapter.jl")
    try
        println("Loading frozen offline runtime");flush(stdout)
        runtime=load_runtime()
        Base.invokelatest(benchmark,options,runtime)
    catch err
        if isfile(options["output"])
            record=TOML.parsefile(options["output"])
            record["status"]="failed"
            record["error"]=sprint(showerror,err)
            atomic_receipt(options["output"],record)
        end
        rethrow()
    end
end
