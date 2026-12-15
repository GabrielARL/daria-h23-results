module N2048Campaign
using SHA, TOML, Serialization, LinearAlgebra, FFTW, Dates
include(joinpath(@__DIR__,"..","fixtures.jl"))
include("canonical_inputs.jl")
include(joinpath(@__DIR__,"..","daria_adapter.jl"))
include(joinpath(CompatibleN2048Fixtures.BASE,"iris_campaign.jl"))
const F=CompatibleN2048Fixtures
const C=N2048CanonicalInputs
const D=CompatibleN2048DARIA
const S=S2LogCampaign
const I=IRISCampaign
const IA=I.IA
const parameter_record=I.parameter_record
const PARAMETER_VALUES=I.PARAMETER_VALUES
const finite_tree=I.finite_tree
include("iris_validation.jl")
sha(path)=bytes2hex(open(sha256,path))
bits_sha(bits)=bytes2hex(sha256(UInt8.(bits)))
utc()=string(now(UTC))

function check_registration(path,digest)
    r=C.pinned_toml(path,digest)
    r["N"]==2048 && r["rate"]=="1/2" && r["hydrophone"]==3 && r["cases"]==9024 || error("Foreign registration")
    r["workers"]==r["threads"]==1 || error("Execution concurrency changed")
    r["preflight_indices"]==[1,706] || error("Preflight selection changed")
    VERSION==v"1.12.6" && Threads.nthreads()==1 || error("Julia runtime differs")
    check_sources(r)
    head=readchomp(Cmd([get(ENV,"DARIA_GIT","git"),"-C",r["repo"],"rev-parse","HEAD"]))
    head==r["source_commit"] || error("Frozen source commit differs")
    r
end
function check_sources(r)
    for (label,pin) in r["sources"]
        sha(pin["path"])==sha(pin["snapshot"])==pin["sha256"] || error("Source changed: $label")
    end
    true
end
function event(output,state;kwargs...)
    directory=joinpath(output,"events");mkpath(directory)
    next=length(filter(n->endswith(n,".toml"),readdir(directory)))+1
    S.write_toml(joinpath(directory,lpad(next,8,'0')*".toml"),
        Dict("state"=>state,"pid"=>getpid(),"utc"=>utc(),(string(k)=>v for (k,v) in kwargs)...))
end
function iris_configuration(context)
    p=IA.prepare_variant!(:iris_bp,context)
    context.code.n==12240 && context.code.k==6120 && length(p.layouts)==3 && p.modem.nc==2048 || error("IRIS geometry differs")
    p.modem.baseline_likelihood===:legacy && p.modem.bp_iterations==8 || error("IRIS schedule differs")
    values=I.parameter_record(p.parameters)
    values==I.PARAMETER_VALUES || error("IRIS parameters differ")
    Dict{String,Any}("receiver"=>"IRIS-BP","N"=>2048,"rate"=>"1/2","code_n"=>12240,"code_k"=>6120,
        "baseline_likelihood"=>"legacy","native_strict_early_stopping"=>true,"native_parameters"=>values)
end
function validate_result(receiver,raw)
    receiver=="daria" ? S.validate_raw(raw) : validate_raw(raw)
end
function word_from_raw(receiver,raw)
    receiver=="daria" ? BitVector(S.field(raw,:word)) : BitVector(raw.selected_lpost_metric .>0)
end
function validate_saved(saved,r,run_hash,receiver,registration)
    saved.case_id==r["case_id"] && saved.run_sha256==run_hash && saved.source_commit==registration["source_commit"] || error("Saved case identity differs")
    saved.receiver==receiver && saved.input_sha256==r["input_sha256"] && saved.population_case_index==r["population_case_index"] || error("Saved state binding differs")
    S.scientific_equal(saved.configuration,r["configuration"]) &&
        S.scientific_equal(saved.input_identity,r["input_identity"]) || error("Saved configuration/input differs")
    bits_sha(word_from_raw(receiver,saved.raw))==r["word_sha256"] || error("Saved word differs")
    validate_result(receiver,saved.raw)
    receiver=="daria" && S.validate_config(saved.configuration)
    true
