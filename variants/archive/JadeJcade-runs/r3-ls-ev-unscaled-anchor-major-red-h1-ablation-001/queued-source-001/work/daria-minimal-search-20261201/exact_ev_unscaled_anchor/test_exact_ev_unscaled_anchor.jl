using JadeJcade
using LinearAlgebra
using Random
using Test

const REPO_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const FROZEN_DARIA_ROOT = joinpath(REPO_ROOT, "usb_transfer",
    "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001", "campaign", "frozen",
    "daria", "runtime")
const FROZEN_COORDINATE_FACADE = joinpath(
    FROZEN_DARIA_ROOT, "src", "CAJODE.jl")
const CANDIDATE_SOURCE = joinpath(
    @__DIR__, "least_squares_ev_unscaled_anchor_majorized_parity_admm.jl")

include(FROZEN_COORDINATE_FACADE)

module ExactEVUnscaledBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(ExactEVUnscaledBackend, CANDIDATE_SOURCE)

const LS = ExactEVUnscaledBackend.LeastSquaresParityADMM
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0

registered_config() = LS.Config(
    lambda=4.0,
    beta=0.0,
    expected_variance_weight=1.0,
    rho=3.0,
    temporal_weight=0.0,
    delta=Inf,
    frequency_weight=0.0,
    noise_subtraction=0.0,
)

function fixture(; symbols=3)
    modem = JadeJcade.Jade.Modulation(;
        nc=64, np=16, bw=TEST_FS / TEST_FC, bpc=2,
        pilot_placement=:before_encoding, pilot_ratio=0.0,
        inner_pilot_ratio=0.4, ldpc_scope=:frame,
        frame_duration_s=symbols * 80 / TEST_FS,
        frame_ofdm_symbols=symbols, frame_crc_bits=16,
        ldpc_k=60, ldpc_n=240, ldpc_npc=3,
        ldpc_method=:frame_sparse, bp_iterations=4,
        partial_fft_parts=4, partial_fft_nbands=1, mode=:joint_cz,
        partial_fft_combiner=:anchored, joint_cz_ici_half_width=1,
        residual_cfo_candidates=(0.0,), residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,), sync=false)
    code = CORE._code(modem)
    layouts = CORE._frame_layouts(modem, TEST_FS)
    payload = rand(Xoshiro(20261203), Bool,
        JadeJcade.framepayloadbits(modem, TEST_FS))
    transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
    received = copy(transmitted)
    block = CORE._blocklen(modem)
    for symbol in 1:symbols
        range = 1 + (symbol - 1) * block:symbol * block
        received[range] .*= 0.9cis(0.08 * symbol)
    end
    observations = CORE._frame_observations(modem, received, symbols)
    problem = CORE._joint_cz_problem(
        modem, code, layouts, observations; cfo=0.0)
    (; modem, code, layouts, payload, transmitted, received,
       observations, problem)
end

function initialized(fixture)
    problem = fixture.problem
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    x = clamp.(tanh.(llr ./ 2), -0.85, 0.85)
    b = (1 .- x) ./ 2
    C = problem.C0 .+
        0.01randn(Xoshiro(20261202), ComplexF64, size(problem.C0))
    plan = LS.prepare(problem)
    state = LS.initialize(problem, C, b; plan)
    (; state, plan)
end

