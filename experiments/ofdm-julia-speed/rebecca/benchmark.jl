isdefined(@__MODULE__,:SPEED) || include("common.jl")

function benchmark_cases(native,context)
    shared=context.channel
    repetitions="--quick" in ARGS ? 3 : 7
    rows=Dict{String,Any}[]
    for arbitrary in (false,true)
        fixture=receiver_fixture(native,"p05";arbitrary)
        geometry=SPEED.prepare!(context,fixture.plan)
        original=()->evaluate(native,context,fixture)
        optimized=()->evaluate(native,context,fixture;optimized=true)
        evaluate(native,context,fixture;time_limit=120.0)
        evaluate(native,context,fixture;optimized=true,time_limit=120.0)
        verified=optimized()
        assert_same(original(),verified)
        verified.status===:completed || error("compiled receiver exceeded the native five-second deadline")
        measurement(original);measurement(optimized)
        before=NamedTuple[];after=NamedTuple[]
        for repetition in 1:repetitions
            if isodd(repetition)
                old=measurement(original);new=measurement(optimized)
            else
                new=measurement(optimized);old=measurement(original)
            end
            assert_same(old.result,new.result)
            old.result.status===:completed && new.result.status===:completed ||
                error("measured receiver exceeded the native five-second deadline")
            push!(before,Base.structdiff(old,(;result=nothing)))
            push!(after,Base.structdiff(new,(;result=nothing)))
        end
        row=Dict("arbitrary_input"=>arbitrary,"configuration"=>"p05",
            "received_sha256"=>fixture.received_sha256,"repetitions"=>repetitions,
            "before_seconds"=>[s.seconds for s in before],"after_seconds"=>[s.seconds for s in after],
            "before_median_seconds"=>median(s.seconds for s in before),
            "after_median_seconds"=>median(s.seconds for s in after),
            "before_bytes"=>round(Int,median(s.bytes for s in before)),
            "after_bytes"=>round(Int,median(s.bytes for s in after)),
            "before_allocations"=>round(Int,median(s.allocations for s in before)),
            "after_allocations"=>round(Int,median(s.allocations for s in after)),
            "status"=>"completed","bp_sweeps"=>verified.trace.audit.normalized_minsum_sweeps,
            "full_channel_updates"=>verified.trace.audit.full_channel_updates,
            "bitwise_equivalent"=>true,"prepared_graph_bytes"=>Base.summarysize(geometry.graph),
            "prepared_metadata_bytes"=>Base.summarysize(geometry.parity_plan))
        push!(rows,row)
        println("arbitrary=",arbitrary," ",1000row["before_median_seconds"]," → ",
            1000row["after_median_seconds"]," ms; ",row["before_bytes"]," → ",row["after_bytes"]," bytes")
        flush(stdout)
    end
    receipt=Dict("julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "warmup_deadline_seconds"=>120.0,"measured_deadline_seconds"=>5.0,
        "host_scope"=>"shared workstation; unrelated user processes can affect absolute timings",
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "scope"=>"two synthetic p05 OFDM inputs; no Red replay or BER claim",
        "protocol"=>"warmed alternating fresh complete prepared decodes; full frontend and traces included; static preparation and JIT excluded",
        "source"=>SPEED.source_record(context),"cases"=>rows)
    mkpath(joinpath(@__DIR__,"results"))
    open(joinpath(@__DIR__,"results",shared===nothing ? "benchmark_messages.toml" : "benchmark_shared.toml"),"w") do io
        TOML.print(io,receipt;sorted=true)
    end
end

function install_and_benchmark(native)
    shared="--shared-channel" in ARGS ? channel_overlay(native) : nothing
    context=SPEED.install!(native;channel_overlay=shared)
    Base.invokelatest(benchmark_cases,native,context)
end

function main()
    BLAS.set_num_threads(1)
    native=SPEED.load_native()
    Base.invokelatest(install_and_benchmark,native)
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
