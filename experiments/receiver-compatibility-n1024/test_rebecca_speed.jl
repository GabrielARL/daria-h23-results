module RebeccaRunnerSpeedRegression
using Test,LinearAlgebra,Random,Statistics,TOML,SHA
import JadeJcade
include("fixtures.jl")
include("rebecca_adapter.jl")
const R=CompatibleRebecca
const F=CompatibleN1024Fixtures

function assert_same(a,b,path="result")
    if a isa AbstractArray && b isa AbstractArray
        axes(a)==axes(b) || error("shape differs at $path")
        if eltype(a)<:Number && eltype(b)<:Number
            isequal(a,b) || error("values differ at $path")
        else
            for i in eachindex(a,b);assert_same(a[i],b[i],"$path[$i]");end
        end
    elseif a isa NamedTuple && b isa NamedTuple
        keys(a)==keys(b) || error("fields differ at $path")
        for key in keys(a)
            key in (:solve_seconds,:decode_seconds_internal) && continue
            assert_same(a[key],b[key],"$path.$key")
        end
    elseif a isa Tuple && b isa Tuple
        length(a)==length(b) || error("length differs at $path")
        for i in eachindex(a,b);assert_same(a[i],b[i],"$path[$i]");end
    elseif a isa Union{Number,Symbol,AbstractString,Nothing,Missing}
        isequal(a,b) || error("value differs at $path")
    else
        fieldnames(typeof(a))==fieldnames(typeof(b)) || error("state fields differ at $path")
        for key in fieldnames(typeof(a));assert_same(getfield(a,key),getfield(b,key),"$path.$key");end
    end
    nothing
end

function synthetic_context(runtime,pilot;arbitrary=false)
    config=joinpath(F.SOURCE_CACHE,"sonique","research","jade","experiments",
        "two_lfm","configs","n1024-$pilot.toml")
    parsed=TOML.parsefile(config)
    symbolic=Set(("sync_profile","compatibility_profile","ldpc_method","pilot_placement",
        "ldpc_scope","partial_fft_combiner","baseline_likelihood","joint_cz_algorithm",
        "candidate_selection","decoding_route"))
    tuples=Set(("residual_cfo_candidates","relaxed_bit_initialization_temperatures"))
    options=Dict{Symbol,Any}()
    for (original,value) in parsed["modem"]
        key=original=="jade_ici_half_width" ? "joint_cz_ici_half_width" : original
        options[Symbol(key)]=key in symbolic ? Symbol(value) :
            key in tuples && value isa AbstractVector ? Tuple(value) : value
    end
    receiver=JadeJcade.Jade.Modulation(;options...)
    receiver.code=runtime.core._code(receiver)
    campaign=parsed["campaign"];payload_nbits=Int(campaign["payload_bits"])
    fc=Float64(campaign["modem_fc"]);fs=Float64(campaign["modem_fs"])
    native=runtime.modules.candidate
    plan=native.prepare_registered_plan(receiver,payload_nbits,fc,fs)
    payload=bitrand(MersenneTwister(4),payload_nbits)
    clean=ComplexF64.(JadeJcade.modulate(receiver,payload,fc,fs))
    noise_power=mean(abs2,clean)/10.0^(18/10)
    waveform=if arbitrary
        ComplexF64[complex(sin(.137i)+.31cos(.071i),cos(.173i)-.23sin(.053i)) for i in eachindex(clean)]
    else
        rng=MersenneTwister(10004)
        clean .+ sqrt(noise_power/2).*(randn(rng,length(clean)).+im.*randn(rng,length(clean)))
    end
    (;core=runtime.core,modules=runtime.modules,cajode=runtime.cajode,plan,waveform,
      noise_power,cache=Dict{Symbol,Any}(),original_receiver=receiver,
      pilot,arbitrary,config_sha256=bytes2hex(sha256(read(config))),
      waveform_sha256=bytes2hex(sha256(reinterpret(UInt8,waveform))))
end

function raw_decode(id,context;optimized=false,time_limit=5.0,observer=nothing)
    native=context.modules.candidate;p=context.plan;w=context.waveform
    if optimized
        guard=R.state(context).guards[id]
        id===:rebecca_fast_full ? R.optimized_full(native,p,w,context.noise_power,guard;time_limit,observer) :
            R.optimized_point(native.Curve,p,w,guard;time_limit,observer)
    else
        id===:rebecca_fast_full ? native.decode_prepared(p,w;noise_power=context.noise_power,time_limit,observer) :
            native.Curve.decode_prepared(p,w;time_limit,observer)
    end
end

