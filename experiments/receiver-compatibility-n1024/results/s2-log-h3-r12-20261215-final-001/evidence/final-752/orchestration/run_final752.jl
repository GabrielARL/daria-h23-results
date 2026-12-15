#!/usr/bin/env julia
# Orchestration only: the frozen scientific receiver and its schedule are unchanged.
module H3Final752
using SHA, TOML, Serialization, LinearAlgebra, Dates, Test
const TOOLS = @__DIR__
const ROOT = "/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213"
const RUNNER = joinpath(ROOT,"experiments","receiver-compatibility-n1024")
const OUTPUT = joinpath(TOOLS,"output")
const CONTROL = joinpath(TOOLS,"control")
const COMMIT = "6840bb2a8076d50f799940da3f5107b42b555b0c"
const PIN_PATH = joinpath(TOOLS,"runtime-pins.toml")
const PINS = TOML.parsefile(PIN_PATH)
const PIN_SHA = bytes2hex(open(sha256,PIN_PATH))
const REFERENCE = joinpath(TOOLS,"inputs","reference.toml")
const REFERENCE_SHA = PINS["reference_sha256"]
const GRAPH = "a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34"
const SUPPORT = joinpath(TOOLS,"support")
const BUNDLE = joinpath(TOOLS,"inputs")
const LOADER_SHA = bytes2hex(open(sha256,joinpath(TOOLS,"input_bundle_final752.jl")))
const COMPLETION_SHA = PINS["completion_sha256"]
const REQUEST_SHA = PINS["request_sha256"]
const PROVENANCE_SHA = PINS["provenance_sha256"]
const CANONICAL_ROOT = joinpath(SUPPORT,"configs")
const CONFIG = Dict("p025"=>"9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42",
    "p05"=>"1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3",
    "p15"=>"47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960")
const RUNTIME_CONFIG = Dict("p025"=>"67e460685c609784631b5257b06442127fef590afc9210d0bd4ae7082aa479b5",
    "p05"=>"0051e6765fe4975b61ea703b695ff08ca3a48ac489c26be1871bc62981a9956c",
    "p15"=>"0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2")
