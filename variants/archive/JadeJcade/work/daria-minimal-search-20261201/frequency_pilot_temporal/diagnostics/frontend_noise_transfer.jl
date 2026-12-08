module FrontendNoiseTransfer

using LinearAlgebra
using Random

export TransferGeometry,
       geometry_parameters,
       sinc_coefficients,
       analytic_rows,
       registered_checks,
       transfer_estimate,
       transfer_report

const REGISTERED_SEED = UInt32(0x5a17c0de)
const FIXED_VECTOR_SEED = UInt32(0x46f17ed2)
const REGISTERED_REPLICATIONS = 1024
const REGISTERED_FIXED_VECTORS = 4
const COMPARISON_TOLERANCE = 1.0e-12

"""
All quantities needed for the fixed conditional linear transform from the
original modem-rate receive vector to the selected full FFTs.

`payload_start` and all interpolation coordinates are zero based, matching
the frozen TwoLFM implementation. `inactive_bins` are one-based Julia FFT-bin
indices. `residual_cfo` is measured in subcarrier spacings.
"""
struct TransferGeometry
    input_length::Int
    output_samples::Int
    payload_start::Int
    payload_samples::Int
    N::Int
    cp::Int
    symbols::Int
    fs::Float64
    timing_samples::Float64
    time_scale::Float64
    frequency_offset_hz::Float64
    residual_cfo::Float64
    inactive_bins::Vector{Int}
end

function TransferGeometry(; input_length, output_samples, payload_start,
        payload_samples, N, cp, symbols, fs, timing_samples, time_scale,
        frequency_offset_hz, residual_cfo, inactive_bins)
    input_length = Int(input_length)
    output_samples = Int(output_samples)
    payload_start = Int(payload_start)
    payload_samples = Int(payload_samples)
    N = Int(N)
    cp = Int(cp)
    symbols = Int(symbols)
    fs = Float64(fs)
    timing_samples = Float64(timing_samples)
    time_scale = Float64(time_scale)
    frequency_offset_hz = Float64(frequency_offset_hz)
    residual_cfo = Float64(residual_cfo)
    inactive_bins = Int.(collect(inactive_bins))

    input_length > 0 || throw(ArgumentError("input_length must be positive"))
    output_samples > 0 || throw(ArgumentError("output_samples must be positive"))
    payload_start >= 0 || throw(ArgumentError("payload_start must be nonnegative"))
    payload_samples > 0 || throw(ArgumentError("payload_samples must be positive"))
    N > 0 && cp >= 0 && symbols > 0 || throw(ArgumentError(
        "N and symbols must be positive and cp must be nonnegative"))
    symbols * (N + cp) == payload_samples || throw(DimensionMismatch(
        "the registered OFDM blocks must exactly fill the corrected payload"))
    output_samples >= payload_samples || throw(DimensionMismatch(
        "the corrected output is shorter than its payload"))
    isfinite(fs) && fs > 0.0 || throw(ArgumentError(
        "fs must be finite and positive"))
    isfinite(timing_samples) && isfinite(time_scale) && time_scale > 0.0 ||
        throw(ArgumentError("timing and time scale must be finite, with positive scale"))
    isfinite(frequency_offset_hz) && isfinite(residual_cfo) ||
        throw(ArgumentError("frequency offsets must be finite"))
    abs(residual_cfo) < N / 2 || throw(ArgumentError(
        "residual_cfo lies outside the frozen receiver's admissible range"))
    !isempty(inactive_bins) && issorted(inactive_bins) &&
        allunique(inactive_bins) && all(bin -> 1 <= bin <= N, inactive_bins) ||
        throw(ArgumentError(
            "inactive_bins must be distinct, increasing one-based FFT indices"))

    TransferGeometry(input_length, output_samples, payload_start,
        payload_samples, N, cp, symbols, fs, timing_samples, time_scale,
        frequency_offset_hz, residual_cfo, inactive_bins)
end

function geometry_parameters(g::TransferGeometry)
    (; input_length=g.input_length,
       output_samples=g.output_samples,
       payload_start=g.payload_start,
       payload_samples=g.payload_samples,
       N=g.N,
       cp=g.cp,
       symbols=g.symbols,
       fs=g.fs,
       timing_samples=g.timing_samples,
       time_scale=g.time_scale,
       frequency_offset_hz=g.frequency_offset_hz,
       residual_cfo=g.residual_cfo,
       inactive_bins=copy(g.inactive_bins),
       row_order="symbol_major_bin_minor",
       input_indexing="one_based_for_returned_coefficients",
       interpolation_coordinates="zero_based")
