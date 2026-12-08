using Test

# Re-run the complete 416-test immediate-parent suite against this candidate.
# Config.frequency_weight defaults to zero, so these are exact F=0 regression
# tests of the candidate module rather than tolerance-only smoke tests.
const FP_ROBUST_REGRESSION_TEST = normpath(joinpath(
    @__DIR__, "..", "robust_pilot_temporal",
    "test_robust_pilot_temporal.jl"))
let source = read(FP_ROBUST_REGRESSION_TEST, String)
    source = replace(source,
        "robust_pilot_temporal_parity_admm.jl" =>
        "frequency_pilot_temporal_parity_admm.jl")
    include_string(Main, source, @__FILE__)
end

using LinearAlgebra
using Random
using SparseArrays

# Load the immediate robust pilot-temporal parent in the same frozen
# CoordinateADMM type universe for direct bitwise F=0 comparisons.
const FP_ROBUST_PARENT_SOURCE = normpath(joinpath(
    @__DIR__, "..", "robust_pilot_temporal",
    "robust_pilot_temporal_parity_admm.jl"))
module FrequencyRobustParentBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(FrequencyRobustParentBackend, FP_ROBUST_PARENT_SOURCE)
const FP_PARENT = FrequencyRobustParentBackend.LeastSquaresParityADMM

const FP_WEIGHT = 0.2
const FP_DELTA = 0.926

fp_config(; frequency_weight=FP_WEIGHT, temporal_weight=1.0,
          delta=FP_DELTA) =
    LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight),
        delta=Float64(delta),
        frequency_weight=Float64(frequency_weight))

fp_parent_config(; temporal_weight=1.0, delta=FP_DELTA) =
    FP_PARENT.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight), delta=Float64(delta))

"""Independent historical frequency energy and Wirtinger gradient."""
function fp_manual_frequency(problem, C; weight=FP_WEIGHT)
    per_symbol = zeros(Float64, length(problem.locals))
    raw_per_symbol = zeros(Float64, length(problem.locals))
    gradient = zeros(ComplexF64, size(C))
    used = Set{Int}()
    linear = LinearIndices(C)
    valid_edge_slots = 0
    for (symbol, local_problem) in enumerate(problem.locals)
        coefficient = Float64(weight) / problem.variances[symbol]
        raw = 0.0
        for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for response_slot in axes(C, 1)
                local_problem.neighbor_idx[response_slot, left] != 0 &&
                    local_problem.neighbor_idx[response_slot, right] != 0 ||
                    continue
                difference =
                    (C[response_slot, right, symbol] -
                     problem.C0[response_slot, right, symbol]) -
                    (C[response_slot, left, symbol] -
                     problem.C0[response_slot, left, symbol])
                raw += abs2(difference)
                gradient[response_slot, left, symbol] -=
                    coefficient * difference
                gradient[response_slot, right, symbol] +=
                    coefficient * difference
                push!(used, linear[response_slot, left, symbol])
                push!(used, linear[response_slot, right, symbol])
                valid_edge_slots += 1
            end
        end
        raw_per_symbol[symbol] = raw
        per_symbol[symbol] = coefficient * raw
    end
    (; value=sum(per_symbol), per_symbol, raw_per_symbol, gradient,
       used=sort!(collect(used)), valid_edge_slots)
end

