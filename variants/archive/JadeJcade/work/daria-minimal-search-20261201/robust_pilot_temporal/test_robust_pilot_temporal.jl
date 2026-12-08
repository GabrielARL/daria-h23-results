using Test

# Re-run the complete pilot-temporal parent suite against the robust module.
# The robust Config defaults to delta=Inf, so every inherited check is an exact
# regression test of the immediate parent rather than a tolerance comparison.
const PILOT_TEMPORAL_REGRESSION_TEST = normpath(joinpath(
    @__DIR__, "..", "pilot_temporal", "test_pilot_temporal.jl"))
let source = read(PILOT_TEMPORAL_REGRESSION_TEST, String)
    source = replace(source,
        "least_squares_pilot_temporal_parity_admm.jl" =>
        "robust_pilot_temporal_parity_admm.jl")
    include_string(Main, source, @__FILE__)
end

using LinearAlgebra
using Random
using SparseArrays

# Load the immediate parent in the same frozen CoordinateADMM type universe.
# This permits bitwise scientific-state comparisons at delta=Inf.
const PILOT_TEMPORAL_SOURCE = normpath(joinpath(
    @__DIR__, "..", "pilot_temporal",
    "least_squares_pilot_temporal_parity_admm.jl"))
module PilotTemporalParentBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(PilotTemporalParentBackend, PILOT_TEMPORAL_SOURCE)
const PARENT_LS = PilotTemporalParentBackend.LeastSquaresParityADMM

const RP_DELTA = 0.926

rp_config(; delta=RP_DELTA, temporal_weight=1.0) =
    LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight),
        delta=Float64(delta))

rp_parent_config(; temporal_weight=1.0) =
    PARENT_LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight))

@inline rp_huber(E, delta=RP_DELTA) =
    isinf(delta) ? Float64(E) :
    2.0 * Float64(E) /
        (1.0 + sqrt(1.0 + Float64(E) / Float64(delta)^2))

@inline rp_weight(E, delta=RP_DELTA) =
    isinf(delta) ? 1.0 :
    inv(sqrt(1.0 + Float64(E) / Float64(delta)^2))

@inline rp_dual(weight, delta=RP_DELTA) =
    isinf(delta) ? 0.0 :
    Float64(delta)^2 * (1.0 - Float64(weight))^2 / Float64(weight)

function rp_active_rows(problem)
    active = falses(length(problem.y))
    linear = LinearIndices(problem.y)
    for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active
            active[linear[carrier, symbol]] = true
        end
    end
    active
end

