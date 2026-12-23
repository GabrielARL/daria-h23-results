# Orchestration guard only. Numerical receiver code remains in the base worker.
using SHA, TOML, Sockets
length(ARGS) == 6 || error("usage: RUN RUN_SHA RECEIVER OUTPUT INDICES MODE")
const SHARD_RUN_PATH, SHARD_RUN_SHA, SHARD_RECEIVER, SHARD_OUTPUT, SHARD_INDICES, SHARD_MODE = ARGS
bytes2hex(open(sha256, SHARD_RUN_PATH)) == SHARD_RUN_SHA || error("Shard run registration changed")
const SHARD_RECORD = TOML.parsefile(SHARD_RUN_PATH)
const SHARD_REQUESTED = parse.(Int, split(SHARD_INDICES, ','))
abspath(SHARD_OUTPUT) == joinpath(dirname(abspath(SHARD_RUN_PATH)), (SHARD_MODE == "preflight" ? "preflight-" : "") * SHARD_RECEIVER) || error("Foreign worker output directory")
for file in SHARD_RECORD["files"]
    bytes2hex(open(sha256, file["path"])) == file["sha256"] || error("Registered source changed")
end
for path in (abspath(@__FILE__), joinpath(@__DIR__, "shard_guard.jl"))
    any(file["path"] == path for file in SHARD_RECORD["files"]) || error("Shard guard missing from frozen closure")
end
include("shard_guard.jl")
H1ShardGuard.validate(SHARD_RECORD, SHARD_RECEIVER, SHARD_REQUESTED, SHARD_MODE, gethostname())
const SHARD_BASE_WORKER = abspath(SHARD_RECORD["base_worker_path"])
SHARD_BASE_WORKER == normpath(joinpath(@__DIR__, "..", "..", "implementation", "r14_receiver_worker.jl")) || error("Foreign numerical worker entry point")
any(file["path"] == SHARD_BASE_WORKER && file["sha256"] == bytes2hex(open(sha256, SHARD_BASE_WORKER))
    for file in SHARD_RECORD["files"]) || error("Base worker missing from frozen closure")
include(SHARD_BASE_WORKER)
