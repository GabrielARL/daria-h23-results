#!/usr/bin/env julia
# Scoped orchestration only: frozen s2-log equations and 50-update schedule.
module H2DARIAWorker
using SHA, TOML, Serialization, LinearAlgebra, FFTW, Dates
const TOOLS = @__DIR__
const SCIENCE_ROOT = "/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213"
const RUNNER = joinpath(SCIENCE_ROOT,"experiments","receiver-compatibility-n1024")
const COMMIT = "6840bb2a8076d50f799940da3f5107b42b555b0c"
const CAMPAIGN_SHA = "c9b3db37a8dfdeb5472e06da6010e3fa8ab861b819a5a9ec6eff043c58967990"
const ORIGINAL_BACKEND_SHA = "d8b6b63e7d09aa232f884a7fdf1f11b38f825be601dc449a84fbeaabc5e2cedc"
const RUNTIME_CONFIG_SHA = "0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2"
const CANONICAL_CONFIG_SHA = "47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960"
const GRAPH_SHA = "a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34"
const ROUTE = "/tmp/jadejcade-r3-exclusive.lock"
const FIVE = ("payload","transmitted","replayed","noise","received")
const FIRST = 8988
const LAST = 9024
const PREFLIGHT = [8988,8989]
const RESERVE = 10*1024^3
const TEMPORARY_RESERVE = 512*1024^2
need(ok,why) = ok || error(why)
utc() = string(now(UTC))
function sha(path)
    need(isfile(path) && !islink(path),"Missing or linked pinned file: $path")
    bytes2hex(open(sha256,path))
end
function pinned(path,digest)
    need(occursin(r"^[a-f0-9]{64}$",digest) && sha(path)==digest,"Pinned file changed: $path")
    path
end
function lock_guard()
    need(get(ENV,"DARIA_IRIS_NUMERICAL_LOCK","")==ROUTE,"Actual global numerical lock route differs")
    fd=parse(Int,ENV["DARIA_NUMERICAL_LOCK_FD"])
    owner=parse(Int,ENV["DARIA_CONTROLLER_PID"])
    a,b,c=stat(ROUTE),stat("/proc/self/fd/$fd"),stat("/proc/$owner/fd/$fd")
    need((a.device,a.inode)==(b.device,b.inode)==(c.device,c.inode),"Inherited global numerical lock descriptor differs")
    owned=any(readlines("/proc/locks")) do line
        fields=split(line)
        length(fields)>=6 && fields[2]=="FLOCK" && fields[4]=="WRITE" &&
            fields[5]==string(owner) && last(split(fields[6],':'))==string(a.inode)
    end
    need(owner!=getpid() && owned,"Actual Python controller does not own the inherited global flock")
    need(ccall(:flock,Cint,(Cint,Cint),fd,2|4)==0,"Inherited numerical flock is not exclusive")
    need(Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1,"Numerical thread count differs")
    for name in ("JULIA_NUM_THREADS","OPENBLAS_NUM_THREADS","OMP_NUM_THREADS","FFTW_NUM_THREADS","MKL_NUM_THREADS")
        need(get(ENV,name,"")=="1","Actual thread environment differs: $name")
    end
    nothing
