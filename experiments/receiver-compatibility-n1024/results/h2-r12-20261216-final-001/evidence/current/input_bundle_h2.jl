module CanonicalH2Inputs

using TOML, SHA
using ..CompatibleN1024Fixtures
const F=CompatibleN1024Fixtures
export binding, source_paths, materialize

# Input admission only. Receiver ranges and preserved completed prefixes belong
# to the registered workers, not this shared physical-input loader.
const PIN_PATH=joinpath(@__DIR__,"runtime-pins.toml")
const PINS=TOML.parsefile(PIN_PATH)
const PIN_FILE_SHA=bytes2hex(open(sha256,PIN_PATH))
const INPUT_ROOT="/home/gabiel/Documents/GitHub/JadeJcade-runs/n1024-r12-h2-input-recovery-20261215-001/inputs"
const COMPLETION_SHA="dc65c28037ca8e0fd861890d37a9be5f0adf08ec572f7189aa9a08164fd3ec50"
const REFERENCE_SHA="26ebe0ec216b24d9b15e31ce1747b253a98e31fe18ea12932c70af2c3705ee8f"
const PROVENANCE_SHA="f16d29189f0f64690c843457f249dc05e596d634e7b746c95a4853ffec5a1468"
const VALIDATION_SHA="afe033ff4e4ac759328925e9e4c0214caf1cc63f103d4f85eb70d61fccab4530"
const RECOVERED_SHA="49b2774e8625008d73ac3d207ecc3c48494bdd9bf1e157c0cf0c1daa68f7384a"
const CANONICAL_CONFIG_SHA="47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960"
const RECORDED_CONFIG_SHA="0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2"
const GRAPH_SHA="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34"
const CAPTURE_SHA="115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa"
const FIVE=("payload","transmitted","replayed","noise","received")
const MATCH_FIELDS=((stage*"_sha256" for stage in FIVE)...,"payload_bits","snapshot","payload_seed","noise_seed","configuration")
const CACHE=Dict{String,NamedTuple}()
const CACHE_LOCK=ReentrantLock()
sha_file(path)=bytes2hex(open(sha256,path))
require(ok,message)=ok || error(message)
regular(path)=(require(isfile(path) && !islink(path),"Missing or symlinked H2 input evidence: $path");path)
function pinned_bytes(path,digest)
    bytes=read(regular(path))
    require(bytes2hex(sha256(bytes))==digest,"Pinned H2 evidence changed: $path")
    bytes
end
pinned_toml(path,digest)=TOML.parse(String(pinned_bytes(path,digest)))
ids()=["p15-snr$(lpad(s,2,'0'))-red4-h2-f$(lpad(f,2,'0'))" for s in 0:2:30 for f in 1:47]
function case_spec(id)
    m=match(r"^p15-snr([0-9]{2})-red4-h2-f([0-9]{2})$",id)
    require(m!==nothing,"Only registered p15/Red4/H2 physical inputs are admitted")
    snr,frame=parse(Int,m[1]),parse(Int,m[2])
    require(snr in 0:2:30 && frame in 1:47,"Case outside registered H2 input grid")
    index=8273+(snr÷2)*47+frame-1
    (;pilot="p15",capture=4,hydrophone=2,snr,frame,index,recovered=index<=8987)
end
function pin_guard()
    require(sha_file(regular(PIN_PATH))==PIN_FILE_SHA,"Runtime pin file changed after module load")
    require(PINS["schema_version"]==1 && PINS["input_root"]==INPUT_ROOT,"H2 input root registration differs")
    for (key,digest) in (("completion_sha256",COMPLETION_SHA),("reference_sha256",REFERENCE_SHA),
        ("provenance_sha256",PROVENANCE_SHA),("validation_sha256",VALIDATION_SHA),
        ("recovered_reference_sha256",RECOVERED_SHA),("canonical_config_sha256",CANONICAL_CONFIG_SHA),
        ("recorded_runtime_config_sha256",RECORDED_CONFIG_SHA))
        require(PINS[key]==digest,"H2 input registration pin differs: $key")
    end
    for key in ("validation_path","recovered_reference_path","canonical_config_path","recorded_runtime_config_path")
        require(isabspath(PINS[key]),"H2 source evidence path is not absolute")
    end
