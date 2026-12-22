using SHA, TOML, Dates, LinearAlgebra, Serialization, Test
length(ARGS)==6 || error("usage: RUN RUN_SHA RECEIVER OUTPUT INDICES MODE")
const RUN_PATH,RUN_SHA,RECEIVER,OUTPUT,INDICES,MODE=ARGS
bytes2hex(open(sha256,RUN_PATH))==RUN_SHA || error("Run registration changed")
const RUN=TOML.parsefile(RUN_PATH)
const LEGACY_RUN_SHA=get(RUN,"legacy_run_sha256",nothing)
const LEGACY_SOURCE_COMMIT=get(RUN,"legacy_source_commit",nothing)
function source_guard()
    for file in RUN["files"]
        bytes2hex(open(sha256,file["path"]))==file["sha256"] || error("Source changed: $(file["path"])")
    end
end
source_guard()
include("r14_worker_fixtures.jl")
include("r14_input_bundle.jl")
include(joinpath(CompatibleN2048Fixtures.BASE, "s2_log_campaign.jl"))
include("r14_daria_adapter.jl")
include(joinpath(@__DIR__, "..", "..", "..", "state_store.jl"))
include(joinpath(CompatibleN2048Fixtures.BASE,"iris_campaign.jl"))
const F=CompatibleN2048Fixtures
const B=R14InputBundle
const D=R14DARIA
const S=S2LogCampaign
const IC=IRISCampaign
const IA=IC.IA
BLAS.set_num_threads(1)
VERSION==v"1.12.6" && Threads.nthreads()==BLAS.get_num_threads()==1 || error("Runtime/thread configuration changed")
function disk_free()
    free=Ref{UInt64}(0);total=Ref{UInt64}(0);unused=Ref{UInt64}(0)
    ok=ccall((:GetDiskFreeSpaceExW,"kernel32"),stdcall,Int32,
      (Cwstring,Ref{UInt64},Ref{UInt64},Ref{UInt64}),OUTPUT,free,total,unused)
    ok!=0 || error("Cannot measure free disk space")
    free[]
end
function prepare_iris(fixture,cache)
    ctx=IC.prepare_context(fixture,cache);p=IA.prepare_variant!(:iris_bp,ctx)
    ctx.code.n==12240 && ctx.code.k==3060 && length(ctx.plan.layouts)==3 || error("IRIS geometry changed")
    p.modem.nc==2048 && p.modem.bp_iterations==8 && p.modem.baseline_likelihood===:legacy || error("IRIS modem changed")
    IC.parameter_record(p.parameters)==IC.PARAMETER_VALUES || error("IRIS parameters changed")
    (;ctx,prepared=p)
end
function authenticate_completed(index,id)
    complete=joinpath(OUTPUT,"completion",id*".toml")
    isfile(complete) || return false
    c=TOML.parsefile(complete);rpath=joinpath(OUTPUT,"cases",id*".toml")
    S.sha_file(rpath)==c["receipt_sha256"] || error("Completed receipt changed")
    r=TOML.parsefile(rpath);path=joinpath(OUTPUT,r["state_path"])
    S.sha_file(path)==c["state_sha256"]==r["state_sha256"] || error("Completed state changed")
    saved=N2048StateStore.read_state(path)
    (saved.run_sha256==RUN_SHA || saved.run_sha256==LEGACY_RUN_SHA) && saved.case_index==index && saved.receiver==RECEIVER || error("Resume registration differs")
    (r["run_sha256"]==RUN_SHA || r["run_sha256"]==LEGACY_RUN_SHA) && r["case_index"]==index && r["status"]=="complete" || error("Resume identity differs")
    b=B.bind(RUN["input_root"],RUN["hydrophone"],RUN["input_completion_sha256"],RUN["input_provenance_sha256"],RUN["input_reference_sha256"])
    expected=b.ref["cases"][id]
    all(get(saved.input_identity,k,nothing)==v for (k,v) in expected) || error("Resumed physical input identity differs")
    saved.input_identity==r["input_identity"] &&
        (saved.source_commit==RUN["source_commit"] || saved.source_commit==LEGACY_SOURCE_COMMIT) || error("Resumed provenance differs")
    RECEIVER=="daria" ? S.validate_raw(saved.raw) : IC.validate_raw(saved.raw;code_n=12240)
    true
