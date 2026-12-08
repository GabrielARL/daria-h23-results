using Test

# Re-run the complete normalized-anchor suite against this candidate.  Keeping
# the suite as an executable dependency makes these exactly the 63 checks that
# certified the objective, bit derivatives, and channel solve of the immediate
# parent experiment rather than a hand-copied approximation of them.
const SCALED_REGRESSION_TEST = normpath(joinpath(
    @__DIR__, "..", "scaled_anchor", "test_scaled_anchor.jl"))
let source = read(SCALED_REGRESSION_TEST, String)
    source = replace(source,
        "least_squares_scaled_anchor_parity_admm.jl" =>
        "least_squares_majorized_parity_admm.jl")
    include_string(Main, source, @__FILE__)
end

using LinearAlgebra
using SparseArrays

# Load the exact retained receiver operator in its own namespace.  It has a
# separate copy of the coordinate/parity types, so its Plan and ParityState are
# initialized independently below while all numerical inputs are shared.
const FROZEN_TEMPORAL_RECEIVER_SOURCE = joinpath(
    FROZEN_DARIA_ROOT, "src", "current_routemap",
    "joint_cbz_temporal_receiver.jl")
module FrozenTemporalBackend end
Base.include(FrozenTemporalBackend, FROZEN_TEMPORAL_RECEIVER_SOURCE)
const FROZEN_RX = FrozenTemporalBackend.JointCBZTemporalReceiver

# Load the immediate parent source in the same frozen coordinate type universe
# for a direct channel-block identity check.
const SCALED_SOURCE = normpath(joinpath(
    @__DIR__, "..", "scaled_anchor",
    "least_squares_scaled_anchor_parity_admm.jl"))
module ScaledAnchorBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(ScaledAnchorBackend, SCALED_SOURCE)
const SCALED_LS = ScaledAnchorBackend.LeastSquaresParityADMM

function active_config(solver=LS)
    solver.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0)
end

function manual_surrogate_after(problem, state, plan, config, before,
                                b0, gradient, curvature, z0, dual0)
    value = before
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        delta = state.b[bit] - b0[bit]
        value += gradient[bit] * delta +
            0.5 * curvature[bit] * delta^2
        value += config.beta * (
            state.b[bit] * (1.0 - state.b[bit]) -
            b0[bit] * (1.0 - b0[bit]))
        for edge in plan.variable_edges[bit]
            old_residual = b0[bit] - z0[edge] + dual0[edge]
            new_residual = state.b[bit] - z0[edge] + dual0[edge]
            value += 0.5 * config.rho *
                (new_residual^2 - old_residual^2)
        end
    end
    value
end

@testset "retained Gershgorin/Jacobi operator equivalence" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state, plan =
        fixture.problem, initialized.state, initialized.plan
    config = active_config()
    workspace = LS.bit_workspace(problem, state; config)

    actual_major = LS.majorizer(
        workspace.K, workspace.variance_concavity, problem.fixed)
    frozen_major = FROZEN_RX.majorizer(
        workspace.K, workspace.variance_concavity, problem.fixed)
    @test actual_major.D == frozen_major.D
    @test actual_major.h == frozen_major.h
    @test actual_major.diagonal_pos == frozen_major.diagonal_pos
    @test actual_major.off_diagonal == frozen_major.off_diagonal
    @test actual_major.zeroed_curvatures ==
        frozen_major.zeroed_curvatures

    gradient = -2.0 .* (workspace.q .+ workspace.Kx)
    b0 = copy(state.b)
    candidate_b = copy(b0)
    candidate_update = LS.bit_update!(
        candidate_b, b0, gradient, actual_major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=config.rho, beta=config.beta)

    frozen_plan = FROZEN_RX.JC.prepare(problem)
    frozen_state = FROZEN_RX.JC.initialize(
        problem, copy(state.C), copy(b0); plan=frozen_plan)
    frozen_b = copy(b0)
    frozen_update = FROZEN_RX.bit_update!(
        frozen_b, b0, gradient, frozen_major.h,
        frozen_plan, frozen_state.parity,
        problem.fixed, problem.fixed_bits;
        rho=config.rho, beta=config.beta)
    @test candidate_b == frozen_b
    @test candidate_update == frozen_update
end