function observer_snapshot(value)
    if value isa Union{Number,Symbol,AbstractString,Nothing,Missing}
        value
    elseif value isa AbstractArray
        eltype(value)<:Number ? copy(value) : map(observer_snapshot,value)
    elseif value isa Tuple
        map(observer_snapshot,value)
    else
        names=Tuple(name for name in fieldnames(typeof(value)) if name ∉ (:m,:code))
        NamedTuple{names}(Tuple(observer_snapshot(getfield(value,name)) for name in names))
    end
end

function observed_decode(id,context;optimized=false,time_limit=5.0)
    events=Any[];first_native=Ref{Any}(nothing)
    observer=function(event,data)
        identities=if hasproperty(data,:native)
            raw=data.native
            event===:problem_materialized && (first_native[]=raw)
            (;physical=data.problem===context.plan.physical,raw_namedtuple=raw isa NamedTuple,
              retained_native=raw===first_native[],modem=raw.m===context.plan.modem,
              code=raw.code===context.plan.code,
              local_aliases=all(i->raw.locals[i].layout===context.plan.layouts[i] &&
                  raw.locals[i].m===context.plan.modem && raw.locals[i].code===context.plan.code,
                  eachindex(raw.locals)))
        else
            NamedTuple()
        end
        push!(events,(;event,value_type=typeof(data),field_types=map(typeof,values(data)),
            identities,snapshot=observer_snapshot(data),data))
    end
    result=raw_decode(id,context;optimized,time_limit,observer)
    (;result,events)
end

function test_observer(id,context)
    observed_decode(id,context;time_limit=120.0)
    observed_decode(id,context;optimized=true,time_limit=120.0)
    a=observed_decode(id,context);b=observed_decode(id,context;optimized=true)
    @test [e.event for e in a.events]==[:problem_materialized,:solved,:finished]
    @test [e.event for e in a.events]==[e.event for e in b.events]
    @test [e.value_type for e in a.events]==[e.value_type for e in b.events]
    @test [e.field_types for e in a.events]==[e.field_types for e in b.events]
    @test all(e->all(values(e.identities)),a.events)
    @test all(e->all(values(e.identities)),b.events)
    @test assert_same([e.snapshot for e in a.events],[e.snapshot for e in b.events],"observer")===nothing
    @test (a.events[2].data.result===a.events[3].data.result,
        a.events[2].data.result===a.result)==(true,id===:rebecca_fast_full)
    @test (b.events[2].data.result===b.events[3].data.result,
        b.events[2].data.result===b.result)==(true,id===:rebecca_fast_full)
    @test a.result.status===b.result.status===:completed
    @test assert_same(a.result,b.result)===nothing
end

function mixed_problem(rc)
    checks=[[1],[1,2],[2,3,4],[1,2,3,4,5]]
    variable_edges=[Tuple{Int,Int}[] for _ in 1:5]
    for (check,vars) in enumerate(checks),(edge,bit) in enumerate(vars)
        push!(variable_edges[bit],(check,edge))
    end
    code=rc._Code(1,5,1,"test",1,false,Int[],falses(0,0),falses(0,0),checks,variable_edges,collect(1:5))
    (;code,fixed=BitVector([true,false,false,false,true]),fixed_bits=BitVector([false,false,false,false,true]))
end