end
function run_case(runtime,cache,index)
    id=B.population(RUN["hydrophone"])[index]
    authenticate_completed(index,id) && return
    isfile(joinpath(OUTPUT,"attempts",id*".toml")) && error("Retained unfinished attempt; no automatic retry")
    disk_free()>RUN["reserve_bytes"]+RUN["case_reserve_bytes"] || error("Disk reserve would be exceeded")
    S.write_toml(joinpath(OUTPUT,"attempts",id*".toml"),Dict("case_id"=>id,"case_index"=>index,
        "started_utc"=>S.utc(),"run_sha256"=>RUN_SHA,"receiver"=>RECEIVER))
    println("BEGIN $RECEIVER $index $id");flush(stdout)
    source_guard()
    acquired=@timed B.materialize(runtime,RUN["input_root"],RUN["hydrophone"],index,RUN["input_completion_sha256"],RUN["input_provenance_sha256"],RUN["input_reference_sha256"])
    fixture=acquired.value
    prepared=@timed (RECEIVER=="daria" ? D.prepare(fixture;cache) : prepare_iris(fixture,cache))
    c=prepared.value;ctx=c.ctx;before=F.input_digest(ctx)
    native=nothing
    if MODE=="preflight"
        println("NATIVE $RECEIVER $index");flush(stdout)
        native=RECEIVER=="daria" ? S.portable(D.solve(c;optimized=false)) :
            S.portable(IA.decode_variant(:iris_bp,ctx;optimized=false).raw_result)
    end
    println("OPTIMIZED $RECEIVER $index");flush(stdout)
    solved=@timed (RECEIVER=="daria" ? D.solve(c;optimized=true) : IA.decode_variant(:iris_bp,ctx;optimized=true))
    raw=S.portable(RECEIVER=="daria" ? solved.value : solved.value.raw_result)
    word=RECEIVER=="daria" ? copy(S.field(raw,:word)) : copy(solved.value.word)
    configuration=RECEIVER=="daria" ? c.record : IC.parameter_record(c.prepared.parameters)
    initial=RECEIVER=="daria" ? (;C0=copy(ctx.problem.C0),b0=copy(ctx.initial_b),
                derived_sources=S.portable(c.prepared.transformed_sources)) : (;)
    saved=(;schema_version=1,N=2048,rate="1/4",receiver=RECEIVER,case_index=index,case_id=id,
      run_sha256=RUN_SHA,source_commit=RUN["source_commit"],input_identity=copy(fixture.identity),
      input_sha256=before,configuration,initial,word,raw)
    state=joinpath(OUTPUT,"states",id*".jls.xz")
    digest=N2048StateStore.write_state(state,saved)
    # Full state has already been persisted and read back before any BER scoring.
    RECEIVER=="daria" ? S.validate_raw(raw) : IC.validate_raw(solved.value.raw_result;code_n=12240)
    native===nothing || S.scientific_equal(native,raw) || error("Native/optimized full state differs")
    if native!==nothing
        N2048StateStore.write_state(joinpath(OUTPUT,"equivalence",id*".jls.xz"),(;native_raw=native,optimized_raw=raw))
    end
    F.input_digest(ctx)==before || error("Receiver inputs mutated")
    RECEIVER=="daria" && S.LG.configuration_record(c.config)!=configuration && error("DARIA configuration mutated")
    score=F.score_word(fixture,ctx,word)
    strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
    if RECEIVER=="iris"
        selected=only(r for r in solved.value.raw_result.rounds if r.round==solved.value.raw_result.selected_round)
        strict==selected.strict && score.syndrome==selected.syndrome || error("IRIS score differs from native trace")
    end
    r=Dict{String,Any}("status"=>"complete","receiver"=>RECEIVER,"N"=>2048,"rate"=>"1/4",
      "case_id"=>id,"case_index"=>index,"run_sha256"=>RUN_SHA,"input_identity"=>fixture.identity,
      "source_commit"=>RUN["source_commit"],"state_path"=>relpath(state,OUTPUT),"state_sha256"=>digest,
      "state_bytes"=>filesize(state),"state_persisted_before_payload_scoring"=>true,"lossless_readback"=>true,
      "native_optimized_exact"=>MODE=="preflight","strict_accepted"=>strict,"false_accept"=>strict && score.payload_errors>0,
      "decode_seconds"=>acquired.time+prepared.time+solved.time,"solve_seconds"=>solved.time,
      "allocated_bytes"=>acquired.bytes+prepared.bytes+solved.bytes,"gc_seconds"=>acquired.gctime+prepared.gctime+solved.gctime,
      "iterations_run"=>RECEIVER=="daria" ? 50 : solved.value.raw_result.decoder_iterations,"completed_utc"=>S.utc())
    for key in keys(score);r[string(key)]=getproperty(score,key);end
    source_guard()
    rh=S.write_toml(joinpath(OUTPUT,"cases",id*".toml"),r)
    S.write_toml(joinpath(OUTPUT,"completion",id*".toml"),Dict("case_id"=>id,"case_index"=>index,
       "run_sha256"=>RUN_SHA,"receipt_sha256"=>rh,"state_sha256"=>digest))
    println("COMPLETE $RECEIVER $index errors=$(score.payload_errors) bytes=$(filesize(state))");flush(stdout)
end
function main(runtime)
    RECEIVER in ("daria","iris") && MODE in ("preflight","campaign") || error("Invalid worker mode")
    mkpath(OUTPUT);cache=Dict{Symbol,Any}()
    indices=parse.(Int,split(INDICES,','))
    all(i->i in 1:9024,indices) && issorted(indices) && length(unique(indices))==length(indices) || error("Invalid indices")
    for index in indices
        isfile(joinpath(dirname(OUTPUT),"STOP")) && error("Operator stop requested")
        try
            Base.invokelatest(run_case,runtime,cache,index)
        catch exception
            path=joinpath(OUTPUT,"failure-$(index).toml")
            isfile(path) || S.write_toml(path,Dict("status"=>"failed","case_index"=>index,"receiver"=>RECEIVER,
              "run_sha256"=>RUN_SHA,"error"=>sprint(showerror,exception,catch_backtrace()),"failed_utc"=>S.utc()))
            rethrow()
        end
        # A full collection here triggered a Julia 1.12.6 access violation in
        # gc_mark_objarray after long DARIA batches. The worker is already
        # bounded by the controller's chunk process; a non-full collection
        # releases ordinary temporary objects without entering that failing
        # full-mark path.
        GC.gc(false)
    end
    println("WORKER_COMPLETE $RECEIVER $MODE");flush(stdout)
end
runtime=F.load_runtime()
Base.invokelatest(main,runtime)
