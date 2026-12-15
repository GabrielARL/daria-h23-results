module CompatibleIRISInputBundle

using TOML, SHA
using ..CompatibleN1024Fixtures
const F=CompatibleN1024Fixtures
export binding, source_paths, materialize

# Prospective inputs are frozen before receiver execution by the externally pinned
# producer/independent-validator registration, not selected by receiver results.
const PIN_PATH=joinpath(@__DIR__,"runtime-pins.toml")
const PINS=TOML.parsefile(PIN_PATH)
const COMPLETION_SHA=PINS["completion_sha256"]
const REQUEST_SHA=PINS["request_sha256"]
const PROVENANCE_SHA=PINS["provenance_sha256"]
const REQUEST_DIRECTORY="/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001/inputs"
const REQUEST_PATH=joinpath(REQUEST_DIRECTORY,"canonical-input-request.toml")
const CONFIG_DIRECTORY="/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001/support/configs"
const GRAPH_SHA="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34"
const FIVE=("payload","transmitted","replayed","noise","received")
const CONFIG_SHA=Dict("p025"=>"9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42",
    "p05"=>"1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3",
    "p15"=>"47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960")
const CAPTURE_SHA=Dict(1=>"09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2=>"0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3=>"e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4=>"115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa")
const CACHE=Dict{String,NamedTuple}()
const CACHE_LOCK=ReentrantLock()
sha_file(path)=bytes2hex(open(sha256,path))
require(ok,message)=ok || error(message)
regular(path)=(require(isfile(path) && !islink(path),"Missing or symlinked canonical input: $path");path)
function pinned_toml(path,digest)
    bytes=read(regular(path))
    require(bytes2hex(sha256(bytes))==digest,"Canonical metadata hash changed: $path")
    TOML.parse(String(bytes))
end
function case_spec(id)
    m=match(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h([1-3])-f([0-9]{2})$",id)
    require(m!==nothing,"Invalid canonical case ID")
    result=(;pilot=m[1],snr=parse(Int,m[2]),capture=parse(Int,m[3]),hydrophone=parse(Int,m[4]),frame=parse(Int,m[5]))
    require(result.snr in 0:2:30 && result.frame in 1:47,"Case outside canonical input grid")
    result
end
function load_bundle(bundle_root)
    root=realpath(bundle_root)
    # Rehash the pinned manifests before every case; parsing is cached only
    # after those independent pins have passed.
    for (path,digest) in ((joinpath(root,"completion.toml"),COMPLETION_SHA),
        (joinpath(root,"source-provenance.toml"),PROVENANCE_SHA),(REQUEST_PATH,REQUEST_SHA))
        require(sha_file(regular(path))==digest,"Canonical bundle manifest changed: $path")
    end
    lock(CACHE_LOCK) do
        get!(CACHE,root) do
            done=pinned_toml(joinpath(root,"completion.toml"),COMPLETION_SHA)
            request=pinned_toml(REQUEST_PATH,REQUEST_SHA)
            provenance=pinned_toml(joinpath(root,"source-provenance.toml"),PROVENANCE_SHA)
            require(done["status"]=="complete" && done["schema_version"]==1 &&
                done["request_sha256"]==REQUEST_SHA && done["provenance_sha256"]==PROVENANCE_SHA &&
                done["hydrophone"]==3 && done["code_rate"]==.5 && done["ofdm_n"]==1024 &&
                done["production_receiver_solves"]==0,"Unregistered canonical bundle geometry")
            require(request["hydrophone"]==3 && request["rate_numerator"]==1 &&
                request["rate_denominator"]==2 && request["ofdm_n"]==1024 &&
                request["case_start"]==done["case_start"]==8273 && request["case_end"]==done["case_end"]==9024 &&
                request["case_ids"]==done["case_ids"] && length(done["case_ids"])==752 &&
                Set(keys(done["cases"]))==Set(done["case_ids"]),"Canonical request population changed")
            require(provenance["request_sha256"]==REQUEST_SHA && provenance["production_receiver_solves"]==0 &&
                provenance["julia_version"]=="1.12.6" && provenance["endianness"]=="little",
                "Canonical exporter provenance changed")
            (;root,done,request)
        end
    end
end
function binding(bundle_root)
    bundle=load_bundle(bundle_root)
    Dict{String,Any}("format"=>"prospective-h3-r05-final752-20261215-001",
        "root"=>bundle.root,"hydrophone"=>3,"rate"=>"1/2","N"=>1024,"case_start"=>8273,"case_end"=>9024,
        "completion_sha256"=>COMPLETION_SHA,"request_sha256"=>REQUEST_SHA,
        "provenance_sha256"=>PROVENANCE_SHA,"request_path"=>REQUEST_PATH,
        "physical_arrays_regenerated"=>false,"corrected_waveform_reacquired"=>true)
end
function source_paths(bundle_root)
    bundle=load_bundle(bundle_root)
    paths=Dict("completion"=>joinpath(bundle.root,"completion.toml"),
        "provenance"=>joinpath(bundle.root,"source-provenance.toml"),"request"=>REQUEST_PATH)
    for pilot in keys(CONFIG_SHA)
        path=joinpath(CONFIG_DIRECTORY,"n1024-r05-$pilot.toml")
        require(sha_file(regular(path))==CONFIG_SHA[pilot],"Canonical configuration changed")
        paths["request-config/"*pilot]=path
    end
    paths["runtime-pins"]=PIN_PATH
    paths["prospective-reference"]=joinpath(REQUEST_DIRECTORY,"reference.toml")
    paths["independent-validation"]="/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001/input-validation.json"
    paths
end
function read_array(bundle_root,info,stage,expected)
    require(stage in FIVE,"Unregistered physical array stage")
    digest=expected[stage*"_sha256"]
    require(occursin(r"^[a-f0-9]{64}$",digest) && info["path"]=="objects/"*digest*".bin" &&
        info["sha256"]==digest,"Canonical object identity changed")
    require(info["endianness"]=="little" && Base.ENDIAN_BOM==0x04030201 &&
        info["storage_order"]=="column-major","Unsupported canonical array layout")
    n=info["elements"]
    require(n isa Int && n>0 && info["shape"]==[n],"Canonical array shape changed")
    expected_bytes=stage=="payload" ? n : 16n
    require(info["bytes"]==expected_bytes && info["dtype"]==(stage=="payload" ? "UInt8" : "ComplexF64"),
        "Canonical array representation changed")
    path=regular(joinpath(bundle_root,info["path"]))
    require(filesize(path)==expected_bytes,"Canonical object byte count changed")
    bytes=read(path)
    require(bytes2hex(sha256(bytes))==digest,"Canonical object bytes changed")
    if stage=="payload"
        require(all(x->x<=1,bytes),"Canonical payload is not binary")
        return BitVector(bytes .== 1)
    end
    values=copy(reinterpret(ComplexF64,bytes))
    require(all(isfinite,values),"Nonfinite canonical signal")
    values
end
function configuration_proof(runtime,pilot)
    original=joinpath(CONFIG_DIRECTORY,"n1024-r05-$pilot.toml")
    require(sha_file(regular(original))==CONFIG_SHA[pilot],"Reference configuration changed")
    active=joinpath(runtime.record["paths"]["frozen_sonique"],"research","jade","experiments","two_lfm",
        "configs","n1024-r05-$pilot.toml")
    raw=TOML.parsefile(original); current=TOML.parsefile(regular(active))
    if raw!=current
        migrated=deepcopy(raw);modem=migrated["modem"]
        for key in ("joint_steps","joint_step_size","joint_max_backtracks","joint_logit_clip","joint_parity_weight")
            require(haskey(modem,key),"Unexpected canonical schema migration")
            pop!(modem,key)
        end
        require(haskey(modem,"joint_ici_half_width") && !haskey(modem,"jade_ici_half_width"),"Unexpected ICI schema migration")
        modem["jade_ici_half_width"]=pop!(modem,"joint_ici_half_width")
        migrated["receiver_schema_version"]=2
        require(migrated==current,"Runtime configuration differs beyond the registered schema migration")
    end
    (;reference_sha256=CONFIG_SHA[pilot],runtime_sha256=sha_file(active),raw_toml_equal=raw==current)
end

"""Use registered canonical physical arrays; acquire only the corrected waveform locally."""
function materialize(runtime,id,bundle_root,reference_record)
    bundle=load_bundle(bundle_root);spec=case_spec(id)
    require(spec.hydrophone==3 && spec.pilot=="p15" && spec.capture==4 && haskey(bundle.done["cases"],id),"Case not present in the registered prospective 752-case H3 input bundle")
    expected=bundle.request["cases"][id]
    for key in ((stage*"_sha256" for stage in FIVE)...,"payload_bits","snapshot","payload_seed","noise_seed")
        require(haskey(reference_record,key) && reference_record[key]==expected[key],"Independent reference disagrees with canonical bundle at $key")
    end
    metadata_path=joinpath(bundle.root,"cases",id*".toml")
    metadata_sha=bundle.done["cases"][id]
    meta=pinned_toml(metadata_path,metadata_sha)
    require(meta["case_id"]==id && meta["request_sha256"]==REQUEST_SHA && meta["no_receiver_solve"] &&
        meta["configuration_sha256"]==expected["configuration_sha256"]==CONFIG_SHA[spec.pilot] &&
        meta["capture_sha256"]==CAPTURE_SHA[spec.capture] && meta["graph_sha256"]==GRAPH_SHA,
        "Canonical case metadata changed")
    for key in ((stage*"_sha256" for stage in FIVE)...,"payload_bits","snapshot","payload_seed","noise_seed","configuration_sha256")
        require(meta["canonical_identity"][key]==expected[key],"Canonical case identity changed at $key")
    end
    proof=configuration_proof(runtime,spec.pilot)
    context=get!(runtime.contexts,"1/2:"*spec.pilot) do
        Base.invokelatest(F.rate12_configuration_context,runtime,spec.pilot)
    end
    require(context.code.n==10200 && context.code.k==5100 && context.graph.parity_sha256==GRAPH_SHA &&
        context.settings.fs==meta["sample_rate_hz"]==9600.0 && context.settings.fc==25000.0 &&
        context.settings.nbits==expected["payload_bits"],"Canonical receiver geometry changed")
    arrays=Dict(stage=>read_array(bundle.root,meta["arrays"][stage],stage,expected) for stage in FIVE)
    require(length(arrays["payload"])==context.settings.nbits && length(arrays["transmitted"])==9600 &&
        length(arrays["replayed"])==length(arrays["noise"])==length(arrays["received"]),"Canonical physical array lengths disagree")
    received=arrays["received"]
    before=Base.invokelatest(runtime.paper.support.sha_signal,received)
    acquired=Base.invokelatest(runtime.paper.lfm.acquire,received,context.geometry;
        fc=context.settings.fc,pilot_guard=context.pilot_guard)
    require(acquired.diagnostics.acquired,"Canonical received-array acquisition failed")
    require(Base.invokelatest(runtime.paper.support.sha_signal,received)==before==expected["received_sha256"],
        "Acquisition mutated canonical received samples")
    noise_power=Float64(meta["noise_power"]);reference_power=Float64(meta["reference_power"])
    require(isfinite(noise_power) && noise_power>0 && isfinite(reference_power) && reference_power>0,
        "Invalid canonical noise/reference power")
    corrected=Base.invokelatest(runtime.paper.support.sha_signal,acquired.waveform)
    identity=Dict{String,Any}(key=>value for (key,value) in expected)
    merge!(identity,Dict("case_id"=>id,"configuration"=>context.configuration,"pilot_id"=>spec.pilot,
        "capture"=>spec.capture,"hydrophone"=>3,"snr_db"=>Float64(spec.snr),"frame"=>spec.frame,
        "capture_sha256"=>meta["capture_sha256"],"graph_sha256"=>GRAPH_SHA,
        "noise_power"=>noise_power,"reference_power"=>reference_power,"reference_match"=>true,
        "reference_match_scope"=>"five prospectively frozen physical-array hashes; no archived-equivalence claim",
        "prospective_new_inputs"=>true,"historical_reference_equivalence_claimed"=>false,
        "corrected_sha256"=>corrected,"baseline_corrected_reference_available"=>false,
        "canonical_case_metadata_sha256"=>metadata_sha,"canonical_bundle_completion_sha256"=>COMPLETION_SHA,
        "canonical_bundle_request_sha256"=>REQUEST_SHA,"canonical_bundle_provenance_sha256"=>PROVENANCE_SHA,
        "reference_configuration_sha256"=>proof.reference_sha256,"runtime_configuration_sha256"=>proof.runtime_sha256,
        "configuration_raw_toml_equal"=>proof.raw_toml_equal))
    bits=arrays["payload"]
    case=(;case_id=id,bits,waveform=acquired.waveform,diagnostics=acquired.diagnostics,noise_power,input_record=identity)
    (;runtime,context,case,identity,truth=copy(bits),rate="1/2")
end

end


