using TOML, Serialization, SHA, Dates
const TASK=normpath(joinpath(@__DIR__,".."))
const REPO=get(ENV,"DARIA_REPO_ROOT",joinpath(TASK,"work","daria-h23-results"))
include(joinpath(REPO,"experiments","receiver-compatibility-n1024","s2_log_campaign.jl"))
const S=S2LogCampaign
function audit()
    roots=[joinpath(TASK,"outputs","daria-s2log-h3-campaign-20261211-001"),
           joinpath(TASK,"outputs","daria-s2log-h3-reference-repair-20261212-001")]
    combined=Dict{String,Any}();counts=Int[]
    for (folder,expected) in zip(roots,(5284,716))
        run=TOML.parsefile(joinpath(folder,"run.toml"));rh=S.sha_file(joinpath(folder,"run.toml"))
        println("AUDIT_BEGIN $(basename(folder)) expected=$expected");flush(stdout)
        records=S.resume_records(folder,run["case_ids"],run["source_commit"],rh)
        length(records)==expected || error("Wrong case count")
        isempty(intersect(Set(keys(combined)),Set(keys(records)))) || error("Overlapping attempt cases")
        for (id,r) in records
            r["input_identity"]["hydrophone"]==3 || error("Wrong hydrophone")
            r["payload_bits"]==Dict("p025"=>2284,"p05"=>2024,"p15"=>1004)[S.case_spec(id).pilot] || error("Wrong quarter-rate payload")
        end
        for (name,entry) in run["sources"]
            S.sha_file(joinpath(folder,entry["snapshot"]))==entry["sha256"] || error("Frozen source changed: $name")
        end
        merge!(combined,records);push!(counts,length(records));GC.gc(true)
        println("AUDIT_PASSED $(basename(folder)) cases=$(length(records))");flush(stdout)
    end
    Set(keys(combined))==Set(S.population(3)[1:6000]) || error("Canonical prefix differs")
    done=TOML.parsefile(joinpath(roots[2],"completion.toml"))
    done["completed_cases"]==6000 && done["summary_sha256"]==S.sha_file(joinpath(roots[2],"summary.toml")) || error("Invalid completion")
    report=Dict("status"=>"passed","checked_utc"=>S.utc(),"completed_cases"=>6000,
        "attempt_cases"=>counts,"canonical_total"=>9024,"code_rate"=>0.25,"ofdm_n"=>1024,"hydrophone"=>3,
        "full_states_deserialized_and_validated"=>6000,"all_50_update_gates_validated"=>true,
        "receipt_state_completion_sha256_verified"=>true,"frozen_source_snapshots_verified"=>true,
        "external_thinkpad_waveform_identity_verified"=>false,"totals"=>S.totals(combined))
    destination=get(ENV,"DARIA_BUNDLE_AUDIT_OUTPUT",joinpath(TASK,"outputs","h3-r025-full-bundle-20261212-001","scientific-audit.toml"))
    S.write_toml(destination,report)
    println("FULL_QUARTER_H3_AUDIT_PASSED 6000/9024");flush(stdout)
end
audit()