end
function audit(output,registration,run_hash,receiver,bundle)
    records=Dict{String,Any}()
    for directory in ("cases","states","case_completion");mkpath(joinpath(output,directory));end
    for name in readdir(joinpath(output,"cases"))
        endswith(name,".toml") || error("Incomplete case receipt retained")
        path=joinpath(output,"cases",name);r=TOML.parsefile(path);id=r["case_id"]
        id*".toml"==name && r["status"]=="complete" && r["run_sha256"]==run_hash || error("Foreign receipt")
        index=r["population_case_index"]
        1<=index<=9024 && bundle.done["metadata"]["case_ids"][index]==id || error("Receipt index differs")
        r["state_persisted_before_payload_scoring"] && r["state_lossless_readback_verified"] && r["numerical_status"]=="passed" || error("Receipt gate missing")
        marker=TOML.parsefile(joinpath(output,"case_completion",name))
        marker["case_id"]==id && marker["run_sha256"]==run_hash && marker["receipt_sha256"]==sha(path) &&
            marker["state_sha256"]==r["state_sha256"] || error("Completion marker differs")
        r["state_path"]=="states/$id.jls.gz" || error("Unsafe state path")
        state=joinpath(output,r["state_path"])
        sha(state)==r["state_sha256"] || error("State bytes changed")
        saved=I.read_state(state);validate_saved(saved,r,run_hash,receiver,registration)
        for stage in C.FIVE
            key=stage*"_sha256"
            saved.input_identity[key]==bundle.reference["cases"][id][key] || error("Saved canonical hash differs")
        end
        records[id]=r
    end
    Set(readdir(joinpath(output,"states")))==Set(id*".jls.gz" for id in keys(records)) || error("Orphan/incomplete state retained")
    Set(readdir(joinpath(output,"case_completion")))==Set(id*".toml" for id in keys(records)) || error("Orphan/incomplete marker retained")
    records
end
function scratch(prepared)
    Dict(string(n)=>I.portable(getfield(prepared.modem.bp_scratch,n)) for n in fieldnames(typeof(prepared.modem.bp_scratch)))
end
function gate_valid(output,pilot,receiver,run_hash)
    path=joinpath(output,"validation",pilot*".toml")
    isfile(path) || return false
    r=TOML.parsefile(path)
    r["status"]=="passed" && r["run_sha256"]==run_hash && r["receiver"]==receiver || error("Equivalence gate binding differs")
    r["state_path"]=="validation/$pilot.jls.gz" || error("Unsafe gate state path")
    sha(joinpath(output,r["state_path"]))==r["state_sha256"] || error("Gate state changed")
    saved=I.read_state(joinpath(output,r["state_path"]))
    saved.run_sha256==run_hash && S.scientific_equal(saved.native_raw,saved.optimized_raw) || error("Full native equivalence differs")
    isequal(saved.native_scratch,saved.optimized_scratch) || error("Native BP scratch differs")
    validate_result(receiver,saved.native_raw);validate_result(receiver,saved.optimized_raw)
    true
end
function solve_and_gate(receiver,c,output,id,pilot,run_hash,before)
    needed=!gate_valid(output,pilot,receiver,run_hash)
    native=nothing;native_scratch=nothing
    if needed
        if receiver=="daria"
            native=S.portable(D.solve(c;optimized=false))
        else
            native=I.portable(IA.decode_variant(:iris_bp,c;optimized=false).raw_result)
            native_scratch=scratch(IA.prepare_variant!(:iris_bp,c))
        end
    end
    timed=@timed(receiver=="daria" ? D.solve(c;optimized=true) : IA.decode_variant(:iris_bp,c;optimized=true))
    raw=receiver=="daria" ? S.portable(timed.value) : I.portable(timed.value.raw_result)
    if needed
        after_scratch=receiver=="daria" ? nothing : scratch(IA.prepare_variant!(:iris_bp,c))
        gate=(;case_id=id,run_sha256=run_hash,input_sha256=before,native_raw=native,optimized_raw=raw,
            native_scratch,optimized_scratch=after_scratch)
        relative="validation/$pilot.jls.gz";digest=I.write_state(joinpath(output,relative),gate)
        validate_result(receiver,native);validate_result(receiver,raw)
        S.scientific_equal(native,raw) && isequal(native_scratch,after_scratch) || error("Native/optimized equivalence failed")
        ctx=receiver=="daria" ? c.ctx : c
        F.input_digest(ctx)==before || error("Equivalence mutated input")
        S.write_toml(joinpath(output,"validation",pilot*".toml"),Dict("status"=>"passed","receiver"=>receiver,
            "case_id"=>id,"run_sha256"=>run_hash,"state_path"=>relative,"state_sha256"=>digest,
            "full_raw_exact"=>true,"bp_scratch_exact"=>true,"input_unchanged"=>true))
    end
    (;raw,seconds=timed.time,allocated=timed.bytes,gc_seconds=timed.gctime,gate_case=needed)
