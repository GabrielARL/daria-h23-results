module IndependentS2LogTailAudit

# Standalone readback only: no experiment modules, receiver, reconstruction,
# decoder, payload extraction or scoring function is loaded by this script.
using Dates, SHA, TOML, Serialization, SparseArrays, Test

const ATTEMPT = "DARIA-S2LOG-FULLCURVES-20261211-001"
sha_file(path) = bytes2hex(open(sha256, path))
word_sha(word) = bytes2hex(sha256(UInt8.(word)))
need(ok, message) = ok || error(message)

function tail_profile(h::Int=3)
    need(h in (2,3), "This preflight audit supports hydrophone 2 or 3")
    first = "p05-snr30-red4-h$h-f32"
    anchor = h == 2 ? "p15-snr30-red1-h2-f01" : "p15-snr00-red1-h3-f01"
    imports = h == 2 ? Set((anchor, "p15-snr00-red2-h2-f01", "p15-snr18-red3-h2-f01",
                           "p15-snr30-red4-h2-f01")) :
                       Set((anchor, "p15-snr00-red4-h3-f01", "p15-snr18-red2-h3-f01",
                           "p15-snr30-red3-h3-f01"))
    (; first, anchor, imports)
end

function population(h::Int=3)
    tail_profile(h)
    ["$p-snr$(lpad(s,2,'0'))-red$c-h$h-f$(lpad(f,2,'0'))"
     for p in ("p025", "p05", "p15") for c in 1:4 for s in 0:2:30 for f in 1:47]
end

unwrap(x) = x isa AbstractDict && Set(keys(x)) == Set(("type", "fields")) ? x["fields"] : x
function value(x, name::Symbol)
    x = unwrap(x)
    x isa AbstractDict ? x[String(name)] : getproperty(x, name)
end

function equal_science(a, b)
    a, b = unwrap(a), unwrap(b)
    if a isa AbstractDict && b isa AbstractDict
        Set(keys(a)) == Set(keys(b)) && all(k -> equal_science(a[k], b[k]), keys(a))
    elseif a isa NamedTuple && b isa NamedTuple
        keys(a) == keys(b) && all(k -> equal_science(a[k], b[k]), keys(a))
    elseif a isa AbstractArray && b isa AbstractArray
        size(a) == size(b) || return false
        if eltype(a) <: Number && eltype(b) <: Number
            return eltype(a) === eltype(b) && isequal(a, b)
        end
        all(i -> equal_science(a[i], b[i]), eachindex(a, b))
    elseif a isa Tuple && b isa Tuple
        length(a) == length(b) && all(i -> equal_science(a[i], b[i]), eachindex(a))
    elseif a isa Number && b isa Number
        typeof(a) === typeof(b) && isequal(a, b)
    else
        isequal(a, b)
    end
end

function safe_artifact(root, relative)
    isabspath(relative) && error("Absolute artifact path")
    path = realpath(joinpath(root, relative))
    suffix = relpath(path, realpath(root))
    need(first(splitpath(suffix)) != "..",
         "Artifact escapes registered root")
    need(isfile(path), "Artifact is not a file")
    path
end

function config_ok(config)
    need(config["formula"] == "2log1p(E/2)" && config["weight_formula"] == "2/(2+E)", "Loss changed")
    need(config["iterations"] == 50 && config["early_stop_on_accepted"] === false, "Schedule changed")
    need(config["channel_kkt_tolerance"] == config["nonincrease_tolerance"] == 1e-10, "Gates changed")
    expected = Dict("beta"=>.8, "rho"=>3., "channel_anchor_weight"=>4.,
                    "channel_smoothness_weight"=>.2, "expected_variance_weight"=>1.)
    need(isequal(config["coordinate"], expected), "Coordinate configuration changed")
    true
end