const ORIGINAL_RUNNER_SHA = "c9b3db37a8dfdeb5472e06da6010e3fa8ab861b819a5a9ec6eff043c58967990"
const ORIGINAL_CARD_SHA = "faf9b0cb5041158eb4dca5f04f753c9289e70411f1114f88b014a323f0e21a94"
const ORIGINAL_BACKEND_SHA = "d8b6b63e7d09aa232f884a7fdf1f11b38f825be601dc449a84fbeaabc5e2cedc"
const CAPTURE_PLAN = joinpath(RUNNER,"sources/runtime/cache/rebecca/runtime/experiments/jade_red12/plan.toml")
const CAPTURE_PLAN_SHA = "6298fe5e0f3044c80f83e11e345b498ad417d0f8985cd6335af60137b9b487e8"
const AUTH = PIN_PATH
const AUTHORIZATION = "H3-R12-DARIA-FINAL752-20261215-001"
const FIVE = ("payload","transmitted","replayed","noise","received")
const CASE_START = 8273
const CASE_END = 9024
const TOTAL = CASE_END-CASE_START+1
const RESERVE = 10*1024^3
const PER_STATE = 4_500_000
const HEADROOM = 100*1024^2
sha(path) = bytes2hex(open(sha256,path))
need(ok,message) = ok || error(message)
regular(path) = (need(isfile(path) && !islink(path),"Unsafe/missing file: $path");path)
const SELF_SHA = sha(@__FILE__)
need(sha(regular(joinpath(RUNNER,"s2_log_campaign.jl")))==ORIGINAL_RUNNER_SHA,"Frozen runner differs")
need(sha(regular(joinpath(RUNNER,"s2_log_rate12_campaign_card.toml")))==ORIGINAL_CARD_SHA,"Frozen card differs")
need(sha(regular(joinpath(RUNNER,"log_error_backend.jl")))==ORIGINAL_BACKEND_SHA,"Frozen original backend differs")
include(joinpath(RUNNER,"s2_log_campaign.jl"))
include(joinpath(RUNNER,"log_error_backend.jl"))
const C = S2LogCampaign
const F = C.F
# The local input-only loader expects this sibling module binding.
const CompatibleN1024Fixtures = F
include(joinpath(TOOLS,"input_bundle_final752.jl"))
const B = CompatibleIRISInputBundle
const OLD = LogErrorBackend
const REFS = Ref{Dict{String,Any}}()
const CONFIG_PROOF_SHA = Ref{String}()
const EXECUTION_LIMIT = Ref{Int}(0)
const EXECUTION_INITIAL_COUNT = Ref{Int}(0)
const VERIFIED_STATE_DIGESTS = Dict{String,String}()
const SELECTED_IDS = C.population(3)[CASE_START:CASE_END]
const SELECTED_ID_SET = Set(SELECTED_IDS)
selected_ids() = SELECTED_IDS
canonical_config(pilot) = joinpath(CANONICAL_ROOT,"n1024-r05-$pilot.toml")
runtime_config(rt,pilot) = joinpath(rt.record["paths"]["frozen_sonique"],"research/jade/experiments/two_lfm/configs","n1024-r05-$pilot.toml")
function own_paths()
    paths=Dict("h3-final752/"*name=>joinpath(TOOLS,name) for name in
        ("run_final752.jl","input_bundle_final752.jl","test_final752_static.py","runtime-pins.toml",
         "produce_inputs.jl","input_plan.toml","preservation-proof.json","input-validation.json","verify_inputs.py"))
    paths["h3-final752/physical-reference"]=REFERENCE
    paths["h3-final752/capture-plan"]=CAPTURE_PLAN
    for pilot in keys(CONFIG);paths["h3-final752/config/"*pilot]=canonical_config(pilot);end
    paths["h3-final752/bundle-completion"]=joinpath(BUNDLE,"completion.toml")
    paths["h3-final752/bundle-provenance"]=joinpath(BUNDLE,"source-provenance.toml")
    paths["h3-final752/bundle-request"]=joinpath(BUNDLE,"canonical-input-request.toml")
    paths
end
toml_safe(x::Symbol)=String(x)
toml_safe(x::AbstractDict)=Dict(string(k)=>toml_safe(v) for (k,v) in x)
toml_safe(x::AbstractArray)=map(toml_safe,x)
toml_safe(x)=x
function approved_schema_migration(config)
    migrated=deepcopy(config)
    for name in ("joint_steps","joint_step_size","joint_max_backtracks","joint_logit_clip","joint_parity_weight")
        pop!(migrated["modem"],name)
    end
    migrated["modem"]["jade_ici_half_width"]=pop!(migrated["modem"],"joint_ici_half_width")
    migrated["receiver_schema_version"]=2
    migrated
