using Test

# Re-run the complete 143-test majorized-parent suite against this candidate.
# The source substitution preserves the frozen coordinate type universe while
# changing only the module under test.
const MAJOR_REGRESSION_TEST = normpath(joinpath(
    @__DIR__, "..", "majorized", "test_majorized.jl"))
let source = read(MAJOR_REGRESSION_TEST, String)
    source = replace(source,
        "least_squares_majorized_parity_admm.jl" =>
        "least_squares_pilot_temporal_parity_admm.jl")
    include_string(Main, source, @__FILE__)
end

using LinearAlgebra
using Random

function pt_config(; temporal_weight=1.0)
    LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight))
end

"""Pilot-only prior computed directly from the registered equations."""
function pt_manual_prior(problem; anchor_weight, temporal_weight)
    pair_count = max(length(problem.locals) - 1, 0)
    gains = Vector{ComplexF64}(undef, pair_count)
    raw = Vector{Float64}(undef, pair_count)
    floors = Vector{Float64}(undef, pair_count)
    base_precision = Vector{Float64}(undef, pair_count)
    for symbol in 1:pair_count
        this = problem.locals[symbol]
        next = problem.locals[symbol + 1]
        slot = this.ici_half_width + 1
        @assert slot == next.ici_half_width + 1
        shared = sort!(collect(intersect(
            Set(this.pilot_idx), Set(next.pilot_idx))))
        c = ComplexF64[problem.C0[slot, carrier, symbol]
            for carrier in shared]
        cnext = ComplexF64[problem.C0[slot, carrier, symbol + 1]
            for carrier in shared]
        gains[symbol] = sum(conj(c[index]) * cnext[index]
            for index in eachindex(c)) / sum(abs2, c)
        raw[symbol] = sum(abs2(cnext[index] - gains[symbol] * c[index])
            for index in eachindex(c)) / length(c)
        floors[symbol] = max(problem.variances[symbol],
            problem.variances[symbol + 1]) / anchor_weight
        base_precision[symbol] = inv(max(raw[symbol], floors[symbol]))
    end
    precision = temporal_weight .* base_precision
    (; gains, raw, floors, base_precision, precision)
end

"""Active channel indices, built without the candidate's coupled assembler."""
function pt_active_channel_map(problem)
    linear = LinearIndices(problem.C0)
    indices = Int[]
    for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active
            for slot in axes(problem.C0, 1)
                local_problem.neighbor_idx[slot, carrier] == 0 && continue
                push!(indices, linear[slot, carrier, symbol])
            end
        end
    end
    @assert length(unique(indices)) == length(indices)
    (; indices, local_of=Dict(index => position
        for (position, index) in enumerate(indices)))
end