function raw_ok(raw)
    need(value(raw,:numerical_status) === :passed, "Raw numerical status failed")
    state, trace = value(raw,:state), value(raw,:trace)
    need(value(state,:steps) == value(trace,:iterations_run) == value(trace,:update_attempts) == 50,
         "Raw work count changed")
    updates = value(trace,:updates)
    need(length(updates) == 50, "Incomplete update history")
    for update in updates
        for key in (:completed, :channel_ran, :consensus_ran, :bit_monotonicity_passed,
                    :channel_monotonicity_passed, :stationarity_passed)
            need(value(update,key) === true, "Failed update certificate: $key")
        end
        need(value(update,:numerical_status) === :passed, "Failed update numerical status")
    end
    for key in (:C, :b, :x)
        need(all(isfinite,value(state,key)), "Nonfinite $key")
    end
    need(all(x -> 0 <= x <= 1, value(state,:b)), "Soft estimates outside box")
    for key in (:q,:z,:dual)
        need(all(isfinite,value(value(state,:parity),key)), "Nonfinite parity $key")
    end
    need(value(raw,:known_bits_valid) === true, "Known-bit gate failed")
    need(value(raw,:termination_reason) === :iteration_budget_exhausted, "Early termination changed")
    word = value(raw,:word)
    need(eltype(word) === Bool && length(word) == 10200, "Returned binary word geometry changed")
    true
end