"""Independent standardized row energies, without candidate helpers."""
function rp_manual_energies(problem, C, x, config)
    energies = zeros(Float64, length(problem.y))
    physical = zeros(Float64, length(problem.y))
    expected = zeros(Float64, length(problem.y))
    linear = LinearIndices(problem.y)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, x)
        inverse_variance = inv(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            row_expected = 0.0
            for slot in axes(C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                response = C[slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                local_problem.symbol_slots[neighbor] == 0 && continue
                row_expected += config.expected_variance_weight *
                    abs2(response) *
                    CORE._joint_cz_expected_qpsk_variance(symbols[neighbor])
            end
            row = linear[carrier, symbol]
            physical[row] = inverse_variance *
                abs2(prediction - problem.y[carrier, symbol])
            expected[row] = inverse_variance * row_expected
            energies[row] = physical[row] + expected[row]
        end
    end
    (; energies, physical, expected, active=rp_active_rows(problem))
end

function rp_manual_objective(problem, state, plan, config; augmented)
    rows = rp_manual_energies(problem, state.C, state.x, config)
    fit = sum(rp_huber(rows.energies[row], config.delta)
        for row in eachindex(rows.energies) if rows.active[row])
    anchor = 0.0
    for symbol in axes(state.C, 3)
        anchor += config.lambda / problem.variances[symbol] *
            sum(abs2, @view(state.C[:, :, symbol]) .-
                @view(problem.C0[:, :, symbol]))
    end
    binary = sum(config.beta * state.b[bit] * (1.0 - state.b[bit])
        for bit in eachindex(state.b) if !problem.fixed[bit])
    consensus = augmented ? sum(0.5 * config.rho *
        (state.b[plan.parity.variables[edge]] - state.parity.z[edge] +
         state.parity.dual[edge])^2
        for edge in eachindex(plan.parity.variables)) : 0.0
    context = LS.pilot_temporal_context(problem, config)
    temporal = pt_manual_temporal(problem, state.C, context).value
    (; loss=fit + anchor + binary + temporal + consensus,
       fit, anchor, binary, temporal, consensus, rows)
end

function rp_manual_surrogate(problem, state, plan, config, weights;
                             augmented=true)
    manual = rp_manual_objective(problem, state, plan, config; augmented)
    fit = sum(weights[row] * manual.rows.energies[row] +
        rp_dual(weights[row], config.delta)
        for row in eachindex(weights) if manual.rows.active[row])
    fit + manual.anchor + manual.binary + manual.temporal + manual.consensus
end

function rp_state_with_bits(problem, template, plan, b)
    state = LS.initialize(problem, copy(template.C), copy(b); plan)
    state.parity.z .= template.parity.z
    state.parity.dual .= template.parity.dual
    state
end

function rp_weighted_fit_from_bits(problem, C, b, config, weights)
    x = 1.0 .- 2.0 .* b
    rows = rp_manual_energies(problem, C, x, config)
    sum(weights[row] * rows.energies[row]
        for row in eachindex(weights) if rows.active[row])
end

"""
Independent dense frozen-weight normal equations. Observation and EV rows are
weighted by w/v; the scaled anchor and pilot-only temporal prior are not.
"""
function rp_dense_channel_reference(problem, state, config, context, weights)
    mapping = pt_active_channel_map(problem)
    count = length(mapping.indices)
    normal = zeros(ComplexF64, count, count)
    rhs = zeros(ComplexF64, count)
    linear_C = LinearIndices(problem.C0)
    linear_y = LinearIndices(problem.y)

    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, state.x)
        anchor_weight = config.lambda / problem.variances[symbol]
        for carrier in local_problem.active
            row_weight = weights[linear_y[carrier, symbol]] /
                problem.variances[symbol]
            ids = Int[]
            row_symbols = ComplexF64[]
            row_variances = Float64[]
            for slot in axes(problem.C0, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                global_index = linear_C[slot, carrier, symbol]
                push!(ids, mapping.local_of[global_index])
                push!(row_symbols, symbols[neighbor])
                push!(row_variances,
                    local_problem.symbol_slots[neighbor] == 0 ? 0.0 :
                    1.0 - abs2(symbols[neighbor]))
            end
            for left in eachindex(ids)
                left_id = ids[left]
                global_index = mapping.indices[left_id]
                rhs[left_id] += row_weight * conj(row_symbols[left]) *
                    problem.y[carrier, symbol]
                rhs[left_id] += anchor_weight * problem.C0[global_index]
                for right in eachindex(ids)
                    normal[left_id, ids[right]] += row_weight *
                        conj(row_symbols[left]) * row_symbols[right]
                end
                normal[left_id, left_id] +=
                    row_weight * config.expected_variance_weight *
                        row_variances[left] + anchor_weight
            end
        end
    end

    for symbol in 1:length(problem.locals)-1
        this = problem.locals[symbol]
        next = problem.locals[symbol + 1]
        next_active = Set(next.active)
        gain = context.gain[symbol]
        precision = context.precision[symbol]
        for carrier in this.active
            carrier in next_active || continue
            for slot in axes(problem.C0, 1)
                this.neighbor_idx[slot, carrier] == 0 && continue
                next.neighbor_idx[slot, carrier] == 0 && continue
                this_id = mapping.local_of[linear_C[slot, carrier, symbol]]
                next_id = mapping.local_of[linear_C[slot, carrier, symbol + 1]]
                normal[this_id, this_id] += precision * abs2(gain)
                normal[next_id, next_id] += precision
                normal[this_id, next_id] -= precision * conj(gain)
                normal[next_id, this_id] -= precision * gain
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
       relative_residual=norm(residual) / max(1.0, norm(rhs)), mapping)
end

function rp_dense_gradient(problem, state, config, context, weights)
    reference = rp_dense_channel_reference(
        problem, state, config, context, weights)
    current = state.C[reference.mapping.indices]
    reference.normal * current - reference.rhs
end

@testset "pseudo-Huber scalar derivative and tangent majorant" begin
    delta = RP_DELTA
    for E in (0.0, 1e-6, 0.03, 0.7, 4.0, 80.0)
        @test LS.huber_fit(E, delta) == rp_huber(E, delta)
        @test LS.huber_weight(E, delta) == rp_weight(E, delta)
        weight = rp_weight(E, delta)
        @test LS.huber_dual(weight, delta) == rp_dual(weight, delta)
        @test isapprox(weight * E + rp_dual(weight, delta),
            rp_huber(E, delta); atol=4e-15, rtol=4e-15)
    end
    for E in (1e-4, 0.03, 0.7, 4.0, 80.0)
        step = 2e-6 * max(1.0, E)
        derivative = (rp_huber(E + step, delta) -
            rp_huber(E - step, delta)) / (2step)
        @test isapprox(derivative, rp_weight(E, delta);
            atol=3e-9, rtol=3e-8)
    end
    for E0 in (0.0, 0.2, 3.0, 40.0), E in (0.0, 0.1, 1.0, 10.0, 100.0)
        tangent = rp_huber(E0, delta) + rp_weight(E0, delta) * (E - E0)
        @test tangent + 2e-14 * max(1.0, abs(tangent)) >= rp_huber(E, delta)
    end
    @test LS.huber_fit(3.25, Inf) == 3.25
    @test LS.huber_weight(3.25, Inf) == 1.0
    @test LS.huber_dual(1.0, Inf) == 0.0
end

@testset "literal robust objective with unequal variances" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = rp_config()
    manual = rp_manual_objective(problem, state, plan, config; augmented=true)
    actual = LS.augmented_objective(problem, state, plan; config)

    @test isapprox(actual.loss, manual.loss; atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.robust_fit, manual.fit;
        atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.physical, sum(manual.rows.physical);
        atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.expected_variance,
        sum(manual.rows.expected); atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.quadratic_fit,
        sum(manual.rows.energies); atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.anchor, manual.anchor;
        atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.binary, manual.binary;
        atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.temporal, manual.temporal;
        atol=2e-11, rtol=3e-13)
    @test isapprox(actual.terms.consensus, manual.consensus;
        atol=2e-11, rtol=3e-13)
    reconstructed = actual.terms.robust_fit + actual.terms.anchor +
        actual.terms.binary + actual.terms.temporal + actual.terms.consensus
    @test isapprox(actual.loss, reconstructed; atol=3e-12, rtol=3e-13)
    @test abs(actual.loss - (actual.terms.robust_fit +
        actual.terms.physical + actual.terms.expected_variance +
        actual.terms.anchor + actual.terms.binary + actual.terms.temporal +
        actual.terms.consensus)) > 1e-6

    energies = fill(NaN, length(problem.y))
    LS.observation_energies!(energies, problem, state; config)
    @test isapprox(energies, manual.rows.energies;
        atol=2e-13, rtol=2e-13)
    @test all(iszero, energies[.!manual.rows.active])
end

@testset "weighted bit derivatives and nested majorization" begin
    fixture = small_fixture()
    problem = fixture.problem
    problem.variances .= 1.0
    initialized = initial_state(fixture)
    plan = initialized.plan
    b0 = [problem.fixed[bit] ? Float64(problem.fixed_bits[bit]) :
        (isodd(bit) ? 0.43 : 0.57) for bit in 1:problem.nbits]
    state = LS.initialize(problem, copy(initialized.state.C), b0; plan)
    config = rp_config(temporal_weight=0.0)
    manual_rows = rp_manual_energies(problem, state.C, state.x, config)
    weights = [manual_rows.active[row] ?
        rp_weight(manual_rows.energies[row], config.delta) : 1.0
        for row in eachindex(manual_rows.energies)]
    work = LS.bit_workspace(problem, state; config, weights)
    gradient = -2.0 .* (work.q .+ work.Kx)
    free = findall(.!problem.fixed)[1:min(4, count(.!problem.fixed))]
    h = 2e-6
    for bit in free
        plus = copy(state.b); plus[bit] += h
        minus = copy(state.b); minus[bit] -= h
        numerical = (rp_weighted_fit_from_bits(
            problem, state.C, plus, config, weights) -
            rp_weighted_fit_from_bits(
                problem, state.C, minus, config, weights)) / (2h)
        @test isapprox(numerical, gradient[bit]; atol=3e-7, rtol=3e-6)
    end
    hessian_step = 1e-4
    base_fit = rp_weighted_fit_from_bits(
        problem, state.C, state.b, config, weights)
    for left in free, right in free
        if left == right
            plus = copy(state.b); plus[left] += hessian_step
            minus = copy(state.b); minus[left] -= hessian_step
            numerical = (rp_weighted_fit_from_bits(
                    problem, state.C, plus, config, weights) - 2 * base_fit +
                rp_weighted_fit_from_bits(
                    problem, state.C, minus, config, weights)) /
                hessian_step^2
        else
            pp = copy(state.b); pp[left] += hessian_step; pp[right] += hessian_step
            pm = copy(state.b); pm[left] += hessian_step; pm[right] -= hessian_step
            mp = copy(state.b); mp[left] -= hessian_step; mp[right] += hessian_step
            mm = copy(state.b); mm[left] -= hessian_step; mm[right] -= hessian_step
            numerical = (rp_weighted_fit_from_bits(
                    problem, state.C, pp, config, weights) -
                rp_weighted_fit_from_bits(
                    problem, state.C, pm, config, weights) -
                rp_weighted_fit_from_bits(
                    problem, state.C, mp, config, weights) +
                rp_weighted_fit_from_bits(
                    problem, state.C, mm, config, weights)) /
                (4 * hessian_step^2)
        end
        @test isapprox(numerical, 4 * Matrix(work.K)[left, right];
            atol=2e-6, rtol=2e-5)
    end

    major = LS.majorizer(work.K, work.variance_concavity, problem.fixed)
    K_positive = Matrix(work.K) +
        Diagonal(0.5 .* work.variance_concavity)
    gap = Diagonal(major.D) - Symmetric(K_positive)
    @test minimum(eigvals(Symmetric(Matrix(gap)))) >=
        -256eps(Float64) * max(1.0, opnorm(K_positive, Inf))

    before_state = deepcopy(state)
    before_J = rp_manual_objective(
        problem, before_state, plan, config; augmented=true).loss
    before_Q = rp_manual_surrogate(
        problem, before_state, plan, config, weights; augmented=true)
    update = LS.majorized_bit_block!(
        problem, state, plan; config, tolerance=0.0)
    after_J = rp_manual_objective(
        problem, state, plan, config; augmented=true).loss
    after_Q = rp_manual_surrogate(
        problem, state, plan, config, weights; augmented=true)
    scale = max(1.0, abs(before_J), abs(before_Q), abs(after_Q))
    @test isapprox(before_Q, before_J; atol=2e-11, rtol=3e-13)
    @test after_J <= after_Q + 2e-10 * scale
    @test after_Q <= before_Q + 2e-10 * scale
    @test update.certificate_passed
    @test update.tangent_touch.passed
    @test update.half_quadratic_majorization.passed
    @test update.bit_kkt_scope == :frozen_weight_quadratic_surrogate
    @test !update.conditional_surrogate_exact
    @test state.C == before_state.C
    @test state.parity.z == before_state.parity.z
    @test state.parity.dual == before_state.parity.dual
    @test state.b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed])
