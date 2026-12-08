using Test

include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_terminal_c_elision_01.jl"))

const Elision01 = JointCBZTemporalTerminalCElision01
const S6 = Elision01.S6

function terminal_elision_fixture(;
        checks=[[1, 2, 3, 4], [3, 4, 5, 6]],
        fixed=trues(6),
        fixed_bits=BitVector([false, true, false, true, false, true]),
        initial_b=nothing)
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
    fixed = BitVector(fixed)
    fixed_bits = BitVector(fixed_bits)
    problem = (; y, C0, nbits, variances=[1.3, 1.1],
        locals=[local_problem(), local_problem()], fixed, fixed_bits,
        code=(; check_vars=checks))
    jc = Elision01.JC.Config(expected_variance_weight=0.8,
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        beta=0.8, rho=3.0)
    robust = Elision01.JR.RobustConfig(jc, 0.9)
    prior = Elision01.JT.TemporalPrior(
        ComplexF64[0.9+0.1im], Float64[0.25])
    config = Elision01.JT.TemporalConfig(robust, prior)
    initial_b = initial_b === nothing ? Float64.(fixed_bits) :
        Float64.(initial_b)
    plan = Elision01.JC.prepare(checks, nbits)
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

function solve_pair(fixture; kwargs...)
    common = (; plan=fixture.plan, config=fixture.config,
        channel_kkt_tolerance=1e-8, nonincrease_tolerance=1e-10,
        audit_systems=false, kwargs...)
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b; common...)
    candidate_cache = Elision01.SolveCache()
    candidate = Elision01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., cache=candidate_cache)
    (; reference, candidate, candidate_cache)
end

@testset "DARIA-TERMINAL-C-ELISION-01 accepted tail is code-side exact" begin
    fixture = terminal_elision_fixture()
    solved = solve_pair(fixture; iterations=1,
        accept_word=_ -> true, early_stop_on_accepted=true)
    reference = solved.reference
    candidate = solved.candidate

    @test candidate.accepted
    @test candidate.termination_reason == :crc_accepted
    @test candidate.numerical_status == :passed
    @test candidate.trace.iterations_run == reference.trace.iterations_run == 1
    @test candidate.trace.update_attempts == reference.trace.update_attempts == 1
    @test candidate.trace.first_accepted_iteration ==
        reference.trace.first_accepted_iteration == 1
    @test candidate.trace.first_valid_iteration ==
        reference.trace.first_valid_iteration == 1
    @test isequal(candidate.word, reference.word)
    @test candidate.syndrome == reference.syndrome == 0
    @test candidate.known_bits_valid == reference.known_bits_valid
    @test isequal(candidate.hard_word_history, reference.hard_word_history)
    @test isequal(candidate.state.b, reference.state.b)
    @test isequal(candidate.state.x, reference.state.x)
    @test isequal(candidate.state.parity.z, reference.state.parity.z)
    @test isequal(candidate.state.parity.dual,
        reference.state.parity.dual)
    @test !isequal(candidate.state.C, reference.state.C)

    terminal = only(candidate.trace.updates)
    @test terminal.completed
    @test terminal.completed_update == 1
    @test terminal.stopped_after == :terminal_channel_elision
    @test !terminal.channel_ran
    @test terminal.consensus_ran
    @test terminal.terminal_channel_elided
    @test !terminal.final_channel_stationarity_available
    @test !terminal.after_update_objective_available
    @test terminal.after_update === nothing
    @test terminal.after_update_terms === nothing
    @test terminal.pre_channel_word_valid
    @test terminal.pre_channel_acceptance_checked
    @test terminal.pre_channel_accepted
    @test terminal.pre_channel_acceptance_exception === nothing
    @test candidate.trace.terminal_channel_elisions == 1
    @test candidate.trace.channel_blocks_run == 0
    @test candidate.trace.terminal_channel_elided
    @test !candidate.trace.final_channel_stationarity_available
    @test !candidate.trace.final_after_update_objective_available
    @test !candidate.trace.conditional_channel_minimization
    @test candidate.trace.crc_role ==
        :strict_post_bit_terminal_channel_elision

    reference_eval = S6.evaluation_record(S6.SolveCache())
    candidate_eval = Elision01.evaluation_record(solved.candidate_cache)
    @test candidate_eval.evaluation_cache_builds == 1
    @test candidate_eval.weight_refills == 1
    @test candidate_eval.robust_objective_evaluations <
        reference.trace.update_attempts + 5
    @test reference_eval.evaluation_cache_builds == 0
