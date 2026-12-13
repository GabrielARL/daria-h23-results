using Serialization, TOML, LinearAlgebra, FFTW
include(joinpath(@__DIR__,"h3_half_canonical_adapter.jl"))
include(joinpath(@__DIR__,"h3_half_worker_protocol.jl"))
include(joinpath(@__DIR__,"h3_half_verified_state.jl"))
const C=H3HalfCanonical
const S=C.S
const LANE=parse(Int,ARGS[1])
const DIR=joinpath(C.OUT,"workers","lane-$LANE")
const COMMIT="4306aedf00411711f4ca651c4e34071bb1176308"
const ATTEMPT="DARIA-S2LOG-H3-N1024-R05-CANONICAL-20261213-003"
mkpath(DIR)
function status(state;kwargs...)
    S.write_toml(joinpath(DIR,"status.toml"),Dict("state"=>state,"lane"=>LANE,"pid"=>getpid(),
        "updated_utc"=>S.utc(),"updated_unix"=>time(),(String(k)=>v for (k,v) in kwargs)...);replace=true)
end
status("loading")
println("CANONICAL_WORKER_LOADING lane=$LANE");flush(stdout)
const RT=S.F.load_runtime()

function smoke(rt,inputs)
    rows=Dict{String,Any}();contexts=Dict{String,Any}();cache=Dict{Symbol,Any}()
    for id in C.SMOKE_IDS
        status("smoke";current_case=id,done=length(rows),total=4)
        c=C.materialize(rt,id,inputs,contexts,cache);before=S.F.input_digest(c.ctx)
        native=@timed S.LG.solve(c.prepared,c.ctx.problem,c.ctx.problem.C0,c.ctx.initial_b;
            owned=false,plan=c.plan,config=c.config,iterations=50,early_stop_on_accepted=false,
            accept_word=c.ctx.accept_word,channel_kkt_tolerance=1e-10,nonincrease_tolerance=1e-10)
        optimized=@timed S.solve_case(c);repeat=@timed S.solve_case(c)
        for raw in (native.value,optimized.value,repeat.value);S.validate_raw(raw);end
        S.scientific_equal(S.portable(native.value),S.portable(optimized.value)) || error("Native/optimized full-state mismatch")
        S.scientific_equal(S.portable(optimized.value),S.portable(repeat.value)) || error("Repeated full-state mismatch")
        before==S.F.input_digest(c.ctx) || error("Smoke changed decoder inputs")
        saved=(;case_id=id,input_sha256=before,input_identity=c.fixture.identity,configuration=c.record,
            initial_b0=copy(c.ctx.initial_b),initial_C0=copy(c.ctx.problem.C0),raw=S.portable(optimized.value))
        path=joinpath(C.OUT,"smoke-states",id*".jls");digest=S.write_state(path,saved)
        S.scientific_equal(read_verified_state(path,digest),saved) || error("Smoke checkpoint readback mismatch")
        rows[id]=Dict("passed"=>true,"state_sha256"=>digest,"input_sha256"=>before,
            "native_seconds"=>native.time,"optimized_seconds"=>optimized.time,"repeat_seconds"=>repeat.time,
            "allocated_bytes"=>repeat.bytes,"corrected_matches_baseline"=>c.fixture.identity["baseline_corrected_match"])
        println("CANONICAL_SMOKE_PASSED ",id," seconds=",repeat.time);flush(stdout)
        c=nothing;native=nothing;optimized=nothing;repeat=nothing;saved=nothing;GC.gc(true)
    end
    S.write_toml(joinpath(C.OUT,"smoke.toml"),Dict("status"=>"passed","cases"=>rows,"case_count"=>4,
        "native_optimized_full_state_trace_exact"=>true,"repeat_exact"=>true,"checkpoint_readback_exact"=>true,
        "canonical_five_field_identity"=>true,"production_solves"=>0,"finished_utc"=>S.utc()))
end

