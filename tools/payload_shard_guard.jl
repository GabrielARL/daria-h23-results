#!/usr/bin/env julia
using SHA, TOML

sha(path) = bytes2hex(open(SHA.sha256, path))
length(ARGS) == 4 && ARGS[1] == "--registration" && ARGS[3] == "--case-list" ||
    error("expected --registration REG --case-list CASES")
reg = TOML.parsefile(ARGS[2])
assignment_path = reg["assignment_file"]
sha(assignment_path) == reg["assignment_sha256"] || error("assignment changed")
reg["assignment_sha256"] == "05644d50cefc5e735c2acc670abca04024f607c9ca4f1700317ad1db57153993" ||
    error("foreign assignment receipt")
planpath = reg["case_plan_path"]
sha(planpath) == reg["assignment_case_plan_sha256"] == reg["case_plan_sha256"] ==
    "852df771f98e183ddb95f55a9c0964fb8b27be61ee2e18092bd1358c2ef76b54" ||
    error("shard plan differs from published assignment")
reg["owner"] == "DESKTOP-BIIAJA2" && reg["input_cases"] == 4509 &&
    reg["receiver_decodes"] == 9018 || error("wrong owner or population")
plan = TOML.parsefile(planpath)["cases"]
byid = Dict(c["case_id"] => c for c in plan)
length(plan) == length(byid) == 4509 || error("duplicate or missing assigned input")
batch = TOML.parsefile(ARGS[4])["cases"]
1 <= length(batch) <= 141 && allunique(c["case_id"] for c in batch) &&
    all(get(byid, c["case_id"], nothing) == c for c in batch) ||
    error("worker batch leaves the exact owner assignment")
include(joinpath(reg["implementation_root"], "baseline_worker.jl"))
PilotGridBaselineWorker.main(ARGS)
