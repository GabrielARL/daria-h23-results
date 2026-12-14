using Test, LinearAlgebra, SHA, TOML
include("fixtures.jl")
include("synthetic_fixture.jl")
include(joinpath(CompatibleN2048Fixtures.BASE,"iris_adapter.jl"))
const F=CompatibleN2048Fixtures
BLAS.set_num_threads(1)

function run_tests(runtime)
    rows=Dict{String,Any}[]
    @testset "N2048 registered geometry and N1024 rejection" begin
        @test VERSION==v"1.12.6"
        @test Threads.nthreads()==BLAS.get_num_threads()==1
        @test_throws ErrorException F.authenticated_fixture(runtime)
        @test_throws ArgumentError iris_n2048_fixture(runtime.core;pilot="p99")
        for pilot in ("p025","p05","p15")
            path=joinpath(@__DIR__,"configs","n2048-r05-$pilot.toml")
            c=TOML.parsefile(path)
            @test F.sha_file(path)==F.CONFIG_SHA[pilot]
            @test F.validate_geometry(c["modem"],c["campaign"]["payload_bits"],pilot)
            for (key,value) in (("nc",1024),("np",256),("ldpc_n",10200),("ldpc_k",5100),("frame_ofdm_symbols",5))
                old=deepcopy(c["modem"]);old[key]=value
                @test_throws ErrorException F.validate_geometry(old,c["campaign"]["payload_bits"],pilot)
            end
            @test_throws ErrorException F.validate_geometry(c["modem"],4834,pilot)
            configured=F.configuration_context(runtime,pilot)
            @test configured.code.n==12240 && configured.code.k==6120
            @test length(configured.plan.layouts)==3
            @test configured.settings.nbits==F.PAYLOAD_BITS[pilot]
            positions=runtime.core._message_pilot_positions(configured.plan.modem,configured.code.k)
            @test length(positions)==F.KNOWN_BITS[pilot]
            coordinates=[configured.code.invperm[configured.code.n-configured.code.k+p] for p in positions]
            @test length(unique(coordinates))==length(positions)
            @test all(i->1<=i<=12240,coordinates)
            push!(rows,Dict("pilot"=>pilot,"code_n"=>configured.code.n,"code_k"=>configured.code.k,
                "symbols"=>3,"payload_bits"=>configured.settings.nbits,"known_bits"=>length(positions),
                "graph_sha256"=>configured.graph.parity_sha256,"config_sha256"=>F.CONFIG_SHA[pilot]))
        end
    end
    checks=Dict{String,Any}[];retained=nothing;retained_copy=nothing
    @testset "N2048 full native and optimized IRIS equivalence" begin
        @test CompatibleIRIS.verify_sources()
        for pilot in ("p025","p05","p15"),noise in (.03,1.)
            fixture=iris_n2048_fixture(runtime.core;pilot,noise)
            context=fixture.context;prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,context)
            @test context.plan.code.n==prepared.code.n==12240
            @test context.plan.code.k==prepared.code.k==6120
            @test context.payload_length==F.PAYLOAD_BITS[pilot]
            @test count(context.fixed)==F.KNOWN_BITS[pilot]
            @test length(prepared.layouts)==3
            @test prepared.modem.nc==2048 && prepared.modem.baseline_likelihood===:legacy
            before=copy(context.waveform)
            native=CompatibleIRISAdapter.decode_variant(:iris_bp,context;optimized=false)
            scratch=deepcopy(prepared.modem.bp_scratch)
            optimized=CompatibleIRISAdapter.decode_variant(:iris_bp,context;optimized=true)
            @test isequal(native.raw_result,optimized.raw_result)
            for field in keys(native.raw_result)
                @test isequal(getproperty(native.raw_result,field),getproperty(optimized.raw_result,field))
            end
            for field in fieldnames(typeof(scratch))
                @test isequal(getproperty(scratch,field),getproperty(prepared.modem.bp_scratch,field))
            end
            @test isequal(native.word,optimized.word)
            @test isequal(native.payload,optimized.payload)
            @test native.numerical_valid && optimized.numerical_valid
            @test isequal(before,context.waveform)
            raw=optimized.raw_result
            @test 1<=raw.decoder_calls<=4
            @test raw.decoder_iterations<=8raw.decoder_calls
            @test all(r->!r.strict,raw.rounds[1:end-1])
            @test length(raw.rounds)==4 || last(raw.rounds).strict
            first_strict=findfirst(r->r.strict,raw.rounds)
            expected=first_strict===nothing ? argmin([r.syndrome for r in raw.rounds]) : first_strict
            @test raw.selected_round==raw.rounds[expected].round
            if retained===nothing
                retained=optimized.raw_result;retained_copy=deepcopy(retained)
            end
            @test isequal(retained,retained_copy)
            push!(checks,Dict("pilot"=>pilot,"synthetic_noise"=>noise,"native_raw_exact"=>true,
                "bp_scratch_exact"=>true,"decisions_exact"=>true,"input_unchanged"=>true,
                "decoder_calls"=>raw.decoder_calls,"decoder_iterations"=>raw.decoder_iterations,
                "selected_round"=>raw.selected_round,"strict"=>raw.rounds[expected].strict))
            GC.gc(true)
        end
        @test CompatibleIRIS.verify_sources()
        @test any(r->r["decoder_calls"]==4,checks)
        @test any(r->r["decoder_calls"]==1 && r["strict"],checks)
    end
    result=Dict("status"=>"passed","N"=>2048,"rate"=>"1/2","julia_version"=>string(VERSION),
        "scope"=>"configuration/pilot geometry and synthetic corrected-waveform equivalence only",
        "canonical_input_delivery_verified"=>false,"production_preflight_passed"=>false,"campaign_launched"=>false,
        "runtime_geometries"=>rows,"synthetic_equivalence_checks"=>checks,
        "native_sources_unchanged"=>true,"test_sha256"=>F.sha_file(@__FILE__),
        "fixture_sha256"=>F.sha_file(joinpath(@__DIR__,"fixtures.jl")),
        "synthetic_fixture_sha256"=>F.sha_file(joinpath(@__DIR__,"synthetic_fixture.jl")))
    output=ENV["N2048_GEOMETRY_TEST_RECEIPT"]
    ispath(output) && error("Refusing to replace test evidence")
    open(output,"w") do io;TOML.print(io,result;sorted=true);end
    println("N2048_GEOMETRY_IRIS_EQUIVALENCE_PASSED")
end

runtime=F.load_runtime()
Base.invokelatest(run_tests,runtime)