function register(rt,inputs)
    smoke=TOML.parsefile(joinpath(C.OUT,"smoke.toml"));smoke["status"]=="passed" || error("Smoke incomplete")
    parallel=TOML.parsefile(joinpath(C.OUT,"parallel-validation.toml"))
    parallel["status"]=="passed" && parallel["workers"]==8 || error("Parallel validation incomplete")
    paths=S.source_paths(rt,3)
    for name in ("h3_half_adapter.jl","h3_half_canonical_adapter.jl","h3_half_canonical_worker.jl",
                 "h3_half_canonical_controller.py","h3_half_resources.py","h3_half_worker_protocol.jl",
                 "h3_half_checkpoint_gate.py","h3_half_verified_state.jl")
        paths["half-runner/"*name]=joinpath(C.ROOT,"work",name)
    end
    for p in ("p025","p05","p15")
        paths["half-config/"*p]=joinpath(C.H.OUT,"configs","n1024-r05-$p.toml")
    end
    paths["canonical/request"]=C.REQUEST
    paths["canonical/completion"]=joinpath(C.INPUTS,"completion.toml")
    paths["canonical/provenance"]=joinpath(C.INPUTS,"source-provenance.toml")
    paths["validation/input"]=joinpath(C.PLANROOT,"input-validation.json")
    paths["validation/smoke"]=joinpath(C.OUT,"smoke.toml")
    paths["validation/parallel"]=joinpath(C.OUT,"parallel-validation.toml")
    paths["validation/checkpoints"]=joinpath(C.OUT,"checkpoint-validation.json")
    for id in C.SMOKE_IDS
        paths["validation/serial-state/"*id]=joinpath(C.OUT,"smoke-states",id*".jls")
    end
    origin=joinpath(C.OUT,"smoke-origin.toml")
    if isfile(origin)
        paths["validation/smoke-origin"]=origin
        for name in readdir(joinpath(C.OUT,"prior-smoke-source"))
            paths["validation/prior-smoke-source/"*name]=joinpath(C.OUT,"prior-smoke-source",name)
        end
    end
    for (pid,m) in Base.loaded_modules
        pid.name in ("DSP","SignalAnalysis","FFTW","AbstractFFTs") || continue
        entry=pathof(m);entry===nothing && continue
        for (folder,_,files) in walkdir(dirname(dirname(entry)))
            for name in files
                (endswith(name,".jl") || endswith(name,".toml")) || continue
                p=joinpath(folder,name);paths["julia-package/"*pid.name*"/"*relpath(p,dirname(dirname(entry)))]=p
            end
        end
    end
    run=Dict("schema_version"=>1,"attempt_id"=>ATTEMPT,"source_commit"=>COMMIT,"hydrophone"=>3,
        "ofdm_n"=>1024,"code_rate"=>"1/2","case_ids"=>inputs.req["case_ids"],"target_cases"=>6000,
        "canonical_total_cases"=>9024,"iterations"=>50,"early_stop_on_accepted"=>false,"workers"=>8,
        "julia_threads_per_worker"=>1,"blas_threads_per_worker"=>1,"fftw_threads_per_worker"=>1,
        "canonical_request_sha256"=>C.REQUEST_SHA,"canonical_input_completion_sha256"=>C.COMPLETION_SHA,
        "canonical_input_root"=>C.INPUTS,"corrected_samples_policy"=>"recomputed locally; separately recorded",
        "created_utc"=>S.utc(),"sources"=>S.snapshot(paths,C.OUT))
    S.write_toml(joinpath(C.OUT,"run.toml"),run)
end

function audit_case(id,run_hash)
    path=joinpath(C.OUT,"case_completion",id*".toml")
    isfile(path) || return false
    marker=TOML.parsefile(path);rp=joinpath(C.OUT,"cases",id*".toml");r=TOML.parsefile(rp)
    S.sha_file(rp)==marker["receipt_sha256"] || error("Receipt changed")
    r["case_id"]==id && r["run_sha256"]==marker["run_sha256"]==run_hash || error("Case run binding changed")
    sp=joinpath(C.OUT,r["state_path"])
    r["state_sha256"]==marker["state_sha256"] || error("State digest changed")
    saved=read_verified_state(sp,r["state_sha256"])
    saved.case_id==id && saved.run_sha256==run_hash && saved.source_commit==COMMIT || error("State identity changed")
    saved.input_sha256==r["input_sha256"] || error("State input binding changed")
    S.scientific_equal(saved.input_identity,r["input_identity"]) || error("State sample identity changed")
    S.scientific_equal(saved.configuration,r["configuration"]) || error("State config changed")
    S.word_sha(S.field(saved.raw,:word))==r["word_sha256"] || error("Saved word changed")
    S.validate_config(saved.configuration);S.validate_raw(saved.raw);true
