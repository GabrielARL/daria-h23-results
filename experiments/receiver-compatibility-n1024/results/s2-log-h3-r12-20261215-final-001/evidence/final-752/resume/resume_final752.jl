#!/usr/bin/env julia
# Resume orchestration only. The original wrapper, run registration, sources,
# receiver, inputs, completed cases and before-scoring state guard are unchanged.
using SHA
let original="/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001/run_final752.jl"
    isfile(original) && !islink(original) &&
        bytes2hex(open(sha256,original))=="1761472967dda1e058fb7fab2a483218090b100260c92426aa6ffd5bc0491e36" ||
        error("Immutable original H3 wrapper changed")
    # Keep Main.H3Final752 and all child module names identical to first launch.
    # PROGRAM_FILE differs, so the original main is not called.
    include(original)
end

module H3Final752Resume
using SHA, TOML, Dates, Test

const HERE = @__DIR__
const ORIGINAL_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001"
const ORIGINAL_WRAPPER = joinpath(ORIGINAL_ROOT,"run_final752.jl")
const ORIGINAL_WRAPPER_SHA = "1761472967dda1e058fb7fab2a483218090b100260c92426aa6ffd5bc0491e36"
const RUN_SHA = "247616fd7e65f1c5a66d8bb0a388711ee0a3a8e054bef2c30de6edff994133eb"
const INITIAL = 438
const REMAINING = 314
const TOTAL = 752
const AUTHORIZATION = "H3-R12-FINAL752-RESUME-20261215-002"
const CONTROL = joinpath(HERE,"control")
const FAILED_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-resume-20261215-001"
const FAILED_BASELINE_SHA = "1fe6ffb0c153a8a9835211910a71083ac921d1074c5cb06bebc92e6795a1e32b"
const ARCHIVED_STOP_SHA = "e99b855e50ede492aebd5660a917e35c38bf73d8d1dbbc73bf7f02de678ecfce"
sha(path) = bytes2hex(open(sha256,path))
need(ok,message) = ok || error(message)
regular(path) = (need(isfile(path) && !islink(path),"Unsafe/missing file: $path"); path)
const SELF_SHA = sha(@__FILE__)
need(sha(regular(ORIGINAL_WRAPPER))==ORIGINAL_WRAPPER_SHA,"Immutable original H3 wrapper changed")
const G = Main.H3Final752
const C = G.C

function authorization_guard(;allow_stop=false)
    path = get(ENV,"DARIA_H3_RESUME_AUTHORIZATION","")
    digest = get(ENV,"DARIA_H3_RESUME_AUTHORIZATION_SHA256","")
    need(path==joinpath(HERE,"resume-authorization.toml") && occursin(r"^[0-9a-f]{64}$",digest),
         "Explicit externally pinned resume authorization is required")
    need(sha(regular(path))==digest,"Resume authorization changed")
    record = TOML.parsefile(path)
    expected = Dict("schema_version"=>1,"authorization"=>AUTHORIZATION,
        "source_commit"=>G.COMMIT,"initial_cases"=>INITIAL,"max_new_cases"=>REMAINING,
        "total_cases"=>TOTAL,"output"=>G.OUTPUT,"original_wrapper_sha256"=>ORIGINAL_WRAPPER_SHA,
        "resume_wrapper_sha256"=>SELF_SHA,"failed_attempt_root"=>FAILED_ROOT,
        "failed_baseline_sha256"=>FAILED_BASELINE_SHA,
        "metadata_repair_proof_path"=>joinpath(HERE,"metadata-repair-proof.json"))
    need(all(haskey(record,key) && record[key]==value for (key,value) in expected),
         "Resume authorization scope or wrapper identity changed")
    need(get(record,"baseline_path","")==joinpath(CONTROL,"baseline.json") &&
         occursin(r"^[0-9a-f]{64}$",get(record,"baseline_sha256","")) &&
         sha(regular(record["baseline_path"]))==record["baseline_sha256"],
         "Authenticated preserved-438 baseline changed")
    need(occursin(r"^[0-9a-f]{64}$",get(record,"metadata_repair_proof_sha256","")) &&
         sha(regular(record["metadata_repair_proof_path"]))==record["metadata_repair_proof_sha256"],
         "Approved Git metadata repair proof changed")
    need(sha(regular(joinpath(FAILED_ROOT,"control","baseline.json")))==FAILED_BASELINE_SHA &&
         sha(regular(joinpath(FAILED_ROOT,"control","archived-output-STOP")))==ARCHIVED_STOP_SHA,
         "Preserved001 baseline or original STOP archive changed")
    need(sha(regular(@__FILE__))==SELF_SHA && sha(regular(ORIGINAL_WRAPPER))==ORIGINAL_WRAPPER_SHA,
         "Resume or original orchestration changed")
    need(sha(regular(joinpath(G.OUTPUT,"run.toml")))==RUN_SHA,
         "Original immutable run registration changed")
    need(allow_stop || !ispath(joinpath(G.OUTPUT,"STOP")),
         "A new output STOP remains; no automatic reopening")
    for root in (CONTROL,G.CONTROL,G.OUTPUT), name in ("failure.json","failure.toml")
        need(!ispath(joinpath(root,name)),"Preserved failure forbids automatic reopening: $root/$name")
    end
    need(allow_stop || (!ispath(joinpath(CONTROL,"STOP")) && !ispath(joinpath(CONTROL,"cancelled.json"))),
         "Fresh resume control is stopped or cancelled")
    # Failed001 failure artifacts remain in FAILED_ROOT, not in the roots above.
    # Old CONTROL/STOP and cancelled.json are deliberately retained as history;
    # they are not the new execution's cancellation controls.
    record