end
function validation_proof()
    # This canonical JSON receipt is frozen to the exact independently reviewed
    # hash. Unique scalar-line checks need no undeclared JSON package and do not
    # admit alternate JSON encodings under an unpinned parser.
    text=String(pinned_bytes(PINS["validation_path"],VALIDATION_SHA))
    lines=strip.(split(text,'\n'))
    for (key,value) in (("status","passed"),("N",1024),("rate","1/2"),("hydrophone",2),
        ("cases",752),("recovered_preexisting_cases_exact",715),("newly_registered_cases",37),
        ("all_cases_new",false),("production_receiver_solves",0),("existing_receiver_cases_rerun",0),
        ("all_case_metadata_and_object_hashes_verified",true),("received_addition_exact",true),
        ("historical_equivalence_claimed_for_new37",false),("completion_sha256",COMPLETION_SHA),
        ("recovered_h2_reference_sha256",RECOVERED_SHA))
        expected=repr(key)*": "*repr(value)
        require(count(line->line==expected || line==expected*",",lines)==1,"Independent H2 validation differs at $key")
    end
    true
end
function load_bundle(bundle_root)
    pin_guard()
    require(abspath(normpath(bundle_root))==INPUT_ROOT && realpath(bundle_root)==INPUT_ROOT,
        "Only the independently verified H2 input root is admitted")
    root=INPUT_ROOT
    for name in ("objects","cases")
        require(isdir(joinpath(root,name)) && !islink(joinpath(root,name)),"Unsafe H2 input subdirectory")
    end
    # Rehash the external manifests before every case. Only parsing is cached.
    for (path,digest) in ((joinpath(root,"completion.toml"),COMPLETION_SHA),
        (joinpath(root,"reference.toml"),REFERENCE_SHA),(joinpath(root,"source-provenance.toml"),PROVENANCE_SHA),
        (PINS["validation_path"],VALIDATION_SHA),(PINS["recovered_reference_path"],RECOVERED_SHA),
        (PINS["canonical_config_path"],CANONICAL_CONFIG_SHA),(PINS["recorded_runtime_config_path"],RECORDED_CONFIG_SHA))
        require(sha_file(regular(path))==digest,"H2 bundle/source evidence changed: $path")
    end
    lock(CACHE_LOCK) do
        get!(CACHE,root) do
            done=pinned_toml(joinpath(root,"completion.toml"),COMPLETION_SHA)
            reference=pinned_toml(joinpath(root,"reference.toml"),REFERENCE_SHA)
            provenance=pinned_toml(joinpath(root,"source-provenance.toml"),PROVENANCE_SHA)
            recovered=pinned_toml(PINS["recovered_reference_path"],RECOVERED_SHA)
            validation_proof()
            meta=reference["metadata"]; sequence=ids()
            require(done["status"]=="complete" && done["production_receiver_solves"]==0 &&
                done["existing_receiver_cases_rerun"]==0 && done["reference_sha256"]==REFERENCE_SHA &&
                done["provenance_sha256"]==PROVENANCE_SHA && done["metadata"]==meta,"Unverified H2 input completion")
            for (key,value) in (("N",1024),("rate","1/2"),("hydrophone",2),("case_start",8273),
                ("case_end",9024),("case_count",752),("recovered_existing_cases",715),("newly_registered_cases",37),
                ("all_cases_new",false),("code_n",10200),("code_k",5100),("payload_bits",3554),
                ("production_receiver_solves",0),("historical_equivalence_claimed_for_new37",false))
                require(meta[key]==value,"H2 input geometry/classification differs: $key")
            end
            require(meta["case_ids"]==sequence && Set(keys(done["cases"]))==Set(sequence)==Set(keys(reference["cases"])),
                "H2 physical-input coverage differs")
            require(provenance["status"]=="input_reconstruction_only" && provenance["production_receiver_solves"]==0 &&
                provenance["recovered_existing_cases"]==715 && provenance["newly_registered_cases"]==37 &&
                provenance["all_cases_new"]===false && provenance["julia_version"]=="1.12.6" &&
                provenance["endianness"]=="little" && provenance["canonical_configuration_sha256"]==CANONICAL_CONFIG_SHA &&
                provenance["recorded_runtime_configuration_sha256"]==RECORDED_CONFIG_SHA &&
                provenance["configuration_bytes_claimed_identical"]===false,"H2 physical provenance changed")
            require(recovered["metadata"]["reference_case_count"]==715 &&
                recovered["metadata"]["expected_fields_derived_from_existing_original_receipts"]===true &&
                recovered["metadata"]["replacement_inputs_generated"]===false &&
                Set(keys(recovered["cases"]))==Set(sequence[1:715]),"Original recovered H2 expectations changed")
            (;root,done,reference,provenance,recovered)
        end
    end
