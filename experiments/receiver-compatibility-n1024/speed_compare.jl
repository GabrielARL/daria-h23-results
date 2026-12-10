# Matched, resumable S1/S2/S5/S6 benchmark. No network operations.
include("benchmark.jl")
include("daria_adapter.jl")
using LinearAlgebra, FFTW, SparseArrays

const SPEED_VARIANTS = ["speed_s1","speed_s2","speed_s5","speed_s6"]
const BALANCED_ORDERS = [[1,2,4,3],[2,3,1,4],[3,4,2,1],[4,1,3,2]]

function resident_mib()
    isfile("/proc/self/status") || return 0.0
    m=match(r"VmRSS:\s+(\d+) kB",read("/proc/self/status",String))
    m===nothing ? 0.0 : parse(Int,m.captures[1])/1024
end

function speed_context(fixture,cache)
    merge(decoder_context(fixture;cache,iterations=50),(early_stop_on_accepted=false,))
end

function speed_row(fixture,variant,cache,reference,expected_digest,repetition,position)
    # Begin each isolated decode trial from a collected heap. Returning freed
    # libc pages prevents a capture/validation high-water mark from forcing
    # repeated full GC in later trials. GC inside either timer remains included.
    reset_started=time_ns()
    GC.gc(true)
    trim_result=Sys.islinux() ? ccall(:malloc_trim,Cint,(Csize_t,),0) : -1
    reset_seconds=(time_ns()-reset_started)/1e9
    live_bytes=Base.gc_live_bytes()
    jit_bytes=Base.jit_total_bytes()
    rss_before=resident_mib()
    native_common=SparseArrays.CHOLMOD.getcommon(Int64)[]
    native_bytes_before=Int(native_common.memory_inuse)
    native_allocations_before=Int(native_common.malloc_count)
    reasons_before=Base.full_sweep_reasons()
    gc_before=Base.gc_num()
    front=@timed speed_context(fixture,cache)
    front_gc=Base.GC_Diff(Base.gc_num(),gc_before)
    front_limit_sweeps=get(Base.full_sweep_reasons(),:FULL_SWEEP_REASON_USER_MAX_EXCEEDED,0)-get(reasons_before,:FULL_SWEEP_REASON_USER_MAX_EXCEEDED,0)
    ctx=front.value
    before=input_digest(ctx)
    expected_digest===nothing || before==expected_digest || error("Variant inputs differ")
    reasons_before=Base.full_sweep_reasons()
    gc_before=Base.gc_num()
    measured=@timed CompatibleDARIA.decode_variant(Symbol(variant),ctx;optimized=true)
    decode_gc=Base.GC_Diff(Base.gc_num(),gc_before)
    decode_limit_sweeps=get(Base.full_sweep_reasons(),:FULL_SWEEP_REASON_USER_MAX_EXCEEDED,0)-get(reasons_before,:FULL_SWEEP_REASON_USER_MAX_EXCEEDED,0)
    result=measured.value
    input_digest(ctx)==before || error("Decoder mutated inputs")
    score=score_word(fixture,ctx,result.word)
    comparison=CompatibleDARIA.compare_results(reference===nothing ? result : reference,result)
    row=Dict{String,Any}(
        "variant_id"=>variant,"repetition"=>repetition,"order_position"=>position,
        "complete_adapter_seconds"=>front.time+measured.time,
        "decode_seconds"=>measured.time,"frontend_seconds"=>front.time,
        "solve_seconds"=>result.solve_seconds,
        "allocated_bytes"=>front.bytes+measured.bytes,
        "gc_seconds"=>front.gctime+measured.gctime,
        "outside_timer_gc_reset_seconds"=>reset_seconds,
        "allocator_trim_result"=>trim_result,
        "gc_live_bytes_before"=>live_bytes,"jit_bytes_before"=>jit_bytes,
        "rss_mib_before"=>rss_before,
        "cholmod_memory_inuse_before"=>native_bytes_before,
        "cholmod_malloc_count_before"=>native_allocations_before,
        "timed_gc_pauses"=>Int(front_gc.pause+decode_gc.pause),
        "timed_gc_full_sweeps"=>Int(front_gc.full_sweep+decode_gc.full_sweep),
        "timed_heap_limit_full_sweeps"=>Int(front_limit_sweeps+decode_limit_sweeps),
        "solver_allocated_bytes"=>result.allocated_bytes,
        "solver_gc_seconds"=>result.gc_seconds,
        "payload_errors"=>score.payload_errors,"payload_bits"=>score.payload_bits,
        "syndrome"=>score.syndrome,"crc_valid"=>score.crc_valid,
        "known_bits_valid"=>score.known_bits_valid,
        "numerically_valid"=>result.numerical_valid,
        "budget_complete"=>result.budget_complete,
        "equivalence_passed"=>comparison.passed,
        "bitwise_equal"=>comparison.bitwise_equal,
        "max_abs_difference"=>comparison.max_abs_difference,
        "equivalence_issues"=>comparison.issues,
        "input_sha256"=>before,
        "word_sha256"=>bytes2hex(sha256(UInt8.(result.word))))
    for name in (:source_sha256,:source_path,:source_closure,:parity_backend,
                 :parity_source_sha256,:effective_config,:numerical_status,
                 :iterations_run,:requested_iterations,:early_stop_on_accepted,
                 :stopping_policy,:termination_reason,:optimization)
        row[string(name)]=toml_value(getproperty(result,name))
    end
    for name in (:implementation_revision,:implementation_source_sha256,
                 :effective_source_sha256,:archive_source_sha256)
        row[string(name)]=toml_value(getproperty(result,name))
    end
    (;row,result,digest=before)
