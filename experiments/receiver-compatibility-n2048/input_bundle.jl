isdefined(@__MODULE__, :CompatibleN2048Fixtures) || include("fixtures.jl")
module N2048InputBundle
using TOML, SHA, Statistics
using ..CompatibleN2048Fixtures
const F=CompatibleN2048Fixtures
const GRAPH="8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39"
const PINS=Dict(
 2=>("e6169f910a5303d8f40c89256cdda862d4ab2dd610554defd29f38d81738b4bd",
     "607ab17f412c852879aa5b31fe976ce3a753fc44180793ef48840c1329f43250",
     "0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea"),
 3=>("b665df23dfd8b5841047eefb4e48e917f18b39ff4d67e1770b38091857bf3788",
     "01d5a7c633e41900bb04068c3861ee0940aec226118626e56f7e673b25bfc4d2",
     "592bd6d191f4e29d0aed91cc722a1d989821fab5698f7b2aa3aea87eac0f38ff"))
const CAPTURE=["09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
 "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
 "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
 "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa"]
const FIVE=("payload","transmitted","replayed","noise","received")
const CACHE=Dict{Tuple{String,Int},Any}()
require(ok,message)=ok || error(message)
function pinned(path,digest)
    require(isfile(path) && !islink(path),"Missing or symlinked input: $path")
    data=read(path)
    require(bytes2hex(sha256(data))==digest,"Registered input hash differs: $path")
    data
end
population(h)=["$p-snr$(lpad(s,2,'0'))-red$c-h$h-f$(lpad(f,2,'0'))"
 for p in ("p025","p05","p15") for c in 1:4 for s in 0:2:30 for f in 1:47]
function bind(root,h)
    require(haskey(PINS,h),"No external input registration for this hydrophone")
    root=realpath(root); pins=PINS[h]
    donebytes=pinned(joinpath(root,"completion.toml"),pins[1])
    pinned(joinpath(root,"provenance.json"),pins[2])
    refbytes=pinned(joinpath(root,"reference.toml"),pins[3])
    get!(CACHE,(root,h)) do
        done=TOML.parse(String(donebytes));ref=TOML.parse(String(refbytes));m=done["metadata"]
        require(done["status"]=="complete" && done["production_receiver_solves"]==0,"Incomplete inputs")
        require((m["N"],m["rate"],m["code_n"],m["code_k"],m["frame_ofdm_symbols"],m["hydrophone"])==
                (2048,"1/2",12240,6120,3,h),"Foreign input geometry")
        require(m["population_complete"] && m["case_indices"]==collect(1:9024) &&
                m["case_ids"]==population(h) && Set(keys(done["cases"]))==Set(population(h)),"Input population differs")
        require(m==ref["metadata"] && Set(keys(ref["cases"]))==Set(population(h)) &&
                m["provenance_sha256"]==pins[2] && done["reference_sha256"]==pins[3],"Input binding differs")
        (;root,h,done,ref,pins)
    end
end
function read_array(b,info,name,identity)
    digest=identity[name*"_sha256"]
    require(occursin(r"^[a-f0-9]{64}$",digest) && info["path"]=="objects/"*digest*".bin" &&
            info["sha256"]==digest,"Unsafe or changed object path")
    n=info["elements"];width=name=="payload" ? 1 : 16
    require(n>0 && info["shape"]==[n] && info["bytes"]==width*n &&
            info["endianness"]=="little" && Base.ENDIAN_BOM==0x04030201 &&
            info["storage_order"]=="column-major" && info["dtype"]==(name=="payload" ? "UInt8" : "ComplexF64"),"Array representation differs")
    data=pinned(joinpath(b.root,info["path"]),digest)
    require(length(data)==width*n,"Array length differs")
    if name=="payload"
        require(all(x->x<=1,data),"Nonbinary payload")
        return BitVector(data .== 1)
    end
    values=copy(reinterpret(ComplexF64,data));require(all(isfinite,values),"Nonfinite input")
    values
end
function materialize(runtime,root,h,index)
    b=bind(root,h);require(index in 1:9024,"Case outside population")
    id=b.done["metadata"]["case_ids"][index]
    row=TOML.parse(String(pinned(joinpath(b.root,"cases",id*".toml"),b.done["cases"][id])))
    identity=b.ref["cases"][id];pilot=row["pilot"];capture=row["capture"];frame=row["frame"];snr=row["snr_db"]
    require(row["case_id"]==id && row["population_case_index"]==index && row["N"]==2048 &&
      row["rate"]=="1/2" && row["hydrophone"]==h && row["no_receiver_solve"] &&
      row["canonical_identity"]==identity && row["provenance_sha256"]==b.pins[2],"Case identity differs")
    require(identity["configuration_sha256"]==F.CONFIG_SHA[pilot] && identity["graph_sha256"]==GRAPH &&
      identity["capture_sha256"]==CAPTURE[capture] && identity["payload_bits"]==F.PAYLOAD_BITS[pilot] &&
      identity["payload_seed"]==4+100000capture+frame &&
      identity["noise_seed"]==4+10000000+100000capture+1000h+frame,"Input pins/seeds differ")
    context=get!(runtime.contexts,"n2048/"*pilot) do
        F.configuration_context(runtime,pilot)
    end
    require(context.graph.parity_sha256==GRAPH && context.code.n==12240 && context.code.k==6120 &&
      length(context.plan.layouts)==3 && context.settings.fs==row["sample_rate_hz"],"Receiver geometry differs")
    a=Dict(name=>read_array(b,row["arrays"][name],name,identity) for name in FIVE)
    require(length(a["payload"])==F.PAYLOAD_BITS[pilot] && length(a["transmitted"])==9600 &&
      length(a["received"])==length(a["replayed"])==length(a["noise"]),"Input lengths differ")
    require(a["replayed"]+a["noise"]==a["received"] &&
      isapprox(mean(abs2,a["replayed"]),row["reference_power"];rtol=1e-12) &&
      isapprox(row["noise_power"],row["reference_power"]/10.0^(snr/10);rtol=1e-12),"Signal construction differs")
    received=a["received"]
    acquired=Base.invokelatest(runtime.paper.lfm.acquire,received,context.geometry;
        fc=context.settings.fc,pilot_guard=context.pilot_guard)
    require(acquired.diagnostics.acquired,"Received-array acquisition failed")
    require(Base.invokelatest(runtime.paper.support.sha_signal,received)==identity["received_sha256"],"Acquisition mutated input")
    identity=merge(copy(identity),Dict("snr_db"=>Float64(snr),"pilot_id"=>pilot,"hydrophone"=>h,
      "capture"=>capture,"frame"=>frame,"population_case_index"=>index,
      "corrected_sha256"=>Base.invokelatest(runtime.paper.support.sha_signal,acquired.waveform),
      "completion_sha256"=>b.pins[1],"provenance_sha256"=>b.pins[2],"reference_sha256"=>b.pins[3]))
    case=(;case_id=id,bits=a["payload"],waveform=acquired.waveform,diagnostics=acquired.diagnostics,
           noise_power=Float64(row["noise_power"]))
    (;runtime,context,case,identity,truth=copy(a["payload"]),rate="1/2")
end
end
