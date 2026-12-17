# Geometry/type validation only: no payload, waveform, acquisition or decoding.
using SHA, TOML, LinearAlgebra, FFTW, Dates
length(ARGS) == 2 || error("usage: PACKAGE NEW_RECEIPT")
VERSION == v"1.12.6" && Threads.nthreads() == 1 || error("Julia/thread version differs")
BLAS.set_num_threads(1); FFTW.set_num_threads(1)
include(joinpath(@__DIR__, "..", "fixtures.jl"))
const F = CompatibleN2048Fixtures
runtime = F.load_runtime(; package_root=abspath(ARGS[1]))
Base.invokelatest(F.validate_all_contexts, runtime)
rows = [begin
    context = Base.invokelatest(F.configuration_context, runtime, pilot)
    Dict("pilot" => pilot, "code_n" => context.code.n, "code_k" => context.code.k,
        "symbols" => length(context.plan.layouts), "payload_bits" => context.settings.nbits,
        "known_bits" => F.KNOWN_BITS[pilot], "graph_sha256" => context.graph.parity_sha256)
end for pilot in ("p025", "p05", "p15")]
ispath(ARGS[2]) && error("Do not overwrite a prior geometry receipt")
open(ARGS[2], "w") do stream
    TOML.print(stream, Dict("status" => "passed", "scope" => "geometry_and_type_only",
        "N" => 2048, "rate" => "1/4", "checks" => rows, "physical_input_objects_generated" => 0,
        "receiver_runs_started" => 0, "julia_version" => string(VERSION),
        "single_type_universe" => true, "completed_utc" => string(now(UTC))); sorted=true)
end
