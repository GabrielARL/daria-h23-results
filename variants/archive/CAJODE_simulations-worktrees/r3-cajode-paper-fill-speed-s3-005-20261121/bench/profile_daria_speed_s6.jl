#!/usr/bin/env julia

"""
Compare the retained DARIA-SPEED-01 S4+S5 composition with the implementation-
only DARIA-SPEED-02 allocation-workspace candidate.  The harness performs a
zero-tolerance full scientific replay before collecting paired timings and
Julia allocation counts.  It does not write campaign or BER artifacts.
"""
module ProfileDariaSpeedS6

using FFTW
using LinearAlgebra
using Statistics

include(joinpath(@__DIR__, "profile_daria_speed_s5.jl"))
const S5Bench = ProfileDariaSpeedS5
const B = S5Bench.B
const P = S5Bench.P

const REFERENCE_SOURCE = S5Bench.CANDIDATE_SOURCE
const CANDIDATE_SOURCE = get(ENV, "CAJODE_SPEED_S6_SOURCE",
    "/home/gabiel/Documents/GitHub/CAJODE-worktrees/" *
    "daria-speed-01-20261129/src/current_routemap/" *
    "joint_cbz_temporal_speed_s6.jl")

module CandidateStack end
isfile(CANDIDATE_SOURCE) || error(
    "DARIA-SPEED-02 candidate source is missing: $CANDIDATE_SOURCE")
Base.include(CandidateStack, CANDIDATE_SOURCE)
const CANDIDATE = CandidateStack.JointCBZTemporalSpeedS6

load_candidate() = CANDIDATE

function solve_s6(case, candidate; updates=50,
                  early_stop_on_accepted=true)
    problem = case.problem
    plan = Base.invokelatest(candidate.JC.prepare, problem)
    registered = Base.invokelatest(
        P.Frozen.registered_config, case.backend, problem, case.noise_power)
    config = S5Bench.candidate_config(candidate, registered.config)
    bits = Base.invokelatest(P.Frozen.initial_bits, case.backend.R, problem)
    acceptance_predicate = B.latest(case.backend.R, :acceptance_predicate)
    Base.invokelatest(candidate.solve, problem, problem.C0, bits;
        plan, config, iterations=updates,
        channel_kkt_tolerance=P.Frozen.TOLERANCE,
        nonincrease_tolerance=P.Frozen.TOLERANCE,
        accept_word=word -> Base.invokelatest(acceptance_predicate,
            case.state.receivers.candidate, case.state.code, word,
            case.payload_bits),
        early_stop_on_accepted, audit_systems=false)
end

function compare_results(s5, s6)
    report = S5Bench._compare_scientific(s5, s6;
        left_label="DARIA-SPEED-01", right_label="DARIA-SPEED-02")
    println((; equivalence=report))
    report
end

function compare_replay(reference, observed, label)
    report = S5Bench._compare_scientific(reference, observed;
        left_label="$label-reference", right_label="$label-observed")
    isequal(reference.workspace_counters, observed.workspace_counters) ||
        error("$label workspace diagnostics changed across identical replays")
    report
end

function summarize(timed, label)
    result = timed.value
    println((; label, seconds=timed.time, allocated_bytes=timed.bytes,
        gc_seconds=timed.gctime, updates=result.trace.iterations_run,
        syndrome=result.syndrome, accepted=result.accepted,
        termination_reason=result.termination_reason,
        workspace_counters=result.workspace_counters))
    result
end

function benchmark_pair(case, candidate; updates=50, repetitions=11,
                        early_stop_on_accepted=false, tolerance=0.0)
    tolerance == 0.0 || throw(ArgumentError(
        "the DARIA-SPEED-02 gate is bitwise; tolerance must be 0.0"))
    repetitions >= 3 || throw(ArgumentError(
        "at least three repetitions are required for a timing median"))
    reference() = S5Bench.solve_s5(case, S5Bench.load_candidate();
        updates, early_stop_on_accepted)
    optimized() = solve_s6(case, candidate;
        updates, early_stop_on_accepted)

    reference_s5 = summarize(@timed(reference()), "speed-01-warmup-reference")
    reference_s6 = summarize(@timed(optimized()), "speed-02-warmup-reference")
    compare_results(reference_s5, reference_s6)

    s5_times, s6_times = Float64[], Float64[]
    s5_bytes, s6_bytes = Int[], Int[]
    for sample in 1:repetitions
        order = isodd(sample) ?
            (("speed-01", reference), ("speed-02", optimized)) :
            (("speed-02", optimized), ("speed-01", reference))
        results = Dict{String,Any}()
        for (label, solver) in order
            GC.gc(true)
            timed = @timed solver()
            results[label] = timed.value
            push!(label == "speed-01" ? s5_times : s6_times, timed.time)
            push!(label == "speed-01" ? s5_bytes : s6_bytes, timed.bytes)
            println((; sample, label, seconds=timed.time,
                allocated_bytes=timed.bytes, gc_seconds=timed.gctime,
                updates=timed.value.trace.iterations_run,
                syndrome=timed.value.syndrome))
        end
        compare_replay(reference_s5, results["speed-01"], "DARIA-SPEED-01")
        compare_replay(reference_s6, results["speed-02"], "DARIA-SPEED-02")
        compare_results(results["speed-01"], results["speed-02"])
    end
    summary = (; updates, repetitions, early_stop_on_accepted,
        speed_01_mean_allocated_bytes=mean(s5_bytes),
        speed_02_mean_allocated_bytes=mean(s6_bytes),
        allocation_ratio=mean(s6_bytes) / mean(s5_bytes),
        speed_01_median_seconds=median(s5_times),
        speed_02_median_seconds=median(s6_times),
        time_ratio=median(s6_times) / median(s5_times),
        s5_times, s6_times, s5_bytes, s6_bytes)
    println((; benchmark_summary=summary))
    summary
end

function main(args=ARGS)
    updates = isempty(args) ? 50 : parse(Int, args[1])
    repetitions = length(args) >= 2 ? parse(Int, args[2]) : 11
    configuration = length(args) >= 3 ? args[3] : "n2048-p05"
    snr_db = length(args) >= 4 ? parse(Float64, args[4]) : 18.0
    frame = length(args) >= 5 ? parse(Int, args[5]) : 1
    capture = length(args) >= 6 ? parse(Int, args[6]) : 1
    hydrophone = length(args) >= 7 ? parse(Int, args[7]) : 1
    early_stop = length(args) >= 8 ? parse(Bool, args[8]) : false
    tolerance = length(args) >= 9 ? parse(Float64, args[9]) : 0.0
    tolerance == 0.0 || throw(ArgumentError(
        "the DARIA-SPEED-02 gate rejects nonzero tolerance"))
    Threads.nthreads() == 1 || error("run with one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    candidate = load_candidate()
    case = B.registered_case(; configuration, capture, hydrophone, frame, snr_db)
    println((; case=(configuration, capture, hydrophone, frame, snr_db),
        reference_source=REFERENCE_SOURCE,
        candidate_source=CANDIDATE_SOURCE,
        julia_threads=Threads.nthreads(),
        blas_threads=BLAS.get_num_threads(),
        fftw_threads=FFTW.get_num_threads()))
    benchmark_pair(case, candidate; updates, repetitions,
        early_stop_on_accepted=early_stop, tolerance)
    nothing
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    ProfileDariaSpeedS6.main()
end