end

function case_complete(path,plan_hash,run_id)
    isfile(path) || return false
    r=TOML.parsefile(path)
    get(r,"plan_sha256","")==plan_hash && get(r,"run_id","")==run_id ||
        error("Existing receipt belongs to a different plan: $path")
    get(r,"status","")=="complete"
end

function benchmark_case(runtime,plan,case,ordinal,plan_hash,path)
    println("Reconstructing $(case["case_id"])");flush(stdout)
    # Cases are grouped by pilot. Retain one immutable receiver configuration,
    # avoiding a rising live-heap floor as additional pilot plans are prepared.
    if !isempty(runtime.contexts) && !haskey(runtime.contexts,case["pilot"])
        empty!(runtime.contexts)
        GC.gc(true)
    end
    fixture=authenticated_fixture(runtime;pilot=case["pilot"],
        hydrophone=case["hydrophone"],capture=case["capture"],
        snr_db=case["snr_db"],frame=case["frame"])
    fixture.case.case_id==case["case_id"] || error("Reconstructed identity $(fixture.case.case_id) differs from $(case["case_id"])")
    # Each original index was authenticated in full by fixtures.jl. Retain only
    # the registered lookups, not 9,024 nested string dictionaries per hydrophone.
    needed=Set(c["case_id"] for c in plan["cases"] if c["hydrophone"]==case["hydrophone"])
    filter!(pair -> first(pair) in needed,runtime.references[case["hydrophone"]])
    # The returned waveform owns its data. Release large MAT capture arrays
    # after reconstruction, rather than retaining every pilot/channel capture.
    empty!(runtime.captures)
    cache=Dict{Symbol,Any}()
    record=Dict{String,Any}("schema_version"=>1,"run_id"=>plan["run_id"],
        "plan_sha256"=>plan_hash,"case_id"=>case["case_id"],"status"=>"warming",
        "hydrophone"=>case["hydrophone"],"capture"=>case["capture"],
        "pilot"=>case["pilot"],"snr_db"=>case["snr_db"],"frame"=>case["frame"],
        "iterations"=>50,"early_stop_on_accepted"=>false,
        "created_utc"=>string(now(UTC)),"N"=>1024,"rate_numerator"=>1,"rate_denominator"=>4,
        "julia_version"=>string(VERSION),"julia_threads"=>Threads.nthreads(),
        "julia_heap_size_hint"=>get(ENV,"JULIA_HEAP_SIZE_HINT","unset"),
        "retained_pilot_contexts"=>length(runtime.contexts),
        "blas_threads"=>BLAS.get_num_threads(),"fftw_threads"=>FFTW.get_num_threads(),
        "blas_configuration"=>string(BLAS.get_config()),
        "timing_boundary"=>"common post-acquisition per-frame frontend plus decoder; reconstruction, module loading, immutable plans and validation excluded",
        "background_load"=>"existing N2048 campaign remains active; paired balanced orders control local drift",
        "gc_policy"=>"full_gc_and_allocator_trim_before_each_arm",
        "gc_attribution_limit"=>"isolated warm decode latency; explicit pre-trial collection/trim excluded and separately recorded; natural GC inside timed calls included; current-arm input hashing between timers can contribute garbage to decode GC",
        "equivalence_rtol"=>1e-10,"equivalence_atol"=>1e-12,
        "waveform_sha256"=>bytes2hex(sha256(reinterpret(UInt8,fixture.case.waveform))),
        "input_identity"=>toml_value(fixture.identity),"warmups"=>Any[],"rows"=>Any[])
    atomic_receipt(path,record)
    try
        # Source loading and immutable geometry are deliberately not measured.
        context=speed_context(fixture,cache)
        for variant in SPEED_VARIANTS
            CompatibleDARIA.load_variant!(Symbol(variant),context;optimized=true)
        end
        context=nothing
        GC.gc(true)
        reference=nothing;digest=nothing
        for (position,variant) in enumerate(SPEED_VARIANTS)
            println("Warm-up $(case["case_id"]) $variant");flush(stdout)
            arm=speed_row(fixture,variant,cache,reference,digest,0,position)
            push!(record["warmups"],arm.row)
            atomic_receipt(path,record)
            if reference===nothing
                reference=arm.result;digest=arm.digest
            end
            arm.row["equivalence_passed"] || error("Warm-up equivalence failed: $(arm.row["equivalence_issues"])")
            arm=nothing
        end
        record["status"]="running"
        for repetition in 1:4
            order=BALANCED_ORDERS[mod1(repetition+ordinal-1,4)]
            for (position,index) in enumerate(order)
                variant=SPEED_VARIANTS[index]
                arm=speed_row(fixture,variant,cache,reference,digest,repetition,position)
                push!(record["rows"],arm.row)
                atomic_receipt(path,record)
                println("Measured $(case["case_id"]) $variant repeat=$repetition seconds=$(round(arm.row["complete_adapter_seconds"];digits=3)) errors=$(arm.row["payload_errors"])");flush(stdout)
                arm.row["equivalence_passed"] || error("Measured equivalence failed: $(arm.row["equivalence_issues"])")
                arm=nothing
            end
        end
        record["status"]="complete"
        record["completed_utc"]=string(now(UTC))
        atomic_receipt(path,record)
        println("Completed case $(case["case_id"])");flush(stdout)
    catch err
        record["status"]="failed"
        record["error"]=sprint(showerror,err)
        atomic_receipt(path,record)
        rethrow()
    end