end

@testset "DARIA-TERMINAL-C-ELISION-01 skips a poisoned channel and runs consensus" begin
    fixture = terminal_elision_fixture()
    candidate_state = Elision01.JC.initialize(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan)
    reference_state = deepcopy(candidate_state)
    original_z = copy(candidate_state.parity.z)
    original_dual = copy(candidate_state.parity.dual)
    candidate_state.parity.z .+= 0.125
    candidate_state.parity.dual .-= 0.075
    reference_state.parity.z .= candidate_state.parity.z
    reference_state.parity.dual .= candidate_state.parity.dual

    candidate_cache = Elision01.SolveCache()
    candidate_cache.base.channel.poisoned = true
    candidate = Elision01.step!(fixture.problem, candidate_state,
        fixture.plan, candidate_cache; config=fixture.config,
        channel_kkt_tolerance=1e-8, accept_word=_ -> true,
        early_stop_on_accepted=true)
    reference = S6.step!(fixture.problem, reference_state, fixture.plan,
        S6.SolveCache(); config=fixture.config,
        channel_kkt_tolerance=1e-8)

    @test candidate.completed
    @test candidate.terminal_channel_elided
    @test candidate_cache.base.channel.poisoned
    @test !candidate.channel_ran
    @test candidate.consensus_ran
    @test isequal(candidate_state.b, reference_state.b)
    @test isequal(candidate_state.x, reference_state.x)
    @test isequal(candidate_state.parity.z, reference_state.parity.z)
    @test isequal(candidate_state.parity.dual,
        reference_state.parity.dual)
    @test !isequal(candidate_state.parity.z, original_z)
    @test !isequal(candidate_state.parity.dual, original_dual)

    throwing_state = Elision01.JC.initialize(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        plan=fixture.plan)
    throwing_cache = S6.SolveCache()
    throwing_cache.base.channel.poisoned = true
    @test_throws ErrorException S6.step!(fixture.problem, throwing_state,
        fixture.plan, throwing_cache; config=fixture.config,
        channel_kkt_tolerance=1e-8)
end

@testset "DARIA-TERMINAL-C-ELISION-01 false certificate is exact SPEED-02" begin
    fixture = terminal_elision_fixture()
    solved = solve_pair(fixture; iterations=2,
        accept_word=_ -> false, early_stop_on_accepted=true)
    reference = solved.reference
    candidate = solved.candidate

    @test isequal(candidate.state.C, reference.state.C)
    @test isequal(candidate.state.b, reference.state.b)
    @test isequal(candidate.state.x, reference.state.x)
    @test isequal(candidate.state.parity.z, reference.state.parity.z)
    @test isequal(candidate.state.parity.dual,
        reference.state.parity.dual)
    @test isequal(candidate.word, reference.word)
    @test isequal(candidate.hard_word_history, reference.hard_word_history)
    @test candidate.accepted == reference.accepted
    @test candidate.numerical_status == reference.numerical_status
    @test candidate.termination_reason == reference.termination_reason
    @test isequal(candidate.cache_counters, reference.cache_counters)
    @test isequal(candidate.workspace_counters,
        reference.workspace_counters)
    @test common_trace_fields_equal(reference.trace, candidate.trace)
    @test candidate.trace.terminal_channel_elisions == 0
    @test candidate.trace.channel_blocks_run == 2
    @test !candidate.trace.terminal_channel_elided
    @test candidate.trace.final_channel_stationarity_available
    @test candidate.trace.final_after_update_objective_available
    @test all(update -> update.pre_channel_acceptance_checked,
        candidate.trace.updates)
    @test all(update -> !update.pre_channel_accepted,
        candidate.trace.updates)
end