end

@testset "weighted coupled channel uses unweighted anchor and temporal prior" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    # Force nonunit weights and a visible post-solve nonlinear gradient.
    first_carrier = first(problem.locals[1].active)
    problem.y[first_carrier, 1] += 5.0 + 3.0im
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = rp_config()
    context = LS.pilot_temporal_context(problem, config)
    rows = rp_manual_energies(problem, state.C, state.x, config)
    weights = [rows.active[row] ? rp_weight(rows.energies[row], config.delta) :
        1.0 for row in eachindex(rows.energies)]
    @test minimum(weights[rows.active]) < 0.5
    reference = rp_dense_channel_reference(
        problem, state, config, context, weights)
    valid = valid_channel_mask(problem)
    state.C[.!valid] .= 13.0 - 7.0im
    before_state = deepcopy(state)
    before_J = rp_manual_objective(
        problem, before_state, plan, config; augmented=true).loss
    before_Q = rp_manual_surrogate(
        problem, before_state, plan, config, weights; augmented=true)
    update = LS.channel_update!(problem, state; config,
        kkt_tolerance=1e-10)
    after_J = rp_manual_objective(
        problem, state, plan, config; augmented=true).loss
    after_Q = rp_manual_surrogate(
        problem, state, plan, config, weights; augmented=true)

    @test reference.relative_residual <= 5e-12
    @test update.stationarity_passed
    @test update.conditional_surrogate_exact
    @test update.kkt_scope == :frozen_weight_quadratic_surrogate
    @test !update.conditional_exact
    @test update.pseudo_huber_active
    @test !update.observation_weights_unit
    @test update.residual_checked_before_mutation
    @test update.full_array_padding_reset
    @test isapprox(state.C, reference.C; atol=1e-9, rtol=2e-11)
    @test state.C[.!valid] == problem.C0[.!valid]
    @test after_Q <= before_Q + 2e-10 * max(1.0, abs(before_Q))
    @test after_J <= after_Q + 2e-10 * max(1.0, abs(after_Q))
    @test isapprox(before_Q, before_J; atol=3e-10, rtol=3e-12)

    new_rows = rp_manual_energies(problem, state.C, state.x, config)
    new_weights = [new_rows.active[row] ?
        rp_weight(new_rows.energies[row], config.delta) : 1.0
        for row in eachindex(new_rows.energies)]
    frozen_gradient = rp_dense_gradient(
        problem, state, config, context, weights)
    nonlinear_gradient = rp_dense_gradient(
        problem, state, config, context, new_weights)
    @test norm(frozen_gradient) <= 2e-9 * max(1.0, norm(reference.rhs))
    @test norm(nonlinear_gradient) >
        1e-7 * max(1.0, norm(reference.rhs))