end
function binding(bundle_root)
    b=load_bundle(bundle_root)
    Dict{String,Any}("format"=>"registered-h2-r05-recovered715-new37-20261215-001",
        "root"=>b.root,"hydrophone"=>2,"rate"=>"1/2","N"=>1024,"case_start"=>8273,"case_end"=>9024,
        "recovered_existing_input_cases"=>715,"newly_registered_input_cases"=>37,
        "completion_sha256"=>COMPLETION_SHA,"reference_sha256"=>REFERENCE_SHA,
        "provenance_sha256"=>PROVENANCE_SHA,"validation_sha256"=>VALIDATION_SHA,
        "recovered_reference_sha256"=>RECOVERED_SHA,"physical_arrays_regenerated_by_receiver"=>false,
        "historical_equivalence_claimed_for_new37"=>false,"corrected_waveform_reacquired"=>true)
end
function source_paths(bundle_root)
    b=load_bundle(bundle_root)
    Dict("completion"=>joinpath(b.root,"completion.toml"),"reference"=>joinpath(b.root,"reference.toml"),
        "provenance"=>joinpath(b.root,"source-provenance.toml"),"independent-validation"=>PINS["validation_path"],
        "recovered-original-reference"=>PINS["recovered_reference_path"],
        "canonical-config/p15"=>PINS["canonical_config_path"],
        "recorded-runtime-config/p15"=>PINS["recorded_runtime_config_path"],"runtime-pins"=>PIN_PATH)
end
function read_array(bundle_root,info,stage,expected)
    require(stage in FIVE,"Unregistered physical-array stage")
    digest=expected[stage*"_sha256"]
    require(occursin(r"^[a-f0-9]{64}$",digest) && info["path"]=="objects/"*digest*".bin" &&
        info["sha256"]==digest,"H2 object identity changed")
    require(info["endianness"]=="little" && Base.ENDIAN_BOM==0x04030201 &&
        info["storage_order"]=="column-major","Unsupported H2 array layout")
    n=info["elements"]
    require(n isa Int && n>0 && info["shape"]==[n],"H2 array shape changed")
    expected_bytes=stage=="payload" ? n : 16n
    require(info["bytes"]==expected_bytes && info["dtype"]==(stage=="payload" ? "UInt8" : "ComplexF64"),
        "H2 array representation changed")
    path=regular(joinpath(bundle_root,info["path"]))
    require(filesize(path)==expected_bytes,"H2 object byte count changed")
    bytes=read(path); require(bytes2hex(sha256(bytes))==digest,"H2 object bytes changed")
    if stage=="payload"
        require(all(x->x<=1,bytes),"H2 payload is not binary")
        return BitVector(bytes .== 1)
    end
    values=copy(reinterpret(ComplexF64,bytes)); require(all(isfinite,values),"Nonfinite H2 signal")
    values
