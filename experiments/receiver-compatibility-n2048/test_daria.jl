using Test, LinearAlgebra, SHA, TOML, Serialization
include("daria_adapter.jl")
include("synthetic_fixture.jl")
const F=CompatibleN2048Fixtures
const D=CompatibleN2048DARIA
const S=S2LogCampaign
BLAS.set_num_threads(1)

function run_tests(runtime)
    output=ENV["N2048_DARIA_TEST_OUTPUT"]
    ispath(output) && error("Refusing to overwrite DARIA test evidence")
    mkpath(output)
    rows=Dict{String,Any}[]
    @testset "N2048 DARIA full 50-step native/owned equivalence" begin
        @test Threads.nthreads()==BLAS.get_num_threads()==1
        for pilot in ("p025","p05","p15")
            println("DARIA_SYNTHETIC_BEGIN ",pilot);flush(stdout)
            configured=F.configuration_context(runtime,pilot)
            synthetic=iris_n2048_fixture(runtime.core;pilot,noise=.03)
            geometry=configured.geometry
            diagnostics=(;acquired=true,payload_samples=geometry.payload_samples,
                input_samples=length(synthetic.context.waveform),timing_samples=0.,
                time_scale=1.,frequency_offset_hz=0.)
            case=(;case_id="synthetic-n2048-"*pilot,bits=synthetic.payload,
                waveform=synthetic.context.waveform,diagnostics,noise_power=.03^2)
            fixture=(;runtime,context=configured,case,rate="1/2",truth=copy(synthetic.payload),
                identity=Dict("snr_db"=>30.))
            c=D.prepare(fixture)
            @test c.ctx.problem.nbits==12240 && c.ctx.code.k==6120
            @test count(c.ctx.fixed)==F.KNOWN_BITS[pilot]
            @test S.validate_config(c.record)
            before=F.input_digest(c.ctx)
            native=@timed D.solve(c;optimized=false)
            optimized=@timed D.solve(c;optimized=true)
            @test S.validate_raw(native.value)
            @test S.validate_raw(optimized.value)
            @test S.scientific_equal(S.portable(native.value),S.portable(optimized.value))
            @test F.input_digest(c.ctx)==before
            @test S.LG.configuration_record(c.config)==c.record
            raw=S.portable(optimized.value)
            path=joinpath(output,pilot*".jls")
            saved=(;scope="synthetic implementation test only",pilot,N=2048,rate="1/2",
                input_sha256=before,configuration=c.record,initial_C0=copy(c.ctx.problem.C0),
                initial_b0=copy(c.ctx.initial_b),raw)
            digest=S.write_state(path,saved)
            @test S.scientific_equal(open(deserialize,path),saved)
            push!(rows,Dict("pilot"=>pilot,"native_owned_full_state_exact"=>true,
                "input_unchanged"=>true,"lossless_readback_exact"=>true,"iterations"=>50,
                "native_seconds"=>native.time,"owned_seconds"=>optimized.time,
                "owned_allocated_bytes"=>optimized.bytes,"state_bytes"=>filesize(path),
                "state_sha256"=>digest,"input_sha256"=>before))
            println("DARIA_SYNTHETIC_PASSED ",pilot);flush(stdout)
            c=nothing;native=nothing;optimized=nothing;raw=nothing;saved=nothing;GC.gc(true)
        end
    end
    S.write_toml(joinpath(output,"receipt.toml"),Dict("status"=>"passed","N"=>2048,"rate"=>"1/2",
        "scope"=>"synthetic corrected-waveform implementation test only; no Red production cases",
        "production_preflight_passed"=>false,"campaign_launched"=>false,"checks"=>rows,
        "test_sha256"=>F.sha_file(@__FILE__),"adapter_sha256"=>F.sha_file(joinpath(@__DIR__,"daria_adapter.jl"))))
    println("N2048_DARIA_EQUIVALENCE_PASSED");flush(stdout)
end
runtime=F.load_runtime()
Base.invokelatest(run_tests,runtime)
