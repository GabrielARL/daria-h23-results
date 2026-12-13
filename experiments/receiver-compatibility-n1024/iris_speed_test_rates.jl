using Test, LinearAlgebra, SHA, TOML
import JadeJcade
include("iris_adapter.jl")
include("iris_speed_receiver_fixture.jl")
BLAS.set_num_threads(1)

"""Expanded exact implementation checks, not a BER campaign or timing benchmark.

All waveforms are deterministic synthetic fixtures. A receipt is written only
when IRIS_SPEED_RATES_RECEIPT names a new file, so the prior validation receipts
cannot be overwritten by an ordinary test invocation.
"""
function iris_speed_test_rates()
    core=JadeJcade.ReceiverCore
    rows=Dict{String,Any}[]
    geometries=Dict{String,Any}[]
    retained=Ref{Any}(nothing)
    retained_copy=Ref{Any}(nothing)
    shared_cache=Dict{Symbol,Any}()
    noisy=Dict{Rational{Int},Any}()
    reached_three=Dict(rate=>false for rate in (1//4,1//2))
    prepared_geometries=Any[]

    function check_pair(fixture, likelihood, width, updates, label)
        context=fixture.context
        prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,context)
        prepared.modem.baseline_likelihood=likelihood
        parameters=Base.invokelatest(
            Base.invokelatest(getfield,prepared.runtime,:_ofdm_bp_feedback_ici_parameters);
            ici_half_width=width,feedback_updates=updates)
        samples=copy(context.waveform)
        expected=CompatibleIRIS.decode_waveform(prepared.runtime,prepared.modem,context.waveform;
            fs=context.fs,payload_nbits=context.payload_length,parameters,optimized=false)
        scratch=deepcopy(prepared.modem.bp_scratch)
        actual=CompatibleIRIS.decode_waveform(prepared.runtime,prepared.modem,context.waveform;
            fs=context.fs,payload_nbits=context.payload_length,parameters,optimized=true)
        @test keys(actual)==keys(expected)
        for name in keys(expected)
            @test isequal(getproperty(actual,name),getproperty(expected,name))
        end
        @test isequal(actual,expected)
        for name in fieldnames(typeof(scratch))
            @test isequal(getproperty(prepared.modem.bp_scratch,name),getproperty(scratch,name))
        end
        @test isequal(context.waveform,samples)
        @test actual.decoder_calls==length(actual.rounds)
        @test actual.decoder_calls<=updates+1
        @test actual.decoder_iterations<=8actual.decoder_calls
        @test all(record->all(isfinite,record.metrics),actual.rounds)
        if retained[]===nothing
            retained[]=actual
            retained_copy[]=deepcopy(actual)
        end
        @test isequal(retained[],retained_copy[])
        push!(rows,Dict("case"=>label,"code_n"=>prepared.code.n,"code_k"=>prepared.code.k,
            "known_pilot_bits"=>count(context.fixed),"payload_bits"=>context.payload_length,
            "likelihood"=>string(likelihood),"ici_half_width"=>width,
            "feedback_updates_requested"=>updates,"decoder_calls"=>actual.decoder_calls,
            "decoder_iterations"=>actual.decoder_iterations,"selected_round"=>actual.selected_round,
            "strict"=>any(record->record.strict,actual.rounds),
            "waveform_sha256"=>fixture.input_hash,"all_raw_fields_exact"=>true,
            "bp_scratch_fields_exact"=>true,"waveform_unchanged"=>true))
        actual
    end

    @testset "IRIS-BP rate-1/4 and rate-1/2 exact equivalence" begin
        @test CompatibleIRIS.verify_sources()
        @test_throws ArgumentError iris_receiver_fixture(core;code_rate=1//3)
        # The stored hashes predate this extension and pin the old defaults.
        short=iris_receiver_fixture(core;noise=1.)
        @test short.input_hash=="9c72cb62e9941c035a8ac4e04597b35c95b7c6ee60e0ac5c0d3208dabce3949f"
        default_full=iris_receiver_fixture(core;full=true,noise=1.)
        @test default_full.input_hash=="fdd81654e0e8a74e380d3c30efd7dc7fa8593c6219909d5759020d33de9e1a3c"
        explicit_quarter=iris_receiver_fixture(core;full=true,code_rate=1//4,noise=1.)
        @test isequal(default_full.context.waveform,explicit_quarter.context.waveform)
        @test isequal(default_full.word,explicit_quarter.word)
        @test isequal(default_full.payload,explicit_quarter.payload)

        @testset "All pilot geometries and isolated per-plan cache" begin
            for rate in (1//4,1//2),known in (250,510,1530)
                k=rate==1//4 ? 2550 : 5100
                fixture=iris_receiver_fixture(core;full=true,code_rate=rate,
                    inner_pilot_ratio=known/k,noise=1.)
                context=merge(fixture.context,(;cache=shared_cache))
                fixture=merge(fixture,(;context))
                prepared=CompatibleIRISAdapter.prepare_variant!(:iris_bp,context)
                @test prepared===CompatibleIRISAdapter.prepare_variant!(:ofdm_bp_feedback_ici,context)
                @test prepared.code.n==10200
                @test prepared.code.k==k
                @test context.payload_length==k-known-16
                @test count(context.fixed)==known
                @test length(prepared.layouts)==5
                @test prepared.modem.inner_pilot_ratio==known/k
                @test all(previous->previous.modem!==prepared.modem,prepared_geometries)
                @test all(previous->previous.code!==prepared.code,prepared_geometries)
                @test prepared.source_pin_inventory.native_sha256==Dict(CompatibleIRIS.SOURCE_HASHES)
                for name in (:active,:pilot_idx,:pilot_syms,:coded_idx,:bit_indices)
                    for (layout,expected) in zip(prepared.layouts,context.plan.layouts)
                        @test isequal(getproperty(layout,name),getproperty(expected,name))
                    end
                end
                push!(prepared_geometries,prepared)
                push!(geometries,Dict("code_n"=>10200,"code_k"=>k,"known_pilot_bits"=>known,
                    "payload_bits"=>context.payload_length,"ofdm_symbols"=>5,
                    "native_geometry_exact"=>true,"distinct_modem_and_code"=>true))
                known==510 && (noisy[rate]=fixture)
            end
            @test length(shared_cache[:iris_adapter_states])==6
        end

        @testset "Full-rate stress, delegated width zero and no feedback" begin
            for rate in (1//4,1//2),likelihood in (:legacy,:pilot_variance)
                fixture=noisy[rate]
                actual=check_pair(fixture,likelihood,1,3,"stress")
                reached_three[rate]|=actual.decoder_calls==4
                delegated=check_pair(fixture,likelihood,0,3,"width_zero_delegation")
                @test delegated.parameters.feedback_updates==3
                nofeedback=check_pair(fixture,likelihood,1,0,"feedback_updates_zero")
                @test nofeedback.decoder_calls==1
                @test only(nofeedback.rounds).round==0
                # Exercise public adapter extraction as well as raw candidates.
                context=fixture.context
                native=CompatibleIRISAdapter.decode_variant(:iris_bp,context;optimized=false)
                optimized=CompatibleIRISAdapter.decode_variant(:ofdm_bp_feedback_ici,context)
                @test isequal(optimized.raw_result,native.raw_result)
                @test isequal(optimized.word,native.word)
                @test isequal(optimized.payload,native.payload)
                @test optimized.numerical_valid && native.numerical_valid
                @test optimized.effective_config.optimized
                @test optimized.effective_config.source_pin_inventory===native.effective_config.source_pin_inventory
                @test isequal(retained[],retained_copy[])
            end
            @test reached_three[1//4]
            @test reached_three[1//2]
        end

        @testset "Early strict round zero at each rate" begin
            for rate in (1//4,1//2)
                fixture=iris_receiver_fixture(core;full=true,code_rate=rate,noise=.03)
                actual=check_pair(fixture,:legacy,1,3,"early_round_zero")
                @test actual.decoder_calls==1
                @test first(actual.rounds).strict
                word=BitVector(actual.selected_lpost_metric .> 0)
                @test fixture.context.payload_from_word(word)==fixture.payload
            end
        end
        @test isequal(retained[],retained_copy[])
        @test CompatibleIRIS.verify_sources()
    end

    receipt=Dict("passed"=>true,"julia_version"=>string(VERSION),
        "scope"=>"deterministic synthetic full frames; exact implementation equivalence, not Red replay or BER evidence",
        "fixture_seed"=>1211,"code_rates"=>["1/4","1/2"],
        "all_pilot_geometries"=>geometries,"rows"=>rows,
        "native_sources_unchanged"=>true,"retained_results_unchanged"=>true,
        "three_feedback_updates_exercised_at_both_rates"=>all(values(reached_three)),
        "native_source_sha256"=>Dict(CompatibleIRIS.SOURCE_HASHES),
        "test_source_sha256"=>bytes2hex(sha256(read(@__FILE__))),
        "fixture_source_sha256"=>bytes2hex(sha256(read(joinpath(@__DIR__,"iris_speed_receiver_fixture.jl")))))
    output=get(ENV,"IRIS_SPEED_RATES_RECEIPT","")
    if !isempty(output)
        ispath(output) && error("refusing to overwrite an existing rates receipt: $output")
        mkpath(dirname(output))
        open(output,"w") do io
            TOML.print(io,receipt;sorted=true)
        end
        println("IRIS rates receipt: ",output)
    end
    receipt
end

iris_speed_test_rates()