end
function run_cases(registration,reg_sha,receiver,phase,runtime,budget)
    output=registration["outputs"][receiver];bundle=C.load_bundle(registration)
    run_path=joinpath(output,"run.toml")
    run=Dict("schema_version"=>1,"receiver"=>receiver,"N"=>2048,"rate"=>"1/2","hydrophone"=>3,
        "source_commit"=>registration["source_commit"],"registration_sha256"=>reg_sha,
        "input_pins"=>registration["inputs"],"population_cases"=>9024,"case_ids"=>C.population())
    if isfile(run_path);TOML.parsefile(run_path)==run || error("Run registration changed")
    else;S.write_toml(run_path,run);end
    run_hash=sha(run_path);records=audit(output,registration,run_hash,receiver,bundle)
    selected=phase=="preflight" ? registration["preflight_indices"] : collect(1:9024)
    phase=="campaign" && budget["registration_sha256"]!=reg_sha && error("Budget registration differs")
    if phase=="campaign"
        for name in ("daria","iris")
            p=joinpath(registration["outputs"][name],"preflight.toml")
            sha(p)==budget["preflight_sha256"][name] || error("Real preflight changed")
        end
    end
    contexts=Dict{String,Any}();cache=Dict{Symbol,Any}();new_cases=0
    for index in selected
        id=bundle.done["metadata"]["case_ids"][index]
        haskey(records,id) && continue
        if isfile(joinpath(output,"STOP"))
            event(output,"paused";completed_cases=length(records));return
        end
        phase=="campaign" && new_cases>=budget["max_new_cases"][receiver] &&
            (event(output,"bounded_stop";completed_cases=length(records));return)
        reserve=registration["minimum_free_disk_bytes"]+(phase=="campaign" ? 4budget["maximum_state_bytes"][receiver] : 1024^3)
        Base.Filesystem.diskstat(output).available>reserve || error("Disk reserve insufficient before case")
        event(output,"running";completed_cases=length(records),case_id=id,case_index=index,phase)
        setup=@timed C.materialize(runtime,bundle,index,contexts)
        fixture=setup.value
        c=receiver=="daria" ? D.prepare(fixture;cache) : I.prepare_context(fixture,cache)
        ctx=receiver=="daria" ? c.ctx : c
        config=receiver=="daria" ? c.record : iris_configuration(c)
        before=F.input_digest(ctx);pilot=fixture.context.pilot
        solved=solve_and_gate(receiver,c,output,id,pilot,run_hash,before)
        saved=(;schema_version=1,receiver,case_id=id,population_case_index=index,
            source_commit=registration["source_commit"],run_sha256=run_hash,input_sha256=before,
            input_identity=fixture.identity,configuration=config,corrected_waveform=copy(ctx.waveform),
            initial_C0=receiver=="daria" ? copy(ctx.problem.C0) : nothing,
            initial_b0=receiver=="daria" ? copy(ctx.initial_b) : nothing,raw=solved.raw)
        relative="states/$id.jls.gz";path=joinpath(output,relative)
        digest=I.write_state(path,saved)
        validate_result(receiver,solved.raw)
        F.input_digest(ctx)==before || error("Receiver mutated input")
        word=word_from_raw(receiver,solved.raw)
        score=F.score_word(fixture,ctx,word)
        strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
        if receiver=="iris"
            selected_round=only(x for x in solved.raw.rounds if x.round==solved.raw.selected_round)
            strict==selected_round.strict || error("Independent strict acceptance differs")
        end
        receipt=Dict{String,Any}("status"=>"complete","receiver"=>receiver,"N"=>2048,"rate"=>"1/2","hydrophone"=>3,
            "case_id"=>id,"population_case_index"=>index,"source_commit"=>registration["source_commit"],
            "run_sha256"=>run_hash,"input_sha256"=>before,"input_identity"=>fixture.identity,"configuration"=>config,
            "state_path"=>relative,"state_sha256"=>digest,"state_bytes"=>filesize(path),"word_sha256"=>bits_sha(word),
            "state_persisted_before_payload_scoring"=>true,"state_lossless_readback_verified"=>true,
            "numerical_status"=>"passed","strict_accepted"=>strict,"false_accept"=>strict && score.payload_errors>0,
            "solve_seconds"=>solved.seconds,"setup_seconds"=>setup.time,"allocated_bytes"=>solved.allocated+setup.bytes,
            "first_pilot_native_gate"=>solved.gate_case,"timing_eligible"=>!solved.gate_case,"completed_utc"=>utc())
        for key in keys(score);receipt[string(key)]=getproperty(score,key);end
        rsha=S.write_toml(joinpath(output,"cases",id*".toml"),receipt)
        S.write_toml(joinpath(output,"case_completion",id*".toml"),Dict("case_id"=>id,"run_sha256"=>run_hash,
            "receipt_sha256"=>rsha,"state_sha256"=>digest))
        records[id]=receipt;new_cases+=1
        event(output,"running";completed_cases=length(records),case_id=id,phase)
        println("N2048 $receiver $(length(records))/9024 $id");flush(stdout)
        if phase=="campaign" && filesize(path)>budget["maximum_state_bytes"][receiver]
            event(output,"state_budget_exceeded";completed_cases=length(records),case_id=id);return
        end
        fixture=nothing;c=nothing;ctx=nothing;solved=nothing;saved=nothing;GC.gc(true)
        new_cases%64==0 && check_sources(registration)
    end
    check_sources(registration)
    if phase=="preflight"
        ids=C.population()[selected]
        proof=Dict("status"=>"passed","receiver"=>receiver,"registration_sha256"=>reg_sha,"run_sha256"=>run_hash,
            "case_ids"=>ids,"case_receipt_sha256"=>Dict(id=>sha(joinpath(output,"cases",id*".toml")) for id in ids),
            "maximum_state_bytes"=>maximum(records[id]["state_bytes"] for id in ids),"real_canonical_cases"=>2)
        p=joinpath(output,"preflight.toml")
        if isfile(p);TOML.parsefile(p)==proof || error("Preflight changed");else;S.write_toml(p,proof);end
        event(output,"preflight_passed";completed_cases=length(records));return
    end
    length(records)==9024 || error("Incomplete production population")
    summary=Dict("status"=>"complete","receiver"=>receiver,"run_sha256"=>run_hash,"registration_sha256"=>reg_sha,
        "completed_cases"=>9024,"payload_errors"=>sum(r["payload_errors"] for r in values(records)),
        "payload_bits"=>sum(r["payload_bits"] for r in values(records)),"strict_accepted"=>count(r->r["strict_accepted"],values(records)),
        "case_receipt_sha256"=>Dict(id=>sha(joinpath(output,"cases",id*".toml")) for id in C.population()))
    summary_path=joinpath(output,"summary.toml")
    if isfile(summary_path);TOML.parsefile(summary_path)==summary || error("Summary changed");else;S.write_toml(summary_path,summary);end
    complete=Dict("status"=>"complete","receiver"=>receiver,"completed_cases"=>9024,"run_sha256"=>run_hash,
        "summary_sha256"=>sha(summary_path))
    complete_path=joinpath(output,"completion.toml")
    if isfile(complete_path);TOML.parsefile(complete_path)==complete || error("Completion changed");else;S.write_toml(complete_path,complete);end
    event(output,"complete";completed_cases=9024)
