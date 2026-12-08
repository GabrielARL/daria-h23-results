using Test

# Frozen experiment card:
# experiments/DARIA-OBJECTIVE-CARRY-03.md
# SHA-256 5067bdb8b487a898f9656e07867630d0e5bcedf9dcc9927645c6810fd5fdfe82
# Candidate source SHA-256:
# 1b591c63947ff58c125c7fb243caa6824c72793804ba6f172b8df0cf6e5b023b
include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_objective_carry_03.jl"))

const ObjectiveCarry03 = JointCBZTemporalObjectiveCarry03
const S6 = ObjectiveCarry03.S6

function objective_carry_03_fixture(;
        fixed=BitVector([true, true, true, true, true, false]),
        fixed_bits=BitVector([false, true, false, true, false, false]),
        beta=0.0, rho=0.01)
    nbits = 6
    carriers = 3

    function local_problem()
        (; active=collect(1:carriers),
           fixed_symbols=zeros(ComplexF64, carriers),
           data_idx=collect(1:carriers),
           bit_indices=[1 3 5; 2 4 6],
           inner_mask=falses(nbits),
           inner_bits=falses(nbits),
           neighbor_idx=[1 2 3; 2 3 1],
           symbol_slots=collect(1:carriers),
           smooth_edges=[(1, 2), (2, 3)])
    end

    C0 = Array{ComplexF64}(undef, 2, carriers, 2)
    C0[:, :, 1] .= ComplexF64[
        0.8+0.2im  -0.3+0.7im   0.5-0.1im;
        0.1-0.4im   0.6+0.3im  -0.2+0.9im
    ]
    C0[:, :, 2] .= ComplexF64[
        0.7+0.1im  -0.2+0.6im   0.4-0.2im;
        0.2-0.3im   0.5+0.4im  -0.1+0.8im
    ]
    y = ComplexF64[
         0.2-0.1im   0.3+0.2im;
        -0.7+0.4im  -0.5+0.1im;
         0.5+0.6im   0.4+0.7im
    ]
    checks = [[1, 2, 3, 4], [3, 4, 5, 6]]
    fixed = BitVector(fixed)
    fixed_bits = BitVector(fixed_bits)
    problem = (; y, C0, nbits, variances=[1.3, 1.1],
        locals=[local_problem(), local_problem()], fixed, fixed_bits,
        code=(; check_vars=checks))
    jc = ObjectiveCarry03.JC.Config(expected_variance_weight=0.8,
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        beta=beta, rho=rho)
    robust = ObjectiveCarry03.JR.RobustConfig(jc, 0.9)
    prior = ObjectiveCarry03.JT.TemporalPrior(
        ComplexF64[0.9+0.1im], Float64[0.25])
    config = ObjectiveCarry03.JT.TemporalConfig(robust, prior)
    initial_b = Float64.(fixed_bits)
    plan = ObjectiveCarry03.JC.prepare(checks, nbits)
    (; problem, initial_C=copy(C0), initial_b, config, plan)
end

function objective_carry_03_solve_pair(fixture; kwargs...)
    common = (; plan=fixture.plan, config=fixture.config,
        channel_kkt_tolerance=1e-8,
        nonincrease_tolerance=1e-10,
        accept_word=objective_carry_03_reject,
        early_stop_on_accepted=false,
        audit_systems=false, kwargs...)
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry03.SolveCache()
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., cache=reference_cache)
    candidate = ObjectiveCarry03.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., cache=candidate_cache)
    (; reference, candidate, reference_cache, candidate_cache)
end

objective_carry_03_reject(::Any) = false
objective_carry_03_accept(::Any) = true

function objective_carry_03_state_equal(reference, candidate)
    typeof(reference) === typeof(candidate) || return false
    isequal(reference.C, candidate.C) || return false
    isequal(reference.b, candidate.b) || return false
    isequal(reference.x, candidate.x) || return false
    reference.steps == candidate.steps || return false
    typeof(reference.parity) === typeof(candidate.parity) || return false
    # These two projection buffers deliberately retain uninitialized entries
    # whenever a check needs no active-set projection. They are not receiver
    # state; every initialized/scientific parity field must still be exact.
    parity_fields = filter(field ->
        field !== :projection_breakpoints &&
        field !== :projection_breakpoint_deltas,
        fieldnames(typeof(reference.parity)))
    all(field -> isequal(getfield(reference.parity, field),
        getfield(candidate.parity, field)), parity_fields)
end

function objective_carry_03_all_parity_fields_equal(reference, candidate)
    typeof(reference) === typeof(candidate) || return false
    all(field -> isequal(getfield(reference, field),
        getfield(candidate, field)), fieldnames(typeof(reference)))