end
function effective_configuration_proof(rt)
    support=rt.paper.support
    names=(:modem,:campaign,:receiver_options,:fs,:fc,:nbits,:seed,:snrs,:frames,:captures,:hydrophones)
    retired=("joint_steps","joint_step_size","joint_max_backtracks","joint_logit_clip","joint_parity_weight")
    records=Dict{String,Any}()
    for pilot in ("p025","p05","p15")
        reference=canonical_config(pilot);current=runtime_config(rt,pilot)
        need(sha(regular(reference))==CONFIG[pilot] && sha(regular(current))==RUNTIME_CONFIG[pilot],"Pinned raw configuration changed for $pilot")
        canonical=Base.invokelatest(support.read_configuration,reference)
        active=Base.invokelatest(support.read_configuration,current)
        need(all(isequal(getproperty(canonical,k),getproperty(active,k)) for k in names) &&
            isequal(canonical.config["lfm"],active.config["lfm"]),"Official effective configuration differs for $pilot")
        original_constructor=Base.invokelatest(support.constructor_options,canonical.modem)
        active_constructor=Base.invokelatest(support.constructor_options,active.modem)
        need(isequal(original_constructor,active_constructor),"Official modem constructor differs for $pilot")
        need(Set(keys(canonical.legacy_noop_options))==Set(retired) && isempty(active.legacy_noop_options),"Unexpected retired option migration")
        need(approved_schema_migration(canonical.config)==active.config && canonical.config!=active.config,"Raw differences exceed approved schema migration")
        effective=Dict(string(k)=>toml_safe(getproperty(canonical,k)) for k in names)
        effective["lfm"]=canonical.config["lfm"];effective["constructor_options"]=toml_safe(original_constructor)
        records[pilot]=Dict("status"=>"passed","raw_toml_equal"=>false,"effective_parameters_equal"=>true,
            "reference_configuration_sha256"=>CONFIG[pilot],"runtime_configuration_sha256"=>RUNTIME_CONFIG[pilot],
            "reference_raw_toml"=>read(reference,String),"runtime_raw_toml"=>read(current,String),
            "compared_fields"=>collect(String.(names)),"constructor_options_equal"=>true,
            "retired_noop_option_names"=>collect(retired),"effective_parameters"=>effective)
    end
    support_path=String(first(Base.functionloc(support.read_configuration,Tuple{String})))
    schema_path=String(first(Base.functionloc(support.S.normalize_options,Tuple{Dict{String,Any}})))
    sources=Dict("read_configuration"=>Dict("path"=>support_path,"sha256"=>sha(regular(support_path))),
        "normalize_options"=>Dict("path"=>schema_path,"sha256"=>sha(regular(schema_path))))
    proof=Dict("schema_version"=>1,"status"=>"passed","official_sources"=>sources,"configurations"=>records)
    path=joinpath(CONTROL,"effective-configuration.toml")
    if isfile(path);need(TOML.parsefile(path)==proof,"Effective configuration proof changed")
    else;C.write_toml(path,proof);end
    CONFIG_PROOF_SHA[]=sha(path)
    nothing
end
function source_guard()
    need(sha(regular(@__FILE__))==SELF_SHA,"Wrapper changed")
    need(sha(regular(joinpath(TOOLS,"input_bundle_final752.jl")))==LOADER_SHA,"Frozen prospective input loader changed")
    need(sha(regular(REFERENCE))==REFERENCE_SHA && sha(regular(CAPTURE_PLAN))==CAPTURE_PLAN_SHA,"Canonical physical reference or capture plan changed")
    need(readchomp(`/usr/bin/git -c index.threads=1 -C $ROOT rev-parse HEAD`)==COMMIT,"Source HEAD changed")
    need(success(`/usr/bin/git -c index.threads=1 -C $ROOT diff --quiet $COMMIT --`),"Tracked source changed")
    need(sha(regular(joinpath(RUNNER,"s2_log_campaign.jl")))==ORIGINAL_RUNNER_SHA &&
        sha(regular(joinpath(RUNNER,"s2_log_rate12_campaign_card.toml")))==ORIGINAL_CARD_SHA &&
        sha(regular(joinpath(RUNNER,"log_error_backend.jl")))==ORIGINAL_BACKEND_SHA,"Frozen runner/card/original backend changed")
    need(sha(regular(PIN_PATH))==PIN_SHA,"Frozen runtime pins changed")
    for (name,key) in (("produce_inputs.jl","producer_sha256"),("input_plan.toml","plan_sha256"),
        ("preservation-proof.json","preservation_proof_sha256"),("input-validation.json","input_validation_sha256"))
        need(sha(regular(joinpath(TOOLS,name)))==PINS[key],"Pinned producer, validation or preservation evidence changed")
    end
    for (pilot,digest) in CONFIG
        need(sha(regular(canonical_config(pilot)))==digest,"Canonical configuration changed")
    end
    need(sha(regular(joinpath(BUNDLE,"completion.toml")))==COMPLETION_SHA &&
        sha(regular(joinpath(BUNDLE,"source-provenance.toml")))==PROVENANCE_SHA &&
        sha(regular(joinpath(BUNDLE,"canonical-input-request.toml")))==REQUEST_SHA,"Prospective input bundle manifest changed")
    need(PINS["schema_version"]==1 && PINS["authorization"]==AUTHORIZATION,"Final752 authorization changed")
    ref=TOML.parsefile(REFERENCE);meta=ref["metadata"]
    need(meta["N"]==1024 && meta["rate"]=="1/2" && meta["hydrophone"]==3 &&
        meta["case_start"]==CASE_START && meta["case_end"]==CASE_END &&
        meta["reference_case_count"]==TOTAL && meta["population_total_cases"]==9024 &&
        meta["newly_registered"] && !meta["historical_reference"] &&
        Set(keys(ref["cases"]))==SELECTED_ID_SET,"Wrong prospectively registered physical scope")
    REFS[]=ref
    binding=B.binding(BUNDLE)
    need(binding["case_start"]==CASE_START && binding["case_end"]==CASE_END &&
        binding["completion_sha256"]==COMPLETION_SHA && binding["request_sha256"]==REQUEST_SHA &&
        binding["provenance_sha256"]==PROVENANCE_SHA,"Published loader binding differs")
    nothing
