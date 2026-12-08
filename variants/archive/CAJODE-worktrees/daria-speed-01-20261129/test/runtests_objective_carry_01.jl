using Test

include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_objective_carry_01.jl"))

const ObjectiveCarry01 = JointCBZTemporalObjectiveCarry01
const S6 = ObjectiveCarry01.S6

function objective_carry_fixture(;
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
    jc = ObjectiveCarry01.JC.Config(expected_variance_weight=0.8,
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        beta=beta, rho=rho)
    robust = ObjectiveCarry01.JR.RobustConfig(jc, 0.9)
    prior = ObjectiveCarry01.JT.TemporalPrior(
        ComplexF64[0.9+0.1im], Float64[0.25])
    config = ObjectiveCarry01.JT.TemporalConfig(robust, prior)
    initial_b = Float64.(fixed_bits)
    plan = ObjectiveCarry01.JC.prepare(checks, nbits)
    (; problem, initial_C=copy(C0), initial_b, config, plan)
end

function common_namedtuple_fields_equal(reference::NamedTuple,
                                        candidate::NamedTuple)
    all(key -> haskey(candidate, key) &&
        isequal(getproperty(reference, key), getproperty(candidate, key)),
        keys(reference))
end

function common_trace_fields_equal(reference, candidate)
    all(key -> key === :updates ||
        (haskey(candidate, key) && isequal(getproperty(reference, key),
            getproperty(candidate, key))), keys(reference)) || return false
    length(reference.updates) == length(candidate.updates) || return false
    all(common_namedtuple_fields_equal(left, right)
        for (left, right) in zip(reference.updates, candidate.updates))
end

function complete_state_equal(reference, candidate)
    isequal(reference.C, candidate.C) || return false
    isequal(reference.b, candidate.b) || return false
    isequal(reference.x, candidate.x) || return false
    reference.steps == candidate.steps || return false
    fieldnames(typeof(reference.parity)) ==
        fieldnames(typeof(candidate.parity)) || return false
    # The breakpoint arrays are intentionally uninitialized scratch storage;
    # compare every scientific field and every initialized parity workspace.
    parity_fields = filter(field -> field !== :projection_breakpoints &&
        field !== :projection_breakpoint_deltas,
        fieldnames(typeof(reference.parity)))
    all(field -> isequal(getfield(reference.parity, field),
        getfield(candidate.parity, field)), parity_fields)
end

function complete_result_equal(reference, candidate)
    complete_state_equal(reference.state, candidate.state) || return false
    isequal(reference.word, candidate.word) || return false
    reference.syndrome == candidate.syndrome || return false
    reference.known_bits_valid == candidate.known_bits_valid || return false
    reference.accepted == candidate.accepted || return false
    reference.numerical_status == candidate.numerical_status || return false
    reference.numerical_reason == candidate.numerical_reason || return false
    reference.numerical_failure_update ==
        candidate.numerical_failure_update || return false
    reference.termination_reason == candidate.termination_reason || return false
    isequal(reference.hard_word_history,
        candidate.hard_word_history) || return false
    isequal(reference.cache_counters, candidate.cache_counters) || return false
    isequal(reference.workspace_counters,
        candidate.workspace_counters) || return false
    common_trace_fields_equal(reference.trace, candidate.trace)
end

function solve_pair(fixture; kwargs...)
    common = (; plan=fixture.plan, config=fixture.config,
        channel_kkt_tolerance=1e-8,
        nonincrease_tolerance=1e-10,
        accept_word=_ -> false,
        early_stop_on_accepted=false,
        audit_systems=false, kwargs...)
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry01.SolveCache()
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., cache=reference_cache)
    candidate = ObjectiveCarry01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., cache=candidate_cache)
    (; reference, candidate, reference_cache, candidate_cache)
end

