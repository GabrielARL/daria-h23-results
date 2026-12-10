using Test, Random, LinearAlgebra, SHA, TOML
import JadeJcade
include("daria_adapter.jl")
using .CompatibleDARIA

function tiny_context(rt; seed=51, cache=Dict{Symbol,Any}())
    core=rt.core
    fs=640.0; fc=24000.0; symbols=3
    modem=JadeJcade.Jade.Modulation(nc=16,np=4,bw=fs/fc,bpc=2,
        pilot_placement=:before_encoding,pilot_ratio=0.0,inner_pilot_ratio=6/7,
        ldpc_scope=:frame,frame_duration_s=symbols*20/fs,frame_ofdm_symbols=symbols,
        frame_crc_bits=0,ldpc_k=21,ldpc_n=84,ldpc_npc=3,ldpc_method=:frame_sparse,
        bp_iterations=4,partial_fft_parts=2,partial_fft_nbands=1,mode=:joint_cz,
        partial_fft_combiner=:anchored,joint_cz_ici_half_width=1,
        residual_cfo_candidates=(0.0,),residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,),sync=false)
    code=core._code(modem); layouts=core._frame_layouts(modem,fs)
    truth=rand(Xoshiro(seed),Bool,JadeJcade.framepayloadbits(modem,fs))
    waveform=JadeJcade.modulate(modem,truth,fc,fs)
    block=core._blocklen(modem)
    for symbol in 1:symbols
        waveform[1+(symbol-1)*block:symbol*block] .*= 0.9cis(0.08symbol)
    end
    waveform .+= 0.001randn(Xoshiro(seed+1),ComplexF64,length(waveform))
    observations=core._frame_observations(modem,waveform,symbols)
    problem=core._joint_cz_problem(modem,code,layouts,observations;cfo=0.0)
    initial=core._joint_cz_initial_state(problem,zeros(problem.nbits))
    channel_llr=core._joint_cz_channel_llrs(problem,initial)
    initial_b=Float64.(channel_llr .< 0)
    initial_b[problem.fixed].=Float64.(problem.fixed_bits[problem.fixed])
    frontend=(input_samples=length(waveform),payload_start=0,payload_samples=length(waveform),
        fs=fs,timing_samples=0.0,time_scale=1.0,frequency_offset_hz=0.0)
    (;cajode=rt.cajode,core,problem,initial_b,channel_llr,waveform,
      noise_power=1e-6,frontend,cache,iterations=2,snr_db=0.0,
      accept_word=word->false,payload_from_word=word->copy(word),case_id="synthetic-$seed")
end

function input_digest(ctx)
    io=IOBuffer()
    for a in (ctx.problem.C0,ctx.initial_b,ctx.problem.y)
        write(io,reinterpret(UInt8,vec(a)))
    end
    write(io,UInt8.(ctx.problem.fixed));write(io,UInt8.(ctx.problem.fixed_bits))
    bytes2hex(sha256(take!(io)))
end

function run_tests(rt)
    LinearAlgebra.BLAS.set_num_threads(1)
    ctx=tiny_context(rt)
    original_digest=input_digest(ctx)
    @test length(variant_ids())==34
    @test recommended_iterations(:speed_s3,ctx)==10
    @test recommended_iterations(:speed_s3,merge(ctx,(snr_db=4.0,)))==50
    @test recommended_iterations(:ls_parity,ctx)==50
    ids=isempty(ARGS) ? variant_ids() : Symbol.(ARGS)
    records=Dict{String,Any}[]
    for id in ids
        println("TESTING ",id); flush(stdout)
        testctx=id==:speed_s3 ? merge(ctx,(iterations=10,)) : ctx
        @testset "$id original/optimized/repeat" begin
            a=decode_variant(id,testctx;optimized=false)
            b=decode_variant(id,testctx;optimized=true)
            c=decode_variant(id,testctx;optimized=true)
            @test a.word==b.word==c.word
            @test a.numerical_status==b.numerical_status==c.numerical_status
            @test a.iterations_run==b.iterations_run==c.iterations_run
            @test a.raw_result.state.C ≈ b.raw_result.state.C rtol=1e-10 atol=1e-11
            @test b.raw_result.state.C == c.raw_result.state.C
            @test a.raw_result.state.x ≈ b.raw_result.state.x rtol=1e-10 atol=1e-11
            @test b.raw_result.state.x == c.raw_result.state.x
            @test input_digest(ctx)==original_digest
            @test a.raw_result.state !== b.raw_result.state
            @test a.raw_result.state.C !== b.raw_result.state.C
            push!(records,Dict("id"=>String(id),"status"=>String(a.numerical_status),
                "iterations"=>a.iterations_run,"original_seconds"=>a.solve_seconds,
                "optimized_seconds"=>b.solve_seconds,"repeat_seconds"=>c.solve_seconds,
                "original_bytes"=>a.allocated_bytes,"optimized_bytes"=>b.allocated_bytes,
                "source_sha256"=>a.source_sha256,"optimized_source_sha256"=>b.source_sha256))
        end
    end
    @testset "cross-frame immutable plan reuse" begin
        a=decode_variant(:normalized,ctx;optimized=true)
        other=tiny_context(rt;seed=99,cache=ctx.cache)
        digest=input_digest(other)
        decode_variant(:normalized,other;optimized=true)
        b=decode_variant(:normalized,ctx;optimized=true)
        @test a.word==b.word
        @test a.raw_result.state.C==b.raw_result.state.C
        @test a.raw_result.state.x==b.raw_result.state.x
        @test input_digest(other)==digest
        @test input_digest(ctx)==original_digest
    end
    open(joinpath(@__DIR__,"daria_unit_results.toml"),"w") do io
        TOML.print(io,Dict("boundary"=>"synthetic compatibility tests; not N1024 speed ranking",
            "fixture_modem_nc"=>16,"fixture_ldpc_n"=>84,"fixture_ldpc_k"=>21,
            "fixture_ofdm_symbols"=>3,"cross_frame_isolation_passed"=>true,
            "correctness_only"=>true,"timings_usable_for_speed_ranking"=>false,
            "tested_variant_count"=>length(records),"registered_variant_count"=>length(variant_ids()),
            "unexercised_variants"=>String.(setdiff(variant_ids(),ids)),
            "passed"=>true,"variants"=>records);sorted=true)
    end
end

if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    package_root=get(ENV,"DARIA_PACKAGE_ROOT","/mnt/c/DARIA_H23")
    holder=Module(gensym(:FrozenDARIATest))
    runtime_source=joinpath(package_root,"app","scaffolds","h2","frozen","daria","runtime","src","CAJODE.jl")
    if !isfile(runtime_source)
        runtime_source=joinpath(@__DIR__,"sources","runtime","cache","daria","runtime","src","CAJODE.jl")
    end
    isfile(runtime_source) || error("DARIA runtime missing; run prepare_sources.py first")
    Base.include(holder,runtime_source)
    cajode=getfield(holder,:CAJODE)
    Base.invokelatest(run_tests,(;cajode,core=cajode.TemporalObjective.Core))
end