end

function objective_carry_03_assert_exact(reference, candidate)
    @test typeof(candidate) === typeof(reference)
    @test keys(candidate) == keys(reference)
    @test objective_carry_03_state_equal(reference.state, candidate.state)
    @test isequal(candidate.word, reference.word)
    @test candidate.syndrome == reference.syndrome
    @test candidate.known_bits_valid == reference.known_bits_valid
    @test candidate.accepted == reference.accepted
    @test candidate.numerical_status == reference.numerical_status
    @test candidate.numerical_reason == reference.numerical_reason
    @test candidate.numerical_failure_update ==
        reference.numerical_failure_update
    @test candidate.termination_reason == reference.termination_reason
    @test isequal(candidate.hard_word_history,
        reference.hard_word_history)
    @test isequal(candidate.cache_counters, reference.cache_counters)
    @test isequal(candidate.workspace_counters,
        reference.workspace_counters)

    @test typeof(candidate.trace) === typeof(reference.trace)
    @test keys(candidate.trace) == keys(reference.trace)
    @test isequal(candidate.trace, reference.trace)
    @test length(candidate.trace.updates) == length(reference.trace.updates)
    for (reference_update, candidate_update) in
            zip(reference.trace.updates, candidate.trace.updates)
        @test typeof(candidate_update) === typeof(reference_update)
        @test keys(candidate_update) == keys(reference_update)
        @test isequal(candidate_update, reference_update)
    end
    @test Base.summarysize(candidate) == Base.summarysize(reference)
    nothing
end

function objective_carry_03_word_valid(fixture, word)
    S6.JC.syndrome_weight(fixture.plan, word) == 0 || return false
    @inbounds for bit in eachindex(fixture.problem.fixed)
        fixture.problem.fixed[bit] &&
            word[bit] != fixture.problem.fixed_bits[bit] && return false
    end
    true
end

"""Carry opportunities reconstructed only from common hard-word history."""
function objective_carry_03_history_carries(fixture, result)
    next_attempts = max(result.trace.update_attempts - 1, 0)
    count_to_check = min(length(result.hard_word_history), next_attempts)
    count(index -> !objective_carry_03_word_valid(
        fixture, result.hard_word_history[index]), 1:count_to_check)
end

"""Infer carries for a successful solve from unmodified S6 counters."""
function objective_carry_03_successful_carries(fixture, result, cache;
                                                solve_invocations=1,
                                                validate_opportunities=true)
    @test result.numerical_status == :passed
    completed = result.trace.iterations_run
    evaluation = S6.evaluation_record(cache)
    inferred = (
        4completed - evaluation.robust_objective_evaluations,
        6completed - evaluation.base_objective_evaluations,
        6completed - evaluation.diagnostic_weight_refills,
        6completed - evaluation.temporal_evaluations)
    @test all(==(first(inferred)), inferred)
    carries = first(inferred)
    symbol_blocks = length(fixture.problem.locals)
    @test evaluation.symbol_refills == symbol_blocks *
        (15completed - solve_invocations - 2carries)
    validate_opportunities && @test objective_carry_03_history_carries(
        fixture, result) == carries
    carries
end

"""Infer a consumed carry even when its next attempt does not complete."""
function objective_carry_03_general_carries(fixture, result, cache;
                                            validate_opportunities=true)
    attempts = result.trace.update_attempts
    channel_blocks = count(update -> update.channel_ran,
        result.trace.updates)
    consensus_blocks = count(update -> update.consensus_ran,
        result.trace.updates)
    evaluation = S6.evaluation_record(cache)
    inferred = (
        2attempts + channel_blocks + consensus_blocks -
            evaluation.robust_objective_evaluations,
        4attempts + channel_blocks + consensus_blocks -
            evaluation.base_objective_evaluations,
        4attempts + channel_blocks + consensus_blocks -
            evaluation.diagnostic_weight_refills,
        4attempts + channel_blocks + consensus_blocks -
            evaluation.temporal_evaluations)
    @test all(==(first(inferred)), inferred)
    carries = first(inferred)
    validate_opportunities && @test objective_carry_03_history_carries(
        fixture, result) == carries
    carries
end