end

function persist(c,solved,setup,before,run_hash)
    id=c.fixture.case.case_id;raw=S.portable(solved.value)
    path=joinpath(C.OUT,"states",id*".jls")
    digest=S.write_state(path,(;schema_version=1,attempt_id=ATTEMPT,case_id=id,source_commit=COMMIT,run_sha256=run_hash,
        input_sha256=before,input_identity=c.fixture.identity,configuration=c.record,
        initial_C0=copy(c.ctx.problem.C0),initial_b0=copy(c.ctx.initial_b),raw))
    S.validate_raw(raw)
    before==S.F.input_digest(c.ctx) || error("Decoder inputs mutated")
    S.LG.configuration_record(c.config)==c.record || error("Config mutated")
    score=S.F.score_word(c.fixture,c.ctx,S.field(raw,:word))
    strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
    r=Dict{String,Any}("status"=>"complete","attempt_id"=>ATTEMPT,"case_id"=>id,"lane"=>LANE,
        "source_commit"=>COMMIT,"run_sha256"=>run_hash,"input_sha256"=>before,"configuration"=>c.record,
        "input_identity"=>c.fixture.identity,"code_rate"=>"1/2","ofdm_n"=>1024,"hydrophone"=>3,
        "origin"=>"new_s2log_half_rate_solve_on_verified_canonical_received_bytes",
        "state_path"=>relpath(path,C.OUT),"state_sha256"=>digest,"word_sha256"=>S.word_sha(S.field(raw,:word)),
        "state_persisted_before_payload_scoring"=>true,"numerical_status"=>"passed","iterations_run"=>50,
        "strict_accepted"=>strict,"false_accept"=>strict && score.payload_errors>0,"completed_utc"=>S.utc(),
        "frontend_and_setup_seconds"=>setup.time,"solve_seconds"=>solved.time,
        "complete_decode_seconds"=>setup.time+solved.time,"complete_allocated_bytes"=>setup.bytes+solved.bytes,
        "complete_gc_seconds"=>setup.gctime+solved.gctime,"timing_eligible"=>true)
    for k in keys(score);r[String(k)]=getproperty(score,k);end
    receipt_sha=S.write_toml(joinpath(C.OUT,"cases",id*".toml"),r)
    S.write_toml(joinpath(C.OUT,"case_completion",id*".toml"),Dict("case_id"=>id,"run_sha256"=>run_hash,
        "receipt_sha256"=>receipt_sha,"state_sha256"=>digest,"completed_utc"=>S.utc()))
end

