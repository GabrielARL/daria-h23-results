#!/usr/bin/env julia
# Bounded orchestration adapter only; original IRIS scientific source is unchanged.
module IRISH3Final752
using SHA, TOML, LinearAlgebra
const HERE=@__DIR__
const ROOT="/home/gabiel/Documents/GitHub/JadeJcade-runs/iris-bp-r12-h3-final752-20261215-001/frozen-source-003"
const RUNNER=joinpath(ROOT,"experiments","receiver-compatibility-n1024")
const COMMIT="4605e5f283b317c1ab4cb9000f0466257a290995"
const OUTPUT=joinpath(HERE,"output")
const PIN_PATH=joinpath(HERE,"runtime-pins.toml")
const PINS=TOML.parsefile(PIN_PATH)
const SELF_SHA=bytes2hex(open(sha256,@__FILE__))
const PIN_SHA=bytes2hex(open(sha256,PIN_PATH))
const INPUT_ROOT="/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001/inputs"
const REFERENCE=joinpath(INPUT_ROOT,"reference.toml")
const FIRST=8273
const LAST=9024
const TOTAL=752
const AUTHORIZATION="H3-R12-IRIS-FINAL752-20261215-002"
const ORIGINAL_RUNNER_SHA="90c20bf88cf936c3ff9168ace902746749b3cb2a3512fe36489a37a853d2b583"
sha(path)=bytes2hex(open(sha256,path))
need(ok,message)=ok || error(message)
need(sha(joinpath(RUNNER,"iris_campaign.jl"))==ORIGINAL_RUNNER_SHA,"Frozen IRIS scientific runner differs")
include(joinpath(RUNNER,"iris_campaign.jl"))
const C=IRISCampaign
const F=C.F
const CompatibleN1024Fixtures=F
include(joinpath(HERE,"input_bundle_final752.jl"))
const B=CompatibleIRISInputBundle
const VERIFIED_STATES=Dict{String,String}()
function source_guard()
    need(get(ENV,"DARIA_IRIS_NUMERICAL_LOCK","")=="/tmp/jadejcade-r3-exclusive.lock","Explicit global numerical route is required")
    need(sha(@__FILE__)==SELF_SHA && sha(PIN_PATH)==PIN_SHA,"Frozen wrapper/pins changed")
    need(readchomp(`git -c index.threads=1 -C $ROOT rev-parse HEAD`)==COMMIT,"Frozen source commit differs")
    need(success(`git -c index.threads=1 -C $ROOT diff --quiet $COMMIT --`),"Tracked scientific source changed")
    need(sha(joinpath(RUNNER,"iris_campaign.jl"))==ORIGINAL_RUNNER_SHA,"Original scientific runner changed")
    need(PINS["authorization"]==AUTHORIZATION && PINS["source_commit"]==COMMIT,"Wrong bounded IRIS authorization")
    for (name,key) in (("completion.toml","completion_sha256"),("canonical-input-request.toml","request_sha256"),
        ("source-provenance.toml","provenance_sha256"),("reference.toml","reference_sha256"))
        need(sha(joinpath(INPUT_ROOT,name))==PINS[key],"Frozen prospective input manifest changed")
    end
    for (path,digest) in PINS["source_pins"]
        need(isfile(path) && !islink(path) && sha(path)==digest,"Pinned orchestration or validation source changed")
    end
    ref=TOML.parsefile(REFERENCE);meta=ref["metadata"]
    need(meta["N"]==1024 && meta["rate"]=="1/2" && meta["hydrophone"]==3 &&
        meta["case_start"]==FIRST && meta["case_end"]==LAST &&
        meta["newly_registered"] && !meta["historical_reference"] &&
        Set(keys(ref["cases"]))==Set(C.population(3)[FIRST:LAST]),"Wrong prospective physical-input scope")
    nothing
end
function own_paths()
    paths=Dict("iris-final752/"*name=>joinpath(HERE,name) for name in
        ("run_final752.jl","input_bundle_final752.jl","controller_final752.py","test_final752.py","runtime-pins.toml",
         "registration.json","prefix-preservation.json","config.json","prior-attempt-review.json"))
    for (path,digest) in PINS["source_pins"]
        paths["iris-final752/pinned/"*digest]=path
    end
    paths
end
Core.eval(C,:(const Final752Orchestration=$(@__MODULE__)))
@eval C function bundle_module()
    Final752Orchestration.B
