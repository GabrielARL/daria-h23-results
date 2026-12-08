module InactiveBinVariance

using FFTW
using Random
using Statistics

export estimate_inactive_bin_variance, run_toy_tests

function _validated_problem(problem)
    hasproperty(problem, :locals) || throw(ArgumentError(
        "problem does not expose symbol-local records"))
    hasproperty(problem, :scales) || throw(ArgumentError(
        "problem does not expose per-symbol scales"))
    hasproperty(problem, :y) || throw(ArgumentError(
        "problem does not expose the received-bin array"))
    N = size(problem.y, 1)
    symbols = length(problem.locals)
    N > 0 && symbols > 0 || throw(ArgumentError(
        "problem must contain FFT bins and OFDM symbols"))
    size(problem.y, 2) == symbols || throw(DimensionMismatch(
        "received-bin and local-record symbol counts differ"))
    length(problem.scales) == symbols || throw(DimensionMismatch(
        "scale and local-record symbol counts differ"))
    scales = Float64.(problem.scales)
    all(value -> isfinite(value) && value > 0.0, scales) ||
        throw(ArgumentError("scales must be finite and positive"))
    (; N, symbols, scales)
end

"""
Compute the one preregistered inactive-bin estimate.

For each OFDM symbol, the inactive set is literally the complement of
`local.active` in `1:N`. Every inactive-bin squared magnitude is retained.
No trimming, edge removal, window, fitted coefficient, or robust location is
applied.
"""
function estimate_inactive_bin_variance(problem)
    dimensions = _validated_problem(problem)
    N, symbols, scales = dimensions.N, dimensions.symbols, dimensions.scales
    inactive_indices = Vector{Vector{Int}}(undef, symbols)
    inactive_counts = Vector{Int}(undef, symbols)
    per_bin_energies = Vector{Vector{Float64}}(undef, symbols)
    per_symbol_energy_sums = Vector{Float64}(undef, symbols)
    per_symbol_bin_means = Vector{Float64}(undef, symbols)

    total_energy = 0.0
    total_bin_count = 0
    for symbol in 1:symbols
        local_problem = problem.locals[symbol]
        hasproperty(local_problem, :active) || throw(ArgumentError(
            "symbol $symbol does not expose active FFT bins"))
        hasproperty(local_problem, :full_fft) || throw(ArgumentError(
            "symbol $symbol does not expose its full FFT"))
        full_fft = ComplexF64.(local_problem.full_fft)
        length(full_fft) == N || throw(DimensionMismatch(
            "symbol $symbol full FFT length differs from N"))
        all(isfinite, full_fft) || throw(ArgumentError(
            "symbol $symbol full FFT contains a nonfinite value"))
        active = sort!(unique!(Int.(collect(local_problem.active))))
        all(bin -> 1 <= bin <= N, active) || throw(ArgumentError(
            "symbol $symbol active FFT bin lies outside 1:N"))
        active_mask = falses(N)
        active_mask[active] .= true
        inactive = findall(!, active_mask)
        isempty(inactive) && throw(ArgumentError(
            "symbol $symbol has no inactive FFT bin"))
        energies = Float64[abs2(full_fft[bin]) for bin in inactive]
        all(value -> isfinite(value) && value >= 0.0, energies) ||
            throw(ArgumentError(
                "symbol $symbol inactive-bin energy is invalid"))
        contribution = sum(energies)
        inactive_indices[symbol] = inactive
        inactive_counts[symbol] = length(inactive)
        per_bin_energies[symbol] = energies
        per_symbol_energy_sums[symbol] = contribution
        per_symbol_bin_means[symbol] = contribution / length(inactive)
        total_energy += contribution
        total_bin_count += length(inactive)
    end
    total_bin_count > 0 || error("inactive-bin pool is empty")
    vhat_fft = total_energy / total_bin_count
    isfinite(vhat_fft) && vhat_fft > 0.0 || error(
        "pooled inactive-bin variance must be finite and positive")
    pilot_noise = vhat_fft ./ abs2.(scales)
    all(value -> isfinite(value) && value > 0.0, pilot_noise) || error(
        "estimated pilot-noise variances must be finite and positive")
    (; definition=:pooled_mean_all_inactive_fft_bins,
       N, symbol_count=symbols,
       inactive_indices, inactive_counts, per_bin_energies,
       per_symbol_energy_sums, per_symbol_bin_means,
       total_energy, total_bin_count, vhat_fft,
       time_domain_input_variance=vhat_fft / N,
       scales, pilot_noise,
       trimming=false, edge_removal=false, fitted_coefficient=false)
end

function _toy_problem(ffts, active, scales)
    symbols = length(ffts)
    length(active) == symbols == length(scales) ||
        throw(DimensionMismatch("toy symbol counts differ"))
    N = length(ffts[1])
    all(values -> length(values) == N, ffts) ||
        throw(DimensionMismatch("toy FFT lengths differ"))
    locals = [(; active=Int.(active[s]),
        full_fft=ComplexF64.(ffts[s])) for s in 1:symbols]
    (; locals, scales=Float64.(scales), y=zeros(ComplexF64, N, symbols))
end

