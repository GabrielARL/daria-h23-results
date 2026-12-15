#!/usr/bin/env julia
# Input reconstruction only. The original H3 producer and existing H2 results
# remain untouched. All 715 recorded H2 identities must match before export.
module H2RecoveredInputs
using SHA, TOML, Random, Statistics, LinearAlgebra, FFTW, Dates
const ORIGINAL_SHA = "654c8430c299aaf890e0fd5c892f920335bb1fb2fead479426f223fde03fd29c"
const ORIGINAL_PLAN_SHA = "eb5458101af8610884a861a1fedf21a506848c27c7dd515750b4a3c524589656"
const OLD_H2_SHA = "2c6f49b1604cfc715a4226e73074b1bded350e60d2d49a3329a3db5d86b60b91"
const H1_SHA = "e72091bde10e7db415c95a3ae3073a7e21a803d250bc9fb018ea7fb7bc85a71b"
const RECOVERED_SHA = "49b2774e8625008d73ac3d207ecc3c48494bdd9bf1e157c0cf0c1daa68f7384a"
const RECOVERY_AUDIT_SHA = "7d203ab23b4673ee4898c522eba1f3bb3da5e45cf71c92c3a15fd04affe6229d"
const RECOVERY_MANIFEST_SHA = "1639f0636f8a06d4ff7be49f7ec23140dd06d3d0438e1d3b998ea0595d538b06"
const ORIGINAL_VALIDATOR_SHA = "f09433e9533498bae4b85ceae4210f83af37a9c40575a99b2efdf7c293765ed4"
const RUNTIME_CONFIG_SHA = "0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2"
const FIVE = ("payload", "transmitted", "replayed", "noise", "received")
const MATCH_FIELDS = (map(x->x*"_sha256", FIVE)..., "snapshot", "payload_seed", "noise_seed", "payload_bits", "configuration")
const DEPENDENCIES = ("original_h3_producer", "original_h3_plan", "h1_reference", "h2_reference",
    "recovered_reference", "recovery_manifest", "recovery_audit", "canary_report", "validator",
    "original_h3_validator", "recorded_runtime_config")
const SCRIPT_SHA = bytes2hex(open(sha256, @__FILE__))
need(ok, why) = ok || error(why)
sha(path) = bytes2hex(open(sha256, path))
utc() = string(now(UTC))
function pinned(path, digest)
    need(isfile(path) && !islink(path) && occursin(r"^[a-f0-9]{64}$", digest) && sha(path)==digest,
        "Pinned input/source changed: $path")
    path
end
ids() = ["p15-snr$(lpad(s,2,'0'))-red4-h2-f$(lpad(f,2,'0'))" for s in 0:2:30 for f in 1:47]
overlap_ids() = ["$p-snr$(lpad(s,2,'0'))-red$c-h2-f$(lpad(f,2,'0'))"
    for (p,c) in (("p05",4),("p15",3)) for s in (0,30) for f in (1,47)]
function scope_guard(plan)
    for (k,v) in (("schema_version",1),("N",1024),("rate","1/2"),("hydrophone",2),
        ("case_start",8273),("case_end",9024),("recovered_case_end",8987),("recovered_cases",715),
        ("new_cases",37),("production_receiver_solves",0),("reserve_bytes",10*1024^3),
        ("input_budget_bytes",512*1024^2))
        need(get(plan,k,nothing)==v, "Wrong H2 input scope: $k")
    end
    need(plan["remaining_receiver_budget_bytes"]>=0 && plan["margin_bytes"]>=256*1024^2,
        "Unbounded or missing storage budget")
