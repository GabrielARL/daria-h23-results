using TOML
include(joinpath(@__DIR__,"fixtures.jl"))
include(joinpath(@__DIR__,"test_rebecca_adapter.jl"))
using .CompatibleN1024Fixtures

function rebecca_test_context(fixture)
    rt=fixture.runtime;p=fixture.context.plan;core=rt.core
    accept_word=word -> Bool(core._frame_crc_valid_from_metrics(p.modem,p.code,
                            ifelse.(word,1.0,-1.0),p.payload_length))
    extract=word -> CompatibleN1024Fixtures.payload_from_word(core,p,word)
    (; core,modules=rt.modules,cajode=rt.cajode,plan=p,waveform=fixture.case.waveform,
       original_receiver=fixture.context.receivers.jade,
       noise_power=fixture.case.noise_power,cache=Dict{Symbol,Any}(),
       problem=p.physical,check_vars=p.code.check_vars,fixed=p.physical.fixed,
       fixed_bits=p.physical.fixed_bits,accept_word,payload_from_word=extract,
       case_id=fixture.case.case_id,configuration_id=fixture.context.configuration)
end

function main()
    println("REBECCA integration: loading shared offline runtime");flush(stdout)
    runtime=load_runtime()
    configuration=get!(runtime.contexts,"p05") do
        builder=Base.invokelatest(getfield,runtime.worker,:configuration_context)
        Base.invokelatest(builder,runtime.scaffold,
            runtime.record,runtime.modules,runtime.paper,"n1024-p05")
    end
    degrees=length.(configuration.plan.code.check_vars)
    degree_counts=Dict(string(d)=>count(==(d),degrees) for d in sort!(unique(degrees)))
    println("REBECCA canonical check-degree counts: ",degree_counts);flush(stdout)
    println("REBECCA integration: reconstructing authenticated p05 H2 Red1 18dB frame1");flush(stdout)
    fixture=Base.invokelatest(authenticated_fixture,runtime;
                             pilot="p05",hydrophone=2,capture=1,snr_db=18,frame=1)
    println("REBECCA integration: using receiver context without unused DARIA frontend");flush(stdout)
    context=Base.invokelatest(rebecca_test_context,fixture)
    println("REBECCA integration: original/optimized/repeated equivalence");flush(stdout)
    Base.invokelatest(test_rebecca_fixture,context)
    rows=Any[]
    for id in (:rebecca_point_nms2pass,:rebecca_fast_full)
        for optimized in (false,true)
            result=Base.invokelatest(decode_variant,id,context;optimized)
            score=Base.invokelatest(score_word,fixture,context,result.word)
            push!(rows,Dict("variant"=>string(id),"optimized"=>optimized,
                "decode_seconds"=>result.decode_seconds,"allocated_bytes"=>result.allocated_bytes,
                "gc_seconds"=>result.gc_seconds,"solve_seconds"=>something(result.solve_seconds,NaN),
                "status"=>string(result.numerical_status),"iterations"=>result.iterations_run,
                "payload_errors"=>score.payload_errors,"syndrome"=>score.syndrome,
                "source_sha256"=>result.source_sha256))
        end
    end
    receipt=Dict("case_id"=>context.case_id,"configuration"=>context.configuration_id,
        "check_degree_counts"=>degree_counts,
        "purpose"=>"equivalence and allocation validation; one warmed timing per arm, not population benchmark",
        "passed"=>true,"rows"=>rows)
    output=joinpath(@__DIR__,"rebecca_integration_receipt.toml")
    open(output,"w") do io
        TOML.print(io,receipt;sorted=true)
    end
    println("REBECCA integration passed; receipt: ",output)
end
main()
