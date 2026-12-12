module H3ReferenceContinuation
using Dates, SHA, TOML, Serialization, LinearAlgebra
const REGISTRATION_PATH = ENV["DARIA_H3_REPAIR_REGISTRATION"]
include(joinpath(ENV["DARIA_REPO_ROOT"], "experiments", "receiver-compatibility-n1024", "s2_log_campaign.jl"))
const S = S2LogCampaign
println("Loading the frozen runtime; no population solve starts before repair registration.");flush(stdout)
const WARM_RUNTIME = S.F.load_runtime()
while !isfile(REGISTRATION_PATH)
    sleep(1)
end
const REG = TOML.parsefile(REGISTRATION_PATH)
const OUT = REG["output"]
const BASE = REG["base_output"]
const COMMIT = REG["source_commit"]
const ATTEMPT = REG["attempt_id"]

function progress(count, id, status)
    S.write_toml(joinpath(OUT,"progress.toml"), Dict(
        "attempt_id"=>ATTEMPT,"source_commit"=>COMMIT,"hydrophone"=>3,
        "completed_cases"=>REG["base_completed_cases"]+count,
        "base_completed_cases"=>REG["base_completed_cases"],"new_completed_cases"=>count,
        "target_completed_cases"=>REG["target_completed_cases"],"total_cases"=>9024,
        "current_case"=>id,"status"=>status,"updated_utc"=>S.utc());replace=true)
end

function pinned_files()
    paths=Dict("repair/registration"=>REGISTRATION_PATH)
    for label in ("base_receipts","original_reference","corrected_reference","reference_audit",
                  "full_fragment","earlier_fragment","runner","prepare_script")
        path=REG[label*"_path"]
        S.sha_file(path)==REG[label*"_sha256"] || error("Repair pin changed: $label")
        paths["repair/"*label]=path
    end
    S.sha_file(joinpath(BASE,"run.toml"))==REG["base_run_sha256"] || error("Parent run changed")
    S.sha_file(joinpath(BASE,"failure.toml"))==REG["base_failure_sha256"] || error("Parent failure changed")
    paths["parent/run"]=joinpath(BASE,"run.toml")
    paths["parent/failure"]=joinpath(BASE,"failure.toml")
    paths
end

function audit_parent()
    println("Authenticating 5284 retained receipt/state records.");flush(stdout)
    run=TOML.parsefile(joinpath(BASE,"run.toml"))
    run["source_commit"]==COMMIT && run["hydrophone"]==3 || error("Parent identity changed")
    run["case_ids"]==S.population(3) || error("Parent population changed")
    REG["case_ids"]==run["case_ids"][5285:6000] || error("Continuation range changed")
    S.check_sources(run["sources"],BASE)
    records=S.resume_records(BASE,run["case_ids"],COMMIT,REG["base_run_sha256"])
    Set(keys(records))==Set(run["case_ids"][1:5284]) || error("Parent prefix incomplete")
    pins=TOML.parsefile(REG["base_receipts_path"])["receipts"]
    Set(keys(pins))==Set(keys(records)) || error("Parent receipt pin set differs")
    for id in keys(records)
        S.sha_file(joinpath(BASE,"cases",id*".toml"))==pins[id] || error("Parent receipt changed: $id")
    end
    isempty(intersect(Set(keys(records)),Set(REG["changed_case_ids"]))) || error("Repair changes a completed input")
    println("Retained states and frozen sources verified.");flush(stdout)
    records
end

function validate_repair(runtime, parent, run_hash)
    path=joinpath(OUT,"validation.toml")
    if isfile(path)
        result=TOML.parsefile(path)
        result["status"]=="passed" && result["run_sha256"]==run_hash || error("Validation binding changed")
        return
    end
    progress(0,"","validating_reference_repair")
    for id in REG["changed_case_ids"]
        spec=S.case_spec(id)
        fixture=S.F.authenticated_fixture(runtime;pilot=spec.pilot,hydrophone=3,
            capture=spec.capture,snr_db=spec.snr,frame=spec.frame)
        fixture.identity["reference_match"] || error("Corrected identity failed: $id")
    end
    println("All 16 corrected input identities passed the unchanged authentication gates.");flush(stdout)
    id="p05-snr00-red4-h3-f20"
    previous=parent[id]
    saved=open(deserialize,joinpath(BASE,previous["state_path"]))
    context=S.materialize(runtime,id,Dict{Symbol,Any}())
    S.F.input_digest(context.ctx)==previous["input_sha256"] || error("Anchor input changed")
    isequal(context.fixture.identity,previous["input_identity"]) || error("Anchor reference identity changed")
    S.scientific_equal(context.record,saved.configuration) || error("Anchor configuration changed")
    raw=S.portable(S.solve_case(context));S.validate_raw(raw)
    S.scientific_equal(raw,saved.raw) || error("Anchor full scientific state/trace changed")
    S.F.input_digest(context.ctx)==previous["input_sha256"] || error("Anchor mutated input")
    S.write_toml(path,Dict("status"=>"passed","run_sha256"=>run_hash,
        "corrected_identities_checked"=>16,"anchor_case_id"=>id,
        "anchor_full_scientific_state_equal"=>true,"anchor_state_sha256"=>previous["state_sha256"],
        "payload_scoring_calls"=>0,"completed_utc"=>S.utc()))
    println("Anchor full state/trace matched; continuation smoke gate passed.");flush(stdout)
    empty!(runtime.contexts);empty!(runtime.captures);GC.gc(true)
