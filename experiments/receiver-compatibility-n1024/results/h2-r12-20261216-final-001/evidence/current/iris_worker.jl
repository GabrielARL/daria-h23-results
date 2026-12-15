#!/usr/bin/env julia
# H2 input admission and retained-state orchestration; frozen IRIS mathematics is unchanged.
module H2IRISWorker
using SHA, TOML, Dates, LinearAlgebra, FFTW

const HERE=@__DIR__
const SCIENCE_ROOT="/home/gabiel/Documents/GitHub/JadeJcade-runs/iris-bp-r12-h3-final752-20261215-001/frozen-source-003"
const RUNNER=joinpath(SCIENCE_ROOT,"experiments","receiver-compatibility-n1024")
const COMMIT="4605e5f283b317c1ab4cb9000f0466257a290995"
const CAMPAIGN_SHA="90c20bf88cf936c3ff9168ace902746749b3cb2a3512fe36489a37a853d2b583"
const LOCK_PATH="/tmp/jadejcade-r3-exclusive.lock"
const FIRST=8273
const LAST=9024
const PREFLIGHT=[8273,8274]
sha(path)=bytes2hex(open(sha256,path))
need(ok,message)=ok || error(message)
utc()=string(now(UTC))
need(sha(joinpath(RUNNER,"iris_campaign.jl"))==CAMPAIGN_SHA,"Frozen IRIS runner changed")
include(joinpath(RUNNER,"iris_campaign.jl"))
const C=IRISCampaign
const F=C.F
const IA=C.IA
const CompatibleN1024Fixtures=F
include(joinpath(HERE,"input_bundle_h2.jl"))
const B=CanonicalH2Inputs

function numerical_lock_guard()
    need(get(ENV,"DARIA_IRIS_NUMERICAL_LOCK","")==LOCK_PATH,"Explicit global numerical lock route required")
    fd=parse(Int,get(ENV,"DARIA_NUMERICAL_LOCK_FD","-1"))
    owner=parse(Int,get(ENV,"DARIA_CONTROLLER_PID","-1"))
    need(fd>=3 && owner>1 && owner!=getpid(),"Controller-owned inherited lock FD required")
    route=stat(LOCK_PATH); inherited=stat("/proc/self/fd/$fd")
    controller=stat("/proc/$owner/fd/$fd")
    need(route.inode==inherited.inode==controller.inode &&
        route.device==inherited.device==controller.device,"Inherited lock descriptor names a different file")
    owned=any(eachline("/proc/locks")) do line
        fields=split(line)
        length(fields)>=8 && fields[2]=="FLOCK" && fields[3]=="ADVISORY" &&
            fields[4]=="WRITE" && fields[5]==string(owner) &&
            last(split(fields[6],':'))==string(route.inode) && fields[7]=="0" && fields[8]=="EOF"
    end
    need(owned,"Actual controller PID does not own the global exclusive FLOCK")
    need(ccall(:flock,Cint,(Cint,Cint),fd,2|4)==0,"Inherited open-file-description lock is unavailable")
    need(Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1,"One numerical thread required")
    for name in ("JULIA_NUM_THREADS","OPENBLAS_NUM_THREADS","OMP_NUM_THREADS","MKL_NUM_THREADS","FFTW_NUM_THREADS")
        need(get(ENV,name,"")=="1","One-core environment missing: $name")
    end
    (;controller_pid=owner,inherited_lock_fd=fd,lock_inode=route.inode)
end

function write_exclusive(path,bytes)
    need(!ispath(path) && !ispath(path*".tmp"),"Existing/incomplete artifact retained: $path")
    mkpath(dirname(path))
    io=Base.Filesystem.open(path*".tmp",Base.Filesystem.JL_O_WRONLY|Base.Filesystem.JL_O_CREAT|Base.Filesystem.JL_O_EXCL,0o600)
    try
        write(io,bytes); flush(io)
        need(ccall(:fsync,Cint,(Cint,),Base.fd(io))==0,"Artifact fsync failed")
    finally
        close(io)
    end
    mv(path*".tmp",path;force=false)
    sha(path)
end
function write_toml(path,record)
    io=IOBuffer(); TOML.print(io,record;sorted=true)
    write_exclusive(path,take!(io))
end
function safe_path(output,relative)
    need(!isabspath(relative),"Artifact path must be relative")
    path=abspath(joinpath(output,relative))
    need(startswith(path,abspath(output)*string(Base.Filesystem.path_separator)),"Artifact escapes output")
    path
