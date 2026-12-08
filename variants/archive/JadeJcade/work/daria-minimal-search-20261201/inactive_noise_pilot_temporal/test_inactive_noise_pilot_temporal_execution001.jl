using Test

# Re-run the complete 544-assertion immediate-parent suite against this
# candidate.  Config.noise_subtraction defaults to zero, so these are exact
# regression tests of the candidate module with the new switch off.
const INZ_PARENT_REGRESSION_TEST = normpath(joinpath(
    @__DIR__, "..", "frequency_pilot_temporal",
    "test_frequency_pilot_temporal_execution003.jl"))
let source = read(INZ_PARENT_REGRESSION_TEST, String)
    source = replace(source,
        "frequency_pilot_temporal_parity_admm.jl" =>
        "inactive_noise_pilot_temporal_parity_admm.jl")
    include_string(Main, source, @__FILE__)
end

using LinearAlgebra
using Random
using Serialization
using SHA
using SparseArrays

inz_sha(path) = bytes2hex(open(SHA.sha256, path))

# The harness adapter of this candidate, for its registered-mechanism audit.
include(joinpath(@__DIR__, "harness-snapshot", "receiver_adapter.jl"))
const INZ_ADAPTER = DARIAMinimalSearchAdapter

# The immediate parent, loaded in the same frozen CoordinateADMM type universe
# for bitwise comparisons with the switch off.
const INZ_PARENT_SOURCE = normpath(joinpath(
    @__DIR__, "..", "frequency_pilot_temporal",
    "frequency_pilot_temporal_parity_admm.jl"))
const INZ_PARENT_SHA256 =
    "8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314"
module InactiveNoiseParentBackend
const CoordinateADMM = Main.CAJODE.CoordinateADMM
end
Base.include(InactiveNoiseParentBackend, INZ_PARENT_SOURCE)
const INZ_PARENT = InactiveNoiseParentBackend.LeastSquaresParityADMM

# The frozen two-chirp front end of the authenticated replay scaffold.
const INZ_FRONTEND_SOURCE = joinpath(
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs",
    "rebecca-fast-full-red-h1-curve-001-a3", "frozen", "sonique", "research",
    "jade", "experiments", "two_lfm", "frontend.jl")
const INZ_FRONTEND_SHA256 =
    "8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49"
const INZ_TRACKING_SHA256 =
    "40423742c02400d924d77e0a3adde41e3899bfa362ed486a155028b3cb751a01"
module InactiveNoiseFrontendBackend end
Base.include(InactiveNoiseFrontendBackend, INZ_FRONTEND_SOURCE)
const INZ_LFM = InactiveNoiseFrontendBackend.TwoLFM
const INZ_FROZEN_TEMPORAL = LS.FrozenTemporal

const INZ_DELTA = 0.926
const INZ_FREQUENCY = 0.2

inz_config(; noise_subtraction=1.0, temporal_weight=1.0,
           frequency_weight=INZ_FREQUENCY, delta=INZ_DELTA) =
    LS.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight),
        delta=Float64(delta),
        frequency_weight=Float64(frequency_weight),
        noise_subtraction=Float64(noise_subtraction))

inz_parent_config(; temporal_weight=1.0, frequency_weight=INZ_FREQUENCY,
                  delta=INZ_DELTA) =
    INZ_PARENT.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=Float64(temporal_weight),
        delta=Float64(delta),
        frequency_weight=Float64(frequency_weight))

