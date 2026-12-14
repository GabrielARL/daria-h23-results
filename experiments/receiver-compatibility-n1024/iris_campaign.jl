module IRISCampaign

using Dates, SHA, TOML, Serialization, LinearAlgebra, Sockets, Random
import MAT
include("fixtures.jl")
include("iris_adapter.jl")
const F = CompatibleN1024Fixtures
const IA = CompatibleIRISAdapter
const Z = MAT.MAT_v5.CodecZlib
const DIRECTORY = @__DIR__
const ROOT = normpath(joinpath(DIRECTORY, "..", ".."))
const ATTEMPT = "IRIS-BP-R12-N1024-20261213-001"
const TOTAL = 9024
const CARD = joinpath(DIRECTORY, "iris_campaign_card.toml")
const IDENTITIES = ("payload_sha256", "transmitted_sha256", "replayed_sha256",
    "noise_sha256", "received_sha256")
const PARAMETER_VALUES = Dict{String,Any}("ici_half_width"=>1, "feedback_updates"=>3,
    "bp_iterations"=>8, "channel_steps"=>8, "channel_step_size"=>.2,
    "maximum_backtracks"=>16, "anchor_weight"=>4., "smoothness_weight"=>.2,
    "channel_damping"=>.5, "data_weight_caps"=>[.25,.5,1.], "posterior_clip"=>20., "folds"=>3)
sha_file(path) = bytes2hex(open(sha256, path))
bits_sha(bits) = bytes2hex(sha256(UInt8.(bits)))
utc() = string(now(UTC))
source_check_command(python=get(ENV,"DARIA_PYTHON","python3.11")) =
    Cmd(Cmd([python,joinpath(DIRECTORY,"prepare_sources.py"),"--check"]);dir=DIRECTORY)

portable(x::Union{Number,Symbol,AbstractString,Nothing}) = x
portable(x::AbstractArray{<:Number}) = copy(x)
portable(x::AbstractArray) = map(portable, x)
portable(x::NamedTuple) = (; (name=>portable(getproperty(x,name)) for name in keys(x))...)
portable(x::Tuple) = map(portable, x)
portable(x::AbstractDict) = Dict(k=>portable(v) for (k,v) in x)
portable(x) = error("Unregistered nonportable saved-state type: $(typeof(x))")
toml_value(x::Symbol) = string(x)
toml_value(x::Tuple) = collect(x)
toml_value(x) = x
parameter_record(x) = Dict(string(name)=>toml_value(getproperty(x,name)) for name in keys(x))