end
function lock_guard()
    lock="/tmp/jadejcade-r3-exclusive.lock";need(isfile(lock),"Numerical lock absent")
    inode=string(stat(lock).inode);pid=string(getpid())
    need(any(readlines("/proc/locks")) do line
        p=split(line);length(p)>=6 && p[2]=="FLOCK" && p[4]=="WRITE" && p[5]==pid && last(split(p[6],':'))==inode
    end,"This Julia process does not own the exclusive numerical lock")
end
function identity_with_derived_coordinates(actual,case_id)
    spec=C.case_spec(case_id)
    need(case_id in SELECTED_ID_SET,"Case coordinates outside authorized H3 tail")
    coordinates=Dict("case_id"=>case_id,"pilot_id"=>spec.pilot,"configuration"=>"n1024-r05-$(spec.pilot)",
        "capture"=>spec.capture,"hydrophone"=>3,"snr_db"=>spec.snr)
    need(all(haskey(actual,k) && actual[k]==v for (k,v) in coordinates),"Case ID and input coordinates differ")
    need(!haskey(actual,"frame") || actual["frame"]==spec.frame,"Existing input frame differs from case ID")
    derived=copy(actual);derived["frame"]=spec.frame
    derived
end
function check_identity(actual,expected,pilot,configuration_sha,graph)
    fields=(tuple((stage*"_sha256" for stage in FIVE)... )...,"configuration","snapshot","payload_seed","noise_seed","payload_bits")
    need(all(haskey(actual,k) && actual[k]==expected[k] for k in fields),"Canonical H3 physical input or metadata differs")
    need(configuration_sha==RUNTIME_CONFIG[pilot] && expected["configuration_sha256"]==CONFIG[pilot] && graph==GRAPH,
        "Canonical H3 configuration or parity graph differs")
    true
end
function existing_ids()
    sets=Set{String}[]
    for (folder,suffix) in (("cases",".toml"),("case_completion",".toml"),("states",".jls"))
        path=joinpath(OUTPUT,folder);names=isdir(path) ? readdir(path) : String[]
        need(all(n->endswith(n,suffix) && isfile(joinpath(path,n)) && !islink(joinpath(path,n)),names),"Incomplete or foreign $folder artifact")
        ids=Set(first(n,length(n)-length(suffix)) for n in names)
        need(issubset(ids,SELECTED_ID_SET),"Foreign H3 completed identity")
        push!(sets,ids)
    end
    need(sets[1]==sets[2]==sets[3],"Orphan/incomplete receipt, marker or state retained")
    need(sets[1]==Set(selected_ids()[1:length(sets[1])]),"Noncontiguous completed tail")
    sets[1]