function test_messages(native,backend,frame_plan)
    pe=native.PersistentEdge;jc=native.JC;k=backend.kernels
    equal_fields=(a,b)->all(isequal(getfield(a,name),getfield(b,name)) for name in fieldnames(pe.MessageState))
    sweep=(messages,problem)->pe.message_sweep!(messages,problem;check_rule=:normalized_min_sum,
        damping=1.0,normalized_minsum_alpha=.8,factor_counting_weight=1.0)
    rng=MersenneTwister(1842)
    @testset "Compact NMS matches every native message and diagnostic" begin
        problems=(mixed_problem(native.RC),(;code=frame_plan.code,fixed=frame_plan.physical.fixed,
            fixed_bits=frame_plan.physical.fixed_bits))
        for problem in problems
            plan=jc.prepare(problem.code.check_vars,problem.code.n);n=problem.code.n
            for (V,E) in ((Int16,Int32),(Int32,Int32),(Int64,Int64))
                graph=k.RebeccaGraph(plan,V,E)
                before=deepcopy(graph)
                for llr in (zeros(n),fill(-0.0,n),randn(rng,n).*50)
                    a=pe._initialize_messages_applied(problem,llr)
                    b=k._rebecca_initialize_messages(problem,llr,plan,graph)
                    @test equal_fields(a,b)
                    @test b.q.offsets===b.r.offsets && b.q.offsets!==plan.parity.offsets
                    for iteration in 1:6
                        @test isequal(sweep(a,problem),k._rebecca_message_sweep!(b,problem,plan,graph))
                        @test equal_fields(a,b)
                        if iteration==3
                            llr2=randn(rng,n).*20;retained=copy(b.r.data)
                            pe._rebase_applied_messages!(a,problem,llr2;retention=1.0,factor_counting_weight=1.0)
                            k._rebecca_rebase_messages!(b,problem,llr2,plan,graph)
                            @test equal_fields(a,b)
                            @test isequal(retained,b.r.data)
                        end
                    end
                    @test b.sweeps==6 && b.rebases==1
                end
                @test all(isequal(getfield(before,name),getfield(graph,name)) for name in fieldnames(typeof(graph)))
            end
        end
        problem=first(problems);plan=jc.prepare(problem.code.check_vars,problem.code.n);graph=k.RebeccaGraph(plan)
        values=[0.0,-0.0,nextfloat(0.0),prevfloat(0.0),20.0,-20.0,200.0,-200.0,Inf,-Inf,NaN]
        for trial in 1:32
            a=pe._initialize_messages_applied(problem,zeros(5))
            a.q.data.=rand(rng,values,length(a.q.data));a.r.data.=rand(rng,values,length(a.r.data))
            b=deepcopy(a)
            @test isequal(sweep(a,problem),k._rebecca_message_sweep!(b,problem,plan,graph))
            @test equal_fields(a,b)
        end
        @test_throws DimensionMismatch k._rebecca_initialize_messages(problem,zeros(4),plan,graph)
        @test_throws ArgumentError k._rebecca_initialize_messages(problem,fill(NaN,5),plan,graph)
        messages=k._rebecca_initialize_messages(problem,zeros(5),plan,graph)
        @test_throws DimensionMismatch k._rebecca_rebase_messages!(messages,problem,zeros(4),plan,graph)
        @test_throws ArgumentError k._rebecca_rebase_messages!(messages,problem,fill(Inf,5),plan,graph)
        empty!(messages.check_buffer)
        @test_throws DimensionMismatch k._rebecca_message_sweep!(messages,problem,plan,graph)
    end
end

function sample(id,context,optimized)
    GC.gc()
    measured=@timed R.decode_variant(id,context;optimized)
    (;result=measured.value,seconds=measured.time,bytes=measured.bytes,
      allocations=Base.gc_alloc_count(measured.gcstats))
end

