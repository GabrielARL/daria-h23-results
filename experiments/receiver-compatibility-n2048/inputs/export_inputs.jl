# Generate new, receiver-independent N2048 inputs. No acquisition or decoding.
using SHA, TOML, Random, Statistics, LinearAlgebra, FFTW, Dates
include(joinpath(@__DIR__, "..", "fixtures.jl"))
const F = CompatibleN2048Fixtures
const GRAPH_SHA = "8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39"
const FIVE = ("payload", "transmitted", "replayed", "noise", "received")
sha(path) = bytes2hex(open(sha256, path))

function persist(path, value)
    (ispath(path) || ispath(path*".tmp")) && error("Refusing overwrite: $path")
    open(path*".tmp", "w") do io
        TOML.print(io, value; sorted=true); flush(io)
    end
    mv(path*".tmp", path)
    sha(path)
end

function object(root, values, payload=false)
    Base.ENDIAN_BOM == 0x04030201 || error("Little-endian producer required")
    data = payload ? UInt8.(values) : collect(reinterpret(UInt8, ComplexF64.(values)))
    digest = bytes2hex(sha256(data)); relative = "objects/$digest.bin"
    path = joinpath(root, relative)
    if isfile(path)
        sha(path) == digest || error("Existing object corrupted")
    else
        ispath(path*".tmp") && error("Incomplete object retained")
        write(path*".tmp", data); mv(path*".tmp", path)
    end
    Dict("path"=>relative, "sha256"=>digest, "bytes"=>length(data),
        "elements"=>length(values), "shape"=>[length(values)],
        "dtype"=>payload ? "UInt8" : "ComplexF64", "endianness"=>"little",
        "storage_order"=>"column-major")
end