end
function disk_available()
    parent=isdir(OUTPUT) ? OUTPUT : TOOLS
    parse(Int,split(last(split(readchomp(`df -Pk $parent`),'\n')))[4])*1024
end
function disk_guard(; execution=false)
    available=disk_available()
    remaining=execution ? min(EXECUTION_LIMIT[],TOTAL-length(existing_ids())) : 1
    smoke_states=execution && !isfile(joinpath(CONTROL,"preflight.toml")) ? 2 : 0
    required=RESERVE+(remaining+smoke_states)*PER_STATE+HEADROOM
    need(available>=required,"Insufficient disk for execution states, temporary/source headroom and 10GiB reserve")
    (; available,required,remaining)
end
function guard_case(rt,context,case)
    actual=identity_with_derived_coordinates(case.input_record,case.case_id)
    spec=C.case_spec(case.case_id);expected=REFS[]["cases"][case.case_id]
    check_identity(actual,expected,spec.pilot,sha(regular(runtime_config(rt,spec.pilot))),context.graph.parity_sha256)
    capture_sha=TOML.parsefile(CAPTURE_PLAN)["captures"]["sha256"][spec.capture]
    need(actual["capture_sha256"]==capture_sha && actual["graph_sha256"]==GRAPH,"Frozen capture or input graph changed")
    need(context.code.n==10200 && context.code.k==5100,"Half-rate LDPC geometry differs")
    proof=joinpath(CONTROL,"effective-configuration.toml")
    need(sha(regular(proof))==CONFIG_PROOF_SHA[],"Configuration proof changed")
    case.input_record["frame"]=actual["frame"] # Metadata only; received arrays never change.
    case.input_record["runtime_configuration_sha256"]=RUNTIME_CONFIG[spec.pilot]
    case.input_record["reference_configuration_sha256"]=CONFIG[spec.pilot]
    case.input_record["effective_configuration_proof_sha256"]=CONFIG_PROOF_SHA[]
    case.input_record["canonical_five_hashes_agree"]=true
    case.input_record["orchestration_authorization"]=AUTHORIZATION
    case.input_record["canonical_loader_source_sha256"]=LOADER_SHA
    # A completed receipt may carry this guarantee only after the unconditional
    # persistence readback and the independent scoring-boundary guard below.
    case.input_record["state_roundtrip_verified_before_payload_scoring"]=true
    disk_guard() # Physical identity and reserve gates run before decoder construction.
    nothing
end
# The population loop calls F.authenticated_fixture directly. Intercept that
# actual production boundary, not just C.materialize's validation path.
Core.eval(F,:(const H3Final752Guard=$(@__MODULE__)))
@eval F function authenticated_fixture(runtime::NamedTuple; rate="1/4",pilot="p05",hydrophone=2,capture=1,snr_db=18,frame=1)
    G=H3Final752Guard
    G.need(rate=="1/2" && hydrophone==3,"This wrapper only permits H3 half-rate canonical inputs")
    id=G.C.case_id(pilot,capture,hydrophone,snr_db,frame)
    G.need(id in G.SELECTED_ID_SET,"Case outside the independently referenced H3 tail")
    fixture=Base.invokelatest(G.B.materialize,runtime,id,G.BUNDLE,G.REFS[]["cases"][id])
    G.guard_case(runtime,fixture.context,fixture.case)
    fixture
end
@eval F function score_word(fixture::NamedTuple,context::NamedTuple,word)
    G=H3Final752Guard
    path=joinpath(G.OUTPUT,"states",fixture.case.case_id*".jls")
    G.need(haskey(G.VERIFIED_STATE_DIGESTS,path) &&
        G.sha(G.regular(path))==G.VERIFIED_STATE_DIGESTS[path],
        "Payload scoring requires this case's verified lossless saved-state readback")
    invoke(score_word,Tuple{Any,Any,Any},fixture,context,word)
