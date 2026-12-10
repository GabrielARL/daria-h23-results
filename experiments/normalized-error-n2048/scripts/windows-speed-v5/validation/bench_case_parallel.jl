using TOML, SHA, LinearAlgebra, Statistics
const BUNDLE = abspath(joinpath(@__DIR__, "../outputs/daria-windows"))
const SCAFFOLD = joinpath(BUNDLE, "campaign-results-windows-008/scaffolds/h1")
include(joinpath(BUNDLE, "harness_optimized/run_campaign_worker.jl"))
const Harness = RunDARIAMinimalSearchCampaignWorker
const Adapter = Harness.Adapter
BLAS.set_num_threads(1)
Harness.FFTW.set_num_threads(1)

function decode_case(solver, context, case, profile, modules)
    frontend = Harness.frontend_record(case, context)
    timed = @timed Base.invokelatest(Adapter._decode_loaded, solver, context.plan,
        copy(case.waveform), Float64(case.noise_power), 60.0, profile, frontend)
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error("plan retained state")
    timed.value.usable_output || error("unusable output $(case.case_id)")
    timed
end

function parallel_batch(solver, contexts, cases, profile, modules)
    tasks = [Threads.@spawn decode_case(solver, contexts[lane], cases[lane], profile, modules)
             for lane in eachindex(contexts)]
    fetch.(tasks)
end

function run_comparison(worker, record, reference, modules, paper, baseline, candidate)
    Threads.nthreads() == 8 || error("test requires all eight compute threads")
    config = Dict(:beta=>0.8, :expected_variance_weight=>1.0, :frequency_weight=>0.2,
                  :lambda=>4.0, :noise_subtraction=>1.0, :rho=>3.0, :temporal_weight=>1.0)
    profile(path) = Adapter.ReceiverProfile(attempt_id="LOCAL-CASE-PARALLEL-VALIDATION",
        source_sha256=bytes2hex(open(SHA.sha256, path)), config=config)
    original_profile = profile(joinpath(BUNDLE, "candidate_trial.jl"))
    parallel_profile = profile(joinpath(BUNDLE, "candidate_case_parallel.jl"))
    rows = Dict{String,Any}[]
    report = Dict{String,Any}("status"=>"running", "compute_threads"=>Threads.nthreads(),
        "case_lanes"=>8, "kernel_threads"=>1,
        "candidate_sha256"=>parallel_profile.source_sha256,
        "parent_sha256"=>original_profile.source_sha256, "configurations"=>rows)
    for configuration in ("n2048-p025", "n2048-p05", "n2048-p15")
        contexts = [worker.configuration_context(SCAFFOLD, record, modules, paper, configuration)
                    for _ in 1:8]
        capture = worker.capture_context(record, modules, paper, contexts[1], 1)
        cases = [worker.reconstruct_frame(modules, paper, contexts[lane], capture,
                    reference, (0.0,14.0,30.0)[mod1(lane,3)], lane) for lane in 1:8]
        decode_case(baseline, contexts[1], cases[1], original_profile, modules)
        decode_case(candidate, contexts[1], cases[1], parallel_profile, modules)
        GC.gc(true)
        serial = @timed [decode_case(baseline, contexts[lane], cases[lane], original_profile, modules)
                          for lane in 1:8]
        println("serial $configuration seconds=$(serial.time) rss_mib=$(Sys.maxrss()/1024^2)"); flush(stdout)
        parallel_batch(candidate, contexts, cases, parallel_profile, modules)
        GC.gc(true)
        trials = Float64[]
        for repetition in 1:3
            batch = @timed parallel_batch(candidate, contexts, cases, parallel_profile, modules)
            for lane in 1:8
                expected = serial.value[lane].value
                actual = batch.value[lane].value
                expected.decoder_bits == actual.decoder_bits || error("decoder bits mismatch")
                expected.payload == actual.payload || error("payload mismatch")
                expected.posterior == actual.posterior || error("posterior mismatch")
                expected.terminal_channel == actual.terminal_channel || error("channel mismatch")
            end
            push!(trials,batch.time)
            println("parallel $configuration repetition=$repetition seconds=$(batch.time) exact_matches=8 rss_mib=$(Sys.maxrss()/1024^2)"); flush(stdout)
            GC.gc(true)
        end
        push!(rows, Dict("configuration"=>configuration,"cases"=>8,"repetitions"=>3,
            "exact_matches"=>24,"serial_seconds"=>serial.time,
            "parallel_seconds"=>median(trials),"parallel_trial_seconds"=>trials,
            "speedup"=>serial.time/median(trials),"peak_rss_mib"=>Sys.maxrss()/1024^2))
        report["status"] = length(rows)==3 ? "passed" : "running"
        open(joinpath(BUNDLE,"CASE-PARALLEL-VALIDATION.toml"),"w") do io
            TOML.print(io,report;sorted=true)
        end
        contexts = capture = cases = serial = nothing
        GC.gc(true)
    end
    println("CASE_PARALLEL_VALIDATION_PASSED"); flush(stdout)
end

function loaded(worker, record)
    generic = worker.Generic
    generic.verify_frozen(SCAFFOLD, generic.source_lock_entries(SCAFFOLD, record))
    reference = generic.load_reference(joinpath(SCAFFOLD,record["paths"]["reference_index"]))
    modules = worker.load_modules(joinpath(SCAFFOLD,record["paths"]["frozen_runtime"]),record["decoder"])
    paper = generic.load_support_latest(joinpath(SCAFFOLD,record["paths"]["frozen_sonique"]))
    coordinate = Base.invokelatest(getfield,Base.invokelatest(getfield,modules.candidate,:CAJODE),:CoordinateADMM)
    baseline_path = joinpath(BUNDLE,"candidate_trial.jl")
    baseline = Adapter.load_solver!(coordinate,baseline_path,bytes2hex(open(SHA.sha256,baseline_path)))
    scope = Module(:CaseParallelBackend)
    Core.eval(scope,:(const CoordinateADMM = $coordinate))
    Base.include(scope,joinpath(BUNDLE,"candidate_case_parallel.jl"))
    candidate = Base.invokelatest(getfield,scope,:LeastSquaresParityADMM)
    Base.invokelatest(run_comparison,worker,record,reference,modules,paper,baseline,candidate)
end

record = TOML.parsefile(joinpath(SCAFFOLD,"campaign.toml"))
record["paths"]["data_root"] = joinpath(BUNDLE,"package/inputs/data")
Base.include(Harness,joinpath(SCAFFOLD,record["paths"]["frozen_runtime"],
    "experiments/rebecca_fast_full_red_curve_001/run_worker.jl"))
worker = Base.invokelatest(getfield,Harness,:RunRebeccaFastFullRedCurveWorker)
Base.invokelatest(loaded,worker,record)