function write_toml(path, value; replace=false)
    !replace && ispath(path) && error("Refusing to overwrite $path")
    ispath(path*".tmp") && error("Incomplete artifact retained: $path.tmp")
    mkpath(dirname(path))
    open(path*".tmp", "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
    end
    mv(path*".tmp", path; force=replace)
    sha_file(path)
end

function read_state(path)
    open(path, "r") do io
        stream = Z.GzipDecompressorStream(io)
        try
            deserialize(stream)
        finally
            close(stream)
        end
    end
end

"""Lossless full-array state, durable and round-trip checked before truth scoring."""
function write_state(path, state)
    ispath(path) && error("Refusing to overwrite state $path")
    ispath(path*".tmp") && error("Incomplete state retained: $path.tmp")
    mkpath(dirname(path))
    open(path*".tmp", "w") do io
        stream = Z.GzipCompressorStream(io; level=1)
        try
            serialize(stream, state)
        finally
            close(stream)
        end
    end
    isequal(read_state(path*".tmp"),state) || error("Compressed state round-trip changed scientific fields")
    mv(path*".tmp", path; force=false)
    sha_file(path)
end

case_id(p,c,h,s,f) = "$p-snr$(lpad(s,2,'0'))-red$c-h$h-f$(lpad(f,2,'0'))"
function case_spec(id)
    m = match(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h([1-3])-f([0-9]{2})$",id)
    m === nothing && error("Invalid canonical case ID: $id")
    spec=(;id,pilot=m[1],snr=parse(Int,m[2]),capture=parse(Int,m[3]),
        hydrophone=parse(Int,m[4]),frame=parse(Int,m[5]))
    spec.snr in 0:2:30 && spec.frame in 1:47 || error("Case outside canonical grid")
    spec
end
population(h) = h in 1:3 ? [case_id(p,c,h,s,f) for p in ("p025","p05","p15")
    for c in 1:4 for s in 0:2:30 for f in 1:47] : error("Hydrophone must be 1,2,3")
function selection(h, first_case=1, last_case=TOTAL)
    1<=first_case<=last_case<=TOTAL || error("Invalid case range")
    all_ids=population(h)
    (;ids=all_ids[first_case:last_case],indices=Dict(id=>i for (i,id) in enumerate(all_ids)),
        metadata=Dict{String,Any}("case_start"=>first_case,"case_end"=>last_case,
            "population_total_cases"=>TOTAL,"total_cases"=>last_case-first_case+1,
            "scope"=>(first_case==1 && last_case==TOTAL ? "population" : "case_range"),
            "canonical_population_sha256"=>bytes2hex(sha256(join(all_ids,"\n")*"\n"))))
end
selection_metadata(s;complete=false) = merge(s.metadata,
    Dict("population_complete"=>complete && s.metadata["scope"]=="population"))
check_selection(document,s) = all(get(document,k,nothing)==v for (k,v) in s.metadata) ||
    error("Registered case range changed")

function arguments(args)
    args==["--self-test"] && return Dict("self-test"=>"true")
    d=Dict("hydrophone"=>"", "rate"=>"1/2", "output"=>"", "source-commit"=>"",
        "reference-index"=>"", "reference-sha256"=>"", "input-bundle"=>"", "case-start"=>"1",
        "case-end"=>string(TOTAL), "max-new-cases"=>"0")
    iseven(length(args)) || error("Options require --name value pairs")
    seen=Set{String}()
    for i in 1:2:length(args)
        startswith(args[i],"--") || error("Expected --option")
        key=args[i][3:end]
        haskey(d,key) && !(key in seen) || error("Unknown or duplicate option $key")
        push!(seen,key); d[key]=args[i+1]
    end
    parse(Int,d["hydrophone"]) in 1:3 || error("Hydrophone must be 1,2,3")
    d["rate"]=="1/2" || error("This campaign is registered only for rate1/2")
    isabspath(d["output"]) && isabspath(d["reference-index"]) || error("Output/reference index must be absolute")
    isempty(d["input-bundle"]) || isabspath(d["input-bundle"]) || error("Input bundle path must be absolute")
    occursin(r"^[a-f0-9]{40}$",d["source-commit"]) || error("Exact source commit40 required")
    occursin(r"^[a-f0-9]{64}$",d["reference-sha256"]) || error("Reference SHA25664 required")
    parse(Int,d["max-new-cases"])>=0 || error("Negative case limit")
    selection(parse(Int,d["hydrophone"]),parse(Int,d["case-start"]),parse(Int,d["case-end"]))
    d
end

function load_reference(path,digest,h,selected)
    sha_file(path)==digest || error("Canonical reference index hash changed")
    index=TOML.parsefile(path); meta=index["metadata"]
    meta["hydrophone"]==h && meta["rate"]=="1/2" && meta["N"]==1024 || error("Reference geometry differs")
    cases=index["cases"]
    for id in selected.ids
        haskey(cases,id) || error("Missing independent canonical reference for $id; do not self-certify reconstruction")
        r=cases[id]; spec=case_spec(id)
        spec.hydrophone==h && r["payload_bits"]==F.PILOTS["1/2"][spec.pilot] || error("Reference payload/axis differs")
        all(k->haskey(r,k) && occursin(r"^[a-f0-9]{64}$",r[k]),IDENTITIES) || error("Reference hash missing")
        all(k->haskey(r,k), ("snapshot","payload_seed","noise_seed")) || error("Reference seeds/snapshot missing")
    end
    (;path=realpath(path),digest,metadata=meta,cases)
end
function validate_identity(identity,reference)
    for key in (IDENTITIES...,"payload_bits","snapshot","payload_seed","noise_seed")
        identity[key]==reference[key] || error("Canonical input identity differs at $key")
    end
    all(k->occursin(r"^[a-f0-9]{64}$",identity[k]),(IDENTITIES...,"corrected_sha256")) || error("Incomplete waveform identity")
    true
end

function finite_tree(x)
    x isa Number && return isfinite(x)
    (x===nothing || x isa Symbol || x isa AbstractString) && return true
    x isa AbstractDict && return all(finite_tree,values(x))
    (x isa NamedTuple || x isa Tuple || x isa AbstractArray) && return all(finite_tree,x)
    error("Unexpected numerical trace type: $(typeof(x))")
end

function validate_raw(raw; code_n=10200)
    finite_tree(raw) || error("Nonfinite native state/trace")
    parameter_record(raw.parameters)==PARAMETER_VALUES || error("Native IRIS parameters changed")
    raw.likelihood===:legacy || error("IRIS likelihood differs from archived baseline")
    rounds=raw.rounds
    1<=length(rounds)<=4 && raw.decoder_calls==length(rounds) || error("IRIS decoder call budget changed")
    [r.round for r in rounds]==collect(0:length(rounds)-1) || error("IRIS round schedule changed")
    all(r->0<=r.iterations<=8,rounds) || error("Native per-call iteration ceiling changed")
    raw.decoder_iterations==sum(r.iterations for r in rounds) <=32 || error("Native total iteration budget changed")
    raw.decoder_iteration_budget==8raw.decoder_calls || error("Native budget record changed")
    all(r->r.strict==(r.valid && r.fixed && r.crc===true),rounds) || error("Native acceptance record inconsistent")
    all(r->!r.strict,rounds[1:end-1]) || error("IRIS continued after native strict acceptance")
    length(rounds)==4 || last(rounds).strict || error("IRIS stopped without native acceptance")
    selected=only(r for r in rounds if r.round==raw.selected_round)
    first_strict=findfirst(r->r.strict,rounds)
    expected_index=first_strict===nothing ? argmin([r.syndrome for r in rounds]) : first_strict
    selected.round==rounds[expected_index].round || error("Native first-strict/minimum-syndrome selection changed")
    expected_reason=selected.strict ?
        (selected.round==0 ? :round0_strict : :strict_acceptance) :
        (selected.round==0 ? :round0_minimum_syndrome : :minimum_syndrome_weight)
    raw.selected_reason===raw.guarded_reason===expected_reason &&
        raw.guarded_round==selected.round || error("Native selection reason/guard changed")
    isequal(selected.lpost_metric,raw.selected_lpost_metric) &&
        isequal(selected.metrics,raw.selected_metrics) || error("Native selected arrays differ")
    for (actual,expected) in ((raw.guarded_lpost_metric,selected.lpost_metric),
        (raw.guarded_metrics,selected.metrics),(raw.raw_lpost_metric,last(rounds).lpost_metric),
        (raw.raw_metrics,last(rounds).metrics),(raw.round0_lpost_metric,first(rounds).lpost_metric),
        (raw.round0_metrics,first(rounds).metrics))
        isequal(actual,expected) || error("Native round/guard array alias differs")
    end
    all(r->length(r.metrics)==length(r.lpost_metric)==length(r.applied)==
        length(r.posterior)==length(r.extrinsic)==code_n,rounds) || error("Native codeword trace geometry changed")
    # CRC, syndrome and known-bit failures are measured outcomes, not numerical failures.
    true
end

function prepare_context(fixture,cache)
    context=F.receiver_context(fixture;cache)
    source=context.original_receiver
    properties=(;(name=>getproperty(source,name) for name in propertynames(source))...)
    source=merge(properties,(;baseline_likelihood=:legacy))
    merge(context,(;original_receiver=source))
end
function configuration(context)
    prepared=IA.prepare_variant!(:iris_bp,context)
    context.code.n==10200 && context.code.k==5100 && length(context.plan.layouts)==5 || error("Rate1/2 frame geometry changed")
    prepared.modem.nc==1024 && prepared.modem.baseline_likelihood===:legacy &&
        prepared.modem.bp_iterations==8 || error("Native IRIS modem differs")
    p=parameter_record(prepared.parameters)
    p==PARAMETER_VALUES || error("Native default parameters changed")
    Dict{String,Any}("receiver"=>"IRIS-BP","rate"=>"1/2","N"=>1024,
        "code_k"=>5100,"code_n"=>10200,"baseline_likelihood"=>"legacy",
        "optimized"=>true,"native_parameters"=>p,"native_strict_early_stopping"=>true,
        "source_sha256"=>prepared.source_sha256,
        "source_pin_inventory"=>Dict("helpers"=>prepared.source_pin_inventory.helper_sha256,
            "native"=>prepared.source_pin_inventory.native_sha256))
end

function source_tree!(paths,label,directory;all_files=false)
    isdir(directory) || error("Source tree missing: $directory")
    excluded=Set((".git","runs","results","local-results","validation","logs","depot",
        "compiled","data","inputs","source_snapshot","_frozen_source","frozen"))
    for (folder,dirs,files) in walkdir(directory;follow_symlinks=false)
        filter!(name->!(name in excluded),dirs)
        for name in files
            all_files || splitext(name)[2] in (".jl",".toml",".json",".py",".sh",".c",".h",".cpp") || continue
            path=joinpath(folder,name)
            paths[label*"/"*relpath(path,directory)]=path
        end
    end
end
function bundle_module()
    if !isdefined(@__MODULE__,:CompatibleIRISInputBundle)
        path=joinpath(DIRECTORY,"iris_input_bundle.jl")
        isfile(path) || error("Canonical input-bundle adapter is not available")
        Base.include(@__MODULE__,path)
    end
    getfield(@__MODULE__,:CompatibleIRISInputBundle)
end
function source_paths(runtime,reference,bundle=nothing,bundle_root="")
    paths=Dict{String,String}()
    for name in ("iris_campaign.jl","iris_campaign_card.toml","iris_campaign_test.jl",
        "fixtures.jl","runtime_compatibility.jl","iris_adapter.jl","iris_speed_adapter.jl",
        "iris_speed_kernels.jl","iris_speed_geometry.jl","run_julia.sh","Project.toml",
        "Manifest.toml","prepare_sources.py")
        paths["runner/"*name]=joinpath(DIRECTORY,name)
    end
    for name in ("iris_controller.py","test_iris_controller.py","prepare_iris_campaign.py",
        "iris_input_bundle.jl","iris_input_bundle_test.jl")
        isfile(joinpath(DIRECTORY,name)) && (paths["runner/"*name]=joinpath(DIRECTORY,name))
    end
    # The prepared source manifests also pin extensionless LDPC utilities.
    source_tree!(paths,"prepared",joinpath(DIRECTORY,"sources");all_files=true)
    source_tree!(paths,"effective-runtime",runtime.runtime)
    source_tree!(paths,"effective-sonique",runtime.record["paths"]["frozen_sonique"])
    paths["scaffold/campaign.toml"]=joinpath(runtime.scaffold,"campaign.toml")
    for key in ("source_lock","frozen_environment")
        haskey(runtime.record["paths"],key) || continue
        path=joinpath(runtime.scaffold,runtime.record["paths"][key])
        if isfile(path)
            paths["scaffold/"*key]=path
        elseif key=="frozen_environment" && isdir(path)
            for name in ("Project.toml","Manifest.toml")
                isfile(joinpath(path,name)) && (paths["scaffold/environment/"*name]=joinpath(path,name))
            end
        end
    end
    paths["reference/index"]=reference.path
    if bundle!==nothing
        for (label,path) in Base.invokelatest(getfield(bundle,:source_paths),bundle_root)
            paths["input-bundle/"*label]=path
        end
    end
    paths
end
function snapshot(paths,output)
    records=Dict{String,Any}(); unique_hashes=Set{String}(); bytes=0
    mkpath(joinpath(output,"source_snapshot"))
    for label in sort!(collect(keys(paths)))
        path=realpath(paths[label]);digest=sha_file(path)
        relative=joinpath("source_snapshot",digest); destination=joinpath(output,relative)
        if !(digest in unique_hashes)
            bytes+=filesize(path);push!(unique_hashes,digest)
            bytes<=128*1024^2 || error("Unexpected source closure exceeds128MiB; refusing broad snapshot")
        end
        isfile(destination) || cp(path,destination;force=false)
        sha_file(destination)==digest || error("Source snapshot hash differs")
        records[label]=Dict("path"=>path,"sha256"=>digest,"snapshot"=>relative,"bytes"=>filesize(path))
    end
    records
end
function check_sources(records,output)
    for (label,r) in records
        sha_file(r["path"])==r["sha256"] || error("Live source changed: $label")
        sha_file(joinpath(output,r["snapshot"]))==r["sha256"] || error("Source snapshot changed: $label")
    end
    true
end
function safe_path(output,relative)
    isabspath(relative) && error("State/receipt path must be relative")
    path=abspath(joinpath(output,relative))
    startswith(path,abspath(output)*string(Base.Filesystem.path_separator)) || error("Artifact escapes run root")
    path
end
function disk_guard(output)
    # libuv is available on Linux and Windows; do not depend on shell df.
    free=Base.Filesystem.diskstat(output).available
    free>=10*1024^3 || error("Less than10GiB disk safety reserve")
    free
end
function check_source_commit(commit)
    git=get(ENV,"DARIA_GIT","git")
    readchomp(`$git -C $ROOT rev-parse HEAD`)==commit || error("Source HEAD changed")
    success(`$git -C $ROOT diff --quiet $commit --`) || error("Tracked source differs from pinned commit")
    true
end

function progress(output,h,commit,selected,count,id,status;new_cases=0,reason="")
    count<=length(selected.ids) || error("Progress exceeds selection")
    status=="complete" && count!=length(selected.ids) && error("Incomplete selection cannot be complete")
    record=Dict("attempt_id"=>ATTEMPT,"rate"=>"1/2","hydrophone"=>h,"source_commit"=>commit,
        "status"=>status,"completed_cases"=>count,"current_case"=>id,"new_cases_this_execution"=>new_cases,
        "updated_utc"=>utc(),"reason"=>reason)
    merge!(record,selection_metadata(selected;complete=status=="complete"))
    write_toml(joinpath(output,"progress.toml"),record;replace=true)
end
function totals(records)
    rows=collect(values(records))
    Dict("cases"=>length(rows),"payload_bits"=>sum(r["payload_bits"] for r in rows;init=0),
        "payload_errors"=>sum(r["payload_errors"] for r in rows;init=0),
        "strict_successes"=>count(r->r["strict_accepted"],rows),
        "false_accepts"=>count(r->r["false_accept"],rows),
        "exact_payloads"=>count(r->r["payload_errors"]==0,rows))
end

function validate_saved(saved,r,selected,commit,run_hash,reference)
    id=r["case_id"]
    saved.case_id==id && saved.source_commit==commit && saved.run_sha256==run_hash &&
        saved.population_case_index==selected.indices[id] || error("Saved state binding changed")
    saved.input_sha256==r["input_sha256"] && saved.configuration==r["configuration"] || error("Saved input/config differs")
    validate_identity(saved.input_identity,reference.cases[id])
    saved.input_identity==r["input_identity"] || error("Saved identity differs")
    validate_raw(saved.raw)
    isequal(saved.word,BitVector(saved.raw.selected_lpost_metric .> 0)) || error("Saved selected word differs")
    bits_sha(saved.word)==r["word_sha256"] && bits_sha(saved.payload)==r["decoded_payload_sha256"] || error("Saved decoded arrays differ")
    length(saved.payload)==r["payload_bits"]==reference.cases[id]["payload_bits"] || error("Saved payload length differs")
    truth=rand(MersenneTwister(reference.cases[id]["payload_seed"]),Bool,r["payload_bits"])
    errors=count(saved.payload .!= truth)
    errors==r["payload_errors"] || error("Saved payload score differs from pinned payload seed")
    selected_round=only(round for round in saved.raw.rounds if round.round==saved.raw.selected_round)
    r["syndrome"]==selected_round.syndrome && r["crc_valid"]==selected_round.crc &&
        r["known_bits_valid"]==selected_round.fixed && r["strict_accepted"]==selected_round.strict || error("Saved acceptance score differs")
    r["false_accept"]==(selected_round.strict && errors>0) || error("Saved false-accept flag differs")
    r["decoder_calls"]==saved.raw.decoder_calls && r["iterations_run"]==saved.raw.decoder_iterations &&
        r["feedback_updates"]==length(saved.raw.rounds)-1 &&
        r["selected_round"]==saved.raw.selected_round || error("Saved native work/selection record differs")
    true
end

function resume_records(output,selected,commit,run_hash,reference)
    records=Dict{String,Any}(); allowed=Set(selected.ids)
    folder=joinpath(output,"cases")
    if isdir(folder)
        for name in readdir(folder)
            endswith(name,".toml") || error("Incomplete/foreign case artifact: $name")
            path=joinpath(folder,name);r=TOML.parsefile(path);id=r["case_id"]
            id in allowed && name==id*".toml" || error("Foreign case receipt")
            r["status"]=="complete" && r["source_commit"]==commit && r["run_sha256"]==run_hash &&
                r["population_case_index"]==selected.indices[id] || error("Completed receipt binding changed")
            r["state_persisted_before_payload_scoring"] && r["numerical_status"]=="passed" || error("Case gate absent")
            marker_path=joinpath(output,"case_completion",name)
            isfile(marker_path) || error("Incomplete completion marker for $id")
            marker=TOML.parsefile(marker_path)
            marker["case_id"]==id && marker["run_sha256"]==run_hash && marker["receipt_sha256"]==sha_file(path) &&
                marker["state_sha256"]==r["state_sha256"] && marker["population_case_index"]==selected.indices[id] || error("Completion marker differs")
            state_path=safe_path(output,r["state_path"])
            sha_file(state_path)==r["state_sha256"] || error("Completed state hash differs")
            validate_saved(read_state(state_path),r,selected,commit,run_hash,reference)
            records[id]=r
        end
    end
    expected_states=Set(id*".jls.gz" for id in keys(records))
    expected_markers=Set(id*".toml" for id in keys(records))
    for (dir,expected) in (("states",expected_states),("case_completion",expected_markers))
        path=joinpath(output,dir)
        isdir(path) && Set(readdir(path))!=expected && error("Orphan/incomplete $dir artifacts retained; manual reconciliation required")
    end
    records
end

function validate_gate(output,pilot,run_hash,gate_id)
    receipt_path=joinpath(output,"validation",pilot*".toml")
    isfile(receipt_path) || return false
    r=TOML.parsefile(receipt_path)
    r["status"]=="passed" && r["run_sha256"]==run_hash && r["case_id"]==gate_id &&
        r["full_raw_exact"] && r["bp_scratch_exact"] || error("Native equivalence gate changed")
    path=safe_path(output,r["state_path"])
    sha_file(path)==r["state_sha256"] || error("Gate saved state changed")
    saved=read_state(path)
    saved.case_id==gate_id && saved.run_sha256==run_hash &&
        isequal(saved.native_raw,saved.optimized_raw) && isequal(saved.native_word,saved.optimized_word) &&
        isequal(saved.native_payload,saved.optimized_payload) || error("Gate native/optimized arrays differ")
    validate_raw(saved.native_raw);validate_raw(saved.optimized_raw)
    true
end
function first_pilot_gate(output,context,configuration,id,pilot,commit,run_hash,input_sha)
    expected=IA.decode_variant(:iris_bp,context;optimized=false)
    prepared=IA.prepare_variant!(:iris_bp,context)
    scratch=Dict(string(name)=>portable(getfield(prepared.modem.bp_scratch,name))
        for name in fieldnames(typeof(prepared.modem.bp_scratch)))
    actual=IA.decode_variant(:iris_bp,context;optimized=true)
    scratch_after=Dict(string(name)=>portable(getfield(prepared.modem.bp_scratch,name))
        for name in fieldnames(typeof(prepared.modem.bp_scratch)))
    path=joinpath(output,"validation",pilot*".jls.gz")
    saved=(;case_id=id,source_commit=commit,run_sha256=run_hash,input_sha256=input_sha,configuration,
        native_raw=portable(expected.raw_result),optimized_raw=portable(actual.raw_result),
        native_word=copy(expected.word),optimized_word=copy(actual.word),
        native_payload=copy(expected.payload),optimized_payload=copy(actual.payload),
        native_bp_scratch=scratch,optimized_bp_scratch=scratch_after)
    digest=write_state(path,saved)
    validate_raw(actual.raw_result);validate_raw(expected.raw_result)
    isequal(saved.native_raw,saved.optimized_raw) && isequal(expected.word,actual.word) &&
        isequal(expected.payload,actual.payload) || error("Native/optimized IRIS fields differ")
    isequal(scratch,scratch_after) || error("Native/optimized BP scratch differs")
    F.input_digest(context)==input_sha || error("Native equivalence gate mutated input")
    write_toml(joinpath(output,"validation",pilot*".toml"),Dict(
        "status"=>"passed","case_id"=>id,"run_sha256"=>run_hash,
        "source_commit"=>commit,"state_path"=>relpath(path,output),"state_sha256"=>digest,
        "full_raw_exact"=>true,"bp_scratch_exact"=>true,"input_unchanged"=>true,
        "outside_population_timing"=>true,"payload_scoring_calls"=>0))
    actual
end

function campaign(options,runtime)
    h=parse(Int,options["hydrophone"]);output=options["output"];commit=options["source-commit"]
    selected=selection(h,parse(Int,options["case-start"]),parse(Int,options["case-end"]))
    limit=parse(Int,options["max-new-cases"])
    check_source_commit(commit)
    VERSION==v"1.12.6" && Threads.nthreads()==BLAS.get_num_threads()==1 || error("Pinned Julia/thread environment changed")
    card=TOML.parsefile(CARD)
    card["attempt_id"]==ATTEMPT && card["rate"]=="1/2" && card["native_parameters"]==PARAMETER_VALUES || error("Registration changed")
    reference=load_reference(options["reference-index"],options["reference-sha256"],h,selected)
    bundle_root=options["input-bundle"]
    bundle=isempty(bundle_root) ? nothing : bundle_module()
    bundle_binding=bundle===nothing ? Dict{String,Any}() :
        Base.invokelatest(getfield(bundle,:binding),bundle_root)
    if bundle!==nothing
        bundle_binding["hydrophone"]==h && bundle_binding["rate"]=="1/2" &&
            bundle_binding["N"]==1024 && selected.metadata["case_start"]>=bundle_binding["case_start"] &&
            selected.metadata["case_end"]<=bundle_binding["case_end"] ||
            error("Selected interval exceeds the registered canonical input bundle")
    end
    isfile(joinpath(output,"failure.toml")) && error("Prior failure preserved; do not silently reopen")
    run_path=joinpath(output,"run.toml")
    if isfile(run_path)
        run=TOML.parsefile(run_path)
        run["attempt_id"]==ATTEMPT && run["source_commit"]==commit && run["hydrophone"]==h &&
            run["rate"]=="1/2" && run["case_ids"]==selected.ids && run["reference_sha256"]==reference.digest &&
            run["card_sha256"]==sha_file(CARD) && run["native_parameters"]==PARAMETER_VALUES &&
            run["baseline_likelihood"]=="legacy" && run["native_strict_early_stopping"] &&
            run["input_bundle_binding"]==bundle_binding &&
            !run["population_complete"] || error("Run registration changed")
        check_selection(run,selected);check_sources(run["sources"],output)
    else
        for dir in ("cases","states","case_completion","validation","source_snapshot")
            isdir(joinpath(output,dir)) && !isempty(readdir(joinpath(output,dir))) && error("Unregistered artifacts retained")
        end
        disk_guard(output)
        run=Dict{String,Any}("schema_version"=>1,"attempt_id"=>ATTEMPT,"rate"=>"1/2",
            "source_commit"=>commit,"hydrophone"=>h,"hostname"=>gethostname(),"created_utc"=>utc(),
            "case_ids"=>selected.ids,"reference_sha256"=>reference.digest,"reference_metadata"=>reference.metadata,
            "card_sha256"=>sha_file(CARD),"julia_version"=>string(VERSION),"numerical_threads"=>1,
            "input_bundle_binding"=>bundle_binding,
            "native_parameters"=>PARAMETER_VALUES,"baseline_likelihood"=>"legacy",
            "native_strict_early_stopping"=>true,"source_snapshot_before_decode"=>true,
            "sources"=>snapshot(source_paths(runtime,reference,bundle,bundle_root),output),
            "compression"=>"lossless gzip level1; full Julia portable-array serialization",
            "timing_boundary"=>"receiver_context+native modem/code/layout preparation+optimized corrected-waveform OFDM/IRIS/BP decode; replay/input authentication, source snapshots, persistence and truth scoring excluded; first case per pilot excluded for exact-reference gate; no paired replay-speed claim")
        merge!(run,selection_metadata(selected));write_toml(run_path,run)
    end
    run_hash=sha_file(run_path)
    records=resume_records(output,selected,commit,run_hash,reference)
    pilot_first=Dict{String,String}()
    for id in selected.ids
        get!(pilot_first,case_spec(id).pilot,id)
    end
    for (pilot,id) in pilot_first
        haskey(records,id) && !validate_gate(output,pilot,run_hash,id) && error("Completed pilot lacks native gate")
    end
    complete_path=joinpath(output,"completion.toml")
    if isfile(complete_path)
        done=TOML.parsefile(complete_path)
        done["status"]=="complete" && done["run_sha256"]==run_hash &&
            done["source_commit"]==commit && done["rate"]=="1/2" && done["hydrophone"]==h &&
            done["completed_cases"]==length(records)==length(selected.ids) || error("Invalid existing completion")
        check_selection(done,selected)
        done["population_complete"]==(selected.metadata["scope"]=="population") || error("Completion scope changed")
        summary_path=joinpath(output,"summary.toml")
        sha_file(summary_path)==done["summary_sha256"] || error("Completed summary differs")
        summary=TOML.parsefile(summary_path)
        summary["totals"]==totals(records) || error("Completed totals differ")
        all(id->summary["case_receipt_sha256"][id]==sha_file(joinpath(output,"cases",id*".toml")),selected.ids) || error("Completed receipt inventory differs")
        progress(output,h,commit,selected,length(records),"","complete")
        return
    end
    cache=Dict{Symbol,Any}();new_cases=0;previous_group=nothing
    for id in selected.ids
        haskey(records,id) && continue
        if isfile(joinpath(output,"STOP")) || (limit>0 && new_cases>=limit)
            progress(output,h,commit,selected,length(records),id,"paused";new_cases,
                reason=isfile(joinpath(output,"STOP")) ? "STOP requested" : "bounded new-case limit reached")
            return
        end
        spec=case_spec(id);group=(spec.pilot,spec.capture)
        if group!=previous_group
            check_source_commit(commit);check_sources(run["sources"],output)
            empty!(runtime.captures);empty!(runtime.contexts);empty!(cache);GC.gc(true)
            previous_group=group
        end
        disk_guard(output)
        progress(output,h,commit,selected,length(records),id,"running";new_cases)
        fixture=if bundle===nothing
            F.authenticated_fixture(runtime;rate="1/2",pilot=spec.pilot,hydrophone=h,
                capture=spec.capture,snr_db=spec.snr,frame=spec.frame)
        else
            Base.invokelatest(getfield(bundle,:materialize),runtime,id,bundle_root,reference.cases[id])
        end
        validate_identity(fixture.identity,reference.cases[id])
        timed=@timed prepare_context(fixture,cache)
        context=timed.value
        config_timed=@timed configuration(context)
        config=config_timed.value;before=F.input_digest(context)
        gate_case=id==pilot_first[spec.pilot]
        gate_present=validate_gate(output,spec.pilot,run_hash,pilot_first[spec.pilot])
        actual=if gate_case && !gate_present
            first_pilot_gate(output,context,config,id,spec.pilot,commit,run_hash,before)
        else
            gate_present || error("Pilot native equivalence gate not established")
            IA.decode_variant(:iris_bp,context;optimized=true)
        end
        state=(;schema_version=1,attempt_id=ATTEMPT,rate="1/2",case_id=id,
            population_case_index=selected.indices[id],source_commit=commit,run_sha256=run_hash,
            input_sha256=before,input_identity=copy(fixture.identity),configuration=config,
            word=copy(actual.word),payload=copy(actual.payload),raw=portable(actual.raw_result))
        state_path=joinpath(output,"states",id*".jls.gz")
        digest=write_state(state_path,state)
        validate_raw(actual.raw_result)
        actual.numerical_valid || error("Adapter numerical guard failed")
        F.input_digest(context)==before || error("Receiver mutated immutable inputs")
        score=F.score_word(fixture,context,actual.word)
        score.syndrome==actual.syndrome && score.known_bits_valid==actual.known_bits_valid || error("Independent score differs from native record")
        isequal(actual.payload,context.payload_from_word(actual.word)) || error("Returned payload extraction differs")
        strict=score.crc_valid && score.syndrome==0 && score.known_bits_valid
        selected_round=only(r for r in actual.raw_result.rounds if r.round==actual.raw_result.selected_round)
        strict==selected_round.strict || error("Independent native acceptance differs")
        r=Dict{String,Any}("status"=>"complete","attempt_id"=>ATTEMPT,"rate"=>"1/2","receiver"=>"IRIS-BP",
            "case_id"=>id,"population_case_index"=>selected.indices[id],"source_commit"=>commit,
            "run_sha256"=>run_hash,"input_sha256"=>before,"input_identity"=>fixture.identity,
            "reference_identity"=>reference.cases[id],"reference_sha256"=>reference.digest,
            "canonical_five_hashes_agree"=>true,"corrected_hash_is_receiver_frontend_specific"=>true,
            "configuration"=>config,"origin"=>"new_frozen_iris_solve","state_path"=>relpath(state_path,output),
            "state_sha256"=>digest,"state_bytes"=>filesize(state_path),"word_sha256"=>bits_sha(actual.word),
            "decoded_payload_sha256"=>bits_sha(actual.payload),"state_persisted_before_payload_scoring"=>true,
            "state_lossless_readback_verified"=>true,"numerical_status"=>"passed",
            "decoder_calls"=>actual.raw_result.decoder_calls,"iterations_run"=>actual.raw_result.decoder_iterations,
            "feedback_updates"=>length(actual.raw_result.rounds)-1,"selected_round"=>actual.raw_result.selected_round,
            "strict_accepted"=>strict,"false_accept"=>strict && score.payload_errors>0,"completed_utc"=>utc(),
            "frontend_and_setup_seconds"=>timed.time+config_timed.time,"decode_seconds"=>actual.decode_seconds,
            "complete_decode_seconds"=>timed.time+config_timed.time+actual.decode_seconds,
            "complete_allocated_bytes"=>timed.bytes+config_timed.bytes+actual.allocated_bytes,
            "complete_gc_seconds"=>timed.gctime+config_timed.gctime+actual.gc_seconds,
            "timing_eligible"=>!gate_case,"first_case_native_gate"=>gate_case)
        for key in keys(score);r[string(key)]=getproperty(score,key);end
        receipt_sha=write_toml(joinpath(output,"cases",id*".toml"),r)
        write_toml(joinpath(output,"case_completion",id*".toml"),Dict("case_id"=>id,
            "population_case_index"=>selected.indices[id],"run_sha256"=>run_hash,
            "receipt_sha256"=>receipt_sha,"state_sha256"=>digest,"completed_utc"=>utc()))
        records[id]=r;new_cases+=1
        progress(output,h,commit,selected,length(records),id,"running";new_cases)
        println("IRIS-BP h$h $(length(records))/$(length(selected.ids)) $id errors=$(score.payload_errors) calls=$(actual.raw_result.decoder_calls)")
        flush(stdout)
        fixture=nothing;context=nothing;actual=nothing;state=nothing;GC.gc(true)
    end
    check_source_commit(commit);check_sources(run["sources"],output)
    length(records)==length(selected.ids) || error("Incomplete selection")
    summary=Dict("status"=>"complete","attempt_id"=>ATTEMPT,"rate"=>"1/2","hydrophone"=>h,
        "source_commit"=>commit,"run_sha256"=>run_hash,"completed_cases"=>length(records),
        "totals"=>totals(records),"completed_utc"=>utc(),
        "case_receipt_sha256"=>Dict(id=>sha_file(joinpath(output,"cases",id*".toml")) for id in selected.ids))
    merge!(summary,selection_metadata(selected;complete=true))
    summary_hash=write_toml(joinpath(output,"summary.toml"),summary)
    done=Dict("status"=>"complete","attempt_id"=>ATTEMPT,"rate"=>"1/2","hydrophone"=>h,
        "source_commit"=>commit,"run_sha256"=>run_hash,"summary_sha256"=>summary_hash,
        "completed_cases"=>length(records),"completed_utc"=>utc())
    merge!(done,selection_metadata(selected;complete=true));write_toml(complete_path,done)
    progress(output,h,commit,selected,length(records),"","complete";new_cases)
end

function main(args)
    options=arguments(args)
    haskey(options,"self-test") && return Base.include(@__MODULE__,joinpath(DIRECTORY,"iris_campaign_test.jl"))
    output=options["output"];mkpath(output)
    lock_path=joinpath(output,"worker.lock")
    ispath(lock_path) && error("Worker lock exists; inspect owner/process before recovery: $lock_path")
    mkdir(lock_path)
    write_toml(joinpath(lock_path,"owner.toml"),Dict("pid"=>getpid(),"hostname"=>gethostname(),"started_utc"=>utc()))
    try
        isfile(joinpath(output,"failure.toml")) && error("Prior failure preserved; explicit recovery required")
        python=get(ENV,"DARIA_PYTHON","python3.11")
        Base.run(source_check_command(python))
        runtime=F.load_runtime()
        Base.invokelatest(campaign,options,runtime)
    catch exception
        path=joinpath(output,"failure.toml")
        isfile(path) || write_toml(path,Dict("status"=>"failed","attempt_id"=>ATTEMPT,"failed_utc"=>utc(),
            "source_commit"=>options["source-commit"],"error"=>sprint(showerror,exception),
            "preserved_without_retry"=>true,"hydrophone"=>parse(Int,options["hydrophone"])))
        rethrow()
    finally
        owner=joinpath(lock_path,"owner.toml")
        isfile(owner) && rm(owner)
        isdir(lock_path) && isempty(readdir(lock_path)) && rm(lock_path)
    end
end

end
if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    IRISCampaign.main(ARGS)
end
