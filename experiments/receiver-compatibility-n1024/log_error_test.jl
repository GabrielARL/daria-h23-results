using Test, Random, LinearAlgebra
include("log_error_backend.jl")

# Reuse only retained generated helpers; their PROGRAM_FILE guard prevents
# the existing broad suite from running when this file is included.
module LogRetainedHelpers
include("test_daria_speed_runners.jl")
end

const LG = LogErrorBackend
const LH = LogRetainedHelpers

function log_scalar_tests()
    @test LG.log_fit(0.0) == 0.0
    @test LG.log_weight(0.0) == 1.0
    @test LG.log_dual(1.0) == 0.0
    h = 1e-7
    @test (LG.log_fit(h) - LG.log_fit(0.0)) / h ≈ 1.0 atol=5e-8 rtol=0.0
    h2 = 1e-4
    @test (LG.log_fit(2h2) - 2 * LG.log_fit(h2)) / h2^2 ≈ -0.5 atol=1e-4 rtol=0.0
    for E in (0.0, 1e-24, 1e-12, 0.01, 0.25, 1.0, 100.0)
        value, weight = LG.log_fit(E), LG.log_weight(E)
        target = Float64(2 * log1p(big(E) / 2))
        @test value ≈ target atol=0.0 rtol=1e-13
        @test value == 2.0 * log1p(E / 2.0)
        @test weight == 2.0 / (2.0 + E)
        @test LG.log_dual(weight) == 2.0 * (weight - 1.0 - log(weight))
        @test weight * E + LG.log_dual(weight) ≈ value atol=1e-14 rtol=2e-14
        for other in (0.0, E / 2, 2E, 250.0)
            @test LG.log_fit(other) <= weight * other + LG.log_dual(weight) +
                32eps(Float64) * max(1.0, LG.log_fit(other))
        end
        if E >= 0.01
            epsilon = E * 1e-5
            derivative = (LG.log_fit(E + epsilon) - LG.log_fit(E - epsilon)) / (2epsilon)
            @test derivative ≈ weight atol=1e-9 rtol=1e-8
        end
    end
    # A small weight must not spuriously become infinite through log1p(w-1).
    huge = floatmax(Float64)
    @test isfinite(LG.log_fit(huge))
    @test 0 < LG.log_weight(huge) < 1
    @test isfinite(LG.log_dual(LG.log_weight(huge)))
    @test LG.log_fit(huge) ≈ LG.log_weight(huge) * huge + LG.log_dual(LG.log_weight(huge)) rtol=2e-14
    for invalid in (-1.0, Inf, -Inf, NaN)
        @test_throws DomainError LG.log_fit(invalid)
        @test_throws DomainError LG.log_weight(invalid)
    end
    for invalid in (0.0, -1.0, Inf, NaN)
        @test_throws DomainError LG.log_dual(invalid)
    end
    # Inactive values are ignored, not repaired or used for solver weights.
    E, active, weights = [NaN, 0.0, 2.0], Bool[false, true, true], zeros(3)
    before = deepcopy((E, active))
    stats = LG.energy_stats!(weights, E, active)
    @test weights == [1.0, 1.0, 0.5]
    @test stats.robust_fit == 2log(2.0)
    @test stats.weight_min == 0.5 && stats.weight_max == 1.0
    @test stats.active_observations == 2 && stats.weights_below_half == 0
    @test isequal(before, (E, active))
    @test_throws DomainError LG.energy_stats!(weights, E, trues(3))
    @test_throws DomainError LG.energy_stats!(zeros(1), [-1.0], trues(1))
    @test_throws DimensionMismatch LG.energy_stats!(zeros(1), E, active)
    zero_stats = LG.energy_stats!(zeros(2), zeros(2), trues(2))
    @test zero_stats.robust_fit == 0.0 && zero_stats.weight_mean == 1.0
    empty_stats = LG.energy_stats!(zeros(2), [NaN, -1.0], falses(2))
    @test empty_stats.robust_fit == 0.0 && empty_stats.active_observations == 0
end

function log_bit_fd(solver, problem, state, plan, config, bit; epsilon=2e-6)
    plus, minus = deepcopy(state), deepcopy(state)
    plus.b[bit] += epsilon
    minus.b[bit] -= epsilon
    plus.x[bit] = 1.0 - 2.0 * plus.b[bit]
    minus.x[bit] = 1.0 - 2.0 * minus.b[bit]
    (solver.JT.objective(problem, plus, plan; config).loss -
        solver.JT.objective(problem, minus, plan; config).loss) / (2epsilon)
end

