#!/usr/bin/env julia
using SHA, TOML

sha(path) = bytes2hex(open(SHA.sha256, path))
length(ARGS) == 4 && ARGS[1] == "--registration" && ARGS[3] == "--case-list" ||
    error("expected --registration REG --case-list CASES")
reg = TOML.parsefile(ARGS[2])
assignment_path = reg["assignment_file"]
sha(assignment_path) == reg["assignment_sha256"] || error("assignment changed")
planpath = reg["case_plan_path"]
sha(planpath) == reg["assignment_case_plan_sha256"] == reg["case_plan_sha256"] ==
    reg["assignment_case_plan_sha256"] || error("shard plan differs from published assignment")
reg["input_cases"] == 4509 && reg["receiver_decodes"] == 9018 || error("wrong population")
plan = TOML.parsefile(planpath)["cases"]
byid = Dict(c["case_id"] => c for c in plan)
length(plan) == length(byid) == 4509 || error("duplicate or missing assigned input")
batch = TOML.parsefile(ARGS[4])["cases"]
1 <= length(batch) <= 141 && allunique(c["case_id"] for c in batch) &&
    all(get(byid, c["case_id"], nothing) == c for c in batch) ||
    error("worker batch leaves the exact owner assignment")
include(joinpath(reg["implementation_root"], "baseline_worker.jl"))
PilotGridBaselineWorker.main(ARGS)
