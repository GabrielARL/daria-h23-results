# Run on the canonical host; never writes replacement reference hashes or solves receivers.
# julia --project=SOURCE export_h3_half_canonical_inputs.jl SOURCE DATA CONFIGS REQUEST OUTPUT
using SHA, TOML, Random, Statistics, LinearAlgebra, FFTW, Dates
length(ARGS)==5 || error("usage: SOURCE DATA CONFIGS REQUEST OUTPUT")
const SOURCE,DATA,CONFIGS,REQUEST,OUT=abspath.(ARGS)
const RUNNER=joinpath(SOURCE,"scripts","run_paper_curve_completion.jl")
sha(path)=bytes2hex(open(sha256,path))
sha(RUNNER)=="5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611" || error("Canonical generator source changed")
ENV["PAPER_FILL_CONFIG_ROOT"]=CONFIGS
include(RUNNER)
const P=PaperCurveCompletion
const REQ=TOML.parsefile(REQUEST)
const FIVE=("payload","transmitted","replayed","noise","received")
REQ["ofdm_n"]==1024 && REQ["rate_numerator"]==1 && REQ["rate_denominator"]==2 && REQ["hydrophone"]==3 || error("Wrong request")
const REQUEST_SHA=sha(REQUEST)
ispath(OUT) && error("Output must be a fresh directory")
mkpath(joinpath(OUT,"objects"));mkpath(joinpath(OUT,"cases"))
BLAS.set_num_threads(1);FFTW.set_num_threads(1)
Threads.nthreads()==1 || error("Use JULIA_NUM_THREADS=1")

function persist(path,value)
    ispath(path) && error("Refusing overwrite")
    open(path*".tmp","w") do io;TOML.print(io,value;sorted=true);flush(io);end
    mv(path*".tmp",path)
end
function blob(values,dtype)
    data=dtype=="UInt8" ? UInt8.(values) : collect(reinterpret(UInt8,ComplexF64.(values)))
    digest=bytes2hex(sha256(data));relative="objects/"*digest*".bin";path=joinpath(OUT,relative)
    if isfile(path)
        sha(path)==digest || error("Stored blob changed")
    else
        write(path*".tmp",data);mv(path*".tmp",path)
    end
    Dict("path"=>relative,"sha256"=>digest,"bytes"=>length(data),"elements"=>length(values),
        "dtype"=>dtype,"endianness"=>Base.ENDIAN_BOM==0x04030201 ? "little" : "big",
        "storage_order"=>"column-major","shape"=>[length(values)])
