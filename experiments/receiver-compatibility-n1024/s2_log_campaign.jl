module S2LogCampaign

using Dates, SHA, TOML, Serialization, LinearAlgebra, Sockets, Test
include("fixtures.jl")
include("daria_adapter.jl")
include("log_error_tuned_backend.jl")
const F = CompatibleN1024Fixtures
const CD = CompatibleDARIA
const LG = LogErrorTunedBackend
const DIRECTORY = @__DIR__
const ROOT = normpath(joinpath(DIRECTORY, "..", ".."))
const ATTEMPT = "DARIA-S2LOG-FULLCURVES-20261211-001"
const ATTEMPT_R12 = "DARIA-S2LOG-R12-FULLCURVES-20261212-001"
const TOTAL = 9024
const CARD = joinpath(DIRECTORY, "s2_log_campaign_card.toml")
const CARD_R12 = joinpath(DIRECTORY, "s2_log_rate12_campaign_card.toml")
const GIT = get(ENV, "DARIA_GIT", "git")
const GIT_ROOT = get(ENV, "DARIA_GIT_ROOT", ROOT)
const ORIGINAL_PINS = Dict(
    "run.toml" => "f4db68294bdb823eaabfc4b715d4349524dde066cb36df345c6668b36a3f4929",
    "summary.toml" => "5e22b98f339006ec461439d084071922bf9f84dc8e5e773b06523840b507823b",
    "independent_postrun_audit.toml" => "9b5b135771ca1b06c671595ddd446b77c184415c193a34b5606f53541df70f88")
sha_file(path) = bytes2hex(open(sha256, path))
word_sha(word) = bytes2hex(sha256(UInt8.(word)))
utc() = string(now(UTC))
source_check_command(python="python3.11") =
    Cmd(Cmd([python,joinpath(DIRECTORY,"prepare_sources.py"),"--check"]);dir=DIRECTORY)

portable(x::Union{Number,Symbol,AbstractString,Nothing}) = x
portable(x::AbstractArray{<:Number}) = copy(x)
portable(x::AbstractArray) = map(portable, x)
portable(x::NamedTuple) = (; (k => portable(getproperty(x, k)) for k in keys(x))...)
portable(x::Tuple) = map(portable, x)
portable(x::AbstractDict) = Dict(k => portable(v) for (k, v) in x)
portable(x) = Dict("type" => string(typeof(x)), "fields" =>
    Dict(string(k) => portable(getfield(x, k)) for k in fieldnames(typeof(x))))
fields(x) = x isa AbstractDict && Set(keys(x)) == Set(("type", "fields")) ? x["fields"] : x
field(x, k::Symbol) = fields(x) isa AbstractDict ? fields(x)[String(k)] : getproperty(x, k)

function scientific_equal(a, b)
    a, b = fields(a), fields(b)
    if a isa AbstractDict && b isa AbstractDict
        Set(keys(a)) == Set(keys(b)) && all(k -> scientific_equal(a[k], b[k]), keys(a))
    elseif a isa NamedTuple && b isa NamedTuple
        keys(a) == keys(b) && all(k -> scientific_equal(a[k], b[k]), keys(a))
    elseif a isa AbstractArray && b isa AbstractArray
        size(a) == size(b) || return false
        eltype(a) <: Number && eltype(b) <: Number && return eltype(a) === eltype(b) && isequal(a, b)
        all(i -> scientific_equal(a[i], b[i]), eachindex(a, b))
    elseif a isa Tuple && b isa Tuple
        length(a) == length(b) && all(i -> scientific_equal(a[i], b[i]), eachindex(a))
    elseif a isa Number && b isa Number
        typeof(a) === typeof(b) && isequal(a, b)
    else
        isequal(a, b)
    end
end