"""
Independent dense frozen-weight system for robust observations, scaled anchor,
pilot-only temporal coupling, and the correction-frequency term.
"""
function fp_dense_channel_reference(problem, state, config, context, weights)
    base = rp_dense_channel_reference(
        problem, state, config, context, weights)
    normal = copy(base.normal)
    rhs = copy(base.rhs)
    mapping = base.mapping
    linear = LinearIndices(problem.C0)
    valid_edge_slots = 0
    for (symbol, local_problem) in enumerate(problem.locals)
        coefficient = config.frequency_weight / problem.variances[symbol]
        for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for response_slot in axes(problem.C0, 1)
                local_problem.neighbor_idx[response_slot, left] != 0 &&
                    local_problem.neighbor_idx[response_slot, right] != 0 ||
                    continue
                left_global = linear[response_slot, left, symbol]
                right_global = linear[response_slot, right, symbol]
                left_id = mapping.local_of[left_global]
                right_id = mapping.local_of[right_global]
                target = problem.C0[right_global] - problem.C0[left_global]
                normal[left_id, left_id] += coefficient
                normal[right_id, right_id] += coefficient
                normal[left_id, right_id] -= coefficient
                normal[right_id, left_id] -= coefficient
                rhs[left_id] -= coefficient * target
                rhs[right_id] += coefficient * target
                valid_edge_slots += 1
            end
        end
    end
    solution = Hermitian(normal) \ rhs
    residual = Hermitian(normal) * solution - rhs
    C = copy(problem.C0)
    for (position, global_index) in enumerate(mapping.indices)
        C[global_index] = solution[position]
    end
    (; C, normal, rhs, solution, residual,
       relative_residual=norm(residual) / max(1.0, norm(rhs)),
       mapping, valid_edge_slots)
end

function fp_common_trace_equal(candidate, parent)
    for name in propertynames(parent)
        hasproperty(candidate, name) || return false
        getproperty(candidate, name) == getproperty(parent, name) ||
            return false
    end
    true
end