@testset "dense Gershgorin majorant is positive semidefinite" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state = fixture.problem, initialized.state
    config = active_config()
    workspace = LS.bit_workspace(problem, state; config)
    major = LS.majorizer(
        workspace.K, workspace.variance_concavity, problem.fixed)

    K_positive = Matrix(workspace.K) +
        Diagonal(0.5 .* workspace.variance_concavity)
    dense_gap = Matrix(Diagonal(major.D)) - K_positive
    symmetry_error = maximum(abs, K_positive - transpose(K_positive))
    minimum_eigenvalue = minimum(eigvals(Symmetric(
        0.5 .* (dense_gap + transpose(dense_gap)))))
    scale = max(1.0, opnorm(K_positive, Inf))

    @test symmetry_error <= 64eps(Float64) * scale
    @test minimum_eigenvalue >= -256eps(Float64) * scale
    @test major.h[.!problem.fixed] ≈
        4.0 .* major.D[.!problem.fixed] .-
        2.0 .* workspace.variance_concavity[.!problem.fixed] atol=0 rtol=0
    @test all(iszero, major.h[problem.fixed])
    @test all(isfinite, major.h)
    @test all(>=(0.0), major.h)
end

@testset "one majorized bit update has a complete descent certificate" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state, plan =
        fixture.problem, initialized.state, initialized.plan
    config = active_config()
    workspace = LS.bit_workspace(problem, state; config)
    major = LS.majorizer(
        workspace.K, workspace.variance_concavity, problem.fixed)
    gradient = -2.0 .* (workspace.q .+ workspace.Kx)
    before = LS.augmented_objective(problem, state, plan; config).loss
    b0, C0 = copy(state.b), copy(state.C)
    z0, dual0 = copy(state.parity.z), copy(state.parity.dual)

    update = LS.majorized_bit_block!(
        problem, state, plan; config, tolerance=0.0)
    after = LS.augmented_objective(problem, state, plan; config).loss
    manual_surrogate = manual_surrogate_after(
        problem, state, plan, config, before, b0, gradient,
        major.h, z0, dual0)
    tolerance = 1e-10 * max(1.0, abs(before))

    @test update.before == before
    @test update.after == after
    @test update.surrogate_after ≈ manual_surrogate atol=5e-11 rtol=5e-13
    @test update.surrogate_after <= before + tolerance
    @test after <= update.surrogate_after + tolerance
    @test after <= before + tolerance
    @test update.surrogate_descent.passed
    @test update.majorization.passed
    @test update.actual_descent.passed
    @test update.certificate_passed
    @test update.bit_updates == 1
    @test !update.conditional_bit_minimization
    @test !update.bit_kkt_gate
    @test state.C == C0
    @test state.parity.z == z0
    @test state.parity.dual == dual0
    @test state.b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed])
    @test state.x == 1.0 .- 2.0 .* state.b
    @test update.final_kkt.maximum_projected_residual >= 0
    @test isfinite(update.final_kkt.maximum_projected_residual)
end

@testset "channel block is unchanged from normalized anchor" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    candidate_plan = initialized.plan
    candidate = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan=candidate_plan)
    scaled_plan = SCALED_LS.prepare(problem)
    scaled = SCALED_LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan=scaled_plan)
    candidate_config = active_config()
    scaled_config = active_config(SCALED_LS)

    candidate_update = LS.channel_update!(
        problem, candidate; config=candidate_config,
        kkt_tolerance=1e-10)
    scaled_update = SCALED_LS.channel_update!(
        problem, scaled; config=scaled_config,
        kkt_tolerance=1e-10)

    @test candidate.C == scaled.C
    @test candidate_update.solved_variables ==
        scaled_update.solved_variables
    @test candidate_update.maximum_absolute_kkt ==
        scaled_update.maximum_absolute_kkt
    @test candidate_update.maximum_relative_kkt ==
        scaled_update.maximum_relative_kkt
    @test candidate_update.stationarity_passed ==
        scaled_update.stationarity_passed
    @test candidate_update.symbol_kkt == scaled_update.symbol_kkt
end