end

"""
Return the exact finite-input coefficients used by the frozen normalized
32-tap Lanczos sampler. Returned indices are one based. The normalization
includes all 32 weights even when some corresponding input indices lie beyond
the finite vector, exactly matching the frozen zero-boundary rule.
"""
function sinc_coefficients(input_length::Integer, t::Real)
    input_length = Int(input_length)
    t = Float64(t)
    input_length > 0 || throw(ArgumentError("input_length must be positive"))
    isfinite(t) || throw(ArgumentError("interpolation coordinate must be finite"))

    nearest = round(Int, t)
    if abs(t - nearest) <= 8eps(max(abs(t), 1.0))
        if 0 <= nearest < input_length
            return (; indices=Int[nearest + 1], coefficients=Float64[1.0],
                normalization=1.0, integer_case=true,
                support_start=nearest, support_stop=nearest)
        end
        return (; indices=Int[], coefficients=Float64[],
            normalization=1.0, integer_case=true,
            support_start=nearest, support_stop=nearest)
    end

    center = floor(Int, t)
    indices = Int[]
    weights = Float64[]
    normalization = 0.0
    for j in center - 15:center + 16
        d = t - j
        weight = sinc(d) * sinc(d / 16)
        normalization += weight
        if 0 <= j < input_length
            push!(indices, j + 1)
            push!(weights, weight)
        end
    end
    isfinite(normalization) && !iszero(normalization) || throw(ArgumentError(
        "Lanczos normalization is zero or nonfinite"))
    coefficients = weights ./ normalization
    all(isfinite, coefficients) || throw(ArgumentError(
        "Lanczos coefficients are nonfinite"))
    (; indices, coefficients, normalization, integer_case=false,
       support_start=center - 15, support_stop=center + 16)
end

@inline function _row_index(g::TransferGeometry, symbol::Int, bin_position::Int)
    (symbol - 1) * length(g.inactive_bins) + bin_position
end

"""
Construct H such that `H * received` is the twenty registered full-FFT values.
Rows are ordered by symbol and then by `inactive_bins`.
"""
function analytic_rows(g::TransferGeometry)
    row_count = g.symbols * length(g.inactive_bins)
    H = zeros(ComplexF64, row_count, g.input_length)
    block_length = g.N + g.cp

    for symbol in 1:g.symbols
        for q in 0:g.N - 1
            corrected_index = (symbol - 1) * block_length + g.cp + q
            corrected_index < g.payload_samples || throw(ArgumentError(
                "useful OFDM sample lies beyond the corrected payload"))
            t = g.timing_samples +
                g.time_scale * (g.payload_start + corrected_index)
            interpolation = sinc_coefficients(g.input_length, t)
            frontend_phase = cis(-2pi * g.frequency_offset_hz * t / g.fs)
            residual_phase = cis(-2pi * g.residual_cfo * corrected_index / g.N)
            for (bin_position, bin) in pairs(g.inactive_bins)
                fft_phase = cis(-2pi * (bin - 1) * q / g.N)
                factor = frontend_phase * residual_phase * fft_phase
                row = _row_index(g, symbol, bin_position)
                for position in eachindex(interpolation.indices)
                    input_index = interpolation.indices[position]
                    H[row, input_index] +=
                        factor * interpolation.coefficients[position]
                end
            end
        end
    end

    all(isfinite, H) || error("analytic frontend rows contain a nonfinite value")
    H
end

_maxabs(values) = isempty(values) ? 0.0 : maximum(abs, values)

function _normalized_error(left, right)
    length(left) == length(right) || throw(DimensionMismatch(
        "comparison vectors have different lengths"))
    numerator = _maxabs(left .- right)
    scale = max(1.0, _maxabs(left), _maxabs(right))
    (; numerator, scale, normalized=numerator / scale)
end