end
stop_requested(output)=any(isfile,(joinpath(output,"STOP"),joinpath(HERE,"STOP"),joinpath(HERE,"control","STOP")))
function source_guard(run,path,digest)
    numerical_lock_guard()
    need(sha(path)==digest,"Registered RUN changed")
    need(run["receiver"]=="iris" && run["source_commit"]==COMMIT && run["N"]==1024 &&
        run["rate"]=="1/2" && run["hydrophone"]==2,"Wrong IRIS scientific registration")
    rows=run["files"]; names=[r["path"] for r in rows]
    need(issorted(names) && length(unique(names))==length(names),"RUN source inventory is not sorted/unique")
    records=Dict{String,String}()
    for row in rows
        p=row["path"]; h=row["sha256"]
        need(isabspath(p) && isfile(p) && !islink(p) && sha(p)==h,"Registered source changed: $p")
        records[p]=h
    end
    for p in (@__FILE__,joinpath(HERE,"input_bundle_h2.jl"),run["pins_path"],run["reference_path"],run["scientific_source_run_path"])
        need(haskey(records,abspath(p)),"RUN omits mandatory source/evidence: $p")
    end
    need(sha(run["pins_path"])==run["pins_sha256"] &&
        sha(run["reference_path"])==run["reference_sha256"] &&
        sha(run["scientific_source_run_path"])==run["scientific_source_run_sha256"],"Run evidence binding changed")
    old=TOML.parsefile(run["scientific_source_run_path"])
    need(old["source_commit"]==COMMIT,"Wrong archived IRIS source lineage")
    for row in values(old["sources"])
        need(get(records,row["path"],"")==row["sha256"],"Original scientific source/evidence omitted or changed")
    end
    need(sha(joinpath(RUNNER,"iris_campaign.jl"))==CAMPAIGN_SHA,"Original IRIS mathematics changed")
    C.check_source_commit(COMMIT)
    records
end
function source_completeness(records,runtime,reference,input_root)
    for (_,path) in C.source_paths(runtime,reference,B,input_root)
        p=realpath(path)
        need(haskey(records,p) && records[p]==sha(p),"RUN omits active IRIS source: $p")
    end
    true
end
function scratch_state(prepared)
    Dict(string(name)=>C.portable(getfield(prepared.modem.bp_scratch,name))
        for name in fieldnames(typeof(prepared.modem.bp_scratch)))
end
function decode(context,is_preflight)
    if !is_preflight
        return IA.decode_variant(:iris_bp,context;optimized=true),nothing
    end
    native=IA.decode_variant(:iris_bp,context;optimized=false)
    prepared=IA.prepare_variant!(:iris_bp,context)
    native_scratch=scratch_state(prepared)
    actual=IA.decode_variant(:iris_bp,context;optimized=true)
    optimized_scratch=scratch_state(prepared)
    C.validate_raw(native.raw_result); C.validate_raw(actual.raw_result)
    gate=(;native_raw=C.portable(native.raw_result),optimized_raw=C.portable(actual.raw_result),
        native_word=copy(native.word),optimized_word=copy(actual.word),
        native_payload=copy(native.payload),optimized_payload=copy(actual.payload),
        native_bp_scratch=native_scratch,optimized_bp_scratch=optimized_scratch)
    validate_native_gate(gate)
    actual,gate
end
function validate_native_gate(gate)
    need(gate!==nothing,"Native preflight proof absent")
    C.validate_raw(gate.native_raw); C.validate_raw(gate.optimized_raw)
    need(isequal(gate.native_raw,gate.optimized_raw) && isequal(gate.native_word,gate.optimized_word) &&
        isequal(gate.native_payload,gate.optimized_payload) && isequal(gate.native_bp_scratch,gate.optimized_bp_scratch),
        "Native/optimized full arrays or BP scratch differ")
    true
end
function persist_state(path,state)
    need(!ispath(path) && !ispath(path*".tmp"),"Existing/incomplete scientific state retained")
    digest=C.write_state(path,state)
    io=open(path,"r")
    try need(ccall(:fsync,Cint,(Cint,),Base.fd(io))==0,"Scientific state fsync failed") finally close(io) end
    restored=C.read_state(path)
    need(sha(path)==digest && isequal(restored,state),"Full saved-state readback differs")
    C.validate_raw(restored.raw)
    need(isequal(restored.word,BitVector(restored.raw.selected_lpost_metric .> 0)),"Saved word differs from selected native metrics")
    restored.native_gate===nothing || validate_native_gate(restored.native_gate)
    digest,restored