end
Core.eval(C,:(const H3Final752Guard=$(@__MODULE__)))
@eval C function write_toml(path::String,value::Dict{String,Any};replace=false)
    G=H3Final752Guard
    if dirname(path)==joinpath(G.OUTPUT,"cases")
        state=joinpath(G.OUTPUT,value["state_path"])
        G.need(state==joinpath(G.OUTPUT,"states",value["case_id"]*".jls") &&
            haskey(G.VERIFIED_STATE_DIGESTS,state) &&
            G.sha(G.regular(state))==G.VERIFIED_STATE_DIGESTS[state]==value["state_sha256"],
            "Case receipt requires the same full saved-state readback proof")
        value["saved_state_readback_verified"]=true
        value["state_readback_sha256"]=G.VERIFIED_STATE_DIGESTS[state]
    end
    invoke(write_toml,Tuple{Any,Any},path,value;replace)
end
@eval C function write_state(path::String,value::NamedTuple)
    G=H3Final752Guard
    # Keep the native refusal/temp/publication semantics. Read back and compare
    # the complete portable state before this method returns to payload scoring.
    digest=invoke(write_state,Tuple{Any,Any},path,value)
    restored=open(deserialize,path)
    scientific_equal(value,restored) || error("Saved full-state lossless readback differs")
    G.sha(G.regular(path))==digest || error("Saved-state bytes changed during readback")
    G.VERIFIED_STATE_DIGESTS[path]=digest
    digest
end
@eval C function source_paths(runtime,h::Int)
    h==3 || error("H3 tail cannot register another hydrophone")
    paths=invoke(source_paths,Tuple{Any,Any},runtime,h)
    merge!(paths,H3Final752Guard.own_paths())
    paths["h3-final752/registration"]=joinpath(H3Final752Guard.CONTROL,"registration.toml")
    proof_path=joinpath(H3Final752Guard.CONTROL,"effective-configuration.toml")
    paths["h3-final752/effective-configuration-proof"]=proof_path
    for (label,record) in TOML.parsefile(proof_path)["official_sources"]
        paths["h3-final752/schema-source/"*label]=record["path"]
    end
    for name in ("original-log.jls","tuned-log.jls","preflight.toml")
        paths["h3-final752/preflight/"*name]=joinpath(H3Final752Guard.CONTROL,name)
    end
    paths
end
function register()
    need(!ispath(joinpath(CONTROL,"failure.toml")),"Preserved H3 wrapper failure; no automatic retry")
    pins=Dict(name=>sha(regular(path)) for (name,path) in own_paths())
    record=Dict("schema_version"=>1,"authorization"=>AUTHORIZATION,"hydrophone"=>3,"rate"=>"1/2",
        "case_start"=>CASE_START,"case_end"=>CASE_END,"total_cases"=>TOTAL,"population_total_cases"=>9024,
        "source_commit"=>COMMIT,"output"=>OUTPUT,"runner"=>RUNNER,"source_sha256"=>pins,
        "canonical_reference_sha256"=>REFERENCE_SHA,"iterations"=>50,"early_stop_on_accepted"=>false,
        "receiver_loss_or_schedule_changed"=>false,"imports_permitted"=>false,
        "physical_reference_only_no_iris_results"=>true,"orchestration_source_separately_recorded"=>true,
        "canonical_bundle_completion_sha256"=>COMPLETION_SHA,"canonical_bundle_request_sha256"=>REQUEST_SHA,
        "canonical_bundle_provenance_sha256"=>PROVENANCE_SHA,"loader_source_sha256"=>LOADER_SHA,
        "lossless_state_readback_before_scoring"=>true,
        "final_752_pending"=>false,"prospective_new_inputs"=>true,"historical_reference_equivalence_claimed"=>false)
    path=joinpath(CONTROL,"registration.toml")
    if isfile(path);need(TOML.parsefile(path)==record,"Immutable H3 registration changed")
    else;C.write_toml(path,record);end
