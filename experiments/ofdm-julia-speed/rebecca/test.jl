using Test
include("common.jl")

# Snapshot event values before the prepared-plan boundary scrubs dynamic state.
# Modem/code objects are checked by identity below; every other event field,
# including local OFDM geometry and returned state, is compared recursively.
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

function observed_decode(native,context,fixture;optimized=false,time_limit=5.0)
    events=Any[]
    first_native=Ref{Any}(nothing)
    observer=function(event,data)
        identities=if hasproperty(data,:native)
            raw=data.native
            event===:problem_materialized && (first_native[]=raw)
            (;physical=data.problem===fixture.plan.physical,
              raw_namedtuple=raw isa NamedTuple,
              retained_native=raw===first_native[],
              modem=raw.m===fixture.plan.modem,code=raw.code===fixture.plan.code,
              local_aliases=all(index->begin
                  local_problem=raw.locals[index]
                  local_problem.m===fixture.plan.modem &&
                      local_problem.code===fixture.plan.code &&
                      local_problem.layout===fixture.plan.layouts[index]
              end,eachindex(raw.locals)),
              fixed_alias=raw.fixed===first(raw.locals).inner_mask,
              fixed_bits_alias=raw.fixed_bits===first(raw.locals).inner_bits)
        else
            NamedTuple()
        end
        push!(events,(;event,value_type=typeof(data),field_types=map(typeof,values(data)),
            identities,snapshot=observer_snapshot(data),data))
    end
    result=evaluate(native,context,fixture;optimized,time_limit,observer)
    (;result,events)
end

function test_observer(native,context,fixture)
    # Compile callbacks and snapshots before testing the unchanged default.
    observed_decode(native,context,fixture;time_limit=120.0)
    observed_decode(native,context,fixture;optimized=true,time_limit=120.0)
    reference=observed_decode(native,context,fixture)
    actual=observed_decode(native,context,fixture;optimized=true)
    @test [event.event for event in reference.events]==[:problem_materialized,:solved,:finished]
    @test [event.event for event in actual.events]==[event.event for event in reference.events]
    @test [event.value_type for event in actual.events]==[event.value_type for event in reference.events]
    @test [event.field_types for event in actual.events]==[event.field_types for event in reference.events]
    @test all(event->all(values(event.identities)),reference.events)
    @test all(event->all(values(event.identities)),actual.events)
    @test assert_same([event.snapshot for event in reference.events],
        [event.snapshot for event in actual.events],"observer")===nothing
    @test reference.events[2].data.result===reference.result===reference.events[3].data.result
    @test actual.events[2].data.result===actual.result===actual.events[3].data.result
    @test reference.result.status===actual.result.status===:completed
    @test assert_same(reference.result,actual.result)===nothing
end

function test_cases(native,context)
    shared=context.channel
    cases="--quick" in ARGS ? ("p05",) : ("p025","p05","p15")
    records=Dict{String,Any}[]
    @testset "OFDM REBECCA fast-full source and message equivalence" begin
        @test SPEED.file_hash(SPEED.NATIVE_SOURCE)==SPEED.NATIVE_SHA256
        for configuration in cases,arbitrary in (false,true)
            println("REBECCA fixture ",configuration," arbitrary=",arbitrary);flush(stdout)
            fixture=receiver_fixture(native,configuration;arbitrary)
            geometry=SPEED.prepare!(context,fixture.plan)
            @test eltype(geometry.graph.variables)==Int16
            @test eltype(geometry.graph.variable_edges)==Int32
            @test length(geometry.graph.variables)==43350
            before=copy(fixture.waveform)
            # Warm both complete boundaries before checking unchanged deadlines.
            evaluate(native,context,fixture;time_limit=120.0)
            evaluate(native,context,fixture;optimized=true,time_limit=120.0)
            reference=evaluate(native,context,fixture)
            actual=evaluate(native,context,fixture;optimized=true)
            repeated=evaluate(native,context,fixture;optimized=true)
            @test assert_same(reference,actual)===nothing
            @test assert_same(actual,repeated)===nothing
            @test actual.status===:completed && actual.numerical_valid
            @test isequal(fixture.waveform,before)
            @test isempty(native.dynamic_scrub_issues(fixture.plan))
            @test actual.trace.audit.full_channel_updates==2
            @test actual.trace.audit.message_state_initializations==1
            @test actual.trace.audit.message_rebases==1
            @test actual.trace.cache_record.numeric_factorizations==2
            @test actual.trace.cache_record.symbolic_analyses==1
            @test actual.trace.workspace_record.bit_workspace_builds==0
            @test actual.trace.audit.daria_parity_updates==0
            @test actual.trace.audit.normalized_minsum_sweeps<=6
            arbitrary && @test actual.trace.audit.normalized_minsum_sweeps==6
            configuration=="p05" && arbitrary && test_observer(native,context,fixture)
            push!(records,Dict("configuration"=>configuration,"arbitrary_input"=>arbitrary,
                "received_sha256"=>fixture.received_sha256,"config_sha256"=>fixture.config_sha256,
                "bp_sweeps"=>actual.trace.audit.normalized_minsum_sweeps,
                "equivalent"=>true,"status"=>string(actual.status)))
        end
    end
    mkpath(joinpath(@__DIR__,"results"))
    receipt=Dict("passed"=>true,"julia_version"=>string(VERSION),
        "warmup_deadline_seconds"=>120.0,"validation_deadline_seconds"=>5.0,
        "scope"=>"synthetic OFDM n1024 registered layouts; not a Red replay or BER curve",
        "comparison"=>"all numerical output/state/trace/audit fields via isequal; only two elapsed-time fields excluded",
        "observer_comparison"=>"p05 arbitrary input: event names, exact field types, native NamedTuple and retained object identities, all non-modem/code event values",
        "source"=>SPEED.source_record(context),"cases"=>records)
    open(joinpath(@__DIR__,"results",shared===nothing ? "tests_messages.toml" : "tests_shared.toml"),"w") do io
        TOML.print(io,receipt;sorted=true)
    end
    if "--benchmark" in ARGS
        include("benchmark.jl")
        benchmark=Base.invokelatest(getfield,@__MODULE__,:benchmark_cases)
        Base.invokelatest(benchmark,native,context)
    end
end

function install_and_test(native)
    shared="--shared-channel" in ARGS ? channel_overlay(native) : nothing
    context=SPEED.install!(native;channel_overlay=shared)
    Base.invokelatest(test_cases,native,context)
end

function main()
    BLAS.set_num_threads(1)
    native=SPEED.load_native()
    Base.invokelatest(install_and_test,native)
end
main()
