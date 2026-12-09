#!/usr/bin/env julia
# Instrument an explicitly selected EXP-04 worker without copying its numerical case.
# Usage: profile_allocations.jl WORKER SOURCE DATA_ROOT JOB_TOML CASE_ROOT PROFILE_ROOT
# EXP04_PROFILE_RATE defaults to 0.001; EXP04_PROFILE_CASE defaults to 2 per config.
using Profile, SHA, TOML

length(ARGS) == 6 || error("usage: profile_allocations.jl WORKER SOURCE DATA_ROOT JOB_TOML CASE_ROOT PROFILE_ROOT")
const PROFILE_WORKER = abspath(ARGS[1])
const PROFILE_ROOT = abspath(ARGS[6])
const PROFILE_RATE = parse(Float64, get(ENV, "EXP04_PROFILE_RATE", "0.001"))
const PROFILE_CASE = parse(Int, get(ENV, "EXP04_PROFILE_CASE", "2"))
const PROFILE_SCRIPT_SHA = bytes2hex(open(sha256, @__FILE__))
0.0 <= PROFILE_RATE <= 0.01 || error("bounded profiler requires rate in [0, 0.01]")
PROFILE_CASE >= 2 || error("the first case must be an unprofiled warmup")
ispath(PROFILE_ROOT) && error("refusing to overwrite profile output: $PROFILE_ROOT")
const PROFILE_COUNTS = Dict{String,Int}()
const PROFILE_JOB = Ref{Any}(nothing)
const PROFILE_ROWS = Dict{String,Any}[]

worker_args = copy(ARGS[2:5])
empty!(ARGS)
append!(ARGS, worker_args)
worker_source = read(PROFILE_WORKER, String)
boundary = "\nsource = P.source_record()"
length(findall(boundary, worker_source)) == 1 || error("worker top-level boundary changed")
worker_prefix = first(split(worker_source, boundary; limit=2))
declaration = "function run_case("
length(findall(declaration, worker_prefix)) == 1 || error("worker run_case declaration changed")
# Only rename the function declaration; its numerical body and run_job stay intact.
worker_prefix = replace(worker_prefix, declaration=>"function profile_original_run_case("; count=1)
Base.include_string(Main, worker_prefix, PROFILE_WORKER)

function memory_snapshot()
    values = Dict{String,Any}("heap_live_bytes"=>Base.gc_live_bytes())
    for line in eachline("/proc/self/status")
        fields = split(line)
        isempty(fields) && continue
        key = first(fields)
        if key in ("VmRSS:", "VmHWM:", "VmStk:", "VmSize:", "VmSwap:")
            values[replace(key, ":"=>"") * "_kib"] = parse(Int, fields[2])
        end
    end
    values
end

function summarize_allocations(samples)
    types = Dict{String,Tuple{Int,Int}}()
    sites = Dict{String,Tuple{Int,Int}}()
    total_bytes = 0
    for allocation in samples.allocs
        total_bytes += allocation.size
        typename = string(allocation.type)
        count, bytes = get(types, typename, (0, 0))
        types[typename] = (count + 1, bytes + allocation.size)
        # Stack frames run from the allocation toward its caller. Select the
        # first application frame, retaining the deepest relevant source site.
        chosen = findfirst(allocation.stacktrace) do frame
            file = string(frame.file)
            !frame.from_c && occursin("/Documents/GitHub/", file) &&
                !endswith(file, "/profile_allocations.jl")
        end
        site = if chosen === nothing
            "no application frame"
        else
            frame = allocation.stacktrace[chosen]
            "$(frame.file):$(frame.line) $(frame.func)"
        end
        count, bytes = get(sites, site, (0, 0))
        sites[site] = (count + 1, bytes + allocation.size)
    end
    function ranked(counts, key)
        rows = [Dict{String,Any}(key=>name, "sample_count"=>count,
            "sample_bytes"=>bytes) for (name, (count, bytes)) in counts]
        sort!(rows; by=row->(-row["sample_bytes"], row[key]))
        first(rows, min(30, length(rows)))
    end
    Dict{String,Any}("sample_rate"=>PROFILE_RATE,
        "sample_count"=>length(samples.allocs), "sample_bytes"=>total_bytes,
        "types"=>ranked(types, "type"), "application_sites"=>ranked(sites, "site"))