function execute(rt,inputs,command)
    kind=command["kind"];token=command["token"]
    if kind=="smoke";smoke(rt,inputs);return Dict("cases"=>4);end
    if kind=="register";register(rt,inputs);return Dict("registered"=>true);end
    kind in ("benchmark","campaign") || error("Unknown command")
    production=kind=="campaign";ids=command["case_ids"]
    smoke_record=production ? nothing : TOML.parsefile(joinpath(C.OUT,"smoke.toml"))
    all(id->id in inputs.req["case_ids"],ids) || error("Case outside canonical request")
    production && length(unique(ids))!=length(ids) && error("Duplicate production assignment")
    run_hash=production ? S.sha_file(joinpath(C.OUT,"run.toml")) : "benchmark"
    run=production ? TOML.parsefile(joinpath(C.OUT,"run.toml")) : nothing
    production && S.check_sources(run["sources"],C.OUT)
    if haskey(command,"barrier")
        status("armed";token,kind,done=0,total=length(ids))
        while !isfile(joinpath(C.OUT,command["barrier"]))
            isfile(joinpath(C.OUT,"STOP")) && return Dict("paused"=>true,"cases"=>0)
            sleep(0.1)
        end
    end
    contexts=Dict{String,Any}();cache=Dict{Symbol,Any}();rows=Any[];done=0;started=time()
    for id in ids
        isfile(joinpath(C.OUT,"STOP")) && return Dict("paused"=>true,"cases"=>done)
        status("running";token,kind,done,total=length(ids),current_case=id)
        if production && audit_case(id,run_hash);done+=1;continue;end
        production && S.available_bytes(C.OUT)<10*1024^3 && error("Low disk reserve")
        setup=@timed C.materialize(rt,id,inputs,contexts,cache)
        c=setup.value;before=S.F.input_digest(c.ctx);solved=@timed S.solve_case(c)
        S.validate_raw(solved.value)
        before==S.F.input_digest(c.ctx) || error("Decoder inputs changed")
        if production
            persist(c,solved,setup,before,run_hash)
            done==0 && !audit_case(id,run_hash) && error("First case readback failed")
        else
            sp=joinpath(C.OUT,"smoke-states",id*".jls");isfile(sp) || error("Missing serial smoke")
            expected=read_verified_state(sp,smoke_record["cases"][id]["state_sha256"])
            before==expected.input_sha256 || error("Parallel input differs from serial")
            S.scientific_equal(expected.configuration,c.record) || error("Parallel config differs from serial")
            S.scientific_equal(expected.initial_b0,c.ctx.initial_b) && S.scientific_equal(expected.initial_C0,c.ctx.problem.C0) || error("Parallel initialization differs")
            if !S.scientific_equal(expected.raw,S.portable(solved.value))
                S.write_state(joinpath(C.OUT,"benchmark-failures",id*"-lane-$LANE.jls"),
                    (;case_id=id,lane=LANE,input_sha256=before,configuration=c.record,
                      expected_state_sha256=smoke_record["cases"][id]["state_sha256"],raw=S.portable(solved.value)))
                error("Parallel full state/trace differs at $id; failed state preserved")
            end
            push!(rows,Dict("case_id"=>id,"input_sha256"=>before,"full_state_trace_equal"=>true,
                "solve_seconds"=>solved.time,"allocated_bytes"=>solved.bytes+setup.bytes))
        end
        done+=1
        status("running";token,kind,done,total=length(ids),current_case=id)
        production && done%25==0 && (println("CANONICAL_CAMPAIGN lane=$LANE completed=$done/$(length(ids))");flush(stdout))
        c=nothing;setup=nothing;solved=nothing;GC.gc(false)
        done%32==0 && GC.gc(true)
    end
    production && S.check_sources(run["sources"],C.OUT)
    if production
        status("auditing";token,kind,done,total=length(ids))
        for id in ids;audit_case(id,run_hash) || error("Missing terminal checkpoint");end
    end
    empty!(cache);empty!(contexts);GC.gc(true)
    Dict("cases"=>done,"wall_seconds"=>time()-started,"measurements"=>rows,"checkpoints_audited"=>production ? done : 0)
end
function main(rt)
    BLAS.set_num_threads(1);FFTW.set_num_threads(1)
    Threads.nthreads()==1 || error("Expected one numerical Julia thread")
    inputs=C.load_inputs()
    S.LG.prepare!(S.CD.load_variant!(:speed_s2,rt;optimized=false))
    status("ready")
    while !isfile(joinpath(DIR,"EXIT"))
        path=joinpath(DIR,"command.toml")
        if isfile(path)
            command=TOML.parsefile(path);token=command["token"]
            mv(path,joinpath(DIR,"command-"*token*".toml"))
            result=finish_command(Base.invokelatest(execute,rt,inputs,command),command,S.utc())
            S.write_toml(joinpath(DIR,"result-"*token*".toml"),result)
            status("ready";token,kind=command["kind"],done=get(result,"cases",0))
        end
        sleep(0.2)
    end
    status("stopped")
end
try
    Base.invokelatest(main,RT)
catch err
    status("failed";error=sprint(showerror,err,catch_backtrace()))
    rethrow()
end