end
function load_original(plan)
    path=pinned(plan["paths"]["original_h3_producer"], ORIGINAL_SHA)
    need(plan["pins"]["original_h3_producer"]==ORIGINAL_SHA &&
        plan["pins"]["original_h3_plan"]==ORIGINAL_PLAN_SHA, "Original adapter identity differs")
    original=read(path,String)
    changes=("receiver=3,name=\"red_\$capture\""=>"receiver=2,name=\"red_\$capture\"",
        "100000capture+3000+frame"=>"100000capture+2000+frame")
    adapted=original
    for (old,new) in changes
        need(length(findall(old,adapted))==1 && !occursin(new,adapted), "H2 physical adapter is not exact and bounded")
        adapted=replace(adapted,old=>new;count=1)
    end
    restored=adapted
    for (old,new) in reverse(changes); restored=replace(restored,new=>old;count=1); end
    need(restored==original, "H2 adapter does not restore original source bytes")
    holder=Module(gensym(:H2PhysicalInputAdapter))
    tls=task_local_storage(); had=haskey(tls,:SOURCE_PATH); prior=get(tls,:SOURCE_PATH,nothing)
    task_local_storage(:SOURCE_PATH,path)
    try
        Base.include_string(holder,adapted,path)
    finally
        had ? task_local_storage(:SOURCE_PATH,prior) : delete!(tls,:SOURCE_PATH)
    end
    getfield(holder,:Final752Inputs), bytes2hex(sha256(codeunits(adapted)))
end
function guard(plan, plan_path, plan_sha, F, base, old)
    scope_guard(plan); pinned(@__FILE__,plan["producer_sha256"]); need(plan["producer_sha256"]==SCRIPT_SHA,"Producer source differs")
    pinned(plan_path,plan_sha)
    for k in DEPENDENCIES; pinned(plan["paths"][k],plan["pins"][k]); end
    for (k,v) in (("h1_reference",H1_SHA),("h2_reference",OLD_H2_SHA),("recovered_reference",RECOVERED_SHA),
        ("recovery_audit",RECOVERY_AUDIT_SHA),("recovery_manifest",RECOVERY_MANIFEST_SHA))
        need(plan["pins"][k]==v,"Unapproved independent H2 evidence: $k")
    end
    need(plan["pins"]["original_h3_validator"]==ORIGINAL_VALIDATOR_SHA &&
        plan["pins"]["recorded_runtime_config"]==RUNTIME_CONFIG_SHA,"Validator/runtime configuration pin differs")
    F.source_guard(base,plan["paths"]["original_h3_plan"],ORIGINAL_PLAN_SHA,old)
    need(VERSION==v"1.12.6" && Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1 &&
        Base.ENDIAN_BOM==0x04030201,"Pinned Julia/thread/endianness differs")
    rt=old["runtime"]
    need(string(FFTW.version)==rt["fftw_version"] && Sys.CPU_NAME==rt["cpu_name"] &&
        string(Sys.KERNEL)==rt["kernel"] && Sys.MACHINE==rt["machine"] &&
        realpath(joinpath(Sys.BINDIR,Base.julia_exename()))==rt["julia_executable"],"Frozen physical runtime differs")
    canary=TOML.parsefile(plan["paths"]["canary_report"])
    need(canary["status"]=="passed" && canary["hydrophone"]==2 && canary["production_receiver_solves"]==0 &&
        canary["canary_cases"]==6 && canary["old_canonical_cases_exact"]==4 &&
        canary["recovered_original_daria_cases_exact"]==2 && canary["all_five_physical_hashes_exact"]===true &&
        canary["all_compared_fields_exact"]===true && canary["bounded_hydrophone_replacements"]==2 &&
        canary["inverse_adapter_restores_original_bytes"]===true && canary["decoder_called"]===false &&
        canary["original_producer_sha256"]==ORIGINAL_SHA && canary["original_plan_sha256"]==ORIGINAL_PLAN_SHA &&
        canary["old_h2_reference_sha256"]==OLD_H2_SHA && canary["recovered_reference_sha256"]==RECOVERED_SHA,
        "The independently reviewed H2 canary must pass before full input reconstruction")
end
function budget_guard(plan, output)
    available=Base.Filesystem.diskstat(dirname(output)).available
    required=sum(plan[k] for k in ("reserve_bytes","remaining_receiver_budget_bytes","input_budget_bytes","margin_bytes"))
    need(available>=required,"H2 input reconstruction would breach the registered storage reserve")
    (; available_bytes=available,required_bytes=required)
end
function check_record(actual, expected, where; recovered=false)
    for key in MATCH_FIELDS
        need(haskey(expected,key) && actual[key]==expected[key],"$where: recorded H2 identity mismatch at $key")
    end
    if recovered
        need(expected["source_configuration_sha256"]==RUNTIME_CONFIG_SHA,"Recovered runtime configuration identity differs")
        need(all(k->occursin(r"^[a-f0-9]{64}$",expected[k]),("original_receipt_sha256","original_marker_sha256")),
            "Recovered identity lacks original receipt/marker bindings")
    else
        need(actual["configuration_sha256"]==expected["configuration_sha256"],"Canonical configuration bytes differ")
    end
