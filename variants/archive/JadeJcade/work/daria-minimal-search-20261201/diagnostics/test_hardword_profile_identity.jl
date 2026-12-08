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
const CANDIDATE_SOURCE = normpath(joinpath(
    @__DIR__, "..", "majorized",
    "least_squares_majorized_parity_admm.jl"))

# Use the exact coordinate/parity implementation and candidate source already
# frozen for the authenticated majorized anchor.  This file is a diagnostic
# identity test; it does not alter or rerun the receiver.
include(FROZEN_COORDINATE_FACADE)
module CandidateBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(CandidateBackend, CANDIDATE_SOURCE)

const LS = CandidateBackend.LeastSquaresParityADMM
const CORE = JadeJcade.ReceiverCore
const TEST_FC = 24_000.0
const TEST_FS = 640.0

function small_fixture()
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
    payload = rand(Xoshiro(20261201), Bool,
        JadeJcade.bitspersymbol(modem))
    transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
    delayed = zeros(ComplexF64, length(transmitted))
    delayed[3:end] .= transmitted[1:end-2]
    received = 0.92cis(0.17) .* transmitted .+
        (0.07 - 0.025im) .* delayed .+
        0.001randn(Xoshiro(20261202), ComplexF64, length(transmitted))
    observations = CORE._frame_observations(modem, received, 1)
    problem = CORE._joint_cz_problem(
        modem, code, [layout], observations; cfo=0.0)
    (; modem, problem)
end

function deterministic_hard_words(problem)
    first = BitVector(isodd(bit) for bit in 1:problem.nbits)
    first[problem.fixed] .= problem.fixed_bits[problem.fixed]
    second = copy(first)
    second[.!problem.fixed] .= .!second[.!problem.fixed]
    first, second
end

function valid_channel_mask(problem)
    valid = falses(size(problem.C0))
    for (symbol, local_problem) in enumerate(problem.locals)
        @inbounds for carrier in local_problem.active
            for slot in axes(problem.C0, 1)
                local_problem.neighbor_idx[slot, carrier] == 0 ||
                    (valid[slot, carrier, symbol] = true)
            end
        end
    end
    valid
end