function inz_modem(symbols)
    JadeJcade.Jade.Modulation(;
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
end

"""
A received vector passed through the frozen front end at chosen acquisition
parameters, and the receiver problem built from it by the frozen routines.
"""
function inz_fixture(; symbols=3, input_samples=400, timing=7.31,
                     time_scale=0.99991, frequency=0.4, cfo=0.0,
                     noise_variance=0.0, signal=true, delay=7,
                     seed=20261201)
    modem = inz_modem(symbols)
    code = CORE._code(modem)
    layouts = CORE._frame_layouts(modem, TEST_FS)
    block = CORE._blocklen(modem)
    payload_samples = symbols * block
    geometry = INZ_LFM.Geometry(fs=TEST_FS, chirp_samples=32,
        guard_samples=16, payload_samples=payload_samples,
        packet_samples=payload_samples + 96, bandwidth=0.8)
    received = zeros(ComplexF64, input_samples)
    if signal
        payload = rand(Xoshiro(20261203), Bool,
            JadeJcade.framepayloadbits(modem, TEST_FS))
        transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
        packet = INZ_LFM.wrap(transmitted, geometry)
        delay + length(packet) <= input_samples ||
            error("test packet does not fit the received vector")
        received[delay + 1:delay + length(packet)] .= 0.9cis(0.2) .* packet
    end
    if noise_variance > 0
        received .+= sqrt(noise_variance) .*
            randn(Xoshiro(seed), ComplexF64, input_samples)
    end
    parameters = [Float64(timing),
        (Float64(time_scale) - 1.0) * geometry.tail_start,
        Float64(frequency)]
    corrected = INZ_LFM.correct(received, geometry, parameters)
    observations = CORE._frame_observations(modem, corrected, symbols)
    problem = CORE._joint_cz_problem(
        modem, code, layouts, observations; cfo)
    frontend = (; input_samples,
        payload_start=geometry.payload_start,
        payload_samples=geometry.payload_samples,
        fs=geometry.fs,
        timing_samples=parameters[1],
        time_scale=1 + parameters[2] / geometry.tail_start,
        frequency_offset_hz=parameters[3])
    (; modem, code, layouts, geometry, received, corrected, parameters,
       observations, problem, frontend, symbols)
end

"""Full FFTs of an arbitrary received vector through the frozen path."""
function inz_frozen_forward(fixture, values; cfo=fixture.problem.cfo)
    corrected = INZ_LFM.correct(values, fixture.geometry, fixture.parameters)
    observations = CORE._frame_observations(
        fixture.modem, corrected, fixture.symbols)
    [CORE._joint_cz_full_fft(fixture.modem, observations[symbol], symbol, cfo)
        for symbol in 1:fixture.symbols]
end

inz_maxabs(values) = isempty(values) ? 0.0 : maximum(abs, values)
inz_normalized(left, right) =
    inz_maxabs(left .- right) / max(1.0, inz_maxabs(left), inz_maxabs(right))

"""Row gains obtained only from the frozen path acting on basis vectors."""
function inz_independent_gains(fixture, bins)
    gains = [zeros(Float64, length(bins[symbol]))
        for symbol in 1:fixture.symbols]
    basis = zeros(ComplexF64, length(fixture.received))
    for index in eachindex(basis)
        basis[index] = 1.0
        full = inz_frozen_forward(fixture, basis)
        basis[index] = 0.0
        for symbol in 1:fixture.symbols, (row, bin) in enumerate(bins[symbol])
            gains[symbol][row] += abs2(full[symbol][bin])
        end
    end
    gains
end

function inz_initial(problem)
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

@testset "pinned frozen sources" begin
    @test inz_sha(INZ_PARENT_SOURCE) == INZ_PARENT_SHA256
    @test inz_sha(INZ_FRONTEND_SOURCE) == INZ_FRONTEND_SHA256
    @test inz_sha(normpath(joinpath(dirname(INZ_FRONTEND_SOURCE), "..",
        "receiver_diagnostics", "tracking.jl"))) == INZ_TRACKING_SHA256
    @test INZ_PARENT.Coordinate === COORDINATE
    @test LS.Coordinate === COORDINATE
    @test :noise_subtraction in fieldnames(LS.Config)
    @test !(:noise_subtraction in fieldnames(INZ_PARENT.Config))
    @test LS.Config().noise_subtraction == 0.0
end

@testset "noise subtraction zero is the exact immediate-parent receiver" begin
    fixture = multi_symbol_fixture()
    problem = fixture.problem
    problem.variances .= (0.7, 4.0, 1.8)
    seeded = initial_state(fixture)
    initial_C = copy(seeded.state.C)
    initial_b = copy(seeded.state.b)
    candidate_plan = LS.prepare(problem)
    parent_plan = INZ_PARENT.prepare(problem)
    candidate = LS.initialize(
        problem, copy(initial_C), copy(initial_b); plan=candidate_plan)
    parent = INZ_PARENT.initialize(
        problem, copy(initial_C), copy(initial_b); plan=parent_plan)
    candidate_config = inz_config(noise_subtraction=0.0)
    parent_config = inz_parent_config()

    @test LS.augmented_objective(problem, candidate, candidate_plan;
        config=candidate_config) ==
        INZ_PARENT.augmented_objective(problem, parent, parent_plan;
            config=parent_config)

    candidate_work = LS.bit_workspace(
        problem, candidate; config=candidate_config)
    parent_work = INZ_PARENT.bit_workspace(
        problem, parent; config=parent_config)
    @test candidate_work.K == parent_work.K
    @test candidate_work.q == parent_work.q
    @test candidate_work.Kx == parent_work.Kx
    @test candidate_work.variance_concavity == parent_work.variance_concavity

    candidate_bit = LS.majorized_bit_block!(
        problem, candidate, candidate_plan;
        config=candidate_config, tolerance=0.0)
    parent_bit = INZ_PARENT.majorized_bit_block!(
        problem, parent, parent_plan; config=parent_config, tolerance=0.0)
    @test candidate.b == parent.b
    @test candidate.x == parent.x
    @test candidate.parity.z == parent.parity.z
    @test candidate.parity.dual == parent.parity.dual
    @test candidate_bit == parent_bit

    candidate_channel = LS.channel_update!(problem, candidate;
        config=candidate_config, kkt_tolerance=1e-10)
    parent_channel = INZ_PARENT.channel_update!(problem, parent;
        config=parent_config, kkt_tolerance=1e-10)
    @test candidate.C == parent.C
    @test candidate_channel == parent_channel

    parent_solve = INZ_PARENT.solve(problem, initial_C, initial_b;
        plan=parent_plan, config=parent_config, iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false)
    # With the switch off a supplied front-end record must not matter.
    ignored_record = (; input_samples=400, payload_start=48,
        payload_samples=240, fs=TEST_FS, timing_samples=7.31,
        time_scale=0.99991, frequency_offset_hz=0.4)
    for frontend in (nothing, ignored_record)
        candidate_solve = LS.solve(problem, initial_C, initial_b;
            plan=candidate_plan, config=candidate_config, iterations=3,
            bit_kkt_tolerance=0.0, bit_max_sweeps=17,
            channel_kkt_tolerance=1e-10, early_stop_on_accepted=false,
            frontend)
        @test candidate_solve.state.C == parent_solve.state.C
        @test candidate_solve.state.b == parent_solve.state.b
        @test candidate_solve.state.x == parent_solve.state.x
        @test candidate_solve.state.parity.z == parent_solve.state.parity.z
        @test candidate_solve.state.parity.dual ==
            parent_solve.state.parity.dual
        @test candidate_solve.word == parent_solve.word
        @test candidate_solve.syndrome == parent_solve.syndrome
        @test candidate_solve.trace.updates == parent_solve.trace.updates
        @test fp_common_trace_equal(candidate_solve.trace, parent_solve.trace)
        @test candidate_solve.trace.noise_subtraction == 0.0
        @test candidate_solve.trace.temporal_noise_subtraction == :none
        @test candidate_solve.trace.temporal_noise_estimate === nothing
        @test candidate_solve.trace.temporal_noise_estimate_source == :none
        @test !candidate_solve.trace.temporal_noise_metadata_used
        @test candidate_solve.trace.frontend_record_supplied ==
            (frontend !== nothing)
    end
end

@testset "Lanczos coefficients equal the frozen sampler" begin
    frozen_sinc = INZ_LFM.TrackingDiagnostics._sinc_sample
    input_length = 96
    deterministic = ComplexF64[
        complex(sin(0.13 * index) + 0.1cos(0.31 * index),
                cos(0.17 * index) - 0.2sin(0.29 * index))
        for index in 1:input_length]
    coordinates = (48.0, 48.375, 0.0, 95.0, -0.25, 3.5, 95.25, 80.9,
                   -20.4, 120.6, -1.0, 96.0)
    for coordinate in coordinates
        taps = LS.lanczos_coefficients(input_length, coordinate)
        @test length(taps.indices) == length(taps.coefficients)
        @test all(index -> 1 <= index <= input_length, taps.indices)
        expected = Dict(zip(taps.indices, taps.coefficients))
        basis = zeros(ComplexF64, input_length)
        observed = zeros(ComplexF64, input_length)
        reference = zeros(ComplexF64, input_length)
        for index in 1:input_length
            basis[index] = 1.0
            observed[index] = frozen_sinc(basis, coordinate)
            basis[index] = 0.0
            reference[index] = get(expected, index, 0.0)
        end
        @test inz_normalized(observed, reference) <= 1e-15
        action = isempty(taps.indices) ? 0.0im :
            sum(taps.coefficients .* deterministic[taps.indices])
        @test inz_normalized([frozen_sinc(deterministic, coordinate)],
            [action]) <= 1e-13
    end
    integer = LS.lanczos_coefficients(input_length, 17.0)
    @test integer.indices == [18]
    @test integer.coefficients == [1.0]
    outside = LS.lanczos_coefficients(input_length, 500.0)
    @test isempty(outside.indices) && isempty(outside.coefficients)
    interior = LS.lanczos_coefficients(input_length, 40.3)
    @test length(interior.indices) == 32
    @test isapprox(sum(interior.coefficients), 1.0; atol=4eps(Float64))
    edge = LS.lanczos_coefficients(input_length, 2.3)
    @test length(edge.indices) < 32
    @test_throws ArgumentError LS.lanczos_coefficients(0, 1.5)
    @test_throws ArgumentError LS.lanczos_coefficients(input_length, NaN)
    @test_throws ArgumentError LS.lanczos_coefficients(input_length, Inf)
end

@testset "rows reproduce the frozen front end, FFT and residual offset" begin
    cases = (
        (; timing=7.31, time_scale=0.99991, frequency=0.4, cfo=0.0,
           input_samples=400),
        (; timing=7.31, time_scale=0.99991, frequency=0.4, cfo=0.3,
           input_samples=400),
        (; timing=11.06, time_scale=1.00037, frequency=-2.3, cfo=-0.45,
           input_samples=400),
        (; timing=3.0, time_scale=1.0, frequency=0.0, cfo=1.25,
           input_samples=400),
        # Taps before the first and beyond the last received sample.
        (; timing=-40.4, time_scale=0.9996, frequency=1.1, cfo=0.2,
           input_samples=400),
        # The received vector ends inside the payload; it holds noise only.
        (; timing=7.31, time_scale=1.0009, frequency=-0.7, cfo=-0.2,
           input_samples=290, signal=false),
    )
    rng = Xoshiro(0x46f17ed2)
    for case in cases
        fixture = inz_fixture(; case..., noise_variance=0.3, seed=11)
        problem = fixture.problem
        N = size(problem.y, 1)
        @test problem.cfo == case.cfo
        for trial in 1:2
            values = randn(rng, ComplexF64, case.input_samples)
            frozen = inz_frozen_forward(fixture, values)
            for symbol in 1:fixture.symbols
                rows = LS.frontend_rows(problem, fixture.frontend, symbol;
                    bins=1:N)
                @test size(rows) == (N, case.input_samples)
                @test inz_normalized(rows * values, frozen[symbol]) <= 1e-12
            end
        end
        # The problem's own full FFTs are the same linear map of its input.
        for symbol in 1:fixture.symbols
            rows = LS.frontend_rows(problem, fixture.frontend, symbol;
                bins=1:N)
            @test inz_normalized(rows * fixture.received,
                problem.locals[symbol].full_fft) <= 1e-12
        end
    end
    fixture = inz_fixture(noise_variance=0.3)
    problem = fixture.problem
    default_rows = LS.frontend_rows(problem, fixture.frontend, 2)
    bins = LS.inactive_bins(problem)
    @test default_rows ==
        LS.frontend_rows(problem, fixture.frontend, 2; bins=bins[2])
    @test_throws ArgumentError LS.frontend_rows(
        problem, fixture.frontend, 0)
    @test_throws ArgumentError LS.frontend_rows(
        problem, fixture.frontend, fixture.symbols + 1)
    @test_throws ArgumentError LS.frontend_rows(
        problem, fixture.frontend, 1; bins=[0])
    short = merge(fixture.frontend, (; payload_samples=239))
    @test_throws DimensionMismatch LS.frontend_rows(problem, short, 1)
end

@testset "inactive bins are the complement of the active set" begin
    fixture = inz_fixture(noise_variance=0.3)
    problem = fixture.problem
    N = size(problem.y, 1)
    bins = LS.inactive_bins(problem)
    @test length(bins) == fixture.symbols
    @test sum(length, bins) > 0
    for (symbol, local_problem) in enumerate(problem.locals)
        @test issorted(bins[symbol]) && allunique(bins[symbol])
        @test isempty(intersect(bins[symbol], local_problem.active))
        @test sort(vcat(bins[symbol], collect(local_problem.active))) ==
            collect(1:N)
    end
end

@testset "integer timing gives gain N and the plain pooled mean" begin
    fixture = inz_fixture(timing=7.0, time_scale=1.0, frequency=0.0,
        cfo=0.0, noise_variance=0.3)
    problem = fixture.problem
    N = size(problem.y, 1)
    estimate = LS.inactive_noise_estimate(problem, fixture.frontend)
    @test all(gains -> all(gain -> abs(gain - N) <= 1e-12 * N, gains),
        estimate.row_gains)
    count = estimate.inactive_bin_count
    pooled = sum(sum(abs2, problem.locals[symbol].full_fft[bins])
        for (symbol, bins) in enumerate(estimate.inactive_bins))
    @test isapprox(estimate.noise_input_estimate, pooled / (N * count);
        rtol=1e-13)
    @test isapprox(estimate.pooled_gain_per_bin_over_N, 1.0; rtol=1e-12)
end

@testset "estimator arithmetic against the frozen path, invariance, scaling" begin
    for case in (
            (; timing=7.31, time_scale=0.99991, frequency=0.4, cfo=0.0),
            (; timing=11.06, time_scale=1.00037, frequency=-2.3, cfo=-0.45))
        fixture = inz_fixture(; case..., noise_variance=0.3)
        problem = fixture.problem
        N = size(problem.y, 1)
        bins = LS.inactive_bins(problem)
        estimate = LS.inactive_noise_estimate(problem, fixture.frontend)
        independent = inz_independent_gains(fixture, bins)
        for symbol in 1:fixture.symbols
            @test isapprox(estimate.row_gains[symbol], independent[symbol];
                rtol=1e-11)
            @test estimate.bin_energies[symbol] ==
                abs2.(problem.locals[symbol].full_fft[bins[symbol]])
        end
        G = sum(sum, independent)
        numerator = sum(sum(abs2, problem.locals[symbol].full_fft[bins[symbol]])
            for symbol in 1:fixture.symbols)
        @test isapprox(estimate.total_gain, G; rtol=1e-11)
        @test isapprox(estimate.numerator, numerator; rtol=1e-14)
        @test isapprox(estimate.noise_input_estimate, numerator / G;
            rtol=1e-11)
        @test isapprox(estimate.pilot_noise,
            N * (numerator / G) ./ abs2.(problem.scales); rtol=1e-11)
        @test estimate.inactive_bins == bins
        @test estimate.residual_offset == case.cfo
        @test estimate.frontend == LS.frontend_record(fixture.frontend)
        @test !estimate.clipping && !estimate.gain_floor &&
            !estimate.fitted_multiplier && !estimate.bin_selection
        # The non-unit interpolation changes the gains at this timing.
        @test any(gains -> any(gain -> abs(gain - N) > 1e-3 * N, gains),
            estimate.row_gains)

        # Active bins do not enter the estimate.
        saved = [copy(local_problem.full_fft)
            for local_problem in problem.locals]
        for local_problem in problem.locals
            local_problem.full_fft[local_problem.active] .= 1.0e6 - 3.0e5im
        end
        poisoned = LS.inactive_noise_estimate(problem, fixture.frontend)
        @test poisoned.noise_input_estimate == estimate.noise_input_estimate
        @test poisoned.pilot_noise == estimate.pilot_noise
        # Scaling the observation by a scales the estimate by a^2.
        for (local_problem, values) in zip(problem.locals, saved)
            local_problem.full_fft .= 3.0 .* values
        end
        scaled = LS.inactive_noise_estimate(problem, fixture.frontend)
        @test isapprox(scaled.noise_input_estimate,
            9.0 * estimate.noise_input_estimate; rtol=1e-14)
        for (local_problem, values) in zip(problem.locals, saved)
            local_problem.full_fft .= values
        end
        @test LS.inactive_noise_estimate(problem, fixture.frontend).
            noise_input_estimate == estimate.noise_input_estimate
    end
end

@testset "noise-only input: the estimate is unbiased for the input variance" begin
    variance = 0.37
    replications = 192
    reference = inz_fixture(signal=false, noise_variance=variance, seed=1)
    bins = LS.inactive_bins(reference.problem)
    stacked = reduce(vcat, [LS.frontend_rows(reference.problem,
        reference.frontend, symbol; bins=bins[symbol])
        for symbol in 1:reference.symbols])
    G = sum(abs2, stacked)
    covariance = stacked * adjoint(stacked)
    relative_standard_deviation = sqrt(sum(abs2, covariance)) / G
    estimates = Float64[]
    for replication in 1:replications
        fixture = inz_fixture(signal=false, noise_variance=variance,
            seed=0x5a17c0de + replication)
        push!(estimates, LS.inactive_noise_estimate(
            fixture.problem, fixture.frontend).noise_input_estimate)
    end
    mean_ratio = sum(estimates) / replications / variance
    standard_error = relative_standard_deviation / sqrt(replications)
    @test 0 < relative_standard_deviation < 1
    @test abs(mean_ratio - 1.0) <= 5 * standard_error
    # The uncorrected pooled mean is biased low at this non-integer timing.
    @test G / (size(reference.problem.y, 1) * size(stacked, 1)) < 0.999
end

@testset "front-end record validation" begin
    good = (; input_samples=400, payload_start=48, payload_samples=240,
        fs=640.0, timing_samples=7.31, time_scale=0.99991,
        frequency_offset_hz=0.4)
    record = LS.frontend_record(good)
    @test record == good
    @test LS.frontend_record(record) === record || LS.frontend_record(record) == record
    @test LS.frontend_record(merge(good, (; extra=1))) == good
    for bad in (
            merge(good, (; input_samples=0)),
            merge(good, (; payload_start=-1)),
            merge(good, (; payload_samples=0)),
            merge(good, (; fs=0.0)),
            merge(good, (; fs=Inf)),
            merge(good, (; timing_samples=NaN)),
            merge(good, (; time_scale=0.0)),
            merge(good, (; time_scale=-1.0)),
            merge(good, (; time_scale=Inf)),
            merge(good, (; frequency_offset_hz=NaN)))
        @test_throws ArgumentError LS.frontend_record(bad)
    end
    @test_throws ArgumentError LS.frontend_record(
        (; input_samples=400, payload_start=48))
end

@testset "prior equals the frozen derivation at the estimated variances" begin
    fixture = inz_fixture(noise_variance=0.05)
    problem = fixture.problem
    config = inz_config()
    estimate = LS.inactive_noise_estimate(problem, fixture.frontend)
    @test estimate.noise_input_estimate > 0
    frozen = INZ_FROZEN_TEMPORAL.derive_prior(problem;
        anchor_weight=4.0, pilot_noise=estimate.pilot_noise)
    zero = INZ_FROZEN_TEMPORAL.derive_prior(problem;
        anchor_weight=4.0, pilot_noise=zeros(fixture.symbols))
    context = LS.pilot_temporal_context(problem, config;
        frontend=fixture.frontend)
    @test context.prior.precision == frozen.prior.precision
    @test context.prior.gain == frozen.prior.gain
    @test context.precision == frozen.prior.precision
    @test context.noise_subtraction == :frontend_normalized_inactive_bins
    @test !context.noise_metadata_used
    @test context.noise_estimate.noise_input_estimate ==
        estimate.noise_input_estimate
    @test context.noise_estimate.pilot_noise == estimate.pilot_noise
    @test length(context.records) == fixture.symbols - 1
    for (record, reference) in zip(context.records, frozen.records)
        @test record.pilot_noise_this == reference.pilot_noise_this
        @test record.pilot_noise_next == reference.pilot_noise_next
        @test record.noise == reference.noise
        @test record.corrected == reference.corrected
        @test record.raw == reference.raw
        @test record.floor == reference.floor
        @test record.floor_active == reference.floor_active
        @test record.precision == reference.precision
        @test isapprox(record.noise, record.pilot_noise_next +
            abs2(record.gain) * record.pilot_noise_this; rtol=1e-14)
        @test record.precision ==
            1.0 / max(record.raw - record.noise, record.floor)
    end
    # Subtracting a positive variance cannot lower any precision, and the
    # regression raw values are not touched.
    @test all(context.precision .>= zero.prior.precision)
    @test [record.raw for record in context.records] ==
        [record.raw for record in zero.records]

    off = LS.pilot_temporal_context(problem,
        inz_config(noise_subtraction=0.0); frontend=fixture.frontend)
    @test off.precision == zero.prior.precision
    @test off.noise_subtraction == :none
    @test off.noise_estimate === nothing
    @test !hasproperty(first(off.records), :noise)

    @test_throws ArgumentError LS.pilot_temporal_context(problem, config)
    @test_throws ArgumentError LS.derive_pilot_temporal_prior(problem;
        pilot_noise=[-1.0, 0.0, 0.0])
    @test_throws DimensionMismatch LS.derive_pilot_temporal_prior(problem;
        pilot_noise=[0.1, 0.1])
    for bad in (0.5, 2.0, -1.0, NaN, Inf)
        @test_throws ArgumentError LS.pilot_temporal_context(problem,
            inz_config(noise_subtraction=bad); frontend=fixture.frontend)
    end
    @test_throws ArgumentError LS.pilot_temporal_context(problem,
        inz_config(noise_subtraction=1.0, temporal_weight=0.0);
        frontend=fixture.frontend)
end

@testset "the estimated prior reaches the objective and the channel block" begin
    # A larger input variance makes the subtraction visible in the precision.
    fixture = inz_fixture(noise_variance=0.05)
    problem = fixture.problem
    config = inz_config()
    off_config = inz_config(noise_subtraction=0.0)
    context = LS.pilot_temporal_context(problem, config;
        frontend=fixture.frontend)
    off_context = LS.pilot_temporal_context(problem, off_config)
    @test any(context.precision .> off_context.precision)

    initialized = inz_initial(problem)
    state, plan = initialized.state, initialized.plan
    workspace = LS.prepare_workspace(problem; frontend=fixture.frontend)
    @test workspace.frontend == LS.frontend_record(fixture.frontend)
    evaluated = LS.augmented_objective(problem, state, plan;
        config, workspace)
    manual_temporal = LS.temporal_term(problem, state.C, context.prior)
    @test evaluated.terms.temporal == manual_temporal.value
    off_evaluated = LS.augmented_objective(problem, state, plan;
        config=off_config)
    @test evaluated.terms.temporal != off_evaluated.terms.temporal
    @test evaluated.terms.robust_fit == off_evaluated.terms.robust_fit
    @test evaluated.terms.anchor == off_evaluated.terms.anchor
    @test evaluated.terms.smoothness == off_evaluated.terms.smoothness
    @test evaluated.terms.binary == off_evaluated.terms.binary
    @test evaluated.terms.consensus == off_evaluated.terms.consensus
    @test workspace.temporal_prior_derivations == 1
    # Without the record there is no silent fallback to zero subtraction.
    @test_throws ArgumentError LS.augmented_objective(
        problem, state, plan; config)

    rows = rp_manual_energies(problem, state.C, state.x, config)
    weights = [rows.active[row] ? rp_weight(rows.energies[row], config.delta) :
        1.0 for row in eachindex(rows.energies)]
    reference = fp_dense_channel_reference(
        problem, state, config, context, weights)
    off_reference = fp_dense_channel_reference(
        problem, state, off_config, off_context, weights)
    update = LS.channel_update!(problem, state;
        config, kkt_tolerance=1e-10, workspace)
    @test reference.relative_residual <= 5e-12
    @test update.stationarity_passed
    @test update.conditional_surrogate_exact
    @test isapprox(state.C, reference.C; atol=1e-9, rtol=2e-11)
    @test !isapprox(reference.C, off_reference.C; atol=1e-9, rtol=2e-11)
    @test workspace.temporal_prior_derivations == 1
end

@testset "registered solve, trace, determinism, and firewall" begin
    fixture = inz_fixture(noise_variance=0.05)
    problem = fixture.problem
    config = inz_config()
    initialized = inz_initial(problem)
    plan = initialized.plan
    initial_C = copy(initialized.state.C)
    initial_b = copy(initialized.state.b)
    estimate = LS.inactive_noise_estimate(problem, fixture.frontend)
    frozen = INZ_FROZEN_TEMPORAL.derive_prior(problem;
        anchor_weight=4.0, pilot_noise=estimate.pilot_noise)

    solve() = LS.solve(problem, copy(initial_C), copy(initial_b);
        plan, config, iterations=3, bit_kkt_tolerance=0.0,
        bit_max_sweeps=17, channel_kkt_tolerance=1e-10,
        early_stop_on_accepted=false, frontend=fixture.frontend)
    result = solve()
    trace = result.trace
    @test result.numerical_status == :passed
    @test result.state.steps == 3
    @test length(trace.updates) == 3
    @test trace.algorithm ==
        :robust_pilot_temporal_frequency_majorized_parity_admm
    @test trace.noise_subtraction == 1.0
    @test trace.temporal_noise_subtraction ==
        :frontend_normalized_inactive_bins
    @test trace.temporal_noise_estimate_source ==
        :receiver_inactive_fft_bins_and_own_acquisition_record
    @test !trace.temporal_noise_metadata_used
    @test trace.temporal_noise_estimate.noise_input_estimate ==
        estimate.noise_input_estimate
    @test trace.temporal_noise_estimate.pilot_noise == estimate.pilot_noise
    @test trace.temporal_noise_estimate.total_gain == estimate.total_gain
    @test trace.temporal_prior_precision == frozen.prior.precision
    @test trace.temporal_prior_gain == frozen.prior.gain
    @test trace.temporal_prior_derivations == 1
    @test trace.temporal_prior_cached
    @test trace.frontend_record_supplied
    @test trace.frontend_record == LS.frontend_record(fixture.frontend)
    @test trace.temporal_weight == 1.0
    @test trace.frequency_weight == INZ_FREQUENCY
    @test trace.delta == INZ_DELTA
    @test trace.decoder_calls == trace.bp_calls == trace.minsum_calls == 0
    @test trace.weight_refreshes == 6
    @test all(update -> update.completed && update.channel_ran &&
        update.bit_nested_certificate_passed &&
        update.channel_nested_certificate_passed, trace.updates)

    # Every Config field is reported in the trace with its exact value: the
    # condition the harness adapter enforces on every decode.
    for name in fieldnames(LS.Config)
        @test hasproperty(trace, name)
        @test Float64(getproperty(trace, name)) ==
            Float64(getfield(config, name))
    end

    # The adapter's own audit of a switch-on solve, and the durable form of
    # its trace.
    profile = INZ_ADAPTER.ReceiverProfile(
        attempt_id="unit-test", source_sha256=repeat("0", 64),
        config=Dict{Symbol,Float64}(
            :lambda => 4.0, :beta => 0.8, :expected_variance_weight => 1.0,
            :rho => 3.0, :temporal_weight => 1.0, :delta => INZ_DELTA,
            :frequency_weight => INZ_FREQUENCY, :noise_subtraction => 1.0),
        outer_updates=3, bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10)
    adapter_config = INZ_ADAPTER.solver_config(LS, profile)
    @test adapter_config == config
    mechanism = INZ_ADAPTER._audit_registered_mechanism(
        result, adapter_config, profile)
    @test mechanism.protocol_consistent
    @test mechanism.schedule_complete
    @test mechanism.terminal_state_finite
    @test mechanism.effective_config["noise_subtraction"] == 1.0
    @test length(mechanism.effective_config) == length(fieldnames(LS.Config))
    buffer = IOBuffer()
    serialize(buffer, trace)
    seekstart(buffer)
    durable = deserialize(buffer)
    @test durable.temporal_noise_estimate.noise_input_estimate ==
        estimate.noise_input_estimate
    @test durable.temporal_noise_estimate.row_gains == estimate.row_gains
    @test durable.temporal_noise_estimate.inactive_bins ==
        estimate.inactive_bins
    @test durable.frontend_record == LS.frontend_record(fixture.frontend)
    @test durable.temporal_prior_precision == frozen.prior.precision
    @test durable.updates == trace.updates

    repeated = solve()
    @test repeated.state.C == result.state.C
    @test repeated.state.b == result.state.b
    @test repeated.state.parity.z == result.state.parity.z
    @test repeated.state.parity.dual == result.state.parity.dual
    @test repeated.word == result.word
    @test repeated.trace.updates == result.trace.updates

    off = LS.solve(problem, copy(initial_C), copy(initial_b);
        plan, config=inz_config(noise_subtraction=0.0), iterations=3,
        bit_kkt_tolerance=0.0, bit_max_sweeps=17,
        channel_kkt_tolerance=1e-10, early_stop_on_accepted=false,
        frontend=fixture.frontend)
    @test off.state.C != result.state.C
    @test off.trace.temporal_prior_precision != trace.temporal_prior_precision

    # No silent fallback, and no change of record inside one workspace.
    @test_throws ArgumentError LS.solve(problem, copy(initial_C),
        copy(initial_b); plan, config, iterations=1)
    workspace = LS.prepare_workspace(problem; frontend=fixture.frontend)
    other = merge(fixture.frontend, (; timing_samples=8.0))
    @test_throws ArgumentError LS.solve(problem, copy(initial_C),
        copy(initial_b); plan, config, iterations=1, workspace,
        frontend=other)
    same = LS.solve(problem, copy(initial_C), copy(initial_b);
        plan, config, iterations=3, bit_kkt_tolerance=0.0,
        bit_max_sweeps=17, channel_kkt_tolerance=1e-10,
        early_stop_on_accepted=false, workspace,
        frontend=fixture.frontend)
    @test same.state.C == result.state.C

    source = read(joinpath(@__DIR__,
        "inactive_noise_pilot_temporal_parity_admm.jl"), String)
    for forbidden in ("noise_power", "replay_noise", "truth_cache",
                      "truth_word", "oracle", "rand(", "randn(")
        @test !occursin(forbidden, source)
    end
    adapter = read(joinpath(@__DIR__, "harness-snapshot",
        "receiver_adapter.jl"), String)
    call_start = findfirst("getfield(solver, :solve),", adapter)
    call_stop = findfirst("result = timed.value", adapter)
    @test call_start !== nothing && call_stop !== nothing
    solve_call = adapter[first(call_start):first(call_stop)]
    @test occursin("frontend,", solve_call)
    @test !occursin("noise", solve_call)
    @test occursin("exact_replay_noise_power_passed_to_solver=false", adapter)
    runner = read(joinpath(@__DIR__, "harness-snapshot", "run_profile.jl"),
        String)
    record_start = findfirst("function frontend_record(case, context)", runner)
    record_stop = findfirst("function artifact_hashes", runner)
    @test record_start !== nothing && record_stop !== nothing
    record_source = runner[first(record_start):first(record_stop)]
    @test !occursin("noise", record_source)
    @test !occursin("bits", record_source)
end