end
function export_cases(backend,paper)
    support,lfm=paper.support,paper.lfm
    state=nothing;measured=nothing;geometry=nothing;schedule=nothing;pilot_guard=nothing
    lastconfig="";lastcapture=0;clean=nothing;case_hashes=Dict{String,String}()
    clean_cache=Dict{Int,Any}()
    for id in REQ["case_ids"]
        m=match(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h3-f([0-9]{2})$",id)
        m===nothing && error("Invalid case ID")
        pilot=m[1];snr=parse(Int,m[2]);capture=parse(Int,m[3]);frame=parse(Int,m[4]);config="n1024-r05-"*pilot
        expected=REQ["cases"][id]
        if config!=lastconfig
            state=P.receiver_state(config,paper,backend)
            spec=P.CONFIGS[config]
            spec.config_sha256==expected["configuration_sha256"] || error("Config changed")
            g=state.settings.config["lfm"]
            geometry=lfm.Geometry(fs=state.settings.fs,chirp_samples=Int(g["chirp_samples"]),guard_samples=Int(g["guard_samples"]),bandwidth=Float64(g["bandwidth_fraction"]))
            pilot_guard=backend.R.acquisition_guard(state.receivers.jade,state.settings,lfm)
            lastconfig=config;lastcapture=0;empty!(clean_cache)
        end
        if capture!=lastcapture
            entry=backend.R.selected_capture(DATA,capture,support)
            entry.sha256==P.CAPTURE_SHA256[capture] || error("Capture changed")
            measured=support.capture_from_dict(support.capture_data(entry.path);receiver=3,name="red_$capture")
            probe=lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,falses(state.settings.nbits),state.settings.fc,state.settings.fs),geometry)
            schedule=support.snapshots(measured,length(support.channel_input(probe,measured.fs,state.settings.fs)),state.settings.frames)
            lastcapture=capture;empty!(clean_cache);GC.gc(true)
        end
        if !haskey(clean_cache,frame)
            payload_seed=4+100000capture+frame;noise_seed=4+10000000+100000capture+3000+frame
            bits=rand(MersenneTwister(payload_seed),Bool,state.settings.nbits)
            transmitted=lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,bits,state.settings.fc,state.settings.fs),geometry)
            channel_input=support.channel_input(transmitted,measured.fs,state.settings.fs)
            guarded=support.apply_capture(measured,channel_input;snapshot=schedule.starts[frame])
            replayed=support.modem_output(guarded,measured.fs,state.settings.fs)
            unit_noise=randn(MersenneTwister(noise_seed),ComplexF64,length(replayed))
            clean_cache[frame]=(;bits,transmitted,replayed,unit_noise,payload_seed,noise_seed,reference_power=mean(abs2,replayed))
        end
        clean=clean_cache[frame]
        noise_power=clean.reference_power/10.0^(Float64(snr)/10.0)
        noise=sqrt(noise_power).*clean.unit_noise;received=clean.replayed+noise
        arrays=(payload=clean.bits,transmitted=clean.transmitted,replayed=clean.replayed,noise,received)
        for name in FIVE
            actual=name=="payload" ? support.sha_payload(arrays.payload) : support.sha_signal(getproperty(arrays,Symbol(name)))
            actual==expected[name*"_sha256"] || error("Canonical identity failed: $id $name")
        end
        for (key,value) in (("snapshot",schedule.starts[frame]),("payload_seed",clean.payload_seed),
                            ("noise_seed",clean.noise_seed),("payload_bits",length(clean.bits)))
            value==expected[key] || error("Canonical metadata mismatch: $id $key")
        end
        objects=Dict(name=>blob(getproperty(arrays,Symbol(name)),name=="payload" ? "UInt8" : "ComplexF64") for name in FIVE)
        metadata=Dict("case_id"=>id,"request_sha256"=>REQUEST_SHA,"configuration_sha256"=>expected["configuration_sha256"],
            "capture_sha256"=>P.CAPTURE_SHA256[capture],"canonical_identity"=>expected,"arrays"=>objects,
            "noise_power"=>noise_power,"reference_power"=>clean.reference_power,"sample_rate_hz"=>state.settings.fs,
            "graph_sha256"=>state.graph.parity_sha256,"no_receiver_solve"=>true)
        path=joinpath(OUT,"cases",id*".toml");persist(path,metadata);case_hashes[id]=sha(path)
        println("CANONICAL_INPUT_EXPORTED ",length(case_hashes),"/",length(REQ["case_ids"])," ",id);flush(stdout)
    end
    sha(REQUEST)==REQUEST_SHA || error("Request changed")
    persist(joinpath(OUT,"completion.toml"),Dict("status"=>"complete","schema_version"=>1,
        "request_sha256"=>REQUEST_SHA,"case_ids"=>REQ["case_ids"],"cases"=>case_hashes,"ofdm_n"=>1024,
        "code_rate"=>0.5,"hydrophone"=>3,"julia_version"=>string(VERSION),"fftw_version"=>string(FFTW.version),
        "cpu_name"=>Sys.CPU_NAME,"kernel"=>string(Sys.KERNEL),"exporter_sha256"=>sha(@__FILE__),
        "canonical_runner_sha256"=>sha(RUNNER),"production_receiver_solves"=>0,"completed_utc"=>string(now(UTC))))
end
const BACKEND=Base.invokelatest(P.Frozen.load_backend)
const PAPER=Base.invokelatest(P.Frozen.load_paper_support_latest)
Base.invokelatest(export_cases,BACKEND,PAPER)