function _direct_sum_test()
    ffts = [
        ComplexF64[1 + 2im, 3 - im, -2 + 0.5im, 4im],
        ComplexF64[2 - im, -1 - 3im, 0.25 + 0.75im, -4 + 2im],
    ]
    active = [[2], [1, 4]]
    problem = _toy_problem(ffts, active, [2.0, 0.5])
    estimate = estimate_inactive_bin_variance(problem)
    expected_indices = [[1, 3, 4], [2, 3]]
    expected_energies = [
        abs2.(ffts[1][expected_indices[1]]),
        abs2.(ffts[2][expected_indices[2]]),
    ]
    expected_total = sum(sum, expected_energies)
    expected_count = sum(length, expected_indices)
    expected_vhat = expected_total / expected_count
    passed = estimate.inactive_indices == expected_indices &&
        estimate.per_bin_energies == expected_energies &&
        estimate.total_bin_count == expected_count &&
        estimate.total_energy == expected_total &&
        estimate.vhat_fft == expected_vhat &&
        estimate.pilot_noise == expected_vhat ./ abs2.([2.0, 0.5])
    (; passed, expected_indices, expected_energies,
       expected_total, expected_count, expected_vhat,
       observed_vhat=estimate.vhat_fft)
end

function _active_poison_test()
    ffts = [
        ComplexF64[1 + im, 2 - im, 3 + 0.5im, -2im],
        ComplexF64[-1 + 2im, 0.5 - im, -3 + im, 4 + 2im],
    ]
    active = [[1, 3], [2, 4]]
    control = estimate_inactive_bin_variance(
        _toy_problem(ffts, active, [1.0, 1.5]))
    poisoned = deepcopy(ffts)
    for symbol in eachindex(poisoned), bin in active[symbol]
        poisoned[symbol][bin] = complex(1.0e140 * (symbol + bin),
            -1.0e140 * (2symbol + bin))
    end
    altered = estimate_inactive_bin_variance(
        _toy_problem(poisoned, active, [1.0, 1.5]))
    passed = control.inactive_indices == altered.inactive_indices &&
        control.per_bin_energies == altered.per_bin_energies &&
        control.vhat_fft == altered.vhat_fft &&
        control.pilot_noise == altered.pilot_noise
    (; passed, control_vhat=control.vhat_fft,
       poisoned_vhat=altered.vhat_fft,
       unchanged_exactly=control.vhat_fft == altered.vhat_fft)
end

function _scaling_test()
    ffts = [
        ComplexF64[1 + im, 2 - im, -3 + 0.5im, 0.25 - 2im],
        ComplexF64[-1 - im, 0.5 + 2im, 3 - im, -2 + 4im],
    ]
    active = [[2], [3]]
    scales = [0.75, 1.25]
    base = estimate_inactive_bin_variance(
        _toy_problem(ffts, active, scales))
    amplitude = 2.5
    amplitude_scaled = estimate_inactive_bin_variance(
        _toy_problem([amplitude .* values for values in ffts],
            active, scales))
    scale_factor = 3.0
    denominator_scaled = estimate_inactive_bin_variance(
        _toy_problem(ffts, active, scale_factor .* scales))
    rtol = 64eps(Float64)
    amplitude_passed = isapprox(amplitude_scaled.vhat_fft,
        amplitude^2 * base.vhat_fft; rtol, atol=0.0) &&
        all(isapprox.(amplitude_scaled.pilot_noise,
            amplitude^2 .* base.pilot_noise; rtol, atol=0.0))
    denominator_passed =
        denominator_scaled.vhat_fft == base.vhat_fft &&
        all(isapprox.(denominator_scaled.pilot_noise,
            base.pilot_noise ./ scale_factor^2; rtol, atol=0.0))
    (; passed=amplitude_passed && denominator_passed,
       amplitude, scale_factor, amplitude_passed, denominator_passed,
       base_vhat=base.vhat_fft,
       amplitude_scaled_vhat=amplitude_scaled.vhat_fft,
       denominator_scaled_vhat=denominator_scaled.vhat_fft)
end

function _noise_only_monte_carlo_test()
    rng = MersenneTwister(0x5a17c0de)
    N = 32
    symbols_per_replication = 2
    replications = 1024
    active = [2, 7, 19, 31]
    inactive_mask = trues(N)
    inactive_mask[active] .= false
    inactive = findall(inactive_mask)
    input_variance = 0.7
    expected_fft_energy = N * input_variance
    total = 0.0
    count = 0
    for _ in 1:replications, _ in 1:symbols_per_replication
        noise = sqrt(input_variance / 2.0) .* (
            randn(rng, N) .+ im .* randn(rng, N))
        spectrum = fft(noise)
        total += sum(abs2, spectrum[inactive])
        count += length(inactive)
    end
    observed = total / count
    standard_error = expected_fft_energy / sqrt(count)
    error = abs(observed - expected_fft_energy)
    passed = error <= 5.0standard_error
    (; passed, seed="0x5a17c0de", N, symbols_per_replication,
       replications, inactive, sample_count=count, input_variance,
       analytic_fft_expectation=expected_fft_energy,
       observed_fft_mean=observed, analytic_standard_error=standard_error,
       absolute_error=error, standard_error_multiples=error / standard_error,
       tolerance_standard_errors=5.0)
end

function run_toy_tests()
    direct = _direct_sum_test()
    poison = _active_poison_test()
    scaling = _scaling_test()
    monte_carlo = _noise_only_monte_carlo_test()
    (; passed=direct.passed && poison.passed && scaling.passed &&
           monte_carlo.passed,
       direct_summation=direct,
       active_bin_poison_invariance=poison,
       scaling=scaling,
       noise_only_monte_carlo=monte_carlo,
       test_count=4)
end

end # module InactiveBinVariance
