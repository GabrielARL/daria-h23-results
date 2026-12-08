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
const ORIGINAL_LS_SOURCE = joinpath(REPO_ROOT, "usb_transfer",
    "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001", "campaign", "frozen",
    "rebecca", "runtime", "experiments", "ls_parity_admm_red_h1_curve_001",
    "least_squares_parity_admm.jl")
const CANDIDATE_SOURCE = joinpath(
    @__DIR__, "least_squares_scaled_anchor_parity_admm.jl")

# Inject the exact coordinate/parity implementation frozen with the measured
# COST-01 campaign.  Both comparison modules therefore share its type universe.
include(FROZEN_COORDINATE_FACADE)

module CandidateBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(CandidateBackend, CANDIDATE_SOURCE)

module OriginalBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(OriginalBackend, ORIGINAL_LS_SOURCE)

const LS = CandidateBackend.LeastSquaresParityADMM
const ORIGINAL_LS = OriginalBackend.LeastSquaresParityADMM
const COORDINATE = CAJODE.CoordinateADMM
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0

@testset "frozen coordinate injection" begin
    @test LS.Coordinate === COORDINATE
    @test ORIGINAL_LS.Coordinate === COORDINATE
    @test LS.Core === JadeJcade.ReceiverCore
end

function small_fixture(; distorted=true)
    modem = JadeJcade.Jade.Modulation(;
        nc=64, np=16, bw=TEST_FS / TEST_FC, bpc=2,
        ldpc_n=80, ldpc_k=20, ldpc_npc=3,
        ldpc_method=:frame_sparse, ldpc_scope=:block,
        pilot_placement=:outer_comb, pilot_ratio=0.25,
        inner_pilot_ratio=0.2, partial_fft_parts=4,
        partial_fft_nbands=1, bp_iterations=4, mode=:joint_cz,
        joint_cz_ici_half_width=1,
        residual_cfo_candidates=(0.0,), residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,),
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        expected_qpsk_variance_weight=1.0)
    code = CORE._code(modem)
    layout = CORE._layout(modem, TEST_FS)
    payload = rand(Xoshiro(20261130), Bool,
        JadeJcade.bitspersymbol(modem))
    transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
    received = copy(transmitted)
    if distorted
        delayed = zeros(ComplexF64, length(transmitted))
        delayed[3:end] .= transmitted[1:end-2]
        received .= 0.92cis(0.17) .* transmitted .+
            (0.07 - 0.025im) .* delayed .+
            0.001randn(Xoshiro(20261201), ComplexF64,
                length(transmitted))
    end
    observations = CORE._frame_observations(modem, received, 1)
    problem = CORE._joint_cz_problem(
        modem, code, [layout], observations; cfo=0.0)
    (; modem, code, layout, payload, transmitted, received,
       observations, problem)
end

function multi_symbol_fixture(; symbols=3)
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

function initial_state(fixture; solver=LS)
    problem = fixture.problem
    seed = CORE._joint_cz_initial_state(problem, zeros(problem.nbits))
    llr = CORE._joint_cz_channel_llrs(problem, seed)
    x = clamp.(tanh.(llr ./ 2), -0.85, 0.85)
    b = (1 .- x) ./ 2
    C = problem.C0 .+
        0.01randn(Xoshiro(20261202), ComplexF64, size(problem.C0))
    plan = solver.prepare(problem)
    state = solver.initialize(problem, C, b; plan)
    (; state, plan)
end

function valid_channel_mask(problem)
    valid = falses(size(problem.C0))
    for (symbol, local_problem) in enumerate(problem.locals)
        @inbounds for carrier in local_problem.active
            for response_slot in axes(problem.C0, 1)
                local_problem.neighbor_idx[response_slot, carrier] == 0 ||
                    (valid[response_slot, carrier, symbol] = true)
            end
        end
    end
    valid
end