end
function source_guard(run,run_path,run_sha)
    pinned(run_path,run_sha)
    need((run["receiver"],run["source_commit"],run["N"],run["rate"],run["hydrophone"])==
        ("daria",COMMIT,1024,"1/2",2),"Wrong DARIA receiver registration")
    need(readchomp(`git -C $SCIENCE_ROOT rev-parse HEAD`)==COMMIT &&
        success(`git -C $SCIENCE_ROOT diff --quiet $COMMIT --`),"Frozen scientific checkout differs from its registered commit")
    need(run["pins_path"]==joinpath(TOOLS,"runtime-pins.toml") &&
        run["reference_path"]==joinpath(run["input_root"],"reference.toml"),"Shared loader pin/reference paths differ")
    files=Dict{String,String}()
    for row in run["files"]
        path=row["path"];need(isabspath(path) && !haskey(files,path),"Duplicate or relative registered source path")
        pinned(path,row["sha256"]);files[path]=row["sha256"]
    end
    need(issorted([row["path"] for row in run["files"]]),"Registered source paths must be sorted")
    for path in (@__FILE__,joinpath(TOOLS,"input_bundle_h2.jl"),run["pins_path"],run["reference_path"])
        need(haskey(files,abspath(path)),"Worker/loader/pins/reference absent from registered closure: $path")
    end
    pinned(run["pins_path"],run["pins_sha256"]);pinned(run["reference_path"],run["reference_sha256"])
    original=TOML.parsefile(pinned(run["scientific_source_run_path"],run["scientific_source_run_sha256"]))
    need(original["source_commit"]==COMMIT,"Frozen scientific run commit differs")
    for row in values(original["sources"])
        need(get(files,row["path"],"")==row["sha256"],"Original scientific source omitted or changed")
    end
    pinned(joinpath(RUNNER,"s2_log_campaign.jl"),CAMPAIGN_SHA)
    pinned(joinpath(RUNNER,"log_error_backend.jl"),ORIGINAL_BACKEND_SHA)
    reference=TOML.parsefile(run["reference_path"])
    need(reference["metadata"]["N"]==1024 && reference["metadata"]["rate"]=="1/2" &&
        reference["metadata"]["hydrophone"]==2 && reference["metadata"]["recovered_existing_cases"]==715 &&
        reference["metadata"]["newly_registered_cases"]==37 && reference["metadata"]["all_cases_new"]===false,
        "Registered H2 input split differs")
    reference
end
function load_science()
    holder=Module(gensym(:FrozenH2DARIA))
    Base.include(holder,joinpath(RUNNER,"s2_log_campaign.jl"))
    Base.include(holder,joinpath(RUNNER,"log_error_backend.jl"))
    C=getfield(holder,:S2LogCampaign);F=C.F
    Core.eval(holder,:(const CompatibleN1024Fixtures=$F))
    Base.include(holder,joinpath(TOOLS,"input_bundle_h2.jl"))
    (;C,F,OLD=getfield(holder,:LogErrorBackend),B=getfield(holder,:CanonicalH2Inputs))
end
function paths(output,id)
    (;receipt=joinpath(output,"cases",id*".toml"),marker=joinpath(output,"completion",id*".toml"),
      state=joinpath(output,"states",id*".jls"),attempt=joinpath(output,"attempts",id*".toml"))
end
function existing(science,output,id,index,run_sha)
    C=science.C;p=paths(output,id)
    found=map(ispath,(p.receipt,p.marker,p.state))
    all(!,found) && return nothing
    need(all(found),"Orphaned state/receipt/marker retained; no automatic rerun")
    r=TOML.parsefile(p.receipt);m=TOML.parsefile(p.marker)
    need(r["status"]=="complete" && r["receiver"]=="daria" && r["source_commit"]==COMMIT &&
        r["N"]==1024 && r["rate"]=="1/2" && r["hydrophone"]==2 &&
        r["case_index"]==index && r["case_id"]==id && r["run_sha256"]==run_sha &&
        r["state_path"]==joinpath("states",id*".jls") && r["state_bytes"]==filesize(p.state) &&
        r["state_sha256"]==sha(p.state),"Existing DARIA state binding differs")
    need(m["case_index"]==index && m["case_id"]==id && m["run_sha256"]==run_sha &&
        m["receipt_sha256"]==sha(p.receipt) && m["state_sha256"]==r["state_sha256"],"Existing DARIA completion marker differs")
    saved=open(deserialize,p.state)
    need(saved.case_id==id && saved.case_index==index && saved.source_commit==COMMIT && saved.run_sha256==run_sha &&
        saved.input_sha256==r["input_sha256"] && C.scientific_equal(saved.input_identity,r["input_identity"]) &&
        C.scientific_equal(saved.configuration,r["configuration"]) && C.word_sha(C.field(saved.raw,:word))==r["word_sha256"],
        "Existing full DARIA saved state differs")
    C.validate_raw(saved.raw);C.validate_config(saved.configuration)
    need(r["state_persisted_before_payload_scoring"] && r["saved_state_readback_verified"] && r["lossless_readback"] && r["iterations_run"]==50,
        "Existing DARIA persistence/work gate absent")
    if r["native_optimized_exact"]
        C.validate_raw(saved.native_raw)
        need(C.scientific_equal(saved.native_raw,saved.raw),"Existing native/optimized preflight differs")
    end
    r
