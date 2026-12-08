#!/usr/bin/env julia

"""
Compare the frozen temporal SPEED-S2 receiver at CAJODE commit dd474aa with
the implementation-only SPEED-S5 bit-CSC-cache candidate. This is a strict
development/equivalence harness; it does not write campaign receipts or launch
BER jobs.
"""
module ProfileDariaSpeedS5

using FFTW
using LinearAlgebra
using Statistics

include(joinpath(@__DIR__, "profile_paper_fill_case.jl"))
const B = ProfilePaperFillCase
const P = B.P

const FROZEN_S2_COMMIT = "dd474aa88f500ece98c0092eb171a8e06134fbec"
const CANDIDATE_SOURCE = get(ENV, "CAJODE_SPEED_S5_SOURCE",
    "/home/gabiel/Documents/GitHub/CAJODE-worktrees/" *
    "daria-speed-s5-20261124/src/current_routemap/" *
    "joint_cbz_temporal_speed_s5.jl")
const S5_CACHE_COUNTER_FIELDS = (
    :csc_pattern_builds,
    :csc_numeric_refills,
    :csc_compactions,
    :csc_stable_fast_refills,
    :csc_zero_pattern_rebuilds,
    :csc_topology_checks,
    :csc_poison_events,
    :csc_fallbacks,
    :csc_poisoned,
)

# Keep the candidate and frozen baseline in independent module/type stacks.
module CandidateStack end
isfile(CANDIDATE_SOURCE) || error(
    "SPEED-S5 candidate source is missing: $CANDIDATE_SOURCE")
Base.include(CandidateStack, CANDIDATE_SOURCE)
const CANDIDATE = CandidateStack.JointCBZTemporalSpeedS5

load_candidate() = CANDIDATE

function candidate_config(candidate, frozen)
    source_jc = frozen.robust.jc
    jc = candidate.JC.Config(
        expected_variance_weight=source_jc.expected_variance_weight,
        channel_anchor_weight=source_jc.channel_anchor_weight,
        channel_smoothness_weight=source_jc.channel_smoothness_weight,
        beta=source_jc.beta,
        rho=source_jc.rho)
    robust = candidate.JR.RobustConfig(jc, frozen.robust.delta)
    prior = candidate.JT.TemporalPrior(
        frozen.prior.gain, frozen.prior.precision)
    candidate.JT.TemporalConfig(robust, prior)
end

function solve_s5(case, candidate; updates=50,
                  early_stop_on_accepted=true)
    problem = case.problem
    plan = Base.invokelatest(candidate.JC.prepare, problem)
    registered = Base.invokelatest(
        P.Frozen.registered_config, case.backend, problem, case.noise_power)
    config = candidate_config(candidate, registered.config)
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

function _maximum_difference(left, right)
    axes(left) == axes(right) || return Inf
    isempty(left) && return 0.0
    maximum(abs, left .- right)
end

function _common_workspace_counters(result, label)
    counters = result.workspace_counters
    for field in (:bit_workspace_builds, :bit_workspace_refills)
        hasproperty(counters, field) || error(
            "$label workspace counters lack required field $field")
    end
    (; bit_workspace_builds=counters.bit_workspace_builds,
       bit_workspace_refills=counters.bit_workspace_refills)
end

function _s5_cache_diagnostics(result)
    counters = result.workspace_counters
    absent = filter(field -> !hasproperty(counters, field),
        S5_CACHE_COUNTER_FIELDS)
    isempty(absent) || error(
        "SPEED-S5 workspace counters lack cache diagnostics: $absent")
    diagnostics = NamedTuple{S5_CACHE_COUNTER_FIELDS}(
        map(field -> getproperty(counters, field), S5_CACHE_COUNTER_FIELDS))
    diagnostics.csc_poison_events == 0 || error(
        "SPEED-S5 cache poisoned during a registered replay: $diagnostics")
    diagnostics.csc_fallbacks == 0 || error(
        "SPEED-S5 cache fell back during a registered replay: $diagnostics")
    diagnostics.csc_poisoned === false || error(
        "SPEED-S5 cache ended poisoned: $diagnostics")
    refills = counters.bit_workspace_refills
    expected_pattern_builds = refills == 0 ? 0 : 1
    expected_numeric_refills = max(refills - 1, 0)
    diagnostics.csc_pattern_builds == expected_pattern_builds || error(
        "SPEED-S5 CSC pattern-build count is inconsistent: $diagnostics")
    diagnostics.csc_numeric_refills == expected_numeric_refills || error(
        "SPEED-S5 CSC numeric-refill count is inconsistent: $diagnostics")
    diagnostics.csc_stable_fast_refills +
        diagnostics.csc_zero_pattern_rebuilds ==
        diagnostics.csc_numeric_refills || error(
        "SPEED-S5 stable/rebuild refill counts are inconsistent: " *
        "$diagnostics")
    diagnostics.csc_compactions == diagnostics.csc_pattern_builds +
        diagnostics.csc_zero_pattern_rebuilds || error(
        "SPEED-S5 CSC compaction count is inconsistent: $diagnostics")
    diagnostics.csc_topology_checks == refills || error(
        "SPEED-S5 CSC topology-check count is inconsistent: $diagnostics")
    diagnostics
end