function manual_terms(problem, state, plan, config; augmented)
    physical = 0.0
    expected_variance = 0.0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, state.x)
        inverse_variance = inv(problem.variances[symbol])
        @inbounds for carrier in local_problem.active
            prediction = zero(ComplexF64)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = state.C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                local_problem.symbol_slots[neighbor] == 0 && continue
                expected_variance += inverse_variance *
                    config.expected_variance_weight * abs2(response) *
                    (1.0 - abs2(symbols[neighbor]))
            end
            physical += inverse_variance *
                abs2(prediction - problem.y[carrier, symbol])
        end
    end
    # The scaled-anchor candidate uses lambda/v_s for every stored coefficient,
    # including entries that are padding for the physical banded rows.
    anchor = sum(config.lambda / problem.variances[symbol] *
        sum(abs2, @view(state.C[:, :, symbol]) .-
                  @view(problem.C0[:, :, symbol]))
        for symbol in axes(state.C, 3))
    binary = sum(config.beta * state.b[bit] * (1.0 - state.b[bit])
        for bit in eachindex(state.b) if !problem.fixed[bit])
    consensus = 0.0
    if augmented
        @inbounds for edge in eachindex(plan.parity.variables)
            bit = plan.parity.variables[edge]
            residual = state.b[bit] - state.parity.z[edge] +
                state.parity.dual[edge]
            consensus += 0.5 * config.rho * residual^2
        end
    end
    (; physical, expected_variance, anchor, binary, consensus,
       loss=physical + expected_variance + anchor + binary + consensus)
end

"""Independent dense normal-equation solve with lambda/v_s anchoring."""
function dense_scaled_channel_update!(problem, state, config)
    copyto!(state.C, problem.C0)
    fixed_responses = 0
    uncertain_responses = 0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, state.x)
        variance = problem.variances[symbol]
        inverse_variance = inv(variance)
        @inbounds for carrier in local_problem.active
            slots = [slot for slot in axes(state.C, 1)
                if local_problem.neighbor_idx[slot, carrier] != 0]
            isempty(slots) && continue
            neighbors = [local_problem.neighbor_idx[slot, carrier]
                for slot in slots]
            row_symbols = ComplexF64[symbols[neighbor]
                for neighbor in neighbors]
            row_anchor = ComplexF64[problem.C0[slot, carrier, symbol]
                for slot in slots]
            symbol_variances = Float64[
                local_problem.symbol_slots[neighbor] == 0 ? 0.0 :
                1.0 - abs2(symbols[neighbor]) for neighbor in neighbors]
            fixed_responses += count(neighbor ->
                local_problem.symbol_slots[neighbor] == 0, neighbors)
            uncertain_responses += count(neighbor ->
                local_problem.symbol_slots[neighbor] > 0 &&
                1.0 - abs2(symbols[neighbor]) > 0, neighbors)

            normal = inverse_variance .* (
                conj.(row_symbols) * transpose(row_symbols))
            for index in axes(normal, 1)
                normal[index, index] += inverse_variance * (
                    config.lambda + config.expected_variance_weight *
                    symbol_variances[index])
            end
            rhs = inverse_variance .* (
                conj.(row_symbols) .* problem.y[carrier, symbol] .+
                config.lambda .* row_anchor)
            solution = normal \ rhs
            for (index, slot) in enumerate(slots)
                state.C[slot, carrier, symbol] = solution[index]
            end
        end
    end
    (; fixed_responses, uncertain_responses)
end

function manual_scaled_channel_kkt(problem, state, config)
    maximum_residual = 0.0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, state.x)
        inverse_variance = inv(problem.variances[symbol])
        @inbounds for carrier in local_problem.active
            prediction = zero(ComplexF64)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 || (prediction +=
                    state.C[response_slot, carrier, symbol] *
                    symbols[neighbor])
            end
            residual = prediction - problem.y[carrier, symbol]
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                symbol_variance = local_problem.symbol_slots[neighbor] == 0 ?
                    0.0 : 1.0 - abs2(symbols[neighbor])
                solution = state.C[response_slot, carrier, symbol]
                gradient = inverse_variance * (
                    conj(symbols[neighbor]) * residual +
                    config.expected_variance_weight * symbol_variance *
                    solution + config.lambda *
                    (solution - problem.C0[response_slot, carrier, symbol]))
                maximum_residual = max(maximum_residual, abs(gradient))
            end
        end
    end
    maximum_residual
end

@testset "literal variance-scaled full-array objective" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = LS.Config(lambda=1.7, beta=0.65,
        expected_variance_weight=1.25, rho=2.4)

    actual = LS.augmented_objective(problem, state, plan; config)
    expected = manual_terms(problem, state, plan, config; augmented=true)
    @test expected.expected_variance > 0
    @test actual.terms.physical ≈ expected.physical atol=3e-11
    @test actual.terms.expected_variance ≈
        expected.expected_variance atol=3e-11
    @test actual.terms.anchor ≈ expected.anchor atol=3e-11
    @test actual.terms.binary ≈ expected.binary atol=3e-11
    @test actual.terms.consensus ≈ expected.consensus atol=3e-11
    @test actual.terms.full_array_anchor
    @test actual.loss ≈ expected.loss atol=5e-11
end