@testset "DARIA-OBJECTIVE-CARRY-01 1/10/50 exact controls" begin
    fixture = objective_carry_fixture()
    @test S6.JC.syndrome_weight(fixture.plan,
        fixture.problem.fixed_bits) > 0
    symbol_count = length(fixture.problem.locals)
    for updates in (1, 10, 50)
        solved = solve_pair(fixture; iterations=updates)
        reference = solved.reference
        candidate = solved.candidate
        carries = updates - 1

        @test complete_result_equal(reference, candidate)
        @test candidate.trace.iterations_run == updates
        @test candidate.trace.update_attempts == updates
        @test candidate.trace.acceptance_checks == 0
        @test candidate.trace.objective_carry_policy ==
            :previous_completed_after_update_scalar_with_callback_invalidation
        @test candidate.objective_carry_accounting_passed
        @test candidate.trace.objective_carry_accounting_passed
        @test candidate.objective_carry_counters ==
            candidate.trace.objective_carry_counters
        @test candidate.evaluation_counters ==
            candidate.trace.evaluation_counters

        carry = candidate.objective_carry_counters
        @test carry.start_objective_requests == updates
        @test carry.start_objective_carries == carries
        @test carry.start_objective_recomputations == 1
        @test carry.first_update_recomputations == 1
        @test carry.callback_invocations == 0
        @test carry.callback_invalidations == 0
        @test carry.callback_invalidated_recomputations == 0
        @test carry.pending_callback_invalidations == 0
        @test carry.completed_updates_after_carry == carries
        @test carry.completed_updates_after_recomputation == 1
        @test carry.failed_attempts_after_carry == 0
        @test carry.failed_attempts_after_recomputation == 0
        @test carry.request_accounting_passed
        @test carry.recompute_accounting_passed
        @test carry.outcome_accounting_passed

        reference_evaluation = S6.evaluation_record(
            solved.reference_cache)
        candidate_evaluation = candidate.evaluation_counters
        @test reference_evaluation.evaluation_cache_builds == 1
        @test candidate_evaluation.evaluation_cache_builds == 1
        @test reference_evaluation.weight_refills == 2updates
        @test candidate_evaluation.weight_refills == 2updates
        @test reference_evaluation.diagnostic_weight_refills == 6updates
        @test candidate_evaluation.diagnostic_weight_refills ==
            6updates - carries
        @test reference_evaluation.base_objective_evaluations == 6updates
        @test candidate_evaluation.base_objective_evaluations ==
            6updates - carries
        @test reference_evaluation.robust_objective_evaluations == 4updates
        @test candidate_evaluation.robust_objective_evaluations ==
            4updates - carries
        @test reference_evaluation.robust_surrogate_evaluations == 2updates
        @test candidate_evaluation.robust_surrogate_evaluations == 2updates
        @test reference_evaluation.temporal_evaluations == 6updates
        @test candidate_evaluation.temporal_evaluations ==
            6updates - carries
        @test reference_evaluation.symbol_refills ==
            15symbol_count * updates - symbol_count
        @test candidate_evaluation.symbol_refills ==
            15symbol_count * updates - symbol_count -
            2symbol_count * carries
        @test reference_evaluation.symbol_refills -
            candidate_evaluation.symbol_refills == 2symbol_count * carries
        @test candidate_evaluation.channel_buffer_resizes == 1

        for iteration in 2:updates
            @test isequal(candidate.trace.updates[iteration].before_b,
                candidate.trace.updates[iteration - 1].after_update)
        end
    end
end

@testset "DARIA-OBJECTIVE-CARRY-01 callback invalidation" begin
    valid_bits = BitVector([false, true, false, true, false, true])
    fixture = objective_carry_fixture(; fixed=trues(6), fixed_bits=valid_bits)
    @test S6.JC.syndrome_weight(fixture.plan, valid_bits) == 0

    solved = solve_pair(fixture; iterations=3,
        accept_word=_ -> false, early_stop_on_accepted=false)
    @test complete_result_equal(solved.reference, solved.candidate)
    carry = solved.candidate.objective_carry_counters
    @test carry.start_objective_requests == 3
    @test carry.start_objective_carries == 0
    @test carry.start_objective_recomputations == 3
    @test carry.first_update_recomputations == 1
    @test carry.callback_invocations == 3
    @test carry.callback_invalidations == 2
    @test carry.callback_invalidated_recomputations == 2
    @test carry.pending_callback_invalidations == 0
    @test carry.completed_updates_after_recomputation == 3
    @test solved.candidate.evaluation_counters ==
        S6.evaluation_record(solved.reference_cache)

    accepted = solve_pair(fixture; iterations=3,
        accept_word=_ -> true, early_stop_on_accepted=false)
    @test complete_result_equal(accepted.reference, accepted.candidate)
    @test accepted.candidate.accepted
    @test accepted.candidate.trace.iterations_run == 3
    @test accepted.candidate.objective_carry_counters.callback_invocations == 3
    @test accepted.candidate.objective_carry_counters.callback_invalidations == 2
    @test accepted.candidate.objective_carry_counters.start_objective_carries == 0

    stopped = solve_pair(fixture; iterations=3,
        accept_word=_ -> true, early_stop_on_accepted=true)
    @test complete_result_equal(stopped.reference, stopped.candidate)
    @test stopped.candidate.termination_reason == :crc_accepted
    @test stopped.candidate.trace.iterations_run == 1
    @test stopped.candidate.objective_carry_counters.callback_invocations == 1
    @test stopped.candidate.objective_carry_counters.callback_invalidations == 0
    @test stopped.candidate.objective_carry_counters.start_objective_carries == 0