function test_cases(runtime)
    native=runtime.modules.candidate;records=Any[];timings=Any[]
    pilots="--quick" in ARGS ? ("p05",) : ("p025","p05","p15")
    variants=(:rebecca_fast_full,:rebecca_point_nms2pass)
    @testset "Existing OFDM REBECCA default runner equivalence" begin
        for pilot in pilots,arbitrary in (false,true)
            println("REBECCA existing runner ",pilot," arbitrary=",arbitrary);flush(stdout)
            context=synthetic_context(runtime,pilot;arbitrary)
            R.prepare_variant!(:rebecca_fast_full,context)
            backend=R._prepare_rebecca_speed!(native,context.plan)
            geometry=R._rebecca_prepared_geometry(backend,context.plan)
            incidence_before=deepcopy(geometry.graph)
            @test eltype(geometry.graph.variables)===Int16
            @test eltype(geometry.graph.variable_edges)===Int32
            @test length(geometry.graph.variables)==43350
            if pilot=="p05" && !arbitrary
                Base.invokelatest(test_messages,native,backend,context.plan)
            end
            for id in variants
                R.prepare_variant!(id,context)
                before=copy(context.waveform)
                raw_decode(id,context;time_limit=120.0)
                raw_decode(id,context;optimized=true,time_limit=120.0)
                R.decode_variant(id,context;optimized=false);R.decode_variant(id,context)
                a=R.decode_variant(id,context;optimized=false)
                b=R.decode_variant(id,context);c=R.decode_variant(id,context;optimized=true)
                @test assert_same(a.raw_result,b.raw_result)===nothing
                @test assert_same(b.raw_result,c.raw_result)===nothing
                @test a.numerical_status===b.numerical_status===c.numerical_status===:completed
                @test a.numerical_valid && b.numerical_valid && c.numerical_valid
                @test a.source_sha256==b.source_sha256==c.source_sha256
                @test a.effective_config.time_limit_seconds==b.effective_config.time_limit_seconds==5.0
                @test a.effective_config.source_path==b.effective_config.source_path
                @test b.effective_config.optimized && !a.effective_config.optimized
                @test b.effective_config.implementation_sources==backend.source_inventory
                @test b.effective_config==c.effective_config
                @test Base.structdiff(a.effective_config,(;optimized=nothing,optimization=nothing))==
                    Base.structdiff(b.effective_config,(;optimized=nothing,optimization=nothing,implementation_sources=nothing))
                @test isequal(context.waveform,before)
                @test R.verify_guard_workspace!(R.state(context).guards[id])
                @test isempty(native.dynamic_scrub_issues(context.plan))
                trace=b.raw_result.trace
                @test trace.message_state_initializations==1 && trace.message_rebases==1
                @test id===:rebecca_fast_full ? trace.full_channel_updates==2 : trace.normalized_minsum_sweeps==6
                arbitrary && id===:rebecca_fast_full && @test trace.normalized_minsum_sweeps==6
                pilot=="p05" && arbitrary && test_observer(id,context)
                push!(records,Dict("variant"=>String(id),"pilot"=>pilot,"arbitrary_input"=>arbitrary,
                    "waveform_sha256"=>context.waveform_sha256,"config_sha256"=>context.config_sha256,
                    "source_sha256"=>b.source_sha256,
                    "status"=>String(b.numerical_status),"bp_sweeps"=>trace.normalized_minsum_sweeps,
                    "equivalent"=>true))
                if "--benchmark" in ARGS && pilot=="p05"
                    repetitions=parse(Int,get(ENV,"REBECCA_SPEED_REPETITIONS","--quick" in ARGS ? "3" : "7"))
                    repetitions>0 || error("REBECCA_SPEED_REPETITIONS must be positive")
                    sample(id,context,false);sample(id,context,true)
                    old=Any[];new=Any[]
                    for repetition in 1:repetitions
                        if isodd(repetition)
                            a=sample(id,context,false);b=sample(id,context,true)
                        else
                            b=sample(id,context,true);a=sample(id,context,false)
                        end
                        @test assert_same(a.result.raw_result,b.result.raw_result)===nothing
                        @test a.result.numerical_status===b.result.numerical_status===:completed
                        push!(old,a);push!(new,b)
                    end
                    before_bytes=round(Int,median(x.bytes for x in old));after_bytes=round(Int,median(x.bytes for x in new))
                    @test after_bytes<before_bytes
                    row=Dict("variant"=>String(id),"arbitrary_input"=>arbitrary,"repetitions"=>repetitions,
                        "before_seconds"=>[x.seconds for x in old],"after_seconds"=>[x.seconds for x in new],
                        "before_bytes"=>before_bytes,"after_bytes"=>after_bytes,
                        "before_allocations"=>round(Int,median(x.allocations for x in old)),
                        "after_allocations"=>round(Int,median(x.allocations for x in new)),
                        "prepared_graph_bytes"=>Base.summarysize(geometry.graph),
                        "prepared_metadata_bytes"=>Base.summarysize(geometry.parity_plan),
                        "waveform_sha256"=>context.waveform_sha256,"status"=>"completed")
                    push!(timings,row)
                    println(id," arbitrary=",arbitrary," ",1000median(x.seconds for x in old)," → ",
                        1000median(x.seconds for x in new)," ms; ",before_bytes," → ",after_bytes," bytes");flush(stdout)
                end
            end
            @test all(isequal(getfield(incidence_before,name),getfield(geometry.graph,name))
                for name in fieldnames(typeof(geometry.graph)))
        end
    end
    output=joinpath(@__DIR__,"validation","--benchmark" in ARGS ?
        "rebecca_runner_speed_benchmark.toml" : "rebecca_runner_speed.toml")
    receipt=Dict("passed"=>true,"julia_version"=>string(VERSION),"julia_threads"=>Threads.nthreads(),
        "blas_threads"=>BLAS.get_num_threads(),"warmup_deadline_seconds"=>120.0,
        "validation_and_measurement_deadline_seconds"=>5.0,"default_optimized"=>true,
        "comparison"=>"all native raw result/state/trace fields use isequal; only solve_seconds and decode_seconds_internal excluded",
        "scope"=>"synthetic registered OFDM inputs; native full and point NMS; not a BER curve or Red replay",
        "timing_boundary"=>"complete existing decode_variant call with native OFDM frontend, guards, tracing and scrub; immutable preparation and JIT excluded",
        "host_scope"=>"shared workstation; unrelated processes may affect latency",
        "native_full_sha256"=>R.REBECCA_FULL_SHA256,"native_point_core_sha256"=>R.REBECCA_POINT_SHA256,
        "implementation_sources"=>R._rebecca_speed_source_inventory(),"cases"=>records,"timings"=>timings)
    mkpath(dirname(output))
    open(output,"w") do io;TOML.print(io,receipt;sorted=true);end
    println("REBECCA receipt: ",output)
end

function main()
    BLAS.set_num_threads(1)
    runtime=F.load_runtime()
    Base.invokelatest(test_cases,runtime)
end
main()
end