"""Independent hard-word row profile and its exact minimizing channel."""
function hardword_profile(problem, word, lambda)
    x_bits = 1.0 .- 2.0 .* Float64.(word)
    total = 0.0
    fixed_C0_score = 0.0
    expected_C = copy(problem.C0)
    row_energies = Float64[]
    row_fixed_symbols = Int[]
    row_data_symbols = Int[]
    row_fixed_scores = Float64[]
    row_profiled_scores = Float64[]
    edge_rows = 0

    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = CORE._joint_cz_symbols(local_problem, x_bits)
        variance = Float64(problem.variances[symbol])
        @inbounds for carrier in local_problem.active
            prediction0 = zero(ComplexF64)
            energy = 0.0
            fixed_symbols = 0
            data_symbols = 0
            variables = 0
            for slot in axes(problem.C0, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                value = symbols[neighbor]
                prediction0 += problem.C0[slot, carrier, symbol] * value
                energy += abs2(value)
                fixed_symbols += local_problem.symbol_slots[neighbor] == 0
                data_symbols += local_problem.symbol_slots[neighbor] > 0
                variables += 1
            end
            variables < size(problem.C0, 1) && (edge_rows += 1)
            mismatch = problem.y[carrier, symbol] - prediction0
            fixed_score = abs2(mismatch) / variance
            profiled_score = lambda * abs2(mismatch) /
                (variance * (lambda + energy))
            fixed_C0_score += fixed_score
            total += profiled_score
            push!(row_energies, energy)
            push!(row_fixed_symbols, fixed_symbols)
            push!(row_data_symbols, data_symbols)
            push!(row_fixed_scores, fixed_score)
            push!(row_profiled_scores, profiled_score)

            correction = mismatch / (lambda + energy)
            for slot in axes(problem.C0, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                expected_C[slot, carrier, symbol] =
                    problem.C0[slot, carrier, symbol] +
                    conj(symbols[neighbor]) * correction
            end
        end
    end
    (; total, fixed_C0_score, expected_C, row_energies,
       row_fixed_symbols, row_data_symbols, row_fixed_scores,
       row_profiled_scores, edge_rows)
end

@testset "hard-QPSK conditional channel profile identity" begin
    fixture = small_fixture()
    problem = fixture.problem
    # Exercise the explicit 1/v_s normalization without relying on the
    # fixture's pilot-derived numerical value.
    problem.variances .= 0.73
    plan = LS.prepare(problem)
    config = LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0)
    words = deterministic_hard_words(problem)
    valid = valid_channel_mask(problem)
    profiles = NamedTuple[]

    for (index, word) in enumerate(words)
        @testset "hard word $index" begin
            state = LS.initialize(problem, copy(problem.C0),
                Float64.(word); plan)
            profile = hardword_profile(problem, word, config.lambda)
            push!(profiles, profile)
            update = LS.channel_update!(problem, state; config,
                kkt_tolerance=1e-10)
            evaluated = LS.objective(problem, state, plan; config)

            @test update.stationarity_passed
            @test update.conditional_exact
            @test state.C ≈ profile.expected_C atol=3e-12 rtol=3e-12
            @test state.C[.!valid] == problem.C0[.!valid]
            @test evaluated.terms.expected_variance <= 1e-12
            @test evaluated.terms.binary == 0.0
            @test evaluated.terms.consensus == 0.0
            @test evaluated.loss ≈ profile.total atol=3e-10 rtol=3e-12
            @test evaluated.terms.physical + evaluated.terms.anchor ≈
                profile.total atol=3e-10 rtol=3e-12
            @test all(energy -> isapprox(energy, round(energy);
                atol=8eps(Float64), rtol=0), profile.row_energies)
            @test all(>(0), profile.row_fixed_symbols .+
                profile.row_data_symbols)
        end
    end

    coverage = first(profiles)
    @test coverage.edge_rows > 0
    @test count(.!valid) > 0
    @test sum(coverage.row_fixed_symbols) > 0
    @test sum(coverage.row_data_symbols) > 0
    @test length(unique(round.(Int, coverage.row_energies))) > 1

    # On any common-energy row group, profiling multiplies the fixed-C0 WLS
    # score by one positive, word-independent constant. Hence its two-word
    # ranking is exactly the fixed-channel ranking on that group.
    common_energy = maximum(coverage.row_energies)
    indices = findall(==(common_energy), coverage.row_energies)
    fixed_gap = sum(profiles[1].row_fixed_scores[indices]) -
        sum(profiles[2].row_fixed_scores[indices])
    profiled_gap = sum(profiles[1].row_profiled_scores[indices]) -
        sum(profiles[2].row_profiled_scores[indices])
    factor = config.lambda / (config.lambda + common_energy)
    @test !isempty(indices)
    @test profiled_gap ≈ factor * fixed_gap atol=3e-10 rtol=3e-12

    # Structural measurement for the registered endpoint diagnostic. The
    # identity above does not assume a diagonal C0, but a diagonal C0 makes
    # its fixed-pilot-channel interpretation especially direct.
    off_diagonal_energy = 0.0
    diagonal_energy = 0.0
    for (symbol, local_problem) in enumerate(problem.locals)
        diagonal_slot = local_problem.ici_half_width + 1
        @inbounds for carrier in local_problem.active
            for slot in axes(problem.C0, 1)
                local_problem.neighbor_idx[slot, carrier] == 0 && continue
                energy = abs2(problem.C0[slot, carrier, symbol])
                if slot == diagonal_slot
                    diagonal_energy += energy
                else
                    off_diagonal_energy += energy
                end
            end
        end
    end
    @test isfinite(diagonal_energy) && diagonal_energy > 0
    @test isfinite(off_diagonal_energy) && off_diagonal_energy >= 0
    edge_rows = coverage.edge_rows
    padding_coefficients = count(.!valid)
    fixed_symbol_uses = sum(coverage.row_fixed_symbols)
    data_symbol_uses = sum(coverage.row_data_symbols)
    row_energies = sort(unique(round.(Int, coverage.row_energies)))
    @info "hard-word profile coverage" edge_rows padding_coefficients fixed_symbol_uses data_symbol_uses row_energies diagonal_energy off_diagonal_energy
end