function log_loaded_tests(prepared)
    solver, owned = prepared.solver, prepared.backend
    @test LG.prepare!(LH.Solver) === prepared
    @test solver !== LH.Solver && solver.JR !== LH.Solver.JR && solver.JT !== LH.Solver.JT
    @test solver.JC === LH.Solver.JC && solver.Core === LH.Solver.Core === owned.RC
    @test owned.WorkspaceProblem !== LH.Overlay.WorkspaceProblem
    @test prepared.source_inventory == LG.checked_inventory(LH.Solver)
    @test all(pair -> isfile(first(pair)) && LG.file_sha(first(pair)) == last(pair), prepared.source_inventory)
    @test all(record -> record.transformed_sha256 == bytes2hex(LG.sha256(record.source)), prepared.transformed_sources)
    @test all(record -> !occursin("config.robust.delta", record.source) &&
        !occursin("config.delta", record.source) && !occursin("delta_squared", record.source), prepared.transformed_sources)
    @test_throws ErrorException LG.check_loss(:pseudo_huber_of_expected_residual_energy)
    rng = MersenneTwister(23_019)
    for width in (0, 1, 2)
        fixture = LH.fixture(nc=16, symbols=3, parts=2, width=width)
        problem = fixture.problem
        plan = solver.JC.prepare(problem)
        finite = fixture.config
        unit = LH.Solver.JT.TemporalConfig(LH.Solver.JR.RobustConfig(finite.robust.jc, 1.0), finite.prior)
        config = LG.make_config(prepared, unit)
        from_finite = LG.make_config(prepared, finite)
        @test config.robust.jc === unit.robust.jc === finite.robust.jc
        @test config.prior === unit.prior === finite.prior
        @test from_finite.robust.jc === finite.robust.jc && from_finite.prior === finite.prior
        @test !hasproperty(config.robust, :delta) && !hasproperty(config.robust, :a)
        record = LG.configuration_record(config)
        @test record["loss_identity"] == String(LG.LOSS_IDENTITY)
        @test record["formula"] == "2log1p(E/2)" && record["fixed_derivative_matching_constant"] == 2.0
        @test record["coordinate"] == Dict(string(name) => getfield(finite.robust.jc, name)
            for name in fieldnames(typeof(finite.robust.jc)))
        frozen = deepcopy((problem.C0, problem.y, problem.scales, problem.variances,
            problem.fixed, problem.fixed_bits, fixture.b,
            [(local_problem.neighbor_idx, local_problem.bit_indices, local_problem.fixed_symbols)
                for local_problem in problem.locals], finite.prior.gain, finite.prior.precision))
        finite_before = LH.Solver.solve(problem, problem.C0, fixture.b; plan, config=finite,
            iterations=3, early_stop_on_accepted=false, accept_word=word -> false)
        unit_before = LH.Solver.solve(problem, problem.C0, fixture.b; plan, config=unit,
            iterations=3, early_stop_on_accepted=false, accept_word=word -> false)
        wrapped = owned.wrap_problem(problem)
        @test wrapped.raw === problem
        @test owned.wrap_problem(problem).channel_numeric !== wrapped.channel_numeric
        state = solver.JC.initialize(problem, problem.C0, fixture.b; plan)
        free = findall(!, problem.fixed)
        state.b[free] .= 0.2 .+ 0.6 .* rand(rng, length(free))
        state.x .= 1.0 .- 2.0 .* state.b
        state.C .+= 0.015 .* randn(rng, ComplexF64, size(state.C))
        weights = solver.JR.weights(problem, state, config.robust)
        @test LH.exact(weights, solver.JR.weights(wrapped, state, config.robust))
        @test all(row -> !weights.active[row] || weights.w[row] == 2.0 / (2.0 + weights.E[row]), eachindex(weights.E))
        for augmented in (false, true)
            @test LH.exact(solver.JT.objective(problem, state, plan; config, augmented),
                solver.JT.objective(wrapped, state, plan; config, augmented))
            @test isequal(solver.JT.surrogate(problem, state, plan, weights.w; config, augmented),
                solver.JT.surrogate(wrapped, state, plan, weights.w; config, augmented))
            @test solver.JT.surrogate(problem, state, plan, weights.w; config, augmented) ≈
                solver.JT.objective(problem, state, plan; config, augmented).loss rtol=1e-12 atol=1e-10
        end
        work = solver.JR.bit_workspace(problem, state, weights.w; config=config.robust)
        for bit in free[1:min(7, length(free))]
            gradient = solver.JC.coordinate_model(work, problem, state, plan, bit; config=config.robust.jc).gradient
            @test log_bit_fd(solver, problem, state, plan, config, bit) ≈ gradient atol=2e-6 rtol=2e-5
        end
        system = solver.JT.coupled_system(problem, state, weights.w; config)
        gradient = Hermitian(system.normal) * state.C[system.global_indices] - system.rhs
        indices = unique(round.(Int, range(1, system.variable_count; length=min(7, system.variable_count))))
        for variable in indices
            index = system.global_indices[variable]
            for direction in (1.0 + 0.0im, 0.0 + 1.0im)
                plus, minus = deepcopy(state), deepcopy(state)
                epsilon = 2e-6
                plus.C[index] += epsilon * direction
                minus.C[index] -= epsilon * direction
                fd = (solver.JT.objective(problem, plus, plan; config).loss -
                    solver.JT.objective(problem, minus, plan; config).loss) / (2epsilon)
                @test fd ≈ 2real(conj(direction) * gradient[variable]) atol=2e-5 rtol=2e-5
            end
        end
        kwargs = (; plan, config, iterations=50, early_stop_on_accepted=false,
            accept_word=word -> false, channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10)
        native = LG.solve(prepared, problem, problem.C0, fixture.b; owned=false, kwargs...)
        optimized = LG.solve(prepared, problem, problem.C0, fixture.b; owned=true, kwargs...)
        repeated = LG.solve(prepared, problem, problem.C0, fixture.b; owned=true, kwargs...)
        @test native.numerical_status == :passed && native.state.steps == 50
        @test LH.exact(native, optimized) && LH.exact(optimized, repeated)
        @test optimized.state !== repeated.state && optimized.state.C !== repeated.state.C
        @test optimized.state.parity !== repeated.state.parity
        @test native.trace.data_fit == :derivative_matched_log_of_expected_residual_energy
        @test native.trace.loss_identity == LG.LOSS_IDENTITY && !hasproperty(native.trace, :delta)
        @test native.trace.channel_kkt_tolerance == 1e-10 && native.trace.nonincrease_relative_tolerance == 1e-10
        @test native.known_bits_valid
        @test native.state.b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed])
        @test all(update -> update.completed && update.channel_ran && update.consensus_ran &&
            update.numerical_status == :passed && update.bit_monotonicity_passed &&
            update.channel_monotonicity_passed && update.stationarity_passed, native.trace.updates)
        finite_after = LH.Solver.solve(problem, problem.C0, fixture.b; plan, config=finite,
            iterations=3, early_stop_on_accepted=false, accept_word=word -> false)
        unit_after = LH.Solver.solve(problem, problem.C0, fixture.b; plan, config=unit,
            iterations=3, early_stop_on_accepted=false, accept_word=word -> false)
        @test LH.exact(finite_before, finite_after) && LH.exact(unit_before, unit_after)
        @test isequal(frozen, (problem.C0, problem.y, problem.scales, problem.variances,
            problem.fixed, problem.fixed_bits, fixture.b,
            [(local_problem.neighbor_idx, local_problem.bit_indices, local_problem.fixed_symbols)
                for local_problem in problem.locals], finite.prior.gain, finite.prior.precision))
    end
    # A zero-fit channel is valid throughout all blocks, with finite unit weights.
    fixture = LH.fixture(nc=16, symbols=3, parts=2, width=0)
    config = LG.make_config(prepared, fixture.config)
    problem = merge(fixture.problem, (; C0=zeros(ComplexF64, size(fixture.problem.C0)),
        y=zeros(ComplexF64, size(fixture.problem.y))))
    results = [LG.solve(prepared, problem, problem.C0, fixture.b; owned=is_owned,
        config, iterations=50, early_stop_on_accepted=false, accept_word=word -> false,
        channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10) for is_owned in (false, true)]
    @test all(raw -> raw.numerical_status == :passed && raw.state.steps == 50, results)
    @test LH.exact(results[1], results[2])
    terminal_weights = solver.JR.weights(problem, results[1].state, config.robust)
    @test all(iszero, terminal_weights.E) && all(isone, terminal_weights.w)
end

function log_error_regression()
    @testset "Fixed derivative-matched logarithmic expected-error loss" begin
        log_scalar_tests()
        # Regression for top-level module AST installation, before any solve.
        holder = Module(gensym(:LogFacadeInstallationTest))
        LG.install_facades!(holder, LH.Solver)
        for name in (:LogJR, :LogJT, :RX)
            @test Base.invokelatest(getfield, holder, name) isa Module
        end
        @test Base.invokelatest(getfield, Base.invokelatest(getfield, holder, :RX), :JC) === LH.Solver.JC
        source_before = LG.DariaSpeedBackend.source_inventory()
        prepared = LG.prepare!(LH.Solver)
        Base.invokelatest(log_loaded_tests, prepared)
        @test LG.DariaSpeedBackend.source_inventory() == source_before
    end
end

if abspath(PROGRAM_FILE) == abspath(@__FILE__)
    log_error_regression()
end