function audit(root, commit, h::Int=3)
    profile = tail_profile(h)
    first_id, anchor_id, expected_imports = profile.first, profile.anchor, profile.imports
    need(isabspath(root), "Absolute execution root required")
    need(occursin(r"^[0-9a-f]{40}$",commit), "Full source commit required")
    need(!isfile(joinpath(root,"failure.toml")), "Execution has a failure receipt")
    need(!isfile(joinpath(root,"completion.toml")), "This gate is for the one-case preflight only")
    run_path = joinpath(root,"run.toml")
    run = TOML.parsefile(run_path); run_sha = sha_file(run_path)
    canonical = population(h); selected = canonical[6001:9024]
    need(run["attempt_id"] == ATTEMPT && run["source_commit"] == commit && run["hydrophone"] == h,
         "Foreign run identity")
    need(run["case_ids"] == selected && run["case_start"] == 6001 && run["case_end"] == 9024 &&
         run["total_cases"] == 3024 && run["population_total_cases"] == 9024 &&
         run["scope"] == "case_range" && run["population_complete"] === false,
         "Tail registration changed")
    need(run["canonical_population_sha256"] == bytes2hex(sha256(join(canonical,"\n")*"\n")),
         "Canonical population hash changed")
    need(run["iterations"] == 50 && run["early_stop_on_accepted"] === false && run["numerical_threads"] == 1,
         "Run numerical schedule changed")
    source_count = 0
    for (label,entry) in run["sources"]
        need(sha_file(entry["path"]) == entry["sha256"] &&
             sha_file(safe_artifact(root,entry["snapshot"])) == entry["sha256"],
             "Live/frozen source mismatch: $label")
        source_count += 1
    end
    reference = run["reference"]
    need(Set(keys(reference["cases"])) == expected_imports, "Expected exactly four authenticated tail imports")
    for (name,expected) in reference["pins"]
        need(sha_file(joinpath(reference["root"],name)) == expected, "Original reference pin changed")
    end
    anchor = TOML.parsefile(joinpath(root,"anchor.toml"))
    need(anchor["status"] == "passed" && anchor["case_id"] == anchor_id &&
         anchor["run_sha256"] == run_sha && anchor["payload_scoring_calls"] == 0 &&
         anchor["full_scientific_raw_equal"] === true && anchor["outside_population_timing"] === true,
         "Anchor receipt differs")
    anchor_path = safe_artifact(root,anchor["state_path"])
    need(sha_file(anchor_path) == anchor["state_sha256"], "Anchor state hash changed")
    saved_anchor = open(deserialize,anchor_path)
    need(saved_anchor.case_id == anchor_id && saved_anchor.source_commit == commit &&
         saved_anchor.run_sha256 == run_sha, "Anchor state identity changed")
    old_path = joinpath(reference["root"],"cases",anchor_id*".toml")
    old_receipt = TOML.parsefile(old_path)
    need(sha_file(old_path) == reference["cases"][anchor_id]["receipt_sha256"], "Original anchor receipt changed")
    original_state = safe_artifact(reference["root"],old_receipt["candidate"]["state_path"])
    original_sha = sha_file(original_state)
    need(original_sha == reference["cases"][anchor_id]["state_sha256"] == anchor["reference_state_sha256"],
         "Original anchor state changed")
    old = open(deserialize,original_state)
    need(saved_anchor.input_sha256 == old_receipt["input_sha256"] == old.input_sha256,
         "Anchor input hash binding changed")
    need(equal_science(saved_anchor.configuration,old.configuration) &&
         equal_science(saved_anchor.raw,old.raw), "Independent full anchor scientific equality failed")
    config_ok(saved_anchor.configuration); raw_ok(saved_anchor.raw); raw_ok(old.raw)
    need(sort(readdir(joinpath(root,"cases"))) == [first_id*".toml"] &&
         sort(readdir(joinpath(root,"case_completion"))) == [first_id*".toml"] &&
         sort(readdir(joinpath(root,"states"))) == [first_id*".jls"], "Expected exactly canonical case6001")
    receipt_path = joinpath(root,"cases",first_id*".toml")
    receipt = TOML.parsefile(receipt_path)
    marker = TOML.parsefile(joinpath(root,"case_completion",first_id*".toml"))
    need(receipt["case_id"] == marker["case_id"] == first_id &&
         receipt["population_case_index"] == marker["population_case_index"] == 6001 &&
         receipt["source_commit"] == commit && receipt["attempt_id"] == ATTEMPT &&
         receipt["run_sha256"] == marker["run_sha256"] == run_sha &&
         sha_file(receipt_path) == marker["receipt_sha256"], "First-case registration/marker differs")
    need(receipt["status"] == "complete" && receipt["numerical_status"] == "passed" &&
         receipt["iterations_run"] == 50 && receipt["state_persisted_before_payload_scoring"] === true &&
         receipt["origin"] == "new_frozen_s2log_solve" && receipt["timing_eligible"] === true,
         "First-case numerical/provenance gate differs")
    need(receipt["state_path"] == "states/"*first_id*".jls", "Unexpected first state path")
    state_path = safe_artifact(root,receipt["state_path"])
    need(sha_file(state_path) == receipt["state_sha256"] == marker["state_sha256"], "First state hash differs")
    saved = open(deserialize,state_path)
    need(saved.case_id == first_id && saved.population_case_index == 6001 && saved.source_commit == commit &&
         saved.run_sha256 == run_sha && saved.attempt_id == ATTEMPT &&
         saved.input_sha256 == receipt["input_sha256"], "First state input/identity binding differs")
    need(equal_science(saved.configuration,receipt["configuration"]) &&
         equal_science(saved.input_identity,receipt["input_identity"]), "First state config/input fields differ")
    identity = saved.input_identity
    need(identity["case_id"] == first_id && identity["pilot_id"] == "p05" && identity["capture"] == 4 &&
         identity["hydrophone"] == h && identity["snr_db"] == 30 && identity["frame"] == 32 &&
         identity["payload_bits"] == receipt["payload_bits"] == 2024 && identity["reference_match"] === true,
         "First input axes/denominator differs")
    config_ok(saved.configuration); raw_ok(saved.raw)
    need(word_sha(value(saved.raw,:word)) == receipt["word_sha256"], "First saved word hash differs")
    need(all(isfinite,saved.initial_C0) && all(isfinite,saved.initial_b0), "Initial state is nonfinite")
    need(length(saved.derived_sources) == 4, "Expected four derived-source records")
    for derived in saved.derived_sources
        need(sha_file(derived.path) == derived.original_sha256 &&
             bytes2hex(sha256(derived.source)) == derived.transformed_sha256, "Derived source hash differs")
    end
    strict = receipt["crc_valid"] && receipt["syndrome"] == 0 && receipt["known_bits_valid"]
    need(0 <= receipt["payload_errors"] <= receipt["payload_bits"] && receipt["known_bits_valid"] === true &&
         receipt["strict_accepted"] == strict &&
         receipt["false_accept"] == (strict && receipt["payload_errors"] > 0), "Recorded score flags inconsistent")
    progress = TOML.parsefile(joinpath(root,"progress.toml"))
    need(progress["status"] == "paused" && progress["completed_cases"] == 1 &&
         progress["total_cases"] == 3024 && progress["source_commit"] == commit &&
         progress["case_start"] == 6001 && progress["case_end"] == 9024 &&
         progress["hydrophone"] == h && progress["population_total_cases"] == 9024 &&
         progress["scope"] == "case_range" &&
         progress["canonical_population_sha256"] == run["canonical_population_sha256"] &&
         progress["population_complete"] === false, "Preflight progress boundary differs")
    Dict("status"=>"passed", "audit_utc"=>string(now(UTC)), "source_commit"=>commit,"hydrophone"=>h,
         "run_sha256"=>run_sha,"first_case"=>first_id,"population_case_index"=>6001,
         "selected_cases"=>3024,"population_total_cases"=>9024,"population_complete"=>false,
         "source_logical_entries_authenticated"=>source_count,"portable_states_read"=>3,
         "native_update_records_checked"=>150,"derived_sources_checked"=>4,
         "anchor_full_scientific_equal"=>true,"first_state_sha256"=>receipt["state_sha256"],
         "first_word_sha256"=>receipt["word_sha256"],"first_payload_errors"=>receipt["payload_errors"],
         "expected_authenticated_imports"=>length(expected_imports),
         "expected_new_population_solves"=>length(selected)-length(expected_imports),
         "remaining_new_solves_after_preflight"=>length(selected)-length(expected_imports)-1,"new_receiver_calls"=>0,
         "new_payload_scoring_calls"=>0,
         "input_scope"=>"Receipt/state input fields and hashes bound and compared; no waveform reconstruction or new scoring")
