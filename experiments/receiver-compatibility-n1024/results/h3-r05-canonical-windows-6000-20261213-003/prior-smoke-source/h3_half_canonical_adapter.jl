module H3HalfCanonical
using TOML, SHA, Serialization, LinearAlgebra, FFTW
include(joinpath(@__DIR__,"h3_half_adapter.jl"))
const H=H3Half
const S=H.S
const ROOT=H.ROOT
const PLANROOT=joinpath(ROOT,"outputs","daria-s2log-h3-r05-canonical-20261212-002")
const OUT=joinpath(PLANROOT,"execution-001")
const INPUTS=joinpath(PLANROOT,"incoming","extracted","h3-r05-canonical-inputs-6000-20261213-001","inputs")
const REQUEST=joinpath(PLANROOT,"canonical-input-request.toml")
const REQUEST_SHA="33bcad915294f508c183ccd8b55001b8ac0a06da74dbf578fde0a76a8a0ccf33"
const COMPLETION_SHA="1753352b6f5b259d356c1bb80415d423ff66108515d3d9a0aeafdc1271721878"
const FIVE=("payload","transmitted","replayed","noise","received")
const SMOKE_IDS=["p025-snr00-red1-h3-f01","p025-snr30-red1-h3-f01",
    "p05-snr18-red4-h3-f21","p05-snr00-red4-h3-f20"]
const CAPTURE_SHA=Dict(1=>"09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2=>"0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3=>"e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4=>"115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa")
function load_inputs()
    S.sha_file(REQUEST)==REQUEST_SHA || error("Request changed")
    completion=joinpath(INPUTS,"completion.toml")
    S.sha_file(completion)==COMPLETION_SHA || error("Canonical input completion changed")
    req=TOML.parsefile(REQUEST);done=TOML.parsefile(completion)
    done["status"]=="complete" && done["request_sha256"]==REQUEST_SHA || error("Input bundle incomplete")
    req["case_ids"]==done["case_ids"] && length(req["case_ids"])==6000 || error("Wrong input population")
    (;req,done)
end
function read_array(info,stage,expected)
    digest=expected[stage*"_sha256"]
    info["path"]=="objects/"*digest*".bin" && info["sha256"]==digest || error("Object identity changed")
    info["endianness"]=="little" && Base.ENDIAN_BOM==0x04030201 || error("Unsupported byte order")
    info["storage_order"]=="column-major" && info["shape"]==[info["elements"]] || error("Array shape changed")
    bytes=read(joinpath(INPUTS,info["path"]))
    length(bytes)==info["bytes"] && bytes2hex(sha256(bytes))==digest || error("Input object bytes changed")
    if stage=="payload"
        info["dtype"]=="UInt8" && length(bytes)==info["elements"] && all(x->x<=1,bytes) || error("Payload representation changed")
        return BitVector(bytes .== 1)
    end
    info["dtype"]=="ComplexF64" && length(bytes)==16info["elements"] || error("Signal representation changed")
    values=copy(reinterpret(ComplexF64,bytes));all(isfinite,values) || error("Nonfinite canonical samples")
    values
end
function fixture(rt,context,id,inputs)
    spec=S.case_spec(id);expected=inputs.req["cases"][id]
    path=joinpath(INPUTS,"cases",id*".toml")
    metadata_sha=S.sha_file(path)
    metadata_sha==inputs.done["cases"][id] || error("Canonical case metadata changed")
    meta=TOML.parsefile(path)
    meta["case_id"]==id && meta["request_sha256"]==REQUEST_SHA || error("Case binding changed")
    meta["configuration_sha256"]==expected["configuration_sha256"]==H.CONFIG_SHA[spec.pilot] || error("Config changed")
    meta["capture_sha256"]==CAPTURE_SHA[spec.capture] || error("Capture changed")
    meta["graph_sha256"]==context.graph.parity_sha256=="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34" || error("Graph changed")
    meta["sample_rate_hz"]==context.settings.fs || error("Sample rate changed")
    for k in ("snapshot","payload_seed","noise_seed","payload_bits","configuration_sha256")
        meta["canonical_identity"][k]==expected[k] || error("Canonical metadata differs")
    end
    arrays=Dict(stage=>read_array(meta["arrays"][stage],stage,expected) for stage in FIVE)
    length(arrays["payload"])==context.settings.nbits || error("Payload geometry changed")
    length(arrays["replayed"])==length(arrays["noise"])==length(arrays["received"]) || error("Canonical array lengths disagree")
    received=arrays["received"]
    before=rt.paper.support.sha_signal(received)
    acquired=rt.paper.lfm.acquire(received,context.geometry;fc=context.settings.fc,pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error("Front-end acquisition failed")
    rt.paper.support.sha_signal(received)==before==expected["received_sha256"] || error("Canonical received samples mutated")
    noise_power=Float64(meta["noise_power"])
    isfinite(noise_power) && noise_power>0 || error("Invalid canonical noise power")
    corrected=rt.paper.support.sha_signal(acquired.waveform)
    identity=Dict{String,Any}(k=>v for (k,v) in expected)
    merge!(identity,Dict("case_id"=>id,"configuration"=>context.configuration,"pilot_id"=>spec.pilot,
        "capture"=>spec.capture,"hydrophone"=>3,"snr_db"=>Float64(spec.snr),"frame"=>spec.frame,
        "capture_sha256"=>meta["capture_sha256"],"graph_sha256"=>meta["graph_sha256"],
        "reference_power"=>meta["reference_power"],"noise_power"=>noise_power,"reference_match"=>true,
        "reference_match_scope"=>"payload/transmitted/replayed/noise/received exact canonical hashes",
        "baseline_corrected_sha256"=>expected["corrected_sha256"],"corrected_sha256"=>corrected,
        "baseline_corrected_match"=>corrected==expected["corrected_sha256"],
        "canonical_case_metadata_sha256"=>metadata_sha,"canonical_bundle_completion_sha256"=>COMPLETION_SHA))
    bits=arrays["payload"]
    case=(;case_id=id,bits,waveform=acquired.waveform,diagnostics=acquired.diagnostics,noise_power,input_record=identity)
    (;runtime=rt,context,case,identity,truth=copy(bits))
end
function materialize(rt,id,inputs,contexts,cache)
    pilot=S.case_spec(id).pilot
    context=get!(contexts,pilot) do;H.configuration(rt,pilot);end
    H.prepare(fixture(rt,context,id,inputs),cache)
end
end