end
function identity_guard(fixture,expected,index)
    actual=fixture.identity
    for field in ((map(x->x*"_sha256",FIVE))...,"configuration","snapshot","payload_seed","noise_seed","payload_bits")
        need(haskey(actual,field) && actual[field]==expected[field],"H2 physical input identity differs: $field")
    end
    need(FIRST<=index<=LAST && expected["newly_registered_case"]===true && expected["recovered_preexisting_identity"]===false &&
        actual["newly_registered_case"]===true && actual["recovered_preexisting_identity"]===false &&
        actual["input_origin"]==expected["input_origin"]=="newly_registered_previously_unrun_h2_input",
        "DARIA may run only the 37 genuinely new H2 cases")
    need(fixture.context.graph.parity_sha256==GRAPH_SHA && fixture.context.code.n==10200 && fixture.context.code.k==5100,
        "Half-rate LDPC geometry differs")
    need(expected["configuration_sha256"]==CANONICAL_CONFIG_SHA,"Canonical configuration identity differs")
    actual
end
function paused(run_path,output)
    any(ispath,(joinpath(TOOLS,"STOP"),joinpath(TOOLS,"control","STOP"),
        joinpath(dirname(run_path),"STOP"),joinpath(output,"STOP")))
end
function disk_guard(output)
    need(Base.Filesystem.diskstat(output).available>RESERVE+TEMPORARY_RESERVE,"Insufficient full-state temporary reserve above10GiB")