end

function arguments(args)
    usage = "Use --self-test or --root ABSOLUTE_ROOT --source-commit SHA [--hydrophone 2|3]"
    need(length(args) in (4,6), usage)
    options = Dict{String,String}("--hydrophone"=>"3")
    seen = Set{String}()
    for i in 1:2:length(args)
        key = args[i]
        need(key in ("--root","--source-commit","--hydrophone") && !(key in seen), usage)
        push!(seen,key)
        options[key] = args[i+1]
    end
    need("--root" in seen && "--source-commit" in seen, usage)
    h = parse(Int,options["--hydrophone"])
    tail_profile(h)
    (; root=options["--root"],commit=options["--source-commit"],hydrophone=h)
end

function self_test()
    @testset "independent tail audit generated checks" begin
        for h in (2,3)
            ids = population(h); profile = tail_profile(h)
            @test length(ids) == length(Set(ids)) == 9024
            @test ids[6001] == profile.first == "p05-snr30-red4-h$h-f32"
            @test ids[h == 2 ? 6722 : 6017] == profile.anchor
            @test length(ids[6001:9024]) == 3024
            @test Set(intersect(ids[6001:9024],collect(profile.imports))) == profile.imports
            @test length(profile.imports) == 4 && 3024-length(profile.imports) == 3020
            @test profile.anchor in profile.imports && !(profile.first in profile.imports)
            @test all(occursin("-h$h-",id) for id in ids)
        end
        @test population() == population(3)
        @test tail_profile() == tail_profile(3)
        @test isempty(intersect(population(2),population(3)))
        @test tail_profile(2).imports == Set(("p15-snr30-red1-h2-f01", "p15-snr00-red2-h2-f01",
                                            "p15-snr18-red3-h2-f01", "p15-snr30-red4-h2-f01"))
        @test tail_profile(3).imports == Set(("p15-snr00-red1-h3-f01", "p15-snr00-red4-h3-f01",
                                            "p15-snr18-red2-h3-f01", "p15-snr30-red3-h3-f01"))
        @test_throws ErrorException tail_profile(1)
        @test_throws ErrorException population(4)
        commit=repeat("a",40)
        legacy=["--root","/tmp/audit-root","--source-commit",commit]
        @test arguments(legacy) == (;root="/tmp/audit-root",commit,hydrophone=3)
        @test arguments(vcat(legacy,["--hydrophone","2"])) == (;root="/tmp/audit-root",commit,hydrophone=2)
        @test arguments(vcat(legacy,["--hydrophone","3"])) == arguments(legacy)
        @test arguments(["--hydrophone","2","--source-commit",commit,"--root","/tmp/audit-root"]) ==
              (;root="/tmp/audit-root",commit,hydrophone=2)
        @test_throws ErrorException arguments(vcat(legacy,["--hydrophone","1"]))
        @test_throws ErrorException arguments(vcat(legacy,["--unknown","2"]))
        @test_throws ErrorException arguments(vcat(legacy,["--root","/tmp/other"]))
        @test_throws ErrorException arguments(legacy[1:3])
        @test_throws ErrorException arguments(["--root","/tmp/audit-root","--hydrophone","2"])
        @test_throws ArgumentError arguments(vcat(legacy,["--hydrophone","2.0"]))
        @test equal_science((a=[1.,-0.],b=(2,)),(a=[1.,-0.],b=(2,)))
        @test !equal_science([1.,-0.],[1.,0.])
        @test !equal_science(Float32[1],Float64[1])
        @test !equal_science((a=1,),(a=1.,))
        @test equal_science(Dict("type"=>"A","fields"=>Dict("x"=>1)),
                            Dict("type"=>"B","fields"=>Dict("x"=>1)))
        cfg=Dict("formula"=>"2log1p(E/2)","weight_formula"=>"2/(2+E)","iterations"=>50,
            "early_stop_on_accepted"=>false,"channel_kkt_tolerance"=>1e-10,"nonincrease_tolerance"=>1e-10,
            "coordinate"=>Dict("beta"=>.8,"rho"=>3.,"channel_anchor_weight"=>4.,
                "channel_smoothness_weight"=>.2,"expected_variance_weight"=>1.))
        @test config_ok(cfg)
        bad=deepcopy(cfg);bad["iterations"]=51
        @test_throws ErrorException config_ok(bad)
        update=(completed=true,channel_ran=true,consensus_ran=true,bit_monotonicity_passed=true,
                channel_monotonicity_passed=true,stationarity_passed=true,numerical_status=:passed)
        raw=(numerical_status=:passed,state=(steps=50,C=[1.0+0im],b=[.5],x=[1.0+0im],
                parity=(q=[.5],z=[.5],dual=[0.])),trace=(iterations_run=50,update_attempts=50,
                updates=fill(update,50)),known_bits_valid=true,termination_reason=:iteration_budget_exhausted,
                word=falses(10200))
        @test raw_ok(raw)
        @test_throws ErrorException raw_ok(merge(raw,(numerical_status=:failed,)))
        @test_throws ErrorException raw_ok(merge(raw,(word=falses(5),)))
        @test_throws ErrorException raw_ok(merge(raw,(state=merge(raw.state,(b=[1.1],)),)))
        @test_throws ErrorException raw_ok(merge(raw,(trace=merge(raw.trace,(updates=fill(update,49),)),)))
        @test word_sha(raw.word)==bytes2hex(sha256(zeros(UInt8,10200)))
        mktempdir() do root
            path=joinpath(root,"test");write(path,"generated")
            @test safe_artifact(root,"test")==realpath(path)
            @test_throws ErrorException safe_artifact(root,path)
            @test sha_file(path)==bytes2hex(sha256("generated"))
            for (registered,requested) in ((3,2),(2,3))
                open(joinpath(root,"run.toml"),"w") do io
                    TOML.print(io,Dict("attempt_id"=>ATTEMPT,"source_commit"=>commit,
                                       "hydrophone"=>registered))
                end
                @test_throws ErrorException audit(root,commit,requested)
            end
        end
    end
end

function main(args)
    args == ["--self-test"] && return self_test()
    options = arguments(args)
    TOML.print(stdout,audit(options.root,options.commit,options.hydrophone);sorted=true)
end

end
IndependentS2LogTailAudit.main(ARGS)