end

function run_case(args...)
    config = String(PROFILE_JOB[]["configuration"])
    index = get(PROFILE_COUNTS, config, 0) + 1
    PROFILE_COUNTS[config] = index
    selected = index == PROFILE_CASE && PROFILE_RATE > 0
    frame, snr, directory = args[11], args[12], args[13]
    Profile.Allocs.clear()
    before = memory_snapshot()
    selected && Profile.Allocs.start(; sample_rate=PROFILE_RATE)
    timed = try
        @timed profile_original_run_case(args...)
    finally
        selected && Profile.Allocs.stop()
    end
    after_case = memory_snapshot()
    allocation_summary = selected ? summarize_allocations(Profile.Allocs.fetch()) : Dict{String,Any}()
    Profile.Allocs.clear()
    GC.gc(true)
    after_gc = memory_snapshot()
    report = Dict{String,Any}("configuration"=>config,
        "curve_id"=>PROFILE_JOB[]["curve_id"], "frame"=>frame,
        "snr_db"=>snr, "case_index_for_configuration"=>index,
        "warmup"=>index==1, "allocation_sampling_enabled"=>selected,
        "full_case_seconds"=>timed.time, "full_case_allocated_bytes"=>timed.bytes,
        "full_case_gc_seconds"=>timed.gctime,
        "full_case_allocation_count"=>Base.gc_alloc_count(timed.gcstats),
        "before_case"=>before, "after_case"=>after_case, "after_full_gc"=>after_gc,
        "sampled_allocations"=>allocation_summary,
        "worker_sha256"=>WORKER_SHA, "profiler_sha256"=>PROFILE_SCRIPT_SHA)
    report_path = joinpath(PROFILE_ROOT, String(PROFILE_JOB[]["curve_id"]),
        "f$(frame)_s$(Int(snr)).toml")
    mkpath(dirname(report_path))
    P.atomic_terminal_toml(report_path, report)
    push!(PROFILE_ROWS, report)
    timed.value
end

source = P.source_record()
job_file = TOML.parsefile(JOB_FILE)
job_file["worker_sha256"] == WORKER_SHA || error("worker differs from job")
job_file["source_commit"] == source.commit || error("source differs from job")
mkpath(PROFILE_ROOT)
completed = P.with_paper_fill_route3_lock() do
    backend = Base.invokelatest(P.Frozen.load_backend)
    paper = Base.invokelatest(P.Frozen.load_paper_support_latest)
    count = 0
    for job in job_file["jobs"]
        PROFILE_JOB[] = job
        count += Base.invokelatest(run_job, backend, paper, source, job)
        GC.gc(true)
    end
    count
end
P.source_record() == source || error("source changed")
P.sha_file(JOB_FILE) == JOB_SHA || error("job changed")
P.sha_file(PROFILE_WORKER) == WORKER_SHA || error("worker changed")
P.sha_file(@__FILE__) == PROFILE_SCRIPT_SHA || error("profiler changed")
P.atomic_terminal_toml(joinpath(PROFILE_ROOT, "report.toml"), Dict{String,Any}(
    "status"=>"complete", "cases"=>completed, "sample_rate"=>PROFILE_RATE,
    "profile_case_index"=>PROFILE_CASE, "worker_sha256"=>WORKER_SHA,
    "profiler_sha256"=>PROFILE_SCRIPT_SHA, "job_sha256"=>JOB_SHA,
    "source"=>P.source_dict(source), "finished_utc"=>P.utc(),
    "notes"=>[
        "All native case receipts and trace files are written by the selected worker run_job.",
        "Timing and allocation totals cover run_case, excluding profile summarization and receipt writing.",
        "The first case per configuration includes warmup; sampled cases include profiler overhead.",
        "Sample counts and sizes describe sampled allocations, not an exhaustive allocation census.",
        "VmStk reports the Linux main-thread stack mapping, not all Julia task stacks.",
        "VmHWM is process-lifetime peak RSS; post-profile GC cannot reset it.",
        "Full GC after each case clears profiler data; use a plain worker run for production timing."],
    "case_metrics"=>PROFILE_ROWS))
println("PROFILE COMPLETE cases=$completed output=$PROFILE_ROOT")