end

@testset "two eliminated-weight refreshes occur in b then C order" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = rp_config()
    work = LS.prepare_workspace(problem)
    before_rows = rp_manual_energies(problem, state.C, state.x, config)
    before_weights = [before_rows.active[row] ?
        rp_weight(before_rows.energies[row], config.delta) : 1.0
        for row in eachindex(before_rows.energies)]
    initial_C = copy(state.C)
    trace = LS.step!(problem, state, plan; config,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, workspace=work)
    channel_start_rows = rp_manual_energies(
        problem, initial_C, state.x, config)
    channel_start_weights = [channel_start_rows.active[row] ?
        rp_weight(channel_start_rows.energies[row], config.delta) : 1.0
        for row in eachindex(channel_start_rows.energies)]

    @test trace.completed
    @test trace.bit_weight_refresh.phase == :before_bit
    @test trace.channel_weight_refresh.phase == :before_channel
    @test trace.bit_weight_refresh.refresh_index == 1
    @test trace.channel_weight_refresh.refresh_index == 2
    @test work.robust_weight_refreshes == 2
    @test isapprox(trace.bit_weight_refresh.weight_sum,
        sum(before_weights[before_rows.active]); atol=3e-12, rtol=3e-13)
    @test isapprox(trace.channel_weight_refresh.weight_sum,
        sum(channel_start_weights[channel_start_rows.active]);
        atol=3e-12, rtol=3e-13)
    @test abs(trace.channel_weight_refresh.weight_sum -
        trace.bit_weight_refresh.weight_sum) > 100eps(Float64)
    @test trace.bit_tangent_touch.passed
    @test trace.bit_half_quadratic_majorization.passed
    @test trace.bit_nested_certificate_passed
    @test trace.conditional_surrogate_exact
    @test trace.kkt_scope == :frozen_weight_quadratic_surrogate
    @test state.b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed])
