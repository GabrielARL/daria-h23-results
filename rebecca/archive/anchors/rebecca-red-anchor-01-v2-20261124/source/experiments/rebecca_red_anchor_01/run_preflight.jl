#!/usr/bin/env julia

module RunRebeccaRedPreflight

using Dates, SHA, TOML

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))
const ATTEMPT_ID = "RUN-REBECCA-RED-ANCHOR-01"
const TESTS = (
    "experiments/jade_awgn/test_bethe_cccp.jl",
    "experiments/jade_awgn/test_bethe_cccp_newton.jl",
    "experiments/jade_awgn/test_bethe_cccp_centered_dual.jl",
    "experiments/jade_red12/test_bethe_cccp_conditioning.jl",
    "experiments/jade_red12/test_bethe_cccp_coupled.jl",
    "experiments/jade_red12/test_bethe_cccp_physical.jl",
    "experiments/jade_red12/test_bethe_cccp_receiver.jl",
)
const SOURCES = (
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_coupled.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/jade_red12/bethe_cccp_receiver.jl",
    "experiments/rebecca_red_anchor_01/EXPERIMENT_CARD.md",
    "experiments/rebecca_red_anchor_01/run_preflight.jl",
    "experiments/rebecca_red_anchor_01/run_anchor.jl",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function write_receipt(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
    end
end

function main(args=ARGS)
    length(args) == 2 && args[1] == "--out" ||
        error("usage: run_preflight.jl --out NEW_OUTPUT_DIRECTORY")
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    output = abspath(args[2])
    ispath(output) && error("refusing to replace existing output: $output")
    mkpath(joinpath(output, "logs"))
    source_hashes = Dict(name => sha_file(joinpath(ROOT, name))
        for name in unique((SOURCES..., TESTS...)))
    results = Dict{String,Bool}()
    failure = ""
    for relative in TESTS
        name = replace(basename(relative), ".jl" => "")
        log_relative = joinpath("logs", name * ".log")
        log_path = joinpath(output, log_relative)
        command = `$(Base.julia_cmd()) --startup-file=no --project=$(ROOT) $(joinpath(ROOT,relative))`
        ok = open(log_path, "w") do io
            try
                run(pipeline(setenv(command, "JULIA_NUM_THREADS" => "1"); stdout=io, stderr=io))
                true
            catch err
                failure = sprint(showerror, err)
                false
            end
        end
        results[relative] = ok
        ok || break
    end
    passed = length(results) == length(TESTS) && all(values(results))
    log_hashes = Dict(relpath(path, output) => sha_file(path)
        for (directory, _, files) in walkdir(joinpath(output, "logs"))
        for path in (joinpath(directory, name) for name in files))
    checks = Dict(
        "awgn_objective_and_bound" => get(results, TESTS[1], false),
        "newton_and_hessian" => get(results, TESTS[2], false),
        "centered_dual" => get(results, TESTS[3], false),
        "conditioning" => get(results, TESTS[4], false),
        "coupled_touching_and_global_bound" => get(results, TESTS[5], false),
        "physical_gradient_and_channel_descent" => get(results, TESTS[6], false),
        "pure_beta_zero_and_no_fallback" => get(results, TESTS[7], false),
    )
    receipt = Dict(
        "attempt_id" => ATTEMPT_ID,
        "status" => passed ? "passed" : "failed",
        "created_utc" => string(now(UTC)),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "tests" => results,
        "checks" => checks,
        "source_hashes" => source_hashes,
        "result_hashes" => log_hashes,
        "failure" => failure,
    )
    write_receipt(joinpath(output, "preflight.toml"), receipt)
    println("REBECCA numerical preflight: ", receipt["status"], "; ", output)
    passed ? 0 : 2
end

end


if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaRedPreflight.main())
end