"""
Independent dense normal equations for LS + EV + scaled anchor + temporal T.
"""
function pt_dense_channel_reference(problem, state, config, context)
    mapping = pt_active_channel_map(problem)
    variable_count = length(mapping.indices)
    normal = zeros(ComplexF64, variable_count, variable_count)
    rhs = zeros(ComplexF64, variable_count)
    linear = LinearIndices(problem.C0)

    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, state.x)
        weight = inv(problem.variances[symbol])
        for carrier in local_problem.active
            ids = Int[]
            row_symbols = ComplexF64[]
            row_variances = Float64[]
            for slot in axes(problem.C0, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                push!(ids, mapping.local_of[linear[slot, carrier, symbol]])
                push!(row_symbols, symbols[neighbor])
                push!(row_variances,
                    local_problem.symbol_slots[neighbor] == 0 ? 0.0 :
                    1.0 - abs2(symbols[neighbor]))
            end
            for left in eachindex(ids)
                left_id = ids[left]
                rhs[left_id] += weight * (
                    conj(row_symbols[left]) * problem.y[carrier, symbol] +
                    config.lambda * problem.C0[mapping.indices[left_id]])
                for right in eachindex(ids)
                    normal[left_id, ids[right]] += weight *
                        conj(row_symbols[left]) * row_symbols[right]
                end
                normal[left_id, left_id] += weight * (
                    config.lambda + config.expected_variance_weight *
                    row_variances[left])
            end
        end
    end

    coupled_entries = 0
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
                this_id = mapping.local_of[linear[slot, carrier, symbol]]
                next_id = mapping.local_of[linear[slot, carrier, symbol + 1]]
                normal[this_id, this_id] += precision * abs2(gain)
                normal[next_id, next_id] += precision
                normal[this_id, next_id] -= precision * conj(gain)
                normal[next_id, this_id] -= precision * gain
                coupled_entries += 1
            end
        end
    end

    solution = Hermitian(normal) \ rhs
    residual = Hermitian(normal) * solution - rhs
    C = copy(problem.C0)
    for (position, global_index) in enumerate(mapping.indices)
        C[global_index] = solution[position]
    end
    relative_residual = norm(residual) / max(1.0, norm(rhs))
    (; C, normal, rhs, solution, relative_residual, coupled_entries,
       variable_count, mapping)
end

function pt_manual_temporal(problem, C, context)
    total = 0.0
    pairs = zeros(Float64, length(context.precision))
    gradient = zeros(ComplexF64, size(C))
    for symbol in eachindex(context.precision)
        this = problem.locals[symbol]
        next = problem.locals[symbol + 1]
        next_active = Set(next.active)
        gain = context.gain[symbol]
        precision = context.precision[symbol]
        for carrier in this.active
            carrier in next_active || continue
            for slot in axes(C, 1)
                this.neighbor_idx[slot, carrier] == 0 && continue
                next.neighbor_idx[slot, carrier] == 0 && continue
                residual = C[slot, carrier, symbol + 1] -
                    gain * C[slot, carrier, symbol]
                value = precision * abs2(residual)
                pairs[symbol] += value
                total += value
                gradient[slot, carrier, symbol] +=
                    -precision * conj(gain) * residual
                gradient[slot, carrier, symbol + 1] +=
                    precision * residual
            end
        end
    end
    (; value=total, pairs, gradient)
end

function pt_difference_audit(active, parent, expected)
    error = abs((active - parent) - expected)
    bound = 128eps(Float64) *
        (1.0 + abs(active) + abs(parent) + abs(expected))
    (; passed=error <= bound, error, bound)
end

@testset "default zero temporal weight is the 143-test parent" begin
    @test LS.Config().temporal_weight == 0.0
end

@testset "pilot-only derivation equals zero-noise historical formula" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    temporal_weight = 1.0
    anchor_weight = 4.0
    context = LS.derive_pilot_temporal_prior(problem;
        anchor_weight, temporal_weight)
    historical = LS.FrozenTemporal.derive_prior(problem;
        anchor_weight, pilot_noise=zeros(length(problem.locals)))
    manual = pt_manual_prior(problem; anchor_weight, temporal_weight)

    @test context.gain == historical.prior.gain
    @test context.base_precision == historical.prior.precision
    @test context.precision == temporal_weight .* context.base_precision
    @test context.gain ≈ manual.gains atol=3e-15 rtol=3e-15
    @test context.base_precision ≈ manual.base_precision atol=3e-15 rtol=3e-15
    @test context.precision ≈ manual.precision atol=3e-15 rtol=3e-15
    @test context.prior.gain == context.gain
    @test context.prior.precision == context.precision
    @test context.derivation == :shared_diagonal_pilot_regression_raw_floor
    @test context.noise_subtraction == :none
    @test context.noise_metadata_used == false
    @test all(record -> !hasproperty(record, :pilot_noise_this) &&
        !hasproperty(record, :pilot_noise_next) &&
        !hasproperty(record, :noise), context.records)
    @test_throws ArgumentError LS.derive_pilot_temporal_prior(problem;
        anchor_weight, temporal_weight=0.5)
    @test_throws ArgumentError LS.pilot_temporal_context(
        problem, pt_config(temporal_weight=0.5))
end

@testset "independent dense coupled channel normal equations" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = pt_config()
    context = LS.pilot_temporal_context(problem, config)

    # Ensure the reset assertion is independent of the normal-equation solve.
    valid = valid_channel_mask(problem)
    @test count(.!valid) > 0
    state.C[.!valid] .= 13.0 - 7.0im
    reference = pt_dense_channel_reference(problem, state, config, context)
    before = LS.objective(problem, state, plan; config).loss
    update = LS.channel_update!(problem, state; config,
        kkt_tolerance=1e-10)
    after = LS.objective(problem, state, plan; config).loss

    @test reference.coupled_entries > 0
    @test reference.variable_count == count(valid)
    @test reference.relative_residual <= 3e-12
    @test update.stationarity_passed
    @test update.coupled
    @test update.coupled_entries == reference.coupled_entries
    @test update.observation_weights_unit
    @test update.residual_checked_before_mutation
    @test update.mutation_performed
    @test update.full_array_padding_reset
    @test update.channel_smoothness_weight == 0.0
    @test !update.pseudo_huber_active
    @test state.C ≈ reference.C atol=8e-11 rtol=8e-12
    @test state.C[.!valid] == problem.C0[.!valid]
    @test after <= before + 1e-10 * max(1.0, abs(before))
end

@testset "complex finite differences of temporal term" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    config = pt_config(temporal_weight=1.0)
    context = LS.pilot_temporal_context(problem, config)
    C = copy(problem.C0)
    C .+= 0.03randn(Xoshiro(2026120101), ComplexF64, size(C))
    manual = pt_manual_temporal(problem, C, context)
    actual = LS.temporal_term(problem, C, context.prior)

    @test actual.value ≈ manual.value atol=3e-12 rtol=3e-13
    @test actual.pairs ≈ manual.pairs atol=3e-12 rtol=3e-13
    index = something(findfirst(value -> !iszero(value), manual.gradient))
    h = 1e-6
    plus = copy(C)
    minus = copy(C)
    plus[index] += h
    minus[index] -= h
    derivative_real = (LS.temporal_term(problem, plus, context.prior).value -
        LS.temporal_term(problem, minus, context.prior).value) / (2h)
    plus .= C
    minus .= C
    plus[index] += im * h
    minus[index] -= im * h
    derivative_imaginary =
        (LS.temporal_term(problem, plus, context.prior).value -
         LS.temporal_term(problem, minus, context.prior).value) / (2h)

    @test derivative_real ≈ 2real(manual.gradient[index]) atol=2e-8 rtol=2e-7
    @test derivative_imaginary ≈ 2imag(manual.gradient[index]) atol=2e-8 rtol=2e-7
end

@testset "temporal term is constant in unchanged majorized bit block" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    plan_zero = initialized.plan
    plan_active = LS.prepare(problem)
    zero = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan=plan_zero)
    active = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan=plan_active)
    zero_config = pt_config(temporal_weight=0.0)
    active_config = pt_config(temporal_weight=1.0)
    zero_workspace = LS.bit_workspace(problem, zero; config=zero_config)
    active_workspace = LS.bit_workspace(problem, active; config=active_config)

    @test zero_workspace.K == active_workspace.K
    @test zero_workspace.q == active_workspace.q
    @test zero_workspace.Kx == active_workspace.Kx
    @test zero_workspace.variance_concavity ==
        active_workspace.variance_concavity
    C_before = copy(active.C)
    z_before = copy(active.parity.z)
    dual_before = copy(active.parity.dual)
    active_context = LS.pilot_temporal_context(problem, active_config)
    constant_T = LS.temporal_term(
        problem, active.C, active_context.prior).value

    zero_update = LS.majorized_bit_block!(problem, zero, plan_zero;
        config=zero_config, tolerance=0.0)
    active_update = LS.majorized_bit_block!(problem, active, plan_active;
        config=active_config, tolerance=0.0)

    @test active.b == zero.b
    @test active.x == zero.x
    @test active.C == C_before
    @test active.parity.z == z_before
    @test active.parity.dual == dual_before
    @test active_update.initial_kkt == zero_update.initial_kkt
    @test active_update.final_kkt == zero_update.final_kkt
    @test active_update.total_changed_coordinates ==
        zero_update.total_changed_coordinates
    for term in (:physical, :expected_variance, :anchor, :binary, :consensus)
        @test getproperty(active_update.before_terms, term) ==
            getproperty(zero_update.before_terms, term)
        @test getproperty(active_update.after_terms, term) ==
            getproperty(zero_update.after_terms, term)
    end
    @test zero_update.before_terms.temporal == 0.0
    @test zero_update.after_terms.temporal == 0.0
    @test active_update.before_terms.temporal == constant_T
    @test active_update.after_terms.temporal == constant_T
    @test pt_difference_audit(active_update.before,
        zero_update.before, constant_T).passed
    @test pt_difference_audit(active_update.after,
        zero_update.after, constant_T).passed
    @test pt_difference_audit(active_update.surrogate_after,
        zero_update.surrogate_after, constant_T).passed
    @test active_update.certificate_passed == zero_update.certificate_passed
end

@testset "active temporal three-update solve is deterministic" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    plan = initialized.plan
    initial_C = copy(initialized.state.C)
    initial_b = copy(initialized.state.b)
    config = pt_config()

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
    @test all(update -> update.coupled &&
        update.observation_weights_unit &&
        update.residual_checked_before_mutation &&
        update.full_array_padding_reset, first.trace.updates)
    @test all(update -> update.bit_updates == 1 &&
        !update.conditional_bit_minimization &&
        !update.bit_kkt_gate && update.bit_certificate_passed,
        first.trace.updates)
    @test first.trace.temporal_weight == 1.0
    @test first.trace.temporal_prior_derivations == 1
    @test first.state.steps == 3
    @test first.state.C == second.state.C
    @test first.state.b == second.state.b
    @test first.state.x == second.state.x
    @test first.state.parity.z == second.state.parity.z
    @test first.state.parity.dual == second.state.parity.dual
    @test first.word == second.word
    @test first.trace == second.trace
end