end
function authenticate_completed(output,index,run_sha,reference;native_required=false)
    id=C.population(2)[index]
    receipt_path=joinpath(output,"cases",id*".toml")
    marker_path=joinpath(output,"completion",id*".toml")
    need(isfile(receipt_path) && isfile(marker_path),"Required completed preflight case absent: $id")
    r=TOML.parsefile(receipt_path); m=TOML.parsefile(marker_path)
    need(r["status"]=="complete" && r["case_index"]==index && r["case_id"]==id &&
        r["source_commit"]==COMMIT && r["run_sha256"]==run_sha && r["receiver"]=="iris" &&
        r["state_persisted_before_payload_scoring"] && r["state_lossless_readback_verified"],"Completed case binding differs")
    need(m["case_index"]==index && m["case_id"]==id && m["run_sha256"]==run_sha &&
        m["receipt_sha256"]==sha(receipt_path) && m["state_sha256"]==r["state_sha256"],"Completed marker binding differs")
    path=safe_path(output,r["state_path"])
    need(sha(path)==r["state_sha256"] && filesize(path)==r["state_bytes"],"Completed full state changed")
    saved=C.read_state(path)
    need(saved.case_index==index && saved.case_id==id && saved.source_commit==COMMIT && saved.run_sha256==run_sha &&
        saved.input_identity==r["input_identity"] && saved.input_sha256==r["input_sha256"],"Saved state identity differs")
    C.validate_identity(saved.input_identity,reference.cases[id]); C.validate_raw(saved.raw)
    need(isequal(saved.word,BitVector(saved.raw.selected_lpost_metric .> 0)) &&
        C.bits_sha(saved.word)==r["word_sha256"] && C.bits_sha(saved.payload)==r["decoded_payload_sha256"],"Saved decoded arrays differ")
    if native_required
        need(r["native_optimized_exact"] && index in PREFLIGHT,"Native gate receipt differs")
        validate_native_gate(saved.native_gate)
        need(isequal(saved.raw,saved.native_gate.optimized_raw) && isequal(saved.word,saved.native_gate.optimized_word) &&
            isequal(saved.payload,saved.native_gate.optimized_payload),"Preflight saved result differs from native gate")
    end
    true
end
function run_cases(run,run_path,run_sha,output,indices,mode,runtime,reference)
    records=source_guard(run,run_path,run_sha)
    source_completeness(records,runtime,reference,run["input_root"])
    binding=B.binding(run["input_root"])
    need(binding["reference_sha256"]==run["reference_sha256"],"Registered H2 reference differs")
    if mode=="campaign"
        for index in PREFLIGHT
            authenticate_completed(output,index,run_sha,reference;native_required=true)
        end
    end
    cache=Dict{Symbol,Any}(); complete=0
    for index in indices
        stop_requested(output) && return complete,"paused"
        source_guard(run,run_path,run_sha); C.disk_guard(output)
        id=C.population(2)[index]
        for (folder,extension) in (("cases",".toml"),("completion",".toml"),("states",".jls.gz"),("attempts",".toml"))
            p=joinpath(output,folder,id*extension)
            need(!ispath(p) && !ispath(p*".tmp"),"Refusing to recompute or overwrite retained case $id")
        end
        write_toml(joinpath(output,"attempts",id*".toml"),Dict("status"=>"started","receiver"=>"iris",
            "case_index"=>index,"case_id"=>id,"mode"=>mode,"source_commit"=>COMMIT,
            "run_sha256"=>run_sha,"julia_pid"=>getpid(),"started_utc"=>utc()))
        fixture=B.materialize(runtime,id,run["input_root"],reference.cases[id])
        C.validate_identity(fixture.identity,reference.cases[id])
        context=C.prepare_context(fixture,cache)
        configuration=C.configuration(context)
        before=F.input_digest(context)
        actual,native_gate=decode(context,mode=="preflight")
        C.validate_raw(actual.raw_result)
        need(actual.numerical_valid && F.input_digest(context)==before,"IRIS numerical/input guard failed")
        state=(;schema_version=1,receiver="iris",N=1024,rate="1/2",hydrophone=2,
            case_index=index,population_case_index=index,case_id=id,source_commit=COMMIT,run_sha256=run_sha,
            input_sha256=before,input_identity=copy(fixture.identity),configuration,
            word=copy(actual.word),payload=copy(actual.payload),raw=C.portable(actual.raw_result),native_gate)
        state_path=joinpath(output,"states",id*".jls.gz")
        state_sha,saved=persist_state(state_path,state)
        # This is the first truth-dependent payload scoring operation.
        need(saved.input_identity==fixture.identity && isequal(saved.word,actual.word) &&
            isequal(saved.payload,actual.payload) && sha(state_path)==state_sha,"Pre-score persisted state differs")
        score=F.score_word(fixture,context,saved.word)
        need(score.syndrome==actual.syndrome && score.known_bits_valid==actual.known_bits_valid &&
            isequal(saved.payload,context.payload_from_word(saved.word)),"Independent IRIS score differs")
        strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
        selected=only(r for r in saved.raw.rounds if r.round==saved.raw.selected_round)
        need(strict==selected.strict,"Native/independent strict acceptance differs")
        receipt=Dict{String,Any}("schema_version"=>1,"status"=>"complete","receiver"=>"iris",
            "N"=>1024,"rate"=>"1/2","hydrophone"=>2,"case_index"=>index,"population_case_index"=>index,
            "case_id"=>id,"source_commit"=>COMMIT,"run_sha256"=>run_sha,
            "input_sha256"=>before,"input_identity"=>fixture.identity,"reference_sha256"=>reference.digest,
            "canonical_five_hashes_agree"=>true,"corrected_hash_is_receiver_frontend_specific"=>true,
            "input_origin"=>fixture.identity["input_origin"],"newly_registered_case"=>fixture.identity["newly_registered_case"],
            "recovered_preexisting_identity"=>fixture.identity["recovered_preexisting_identity"],
            "configuration"=>configuration,"state_path"=>relpath(state_path,output),"state_sha256"=>state_sha,
            "state_bytes"=>filesize(state_path),"word_sha256"=>C.bits_sha(saved.word),
            "decoded_payload_sha256"=>C.bits_sha(saved.payload),"state_persisted_before_payload_scoring"=>true,
            "state_lossless_readback_verified"=>true,"lossless_readback"=>true,"native_optimized_exact"=>mode=="preflight",
            "native_full_raw_exact"=>mode=="preflight","native_bp_scratch_exact"=>mode=="preflight",
            "numerical_status"=>"passed","strict_success"=>strict,"strict_accepted"=>strict,
            "false_accept"=>strict && score.payload_errors>0,"decoder_calls"=>saved.raw.decoder_calls,
            "iterations_run"=>saved.raw.decoder_iterations,"feedback_updates"=>length(saved.raw.rounds)-1,
            "selected_round"=>saved.raw.selected_round,"completed_utc"=>utc())
        for key in keys(score); receipt[string(key)]=getproperty(score,key); end
        receipt_sha=write_toml(joinpath(output,"cases",id*".toml"),receipt)
        write_toml(joinpath(output,"completion",id*".toml"),Dict("status"=>"complete",
            "case_index"=>index,"case_id"=>id,"run_sha256"=>run_sha,"receipt_sha256"=>receipt_sha,
            "state_sha256"=>state_sha,"completed_utc"=>utc()))
        complete+=1
        println("IRIS H2 index=$index case=$id complete errors=$(score.payload_errors)"); flush(stdout)
        fixture=nothing; context=nothing; actual=nothing; native_gate=nothing; state=nothing; saved=nothing
        GC.gc(true)
    end
    complete,"complete"