function _sinc_case(frozen_sinc, input_length::Int, label::String, t::Float64)
    analytic = sinc_coefficients(input_length, t)
    center = floor(Int, t)
    probe_start = max(1, center - 16 + 1)
    probe_stop = min(input_length, center + 17 + 1)
    probe_indices = probe_start <= probe_stop ?
        collect(probe_start:probe_stop) : Int[]
    for index in analytic.indices
        index in probe_indices || push!(probe_indices, index)
    end
    sort!(unique!(probe_indices))

    expected_by_index = Dict(index => coefficient for
        (index, coefficient) in zip(analytic.indices, analytic.coefficients))
    basis = zeros(ComplexF64, input_length)
    observed = Vector{ComplexF64}(undef, length(probe_indices))
    expected = Vector{ComplexF64}(undef, length(probe_indices))
    for (position, index) in pairs(probe_indices)
        basis[index] = 1.0 + 0.0im
        observed[position] = ComplexF64(frozen_sinc(basis, t))
        basis[index] = 0.0 + 0.0im
        expected[position] = ComplexF64(get(expected_by_index, index, 0.0))
    end
    coefficient_error = _normalized_error(observed, expected)

    deterministic = ComplexF64[
        complex(sin(0.013 * index) + 0.1cos(0.031 * index),
                cos(0.017 * index) - 0.2sin(0.029 * index))
        for index in 1:input_length]
    expected_value = sum(analytic.coefficients .* deterministic[analytic.indices])
    observed_value = ComplexF64(frozen_sinc(deterministic, t))
    action_error = _normalized_error([observed_value], [expected_value])
    passed = coefficient_error.normalized <= COMPARISON_TOLERANCE &&
        action_error.normalized <= COMPARISON_TOLERANCE

    (; label, coordinate=t,
       integer_case=analytic.integer_case,
       support_start=analytic.support_start,
       support_stop=analytic.support_stop,
       retained_coefficient_count=length(analytic.indices),
       probed_coefficient_count=length(probe_indices),
       normalization=analytic.normalization,
       coefficient_max_absolute_error=coefficient_error.numerator,
       coefficient_normalized_error=coefficient_error.normalized,
       action_absolute_error=action_error.numerator,
       action_normalized_error=action_error.normalized,
       tolerance=COMPARISON_TOLERANCE,
       passed)
end

function _sinc_checks(g::TransferGeometry, frozen_sinc)
    g.input_length >= 64 || throw(ArgumentError(
        "registered interpolation checks require at least 64 input samples"))
    middle = div(g.input_length, 2)
    locations = [
        ("integer_interior", Float64(middle)),
        ("fractional_interior", middle + 0.375),
        ("fractional_left_boundary", -0.25),
        ("fractional_right_boundary", g.input_length - 0.75),
    ]
    cases = [_sinc_case(frozen_sinc, g.input_length, label, coordinate)
        for (label, coordinate) in locations]
    (; passed=all(result -> result.passed, cases),
       cases,
       case_count=length(cases),
       coefficient_definition="normalized_32_tap_lanczos_with_zero_boundary")
end

function _fixed_vector_checks(g::TransferGeometry, H, frozen_forward)
    rng = MersenneTwister(FIXED_VECTOR_SEED)
    cases = NamedTuple[]
    for vector_index in 1:REGISTERED_FIXED_VECTORS
        input = (randn(rng, g.input_length) .+
            im .* randn(rng, g.input_length)) ./ sqrt(2.0)
        analytic = H * input
        frozen = ComplexF64.(collect(frozen_forward(input)))
        length(frozen) == size(H, 1) || throw(DimensionMismatch(
            "frozen_forward must return one value per analytic row"))
        all(isfinite, frozen) || throw(ArgumentError(
            "frozen_forward returned a nonfinite value"))
        error = _normalized_error(analytic, frozen)
        push!(cases, (; vector_index,
            maximum_absolute_error=error.numerator,
            normalization_scale=error.scale,
            normalized_error=error.normalized,
            tolerance=COMPARISON_TOLERANCE,
            passed=error.normalized <= COMPARISON_TOLERANCE))
    end
    (; passed=all(result -> result.passed, cases),
       seed="0x46f17ed2",
       vector_count=REGISTERED_FIXED_VECTORS,
       complex_input_variance=1.0,
       cases)
end