function _compare_scientific(left, right; left_label, right_label)
    left_parity, right_parity = left.state.parity, right.state.parity
    discrete = (;
        word=isequal(left.word, right.word),
        syndrome=isequal(left.syndrome, right.syndrome),
        known_bits_valid=isequal(
            left.known_bits_valid, right.known_bits_valid),
        accepted=isequal(left.accepted, right.accepted),
        numerical_status=isequal(
            left.numerical_status, right.numerical_status),
        numerical_reason=isequal(
            left.numerical_reason, right.numerical_reason),
        numerical_failure_update=isequal(
            left.numerical_failure_update, right.numerical_failure_update),
        termination_reason=isequal(
            left.termination_reason, right.termination_reason),
        hard_word_history=isequal(
            left.hard_word_history, right.hard_word_history),
        state_steps=isequal(left.state.steps, right.state.steps),
        total_updates=isequal(
            left_parity.total_updates, right_parity.total_updates),
        projection_calls=isequal(
            left_parity.projection_calls, right_parity.projection_calls),
        violated_facets=isequal(
            left_parity.violated_facets, right_parity.violated_facets),
        cache_counters=isequal(left.cache_counters, right.cache_counters),
        common_workspace_counters=isequal(
            _common_workspace_counters(left, left_label),
            _common_workspace_counters(right, right_label)))
    state_exact = (;
        C=isequal(left.state.C, right.state.C),
        b=isequal(left.state.b, right.state.b),
        x=isequal(left.state.x, right.state.x),
        parity_q=isequal(left_parity.q, right_parity.q),
        parity_z=isequal(left_parity.z, right_parity.z),
        parity_dual=isequal(left_parity.dual, right_parity.dual))
    state_max_abs = (;
        C=_maximum_difference(left.state.C, right.state.C),
        b=_maximum_difference(left.state.b, right.state.b),
        x=_maximum_difference(left.state.x, right.state.x),
        parity_q=_maximum_difference(left_parity.q, right_parity.q),
        parity_z=_maximum_difference(left_parity.z, right_parity.z),
        parity_dual=_maximum_difference(
            left_parity.dual, right_parity.dual))
    trace = B.compare_tree(left.trace, right.trace;
        path="trace", tolerance=0.0)
    all(values(discrete)) || error(
        "$left_label/$right_label discrete mismatch: $discrete")
    all(values(state_exact)) || error(
        "$left_label/$right_label state is not bitwise equal: " *
        "$state_exact; maximum differences=$state_max_abs")
    trace.passed || error(
        "$left_label/$right_label trace is not bitwise equal: " *
        "$(first(trace.mismatches))")
    (; passed=true, discrete, state_exact, state_max_abs,
       trace_max_abs=trace.max_abs)
end

function compare_results(s2, s5)
    scientific = _compare_scientific(s2, s5;
        left_label="SPEED-S2", right_label="SPEED-S5")
    diagnostics = (;
        s2_workspace=_common_workspace_counters(s2, "SPEED-S2"),
        s5_workspace=_common_workspace_counters(s5, "SPEED-S5"),
        s5_cache=_s5_cache_diagnostics(s5))
    report = (; scientific..., diagnostics)
    println((; equivalence=report))
    report
end

function compare_replay(reference, observed, label)
    report = _compare_scientific(reference, observed;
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
        "the registered SPEED-S5 gate is bitwise; tolerance must be 0.0"))
    repetitions >= 3 || throw(ArgumentError(
        "at least three repetitions are required for a timing median"))
    baseline() = B.solve_s2(case; updates, early_stop_on_accepted)
    optimized() = solve_s5(case, candidate; updates, early_stop_on_accepted)

    reference_s2 = summarize(@timed(baseline()), "s2-warmup-reference")
    reference_s5 = summarize(@timed(optimized()), "s5-warmup-reference")
    compare_results(reference_s2, reference_s5)

    s2_times, s5_times = Float64[], Float64[]
    s2_bytes, s5_bytes = Int[], Int[]
    for sample in 1:repetitions
        order = isodd(sample) ? (("s2", baseline), ("s5", optimized)) :
                                (("s5", optimized), ("s2", baseline))
        results = Dict{String,Any}()
        for (label, solver) in order
            GC.gc(true)
            timed = @timed solver()
            results[label] = timed.value
            push!(label == "s2" ? s2_times : s5_times, timed.time)
            push!(label == "s2" ? s2_bytes : s5_bytes, timed.bytes)
            println((; sample, label, seconds=timed.time,
                allocated_bytes=timed.bytes, gc_seconds=timed.gctime,
                updates=timed.value.trace.iterations_run,
                syndrome=timed.value.syndrome,
                workspace_counters=timed.value.workspace_counters))
        end
        compare_replay(reference_s2, results["s2"], "SPEED-S2")
        compare_replay(reference_s5, results["s5"], "SPEED-S5")
        compare_results(results["s2"], results["s5"])
    end
    summary = (; updates, repetitions, early_stop_on_accepted,
        s2_mean_allocated_bytes=mean(s2_bytes),
        s5_mean_allocated_bytes=mean(s5_bytes),
        allocation_ratio=mean(s5_bytes) / mean(s2_bytes),
        s2_median_seconds=median(s2_times),
        s5_median_seconds=median(s5_times),
        time_ratio=median(s5_times) / median(s2_times),
        s2_times, s5_times, s2_bytes, s5_bytes)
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
        "the registered SPEED-S5 gate rejects nonzero tolerance"))
    Threads.nthreads() == 1 || error("run with one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    candidate = load_candidate()
    case = B.registered_case(; configuration, capture, hydrophone, frame, snr_db)
    println((; case=(configuration, capture, hydrophone, frame, snr_db),
        frozen_s2_commit=FROZEN_S2_COMMIT,
        baseline_source=B.SPEED_S2_SOURCE,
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
    ProfileDariaSpeedS5.main()
end