end

function run_speed_plan(plan_path,runtime)
    plan=TOML.parsefile(plan_path)
    plan["variants"]==SPEED_VARIANTS || error("Plan variant order changed")
    plan["iterations"]==50 && plan["repetitions"]==4 || error("Unsupported fixed budget")
    get(plan,"early_stop_on_accepted",false)==false || error("Early exit must be disabled")
    get(ENV,"JULIA_HEAP_SIZE_HINT","")==plan["heap_size_hint"] || error("Heap setting differs from plan")
    plan["gc_policy"]=="full_gc_and_allocator_trim_before_each_arm" || error("GC policy differs from plan")
    Threads.nthreads()==1 && BLAS.get_num_threads()==1 && FFTW.get_num_threads()==1 ||
        error("Benchmark requires one Julia/BLAS/FFTW thread")
    plan_hash=bytes2hex(open(sha256,plan_path))
    # Check every identifier against the original campaign before doing any
    # expensive reconstruction or measurements (including zero-padded SNRs).
    for case in plan["cases"]
        original=Base.invokelatest(runtime.generic.case_identifier,case["pilot"],
            case["capture"],case["snr_db"],case["frame"],case["hydrophone"])
        original==case["case_id"] || error("Plan case $(case["case_id"]) differs from native identity $original")
    end
    for (ordinal,case) in enumerate(plan["cases"])
        path=joinpath(dirname(plan_path),"cases",case["case_id"]*".toml")
        case_complete(path,plan_hash,plan["run_id"]) && continue
        benchmark_case(runtime,plan,case,ordinal,plan_hash,path)
        if ordinal<length(plan["cases"]) && resident_mib()>parse(Float64,get(ENV,"DARIA_SPEED_SOFT_RSS_MIB","2400"))
            println("Recycling worker after complete case; RSS=$(round(resident_mib())) MiB");flush(stdout)
            exit(75)
        end
    end
end

if abspath(PROGRAM_FILE)==@__FILE__
    length(ARGS)==2 && ARGS[1]=="--plan" || error("Usage: speed_compare.jl --plan PATH")
    BLAS.set_num_threads(1);FFTW.set_num_threads(1)
    println("Loading offline runtime for matched speed comparison");flush(stdout)
    runtime=load_runtime()
    Base.invokelatest(run_speed_plan,abspath(ARGS[2]),runtime)
end