function _unit_limit_check(g::TransferGeometry)
    unit = TransferGeometry(
        input_length=g.input_length,
        output_samples=g.output_samples,
        payload_start=g.payload_start,
        payload_samples=g.payload_samples,
        N=g.N,
        cp=g.cp,
        symbols=g.symbols,
        fs=g.fs,
        timing_samples=0.0,
        time_scale=1.0,
        frequency_offset_hz=0.0,
        residual_cfo=0.0,
        inactive_bins=g.inactive_bins)
    unit.payload_start + unit.payload_samples - 1 < unit.input_length ||
        throw(ArgumentError(
            "integer unit-gain limit must lie strictly inside the input"))
    gains = vec(sum(abs2, analytic_rows(unit); dims=2))
    relative_errors = abs.(gains .- unit.N) ./ unit.N
    maximum_relative_error = maximum(relative_errors)
    (; passed=maximum_relative_error <= COMPARISON_TOLERANCE,
       row_gains=gains,
       expected_gain=Float64(unit.N),
       maximum_relative_error,
       tolerance=COMPARISON_TOLERANCE,
       estimator_reduction="pooled_fft_energy_divided_by_N")
end

function _monte_carlo_check(H)
    rng = MersenneTwister(REGISTERED_SEED)
    replications = REGISTERED_REPLICATIONS
    batch_size = 32
    row_covariance = H * adjoint(H)
    expected_pooled_energy = sum(abs2, H)
    variance_per_replication = sum(abs2, row_covariance)
    standard_error = sqrt(variance_per_replication / replications)
    isfinite(expected_pooled_energy) && expected_pooled_energy > 0.0 ||
        error("Monte Carlo expectation must be finite and positive")
    isfinite(standard_error) && standard_error > 0.0 ||
        error("Monte Carlo standard error must be finite and positive")

    observed_sum = 0.0
    completed = 0
    while completed < replications
        count = min(batch_size, replications - completed)
        input = (randn(rng, size(H, 2), count) .+
            im .* randn(rng, size(H, 2), count)) ./ sqrt(2.0)
        transformed = H * input
        observed_sum += sum(abs2, transformed)
        completed += count
    end
    observed_mean = observed_sum / replications
    absolute_error = abs(observed_mean - expected_pooled_energy)
    standard_error_multiples = absolute_error / standard_error
    (; passed=standard_error_multiples <= 5.0,
       skipped=false,
       seed="0x5a17c0de",
       replications,
       batch_size,
       complex_input_variance=1.0,
       expected_pooled_energy,
       observed_pooled_energy_mean=observed_mean,
       correlated_row_variance=variance_per_replication,
       analytic_standard_error=standard_error,
       absolute_error,
       standard_error_multiples,
       tolerance_standard_errors=5.0,
       covariance_definition="Q_equals_H_times_H_adjoint")
end

"""
Run the four preregistered implementation checks. `frozen_sinc(x,t)` must call
the frozen `_sinc_sample`. `frozen_forward(x)` must use the same recorded
TwoLFM parameters and then the frozen CP removal, FFT, and residual-CFO path,
returning the registered rows in symbol-major/bin-minor order.
"""
function registered_checks(g::TransferGeometry; frozen_sinc, frozen_forward)
    H = analytic_rows(g)
    sinc_check = _sinc_checks(g, frozen_sinc)
    fixed_vectors = _fixed_vector_checks(g, H, frozen_forward)
    unit_limit = _unit_limit_check(g)
    # The analytic H may drive the batched Monte Carlo only after its action
    # has independently matched the frozen frontend/CP/FFT/CFO implementation.
    monte_carlo = if fixed_vectors.passed
        _monte_carlo_check(H)
    else
        (; passed=false,
           skipped=true,
           reason="frozen_forward_fixed_vector_prerequisite_failed",
           seed="0x5a17c0de",
           replications=REGISTERED_REPLICATIONS,
           tolerance_standard_errors=5.0)
    end
    gains = vec(sum(abs2, H; dims=2))
    all(value -> isfinite(value) && value > 0.0, gains) || error(
        "registered row gains must be finite and positive")
    (; passed=sinc_check.passed && fixed_vectors.passed &&
           unit_limit.passed && monte_carlo.passed,
       interpolation_coefficients=sinc_check,
       frozen_forward_fixed_vectors=fixed_vectors,
       integer_timing_unit_gain=unit_limit,
       correlated_row_monte_carlo=monte_carlo,
       row_gains=gains,
       total_gain=sum(gains),
       row_count=length(gains),
       test_group_count=4)
end