function manual_objective(problem, state, plan, config; augmented=false)
    physical = 0.0
    expected = 0.0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, state.x)
        inverse_variance = inv(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            for slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                response = state.C[slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                local_problem.symbol_slots[neighbor] == 0 && continue
                expected += inverse_variance * abs2(response) *
                    CORE._joint_cz_expected_qpsk_variance(symbols[neighbor])
            end
            physical += inverse_variance *
                abs2(prediction - problem.y[carrier, symbol])
        end
    end
    anchor = config.lambda * sum(abs2, state.C .- problem.C0)
    consensus = augmented ? sum(
        0.5 * config.rho *
        (state.b[plan.parity.variables[edge]] - state.parity.z[edge] +
         state.parity.dual[edge])^2
        for edge in eachindex(plan.parity.variables)) : 0.0
    (; physical, expected, anchor, consensus,
       loss=physical + expected + anchor + consensus)
end

function active_channel_mask(problem)
    mask = falses(size(problem.C0))
    for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active, slot in axes(problem.C0, 1)
            local_problem.neighbor_idx[slot, carrier] == 0 ||
                (mask[slot, carrier, symbol] = true)
        end
    end
    mask
end

function dense_row_solution(problem, state, symbol, carrier, config)
    local_problem = problem.locals[symbol]
    symbols = CORE._joint_cz_symbols(local_problem, state.x)
    slots = Int[]
    row_symbols = ComplexF64[]
    row_variances = Float64[]
    anchors = ComplexF64[]
    for slot in axes(problem.C0, 1)
        neighbor = local_problem.neighbor_idx[slot, carrier]
        neighbor == 0 && continue
        push!(slots, slot)
        push!(row_symbols, symbols[neighbor])
        push!(row_variances,
            local_problem.symbol_slots[neighbor] == 0 ? 0.0 :
            CORE._joint_cz_expected_qpsk_variance(symbols[neighbor]))
        push!(anchors, problem.C0[slot, carrier, symbol])
    end
    variance = problem.variances[symbol]
    normal = conj.(row_symbols) * transpose(row_symbols) / variance
    normal += Diagonal(config.lambda .+
        config.expected_variance_weight .* row_variances ./ variance)
    rhs = conj.(row_symbols) .* problem.y[carrier, symbol] ./ variance .+
        config.lambda .* anchors
    (; slots, solution=Hermitian(normal) \ rhs,
       residual=normal * (Hermitian(normal) \ rhs) - rhs)
end

@testset "registered objective firewall" begin
    config = registered_config()
    @test config == LS.Config()
    fixture_value = fixture()
    initialized_value = initialized(fixture_value)
    @test LS.objective(
        fixture_value.problem, initialized_value.state,
        initialized_value.plan; config).loss isa Float64
    for bad in (
        LS.Config(beta=0.8),
        LS.Config(expected_variance_weight=0.0),
        LS.Config(lambda=3.0),
        LS.Config(rho=2.0),
        LS.Config(temporal_weight=1.0),
        LS.Config(delta=0.926),
        LS.Config(frequency_weight=0.2),
        LS.Config(temporal_weight=1.0, noise_subtraction=1.0),
    )
        @test_throws ArgumentError LS.objective(
            fixture_value.problem, initialized_value.state,
            initialized_value.plan; config=bad)
    end
end

@testset "literal expected energy and unscaled full-array anchor" begin
    fixture_value = fixture()
    problem = fixture_value.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized_value = initialized(fixture_value)
    state, plan = initialized_value.state, initialized_value.plan
    config = registered_config()
    manual = manual_objective(problem, state, plan, config)
    actual = LS.objective(problem, state, plan; config)
    @test actual.terms.physical ≈ manual.physical atol=2e-11 rtol=2e-13
    @test actual.terms.expected_variance ≈ manual.expected atol=2e-11 rtol=2e-13
    @test actual.terms.anchor ≈ manual.anchor atol=2e-11 rtol=2e-13
    @test actual.loss ≈ manual.loss atol=3e-11 rtol=3e-13
    @test actual.terms.binary == 0.0
    @test actual.terms.temporal == 0.0
    @test actual.terms.smoothness == 0.0
    @test actual.terms.full_array_anchor
    @test !actual.terms.variance_scaled_anchor

    augmented_manual = manual_objective(
        problem, state, plan, config; augmented=true)
    augmented = LS.objective(
        problem, state, plan; config, augmented=true)
    @test augmented.terms.consensus ≈ augmented_manual.consensus atol=2e-11 rtol=2e-13
    @test augmented.loss ≈ augmented_manual.loss atol=3e-11 rtol=3e-13

    scaled_anchor = sum(config.lambda / problem.variances[symbol] *
        sum(abs2, @view(state.C[:, :, symbol]) .-
                  @view(problem.C0[:, :, symbol]))
        for symbol in axes(state.C, 3))
    @test abs(actual.terms.anchor - scaled_anchor) > 1e-6
end

@testset "unscaled-anchor row solver and dense channel equations" begin
    config = registered_config()
    x = ComplexF64[0.8 + 0.2im, -0.3 + 0.5im, 0.4 - 0.1im]
    c0 = ComplexF64[0.2 - 0.3im, -0.7 + 0.1im, 0.4 + 0.6im]
    y = -0.35 + 0.9im
    low = LS._ridge_row_solution(x, y, c0, 0.7, config.lambda)
    high = LS._ridge_row_solution(x, y, c0, 4.0, config.lambda)
    direct(variance) = (conj.(x) * transpose(x) / variance +
        config.lambda * I) \
        (conj.(x) .* y ./ variance .+ config.lambda .* c0)
    @test low ≈ direct(0.7) atol=2e-14 rtol=2e-14
    @test high ≈ direct(4.0) atol=2e-14 rtol=2e-14
    @test norm(high - c0) < norm(low - c0)

    fixture_value = fixture()
    problem = fixture_value.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized_value = initialized(fixture_value)
    state = initialized_value.state
    references = Dict{Tuple{Int,Int},Any}()
    for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active
            references[(symbol, carrier)] = dense_row_solution(
                problem, state, symbol, carrier, config)
        end
    end
    result = LS.channel_update!(problem, state;
        config, kkt_tolerance=1e-10)
    for ((symbol, carrier), reference) in references
        actual = ComplexF64[
            state.C[slot, carrier, symbol] for slot in reference.slots]
        @test actual ≈ reference.solution atol=2e-12 rtol=2e-12
        @test norm(reference.residual) <= 2e-11 *
            max(1.0, norm(reference.solution))
    end
    inactive = .!active_channel_mask(problem)
    @test state.C[inactive] == problem.C0[inactive]
    @test result.stationarity_passed
    @test result.maximum_relative_kkt <= 1e-10
    @test result.conditional_exact
    @test !result.variance_scaled_anchor
end

@testset "retained majorized operator and complete schedule" begin
    fixture_value = fixture()
    problem = fixture_value.problem
    initialized_value = initialized(fixture_value)
    state, plan = initialized_value.state, initialized_value.plan
    config = registered_config()
    C_before = copy(state.C)
    z_before = copy(state.parity.z)
    dual_before = copy(state.parity.dual)
    bit = LS.majorized_bit_block!(
        problem, state, plan; config, tolerance=0.0)
    @test bit.certificate_passed
    @test !bit.conditional_bit_minimization
    @test !bit.bit_kkt_gate
    @test state.C == C_before
    @test state.parity.z == z_before
    @test state.parity.dual == dual_before
    @test state.b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed])

    fresh = initialized(fixture_value)
    result = LS.solve(
        problem, fresh.state.C, fresh.state.b;
        plan=fresh.plan, config, iterations=2,
        bit_kkt_tolerance=1e-8, bit_max_sweeps=50,
        channel_kkt_tolerance=1e-10,
        early_stop_on_accepted=false, frontend=nothing)
    @test result.numerical_status == :passed
    @test result.state.steps == 2
    @test result.trace.iterations_requested == 2
    @test result.trace.iterations_run == 2
    @test length(result.trace.updates) == 2
    @test all(update -> update.completed, result.trace.updates)
    @test result.trace.bit_operator == :simultaneous_gershgorin_majorized
    @test result.trace.beta == 0.0
    @test result.trace.expected_variance_weight == 1.0
    @test result.trace.lambda == 4.0
    @test !result.trace.variance_scaled_anchor
    @test result.trace.pseudo_huber_active == false
    @test !result.trace.robust_objective_counted_once
    @test !result.trace.frequency_objective_counted_once
    @test result.trace.data_fit == :quadratic_expected_observation_energy
    @test result.trace.half_quadratic_weights == :unit_regression
    @test result.trace.temporal_weight == 0.0
    @test result.trace.frequency_weight == 0.0
    @test result.trace.noise_subtraction == 0.0
    @test all(update -> update.channel_ran &&
        update.stationarity_passed, result.trace.updates)
end