end

@testset "delta Inf is an exact immediate-parent regression" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    robust_plan = initialized.plan
    parent_plan = PARENT_LS.prepare(problem)
    robust = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan=robust_plan)
    parent = PARENT_LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan=parent_plan)
    robust_config = rp_config(delta=Inf)
    parent_config = rp_parent_config()

    robust_objective = LS.augmented_objective(
        problem, robust, robust_plan; config=robust_config)
    parent_objective = PARENT_LS.augmented_objective(
        problem, parent, parent_plan; config=parent_config)
    @test robust_objective.loss == parent_objective.loss
    for term in (:physical, :expected_variance, :anchor, :binary,
                 :temporal, :consensus)
        @test getproperty(robust_objective.terms, term) ==
            getproperty(parent_objective.terms, term)
    end
    @test robust_objective.terms.robust_fit ==
        robust_objective.terms.quadratic_fit

    robust_work = LS.bit_workspace(problem, robust; config=robust_config)
    parent_work = PARENT_LS.bit_workspace(problem, parent; config=parent_config)
    @test robust_work.K == parent_work.K
    @test robust_work.q == parent_work.q
    @test robust_work.Kx == parent_work.Kx
    @test robust_work.variance_concavity == parent_work.variance_concavity

    robust_bit = LS.majorized_bit_block!(
        problem, robust, robust_plan; config=robust_config, tolerance=0.0)
    parent_bit = PARENT_LS.majorized_bit_block!(
        problem, parent, parent_plan; config=parent_config, tolerance=0.0)
    @test robust.b == parent.b
    @test robust.x == parent.x
    @test robust_bit.before == parent_bit.before
    @test robust_bit.after == parent_bit.after
    @test robust_bit.surrogate_after == parent_bit.surrogate_after
    @test robust_bit.frozen_weight_surrogate_before == robust_bit.before
    @test robust_bit.frozen_weight_surrogate_after == robust_bit.after
    @test robust_bit.tangent_touch.passed
    @test robust_bit.half_quadratic_majorization.passed
    @test robust_bit.weight_refresh.weight_min == 1.0
    @test robust_bit.weight_refresh.weight_mean == 1.0

    robust_channel = LS.channel_update!(
        problem, robust; config=robust_config, kkt_tolerance=1e-10)
    parent_channel = PARENT_LS.channel_update!(
        problem, parent; config=parent_config, kkt_tolerance=1e-10)
    @test robust.C == parent.C
    @test robust_channel.maximum_absolute_kkt ==
        parent_channel.maximum_absolute_kkt
    @test robust_channel.maximum_relative_kkt ==
        parent_channel.maximum_relative_kkt
    @test robust_channel.stationarity_passed ==
        parent_channel.stationarity_passed

    initial_C, initial_b = copy(initialized.state.C), copy(initialized.state.b)
    robust_solve = LS.solve(problem, initial_C, initial_b;
        plan=robust_plan, config=robust_config, iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    parent_solve = PARENT_LS.solve(problem, initial_C, initial_b;
        plan=parent_plan, config=parent_config, iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    @test robust_solve.state.C == parent_solve.state.C
    @test robust_solve.state.b == parent_solve.state.b
    @test robust_solve.state.x == parent_solve.state.x
    @test robust_solve.state.parity.z == parent_solve.state.parity.z
    @test robust_solve.state.parity.dual == parent_solve.state.parity.dual
    @test robust_solve.word == parent_solve.word
    @test robust_solve.syndrome == parent_solve.syndrome
end

@testset "finite guards, fixed bits, and robust short-solve determinism" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    plan = initialized.plan
    config = rp_config()
    state = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan)

    for bad_delta in (0.0, -1.0, -Inf, NaN, 1.0)
        bad = LS.Config(lambda=4.0, beta=0.8,
            expected_variance_weight=1.0, rho=3.0,
            temporal_weight=1.0, delta=bad_delta)
        @test_throws ArgumentError LS.objective(problem, state, plan; config=bad)
    end
    weights = ones(length(problem.y))
    weights[first(findall(rp_active_rows(problem)))] = 0.0
    @test_throws ArgumentError LS.bit_workspace(
        problem, state; config, weights)
    weights .= 1.0
    weights[first(findall(rp_active_rows(problem)))] = NaN
    @test_throws ArgumentError LS.surrogate(
        problem, state, plan, weights; config)

    overflow_state = deepcopy(state)
    overflow_index = something(findfirst(valid_channel_mask(problem)))
    overflow_state.C[overflow_index] = floatmax(Float64) / 4
    overflow_workspace = LS.prepare_workspace(problem)
    @test_throws Exception LS.refresh_observation_weights!(
        overflow_workspace, problem, overflow_state, config;
        phase=:overflow_guard_test)

    initial_C, initial_b = copy(state.C), copy(state.b)
    first_run = LS.solve(problem, initial_C, initial_b; plan, config,
        iterations=3, bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    second_run = LS.solve(problem, initial_C, initial_b; plan, config,
        iterations=3, bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    @test first_run.numerical_status == :passed
    @test first_run.termination_reason == :iteration_budget_exhausted
    @test first_run.state.steps == 3
    @test length(first_run.trace.updates) == 3
    @test all(update -> update.completed &&
        update.bit_weight_refresh.refresh_index == 2 * update.attempt - 1 &&
        update.channel_weight_refresh.refresh_index == 2 * update.attempt,
        first_run.trace.updates)
    @test first_run.trace.weight_refreshes == 6
    @test first_run.trace.pseudo_huber_active
    @test first_run.trace.delta == RP_DELTA
    @test first_run.state.C == second_run.state.C
    @test first_run.state.b == second_run.state.b
    @test first_run.state.x == second_run.state.x
    @test first_run.state.parity.z == second_run.state.parity.z
    @test first_run.state.parity.dual == second_run.state.parity.dual
    @test first_run.word == second_run.word
    @test first_run.trace == second_run.trace
    @test first_run.state.b[problem.fixed] ==
        Float64.(problem.fixed_bits[problem.fixed])
    @test all(isfinite, first_run.state.C)
    @test all(isfinite, first_run.state.b)
end