end
# Keep the original source-closure algorithm, adding only the frozen adapter/evidence.
@eval C function snapshot(paths,output)
    G=Final752Orchestration
    G.source_guard()
    merged=merge(paths,G.own_paths())
    records=Dict{String,Any}();unique_hashes=Set{String}();bytes=0
    mkpath(joinpath(output,"source_snapshot"))
    for label in sort!(collect(keys(merged)))
        path=realpath(merged[label]);digest=sha_file(path)
        relative=joinpath("source_snapshot",digest);destination=joinpath(output,relative)
        if !(digest in unique_hashes)
            bytes+=filesize(path);push!(unique_hashes,digest)
            bytes<=128*1024^2 || error("Source closure exceeds128MiB")
        end
        isfile(destination) || cp(path,destination;force=false)
        sha_file(destination)==digest || error("Source snapshot hash differs")
        records[label]=Dict("path"=>path,"sha256"=>digest,"snapshot"=>relative,"bytes"=>filesize(path))
    end
    records
end
# Register the new interval without changing the inherited scientific profile ID.
@eval C function write_toml(path,value;replace=false)
    G=Final752Orchestration
    if abspath(path)==joinpath(G.OUTPUT,"run.toml")
        value=merge(value,Dict{String,Any}(
            "orchestration_attempt_id"=>G.AUTHORIZATION,
            "prospective_new_inputs"=>true,"historical_reference_equivalence_claimed"=>false,
            "existing_iris_prefix_cases"=>8272,"old_results_modified"=>false,
            "orchestration_wrapper_sha256"=>G.SELF_SHA,
            "orchestration_runtime_pins_sha256"=>G.PIN_SHA))
    end
    !replace && ispath(path) && error("Refusing to overwrite $path")
    ispath(path*".tmp") && error("Incomplete artifact retained: $path.tmp")
    mkpath(dirname(path))
    open(path*".tmp","w") do io
        TOML.print(io,value;sorted=true);flush(io)
    end
    mv(path*".tmp",path;force=replace)
    sha_file(path)
end
# Preserve native lossless gzip serialization and make its pre-score boundary explicit.
@eval C function write_state(path,state)
    G=Final752Orchestration
    ispath(path) && error("Refusing to overwrite state $path")
    ispath(path*".tmp") && error("Incomplete state retained")
    mkpath(dirname(path))
    open(path*".tmp","w") do io
        stream=Z.GzipCompressorStream(io;level=1)
        try serialize(stream,state) finally close(stream) end
    end
    isequal(read_state(path*".tmp"),state) || error("Scientific state round-trip changed")
    mv(path*".tmp",path;force=false)
    digest=sha_file(path);G.VERIFIED_STATES[abspath(path)]=digest
    digest
end
Core.eval(F,:(const Final752Orchestration=$(@__MODULE__)))
@eval F function score_word(fixture,context,word)
    G=Final752Orchestration
    G.source_guard()
    id=fixture.case.case_id
    G.need(id in G.C.population(3)[G.FIRST:G.LAST],"Scoring outside bounded interval")
    path=joinpath(G.OUTPUT,"states",id*".jls.gz")
    G.need(haskey(G.VERIFIED_STATES,path) && G.sha(path)==G.VERIFIED_STATES[path],
        "Payload scoring attempted before durable full-state readback")
    saved=G.C.read_state(path)
    G.need(isequal(saved.word,word) && saved.case_id==id &&
        saved.input_identity==fixture.identity,"Persisted scientific state differs at scoring boundary")
    length(word)==context.plan.code.n || throw(DimensionMismatch("Returned word geometry changed"))
    payload=context.payload_from_word(word)
    syndrome=count(check->isodd(count(i->word[i],check)),context.check_vars)
    fixed_valid=word[context.fixed]==context.fixed_bits[context.fixed]
    (;payload_errors=count(payload .!=fixture.truth),payload_bits=length(payload),
       syndrome,crc_valid=context.accept_word(word),known_bits_valid=fixed_valid)
end
function main(args)
    source_guard()
    options=C.arguments(args)
    need(!haskey(options,"self-test"),"Use non-numerical static tests before launch")
    need(options["hydrophone"]=="3" && options["rate"]=="1/2" &&
        options["output"]==OUTPUT && options["source-commit"]==COMMIT &&
        options["reference-index"]==REFERENCE && options["reference-sha256"]==PINS["reference_sha256"] &&
        options["case-start"]==string(FIRST) && options["case-end"]==string(LAST) &&
        options["input-bundle"]==INPUT_ROOT,"CLI exceeds the registered IRIS interval")
    C.main(args)
end
end
if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    IRISH3Final752.main(ARGS)
end