function write_toml(path, value; replace=false)
    !replace && ispath(path) && error("Refusing to overwrite $path")
    ispath(path * ".tmp") && error("Incomplete temporary artifact retained: $path.tmp")
    mkpath(dirname(path))
    open(path * ".tmp", "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
    end
    mv(path * ".tmp", path; force=replace)
    sha_file(path)
end

function write_state(path, value)
    ispath(path) && error("Refusing to overwrite state $path")
    ispath(path * ".tmp") && error("Incomplete state retained: $path.tmp")
    mkpath(dirname(path))
    open(path * ".tmp", "w") do io
        serialize(io, value)
        flush(io)
    end
    mv(path * ".tmp", path; force=false)
    sha_file(path)
end

function case_spec(id)
    m = match(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h([1-3])-f([0-9]{2})$", id)
    m === nothing && error("Invalid canonical case ID: $id")
    (; id, pilot=m[1], snr=parse(Int, m[2]), capture=parse(Int, m[3]),
       hydrophone=parse(Int, m[4]), frame=parse(Int, m[5]))
end
case_id(p, c, h, s, f) = "$p-snr$(lpad(s,2,'0'))-red$c-h$h-f$(lpad(f,2,'0'))"
function population(h)
    h in 1:3 || error("Hydrophone must be 1,2,3")
    [case_id(p, c, h, s, f) for p in ("p025", "p05", "p15")
        for c in 1:4 for s in 0:2:30 for f in 1:47]
end

function selection(h, case_start::Int=1, case_end::Int=TOTAL)
    1 <= case_start <= case_end <= TOTAL || error("Case range must satisfy 1 <= case-start <= case-end <= 9024")
    canonical = population(h)
    ids = canonical[case_start:case_end]
    metadata = Dict{String,Any}("case_start"=>case_start, "case_end"=>case_end,
        "population_total_cases"=>TOTAL, "total_cases"=>length(ids),
        "canonical_population_sha256"=>bytes2hex(sha256(join(canonical, "\n") * "\n")),
        "scope"=>(case_start==1 && case_end==TOTAL ? "population" : "case_range"))
    indices = Dict(id=>index for (index,id) in enumerate(canonical) if case_start <= index <= case_end)
    (; ids, metadata, indices)
end

function selection_metadata(selected; complete=false)
    merge(selected.metadata, Dict("population_complete"=>complete && selected.metadata["scope"]=="population"))
end

function check_selection(document, selected)
    all(get(document,key,nothing)==value for (key,value) in selected.metadata) || error("Case range registration changed")
    true
end

function anchor_case(h, ids)
    id = h==1 ? "p15-snr18-red1-h1-f01" : h==2 ? "p15-snr30-red1-h2-f01" : "p15-snr00-red1-h3-f01"
    id in ids || error("Reference anchor lies outside the registered case range")
    id
end

function arguments(args)
    args == ["--self-test"] && return Dict("self-test" => "true")
    d = Dict("hydrophone" => "", "output" => "", "source-commit" => "",
        "rate" => "1/4",
        "max-new-cases" => "0", "reference-root" => get(ENV, "DARIA_S2LOG_REFERENCE_ROOT", ""),
        "case-start" => "1", "case-end" => string(TOTAL))
    iseven(length(args)) || error("Options require --name value pairs")
    for i in 1:2:length(args)
        startswith(args[i], "--") || error("Expected --option")
        key = args[i][3:end]
        haskey(d, key) || error("Unknown option $key")
        d[key] = args[i+1]
    end
    parse(Int, d["hydrophone"]) in 1:3 || error("Hydrophone must be 1,2,3")
    d["rate"] in ("1/4", "1/2") || error("Code rate must be 1/4 or 1/2")
    isabspath(d["output"]) || error("Output must be absolute")
    occursin(r"^[0-9a-f]{40}$", d["source-commit"]) || error("Exact source commit required")
    parse(Int, d["max-new-cases"]) >= 0 || error("Negative case limit")
    selection(parse(Int,d["hydrophone"]),parse(Int,d["case-start"]),parse(Int,d["case-end"]))
    d
end

function validate_config(config)
    config["formula"] == "2log1p(E/2)" && config["weight_formula"] == "2/(2+E)" || error("Loss changed")
    config["iterations"] == 50 && !config["early_stop_on_accepted"] || error("Schedule changed")
    config["channel_kkt_tolerance"] == config["nonincrease_tolerance"] == 1e-10 || error("Gates changed")
    expected = Dict("beta"=>0.8,"rho"=>3.0,"channel_anchor_weight"=>4.0,
        "channel_smoothness_weight"=>0.2,"expected_variance_weight"=>1.0)
    isequal(config["coordinate"], expected) || error("Coordinate configuration changed")
    true
end

function validate_raw(raw)
    field(raw, :numerical_status) == :passed || error("Native numerical failure")
    state, trace = field(raw, :state), field(raw, :trace)
    field(state, :steps) == field(trace, :iterations_run) == field(trace, :update_attempts) == 50 || error("Work count changed")
    updates = field(trace, :updates)
    length(updates) == 50 || error("Incomplete trace")
    for update in updates
        all(k -> field(update, k), (:completed, :channel_ran, :consensus_ran,
            :bit_monotonicity_passed, :channel_monotonicity_passed, :stationarity_passed)) || error("Native update gate failed")
        field(update, :numerical_status) == :passed || error("Native update failed")
    end
    for k in (:C, :b, :x)
        all(isfinite, field(state, k)) || error("Nonfinite state")
    end
    all(v -> 0.0 <= v <= 1.0, field(state, :b)) || error("Soft values outside box")
    parity = field(state, :parity)
    all(k -> all(isfinite, field(parity, k)), (:q, :z, :dual)) || error("Nonfinite parity state")
    field(raw, :known_bits_valid) || error("Known bits violated")
    field(raw, :termination_reason) == :iteration_budget_exhausted || error("Early exit changed")
    true
end

function snapshot(paths, output)
    mkpath(joinpath(output, "source_snapshot"))
    records = Dict{String,Any}()
    for label in sort!(collect(keys(paths)))
        path = realpath(paths[label]); digest = sha_file(path)
        relative = joinpath("source_snapshot", digest)
        destination = joinpath(output, relative)
        isfile(destination) || cp(path, destination; force=false)
        sha_file(destination) == digest || error("Corrupt source snapshot")
        records[label] = Dict("path"=>path,"sha256"=>digest,"snapshot"=>relative)
    end
    records
end

function check_sources(records, output)
    for (label, entry) in records
        sha_file(entry["path"]) == entry["sha256"] || error("Live source changed: $label")
        sha_file(joinpath(output, entry["snapshot"])) == entry["sha256"] || error("Frozen source changed: $label")
    end
    true
end

function source_paths(runtime, h)
    paths = Dict{String,String}()
    own = ("s2_log_campaign.jl", "s2_log_campaign_card.toml", "s2_log_rate12_campaign_card.toml", "s2_log_h3_tail_card.toml", "s2_log_controller.py",
        "independent_s2_log_tail_audit.jl",
        "test_s2_log_controller.py", "fixtures.jl", "runtime_compatibility.jl", "daria_adapter.jl",
        "speed_s6_owned.jl", "run_julia.sh", "Project.toml", "Manifest.toml", "prepare_sources.py",
        "log_error_backend.jl", "log_error_test.jl", "log_error_card.toml",
        "log_error_tuned_backend.jl", "log_error_tuned_test.jl", "log_error_tuned_card.toml",
        "results/paper-speed-007/plan.toml")
    for name in own
        paths["runner/"*name] = joinpath(DIRECTORY, name)
    end
    if h == 2
        paths["runner/s2_log_h2_tail_card.toml"] = joinpath(DIRECTORY, "s2_log_h2_tail_card.toml")
    end
    for (name, _) in LG.DariaSpeedBackend.source_inventory()
        paths[name] = joinpath(ROOT, name)
    end
    for (directory, _, files) in walkdir(joinpath(DIRECTORY, "sources"))
        for name in files
            path = joinpath(directory, name)
            paths["prepared/"*relpath(path, joinpath(DIRECTORY, "sources"))] = path
        end
    end
    for (label, directory) in (("effective-runtime", runtime.runtime),
        ("effective-sonique", runtime.record["paths"]["frozen_sonique"]))
        for (folder, _, files) in walkdir(directory)
            for name in files
                path = joinpath(folder, name)
                paths[label*"/"*relpath(path, directory)] = path
            end
        end
    end
    for (label, scaffold) in (("runtime-scaffold", runtime.scaffold),
        ("reference-scaffold", F.reference_scaffold(runtime, h)))
        campaign = joinpath(scaffold, "campaign.toml")
        record = TOML.parsefile(campaign)
        paths[label*"/campaign"] = campaign
        paths[label*"/reference"] = joinpath(scaffold, record["paths"]["reference_index"])
        if haskey(record["paths"],"source_lock")
            paths[label*"/source_lock"] = joinpath(scaffold,record["paths"]["source_lock"])
        end
        for name in ("source_lock.toml", "source-lock.toml")
            isfile(joinpath(scaffold, name)) && (paths[label*"/"*name] = joinpath(scaffold, name))
        end
    end
    paths
end

function reference_records(root, h)
    isempty(root) && return nothing
    root = realpath(root)
    for (name, digest) in ORIGINAL_PINS
        sha_file(joinpath(root, name)) == digest || error("Original log $name changed")
    end
    summary = TOML.parsefile(joinpath(root, "summary.toml"))
    records = Dict{String,Any}()
    for pair in summary["paired_case_differences"]
        id = pair["case_id"]
        case_spec(id).hydrophone == h || continue
        receipt_path = joinpath(root, "cases", id*".toml")
        receipt = TOML.parsefile(receipt_path)
        score = pair["log"]
        state_path = joinpath(root, receipt["candidate"]["state_path"])
        sha_file(state_path) == receipt["candidate"]["state_sha256"] == score["state_sha256"] || error("Original state changed")
        saved = open(deserialize, state_path)
        saved.case_id == id && saved.input_sha256 == receipt["input_sha256"] || error("Original binding changed")
        scientific_equal(saved.configuration, receipt["candidate_configuration"]) || error("Original config changed")
        validate_config(saved.configuration); validate_raw(saved.raw)
        word_sha(field(saved.raw, :word)) == score["word_sha256"] == receipt["candidate"]["word_sha256"] || error("Original word changed")
        records[id] = (; receipt, score, saved, receipt_path, state_path,
            receipt_sha256=sha_file(receipt_path), state_sha256=sha_file(state_path))
    end
    length(records) == 12 || error("Expected twelve authenticated original log cases for this hydrophone")
    (; root, records)
end

function prepare_context(fixture, cache)
    ctx = F.decoder_context(fixture; cache, iterations=50)
    base = CD.load_variant!(:speed_s2, ctx; optimized=false)
    prepared = LG.prepare!(base)
    plan = CD.prepare_plan(ctx, true)
    config = LG.make_config(prepared, CD.temporal_config(ctx))
    record = LG.configuration_record(config)
    validate_config(record)
    (; fixture, ctx, prepared, plan, config, record)
end

function materialize(runtime, id, cache, rate="1/4")
    spec = case_spec(id)
    fixture = F.authenticated_fixture(runtime; rate, pilot=spec.pilot, hydrophone=spec.hydrophone,
        capture=spec.capture, snr_db=spec.snr, frame=spec.frame)
    prepare_context(fixture,cache)
end

function solve_case(context)
    c = context
    Base.invokelatest(LG.solve, c.prepared, c.ctx.problem, c.ctx.problem.C0, c.ctx.initial_b;
        owned=true, plan=c.plan, config=c.config, iterations=50, early_stop_on_accepted=false,
        accept_word=c.ctx.accept_word, channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10)
end

function progress(output, h, commit, count, id, status, selected; new_cases=0, imported_cases=0,
                  attempt=ATTEMPT, rate="1/4")
    0 <= count <= length(selected.ids) || error("Progress exceeds the registered case range")
    isempty(id) || id in selected.ids || error("Progress case lies outside the registered case range")
    status=="complete" && count!=length(selected.ids) && error("Incomplete case range cannot be marked complete")
    record = Dict("attempt_id"=>attempt,"rate"=>rate,
        "hydrophone"=>h,"source_commit"=>commit,"completed_cases"=>count,
        "current_case"=>id,"status"=>status,"updated_utc"=>utc(),
        "new_cases_this_execution"=>new_cases,"imported_cases"=>imported_cases)
    merge!(record,selection_metadata(selected; complete=status=="complete"))
    write_toml(joinpath(output, "progress.toml"), record; replace=true)
end

function resume_records(output, selected, commit, run_hash)
    records = Dict{String,Any}()
    folder = joinpath(output, "cases")
    isdir(folder) || return records
    allowed = Set(selected.ids)
    for name in readdir(folder)
        endswith(name, ".toml") || error("Incomplete or foreign case artifact: $name")
        r = TOML.parsefile(joinpath(folder, name)); id = r["case_id"]
        id in allowed && name == id*".toml" || error("Foreign case receipt")
        r["population_case_index"]==selected.indices[id] || error("Completed canonical case index changed")
        marker_path = joinpath(output,"case_completion",id*".toml")
        isfile(marker_path) || error("Incomplete case completion marker: $id")
        marker = TOML.parsefile(marker_path)
        marker["case_id"]==id && marker["run_sha256"]==run_hash &&
            marker["population_case_index"]==selected.indices[id] &&
            marker["receipt_sha256"]==sha_file(joinpath(folder,name)) &&
            marker["state_sha256"]==r["state_sha256"] || error("Completed receipt/state marker changed")
        r["status"] == "complete" && r["source_commit"] == commit && r["run_sha256"] == run_hash || error("Foreign/incomplete case")
        r["state_persisted_before_payload_scoring"] && r["numerical_status"] == "passed" && r["iterations_run"] == 50 || error("Case gate missing")
        path = joinpath(output, r["state_path"])
        sha_file(path) == r["state_sha256"] || error("Completed state hash changed")
        saved = open(deserialize, path)
        saved.case_id == id && saved.source_commit == commit && saved.run_sha256 == run_hash || error("State binding changed")
        saved.population_case_index==selected.indices[id] || error("Saved canonical case index changed")
        saved.input_sha256 == r["input_sha256"] && word_sha(field(saved.raw, :word)) == r["word_sha256"] || error("Completed input/word changed")
        scientific_equal(saved.configuration,r["configuration"]) || error("Completed configuration changed")
        validate_config(saved.configuration); validate_raw(saved.raw)
        records[id] = r
    end
    records
end

function totals(records)
    rows = collect(values(records))
    Dict("cases"=>length(rows),"payload_errors"=>sum(r["payload_errors"] for r in rows; init=0),
        "payload_bits"=>sum(r["payload_bits"] for r in rows; init=0),
        "strict_successes"=>count(r->r["strict_accepted"], rows),
        "false_accepts"=>count(r->r["false_accept"], rows),
        "exact_payloads"=>count(r->r["payload_errors"]==0, rows))
end

function campaign(options, runtime)
    h = parse(Int, options["hydrophone"]); output = options["output"]
    commit = options["source-commit"]; limit = parse(Int, options["max-new-cases"])
    rate = options["rate"]
    attempt = rate == "1/2" ? ATTEMPT_R12 : ATTEMPT
    card_path = rate == "1/2" ? CARD_R12 : CARD
    readchomp(`$GIT -C $GIT_ROOT rev-parse HEAD`) == commit || error("Source HEAD changed")
    success(`$GIT -C $GIT_ROOT diff --quiet $commit --`) || error("Tracked source differs from commit")
    Threads.nthreads() == BLAS.get_num_threads() == 1 || error("Numerical thread count changed")
    card = TOML.parsefile(card_path)
    card["attempt_id"] == attempt && card["registered_before_campaign_implementation_and_launch"] || error("Registration missing")
    selected = selection(h,parse(Int,options["case-start"]),parse(Int,options["case-end"]))
    ids = selected.ids
    selected_total = length(ids)
    reference = rate == "1/2" ? (isempty(options["reference-root"]) ? nothing :
        error("No authenticated rate-1/2 reference root is registered")) : reference_records(options["reference-root"], h)
    reference === nothing || anchor_case(h,ids)
    ref_binding = reference === nothing ? Dict{String,Any}() : Dict(
        "root"=>reference.root, "pins"=>copy(ORIGINAL_PINS),
        "cases"=>Dict(id=>Dict("receipt_sha256"=>r.receipt_sha256,"state_sha256"=>r.state_sha256)
            for (id,r) in reference.records if id in selected.ids))
    isfile(joinpath(output,"STOP")) && error("STOP is present; no worker run")
    isfile(joinpath(output,"failure.toml")) && error("Failed execution is preserved; do not reopen it silently")
    mkpath(output)
    run_path = joinpath(output, "run.toml")
    if isfile(run_path)
        run = TOML.parsefile(run_path)
        run["attempt_id"] == attempt && run["rate"] == rate && run["source_commit"] == commit && run["hydrophone"] == h &&
            run["case_ids"] == ids && isequal(run["reference"], ref_binding) || error("Run registration changed")
        check_selection(run,selected)
        !run["population_complete"] || error("Registered run cannot claim population completion")
        check_sources(run["sources"], output)
    else
        isdir(joinpath(output,"cases")) && !isempty(readdir(joinpath(output,"cases"))) && error("Unregistered existing cases")
        paths = source_paths(runtime, h)
        if reference !== nothing
            for name in keys(ORIGINAL_PINS)
                paths["reference/"*name] = joinpath(reference.root,name)
            end
            for (id,r) in reference.records
                id in selected.ids || continue
                paths["reference/receipt/"*id] = r.receipt_path
                paths["reference/state/"*id] = r.state_path
            end
        end
        run = Dict("schema_version"=>1,"attempt_id"=>attempt,"rate"=>rate,"status"=>"registered",
            "source_commit"=>commit,"hydrophone"=>h,"hostname"=>gethostname(),
            "created_utc"=>utc(),"case_ids"=>ids,
            "card_sha256"=>sha_file(card_path),"reference"=>ref_binding,
            "julia_version"=>string(VERSION),"numerical_threads"=>1,
            "iterations"=>50,"early_stop_on_accepted"=>false,
            "sources"=>snapshot(paths, output),
            "timing_boundary"=>"Per-case decoder frontend+plan/prior/backend preparation (including preparation guards)+fresh setup+50 updates; waveform replay/authentication, runtime loading, group source-snapshot checks, state persistence and scoring excluded. First live validation includes JIT outside population timing; subsequent cases may still compile additional paths. No paired speed ranking.",
            "classification"=>"Fixed frozen s2-log population evaluation, not a new method or tuning sweep",
            "code_rate"=>rate)
        merge!(run,selection_metadata(selected))
        write_toml(run_path, run)
    end
    run_hash = sha_file(run_path)
    records = resume_records(output, selected, commit, run_hash)
    imported = count(r->r["origin"]=="authenticated_original_log_import", values(records))
    completion_path=joinpath(output,"completion.toml")
    if isfile(completion_path)
        done=TOML.parsefile(completion_path)
        done["status"]=="complete" && done["hydrophone"]==h && done["source_commit"]==commit &&
            done["run_sha256"]==run_hash && done["completed_cases"]==done["total_cases"]==length(records)==selected_total || error("Invalid existing completion")
        check_selection(done,selected)
        done["population_complete"]==(selected.metadata["scope"]=="population") || error("Population completion scope changed")
        summary_path=joinpath(output,"summary.toml")
        sha_file(summary_path)==done["summary_sha256"] || error("Completed summary hash changed")
        summary=TOML.parsefile(summary_path)
        check_selection(summary,selected)
        summary["population_complete"]==done["population_complete"] || error("Summary completion scope changed")
        summary["totals"]==totals(records) || error("Completed summary totals changed")
        for id in ids
            summary["case_receipt_sha256"][id]==sha_file(joinpath(output,"cases",id*".toml")) || error("Completed receipt changed")
        end
        progress(output,h,commit,selected_total,"","complete",selected; imported_cases=imported,attempt,rate)
        return
    end
    cache = Dict{Symbol,Any}()
    # Load the immutable native/derived modules outside per-case timing.
    LG.prepare!(CD.load_variant!(:speed_s2,runtime;optimized=false))
    anchor_path = joinpath(output,"anchor.toml")
    if reference !== nothing && !isfile(anchor_path)
        anchor_id = anchor_case(h,ids)
        progress(output,h,commit,length(records),anchor_id,"validating_anchor",selected; imported_cases=imported,attempt,rate)
        context = materialize(runtime,anchor_id,cache,rate); old = reference.records[anchor_id]
        before = F.input_digest(context.ctx)
        before == old.receipt["input_sha256"] && isequal(context.fixture.identity,old.receipt["input_identity"]) || error("Anchor input changed")
        scientific_equal(context.record,old.saved.configuration) || error("Anchor config changed")
        raw = solve_case(context)
        path = joinpath(output,"validation","anchor.jls")
        digest = write_state(path,(; case_id=anchor_id,source_commit=commit,run_sha256=run_hash,
            input_sha256=before,configuration=context.record,raw=portable(raw)))
        validate_raw(raw)
        scientific_equal(portable(raw),old.saved.raw) || error("Full scientific anchor state/trace changed")
        F.input_digest(context.ctx)==before || error("Anchor mutated input")
        write_toml(anchor_path,Dict("status"=>"passed","case_id"=>anchor_id,
            "run_sha256"=>run_hash,"state_path"=>relpath(path,output),"state_sha256"=>digest,
            "reference_state_sha256"=>old.state_sha256,"full_scientific_raw_equal"=>true,
            "outside_population_timing"=>true,"payload_scoring_calls"=>0))
        empty!(runtime.captures); empty!(runtime.contexts); empty!(cache); GC.gc(true)
    elseif reference !== nothing
        anchor = TOML.parsefile(anchor_path)
        anchor["status"]=="passed" && anchor["run_sha256"]==run_hash &&
            anchor["case_id"]==anchor_case(h,ids) &&
            sha_file(joinpath(output,anchor["state_path"]))==anchor["state_sha256"] || error("Anchor receipt changed")
    end
    new_cases = 0; previous_group = nothing
    for id in ids
        haskey(records,id) && continue
        if isfile(joinpath(output,"STOP")) || (limit>0 && new_cases>=limit)
            progress(output,h,commit,length(records),id,"paused",selected; new_cases,imported_cases=imported,attempt,rate)
            return
        end
        spec = case_spec(id); group = (spec.pilot,spec.capture)
        if group != previous_group
            check_sources(run["sources"],output)
            empty!(runtime.captures); empty!(runtime.contexts); empty!(cache)
            GC.gc(true); previous_group = group
        end
        disk = split(readchomp(`df -Pk $output`),'\n')
        parse(Int,split(last(disk))[4])*1024 >= 10*1024^3 || error("Less than10GiB disk safety reserve")
        progress(output,h,commit,length(records),id,"running",selected; new_cases,imported_cases=imported,attempt,rate)
        fixture=F.authenticated_fixture(runtime;rate,pilot=spec.pilot,hydrophone=h,
            capture=spec.capture,snr_db=spec.snr,frame=spec.frame)
        context_timed = @timed prepare_context(fixture,cache)
        context = context_timed.value; before = F.input_digest(context.ctx)
        old = reference===nothing ? nothing : get(reference.records,id,nothing)
        origin = old===nothing ? "new_frozen_s2log_solve" : "authenticated_original_log_import"
        if old===nothing
            GC.gc(true)
            solved = @timed solve_case(context)
            raw = portable(solved.value)
            seconds,bytes,gc = solved.time,solved.bytes,solved.gctime
        else
            before==old.receipt["input_sha256"] && isequal(context.fixture.identity,old.receipt["input_identity"]) || error("Import input changed")
            scientific_equal(context.record,old.saved.configuration) || error("Import config changed")
            raw = old.saved.raw
            seconds,bytes,gc = 0.0,0,0.0
        end
        state_path = joinpath(output,"states",id*".jls")
        digest = write_state(state_path,(; schema_version=1,attempt_id=attempt,rate,case_id=id,
            population_case_index=selected.indices[id],
            source_commit=commit,run_sha256=run_hash,input_sha256=before,
            configuration=context.record,input_identity=copy(context.fixture.identity),
            initial_C0=copy(context.ctx.problem.C0),initial_b0=copy(context.ctx.initial_b),
            derived_sources=portable(context.prepared.transformed_sources),raw))
        validate_raw(raw)
        F.input_digest(context.ctx)==before || error("Immutable receiver inputs mutated")
        LG.configuration_record(context.config)==context.record || error("Prior/config mutated")
        score = F.score_word(context.fixture,context.ctx,field(raw,:word))
        if old!==nothing
            for key in (:payload_errors,:payload_bits,:syndrome,:crc_valid,:known_bits_valid)
                getproperty(score,key)==old.score[String(key)] || error("Imported score changed")
            end
        end
        strict = score.crc_valid && score.syndrome==0 && score.known_bits_valid
        r = Dict{String,Any}("status"=>"complete","attempt_id"=>attempt,"rate"=>rate,"case_id"=>id,
            "population_case_index"=>selected.indices[id],
            "source_commit"=>commit,"run_sha256"=>run_hash,"input_sha256"=>before,
            "configuration"=>context.record,"input_identity"=>context.fixture.identity,
            "origin"=>origin,"state_path"=>relpath(state_path,output),"state_sha256"=>digest,
            "word_sha256"=>word_sha(field(raw,:word)),"state_persisted_before_payload_scoring"=>true,
            "numerical_status"=>"passed","iterations_run"=>50,"strict_accepted"=>strict,
            "false_accept"=>strict && score.payload_errors>0,"completed_utc"=>utc(),
            "frontend_and_setup_seconds"=>context_timed.time,"solve_seconds"=>seconds,
            "complete_decode_seconds"=>old===nothing ? context_timed.time+seconds : 0.0,
            "complete_allocated_bytes"=>old===nothing ? context_timed.bytes+bytes : 0,
            "complete_gc_seconds"=>old===nothing ? context_timed.gctime+gc : 0.0,
            "timing_eligible"=>old===nothing,"import_reconstruction_seconds"=>old===nothing ? 0.0 : context_timed.time)
        if old===nothing
            for (name,key) in ((:compile_time,"reported_compile_seconds"),(:recompile_time,"reported_recompile_seconds"))
                hasproperty(context_timed,name) && hasproperty(solved,name) &&
                    (r[key]=getproperty(context_timed,name)+getproperty(solved,name))
            end
        end
        for key in keys(score)
            r[String(key)] = getproperty(score,key)
        end
        old===nothing || (r["original_receipt_sha256"]=old.receipt_sha256; r["original_state_sha256"]=old.state_sha256)
        receipt_sha = write_toml(joinpath(output,"cases",id*".toml"),r)
        write_toml(joinpath(output,"case_completion",id*".toml"),Dict(
            "case_id"=>id,"population_case_index"=>selected.indices[id],
            "run_sha256"=>run_hash,"receipt_sha256"=>receipt_sha,
            "state_sha256"=>digest,"completed_utc"=>utc()))
        records[id] = r
        if old===nothing; new_cases+=1; else; imported+=1; end
            progress(output,h,commit,length(records),id,"running",selected; new_cases,imported_cases=imported,attempt,rate)
        println("S2LOG h$h $(length(records))/$selected_total $id population_case=$(selected.indices[id]) origin=$origin errors=$(score.payload_errors)"); flush(stdout)
        context = nothing; context_timed = nothing; raw = nothing; GC.gc(true)
    end
    check_sources(run["sources"],output)
    length(records)==selected_total || error("Incomplete registered case range")
    hashes = Dict(id=>sha_file(joinpath(output,"cases",id*".toml")) for id in ids)
    summary = Dict("status"=>"complete","attempt_id"=>attempt,"rate"=>rate,
        "source_commit"=>commit,"hydrophone"=>h,
        "completed_cases"=>selected_total,"run_sha256"=>run_hash,
        "totals"=>totals(records),"imported_cases"=>imported,
        "case_receipt_sha256"=>hashes,"completed_utc"=>utc())
    merge!(summary,selection_metadata(selected; complete=true))
    summary_hash = write_toml(joinpath(output,"summary.toml"),summary)
    completion = Dict("status"=>"complete", "attempt_id"=>attempt,"rate"=>rate,
        "source_commit"=>commit,"hydrophone"=>h,
        "completed_cases"=>selected_total,"run_sha256"=>run_hash,"summary_sha256"=>summary_hash,
        "completed_utc"=>utc())
    merge!(completion,selection_metadata(selected; complete=true))
    write_toml(joinpath(output,"completion.toml"),completion)
    progress(output,h,commit,selected_total,"","complete",selected; new_cases,imported_cases=imported,attempt,rate)
end

function self_test()
    @testset "s2-log full population harness" begin
        for h in 1:3
            ids=population(h)
            @test length(ids)==length(Set(ids))==TOTAL
            @test all(id->case_spec(id).hydrophone==h,ids)
            @test length(Set((case_spec(id).pilot,case_spec(id).capture,case_spec(id).snr) for id in ids))==192
            @test selection(h).ids==ids
            @test selection(h).metadata["total_cases"]==TOTAL
            @test selection(h).metadata["scope"]=="population"
        end
        tail=selection(3,6001,9024)
        @test tail.ids==population(3)[6001:9024]
        @test length(tail.ids)==length(Set(tail.ids))==3024
        @test first(tail.ids)=="p05-snr30-red4-h3-f32"
        @test tail.ids[16]=="p05-snr30-red4-h3-f47"
        @test tail.ids[17]=="p15-snr00-red1-h3-f01"
        @test last(tail.ids)=="p15-snr30-red4-h3-f47"
        @test tail.metadata["canonical_population_sha256"]=="a7186a94bb45a775e377fc863125764347b42accdd218ffb520d638b99dded21"
        @test bytes2hex(sha256(join(tail.ids,"\n")*"\n"))=="d5083e581825e8c048dae07b196a6ad628ceb949b335f35de109bcd6ebdbd944"
        @test tail.indices[first(tail.ids)]==6001 && tail.indices[last(tail.ids)]==9024
        @test !haskey(tail.indices,population(3)[6000])
        @test tail.metadata["population_total_cases"]==9024
        @test tail.metadata["total_cases"]==3024 && tail.metadata["scope"]=="case_range"
        @test !selection_metadata(tail;complete=true)["population_complete"]
        @test selection_metadata(selection(3);complete=true)["population_complete"]
        @test !selection_metadata(selection(3))["population_complete"]
        @test check_selection(selection_metadata(tail;complete=true),tail)
        @test_throws ErrorException check_selection(selection_metadata(selection(3)),tail)
        for (first_case,last_case) in ((0,9024),(1,9025),(6001,6000),(-1,1))
            @test_throws ErrorException selection(3,first_case,last_case)
        end
        @test anchor_case(3,tail.ids)==population(3)[6017]
        @test_throws ErrorException anchor_case(3,selection(3,1,6000).ids)
        h2tail=selection(2,6001,9024)
        @test length(h2tail.ids)==length(Set(h2tail.ids))==3024
        @test first(h2tail.ids)=="p05-snr30-red4-h2-f32"
        @test last(h2tail.ids)=="p15-snr30-red4-h2-f47"
        @test h2tail.metadata["canonical_population_sha256"]=="321068d382bb9e4cf73deb54d39bd770fb65a7f5e96d4055e1598c15dd2083d9"
        @test bytes2hex(sha256(join(h2tail.ids,"\n")*"\n"))=="78e7c8d98676d95b530fff06ba5b1e4cd8eb8ffa0313ca07e802d515637492fd"
        @test anchor_case(2,h2tail.ids)==population(2)[6722]
        @test !haskey(h2tail.indices,population(2)[6000])
        @test h2tail.indices[first(h2tail.ids)]==6001 && h2tail.indices[last(h2tail.ids)]==9024
        @test !selection_metadata(h2tail;complete=true)["population_complete"]
        h2card=TOML.parsefile(joinpath(DIRECTORY,"s2_log_h2_tail_card.toml"))
        @test h2card["case_start"]==6001 && h2card["case_end"]==9024 && h2card["hydrophone"]==2
        @test h2card["first_case_id"]==first(h2tail.ids) && h2card["last_case_id"]==last(h2tail.ids)
        @test h2card["canonical_population_sha256"]==h2tail.metadata["canonical_population_sha256"]
        @test h2card["selected_case_ids_sha256"]==bytes2hex(sha256(join(h2tail.ids,"\n")*"\n"))
        @test h2card["anchor_case_id"]==anchor_case(2,h2tail.ids) && h2card["anchor_population_case_index"]==6722
        valid_args=["--hydrophone","3","--output","/tmp/s2-log-generated-test","--source-commit",repeat("0",40)]
        defaults=arguments(valid_args)
        @test defaults["case-start"]=="1" && defaults["case-end"]=="9024"
        tail_args=arguments(vcat(valid_args,["--case-start","6001","--case-end","9024"]))
        @test selection(3,parse(Int,tail_args["case-start"]),parse(Int,tail_args["case-end"])).ids==tail.ids
        @test_throws ErrorException arguments(vcat(valid_args,["--case-start","6001","--case-end","6000"]))
        @test scientific_equal((;x=[0.0,1.0]),(;x=[0.0,1.0]))
        @test !scientific_equal((;x=[0.0]),(;x=[-0.0]))
        @test !scientific_equal([1.0],[1])
        @test scientific_equal(Dict("type"=>"old","fields"=>Dict("x"=>[1.0])),
            Dict("type"=>"new","fields"=>Dict("x"=>[1.0])))
        @test_throws ErrorException arguments(["--hydrophone","4"])
        @test_throws Exception arguments(["--output","relative"])
        @test source_check_command().dir==DIRECTORY
        @test source_check_command().exec==["python3.11",joinpath(DIRECTORY,"prepare_sources.py"),"--check"]
        mktempdir() do folder
            path=joinpath(folder,"test.toml")
            write_toml(path,Dict("status"=>"passed"))
            @test TOML.parsefile(path)["status"]=="passed"
            @test_throws ErrorException write_toml(path,Dict("status"=>"bad"))
            state=joinpath(folder,"state.jls")
            write_state(state,(;a=[1.0]))
            @test open(deserialize,state)==(;a=[1.0])
            @test_throws ErrorException write_state(state,(;a=[2.0]))
            original=joinpath(folder,repeat("a",150)*".jl")
            open(original,"w") do io; write(io,"source"); end
            records=snapshot(Dict("long"=>original),folder)
            @test length(basename(records["long"]["snapshot"]))==64
            @test check_sources(records,folder)
            @test totals(Dict{String,Any}())["cases"]==0
            progress(folder,3,repeat("0",40),3024,"","complete",tail)
            complete=TOML.parsefile(joinpath(folder,"progress.toml"))
            @test complete["total_cases"]==complete["completed_cases"]==3024
            @test complete["population_total_cases"]==9024 && !complete["population_complete"]
            @test check_selection(complete,tail)
            @test_throws ErrorException progress(folder,3,repeat("0",40),3025,"","running",tail)
            @test_throws ErrorException progress(folder,3,repeat("0",40),3023,"","complete",tail)
            @test_throws ErrorException progress(folder,3,repeat("0",40),0,population(3)[6000],"running",tail)
            mkpath(joinpath(folder,"cases"))
            write_toml(joinpath(folder,"cases",population(3)[6000]*".toml"),Dict("case_id"=>population(3)[6000]))
            @test_throws ErrorException resume_records(folder,tail,repeat("0",40),repeat("0",64))
        end
    end
end

function main(args)
    options=arguments(args)
    haskey(options,"self-test") && return self_test()
    output=options["output"]
    try
        # Authenticate every prepared native/runtime asset, including LDPC tools.
        python=get(ENV,"DARIA_PYTHON","python3.11")
        Base.run(source_check_command(python))
        runtime=F.load_runtime()
        Base.invokelatest(campaign,options,runtime)
    catch error
        mkpath(output)
        path=joinpath(output,"failure.toml")
        if !isfile(path)
            record=Dict("status"=>"failed","failed_utc"=>utc(),
                "source_commit"=>options["source-commit"],"hydrophone"=>parse(Int,options["hydrophone"]),
                "error"=>sprint(showerror,error),"preserved_without_retry"=>true)
            merge!(record,selection_metadata(selection(parse(Int,options["hydrophone"]),
                parse(Int,options["case-start"]),parse(Int,options["case-end"]))))
            write_toml(path,record)
        end
        rethrow()
    end
end

end
if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    S2LogCampaign.main(ARGS)
end
