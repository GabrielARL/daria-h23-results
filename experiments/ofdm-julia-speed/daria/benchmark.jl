# Bounded computational comparison, separate from channel/coding performance.
include("test.jl")

function sample_call(f::F) where F
    timed=@timed f()
    (;result=timed.value,seconds=timed.time,bytes=timed.bytes,
        allocations=Base.gc_alloc_count(timed.gcstats))
end

function benchmark_case(f;iterations=5,repetitions=6)
    raw=f.problem
    plan=JC.prepare(raw)
    reference=()->Solver.solve(raw,raw.C0,f.b;plan,config=f.config,iterations,
        early_stop_on_accepted=false)
    candidate=()->Overlay.solve(raw,raw.C0,f.b;plan,config=f.config,iterations,
        early_stop_on_accepted=false)
    a=reference();b=candidate()
    exact(a,b) || error("warmed complete OFDM result differs")
    a.numerical_status==:passed && a.state.steps==iterations ||
        error("the complete fixed update budget was not executed")
    before=NamedTuple[];after=NamedTuple[]
    for index in 1:repetitions
        GC.gc()
        if isodd(index)
            x=sample_call(reference);y=sample_call(candidate)
        else
            y=sample_call(candidate);x=sample_call(reference)
        end
        exact(x.result,y.result) || error("paired complete OFDM result differs")
        push!(before,(;seconds=x.seconds,bytes=x.bytes,allocations=x.allocations))
        push!(after,(;seconds=y.seconds,bytes=y.bytes,allocations=y.allocations))
    end
    digest=IOBuffer()
    for array in (raw.C0,raw.y,f.b)
        write(digest,reinterpret(UInt8,vec(array)))
    end
    Dict("before_seconds"=>median(getproperty.(before,:seconds)),
        "after_seconds"=>median(getproperty.(after,:seconds)),
        "speedup"=>median(getproperty.(before,:seconds))/median(getproperty.(after,:seconds)),
        "before_bytes"=>round(Int,median(getproperty.(before,:bytes))),
        "after_bytes"=>round(Int,median(getproperty.(after,:bytes))),
        "before_allocations"=>round(Int,median(getproperty.(before,:allocations))),
        "after_allocations"=>round(Int,median(getproperty.(after,:allocations))),
        "before_seconds_samples"=>getproperty.(before,:seconds),
        "after_seconds_samples"=>getproperty.(after,:seconds),
        "bitwise_equivalent"=>true,"iterations"=>iterations,
        "code_n"=>raw.nbits,"fft_size"=>size(raw.y,1),
        "ofdm_symbols"=>length(raw.locals),
        "response_slots"=>size(raw.C0,1),
        "decoder_inputs_sha256"=>bytes2hex(sha256(take!(digest))),
        "partial_fft_parts"=>Int(f.modem.partial_fft_parts),
        "ldpc_column_degree"=>raw.code.npc,"ldpc_seed"=>raw.code.seed,
        "channel_counters"=>Dict(string(name)=>a.cache_counters[name] for name in keys(a.cache_counters)),
        "workspace_counters"=>Dict(string(name)=>a.workspace_counters[name] for name in keys(a.workspace_counters)),
        "objective"=>Dict("delta"=>f.config.robust.delta,
            "expected_variance_weight"=>f.config.robust.jc.expected_variance_weight,
            "channel_anchor_weight"=>f.config.robust.jc.channel_anchor_weight,
            "channel_smoothness_weight"=>f.config.robust.jc.channel_smoothness_weight,
            "beta"=>f.config.robust.jc.beta,"rho"=>f.config.robust.jc.rho,
            "channel_kkt_tolerance"=>1e-10,"nonincrease_relative_tolerance"=>1e-10),
        "prior_precision"=>copy(f.config.prior.precision),
        "prior_gain_real"=>real.(f.config.prior.gain),
        "prior_gain_imag"=>imag.(f.config.prior.gain))
end

function benchmark_main()
    BLAS.set_num_threads(1)
    report=Dict{String,Any}("julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "shared_host"=>true,
        "pinned_sources_sha256"=>Dict(string(name)=>OfdmDariaJuliaSpeed.PINNED_SOURCE_SHA256[name]
            for name in keys(OfdmDariaJuliaSpeed.PINNED_SOURCE_SHA256)),
        "scope"=>"fixed synthetic OFDM observations; computational benchmark, no BER or recorded-data claim",
        "protocol"=>"six alternating warmed fresh solve pairs; immutable plan/configuration and frontend excluded; full states and traces included")
    cases=[("n64_three_symbols",()->fixture(nc=64,parts=2,width=1),10),
        ("n1024_five_symbols",()->fixture(nc=1024,symbols=5,parts=2,width=1,
            code_n=10200,code_k=2550,inner_ratio=.2,degree=14,
            code_seed=169616412,crc_bits=16),5)]
    for (name,setup,iterations) in cases
        f=setup()
        result=benchmark_case(f;iterations)
        report[name]=result
        println(name,": ",round(1000result["before_seconds"];digits=3)," -> ",
            round(1000result["after_seconds"];digits=3)," ms; ",
            round(result["speedup"];digits=3),"x; bytes ",result["before_bytes"],
            " -> ",result["after_bytes"])
        flush(stdout)
    end
    mkpath(joinpath(@__DIR__,"validation"))
    open(joinpath(@__DIR__,"validation","benchmark.toml"),"w") do io
        TOML.print(io,report;sorted=true)
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && benchmark_main()