end
function configuration_proof(runtime)
    original=PINS["canonical_config_path"]
    raw=pinned_toml(original,CANONICAL_CONFIG_SHA)
    recorded=pinned_toml(PINS["recorded_runtime_config_path"],RECORDED_CONFIG_SHA)
    migrated=deepcopy(raw); modem=migrated["modem"]
    for key in ("joint_steps","joint_step_size","joint_max_backtracks","joint_logit_clip","joint_parity_weight")
        require(haskey(modem,key),"Unexpected H2 canonical schema migration"); pop!(modem,key)
    end
    require(haskey(modem,"joint_ici_half_width") && !haskey(modem,"jade_ici_half_width"),"Unexpected H2 ICI migration")
    modem["jade_ici_half_width"]=pop!(modem,"joint_ici_half_width"); migrated["receiver_schema_version"]=2
    require(migrated==recorded,"Recorded H2 config differs beyond the frozen schema migration")
    active=joinpath(runtime.record["paths"]["frozen_sonique"],"research","jade","experiments","two_lfm","configs","n1024-r05-p15.toml")
    current=TOML.parsefile(regular(active))
    require(current==raw || current==recorded,"Active H2 configuration differs beyond the frozen schema migration")
    (;reference_sha256=CANONICAL_CONFIG_SHA,recorded_runtime_sha256=RECORDED_CONFIG_SHA,
        runtime_sha256=sha_file(active),raw_toml_equal=raw==current)