@testset "frequency zero is the exact immediate-parent receiver" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    seeded = initial_state(fixture)
    initial_C = copy(seeded.state.C)
    initial_b = copy(seeded.state.b)
    candidate_plan = LS.prepare(problem)
    parent_plan = FP_PARENT.prepare(problem)
    candidate = LS.initialize(
        problem, copy(initial_C), copy(initial_b); plan=candidate_plan)
    parent = FP_PARENT.initialize(
        problem, copy(initial_C), copy(initial_b); plan=parent_plan)
    candidate_config = fp_config(frequency_weight=0.0)
    parent_config = fp_parent_config()

    @test candidate_config.frequency_weight == 0.0
    @test LS.augmented_objective(problem, candidate, candidate_plan;
        config=candidate_config) ==
        FP_PARENT.augmented_objective(problem, parent, parent_plan;
            config=parent_config)

    candidate_work = LS.bit_workspace(
        problem, candidate; config=candidate_config)
    parent_work = FP_PARENT.bit_workspace(
        problem, parent; config=parent_config)
    @test candidate_work.K == parent_work.K
    @test candidate_work.q == parent_work.q
    @test candidate_work.Kx == parent_work.Kx
    @test candidate_work.variance_concavity == parent_work.variance_concavity

    candidate_bit = LS.majorized_bit_block!(
        problem, candidate, candidate_plan;
        config=candidate_config, tolerance=0.0)
    parent_bit = FP_PARENT.majorized_bit_block!(
        problem, parent, parent_plan; config=parent_config, tolerance=0.0)
    @test candidate.b == parent.b
    @test candidate.x == parent.x
    @test candidate.parity.z == parent.parity.z
    @test candidate.parity.dual == parent.parity.dual
    @test candidate_bit == parent_bit

    candidate_channel = LS.channel_update!(problem, candidate;
        config=candidate_config, kkt_tolerance=1e-10)
    parent_channel = FP_PARENT.channel_update!(problem, parent;
        config=parent_config, kkt_tolerance=1e-10)
    @test candidate.C == parent.C
    @test candidate_channel == parent_channel

    candidate_solve = LS.solve(problem, initial_C, initial_b;
        plan=candidate_plan, config=candidate_config, iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    parent_solve = FP_PARENT.solve(problem, initial_C, initial_b;
        plan=parent_plan, config=parent_config, iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    @test candidate_solve.state.C == parent_solve.state.C
    @test candidate_solve.state.b == parent_solve.state.b
    @test candidate_solve.state.x == parent_solve.state.x
    @test candidate_solve.state.parity.z == parent_solve.state.parity.z
    @test candidate_solve.state.parity.dual == parent_solve.state.parity.dual
    @test candidate_solve.word == parent_solve.word
    @test candidate_solve.syndrome == parent_solve.syndrome
    @test candidate_solve.trace.updates == parent_solve.trace.updates
    @test fp_common_trace_equal(candidate_solve.trace, parent_solve.trace)
    @test candidate_solve.trace.frequency_weight == 0.0
    @test candidate_solve.trace.channel_smoothness_weight == 0.0
end

@testset "frequency energy, exact edge mask, and complex derivative" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    C = copy(problem.C0)
    valid = valid_channel_mask(problem)
    rng = Xoshiro(20261201)
    C[valid] .+= 0.04randn(rng, ComplexF64, count(valid))
    manual = fp_manual_frequency(problem, C)
    actual = LS.frequency_term(problem, C; weight=FP_WEIGHT)

    @test actual.value == sum(actual.per_symbol)
    @test isapprox(actual.value, manual.value; atol=3e-15, rtol=3e-15)
    @test isapprox(actual.per_symbol, manual.per_symbol;
        atol=3e-15, rtol=3e-15)
    @test isapprox(actual.raw_per_symbol, manual.raw_per_symbol;
        atol=3e-15, rtol=3e-15)
    @test actual.valid_edge_slots == manual.valid_edge_slots > 0
    @test actual.weight == FP_WEIGHT
    @test actual.correction_target == :C_minus_C0
    @test !actual.robust_weighted
    @test LS.frequency_term(problem, problem.C0).value == 0.0

    zero = LS.frequency_term(problem, C; weight=0.0)
    @test zero.value == 0.0
    @test all(iszero, zero.per_symbol)
    @test zero.raw_per_symbol == actual.raw_per_symbol
    @test zero.valid_edge_slots == actual.valid_edge_slots

    # Stored padding and invalid response slots are excluded exactly.
    poisoned = copy(C)
    poisoned[.!valid] .= 91.0 - 37.0im
    poisoned_value = LS.frequency_term(problem, poisoned)
    @test poisoned_value.value == actual.value
    @test poisoned_value.per_symbol == actual.per_symbol
    @test poisoned_value.valid_edge_slots == actual.valid_edge_slots

    # A common correction across every carrier is in the null space of F.
    common = copy(problem.C0)
    for symbol in axes(common, 3), response_slot in axes(common, 1)
        offset = ComplexF64(0.02symbol, -0.015response_slot)
        for carrier in problem.locals[symbol].active
            problem.locals[symbol].neighbor_idx[response_slot, carrier] == 0 &&
                continue
            common[response_slot, carrier, symbol] += offset
        end
    end
    @test LS.frequency_term(problem, common).value <= 64eps(Float64)

    h = 2e-6
    for linear_index in manual.used[1:min(8, length(manual.used))]
        plus = copy(C); minus = copy(C)
        plus[linear_index] += h; minus[linear_index] -= h
        numerical_real = (LS.frequency_term(problem, plus).value -
            LS.frequency_term(problem, minus).value) / (2h)
        plus = copy(C); minus = copy(C)
        plus[linear_index] += im * h; minus[linear_index] -= im * h
        numerical_imag = (LS.frequency_term(problem, plus).value -
            LS.frequency_term(problem, minus).value) / (2h)
        analytic = manual.gradient[linear_index]
        @test isapprox(numerical_real, 2real(analytic);
            atol=2e-9, rtol=2e-7)
        @test isapprox(numerical_imag, 2imag(analytic);
            atol=2e-9, rtol=2e-7)
    end

    @test_throws ArgumentError LS.frequency_term(problem, C; weight=-0.2)
    @test_throws ArgumentError LS.frequency_term(problem, C; weight=0.1)
    @test_throws ArgumentError LS.frequency_term(problem, C; weight=Inf)
    @test_throws ArgumentError LS.frequency_term(problem, C; weight=NaN)
    @test_throws DimensionMismatch LS.frequency_term(problem, C[:, :, 1:2])
    nonfinite = copy(C); nonfinite[first(manual.used)] = Inf + 0im
    @test_throws ArgumentError LS.frequency_term(problem, nonfinite)
end

@testset "frequency is counted once and is constant in the bit block" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    plan = initialized.plan
    state = initialized.state
    zero_config = fp_config(frequency_weight=0.0)
    frequency_config = fp_config()
    frequency = fp_manual_frequency(problem, state.C).value
    zero_objective = LS.augmented_objective(
        problem, state, plan; config=zero_config)
    frequency_objective = LS.augmented_objective(
        problem, state, plan; config=frequency_config)

    @test frequency > 0
    @test isapprox(frequency_objective.loss - zero_objective.loss,
        frequency; atol=3e-12, rtol=3e-13)
    @test isapprox(frequency_objective.terms.smoothness,
        frequency; atol=3e-12, rtol=3e-13)
    reconstructed = frequency_objective.terms.robust_fit +
        frequency_objective.terms.anchor +
        frequency_objective.terms.smoothness +
        frequency_objective.terms.binary +
        frequency_objective.terms.temporal +
        frequency_objective.terms.consensus
    @test isapprox(frequency_objective.loss, reconstructed;
        atol=3e-12, rtol=3e-13)

    rows = rp_manual_energies(problem, state.C, state.x, frequency_config)
    weights_a = [rows.active[row] ? 0.31 : 1.0
        for row in eachindex(rows.energies)]
    weights_b = [rows.active[row] ? 0.83 : 1.0
        for row in eachindex(rows.energies)]
    for weights in (weights_a, weights_b)
        q0 = LS.surrogate(
            problem, state, plan, weights; config=zero_config)
        qf = LS.surrogate(
            problem, state, plan, weights; config=frequency_config)
        @test isapprox(qf - q0, frequency; atol=3e-12, rtol=3e-13)
    end

    zero_state = deepcopy(state)
    frequency_state = deepcopy(state)
    zero_work = LS.bit_workspace(
        problem, zero_state; config=zero_config, weights=weights_a)
    frequency_work = LS.bit_workspace(
        problem, frequency_state; config=frequency_config, weights=weights_a)
    @test frequency_work.K == zero_work.K
    @test frequency_work.q == zero_work.q
    @test frequency_work.Kx == zero_work.Kx
    @test frequency_work.variance_concavity == zero_work.variance_concavity

    zero_bit = LS.majorized_bit_block!(problem, zero_state, plan;
        config=zero_config, tolerance=0.0)
    frequency_bit = LS.majorized_bit_block!(problem, frequency_state, plan;
        config=frequency_config, tolerance=0.0)
    @test frequency_state.b == zero_state.b
    @test frequency_state.x == zero_state.x
    @test frequency_state.C == zero_state.C
    @test frequency_state.parity.z == zero_state.parity.z
    @test frequency_state.parity.dual == zero_state.parity.dual
    @test isapprox(
        frequency_bit.surrogate_after - frequency_bit.frozen_weight_surrogate_before,
        zero_bit.surrogate_after - zero_bit.frozen_weight_surrogate_before;
        rtol=1e-13, atol=1e-12)
    @test frequency_bit.total_changed_coordinates ==
        zero_bit.total_changed_coordinates
    @test frequency_bit.certificate_passed
    @test frequency_bit.tangent_touch.passed
    @test frequency_bit.half_quadratic_majorization.passed
end

@testset "dense frequency channel equations, padding, and certificates" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    first_carrier = first(problem.locals[1].active)
    problem.y[first_carrier, 1] += 5.0 + 3.0im
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = fp_config()
    context = LS.pilot_temporal_context(problem, config)
    temporal_config = LS.temporal_config(problem, config; context)
    @test temporal_config.robust.jc.channel_smoothness_weight == FP_WEIGHT
    @test temporal_config.prior === context.prior

    rows = rp_manual_energies(problem, state.C, state.x, config)
    weights = [rows.active[row] ? rp_weight(rows.energies[row], config.delta) :
        1.0 for row in eachindex(rows.energies)]
    reference = fp_dense_channel_reference(
        problem, state, config, context, weights)
    manual_frequency = fp_manual_frequency(problem, reference.C)
    valid = valid_channel_mask(problem)
    state.C[.!valid] .= 13.0 - 7.0im
    before = LS.augmented_objective(problem, state, plan; config)
    before_q = LS.surrogate(problem, state, plan, weights; config)
    update = LS.channel_update!(problem, state;
        config, kkt_tolerance=1e-10)
    after = LS.augmented_objective(problem, state, plan; config)
    after_q = LS.surrogate(problem, state, plan, weights; config)

    @test reference.relative_residual <= 5e-12
    @test update.stationarity_passed
    @test update.conditional_surrogate_exact
    @test update.kkt_scope == :frozen_weight_quadratic_surrogate
    @test update.channel_smoothness_weight == FP_WEIGHT
    @test update.residual_checked_before_mutation
    @test update.full_array_padding_reset
    @test isapprox(state.C, reference.C; atol=1e-9, rtol=2e-11)
    @test state.C[.!valid] == problem.C0[.!valid]
    @test reference.valid_edge_slots == manual_frequency.valid_edge_slots
    @test isapprox(LS.frequency_term(problem, state.C).value,
        manual_frequency.value; atol=3e-12, rtol=3e-13)
    @test after_q <= before_q + 2e-10 * max(1.0, abs(before_q))
    @test after.loss <= after_q + 2e-10 * max(1.0, abs(after_q))
    @test isapprox(before_q, before.loss; atol=3e-10, rtol=3e-12)
end

@testset "registered trace, finite guards, and noise firewall" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    plan = initialized.plan
    config = fp_config()
    result = LS.solve(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan, config, iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    trace = result.trace

    @test result.numerical_status == :passed
    @test result.state.steps == 3
    @test length(trace.updates) == 3
    @test trace.algorithm ==
        :robust_pilot_temporal_frequency_majorized_parity_admm
    @test trace.formulation ==
        :experimental_route3_robust_pilot_temporal_frequency_majorized_bit_operator
    @test trace.frequency_weight == FP_WEIGHT
    @test trace.channel_smoothness_weight == FP_WEIGHT
    @test trace.frequency_objective_counted_once
    @test trace.frequency_observation_weighting == :unweighted
    @test trace.frequency_correction_target == :C_minus_C0
    @test trace.temporal_weight == 1.0
    @test trace.delta == FP_DELTA
    @test trace.temporal_noise_subtraction == :none
    @test !trace.temporal_noise_metadata_used
    @test trace.decoder_calls == trace.bp_calls == trace.minsum_calls == 0
    @test trace.weight_refreshes == 6
    @test trace.expected_weight_refreshes == 6
    @test trace.conditional_surrogate_exact
    @test all(update -> update.completed && update.channel_ran &&
        update.bit_nested_certificate_passed &&
        update.channel_nested_certificate_passed &&
        update.channel_smoothness_weight == FP_WEIGHT &&
        update.full_array_padding_reset, trace.updates)

    for bad_weight in (-0.2, 0.1, 0.20000000000000004, Inf, NaN)
        bad = fp_config(frequency_weight=bad_weight)
        @test_throws ArgumentError LS.objective(
            problem, initialized.state, plan; config=bad)
    end

    source = read(joinpath(
        @__DIR__, "frequency_pilot_temporal_parity_admm.jl"), String)
    @test !occursin("noise_power", source)
    @test !occursin("replay_noise", source)
    @test !occursin("truth_cache", source)
    @test !occursin("truth_word", source)
    @test !occursin("oracle", source)
end