end

function preserved_inventory()
    ids = G.existing_ids()
    need(length(ids)==INITIAL,"Resume requires exactly the authenticated 438 completed cases")
    expected = Set(G.selected_ids()[1:INITIAL])
    need(ids==expected,"Authenticated baseline is not the original contiguous 438-case prefix")
    result = Dict{String,String}()
    for id in sort!(collect(ids)), (folder,suffix) in (("cases",".toml"),("case_completion",".toml"),("states",".jls"))
        path = joinpath(G.OUTPUT,folder,id*suffix)
        result[path] = sha(regular(path))
    end
    result
end

function verify_preserved(inventory)
    need(all(sha(regular(path))==digest for (path,digest) in inventory),
         "A completed case changed during continuation")
    nothing
end

function synthetic_tests()
    @test INITIAL+REMAINING==TOTAL==G.TOTAL
    @test G.CASE_START==8273 && G.CASE_END==9024
    @test G.selected_ids()[INITIAL]=="p15-snr18-red4-h3-f15"
    @test G.selected_ids()[INITIAL+1]=="p15-snr18-red4-h3-f16"
    @test G.selected_ids()[end]=="p15-snr30-red4-h3-f47"
    @test ORIGINAL_ROOT!=HERE && FAILED_ROOT!=HERE && CONTROL!=G.CONTROL
    @test parentmodule(G)===Main
    @test sha(regular(ORIGINAL_WRAPPER))==ORIGINAL_WRAPPER_SHA
    @test RUN_SHA!="" && REMAINING>0
    nothing
end

function main(args)
    args==["--self-test"] && return synthetic_tests() # No runtime, waveforms, solves or scoring.
    options = C.arguments(args)
    need(options["hydrophone"]=="3" && options["rate"]=="1/2" && options["output"]==G.OUTPUT &&
         options["source-commit"]==G.COMMIT && options["case-start"]==string(G.CASE_START) &&
         options["case-end"]==string(G.CASE_END) && options["reference-root"]=="" &&
         options["max-new-cases"]==string(REMAINING),"Unapproved continuation assignment")
    try
        authorization_guard(); G.lock_guard(); G.source_guard(); synthetic_tests()
        baseline = preserved_inventory()
        G.EXECUTION_INITIAL_COUNT[]=INITIAL
        G.EXECUTION_LIMIT[]=REMAINING
        G.disk_guard(execution=true)
        # This compares rather than replacing the original immutable registration.
        G.register()
        for name in ("preflight.toml","original-log.jls","tuned-log.jls")
            regular(joinpath(G.CONTROL,name))
        end
        C.check_sources(TOML.parsefile(joinpath(G.OUTPUT,"run.toml"))["sources"],G.OUTPUT)
        run(C.source_check_command(get(ENV,"DARIA_PYTHON","python3.11")))
        runtime = G.F.load_runtime()
        Base.invokelatest(G.effective_configuration_proof,runtime)
        # Existing smoke evidence is mandatory, so smoke only reads and verifies
        # its two completed states; it cannot launch a fresh original/tuned solve.
        Base.invokelatest(G.smoke,runtime)
        authorization_guard(); G.source_guard(); verify_preserved(baseline)
        # Frozen resume_records authenticates/deserializes/validates all 438 saved
        # states before this loop skips them and solves only the remaining 314.
        # The original write_state/score_word overrides retain unconditional full
        # lossless state readback before payload scoring of each new case.
        Base.invokelatest(C.campaign,options,runtime)
        authorization_guard(;allow_stop=true); G.source_guard(); verify_preserved(baseline)
        count = length(G.existing_ids())
        need(INITIAL<=count<=TOTAL,"Continuation escaped its fixed case scope")
        need(G.disk_available()>=G.RESERVE,"Disk reserve breached")
    catch exception
        path = joinpath(CONTROL,"failure.toml")
        if !isfile(path)
            C.write_toml(path,Dict("status"=>"failed","authorization"=>AUTHORIZATION,
                "error"=>sprint(showerror,exception),"wrapper_sha256"=>SELF_SHA,
                "original_wrapper_sha256"=>ORIGINAL_WRAPPER_SHA,"automatic_retry"=>false,
                "initial_cases"=>INITIAL,"max_new_cases"=>REMAINING,"total_cases"=>TOTAL,
                "hydrophone"=>3,"rate"=>"1/2"))
        end
        rethrow()
    end
end
end

if abspath(PROGRAM_FILE)==abspath(@__FILE__)
    H3Final752Resume.main(ARGS)
end