end
function materialize(runtime,id,bundle_root,reference_record)
    b=load_bundle(bundle_root); spec=case_spec(id)
    require(haskey(b.done["cases"],id),"Case not present in registered H2 physical-input bundle")
    expected=b.reference["cases"][id]
    for key in (MATCH_FIELDS...,"configuration_sha256","input_origin","newly_registered_case","recovered_preexisting_identity")
        require(haskey(reference_record,key) && reference_record[key]==expected[key],"Registered H2 reference differs at $key")
    end
    metadata_sha=b.done["cases"][id]
    meta=pinned_toml(joinpath(b.root,"cases",id*".toml"),metadata_sha)
    new_input=!spec.recovered
    origin=spec.recovered ? "recovered_preexisting_h2_identity" : "newly_registered_previously_unrun_h2_input"
    for (key,value) in (("case_id",id),("population_case_index",spec.index),("N",1024),("rate","1/2"),
        ("hydrophone",2),("capture",4),("pilot","p15"),("snr_db",spec.snr),("frame",spec.frame),
        ("sample_rate_hz",9600.0),("no_receiver_solve",true),("input_origin",origin),
        ("newly_registered_case",new_input),("recovered_preexisting_identity",spec.recovered))
        require(meta[key]==value,"H2 case coordinates/classification differ: $key")
    end
    require(expected["input_origin"]==origin && expected["newly_registered_case"]===new_input &&
        expected["recovered_preexisting_identity"]===spec.recovered,"H2 reference origin flags changed")
    for key in (MATCH_FIELDS...,"configuration_sha256","graph_sha256","capture_sha256")
        require(meta["canonical_identity"][key]==expected[key],"H2 case identity changed at $key")
    end
    require(expected["configuration"]=="n1024-r05-p15" && expected["configuration_sha256"]==CANONICAL_CONFIG_SHA &&
        expected["graph_sha256"]==GRAPH_SHA && expected["capture_sha256"]==CAPTURE_SHA &&
        expected["payload_bits"]==3554 && expected["payload_seed"]==400004+spec.frame &&
        expected["noise_seed"]==10402004+spec.frame,"H2 physical identity scope differs")
    prior=spec.recovered ? b.recovered["cases"][id] : nothing
    if spec.recovered
        for key in MATCH_FIELDS
            require(expected[key]==prior[key],"Original recovered H2 input differs at $key")
        end
        require(prior["source_configuration_sha256"]==meta["recorded_runtime_configuration_sha256"]==RECORDED_CONFIG_SHA &&
            meta["original_receipt_sha256"]==prior["original_receipt_sha256"] &&
            meta["original_marker_sha256"]==prior["original_marker_sha256"],"Original H2 receipt/source proof differs")
    else
        require(all(key->!haskey(meta,key),("original_receipt_sha256","original_marker_sha256","recorded_runtime_configuration_sha256")),
            "New H2 input falsely claims an original historical receipt")
    end
    proof=configuration_proof(runtime)
    context=get!(runtime.contexts,"1/2:p15") do
        Base.invokelatest(F.rate12_configuration_context,runtime,"p15")
    end
    require(context.code.n==10200 && context.code.k==5100 && context.graph.parity_sha256==GRAPH_SHA &&
        context.settings.fs==meta["sample_rate_hz"]==9600.0 && context.settings.fc==25000.0 &&
        context.settings.nbits==3554,"H2 receiver geometry changed")
    require(Set(keys(meta["arrays"]))==Set(FIVE),"Extra or missing H2 physical array")
    arrays=Dict(stage=>read_array(b.root,meta["arrays"][stage],stage,expected) for stage in FIVE)
    require(length(arrays["payload"])==3554 && length(arrays["transmitted"])==9600 &&
        length(arrays["replayed"])==length(arrays["noise"])==length(arrays["received"]),"H2 physical array lengths differ")
    require(arrays["received"]==arrays["replayed"]+arrays["noise"],"Saved H2 received-array addition differs")
    received=arrays["received"]; before=Base.invokelatest(runtime.paper.support.sha_signal,received)
    acquired=Base.invokelatest(runtime.paper.lfm.acquire,received,context.geometry;
        fc=context.settings.fc,pilot_guard=context.pilot_guard)
    require(acquired.diagnostics.acquired,"H2 received-array acquisition failed")
    require(Base.invokelatest(runtime.paper.support.sha_signal,received)==before==expected["received_sha256"],
        "Acquisition mutated saved H2 received samples")
    noise_power=Float64(meta["noise_power"]); reference_power=Float64(meta["reference_power"])
    require(isfinite(noise_power) && noise_power>0 && isfinite(reference_power) && reference_power>0,"Invalid H2 noise/reference power")
    corrected=Base.invokelatest(runtime.paper.support.sha_signal,acquired.waveform)
    match_scope=spec.recovered ? "five physical hashes exactly recovered from pre-existing H2 DARIA receipts" :
        "five independently validated newly registered physical hashes; no historical-equivalence claim"
    identity=Dict{String,Any}(key=>value for (key,value) in expected)
    merge!(identity,Dict("case_id"=>id,"configuration"=>context.configuration,"pilot_id"=>"p15","capture"=>4,
        "hydrophone"=>2,"snr_db"=>Float64(spec.snr),"frame"=>spec.frame,"capture_sha256"=>CAPTURE_SHA,
        "graph_sha256"=>GRAPH_SHA,"noise_power"=>noise_power,"reference_power"=>reference_power,
        "reference_match"=>true,"reference_match_scope"=>match_scope,
        "input_origin"=>origin,"newly_registered_case"=>new_input,"recovered_preexisting_identity"=>spec.recovered,
        "prospective_new_inputs"=>new_input,"historical_reference_equivalence_claimed"=>spec.recovered,
        "corrected_sha256"=>corrected,"corrected_waveform_is_receiver_specific"=>true,
        "original_daria_corrected_reference_available"=>spec.recovered,"baseline_corrected_reference_available"=>false,
        "canonical_case_metadata_sha256"=>metadata_sha,"canonical_bundle_completion_sha256"=>COMPLETION_SHA,
        "canonical_bundle_reference_sha256"=>REFERENCE_SHA,"canonical_bundle_provenance_sha256"=>PROVENANCE_SHA,
        "independent_input_validation_sha256"=>VALIDATION_SHA,"recovered_original_reference_sha256"=>RECOVERED_SHA,
        "reference_configuration_sha256"=>proof.reference_sha256,"runtime_configuration_sha256"=>proof.runtime_sha256,
        "recorded_runtime_configuration_sha256"=>proof.recorded_runtime_sha256,"configuration_raw_toml_equal"=>proof.raw_toml_equal))
    if spec.recovered
        identity["original_receipt_sha256"]=prior["original_receipt_sha256"]
        identity["original_marker_sha256"]=prior["original_marker_sha256"]
        identity["original_daria_corrected_sha256"]=prior["original_daria_corrected_sha256"]
        identity["original_daria_corrected_match"]=corrected==prior["original_daria_corrected_sha256"]
    end
    bits=arrays["payload"]
    case=(;case_id=id,bits,waveform=acquired.waveform,diagnostics=acquired.diagnostics,noise_power,input_record=identity)
    (;runtime,context,case,identity,truth=copy(bits),rate="1/2")
end

end