@testset "DARIA-OBJECTIVE-CARRY-03 structural and schema identity" begin
    @test ObjectiveCarry03.SolveCache === S6.SolveCache
    @test ObjectiveCarry03.EvaluationCache === S6.EvaluationCache
    for forbidden in (:ObjectiveCarryCounters, :ObjectiveCarryCache,
                      :CarryCounters, :carry_record)
        @test !isdefined(ObjectiveCarry03, forbidden)
    end

    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry03.SolveCache()
    @test typeof(candidate_cache) === typeof(reference_cache)
    @test fieldnames(typeof(candidate_cache)) ==
        fieldnames(typeof(reference_cache))
    @test Base.summarysize(candidate_cache) ==
        Base.summarysize(reference_cache)

    fixture = objective_carry_03_fixture()
    solved = objective_carry_03_solve_pair(fixture; iterations=1)
    objective_carry_03_assert_exact(solved.reference, solved.candidate)
    @test typeof(solved.candidate_cache) === typeof(solved.reference_cache)
    @test Base.summarysize(solved.candidate_cache) ==
        Base.summarysize(solved.reference_cache)
    @test ObjectiveCarry03.cache_record(solved.candidate_cache) ==
        S6.cache_record(solved.reference_cache)
    @test ObjectiveCarry03.workspace_record(solved.candidate_cache) ==
        S6.workspace_record(solved.reference_cache)
end

@testset "DARIA-OBJECTIVE-CARRY-03 1/10/50 exact trajectories" begin
    fixture = objective_carry_03_fixture()
    @test S6.JC.syndrome_weight(fixture.plan,
        fixture.problem.fixed_bits) > 0
    for updates in (1, 10, 50)
        solved = objective_carry_03_solve_pair(fixture; iterations=updates)
        objective_carry_03_assert_exact(
            solved.reference, solved.candidate)
        @test objective_carry_03_all_parity_fields_equal(
            solved.reference.state.parity, solved.candidate.state.parity)

        @test solved.candidate.trace.iterations_run == updates
        @test solved.candidate.trace.update_attempts == updates
        @test solved.candidate.trace.acceptance_checks == 0
        @test objective_carry_03_successful_carries(fixture,
            solved.reference, solved.reference_cache;
            validate_opportunities=false) == 0
        @test objective_carry_03_history_carries(
            fixture, solved.reference) == updates - 1
        @test objective_carry_03_successful_carries(fixture,
            solved.candidate, solved.candidate_cache) == updates - 1

        candidate_evaluation = ObjectiveCarry03.evaluation_record(
            solved.candidate_cache)
        @test candidate_evaluation.weight_refills == 2updates
        @test candidate_evaluation.robust_surrogate_evaluations == 2updates
        @test candidate_evaluation.robust_objective_evaluations ==
            4updates - (updates - 1)
        @test candidate_evaluation.base_objective_evaluations ==
            6updates - (updates - 1)
        @test candidate_evaluation.diagnostic_weight_refills ==
            6updates - (updates - 1)
        @test candidate_evaluation.temporal_evaluations ==
            6updates - (updates - 1)
        for iteration in 2:updates
            @test isequal(
                solved.candidate.trace.updates[iteration].before_b,
                solved.candidate.trace.updates[iteration - 1].after_update)
        end
    end
end

@testset "DARIA-OBJECTIVE-CARRY-03 callback invalidation" begin
    valid_bits = BitVector([false, true, false, true, false, true])
    fixture = objective_carry_03_fixture(;
        fixed=trues(6), fixed_bits=valid_bits)
    @test S6.JC.syndrome_weight(fixture.plan, valid_bits) == 0

    rejected = objective_carry_03_solve_pair(fixture; iterations=3,
        accept_word=objective_carry_03_reject,
        early_stop_on_accepted=false)
    objective_carry_03_assert_exact(rejected.reference, rejected.candidate)
    @test rejected.candidate.trace.acceptance_checks == 3
    @test objective_carry_03_general_carries(fixture,
        rejected.candidate, rejected.candidate_cache) == 0
    @test ObjectiveCarry03.evaluation_record(rejected.candidate_cache) ==
        S6.evaluation_record(rejected.reference_cache)

    accepted = objective_carry_03_solve_pair(fixture; iterations=3,
        accept_word=objective_carry_03_accept,
        early_stop_on_accepted=false)
    objective_carry_03_assert_exact(accepted.reference, accepted.candidate)
    @test accepted.candidate.accepted
    @test accepted.candidate.trace.iterations_run == 3
    @test accepted.candidate.trace.acceptance_checks == 3
    # Preserve the SPEED-02 record exactly: with early stopping disabled it
    # stores the most recent accepted iteration despite the historical name.
    @test accepted.candidate.trace.first_accepted_iteration == 3
    @test objective_carry_03_general_carries(fixture,
        accepted.candidate, accepted.candidate_cache) == 0
    @test ObjectiveCarry03.evaluation_record(accepted.candidate_cache) ==
        S6.evaluation_record(accepted.reference_cache)

    stopped = objective_carry_03_solve_pair(fixture; iterations=3,
        accept_word=objective_carry_03_accept,
        early_stop_on_accepted=true)
    objective_carry_03_assert_exact(stopped.reference, stopped.candidate)
    @test stopped.candidate.accepted
    @test stopped.candidate.termination_reason == :crc_accepted
    @test stopped.candidate.trace.iterations_run == 1
    @test stopped.candidate.trace.update_attempts == 1
    @test stopped.candidate.trace.acceptance_checks == 1
    @test objective_carry_03_general_carries(fixture,
        stopped.candidate, stopped.candidate_cache) == 0