end
function smoke(runtime)
    receipt=joinpath(CONTROL,"preflight.toml")
    if isfile(receipt)
        record=TOML.parsefile(receipt)
        need(record["status"]=="passed" && record["reference_sha256"]==REFERENCE_SHA &&
            record["case_id"]==first(selected_ids()) && record["full_scientific_raw_equal"] &&
            record["payload_scoring_calls"]==0 && record["iterations_per_arm"]==50 &&
            Set(keys(record["states"]))==Set(("original-log.jls","tuned-log.jls")),"Foreign smoke receipt")
        for (name,digest) in record["states"];need(sha(regular(joinpath(CONTROL,name)))==digest,"Smoke state changed");end
        old=open(deserialize,joinpath(CONTROL,"original-log.jls"));tuned=open(deserialize,joinpath(CONTROL,"tuned-log.jls"))
        C.validate_raw(old.raw);C.validate_raw(tuned.raw);C.validate_config(old.configuration);C.validate_config(tuned.configuration)
        need(old.input_sha256==tuned.input_sha256 && C.scientific_equal(old.configuration,tuned.configuration) &&
            C.scientific_equal(old.raw,tuned.raw),"Saved full-state smoke readback differs")
        return
    end
    for name in ("original-log.jls","tuned-log.jls")
        need(!ispath(joinpath(CONTROL,name)) && !ispath(joinpath(CONTROL,name*".tmp")),"Uncommitted smoke state retained; no automatic rerun")
    end
    context=C.materialize(runtime,first(selected_ids()),Dict{Symbol,Any}(),"1/2")
    before=F.input_digest(context.ctx)
    base=C.CD.load_variant!(:speed_s2,context.ctx;optimized=false)
    original=OLD.prepare!(base);config=OLD.make_config(original,C.CD.temporal_config(context.ctx))
    need(C.scientific_equal(OLD.configuration_record(config),context.record),"Original/tuned configuration differs")
    old=C.portable(Base.invokelatest(OLD.solve,original,context.ctx.problem,context.ctx.problem.C0,context.ctx.initial_b;
        owned=true,plan=context.plan,config,iterations=50,early_stop_on_accepted=false,
        accept_word=context.ctx.accept_word,channel_kkt_tolerance=1e-10,nonincrease_tolerance=1e-10))
    oldsha=C.write_state(joinpath(CONTROL,"original-log.jls"),(; raw=old,input_sha256=before,configuration=context.record))
    need(F.input_digest(context.ctx)==before,"Original smoke mutated inputs")
    tuned=C.portable(C.solve_case(context))
    tunedsha=C.write_state(joinpath(CONTROL,"tuned-log.jls"),(; raw=tuned,input_sha256=before,configuration=context.record))
    C.validate_raw(old);C.validate_raw(tuned)
    need(F.input_digest(context.ctx)==before && C.scientific_equal(old,tuned),"Full original/tuned smoke state differs")
    C.write_toml(receipt,Dict("status"=>"passed","case_id"=>first(selected_ids()),"reference_sha256"=>REFERENCE_SHA,
        "iterations_per_arm"=>50,"payload_scoring_calls"=>0,"full_scientific_raw_equal"=>true,
        "not_a_timing_measurement"=>true,"states"=>Dict("original-log.jls"=>oldsha,"tuned-log.jls"=>tunedsha)))
    nothing
