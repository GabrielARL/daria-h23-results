using Test, LinearAlgebra, TOML
import JadeJcade
include("iris_adapter.jl")
include("iris_speed_receiver_fixture.jl")
BLAS.set_num_threads(1)

function iris_speed_test_receiver()
    core=JadeJcade.ReceiverCore
    rows=Any[]
    @testset "Existing corrected-waveform IRIS runner equivalence" begin
        @test CompatibleIRIS.verify_sources()
        @test CompatibleIRISAdapter.available_variants()==(:iris_bp,:ofdm_bp_feedback_ici)
        retained=nothing; retained_copy=nothing
        for full in (false,true)
            fixture=iris_receiver_fixture(core;full,noise=1.)
            context=fixture.context
            prepared=CompatibleIRISAdapter.prepare_variant!(:ofdm_bp_feedback_ici,context)
            @test prepared.code.n==(full ? 10200 : 512)
            @test prepared.modem.bp_scratch===nothing
            @test CompatibleIRIS.install!(prepared.runtime)===prepared.runtime
            samples=copy(context.waveform)
            for likelihood in (:legacy,:pilot_variance),width in (1,0)
                prepared.modem.baseline_likelihood=likelihood
                parameters=Base.invokelatest(Base.invokelatest(getfield,prepared.runtime,:_ofdm_bp_feedback_ici_parameters);
                    ici_half_width=width)
                args=(prepared.runtime,prepared.modem,context.waveform)
                expected=CompatibleIRIS.decode_waveform(args...;fs=context.fs,
                    payload_nbits=context.payload_length,parameters,optimized=false)
                scratch=deepcopy(prepared.modem.bp_scratch)
                actual=CompatibleIRIS.decode_waveform(args...;fs=context.fs,
                    payload_nbits=context.payload_length,parameters,optimized=true)
                @test keys(actual)==keys(expected)
                for name in keys(expected)
                    @test isequal(getproperty(actual,name),getproperty(expected,name))
                end
                for name in fieldnames(typeof(scratch))
                    @test isequal(getproperty(prepared.modem.bp_scratch,name),getproperty(scratch,name))
                end
                @test isequal(context.waveform,samples)
                @test actual.decoder_calls<=4 && actual.decoder_iterations<=32
                @test actual.decoder_calls==length(actual.rounds)
                @test actual.decoder_calls==4
                if retained===nothing
                    retained=actual; retained_copy=deepcopy(actual)
                end
                @test isequal(retained,retained_copy)
                push!(rows,Dict("code_n"=>prepared.code.n,"likelihood"=>string(likelihood),
                    "ici_half_width"=>width,"waveform_sha256"=>fixture.input_hash,
                    "decoder_calls"=>actual.decoder_calls,"decoder_iterations"=>actual.decoder_iterations,
                    "outputs_bitwise_equal"=>true,"bp_scratch_fields_exact"=>true))
            end
            # Exercise the actual common adapter, including native front-end
            # materialization, extraction and the ordinary optimized default.
            prepared.modem.baseline_likelihood=:legacy
            native=CompatibleIRISAdapter.decode_variant(:ofdm_bp_feedback_ici,context;optimized=false)
            optimized=CompatibleIRISAdapter.decode_variant(:ofdm_bp_feedback_ici,context)
            @test isequal(optimized.raw_result,native.raw_result)
            @test isequal(optimized.word,native.word)
            @test isequal(optimized.payload,native.payload)
            @test optimized.effective_config.optimized
            @test optimized.numerical_valid && native.numerical_valid
            pins=optimized.effective_config.source_pin_inventory
            @test pins===native.effective_config.source_pin_inventory
            @test pins.native_sha256==Dict(CompatibleIRIS.SOURCE_HASHES)
            for (name,digest) in pins.helper_sha256
                @test bytes2hex(sha256(read(joinpath(@__DIR__,name))))==digest
            end
        end
        # Native construction must preserve all registered pilot geometries.
        runtime=CompatibleIRIS.load_runtime(core)
        shared_cache=Dict{Symbol,Any}()
        prepared_geometries=Any[]
        for (ratio,payload_length) in ((250/2550,2284),(.2,2024),(.6,1004))
            fixture=iris_receiver_fixture(core;full=true,inner_pilot_ratio=ratio)
            modem=CompatibleIRISAdapter.native_modulation(runtime,fixture.context.original_receiver)
            geometry=CompatibleIRISAdapter.validate_geometry(runtime,modem,fixture.context)
            @test geometry.code.n==10200
            @test fixture.context.payload_length==payload_length
            @test geometry.layouts[1].bit_indices==fixture.context.plan.layouts[1].bit_indices
            context=merge(fixture.context,(;cache=shared_cache))
            prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,context)
            @test prepared===CompatibleIRISAdapter.prepare_variant!(:ofdm_bp_feedback_ici,context)
            @test prepared.modem.inner_pilot_ratio==ratio
            @test all(previous->previous.modem!==prepared.modem,prepared_geometries)
            push!(prepared_geometries,prepared)
        end
        @test length(shared_cache[:iris_adapter_states])==3
        early=iris_receiver_fixture(core;noise=.03)
        expected=CompatibleIRISAdapter.decode_variant(:ofdm_bp_feedback_ici,early.context;optimized=false)
        actual=CompatibleIRISAdapter.decode_variant(:ofdm_bp_feedback_ici,early.context)
        @test isequal(actual.raw_result,expected.raw_result)
        @test actual.raw_result.decoder_calls==1
        @test first(actual.raw_result.rounds).strict
        @test actual.payload==early.payload
    end
    receipt=Dict("passed"=>true,"scope"=>"existing corrected-waveform adapter and native frontend; synthetic deterministic complete frames",
        "bp"=>"native unchanged including continuation and half-width-zero delegation",
        "rows"=>rows)
    output=get(ENV,"IRIS_SPEED_RECEIVER_RECEIPT",joinpath(@__DIR__,"validation","iris_speed_receiver.toml"))
    mkpath(dirname(output))
    open(output,"w") do io
        TOML.print(io,receipt;sorted=true)
    end
    println("IRIS receiver receipt: ",output)
end

iris_speed_test_receiver()