end

@testset "DARIA-OBJECTIVE-CARRY-03 callback exception" begin
    valid_bits = BitVector([false, true, false, true, false, true])
    fixture = objective_carry_03_fixture(;
        fixed=trues(6), fixed_bits=valid_bits)
    throwing_callback = _ -> error("objective carry callback failure")
    solved = objective_carry_03_solve_pair(fixture; iterations=3,
        accept_word=throwing_callback, early_stop_on_accepted=false)

    objective_carry_03_assert_exact(solved.reference, solved.candidate)
    @test solved.candidate.numerical_status == :failed
    @test solved.candidate.numerical_reason == :acceptance_exception
    @test solved.candidate.termination_reason == :numerical_failure
    @test solved.candidate.trace.update_attempts == 1
    @test solved.candidate.trace.acceptance_checks == 1
    @test objective_carry_03_general_carries(fixture,
        solved.candidate, solved.candidate_cache) == 0
end

@testset "DARIA-OBJECTIVE-CARRY-03 opaque callback mutation" begin
    valid_bits = BitVector([false, true, false, true, false, true])
    reference_fixture = objective_carry_03_fixture(;
        fixed=trues(6), fixed_bits=valid_bits)
    candidate_fixture = objective_carry_03_fixture(;
        fixed=trues(6), fixed_bits=valid_bits)
    reference_calls = Ref(0)
    candidate_calls = Ref(0)
    function reference_callback(_)
        reference_calls[] += 1
        scale = reference_calls[]
        reference_fixture.problem.y[1, 1] +=
            ComplexF64(1e-3scale, -2e-3scale)
        false
    end
    function candidate_callback(_)
        candidate_calls[] += 1
        scale = candidate_calls[]
        candidate_fixture.problem.y[1, 1] +=
            ComplexF64(1e-3scale, -2e-3scale)
        false
    end
    common = (; iterations=3, channel_kkt_tolerance=1e-8,
        nonincrease_tolerance=1e-10, early_stop_on_accepted=false,
        audit_systems=false)
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry03.SolveCache()
    reference = S6.solve(reference_fixture.problem,
        reference_fixture.initial_C, reference_fixture.initial_b;
        plan=reference_fixture.plan, config=reference_fixture.config,
        accept_word=reference_callback, cache=reference_cache, common...)
    candidate = ObjectiveCarry03.solve(candidate_fixture.problem,
        candidate_fixture.initial_C, candidate_fixture.initial_b;
        plan=candidate_fixture.plan, config=candidate_fixture.config,
        accept_word=candidate_callback, cache=candidate_cache, common...)

    @test reference_calls[] == candidate_calls[] == 3
    @test isequal(reference_fixture.problem.y,
        candidate_fixture.problem.y)
    objective_carry_03_assert_exact(reference, candidate)
    @test objective_carry_03_general_carries(candidate_fixture,
        candidate, candidate_cache) == 0
    @test ObjectiveCarry03.evaluation_record(candidate_cache) ==
        S6.evaluation_record(reference_cache)
end

mutable struct ObjectiveCarry03FailingTolerance <: Real
    conversions::Int
    fail_at::Int
end

function Base.Float64(value::ObjectiveCarry03FailingTolerance)
    value.conversions += 1
    value.conversions >= value.fail_at ? -1.0 : 1e-10
end