function _full_fft_vectors(g::TransferGeometry, full_ffts)
    vectors = if full_ffts isa AbstractMatrix
        size(full_ffts) == (g.N, g.symbols) || throw(DimensionMismatch(
            "full-FFT matrix must have dimensions N by symbols"))
        [ComplexF64.(collect(view(full_ffts, :, symbol)))
            for symbol in 1:g.symbols]
    else
        length(full_ffts) == g.symbols || throw(DimensionMismatch(
            "one full FFT is required per symbol"))
        [ComplexF64.(collect(full_ffts[symbol]))
            for symbol in 1:g.symbols]
    end
    all(values -> length(values) == g.N && all(isfinite, values), vectors) ||
        throw(ArgumentError("full FFTs must be finite vectors of length N"))
    vectors
end

"""Apply the registered gain denominator to the unchanged twenty-bin energy."""
function transfer_estimate(g::TransferGeometry, full_ffts, scales)
    vectors = _full_fft_vectors(g, full_ffts)
    scales = Float64.(collect(scales))
    length(scales) == g.symbols || throw(DimensionMismatch(
        "one positive scale is required per symbol"))
    all(value -> isfinite(value) && value > 0.0, scales) || throw(ArgumentError(
        "symbol scales must be finite and positive"))

    H = analytic_rows(g)
    row_gains = vec(sum(abs2, H; dims=2))
    all(value -> isfinite(value) && value > 0.0, row_gains) || error(
        "each analytic row gain must be finite and positive")
    total_gain = sum(row_gains)
    isfinite(total_gain) && total_gain > 0.0 || error(
        "total analytic gain must be finite and positive")

    per_symbol_bin_energies = Vector{Vector{Float64}}(undef, g.symbols)
    per_symbol_energy_sums = Vector{Float64}(undef, g.symbols)
    numerator = 0.0
    for symbol in 1:g.symbols
        energies = Float64[abs2(vectors[symbol][bin]) for bin in g.inactive_bins]
        all(value -> isfinite(value) && value >= 0.0, energies) || error(
            "inactive-bin energy is nonfinite or negative")
        per_symbol_bin_energies[symbol] = energies
        per_symbol_energy_sums[symbol] = sum(energies)
        numerator += per_symbol_energy_sums[symbol]
    end
    isfinite(numerator) && numerator >= 0.0 || error(
        "pooled inactive-bin numerator is invalid")
    input_noise_estimate = numerator / total_gain
    isfinite(input_noise_estimate) && input_noise_estimate > 0.0 || error(
        "input-noise estimate must be finite and positive")
    pilot_noise = g.N .* input_noise_estimate ./ abs2.(scales)
    all(value -> isfinite(value) && value > 0.0, pilot_noise) || error(
        "pilot-noise estimates must be finite and positive")

    row_symbols = repeat(collect(1:g.symbols);
        inner=length(g.inactive_bins))
    row_bins = repeat(g.inactive_bins; outer=g.symbols)
    (; definition="unchanged_inactive_energy_over_conditional_frontend_gain",
       inactive_bins=copy(g.inactive_bins),
       row_order="symbol_major_bin_minor",
       row_symbols,
       row_bins,
       row_gains,
       total_gain,
       total_gain_normalized_by_N_and_row_count=
           total_gain / (g.N * length(row_gains)),
       per_symbol_bin_energies,
       per_symbol_energy_sums,
       numerator,
       input_noise_estimate,
       scales,
       pilot_noise,
       pilot_noise_definition="N_times_input_noise_estimate_divided_by_scale_squared",
       clipping=false,
       gain_floor=false,
       fitted_multiplier=false,
       gain_dependent_bin_selection=false,
       trimming=false,
       edge_removal=false)
end

function transfer_report(g::TransferGeometry, full_ffts, scales;
        frozen_sinc, frozen_forward)
    checks = registered_checks(g; frozen_sinc, frozen_forward)
    estimate = transfer_estimate(g, full_ffts, scales)
    isapprox(checks.total_gain, estimate.total_gain;
        atol=0.0, rtol=8eps(Float64)) || error(
            "check and estimate gain totals disagree")
    (; passed=checks.passed,
       parameters=geometry_parameters(g),
       checks,
       estimate,
       exact_noise_accessed=false,
       truth_accessed=false,
       receiver_solve_count=0,
       channel_update_count=0,
       bit_update_count=0,
       replica_update_count=0,
       dual_update_count=0)
end

end # module FrontendNoiseTransfer