@testset "DARIA-TERMINAL-C-ELISION-01 invalid word cannot elide" begin
    fixture = terminal_elision_fixture(fixed=falses(6),
        initial_b=[0.0, 1.0, 0.0, 1.0, 0.0, 0.0])
    reference_calls = Ref(0)
    candidate_calls = Ref(0)
    reference_accept = _ -> (reference_calls[] += 1; true)
    candidate_accept = _ -> (candidate_calls[] += 1; true)
    common = (; plan=fixture.plan, config=fixture.config, iterations=1,
        channel_kkt_tolerance=1e-8, nonincrease_tolerance=1e-10,
        early_stop_on_accepted=true, audit_systems=false)
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., accept_word=reference_accept)
    candidate = Elision01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., accept_word=candidate_accept)

    @test reference_calls[] == candidate_calls[] == 0
    @test reference.syndrome == candidate.syndrome == 1
    @test !candidate.accepted
    @test candidate.termination_reason == :iteration_budget_exhausted
    @test candidate.trace.channel_blocks_run == 1
    @test candidate.trace.terminal_channel_elisions == 0
    @test !only(candidate.trace.updates).pre_channel_word_valid
    @test !only(candidate.trace.updates).pre_channel_acceptance_checked
    @test isequal(candidate.state.C, reference.state.C)
    @test isequal(candidate.state.b, reference.state.b)
    @test isequal(candidate.state.x, reference.state.x)
    @test isequal(candidate.state.parity.z, reference.state.parity.z)
    @test isequal(candidate.state.parity.dual,
        reference.state.parity.dual)
    @test common_trace_fields_equal(reference.trace, candidate.trace)
end

@testset "DARIA-TERMINAL-C-ELISION-01 disabled early stop is exact SPEED-02" begin
    fixture = terminal_elision_fixture()
    reference_calls = Ref(0)
    candidate_calls = Ref(0)
    reference_accept = _ -> (reference_calls[] += 1; true)
    candidate_accept = _ -> (candidate_calls[] += 1; true)
    common = (; plan=fixture.plan, config=fixture.config, iterations=2,
        channel_kkt_tolerance=1e-8, nonincrease_tolerance=1e-10,
        early_stop_on_accepted=false, audit_systems=false)
    reference = S6.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., accept_word=reference_accept)
    candidate = Elision01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        common..., accept_word=candidate_accept)

    @test reference_calls[] == candidate_calls[] == 2
    @test isequal(candidate.state.C, reference.state.C)
    @test isequal(candidate.state.b, reference.state.b)
    @test isequal(candidate.state.x, reference.state.x)
    @test isequal(candidate.state.parity.z, reference.state.parity.z)
    @test isequal(candidate.state.parity.dual,
        reference.state.parity.dual)
    @test isequal(candidate.hard_word_history, reference.hard_word_history)
    @test candidate.accepted == reference.accepted
    @test candidate.trace.first_accepted_iteration ==
        reference.trace.first_accepted_iteration
    @test candidate.termination_reason == reference.termination_reason
    @test isequal(candidate.cache_counters, reference.cache_counters)
    @test isequal(candidate.workspace_counters,
        reference.workspace_counters)
    @test common_trace_fields_equal(reference.trace, candidate.trace)
    @test candidate.trace.terminal_channel_elisions == 0
    @test candidate.trace.channel_blocks_run == 2
    @test all(update -> !update.pre_channel_acceptance_checked,
        candidate.trace.updates)
end

@testset "DARIA-TERMINAL-C-ELISION-01 acceptance exception keeps full tail" begin
    fixture = terminal_elision_fixture()
    accept = _ -> error("registered acceptance failure")
    solved = solve_pair(fixture; iterations=1, accept_word=accept,
        early_stop_on_accepted=true)
    reference = solved.reference
    candidate = solved.candidate

    @test candidate.numerical_status == reference.numerical_status == :failed
    @test candidate.numerical_reason ==
        reference.numerical_reason == :acceptance_exception
    @test candidate.termination_reason ==
        reference.termination_reason == :numerical_failure
    @test candidate.trace.channel_blocks_run == 1
    @test candidate.trace.terminal_channel_elisions == 0
    @test only(candidate.trace.updates).channel_ran
    @test only(candidate.trace.updates).consensus_ran
    @test only(candidate.trace.updates).pre_channel_acceptance_exception ==
        reference.trace.exception
    @test isequal(candidate.state.C, reference.state.C)
    @test isequal(candidate.state.b, reference.state.b)
    @test isequal(candidate.state.x, reference.state.x)
    @test isequal(candidate.state.parity.z, reference.state.parity.z)
    @test isequal(candidate.state.parity.dual,
        reference.state.parity.dual)
    @test isequal(candidate.cache_counters, reference.cache_counters)
    @test isequal(candidate.workspace_counters,
        reference.workspace_counters)
    @test common_trace_fields_equal(reference.trace, candidate.trace)
end
