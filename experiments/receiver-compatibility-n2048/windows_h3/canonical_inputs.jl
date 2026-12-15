module N2048CanonicalInputs
using SHA, TOML
using ..CompatibleN2048Fixtures
const F=CompatibleN2048Fixtures
const FIVE=("payload","transmitted","replayed","noise","received")
const GRAPH="8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39"
const CAPTURES=("09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa")
population()=["$p-snr$(lpad(s,2,'0'))-red$c-h3-f$(lpad(f,2,'0'))" for p in ("p025","p05","p15")
    for c in 1:4 for s in 0:2:30 for f in 1:47]
function spec(id)
    m=match(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h3-f([0-9]{2})$",id)
    m===nothing && error("Foreign case ID")
    r=(;pilot=m[1],snr=parse(Int,m[2]),capture=parse(Int,m[3]),frame=parse(Int,m[4]))
    r.snr in 0:2:30 && r.frame in 1:47 || error("Case outside H3 grid")
    r
end
function read_pinned(path,digest)
    occursin(r"^[a-f0-9]{64}$",digest) || error("Missing external SHA256 pin")
    isfile(path) && !islink(path) || error("Missing or linked input file: $path")
    bytes=read(path)
    bytes2hex(sha256(bytes))==digest || error("Pinned bytes differ: $path")
    bytes
end
pinned_toml(path,digest)=TOML.parse(String(read_pinned(path,digest)))
function validate_metadata(meta)
    meta["N"]==2048 && meta["rate"]=="1/2" && meta["hydrophone"]==3 &&
        meta["code_n"]==12240 && meta["code_k"]==6120 && meta["frame_ofdm_symbols"]==3 || error("Foreign input geometry")
    meta["population_cases"]==meta["cases"]==9024 && meta["population_complete"] || error("Incomplete input population")
    meta["case_indices"]==collect(1:9024) && meta["case_ids"]==population() || error("Input case order differs")
    true
end
function load_bundle(registration)
    pin=registration["inputs"];root=realpath(pin["root"])
    read_pinned(joinpath(root,"provenance.json"),pin["provenance_sha256"])
    read_pinned(joinpath(root,"verification.json"),pin["verification_sha256"])
    done=pinned_toml(joinpath(root,"completion.toml"),pin["completion_sha256"])
    reference=pinned_toml(joinpath(root,"reference.toml"),pin["reference_sha256"])
    done["status"]=="complete" && done["production_receiver_solves"]==0 || error("Input production incomplete")
    done["reference_sha256"]==pin["reference_sha256"] || error("Input reference binding differs")
    validate_metadata(done["metadata"])
    reference["metadata"]==done["metadata"] || error("Input metadata differs")
    done["metadata"]["provenance_sha256"]==pin["provenance_sha256"] || error("Input provenance differs")
    Set(keys(reference["cases"]))==Set(keys(done["cases"]))==Set(population()) || error("Input coverage differs")
    occursin(r"^[a-f0-9]{40}$",pin["publication_commit"]) || error("Inputs must be externally published before decoding")
    (;root,pin,done,reference)
end
function read_array(bundle,info,stage,identity)
    stage in FIVE || error("Foreign physical input stage")
    digest=identity[stage*"_sha256"]
    info["sha256"]==digest && info["path"]=="objects/$digest.bin" || error("Input object binding differs")
    Base.ENDIAN_BOM==0x04030201 && info["endianness"]=="little" && info["storage_order"]=="column-major" ||
        error("Unsupported input storage")
    n=info["elements"]
    n isa Int && n>0 && info["shape"]==[n] || error("Input shape differs")
    info["dtype"]==(stage=="payload" ? "UInt8" : "ComplexF64") || error("Input dtype differs")
    count=stage=="payload" ? n : 16n
    info["bytes"]==count || error("Input byte count differs")
    bytes=read_pinned(joinpath(bundle.root,info["path"]),digest)
    length(bytes)==count || error("Input byte length differs")
    if stage=="payload"
        all(x->x<=1,bytes) || error("Payload is not binary")
        return BitVector(bytes .== 1)
    end
    values=copy(reinterpret(ComplexF64,bytes))
    all(isfinite,values) || error("Nonfinite input samples")
    values
end
function materialize(runtime,bundle,index,contexts)
    1<=index<=9024 || error("Foreign case index")
    id=bundle.done["metadata"]["case_ids"][index];s=spec(id)
    meta=pinned_toml(joinpath(bundle.root,"cases",id*".toml"),bundle.done["cases"][id])
    meta["case_id"]==id && meta["population_case_index"]==index && meta["N"]==2048 &&
        meta["rate"]=="1/2" && meta["hydrophone"]==3 && meta["no_receiver_solve"] || error("Case identity differs")
    (meta["pilot"],meta["capture"],meta["snr_db"],meta["frame"])==(s.pilot,s.capture,s.snr,s.frame) || error("Case axes differ")
    meta["provenance_sha256"]==bundle.pin["provenance_sha256"] || error("Case provenance differs")
    identity=copy(meta["canonical_identity"])
    identity==bundle.reference["cases"][id] || error("Case reference differs")
    identity["configuration_sha256"]==F.CONFIG_SHA[s.pilot] && identity["capture_sha256"]==CAPTURES[s.capture] &&
        identity["graph_sha256"]==GRAPH && identity["payload_bits"]==F.PAYLOAD_BITS[s.pilot] || error("Case source geometry differs")
    identity["payload_seed"]==4+100000s.capture+s.frame &&
        identity["noise_seed"]==4+10000000+100000s.capture+3000+s.frame || error("Case seeds differ")
    Set(keys(meta["arrays"]))==Set(FIVE) || error("Missing physical array")
    arrays=Dict(stage=>read_array(bundle,meta["arrays"][stage],stage,identity) for stage in FIVE)
    length(arrays["payload"])==F.PAYLOAD_BITS[s.pilot] || error("Payload length differs")
    length(arrays["received"])==length(arrays["noise"])==length(arrays["replayed"]) || error("Signal lengths differ")
    isequal(arrays["received"],arrays["replayed"]+arrays["noise"]) || error("Received samples do not match construction")
    context=get!(contexts,s.pilot) do;F.configuration_context(runtime,s.pilot);end
    context.graph.parity_sha256==GRAPH && context.settings.fs==meta["sample_rate_hz"]==9600. || error("Runtime geometry differs")
    noise_power=Float64(meta["noise_power"])
    isfinite(noise_power) && noise_power>0 || error("Invalid noise power")
    received=arrays["received"]
    before=runtime.paper.support.sha_signal(received)
    acquired=Base.invokelatest(runtime.paper.lfm.acquire,received,context.geometry;
        fc=context.settings.fc,pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error("Canonical front-end acquisition failed at $id")
    runtime.paper.support.sha_signal(received)==before==identity["received_sha256"] || error("Acquisition mutated canonical input")
    merge!(identity,Dict("corrected_sha256"=>runtime.paper.support.sha_signal(acquired.waveform),
        "snr_db"=>Float64(s.snr),"hydrophone"=>3,"capture"=>s.capture,"frame"=>s.frame,
        "pilot_id"=>s.pilot,"canonical_case_metadata_sha256"=>bundle.done["cases"][id],
        "completion_sha256"=>bundle.pin["completion_sha256"],"reference_match"=>true))
    bits=arrays["payload"]
    case=(;case_id=id,bits,waveform=acquired.waveform,diagnostics=acquired.diagnostics,noise_power,input_record=identity)
    (;runtime,context,case,identity,truth=copy(bits),rate="1/2")
end
end