@testset "DARIA-OBJECTIVE-CARRY-03 failed carried attempt" begin
    fixture = objective_carry_03_fixture()
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry03.SolveCache()
    common = (; plan=fixture.plan, config=fixture.config, iterations=3,
        channel_kkt_tolerance=1e-8,
        accept_word=objective_carry_03_reject,
        early_stop_on_accepted=false, audit_systems=false)
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b; common...,
        nonincrease_tolerance=ObjectiveCarry03FailingTolerance(0, 4),
        cache=reference_cache)
    candidate = ObjectiveCarry03.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b; common...,
        nonincrease_tolerance=ObjectiveCarry03FailingTolerance(0, 4),
        cache=candidate_cache)

    objective_carry_03_assert_exact(reference, candidate)
    @test candidate.numerical_status == :failed
    @test candidate.numerical_reason == :bit_surrogate_increase
    @test candidate.numerical_failure_update == 2
    @test candidate.trace.update_attempts == 2
    @test candidate.trace.iterations_run == 1
    @test candidate.trace.updates[2].channel_ran == false
    @test candidate.trace.updates[2].consensus_ran == false
    @test objective_carry_03_general_carries(
        fixture, reference, reference_cache;
        validate_opportunities=false) == 0
    @test objective_carry_03_history_carries(fixture, reference) == 1
    @test objective_carry_03_general_carries(
        fixture, candidate, candidate_cache) == 1
end

@testset "DARIA-OBJECTIVE-CARRY-03 standalone step is SPEED-02" begin
    fixture = objective_carry_03_fixture()
    reference_state = S6.JC.initialize(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan)
    candidate_state = S6.JC.initialize(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan)
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry03.SolveCache()
    common = (; config=fixture.config, channel_kkt_tolerance=1e-8,
        nonincrease_tolerance=1e-10, audit_systems=false)
    reference = S6.step!(fixture.problem, reference_state, fixture.plan,
        reference_cache; common...)
    candidate = ObjectiveCarry03.step!(fixture.problem, candidate_state,
        fixture.plan, candidate_cache; common...)

    @test typeof(candidate) === typeof(reference)
    @test keys(candidate) == keys(reference)
    @test isequal(candidate, reference)
    @test objective_carry_03_state_equal(reference_state, candidate_state)
    @test ObjectiveCarry03.cache_record(candidate_cache) ==
        S6.cache_record(reference_cache)
    @test ObjectiveCarry03.workspace_record(candidate_cache) ==
        S6.workspace_record(reference_cache)
    @test ObjectiveCarry03.evaluation_record(candidate_cache) ==
        S6.evaluation_record(reference_cache)
    @test Base.summarysize(candidate_cache) ==
        Base.summarysize(reference_cache)
end

function objective_carry_03_reference_no_carry(fixture)
    S6.solve(fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan, config=fixture.config, iterations=3,
        channel_kkt_tolerance=1e-8, nonincrease_tolerance=1e-10,
        accept_word=objective_carry_03_reject,
        early_stop_on_accepted=false, cache=S6.SolveCache(),
        audit_systems=false)
end

function objective_carry_03_candidate_no_carry(fixture)
    ObjectiveCarry03.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan, config=fixture.config, iterations=3,
        channel_kkt_tolerance=1e-8, nonincrease_tolerance=1e-10,
        accept_word=objective_carry_03_reject,
        early_stop_on_accepted=false, cache=ObjectiveCarry03.SolveCache(),
        audit_systems=false)
end

function objective_carry_03_measure_no_carry_allocations(fixture,
                                                         repetitions)
    reference = Vector{Int}(undef, repetitions)
    candidate = Vector{Int}(undef, repetitions)
    for repetition in 1:repetitions
        GC.gc()
        reference[repetition] =
            @allocated objective_carry_03_reference_no_carry(fixture)
        GC.gc()
        candidate[repetition] =
            @allocated objective_carry_03_candidate_no_carry(fixture)
    end
    (; reference, candidate)
end

@testset "DARIA-OBJECTIVE-CARRY-03 warmed no-carry allocation gate" begin
    valid_bits = BitVector([false, true, false, true, false, true])
    fixture = objective_carry_03_fixture(;
        fixed=trues(6), fixed_bits=valid_bits)

    # Compile both complete paths before measuring. Every completed update has
    # a valid word, so the callback invalidates candidate carry state.
    reference_warm = objective_carry_03_reference_no_carry(fixture)
    candidate_warm = objective_carry_03_candidate_no_carry(fixture)
    reference_warm = objective_carry_03_reference_no_carry(fixture)
    candidate_warm = objective_carry_03_candidate_no_carry(fixture)
    objective_carry_03_assert_exact(reference_warm, candidate_warm)
    @test reference_warm.trace.acceptance_checks == 3
    @test candidate_warm.trace.acceptance_checks == 3

    measurements = objective_carry_03_measure_no_carry_allocations(
        fixture, 5)
    @test minimum(measurements.candidate) <=
        minimum(measurements.reference)
    @info "DARIA-OBJECTIVE-CARRY-03 no-carry allocations" reference=measurements.reference candidate=measurements.candidate
end