@testset "majorized operator rejects invalid curvature and denominator" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state, plan =
        fixture.problem, initialized.state, initialized.plan
    config = active_config()
    workspace = LS.bit_workspace(problem, state; config)
    major = LS.majorizer(
        workspace.K, workspace.variance_concavity, problem.fixed)
    gradient = -2.0 .* (workspace.q .+ workspace.Kx)
    b0 = copy(state.b)

    nonfinite_K = copy(workspace.K)
    nonfinite_K.nzval[1] = Inf
    @test_throws ErrorException LS.majorizer(
        nonfinite_K, workspace.variance_concavity, problem.fixed)
    invalid_vc = copy(workspace.variance_concavity)
    invalid_vc[something(findfirst(.!problem.fixed))] = NaN
    @test_throws ErrorException LS.majorizer(
        workspace.K, invalid_vc, problem.fixed)
    negative_curvature_K = spdiagm(0 => [-1.0])
    @test_throws ErrorException LS.majorizer(
        negative_curvature_K, [4.0], falses(1))

    @test_throws ErrorException LS.bit_update!(
        copy(b0), b0, gradient, zeros(length(b0)),
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=config.rho, beta=1.0e6)
    nonfinite_gradient = fill(NaN, length(gradient))
    @test_throws ErrorException LS.bit_update!(
        copy(b0), b0, nonfinite_gradient, major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=config.rho, beta=config.beta)
    @test_throws ArgumentError LS.bit_update!(
        copy(b0), b0, gradient, major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=Inf, beta=config.beta)
    @test_throws ArgumentError LS.majorized_bit_block!(
        problem, state, plan;
        config=LS.Config(lambda=4.0, beta=0.8,
            expected_variance_weight=1.01, rho=3.0))
end

@testset "bit KKT is diagnostic and not an outer-update gate" begin
    fixture = small_fixture()
    problem = fixture.problem
    problem.variances .= 1.0
    initialized = initial_state(fixture)
    plan = initialized.plan
    fractional_b = [problem.fixed[bit] ?
        Float64(problem.fixed_bits[bit]) : (isodd(bit) ? 0.4 : 0.6)
        for bit in 1:problem.nbits]
    state = LS.initialize(problem, copy(initialized.state.C),
        fractional_b; plan)
    state.parity.dual .= 0.02 .* map(isodd, eachindex(state.parity.dual)) .-
        0.01
    config = active_config()

    trace = LS.step!(problem, state, plan; config,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10)

    @test trace.bit_final_kkt.maximum_projected_residual > 0
    @test !trace.bit_kkt_converged
    @test !trace.bit_kkt_gate
    @test !trace.conditional_bit_minimization
    @test trace.bit_operator == :simultaneous_gershgorin_majorized
    @test trace.bit_updates == 1
    @test trace.bit_sweeps == 0
    @test trace.bit_sweep_budget == 0
    @test trace.bit_certificate_passed
    @test trace.channel_ran
    @test trace.consensus_ran
    @test trace.completed
    @test trace.numerical_status == :passed
    @test state.steps == 1
end

@testset "three-update solve is deterministic and exposes operator flags" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, plan = fixture.problem, initialized.plan
    initial_C = copy(initialized.state.C)
    initial_b = copy(initialized.state.b)
    config = active_config()

    first = LS.solve(problem, initial_C, initial_b; plan, config,
        iterations=3, bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10,
        early_stop_on_accepted=false)
    second = LS.solve(problem, initial_C, initial_b; plan, config,
        iterations=3, bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10,
        early_stop_on_accepted=false)

    @test first.numerical_status == :passed
    @test first.termination_reason == :iteration_budget_exhausted
    @test first.trace.iterations_run == 3
    @test first.trace.update_attempts == 3
    @test length(first.trace.updates) == 3
    @test all(update -> update.completed, first.trace.updates)
    @test all(update -> update.bit_operator ==
        :simultaneous_gershgorin_majorized, first.trace.updates)
    @test all(update -> update.bit_updates == 1 &&
        update.bit_sweeps == 0 && update.bit_sweep_budget == 0,
        first.trace.updates)
    @test all(update -> !update.conditional_bit_minimization &&
        !update.bit_kkt_gate && update.bit_certificate_passed,
        first.trace.updates)
    @test first.trace.bit_updates_per_outer == 1
    @test !first.trace.conditional_bit_minimization
    @test !first.trace.bit_kkt_gate
    @test first.state.steps == 3

    @test first.state.C == second.state.C
    @test first.state.b == second.state.b
    @test first.state.x == second.state.x
    @test first.state.parity.z == second.state.parity.z
    @test first.state.parity.dual == second.state.parity.dual
    @test first.word == second.word
    @test first.trace == second.trace
end