end

function execute(runtime)
    readchomp(`git -C $(REG["source_repo"]) rev-parse HEAD`)==COMMIT || error("Scientific source HEAD changed")
    success(`git -C $(REG["source_repo"]) diff --quiet $COMMIT --`) || error("Scientific source changed")
    Threads.nthreads()==BLAS.get_num_threads()==1 || error("Numerical thread count changed")
    isfile(joinpath(OUT,"STOP")) && error("STOP is present")
    isfile(joinpath(OUT,"failure.toml")) && error("Failed continuation is preserved; no automatic retry")
    paths=pinned_files()
    parent=audit_parent()
    reference=Base.invokelatest(runtime.generic.load_reference,REG["corrected_reference_path"])
    length(reference)==9024 || error("Corrected reference population changed")
    # This is the explicitly registered corrected table; compare_identity stays unchanged.
    runtime.references[3]=reference
    run_path=joinpath(OUT,"run.toml")
    if isfile(run_path)
        run=TOML.parsefile(run_path)
        run["registration_sha256"]==S.sha_file(REGISTRATION_PATH) || error("Registration changed")
        S.check_sources(run["sources"],OUT)
    else
        isdir(joinpath(OUT,"cases")) && !isempty(readdir(joinpath(OUT,"cases"))) && error("Unregistered receipts")
        merge!(paths,S.source_paths(runtime,3))
        for (package_id,loaded_module) in Base.loaded_modules
            package_id.name in ("DSP","SignalAnalysis","FFTW","AbstractFFTs") || continue
            entry=pathof(loaded_module)
            entry===nothing && continue
            package_root=dirname(dirname(entry))
            for (folder,_,files) in walkdir(package_root)
                for name in files
                    (endswith(name,".jl") || endswith(name,".toml")) || continue
                    file=joinpath(folder,name)
                    paths["julia-package/"*package_id.name*"/"*relpath(file,package_root)]=file
                end
            end
        end
        run=Dict("schema_version"=>1,"attempt_id"=>ATTEMPT,"source_commit"=>COMMIT,
            "hydrophone"=>3,"created_utc"=>S.utc(),"case_ids"=>REG["case_ids"],"total_cases"=>716,
            "base_run_sha256"=>REG["base_run_sha256"],"base_completed_cases"=>5284,
            "target_completed_cases"=>6000,"canonical_total_cases"=>9024,
            "registration_sha256"=>S.sha_file(REGISTRATION_PATH),"runner_sha256"=>S.sha_file(@__FILE__),
            "corrected_reference_sha256"=>REG["corrected_reference_sha256"],
            "classification"=>"Explicit reference-repair continuation; unchanged frozen s2-log decoder; original failed attempt preserved",
            "numerical_threads"=>1,"iterations"=>50,"early_stop_on_accepted"=>false,
            "sources"=>S.snapshot(paths,OUT))
        S.write_toml(run_path,run)
    end
    run_hash=S.sha_file(run_path)
    records=S.resume_records(OUT,REG["case_ids"],COMMIT,run_hash)
    if isfile(joinpath(OUT,"completion.toml"))
        done=TOML.parsefile(joinpath(OUT,"completion.toml"))
        done["run_sha256"]==run_hash && length(records)==716 && done["completed_cases"]==6000 || error("Bad target completion")
        progress(716,"","target_reached");return
    end
    S.LG.prepare!(S.CD.load_variant!(:speed_s2,runtime;optimized=false))
    validate_repair(runtime,parent,run_hash)
    cache=Dict{Symbol,Any}()
    for id in REG["case_ids"]
        haskey(records,id) && continue
        if isfile(joinpath(OUT,"STOP"))
            progress(length(records),id,"paused");return
        end
        S.available_bytes(OUT)>=10*1024^3 || error("Less than 10GiB disk reserve")
        progress(length(records),id,"running")
        spec=S.case_spec(id)
        fixture=S.F.authenticated_fixture(runtime;pilot=spec.pilot,hydrophone=3,
            capture=spec.capture,snr_db=spec.snr,frame=spec.frame)
        prepared=@timed S.prepare_context(fixture,cache)
        context=prepared.value;before=S.F.input_digest(context.ctx)
        GC.gc(true)
        solved=@timed S.solve_case(context)
        raw=S.portable(solved.value)
        state_path=joinpath(OUT,"states",id*".jls")
        state_sha=S.write_state(state_path,(;schema_version=1,attempt_id=ATTEMPT,case_id=id,
            source_commit=COMMIT,run_sha256=run_hash,input_sha256=before,
            configuration=context.record,input_identity=copy(context.fixture.identity),
            initial_C0=copy(context.ctx.problem.C0),initial_b0=copy(context.ctx.initial_b),
            derived_sources=S.portable(context.prepared.transformed_sources),raw))
        S.validate_raw(raw)
        S.F.input_digest(context.ctx)==before || error("Immutable inputs mutated")
        S.LG.configuration_record(context.config)==context.record || error("Configuration mutated")
        score=S.F.score_word(context.fixture,context.ctx,S.field(raw,:word))
        strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
        receipt=Dict{String,Any}("status"=>"complete","attempt_id"=>ATTEMPT,"case_id"=>id,
            "source_commit"=>COMMIT,"run_sha256"=>run_hash,"input_sha256"=>before,
            "configuration"=>context.record,"input_identity"=>context.fixture.identity,
            "origin"=>"new_frozen_s2log_solve_after_reference_repair",
            "state_path"=>relpath(state_path,OUT),"state_sha256"=>state_sha,
            "word_sha256"=>S.word_sha(S.field(raw,:word)),"state_persisted_before_payload_scoring"=>true,
            "numerical_status"=>"passed","iterations_run"=>50,"strict_accepted"=>strict,
            "false_accept"=>strict && score.payload_errors>0,"completed_utc"=>S.utc(),
            "frontend_and_setup_seconds"=>prepared.time,"solve_seconds"=>solved.time,
            "complete_decode_seconds"=>prepared.time+solved.time,
            "complete_allocated_bytes"=>prepared.bytes+solved.bytes,
            "complete_gc_seconds"=>prepared.gctime+solved.gctime,"timing_eligible"=>true,
            "import_reconstruction_seconds"=>0.0)
        for (name,key) in ((:compile_time,"reported_compile_seconds"),(:recompile_time,"reported_recompile_seconds"))
            hasproperty(prepared,name) && hasproperty(solved,name) &&
                (receipt[key]=getproperty(prepared,name)+getproperty(solved,name))
        end
        for key in keys(score);receipt[String(key)]=getproperty(score,key);end
        receipt_sha=S.write_toml(joinpath(OUT,"cases",id*".toml"),receipt)
        S.write_toml(joinpath(OUT,"case_completion",id*".toml"),Dict("case_id"=>id,
            "run_sha256"=>run_hash,"receipt_sha256"=>receipt_sha,"state_sha256"=>state_sha,"completed_utc"=>S.utc()))
        records[id]=receipt
        if length(records)==1
            # Read back the first newly persisted state through the original resume auditor.
            S.resume_records(OUT,REG["case_ids"],COMMIT,run_hash)
        end
        progress(length(records),id,"running")
        println("H3 REPAIR $(5284+length(records))/6000 $id errors=$(score.payload_errors)");flush(stdout)
        context=nothing;prepared=nothing;solved=nothing;raw=nothing;GC.gc(true)
    end
    S.check_sources(run["sources"],OUT)
    length(records)==716 || error("Incomplete continuation")
    combined=merge(parent,records)
    Set(keys(combined))==Set(S.population(3)[1:6000]) || error("Combined prefix changed")
    summary=Dict("status"=>"target_reached","source_commit"=>COMMIT,"hydrophone"=>3,
        "run_sha256"=>run_hash,"completed_cases"=>6000,"base_completed_cases"=>5284,
        "new_completed_cases"=>716,"canonical_total_cases"=>9024,"partial_population"=>true,
        "totals"=>S.totals(combined),"new_case_receipt_sha256"=>Dict(id=>S.sha_file(joinpath(OUT,"cases",id*".toml")) for id in keys(records)))
    summary_sha=S.write_toml(joinpath(OUT,"summary.toml"),summary)
    S.write_toml(joinpath(OUT,"completion.toml"),Dict("status"=>"target_reached",
        "run_sha256"=>run_hash,"completed_cases"=>6000,"new_completed_cases"=>716,
        "summary_sha256"=>summary_sha,"completed_utc"=>S.utc()))
    progress(716,"","target_reached")
    println("H3 target reached: 6000/9024; original failed attempt preserved.");flush(stdout)
end

function main()
    try
        Base.run(S.source_check_command(ENV["DARIA_PYTHON"]))
        Base.invokelatest(execute,WARM_RUNTIME)
    catch err
        path=joinpath(OUT,"failure.toml")
        isfile(path) || S.write_toml(path,Dict("status"=>"failed","attempt_id"=>ATTEMPT,
            "error"=>sprint(showerror,err),"failed_utc"=>S.utc(),"preserved_without_retry"=>true))
        completed=isdir(joinpath(OUT,"case_completion")) ? Base.count(endswith(".toml"),readdir(joinpath(OUT,"case_completion"))) : 0
        progress(completed,"","failed")
        rethrow()
    end
end
end
H3ReferenceContinuation.main()