end
function run_case(science,run,run_path,run_sha,output,index,id,mode,reference,runtime,cache)
    C,F,OLD,B=science.C,science.F,science.OLD,science.B
    source_guard(run,run_path,run_sha);lock_guard();disk_guard(output)
    p=paths(output,id)
    need(!ispath(p.attempt),"Prior DARIA case attempt retained; numerical failure must be reviewed")
    C.write_toml(p.attempt,Dict("status"=>"started","case_index"=>index,"case_id"=>id,"run_sha256"=>run_sha,
        "receiver"=>"daria","mode"=>mode,"automatic_retry"=>false,"started_utc"=>utc()))
    fixture=Base.invokelatest(B.materialize,runtime,id,run["input_root"],reference["cases"][id])
    identity_guard(fixture,reference["cases"][id],index)
    input_identity=deepcopy(fixture.identity)
    sample_sha=runtime.paper.support.sha_signal(fixture.case.waveform)
    context=Base.invokelatest(C.prepare_context,fixture,cache)
    before=F.input_digest(context.ctx)
    need(runtime.paper.support.sha_signal(fixture.case.waveform)==sample_sha,"Decoder preparation mutated samples")
    initial_C0=copy(context.ctx.problem.C0);initial_b0=copy(context.ctx.initial_b)
    runtime_config=joinpath(runtime.record["paths"]["frozen_sonique"],"research/jade/experiments/two_lfm/configs/n1024-r05-p15.toml")
    pinned(runtime_config,RUNTIME_CONFIG_SHA)
    native_raw=nothing;native_configuration=nothing;native_derived_sources=nothing
    if mode=="preflight"
        base=C.CD.load_variant!(:speed_s2,context.ctx;optimized=false)
        original=OLD.prepare!(base)
        original_config=OLD.make_config(original,C.CD.temporal_config(context.ctx))
        native_configuration=OLD.configuration_record(original_config)
        need(C.scientific_equal(native_configuration,context.record),"Native/optimized s2-log configuration differs")
        native_derived_sources=C.portable(original.transformed_sources)
        native_raw=C.portable(Base.invokelatest(OLD.solve,original,context.ctx.problem,context.ctx.problem.C0,context.ctx.initial_b;
            owned=true,plan=context.plan,config=original_config,iterations=50,early_stop_on_accepted=false,
            accept_word=context.ctx.accept_word,channel_kkt_tolerance=1e-10,nonincrease_tolerance=1e-10))
        C.validate_raw(native_raw)
        need(F.input_digest(context.ctx)==before && runtime.paper.support.sha_signal(fixture.case.waveform)==sample_sha,
            "Native preflight mutated inputs")
    end
    raw=C.portable(Base.invokelatest(C.solve_case,context))
    C.validate_raw(raw);C.validate_config(context.record)
    exact=mode=="preflight"
    exact && need(C.scientific_equal(native_raw,raw),"Native/optimized complete 50-update raw state differs")
    need(F.input_digest(context.ctx)==before && runtime.paper.support.sha_signal(fixture.case.waveform)==sample_sha &&
        C.scientific_equal(fixture.identity,input_identity) && C.scientific_equal(C.LG.configuration_record(context.config),context.record),
        "Scientific input/configuration mutated")
    saved=(;schema_version=1,receiver="daria",N=1024,rate="1/2",hydrophone=2,case_index=index,case_id=id,
        source_commit=COMMIT,run_sha256=run_sha,input_sha256=before,input_identity,
        corrected_sample_sha256=sample_sha,configuration=context.record,initial_C0,initial_b0,
        derived_sources=C.portable(context.prepared.transformed_sources),raw,
        native_raw,native_configuration,native_derived_sources,native_optimized_exact=exact)
    digest=C.write_state(p.state,saved)
    open(p.state,"r") do io
        need(ccall(:fsync,Cint,(Cint,),Base.fd(io))==0,"Full DARIA scientific state fsync failed")
    end
    restored=open(deserialize,p.state)
    need(C.scientific_equal(saved,restored) && sha(p.state)==digest,"Lossless full DARIA saved-state readback differs")
    # Payload truth is accessed only after complete native/raw-state persistence
    # and exact readback. No state sampling or iterative truth-based selection.
    score=Base.invokelatest(F.score_word,fixture,context.ctx,C.field(raw,:word))
    need(score.payload_bits==3554,"H2 payload denominator differs")
    strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
    receipt=Dict{String,Any}("status"=>"complete","receiver"=>"daria","N"=>1024,"rate"=>"1/2","hydrophone"=>2,
        "case_index"=>index,"population_case_index"=>index,"case_id"=>id,"source_commit"=>COMMIT,"run_sha256"=>run_sha,
        "state_path"=>relpath(p.state,output),"state_sha256"=>digest,"state_bytes"=>filesize(p.state),
        "input_identity"=>input_identity,"input_sha256"=>before,"corrected_sample_sha256"=>sample_sha,
        "configuration"=>context.record,"word_sha256"=>C.word_sha(C.field(raw,:word)),
        "payload_bits"=>score.payload_bits,"payload_errors"=>score.payload_errors,"strict_success"=>strict,"strict_accepted"=>strict,
        "false_accept"=>strict && score.payload_errors>0,"syndrome"=>score.syndrome,"crc_valid"=>score.crc_valid,
        "known_bits_valid"=>score.known_bits_valid,"native_optimized_exact"=>exact,"iterations_run"=>50,"numerical_status"=>"passed",
        "state_persisted_before_payload_scoring"=>true,"saved_state_readback_verified"=>true,"lossless_readback"=>true,
        "input_origin"=>input_identity["input_origin"],"newly_registered_case"=>true,"recovered_preexisting_identity"=>false,
        "historical_reference_equivalence_claimed"=>false,"completed_utc"=>utc())
    receipt_sha=C.write_toml(p.receipt,receipt)
    C.write_toml(p.marker,Dict("case_index"=>index,"population_case_index"=>index,"case_id"=>id,"run_sha256"=>run_sha,
        "receipt_sha256"=>receipt_sha,"state_sha256"=>digest,"completed_utc"=>utc()))
    source_guard(run,run_path,run_sha)
    println("H2_DARIA_COMPLETE index=$index id=$id errors=$(score.payload_errors)");flush(stdout)