@testset "frozen coordinate oracle: active anchor plus stored padding" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state, plan = fixture.problem, initialized.state, initialized.plan
    config = LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0)
    oracle_config = COORDINATE.Config(expected_variance_weight=1.0,
        channel_anchor_weight=4.0, channel_smoothness_weight=0.0,
        beta=0.8, rho=3.0)
    actual = LS.augmented_objective(problem, state, plan; config)
    oracle = COORDINATE.objective(
        problem, state, plan; config=oracle_config, augmented=true)
    valid = valid_channel_mask(problem)
    padding_anchor = config.lambda / only(problem.variances) *
        sum(abs2, state.C[.!valid] .- problem.C0[.!valid])

    @test count(.!valid) > 0
    @test padding_anchor > 0
    @test actual.terms.physical ≈ oracle.terms.physical atol=3e-11
    @test actual.terms.expected_variance ≈
        oracle.terms.expected_variance atol=3e-11
    @test actual.terms.binary ≈ oracle.terms.binary atol=3e-11
    @test actual.terms.consensus ≈ oracle.terms.consensus atol=3e-11
    @test oracle.terms.smoothness == 0.0
    @test actual.terms.anchor ≈
        oracle.terms.anchor + padding_anchor atol=3e-11
    @test actual.loss ≈ oracle.loss + padding_anchor atol=5e-11
end

@testset "EV bit derivative at a fractional interior point" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state, plan = fixture.problem, initialized.state, initialized.plan
    bit = something(findfirst(.!problem.fixed))
    state.b[bit] = 0.37
    state.x[bit] = 1.0 - 2.0state.b[bit]
    config = LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0)
    workspace = LS.bit_workspace(problem, state; config)
    model = LS.coordinate_model(
        workspace, problem, state, plan, bit; config)
    h = 1e-3
    base_b, base_x = state.b[bit], state.x[bit]
    state.b[bit] = base_b + h
    state.x[bit] = 1.0 - 2.0state.b[bit]
    plus = LS.augmented_objective(problem, state, plan; config).loss
    state.b[bit] = base_b - h
    state.x[bit] = 1.0 - 2.0state.b[bit]
    minus = LS.augmented_objective(problem, state, plan; config).loss
    state.b[bit], state.x[bit] = base_b, base_x
    center = LS.augmented_objective(problem, state, plan; config).loss
    @test workspace.variance_concavity[bit] > 0
    @test (plus - minus) / (2h) ≈ model.gradient rtol=2e-5 atol=3e-7
    @test (plus - 2center + minus) / h^2 ≈
        model.curvature rtol=8e-4 atol=8e-5
end

@testset "unequal variances: dense scaled-anchor C reference" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    state, plan = initialized.state, initialized.plan
    config = LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0)
    reference = LS.initialize(problem, copy(state.C), copy(state.b); plan)
    coverage = dense_scaled_channel_update!(problem, reference, config)

    before = LS.objective(problem, state, plan; config).loss
    update = LS.channel_update!(problem, state; config,
        kkt_tolerance=1e-10)
    after = LS.objective(problem, state, plan; config).loss
    @test coverage.uncertain_responses > 0
    @test update.stationarity_passed
    @test update.solved_variables == count(valid_channel_mask(problem))
    @test state.C ≈ reference.C atol=3e-12 rtol=3e-12
    @test manual_scaled_channel_kkt(problem, state, config) <= 3e-9
    @test after <= before + 5e-11 * max(1.0, abs(before))
    @test state.C[.!valid_channel_mask(problem)] ==
        problem.C0[.!valid_channel_mask(problem)]

    pilot_fixture = small_fixture()
    pilot_problem = pilot_fixture.problem
    pilot_initialized = initial_state(pilot_fixture)
    pilot_state, pilot_plan = pilot_initialized.state, pilot_initialized.plan
    pilot_reference = LS.initialize(pilot_problem, copy(pilot_state.C),
        copy(pilot_state.b); plan=pilot_plan)
    pilot_coverage = dense_scaled_channel_update!(
        pilot_problem, pilot_reference, config)
    pilot_update = LS.channel_update!(pilot_problem, pilot_state; config,
        kkt_tolerance=1e-10)
    @test pilot_coverage.fixed_responses > 0
    @test pilot_coverage.uncertain_responses > 0
    @test pilot_update.stationarity_passed
    @test pilot_state.C ≈ pilot_reference.C atol=3e-12 rtol=3e-12
end