end
function main(args)
    length(args)==6 || error("Expected REGISTRATION SHA RECEIVER PHASE BUDGET BUDGET_SHA")
    path,digest,receiver,phase,budget_path,budget_sha=args
    receiver in ("daria","iris") && phase in ("preflight","campaign") || error("Invalid assignment")
    BLAS.set_num_threads(1);FFTW.set_num_threads(1)
    registration=check_registration(path,digest)
    budget=phase=="campaign" ? C.pinned_toml(budget_path,budget_sha) : nothing
    output=registration["outputs"][receiver];mkpath(output)
    isfile(joinpath(output,"failure.toml")) && error("Prior failure retained; no automatic retry")
    lockpath=joinpath(output,"worker.lock");ispath(lockpath) && error("Worker lock exists; inspect prior execution")
    mkdir(lockpath)
    try
        event(output,"loading";phase)
        runtime=F.load_runtime(;package_root=registration["package"])
        Base.invokelatest(run_cases,registration,digest,receiver,phase,runtime,budget)
    catch err
        f=joinpath(output,"failure.toml")
        isfile(f) || S.write_toml(f,Dict("status"=>"failed","receiver"=>receiver,"phase"=>phase,
            "error"=>sprint(showerror,err),"preserved_without_retry"=>true,"utc"=>utc()))
        rethrow()
    finally
        isdir(lockpath) && isempty(readdir(lockpath)) && rm(lockpath)
    end
end
end
if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    N2048Campaign.main(ARGS)
end