end
function main(args)
    need(length(args)==5,"Usage: iris_worker.jl RUN_TOML RUN_SHA OUTPUT INDICES MODE")
    run_path,run_sha,output,index_text,mode=args
    need(isabspath(run_path) && isabspath(output) && occursin(r"^[a-f0-9]{64}$",run_sha),"Absolute paths and exact RUN SHA required")
    need(mode in ("preflight","campaign"),"Unknown worker mode")
    indices=parse.(Int,split(index_text,','))
    need(!isempty(indices) && issorted(indices) && length(unique(indices))==length(indices) &&
        all(i->FIRST<=i<=LAST,indices),"IRIS indices exceed registered H2 tail")
    need(mode=="preflight" ? indices==PREFLIGHT : all(i->i>last(PREFLIGHT),indices),"Preflight/campaign selection differs")
    need(sha(run_path)==run_sha,"RUN SHA differs before parsing")
    run=TOML.parsefile(run_path); source_guard(run,run_path,run_sha)
    need(isabspath(run["output_root"]) && abspath(output)==abspath(run["output_root"]),"Output root differs from registered run")
    for folder in ("cases","completion","states","attempts","worker_attempts"); mkpath(joinpath(output,folder)); end
    attempt=joinpath(output,"worker_attempts","$mode-$(first(indices))-$(last(indices))")
    write_toml(attempt*"-start.toml",Dict("status"=>"started","mode"=>mode,"receiver"=>"iris",
        "indices"=>indices,"run_sha256"=>run_sha,"julia_pid"=>getpid(),"started_utc"=>utc()))
    try
        selected=(;ids=C.population(2)[FIRST:LAST])
        reference=C.load_reference(run["reference_path"],run["reference_sha256"],2,selected)
        runtime=F.load_runtime()
        count,status=Base.invokelatest(run_cases,run,run_path,run_sha,output,indices,mode,runtime,reference)
        write_toml(attempt*"-terminal.toml",Dict("status"=>status,"mode"=>mode,"receiver"=>"iris",
            "completed_this_attempt"=>count,"requested_cases"=>length(indices),"run_sha256"=>run_sha,"ended_utc"=>utc()))
    catch err
        write_toml(attempt*"-failed.toml",Dict("status"=>"failed","mode"=>mode,"receiver"=>"iris",
            "run_sha256"=>run_sha,"error"=>sprint(showerror,err,catch_backtrace()),"ended_utc"=>utc()))
        rethrow()
    end
end
end
if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    H2IRISWorker.main(ARGS)
end