end
function bootstrap(base)
    ENV["PAPER_FILL_CONFIG_ROOT"]=base["paths"]["configs"]
    ENV["CAJODE_SIM_CANONICAL_RED4_H3_ROOT"]=base["paths"]["canonical_evidence"]
    ENV["CAJODE_SIM_BASELINE_ROOT"]=base["paths"]["baseline_evidence"]
    ENV["CAJODE_SIM_SONIQUE_ROOT"]=base["paths"]["sonique"]
    holder=Module(gensym(:FrozenH2PhysicalRuntime))
    Base.include(holder,joinpath(base["paths"]["source"],"scripts","run_paper_curve_completion.jl"))
    P=Base.invokelatest(getfield,holder,:PaperCurveCompletion)
    frozen=Base.invokelatest(getfield,P,:Frozen)
    backend=Base.invokelatest(Base.invokelatest(getfield,frozen,:load_backend))
    paper=Base.invokelatest(Base.invokelatest(getfield,frozen,:load_paper_support_latest))
    (;P,backend,paper,states=Dict{String,Any}(),captures=Dict{Tuple{String,Int},Any}(),clean=Dict{Tuple{String,Int,Int},Any}())
end
function generate(plan, plan_path, plan_sha, output, F, adapted_sha, base, old, runtime)
    h1=TOML.parsefile(plan["paths"]["h1_reference"])["cases"]
    historical=TOML.parsefile(plan["paths"]["h2_reference"])["cases"]
    recovered=TOML.parsefile(plan["paths"]["recovered_reference"])
    sequence=ids(); need(length(h1)==9024 && length(historical)==8272 &&
        Set(keys(recovered["cases"]))==Set(sequence[1:715]) &&
        all(id->!haskey(historical,id),sequence),"Independent/recovered H2 coverage differs")
    overlaps=Dict{String,Any}()
    for id in overlap_ids()
        m=match(r"^(p05|p15)-snr([0-9]{2})-red([34])-h2-f([0-9]{2})$",id)
        pilot,snr,capture,frame=m[1],parse(Int,m[2]),parse(Int,m[3]),parse(Int,m[4])
        clean=F.physical(runtime,base,pilot,capture,frame); result=F.case_arrays(clean,snr)
        actual=F.identity(runtime,base,pilot,clean,result.arrays)
        check_record(actual,historical[id],id)
        overlaps[id]=actual
    end
    for frame in 1:47
        clean=F.physical(runtime,base,"p15",4,frame)
        expected=h1["p15-snr00-red4-h1-f$(lpad(frame,2,'0'))"]
        need(runtime.paper.support.sha_payload(clean.bits)==expected["payload_sha256"] &&
            runtime.paper.support.sha_signal(clean.transmitted)==expected["transmitted_sha256"] &&
            clean.payload_seed==expected["payload_seed"] && length(clean.bits)==3554,
            "Independent H1 transmitter check failed at frame $frame; no fallback permitted")
    end
    comparisons=Dict{String,Any}()
    # Gate every pre-existing identity before saving any reconstructed array.
    for (index,id) in enumerate(sequence[1:715])
        snr=2*((index-1)÷47); frame=1+(index-1)%47
        clean=F.physical(runtime,base,"p15",4,frame); result=F.case_arrays(clean,snr)
        actual=F.identity(runtime,base,"p15",clean,result.arrays); prior=recovered["cases"][id]
        check_record(actual,prior,id;recovered=true)
        comparisons[id]=Dict("five_hashes_snapshot_seeds_configuration_name_exact"=>true,
            "original_receipt_sha256"=>prior["original_receipt_sha256"],"original_marker_sha256"=>prior["original_marker_sha256"],
            "recorded_runtime_configuration_sha256"=>prior["source_configuration_sha256"])
    end
    guard(plan,plan_path,plan_sha,F,base,old)
    F.persist(joinpath(output,"overlap-audit.toml"),Dict("status"=>"passed","production_receiver_solves"=>0,
        "hydrophone"=>2,"cases"=>overlaps,"h2_reference_sha256"=>OLD_H2_SHA))
    F.persist(joinpath(output,"recovered-match-audit.toml"),Dict("status"=>"passed","cases"=>comparisons,
        "recovered_cases_exact"=>715,"recovered_reference_sha256"=>RECOVERED_SHA,"production_receiver_solves"=>0,
        "canonical_configuration_sha256"=>base["config_sha256"]["p15"],"recorded_runtime_configuration_sha256"=>RUNTIME_CONFIG_SHA,
        "configuration_bytes_claimed_identical"=>false))
    records=Dict{String,Any}(); hashes=Dict{String,String}(); unique=Dict{String,Int}()
    for (index,id) in enumerate(sequence)
        need(!ispath(joinpath(dirname(output),"STOP")),"H2 input reconstruction stopped; partial evidence retained")
        budget_guard(plan,output)
        snr=2*((index-1)÷47); frame=1+(index-1)%47
        clean=F.physical(runtime,base,"p15",4,frame); result=F.case_arrays(clean,snr)
        identity=F.identity(runtime,base,"p15",clean,result.arrays)
        identity["graph_sha256"]=base["graph_sha256"]; identity["capture_sha256"]=base["capture_sha256"]["red_4"]
        origin=index<=715 ? "recovered_preexisting_h2_identity" : "newly_registered_previously_unrun_h2_input"
        objects=Dict(name=>F.write_blob(output,getproperty(result.arrays,Symbol(name)),name) for name in FIVE)
        for obj in values(objects); unique[obj["sha256"]]=obj["bytes"]; end
        need(sum(values(unique))+64*1024^2<=plan["input_budget_bytes"],"Registered H2 physical-input byte budget exceeded")
        record=Dict{String,Any}("case_id"=>id,"population_case_index"=>8272+index,"N"=>1024,"rate"=>"1/2",
            "hydrophone"=>2,"capture"=>4,"pilot"=>"p15","snr_db"=>snr,"frame"=>frame,
            "sample_rate_hz"=>9600.0,"no_receiver_solve"=>true,"canonical_identity"=>identity,
            "arrays"=>objects,"noise_power"=>result.noise_power,"reference_power"=>clean.reference_power,
            "input_origin"=>origin,"newly_registered_case"=>index>715,"recovered_preexisting_identity"=>index<=715)
        if index<=715
            prior=recovered["cases"][id]
            record["original_receipt_sha256"]=prior["original_receipt_sha256"]
            record["original_marker_sha256"]=prior["original_marker_sha256"]
            record["recorded_runtime_configuration_sha256"]=prior["source_configuration_sha256"]
        end
        path=joinpath(output,"cases",id*".toml"); F.persist(path,record); hashes[id]=sha(path)
        records[id]=merge(copy(identity),Dict("input_origin"=>origin,"newly_registered_case"=>index>715,
            "recovered_preexisting_identity"=>index<=715))
        println("H2_PHYSICAL_INPUT $index/752 $id"); flush(stdout)
    end
    metadata=Dict("N"=>1024,"rate"=>"1/2","hydrophone"=>2,"case_start"=>8273,"case_end"=>9024,
        "case_count"=>752,"recovered_existing_cases"=>715,"newly_registered_cases"=>37,"all_cases_new"=>false,
        "code_n"=>10200,"code_k"=>5100,"payload_bits"=>3554,"case_ids"=>sequence,
        "production_receiver_solves"=>0,"historical_equivalence_claimed_for_new37"=>false,
        "classification"=>"715 reconstructed inputs matching pre-existing H2 identities; 37 newly registered inputs")
    F.persist(joinpath(output,"reference.toml"),Dict("metadata"=>metadata,"cases"=>records))
    deps=Dict(k=>Dict("path"=>plan["paths"][k],"sha256"=>plan["pins"][k]) for k in DEPENDENCIES)
    provenance=Dict("status"=>"input_reconstruction_only","plan_path"=>plan_path,"plan_sha256"=>plan_sha,
        "producer_path"=>@__FILE__,"producer_sha256"=>SCRIPT_SHA,"adapted_original_source_sha256"=>adapted_sha,
        "bounded_text_replacements"=>2,"inverse_restores_original_bytes"=>true,"dependencies"=>deps,
        "source_commit"=>base["source_commit"],"old_source_provenance_path"=>base["paths"]["old_source_provenance"],
        "old_source_provenance_sha256"=>base["pins"]["old_source_provenance"],"source_files"=>old["source_files"],
        "git_roots"=>old["git_roots"],"runtime"=>old["runtime"],"production_receiver_solves"=>0,
        "physical_inputs_reconstructed"=>752,"recovered_existing_cases"=>715,"newly_registered_cases"=>37,
        "all_cases_new"=>false,"canonical_configuration_sha256"=>base["config_sha256"]["p15"],
        "recorded_runtime_configuration_sha256"=>RUNTIME_CONFIG_SHA,"configuration_bytes_claimed_identical"=>false,
        "julia_version"=>string(VERSION),"julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "fftw_threads"=>FFTW.get_num_threads(),"endianness"=>"little","created_utc"=>utc())
    F.persist(joinpath(output,"source-provenance.toml"),provenance)
    guard(plan,plan_path,plan_sha,F,base,old)
    for (id,digest) in hashes; pinned(joinpath(output,"cases",id*".toml"),digest); end
    for (digest,bytes) in unique
        path=pinned(joinpath(output,"objects",digest*".bin"),digest); need(filesize(path)==bytes,"Object size changed")
    end
    F.persist(joinpath(output,"completion.toml"),Dict("status"=>"complete","metadata"=>metadata,"cases"=>hashes,
        "reference_sha256"=>sha(joinpath(output,"reference.toml")),"provenance_sha256"=>sha(joinpath(output,"source-provenance.toml")),
        "overlap_audit_sha256"=>sha(joinpath(output,"overlap-audit.toml")),
        "recovered_match_audit_sha256"=>sha(joinpath(output,"recovered-match-audit.toml")),
        "generation_registration_sha256"=>sha(joinpath(output,"generation-registration.toml")),
        "plan_sha256"=>plan_sha,"production_receiver_solves"=>0,"existing_receiver_cases_rerun"=>0,"completed_utc"=>utc()))
end
function main()
    need(length(ARGS)==3,"usage: h2_produce_inputs.jl PINNED_PLAN PLAN_SHA FRESH_OUTPUT")
    plan_path=abspath(ARGS[1]); plan_sha=ARGS[2]; output=abspath(ARGS[3])
    plan=TOML.parsefile(pinned(plan_path,plan_sha)); scope_guard(plan)
    F,adapted_sha=load_original(plan); Base.invokelatest(F.numerical_lock)
    base=TOML.parsefile(pinned(plan["paths"]["original_h3_plan"],ORIGINAL_PLAN_SHA))
    old=TOML.parsefile(pinned(base["paths"]["old_source_provenance"],base["pins"]["old_source_provenance"]))
    Base.invokelatest(guard,plan,plan_path,plan_sha,F,base,old)
    need(!ispath(output) && !islink(output) && isdir(dirname(output)) && realpath(dirname(output))==dirname(output),"Fresh canonical output required")
    budget=budget_guard(plan,output)
    mkdir(output); mkdir(joinpath(output,"objects")); mkdir(joinpath(output,"cases"))
    Base.invokelatest(F.persist,joinpath(output,"generation-registration.toml"),Dict("status"=>"registered_before_reconstruction",
        "plan_sha256"=>plan_sha,"producer_sha256"=>SCRIPT_SHA,"budget"=>Dict(string(k)=>v for (k,v) in pairs(budget)),"production_receiver_solves"=>0,
        "recovered_existing_cases"=>715,"newly_registered_cases"=>37,"all_cases_new"=>false,"created_utc"=>utc()))
    try
        runtime=Base.invokelatest(bootstrap,base)
        Base.invokelatest(generate,plan,plan_path,plan_sha,output,F,adapted_sha,base,old,runtime)
    catch err
        failure=joinpath(output,"failure.toml")
        ispath(failure) || Base.invokelatest(F.persist,failure,Dict("status"=>"failed","error"=>sprint(showerror,err),
            "production_receiver_solves"=>0,"retry_automatic"=>false,"partial_evidence_preserved"=>true,"failed_utc"=>utc()))
        rethrow()
    end
end
end
if abspath(PROGRAM_FILE)==@__FILE__; H2RecoveredInputs.main(); end