function generate(rt, out, h, indices, provenance_sha)
    sha(joinpath(out,"provenance.json")) == provenance_sha || error("Provenance changed")
    support, lfm, replay = rt.paper.support, rt.paper.lfm, rt.modules.replay
    spec = [(;pilot,capture,snr,frame) for pilot in ("p025","p05","p15")
        for capture in 1:4 for snr in 0:2:30 for frame in 1:47]
    ids = ["$(s.pilot)-snr$(lpad(s.snr,2,'0'))-red$(s.capture)-h$h-f$(lpad(s.frame,2,'0'))" for s in spec]
    requested = Set(indices); receipts = Dict{String,String}(); rows = Dict{String,Any}()
    record = deepcopy(rt.record)
    record["population"]["hydrophone"] = h
    record["paths"]["data_root"] = joinpath(rt.package_root,"inputs","data")
    lastpilot = ""; lastcapture = 0; context = nothing; capture = nothing
    clean_cache = Dict{Int,Any}()
    for i in indices
        isfile(joinpath(out,"STOP")) && error("STOP requested; partial inputs retained")
        Base.Filesystem.diskstat(out).available > 10*1024^3 + 64*1024^2 || error("Disk reserve reached")
        s=spec[i]; id=ids[i]
        if s.pilot != lastpilot
            context = F.configuration_context(rt,s.pilot)
            context.graph.parity_sha256 == GRAPH_SHA || error("LDPC graph changed")
            length(context.plan.layouts)==3 || error("OFDM symbols changed")
            rc=F.receiver_context((;runtime=rt,context,case=(;waveform=ComplexF64[],noise_power=0.,case_id=id)))
            count(rc.fixed)==F.KNOWN_BITS[s.pilot] || error("Pilot mapping changed")
            lastpilot=s.pilot; lastcapture=0; empty!(clean_cache)
        end
        if s.capture != lastcapture
            empty!(clean_cache); capture=nothing; GC.gc(true)
            capture = Base.invokelatest(rt.worker.capture_context,record,rt.modules,rt.paper,context,s.capture)
            lastcapture=s.capture
        end
        clean = get!(clean_cache,s.frame) do
            settings=context.settings
            ps=Base.invokelatest(replay.gate_payload_seed,settings.seed,s.capture,s.frame)
            ns=Base.invokelatest(replay.gate_noise_seed,settings.seed,s.capture,h,s.frame)
            bits=rand(MersenneTwister(ps),Bool,settings.nbits)
            payload=Base.invokelatest(replay.JadeJcade.modulate,context.receivers.jade,bits,settings.fc,settings.fs)
            tx=Base.invokelatest(lfm.wrap,payload,context.geometry)
            ci=Base.invokelatest(support.channel_input,tx,capture.capture.fs,settings.fs)
            guarded=Base.invokelatest(support.apply_capture,capture.capture,ci;snapshot=capture.schedule.starts[s.frame])
            clean=Base.invokelatest(support.modem_output,guarded,capture.capture.fs,settings.fs)
            power=mean(abs2,clean)
            isfinite(power) && power>0 || error("Invalid replay power")
            unit=randn(MersenneTwister(ns),ComplexF64,length(clean))
            (;bits,tx,clean,power,unit,ps,ns)
        end
        noise_power=clean.power/10.0^(Float64(s.snr)/10.0)
        noise=sqrt(noise_power).*clean.unit; received=clean.clean+noise
        arrays=(payload=clean.bits,transmitted=clean.tx,replayed=clean.clean,noise,received)
        all(name->all(isfinite,getproperty(arrays,Symbol(name))),FIVE) || error("Nonfinite signal")
        objects=Dict(name=>object(out,getproperty(arrays,Symbol(name)),name=="payload") for name in FIVE)
        identity=Dict{String,Any}(name*"_sha256"=>objects[name]["sha256"] for name in FIVE)
        merge!(identity,Dict("snapshot"=>capture.schedule.starts[s.frame],"payload_seed"=>clean.ps,
            "noise_seed"=>clean.ns,"payload_bits"=>length(clean.bits),"case_id"=>id,
            "configuration"=>context.configuration,"configuration_sha256"=>F.CONFIG_SHA[s.pilot],
            "capture_sha256"=>capture.capture_entry.sha256,"graph_sha256"=>GRAPH_SHA))
        meta=Dict("case_id"=>id,"population_case_index"=>i,"N"=>2048,"rate"=>"1/2",
            "hydrophone"=>h,"capture"=>s.capture,"pilot"=>s.pilot,"snr_db"=>s.snr,"frame"=>s.frame,
            "canonical_identity"=>identity,"arrays"=>objects,"reference_power"=>clean.power,
            "noise_power"=>noise_power,"sample_rate_hz"=>context.settings.fs,
            "provenance_sha256"=>provenance_sha,"no_receiver_solve"=>true)
        receipts[id]=persist(joinpath(out,"cases",id*".toml"),meta);rows[id]=identity
        if length(receipts)%47==0 || length(receipts)==length(indices)
            println("INPUTS $(length(receipts))/$(length(indices)) $id");flush(stdout)
        end
    end
    metadata=Dict("N"=>2048,"rate"=>"1/2","hydrophone"=>h,"code_n"=>12240,
        "code_k"=>6120,"frame_ofdm_symbols"=>3,"population_cases"=>9024,
        "case_indices"=>indices,"case_ids"=>ids[indices],"cases"=>length(indices),
        "population_complete"=>indices==collect(1:9024),"provenance_sha256"=>provenance_sha,
        "classification"=>"new receiver-independent physical inputs; no archived-equivalence claim")
    index_sha=persist(joinpath(out,"reference.toml"),Dict("metadata"=>metadata,"cases"=>rows))
    sha(joinpath(out,"provenance.json"))==provenance_sha || error("Provenance changed")
    persist(joinpath(out,"completion.toml"),Dict("status"=>"complete","metadata"=>metadata,
        "cases"=>receipts,"reference_sha256"=>index_sha,"production_receiver_solves"=>0,
        "exporter_sha256"=>sha(@__FILE__),"julia_version"=>string(VERSION),
        "fftw_version"=>string(FFTW.version),"cpu_name"=>Sys.CPU_NAME,"kernel"=>string(Sys.KERNEL),
        "completed_utc"=>string(now(UTC))))
end

if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    length(ARGS)==5 || error("usage: PACKAGE OUTPUT HYDROPHONE INDICES PROVENANCE_SHA")
    package,out=abspath.(ARGS[1:2]);h=parse(Int,ARGS[3])
    indices=ARGS[4]=="1:9024" ? collect(1:9024) : parse.(Int,split(ARGS[4],','))
    h in 1:3 && !isempty(indices) && issorted(indices) && length(unique(indices))==length(indices) &&
        all(i->1<=i<=9024,indices) || error("Invalid population selection")
    VERSION==v"1.12.6" || error("Julia version changed")
    BLAS.set_num_threads(1);FFTW.set_num_threads(1)
    Threads.nthreads()==1 || error("Use one numerical thread")
    rt=F.load_runtime(;package_root=package)
    Base.invokelatest(generate,rt,out,h,indices,ARGS[5])
end