@testset "normalized ridge-row reference" begin
    x = ComplexF64[0.3 + 0.2im, -0.4 + 0.1im, 0.2 - 0.5im]
    c0 = ComplexF64[0.9 - 0.1im, 0.2 + 0.3im, -0.4 + 0.2im]
    y = 0.7 - 0.6im
    lambda = 4.0
    expected = c0 .+ conj.(x) .* ((y - transpose(x) * c0) /
        (sum(abs2, x) + lambda))
    low_variance = LS._ridge_row_solution(x, y, c0, 0.7, lambda)
    high_variance = LS._ridge_row_solution(x, y, c0, 4.0, lambda)
    @test low_variance ≈ expected atol=3e-14 rtol=3e-14
    @test high_variance ≈ expected atol=3e-14 rtol=3e-14
    @test low_variance == high_variance
end

@testset "finite bit and channel block descent with KKT audit" begin
    fixture = small_fixture()
    initialized = initial_state(fixture)
    problem, state, plan = fixture.problem, initialized.state, initialized.plan
    config = LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0)

    before_b = LS.augmented_objective(problem, state, plan; config).loss
    bit = LS.bit_block!(problem, state, plan; config,
        tolerance=1e-8, max_sweeps=200)
    after_b = LS.augmented_objective(problem, state, plan; config).loss
    audited = LS.projected_coordinate_kkt(
        bit.workspace, problem, state, plan; config)
    @test isfinite(before_b) && isfinite(after_b)
    @test bit.converged
    @test audited == bit.final_kkt
    @test audited.maximum_projected_residual <= 1e-8
    @test bit.maximum_predicted_increase <= 5e-12
    @test all(diff(bit.predicted_objective_history) .<= 5e-11)
    @test after_b <= before_b + 5e-11 * max(1.0, abs(before_b))

    before_C = after_b
    channel = LS.channel_update!(problem, state; config,
        kkt_tolerance=1e-10)
    after_C = LS.augmented_objective(problem, state, plan; config).loss
    @test isfinite(after_C)
    @test channel.stationarity_passed
    @test channel.maximum_relative_kkt <= 1e-10
    @test manual_scaled_channel_kkt(problem, state, config) <= 3e-9
    @test after_C <= before_C + 5e-11 * max(1.0, abs(before_C))
end

@testset "zero beta and EV reduces to frozen LS only when v_s=1" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    initialized = initial_state(fixture)
    plan = initialized.plan
    candidate = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan)
    candidate_config = LS.Config(lambda=0.85, beta=0.0,
        expected_variance_weight=0.0, rho=2.6)
    unequal = LS.augmented_objective(
        problem, candidate, plan; config=candidate_config)
    unequal_manual = manual_terms(
        problem, candidate, plan, candidate_config; augmented=true)
    @test unequal.terms.anchor ≈ unequal_manual.anchor atol=3e-12

    # Only the all-v_s=1 specialization equals the frozen unscaled-anchor LS
    # formulation.  No reduction claim is made for unequal variances.
    problem.variances .= 1.0
    candidate = LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan)
    original = ORIGINAL_LS.initialize(problem, copy(initialized.state.C),
        copy(initialized.state.b); plan)
    original_config = ORIGINAL_LS.Config(lambda=0.85, rho=2.6)
    candidate_objective = LS.augmented_objective(
        problem, candidate, plan; config=candidate_config)
    original_objective = ORIGINAL_LS.augmented_objective(
        problem, original, plan; config=original_config)
    @test candidate_objective.loss == original_objective.loss
    @test candidate_objective.terms.physical ==
        original_objective.terms.physical
    @test candidate_objective.terms.anchor == original_objective.terms.anchor
    @test candidate_objective.terms.consensus ==
        original_objective.terms.consensus

    candidate_workspace = LS.bit_workspace(
        problem, candidate; config=candidate_config)
    original_workspace = ORIGINAL_LS.bit_workspace(
        problem, original; config=original_config)
    @test candidate_workspace.K == original_workspace.K
    @test candidate_workspace.q == original_workspace.q
    @test candidate_workspace.Kx == original_workspace.Kx
    candidate_sweep = LS.bit_sweep!(
        problem, candidate, plan; config=candidate_config)
    original_sweep = ORIGINAL_LS.bit_sweep!(
        problem, original, plan; config=original_config)
    @test candidate.b == original.b
    @test candidate.x == original.x
    @test candidate_sweep.predicted_objective_change ==
        original_sweep.predicted_objective_change

    candidate_channel = LS.channel_update!(
        problem, candidate; config=candidate_config)
    original_channel = ORIGINAL_LS.channel_update!(
        problem, original; config=original_config)
    @test candidate_channel.stationarity_passed
    @test original_channel.stationarity_passed
    @test candidate.C ≈ original.C atol=3e-12 rtol=3e-12
end