end

@testset "DARIA-OBJECTIVE-CARRY-01 callback exception" begin
    fixture = objective_carry_fixture(;
        fixed=trues(6),
        fixed_bits=BitVector([false, true, false, true, false, true]))
    solved = solve_pair(fixture; iterations=3,
        accept_word=_ -> error("objective carry callback failure"),
        early_stop_on_accepted=false)
    @test complete_result_equal(solved.reference, solved.candidate)
    @test solved.candidate.numerical_status == :failed
    @test solved.candidate.numerical_reason == :acceptance_exception
    @test solved.candidate.termination_reason == :numerical_failure
    @test solved.candidate.trace.update_attempts == 1
    carry = solved.candidate.objective_carry_counters
    @test carry.callback_invocations == 1
    @test carry.callback_invalidations == 0
    @test carry.callback_invalidated_recomputations == 0
    @test carry.start_objective_recomputations == 1
    @test carry.start_objective_carries == 0
end

mutable struct ObjectiveCarryFailingTolerance <: Real
    conversions::Int
    fail_at::Int
end

function Base.Float64(value::ObjectiveCarryFailingTolerance)
    value.conversions += 1
    value.conversions >= value.fail_at ? -1.0 : 1e-10
end

@testset "DARIA-OBJECTIVE-CARRY-01 failed carried attempt" begin
    fixture = objective_carry_fixture()
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry01.SolveCache()
    common = (; plan=fixture.plan, config=fixture.config, iterations=3,
        channel_kkt_tolerance=1e-8,
        accept_word=_ -> false, early_stop_on_accepted=false,
        audit_systems=false)
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b; common...,
        nonincrease_tolerance=ObjectiveCarryFailingTolerance(0, 4),
        cache=reference_cache)
    candidate = ObjectiveCarry01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b; common...,
        nonincrease_tolerance=ObjectiveCarryFailingTolerance(0, 4),
        cache=candidate_cache)

    @test complete_result_equal(reference, candidate)
    @test candidate.numerical_status == :failed
    @test candidate.numerical_reason == :bit_surrogate_increase
    @test candidate.numerical_failure_update == 2
    @test candidate.trace.update_attempts == 2
    @test candidate.trace.iterations_run == 1
    carry = candidate.objective_carry_counters
    @test carry.start_objective_requests == 2
    @test carry.start_objective_recomputations == 1
    @test carry.start_objective_carries == 1
    @test carry.completed_updates_after_recomputation == 1
    @test carry.completed_updates_after_carry == 0
    @test carry.failed_attempts_after_carry == 1
    @test carry.failed_attempts_after_recomputation == 0
    @test carry.callback_invocations == 0
    @test carry.callback_invalidations == 0
    @test candidate.objective_carry_accounting_passed
end

@testset "DARIA-OBJECTIVE-CARRY-01 standalone step is SPEED-02" begin
    fixture = objective_carry_fixture()
    reference_state = S6.JC.initialize(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan)
    candidate_state = S6.JC.initialize(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan)
    reference_cache = S6.SolveCache()
    candidate_cache = ObjectiveCarry01.SolveCache()
    common = (; config=fixture.config, channel_kkt_tolerance=1e-8,
        nonincrease_tolerance=1e-10, audit_systems=false)
    reference = S6.step!(fixture.problem, reference_state, fixture.plan,
        reference_cache; common...)
    candidate = ObjectiveCarry01.step!(fixture.problem, candidate_state,
        fixture.plan, candidate_cache; common...)

    @test isequal(candidate, reference)
    @test complete_state_equal(reference_state, candidate_state)
    @test ObjectiveCarry01.cache_record(candidate_cache) ==
        S6.cache_record(reference_cache)
    @test ObjectiveCarry01.workspace_record(candidate_cache) ==
        S6.workspace_record(reference_cache)
    @test ObjectiveCarry01.evaluation_record(candidate_cache) ==
        S6.evaluation_record(reference_cache)
    carry = ObjectiveCarry01.carry_record(candidate_cache)
    @test carry.start_objective_requests == 0
    @test carry.start_objective_carries == 0
    @test carry.start_objective_recomputations == 0
    @test carry.callback_invocations == 0
    @test_throws ArgumentError ObjectiveCarry01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan, config=fixture.config, iterations=1,
        cache=candidate_cache)
end