end
function synthetic_tests()
    @test TOTAL==752 && CASE_START==8273 && CASE_END==9024
    @test first(selected_ids())=="p15-snr00-red4-h3-f01" && last(selected_ids())=="p15-snr30-red4-h3-f47"
    @test !("p15-snr30-red3-h3-f47" in SELECTED_ID_SET)
    expected=Dict{String,Any}(k=>"value" for k in ("configuration","snapshot","payload_seed","noise_seed","payload_bits"))
    for stage in FIVE;expected[stage*"_sha256"]="value";end
    expected["configuration_sha256"]=CONFIG["p05"]
    @test check_identity(copy(expected),expected,"p05",RUNTIME_CONFIG["p05"],GRAPH)
    for stage in FIVE
        actual=copy(expected);actual[stage*"_sha256"]="wrong"
        @test_throws ErrorException check_identity(actual,expected,"p05",RUNTIME_CONFIG["p05"],GRAPH)
    end
    @test_throws ErrorException check_identity(expected,expected,"p05",CONFIG["p05"],GRAPH)
    @test_throws ErrorException check_identity(expected,expected,"p05",RUNTIME_CONFIG["p05"],"wrong")
    actual=Dict{String,Any}("case_id"=>first(selected_ids()),"pilot_id"=>"p15","configuration"=>"n1024-r05-p15",
        "capture"=>4,"hydrophone"=>3,"snr_db"=>0.0)
    @test identity_with_derived_coordinates(actual,actual["case_id"])["frame"]==1 && !haskey(actual,"frame")
    bad=copy(actual);bad["frame"]=2
    @test_throws ErrorException identity_with_derived_coordinates(bad,bad["case_id"])
    @test_throws ErrorException identity_with_derived_coordinates(actual,"p15-snr30-red3-h3-f47")
    @test length(CONFIG)==3
    @test RESERVE==10737418240 && PER_STATE==4500000 && HEADROOM==104857600
end
function main(args)
    args==["--self-test"] && return synthetic_tests() # No runtime, waveform, receiver solve or scoring.
    options=C.arguments(args)
    need(options["hydrophone"]=="3" && options["rate"]=="1/2" && options["output"]==OUTPUT &&
        options["source-commit"]==COMMIT && options["case-start"]==string(CASE_START) && options["case-end"]==string(CASE_END),"Unapproved H3 tail assignment")
    need(options["reference-root"]=="","Quarter-rate import roots are forbidden")
    EXECUTION_LIMIT[]=parse(Int,options["max-new-cases"])
    need(1<=EXECUTION_LIMIT[]<=TOTAL,"Explicit positive bounded --max-new-cases required")
    try
        lock_guard();source_guard();synthetic_tests()
        EXECUTION_INITIAL_COUNT[]=length(existing_ids())
        need((EXECUTION_LIMIT[]==2 && EXECUTION_INITIAL_COUNT[]==0) ||
            (EXECUTION_LIMIT[]==TOTAL-2 && EXECUTION_INITIAL_COUNT[]==2),"Only fresh two-case preflight then preserved-two-case production is authorized")
        disk_guard(execution=true);register()
        run(C.source_check_command(get(ENV,"DARIA_PYTHON","python3.11")))
        runtime=F.load_runtime()
        Base.invokelatest(effective_configuration_proof,runtime)
        Base.invokelatest(smoke,runtime)
        source_guard()
        Base.invokelatest(C.campaign,options,runtime)
        source_guard();existing_ids()
        need(disk_available()>=RESERVE,"Disk reserve breached")
    catch exception
        path=joinpath(CONTROL,"failure.toml")
        isfile(path) || C.write_toml(path,Dict("status"=>"failed","error"=>sprint(showerror,exception),
            "wrapper_sha256"=>SELF_SHA,"automatic_retry"=>false,"hydrophone"=>3,"rate"=>"1/2"))
        if isfile(joinpath(OUTPUT,"run.toml")) && !isfile(joinpath(OUTPUT,"failure.toml"))
            C.write_toml(joinpath(OUTPUT,"failure.toml"),Dict("status"=>"failed","source_commit"=>COMMIT,
                "hydrophone"=>3,"rate"=>"1/2","case_start"=>CASE_START,"case_end"=>CASE_END,
                "error"=>sprint(showerror,exception),"preserved_without_retry"=>true))
        end
        rethrow()
    end
end
end
if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    H3Final752.main(ARGS)
end