end
function execute(science,run,run_path,run_sha,output,indices,mode,reference)
    C,F,B=science.C,science.F,science.B
    ids=C.population(2)
    binding=Base.invokelatest(B.binding,run["input_root"])
    pins=TOML.parsefile(run["pins_path"])
    for key in ("completion_sha256","reference_sha256","provenance_sha256","validation_sha256")
        need(binding[key]==pins[key],"Shared loader/input registration differs: $key")
    end
    for name in ("cases","completion","states","attempts");mkpath(joinpath(output,name));end
    if mode=="campaign"
        for index in PREFLIGHT
            receipt=existing(science,output,ids[index],index,run_sha)
            need(receipt!==nothing && receipt["native_optimized_exact"]===true,"Two authenticated DARIA preflight cases must be retained")
        end
    end
    paused(run_path,output) && return Dict("status"=>"paused","receiver"=>"daria","new_cases"=>0)
    runtime=Base.invokelatest(F.load_runtime)
    Base.invokelatest(C.LG.prepare!,C.CD.load_variant!(:speed_s2,runtime;optimized=false))
    cache=Dict{Symbol,Any}();count=0
    for index in indices
        paused(run_path,output) && return Dict("status"=>"paused","receiver"=>"daria","new_cases"=>count)
        id=ids[index]
        existing(science,output,id,index,run_sha)!==nothing && continue
        Base.invokelatest(run_case,science,run,run_path,run_sha,output,index,id,mode,reference,runtime,cache)
        count+=1;GC.gc(true)
    end
    Dict("status"=>"selected_indices_complete","receiver"=>"daria","new_cases"=>count,
        "selected_cases"=>length(indices),"run_sha256"=>run_sha)
end
function main()
    need(length(ARGS)==5,"usage: daria_worker.jl RUN_TOML RUN_SHA OUTPUT INDICES MODE")
    run_path=abspath(ARGS[1]);run_sha=ARGS[2];output=abspath(ARGS[3]);mode=ARGS[5]
    run=TOML.parsefile(pinned(run_path,run_sha))
    need(mode in ("preflight","campaign"),"Unsupported DARIA worker phase")
    indices=parse.(Int,split(ARGS[4],','))
    need(!isempty(indices) && issorted(indices) && length(unique(indices))==length(indices) &&
        all(i->FIRST<=i<=LAST,indices),"DARIA may not rerun any of the completed 715 H2 cases")
    need(mode!="preflight" || indices==PREFLIGHT,"DARIA preflight must be exactly 8988,8989")
    need(mode!="campaign" || all(i->i>last(PREFLIGHT),indices),"Campaign must reuse rather than recompute the two retained preflight cases")
    need(output==abspath(run["output_root"]) && startswith(output,abspath(TOOLS)*"/"),"Receiver output is outside this registered attempt")
    need(!ispath(joinpath(output,"failure.toml")),"Preserved numerical failure requires review, not automatic retry")
    lock_guard();reference=source_guard(run,run_path,run_sha)
    paused(run_path,output) && return TOML.print(stdout,Dict("status"=>"paused","receiver"=>"daria","new_cases"=>0))
    science=load_science()
    result=Base.invokelatest(execute,science,run,run_path,run_sha,output,indices,mode,reference)
    TOML.print(stdout,result;sorted=true)
end
end
if abspath(PROGRAM_FILE)==abspath(@__FILE__);H2DARIAWorker.main();end
