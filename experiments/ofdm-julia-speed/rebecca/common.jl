using LinearAlgebra,Random,Statistics,TOML,SHA
import JadeJcade
include("OfdmRebeccaJuliaSpeed.jl")
const SPEED=OfdmRebeccaJuliaSpeed
const ROOT=SPEED.REPOSITORY_ROOT

function receiver_fixture(native,configuration;arbitrary=false)
    config=joinpath(ROOT,"rebecca","archive","consolidated","runs",
        "r3-rebecca-droot-single-sweep-approx-red-curve-001-a2","frozen","sonique",
        "research","jade","experiments","two_lfm","configs","n1024-$configuration.toml")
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
    receiver.code=native.RC._code(receiver)
    campaign=parsed["campaign"]
    payload_nbits=Int(campaign["payload_bits"])
    fc=Float64(campaign["modem_fc"]);fs=Float64(campaign["modem_fs"])
    plan=Base.invokelatest(native.prepare_registered_plan,receiver,payload_nbits,fc,fs)
    payload=bitrand(MersenneTwister(4),payload_nbits)
    clean=ComplexF64.(JadeJcade.modulate(receiver,payload,fc,fs))
    noise_power=mean(abs2,clean)/10.0^(18/10)
    waveform=if arbitrary
        ComplexF64[complex(sin(.137index)+.31cos(.071index),
            cos(.173index)-.23sin(.053index)) for index in eachindex(clean)]
    else
        rng=MersenneTwister(10004)
        clean .+ sqrt(noise_power/2).*(randn(rng,length(clean)).+im.*randn(rng,length(clean)))
    end
    (;plan,waveform,noise_power,payload,configuration,arbitrary,
      config_path=relpath(config,ROOT),config_sha256=SPEED.file_hash(config),
      received_sha256=bytes2hex(sha256(reinterpret(UInt8,waveform))))
end

function assert_same(a,b,path="result")
    if a isa AbstractArray && b isa AbstractArray
        axes(a)==axes(b) || error("shape differs at $path")
        if eltype(a)<:Number && eltype(b)<:Number
            isequal(a,b) || error("values differ at $path")
        else
            for index in eachindex(a,b);assert_same(a[index],b[index],"$path[$index]");end
        end
    elseif a isa NamedTuple && b isa NamedTuple
        keys(a)==keys(b) || error("fields differ at $path")
        for key in keys(a)
            # Runtime measurements necessarily differ; all status, stopping,
            # numerical diagnostics, histories and raw messages must agree.
            key in (:solve_seconds,:decode_seconds_internal) && continue
            assert_same(a[key],b[key],"$path.$key")
        end
    elseif a isa Tuple && b isa Tuple
        length(a)==length(b) || error("length differs at $path")
        for index in eachindex(a,b);assert_same(a[index],b[index],"$path[$index]");end
    elseif a isa Union{Number,Symbol,AbstractString,Nothing,Missing}
        isequal(a,b) || error("value differs at $path")
    else
        fieldnames(typeof(a))==fieldnames(typeof(b)) || error("state fields differ at $path")
        for key in fieldnames(typeof(a));assert_same(getfield(a,key),getfield(b,key),"$path.$key");end
    end
    nothing
end

function channel_overlay(native)
    include(joinpath(@__DIR__,"..","daria","OfdmDariaJuliaSpeed.jl"))
    module_value=Base.invokelatest(getfield,@__MODULE__,:OfdmDariaJuliaSpeed)
    installer=Base.invokelatest(getfield,module_value,:install!)
    Base.invokelatest(installer,native.S2)
end

function evaluate(native,context,fixture;optimized=false,time_limit=5.0,observer=nothing)
    optimized ? SPEED.decode_prepared(context,fixture.plan,fixture.waveform;
        noise_power=fixture.noise_power,time_limit,observer) :
        Base.invokelatest(native.decode_prepared,fixture.plan,fixture.waveform;
            noise_power=fixture.noise_power,time_limit,observer)
end

function measurement(f::F) where F
    GC.gc()
    sample=@timed f()
    (;result=sample.value,seconds=sample.time,bytes=sample.bytes,
      allocations=Base.gc_alloc_count(sample.gcstats),gc_seconds=sample.gctime)
end
