module PhysicalBasisGaussianSP

using LinearAlgebra
using SHA
using JadeJcade

include(joinpath(@__DIR__, "..", "..", "..", "vendor", "JunaCore",
                 "src", "FixedPathChannel.jl"))

const RC = JadeJcade.ReceiverCore
const PersistentEdge = RC.PersistentEdge

export ATTEMPT_ID, DEFAULT_DELAYS, DEFAULT_DOPPLERS, Options,
       PhysicalBasis, Problem, GaussianChannelBelief,
       build_basis, from_joint_cz_problem, covariance_aware_llrs!, solve

const ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-001"
const DEFAULT_DELAYS = (0.0, 2.5, 7.0, 10.0)
const DEFAULT_DOPPLERS = (-0.5, 0.0, 0.5)
const CHANNEL_PARAMETER_COUNT = length(DEFAULT_DELAYS) * length(DEFAULT_DOPPLERS)
const _SQRT2 = sqrt(2.0)
const _FIXED_LLR = 50.0

"""Controls for binary sum-product coupled to a Gaussian physical channel."""
Base.@kwdef struct Options
    iterations::Int = 40
    minimum_iterations::Int = 2
    early_exit::Bool = true
    message_damping::Float64 = 1.0
    channel_natural_damping::Float64 = 1.0
    llr_clip::Float64 = 50.0
    precision_jitter::Float64 = 1e-10
end

"""
Twelve-column delay--Doppler response basis.

`atoms[path, term, observation]` multiplies the QPSK symbol associated with
that term and the shared complex path gain. A zero source-carrier entry marks
an absent term.
"""
struct PhysicalBasis
    atoms::Array{ComplexF64,3}
    source_carriers::Matrix{Int}
    observed_carriers::Vector{Int}
    branches::Vector{Int}
    sample_offsets::Vector{Float64}
    delays_samples::Vector{Float64}
    dopplers_bins::Vector{Float64}
end

PhysicalBasis(atoms, source_carriers, observed_carriers, branches,
              delays_samples, dopplers_bins) = PhysicalBasis(
    atoms, source_carriers, observed_carriers, branches,
    zeros(Float64, length(observed_carriers)), delays_samples, dopplers_bins)

"""Joint code/observation problem for the physical-basis receiver."""
struct Problem{M,C}
    m::M
    code::C
    fixed::BitVector
    fixed_bits::BitVector
    nbits::Int
    observations::Vector{ComplexF64}
    noise_variances::Vector{Float64}
    basis::PhysicalBasis
    i_bits::Matrix{Int}
    q_bits::Matrix{Int}
    fixed_i::Matrix{Float64}
    fixed_q::Matrix{Float64}
    prior_mean::Vector{ComplexF64}
    prior_covariance::Matrix{ComplexF64}
end

"""Full-covariance proper-complex Gaussian channel belief in natural form."""
mutable struct GaussianChannelBelief
    prior_precision::Matrix{ComplexF64}
    prior_information::Vector{ComplexF64}
    precision::Matrix{ComplexF64}
    information::Vector{ComplexF64}
    covariance::Matrix{ComplexF64}
    mean::Vector{ComplexF64}
    updates::Int
end

mutable struct _Workspace
    bit_cavity_llrs::Vector{Float64}
    channel_llrs::Vector{Float64}
    mean_design::Vector{ComplexF64}
    design_second::Matrix{ComplexF64}
    target_precision::Matrix{ComplexF64}
    target_information::Vector{ComplexF64}
    response_means::Vector{ComplexF64}
    response_covariance::Matrix{ComplexF64}
    channel_atom_projection::Matrix{ComplexF64}
    symbol_means::Vector{ComplexF64}
    symbol_variances::Vector{Float64}
    seen_bits::BitVector
    touched_bits::Vector{Int}
end

function _validate_options(options::Options)
    options.iterations > 0 || throw(ArgumentError("iterations must be positive"))
    1 <= options.minimum_iterations <= options.iterations || throw(ArgumentError(
        "minimum_iterations must lie in 1:iterations"))
    isfinite(options.message_damping) && 0 < options.message_damping <= 1 ||
        throw(ArgumentError("message_damping must lie in (0,1]"))
    isfinite(options.channel_natural_damping) &&
        0 < options.channel_natural_damping <= 1 || throw(ArgumentError(
        "channel_natural_damping must lie in (0,1]"))
    isfinite(options.llr_clip) && options.llr_clip > 0 ||
        throw(ArgumentError("llr_clip must be finite and positive"))
    isfinite(options.precision_jitter) && options.precision_jitter >= 0 ||
        throw(ArgumentError("precision_jitter must be finite and nonnegative"))
    options
end

function _dictionary(delays, dopplers)
    tau_grid = Float64.(collect(delays))
    nu_grid = Float64.(collect(dopplers))
    isempty(tau_grid) && throw(ArgumentError("the delay grid cannot be empty"))
    isempty(nu_grid) && throw(ArgumentError("the Doppler grid cannot be empty"))
    tau = repeat(tau_grid; inner=length(nu_grid))
    nu = repeat(nu_grid; outer=length(tau_grid))
    length(tau) == CHANNEL_PARAMETER_COUNT || throw(ArgumentError(
        "the physical receiver requires exactly $CHANNEL_PARAMETER_COUNT delay-Doppler coefficients"))
    tau, nu
end

@inline _signed_fft_bin(index::Integer, nfft::Integer) = begin
    bin = Int(index) - 1
    bin <= Int(nfft) ÷ 2 ? bin : bin - Int(nfft)
end

"""
Normalized full-FFT geometric sum
`N⁻¹ Σₙ exp(2πim ξn/N)` in O(1) work.

Reducing `ξ` modulo `N` keeps the phase small. Integer offsets use their
exact DFT orthogonality values; fractional offsets use the normalized sinc
form of the Dirichlet kernel, which remains well conditioned as `ξ → 0`.
"""
@inline function _full_fft_geometric_mean(nfft::Integer, xi::Real)
    N = Int(nfft)
    value = Float64(xi)
    reduced = value - N * round(value / N)
    if isinteger(reduced)
        return iszero(reduced) ? one(ComplexF64) : zero(ComplexF64)
    end
    ComplexF64(cis(pi * reduced * (N - 1) / N) *
               sinc(reduced) / sinc(reduced / N))
end

"""One full-FFT fixed-path atom using the O(1) Dirichlet kernel."""
@inline function _full_fft_atom(nfft::Integer, observed_carrier::Integer,
                                source_carrier::Integer, delay_samples::Real,
                                doppler_bins::Real)
    N = Int(nfft)
    xi = Int(source_carrier) - Int(observed_carrier) + Float64(doppler_bins)
    delay_phase = exp(-2im * pi * _signed_fft_bin(source_carrier, N) *
                      Float64(delay_samples) / N)
    ComplexF64(delay_phase * _full_fft_geometric_mean(N, xi))
end

"""
    build_basis(nfft, nparts, branches, observed_carriers, source_carriers;
                atom_scales, sample_offsets, delays, dopplers)

Build the sampled physical ICI basis without materializing a full ICI matrix.
`source_carriers` has one column per observation and one row per retained
source-carrier term. `atom_scales` permits an existing normalized observation
to retain one channel belief shared by all OFDM symbols.
"""
function build_basis(nfft::Integer, nparts::Integer,
                     branches, observed_carriers,
                     source_carriers::AbstractMatrix{<:Integer};
                     atom_scales=ones(Float64, length(observed_carriers)),
                     sample_offsets=zeros(Float64, length(observed_carriers)),
                     delays=DEFAULT_DELAYS, dopplers=DEFAULT_DOPPLERS)
    N = Int(nfft)
    B = Int(nparts)
    branch_vector = Int.(collect(branches))
    observed = Int.(collect(observed_carriers))
    sources = Int.(source_carriers)
    scales = Float64.(collect(atom_scales))
    offsets = Float64.(collect(sample_offsets))
    observations = length(observed)
    length(branch_vector) == observations ||
        throw(DimensionMismatch("one partial-FFT branch is required per observation"))
    size(sources, 2) == observations ||
        throw(DimensionMismatch("source-carrier columns must match observations"))
    length(scales) == observations ||
        throw(DimensionMismatch("atom scales must match observations"))
    length(offsets) == observations ||
        throw(DimensionMismatch("sample offsets must match observations"))
    N > 0 || throw(ArgumentError("FFT length must be positive"))
    1 <= B <= N || throw(ArgumentError("partial-FFT part count is invalid"))
    all(b -> 1 <= b <= B, branch_vector) ||
        throw(ArgumentError("a partial-FFT branch is outside 1:nparts"))
    all(k -> 1 <= k <= N, observed) ||
        throw(ArgumentError("an observed carrier is outside the FFT"))
    all(q -> q == 0 || 1 <= q <= N, sources) ||
        throw(ArgumentError("a source carrier is outside the FFT"))
    all(isfinite, scales) || throw(ArgumentError("atom scales must be finite"))
    all(isfinite, offsets) || throw(ArgumentError("sample offsets must be finite"))

    tau, nu = _dictionary(delays, dopplers)
    model = FixedPathChannel.Model(tau, nu)
    terms = size(sources, 1)
    atoms = zeros(ComplexF64, length(tau), terms, observations)
    if B == 1
        @inbounds for observation in 1:observations, term in 1:terms
            source = sources[term, observation]
            source == 0 && continue
            for path in eachindex(tau)
                atoms[path, term, observation] = scales[observation] *
                    cis(2pi * nu[path] * offsets[observation] / N) *
                    _full_fft_atom(N, observed[observation], source,
                        tau[path], nu[path])
            end
        end
    else
        @inbounds for observation in 1:observations, term in 1:terms
            source = sources[term, observation]
            source == 0 && continue
            for path in eachindex(tau)
                atoms[path, term, observation] = scales[observation] *
                    cis(2pi * nu[path] * offsets[observation] / N) *
                    FixedPathChannel.partial_fft_atom(model, N, B,
                        branch_vector[observation], observed[observation], source, path)
            end
        end
    end
    PhysicalBasis(atoms, sources, observed, branch_vector, offsets, tau, nu)
end

function _positive_definite_covariance(covariance, count::Int)
    result = Matrix{ComplexF64}(covariance)
    size(result) == (count, count) ||
        throw(DimensionMismatch("channel prior covariance has the wrong shape"))
    all(isfinite, result) ||
        throw(ArgumentError("channel prior covariance must be finite"))
    result = (result + result') / 2
    cholesky(Hermitian(result); check=true)
    result
end

"""Construct a physical-basis problem from explicit observations and mapping."""
function Problem(; m=nothing, code, fixed=falses(code.n),
                 fixed_bits=falses(code.n), observations, noise_variances,
                 basis::PhysicalBasis, i_bits, q_bits,
                 fixed_symbols=zeros(ComplexF64, size(basis.source_carriers)),
                 prior_mean=zeros(ComplexF64, size(basis.atoms, 1)),
                 prior_covariance=10.0 .* Matrix{ComplexF64}(
                     I, size(basis.atoms, 1), size(basis.atoms, 1)))
    nbits = Int(code.n)
    fixed_mask = BitVector(fixed)
    fixed_values = BitVector(fixed_bits)
    length(fixed_mask) == length(fixed_values) == nbits ||
        throw(DimensionMismatch("fixed-bit state must match the code length"))
    y = ComplexF64.(collect(observations))
    sigma2 = Float64.(collect(noise_variances))
    length(y) == length(sigma2) == size(basis.atoms, 3) ||
        throw(DimensionMismatch("observations, noise, and basis rows must match"))
    all(isfinite, y) || throw(ArgumentError("observations must be finite"))
    all(v -> isfinite(v) && v > 0, sigma2) ||
        throw(ArgumentError("noise variances must be finite and positive"))
    size(basis.atoms, 1) == CHANNEL_PARAMETER_COUNT || throw(ArgumentError(
        "the channel basis must contain exactly $CHANNEL_PARAMETER_COUNT paths"))
    mapping_shape = size(basis.source_carriers)
    ibits = Int.(i_bits)
    qbits = Int.(q_bits)
    symbols = ComplexF64.(fixed_symbols)
    size(ibits) == size(qbits) == size(symbols) == mapping_shape ||
        throw(DimensionMismatch("term mappings must match the physical basis"))
    all(bit -> 0 <= bit <= nbits, ibits) &&
        all(bit -> 0 <= bit <= nbits, qbits) ||
        throw(ArgumentError("a QPSK coordinate refers outside the codeword"))

    fixed_i = zeros(Float64, mapping_shape)
    fixed_q = zeros(Float64, mapping_shape)
    @inbounds for observation in axes(ibits, 2), term in axes(ibits, 1)
        basis.source_carriers[term, observation] == 0 && continue
        ibit = ibits[term, observation]
        qbit = qbits[term, observation]
        if ibit == 0 && qbit == 0
            fixed_i[term, observation] = _SQRT2 * real(symbols[term, observation])
            fixed_q[term, observation] = _SQRT2 * imag(symbols[term, observation])
        else
            ibit == 0 && (fixed_i[term, observation] = 1.0)
            qbit == 0 && (fixed_q[term, observation] = 1.0)
        end
    end

    mu0 = ComplexF64.(collect(prior_mean))
    length(mu0) == CHANNEL_PARAMETER_COUNT ||
        throw(DimensionMismatch("channel prior mean has the wrong length"))
    all(isfinite, mu0) || throw(ArgumentError("channel prior mean must be finite"))
    covariance0 = _positive_definite_covariance(
        prior_covariance, CHANNEL_PARAMETER_COUNT)
    all(isfinite, basis.atoms) || throw(ArgumentError("basis atoms must be finite"))
    Problem{typeof(m),typeof(code)}(m, code, fixed_mask, fixed_values, nbits,
        y, sigma2, basis, ibits, qbits, fixed_i, fixed_q, mu0, covariance0)
end

"""
Convert the retained joint-CZ problem into a 12-variable physical channel
problem. Existing full-FFT normalization is absorbed into each basis row; no
banded `C0` coefficient is used as a channel estimate.
"""
function from_joint_cz_problem(source; prior_variance::Real=10.0,
                               delays=DEFAULT_DELAYS,
                               dopplers=DEFAULT_DOPPLERS)
    hasproperty(source, :locals) && hasproperty(source, :scales) ||
        throw(ArgumentError("a materialized joint-CZ problem is required"))
    N = Int(source.m.nc)
    locals = source.locals
    observations = sum(p -> length(p.active), locals; init=0)
    observations > 0 || throw(ArgumentError("the joint-CZ problem has no active carriers"))
    terms = size(first(locals).neighbor_idx, 1)
    all(p -> size(p.neighbor_idx, 1) == terms, locals) ||
        throw(DimensionMismatch("all OFDM symbols must use the same ICI width"))

    observed_carriers = Vector{Int}(undef, observations)
    source_carriers = zeros(Int, terms, observations)
    branches = ones(Int, observations)
    atom_scales = Vector{Float64}(undef, observations)
    sample_offsets = Vector{Float64}(undef, observations)
    y = Vector{ComplexF64}(undef, observations)
    sigma2 = Vector{Float64}(undef, observations)
    ibits = zeros(Int, terms, observations)
    qbits = zeros(Int, terms, observations)
    fixed_symbols = zeros(ComplexF64, terms, observations)
    row = 0
    @inbounds for (symbol, local_problem) in enumerate(locals)
        scale = Float64(source.scales[symbol])
        isfinite(scale) && scale > 0 ||
            throw(ArgumentError("joint-CZ observation scale must be positive"))
        cyclic_prefix = hasproperty(source.m, :np) ? Int(source.m.np) : 0
        block_length = N + cyclic_prefix
        fft_start = (symbol - 1) * block_length + cyclic_prefix
        for carrier in local_problem.active
            row += 1
            observed_carriers[row] = carrier
            atom_scales[row] = inv(scale)
            sample_offsets[row] = fft_start
            y[row] = source.y[carrier, symbol]
            sigma2[row] = source.variances[symbol]
            for term in 1:terms
                neighbor = local_problem.neighbor_idx[term, carrier]
                source_carriers[term, row] = neighbor
                neighbor == 0 && continue
                slot = local_problem.symbol_slots[neighbor]
                if slot == 0
                    fixed_symbols[term, row] = local_problem.fixed_symbols[neighbor]
                else
                    ibits[term, row] = local_problem.bit_indices[1, slot]
                    qbits[term, row] = local_problem.bit_indices[2, slot]
                end
            end
        end
    end
    row == observations || error("physical observation row count changed")
    basis = build_basis(N, 1, branches, observed_carriers, source_carriers;
        atom_scales, sample_offsets, delays, dopplers)
    variance = Float64(prior_variance)
    isfinite(variance) && variance > 0 ||
        throw(ArgumentError("prior_variance must be finite and positive"))
    covariance = variance .* Matrix{ComplexF64}(
        I, CHANNEL_PARAMETER_COUNT, CHANNEL_PARAMETER_COUNT)
    Problem(; m=source.m, code=source.code, fixed=source.fixed,
        fixed_bits=source.fixed_bits, observations=y, noise_variances=sigma2,
        basis, i_bits=ibits, q_bits=qbits, fixed_symbols,
        prior_covariance=covariance)
end

Problem(source; kwargs...) = from_joint_cz_problem(source; kwargs...)

function GaussianChannelBelief(problem::Problem)
    factor = cholesky(Hermitian(problem.prior_covariance); check=true)
    precision = Matrix{ComplexF64}(factor \ Matrix{ComplexF64}(
        I, CHANNEL_PARAMETER_COUNT, CHANNEL_PARAMETER_COUNT))
    information = precision * problem.prior_mean
    GaussianChannelBelief(copy(precision), copy(information), precision,
        information, copy(problem.prior_covariance), copy(problem.prior_mean), 0)
end

function _Workspace(problem::Problem)
    paths = size(problem.basis.atoms, 1)
    terms = size(problem.basis.atoms, 2)
    _Workspace(zeros(problem.nbits), zeros(problem.nbits),
        zeros(ComplexF64, paths), zeros(ComplexF64, paths, paths),
        zeros(ComplexF64, paths, paths), zeros(ComplexF64, paths),
        zeros(ComplexF64, terms), zeros(ComplexF64, terms, terms),
        zeros(ComplexF64, paths, terms), zeros(ComplexF64, terms),
        zeros(Float64, terms), falses(problem.nbits),
        sizehint!(Int[], 2terms))
end

@inline _bipolar_mean(llr::Real) = tanh(clamp(Float64(llr), -_FIXED_LLR, _FIXED_LLR) / 2)

@inline function _symbol_moments(problem::Problem, term::Int, observation::Int,
                                 bit_llrs, target_bit::Int=0,
                                 target_value::Bool=false)
    ibit = problem.i_bits[term, observation]
    qbit = problem.q_bits[term, observation]
    if ibit == 0 && qbit == 0
        mean = complex(problem.fixed_i[term, observation],
                       problem.fixed_q[term, observation]) / _SQRT2
        return mean, 0.0
    end
    target_mean = target_value ? -1.0 : 1.0
    imean = ibit == 0 ? problem.fixed_i[term, observation] :
        ibit == target_bit ? target_mean : _bipolar_mean(bit_llrs[ibit])
    qmean = qbit == 0 ? problem.fixed_q[term, observation] :
        qbit == target_bit ? target_mean : _bipolar_mean(bit_llrs[qbit])
    isecond = ibit == 0 ? abs2(problem.fixed_i[term, observation]) : 1.0
    qsecond = qbit == 0 ? abs2(problem.fixed_q[term, observation]) : 1.0
    mean = complex(imean, qmean) / _SQRT2
    variance = max(0.0, (isecond + qsecond) / 2 - abs2(mean))
    mean, variance
end

function _design_moments!(mean_design, design_second, problem::Problem,
                          observation::Int, bit_llrs;
                          target_bit::Int=0, target_value::Bool=false)
    fill!(mean_design, 0)
    fill!(design_second, 0)
    atoms = problem.basis.atoms
    @inbounds for term in axes(atoms, 2)
        problem.basis.source_carriers[term, observation] == 0 && continue
        symbol_mean, symbol_variance = _symbol_moments(problem, term,
            observation, bit_llrs, target_bit, target_value)
        for path in axes(atoms, 1)
            mean_design[path] += symbol_mean * atoms[path, term, observation]
        end
        if symbol_variance > 0
            for column in axes(atoms, 1), row in axes(atoms, 1)
                design_second[row, column] += symbol_variance *
                    conj(atoms[row, term, observation]) *
                    atoms[column, term, observation]
            end
        end
    end
    @inbounds for column in eachindex(mean_design), row in eachindex(mean_design)
        design_second[row, column] +=
            conj(mean_design[row]) * mean_design[column]
    end
    mean_design, design_second
end

function _coded_cavity_llrs!(result, messages, problem::Problem)
    @inbounds for bit in eachindex(result)
        result[bit] = problem.fixed[bit] ?
            (problem.fixed_bits[bit] ? -_FIXED_LLR : _FIXED_LLR) :
            clamp(messages.posterior[bit] - messages.lch[bit],
                  -_FIXED_LLR, _FIXED_LLR)
    end
    result
end

function _refresh_gaussian!(belief::GaussianChannelBelief, target_precision,
                            target_information, options::Options)
    damping = options.channel_natural_damping
    old_precision = copy(belief.precision)
    old_information = copy(belief.information)
    @. belief.precision = (1 - damping) * belief.precision +
        damping * target_precision
    @. belief.information = (1 - damping) * belief.information +
        damping * target_information
    belief.precision .= (belief.precision + belief.precision') / 2

    used_jitter = options.precision_jitter
    factor = nothing
    for attempt in 1:8
        candidate = copy(belief.precision)
        if used_jitter > 0
            @inbounds for path in axes(candidate, 1)
                candidate[path, path] += used_jitter
            end
        end
        try
            factor = cholesky(Hermitian(candidate); check=true)
            belief.precision .= candidate
            break
        catch error
            error isa PosDefException || rethrow()
            used_jitter = used_jitter == 0 ? eps(Float64) : 10used_jitter
            attempt == 8 && rethrow()
        end
    end
    inverse_identity = Matrix{ComplexF64}(
        I, size(belief.precision, 1), size(belief.precision, 1))
    belief.covariance .= factor \ inverse_identity
    belief.covariance .= (belief.covariance + belief.covariance') / 2
    belief.mean .= factor \ belief.information
    belief.updates += 1
    (; precision_change=norm(belief.precision - old_precision),
       information_change=norm(belief.information - old_information),
       jitter=used_jitter)
end

function _update_gaussian_channel!(belief::GaussianChannelBelief,
                                   problem::Problem, bit_llrs, workspace,
                                   options::Options)
    copyto!(workspace.target_precision, belief.prior_precision)
    copyto!(workspace.target_information, belief.prior_information)
    @inbounds for observation in eachindex(problem.observations)
        _design_moments!(workspace.mean_design, workspace.design_second,
            problem, observation, bit_llrs)
        inverse_noise = inv(problem.noise_variances[observation])
        y = problem.observations[observation]
        for path in eachindex(workspace.mean_design)
            workspace.target_information[path] +=
                conj(workspace.mean_design[path]) * y * inverse_noise
        end
        for column in axes(workspace.target_precision, 2),
            row in axes(workspace.target_precision, 1)
            workspace.target_precision[row, column] +=
                workspace.design_second[row, column] * inverse_noise
        end
    end
    workspace.target_precision .=
        (workspace.target_precision + workspace.target_precision') / 2
    _refresh_gaussian!(belief, workspace.target_precision,
        workspace.target_information, options)
end

function _response_moments!(workspace, problem::Problem,
                            belief::GaussianChannelBelief, observation::Int)
    atoms = problem.basis.atoms
    fill!(workspace.response_means, 0)
    fill!(workspace.response_covariance, 0)
    fill!(workspace.channel_atom_projection, 0)
    @inbounds for term in axes(atoms, 2)
        problem.basis.source_carriers[term, observation] == 0 && continue
        for path in axes(atoms, 1)
            workspace.response_means[term] +=
                atoms[path, term, observation] * belief.mean[path]
        end
        for row in axes(atoms, 1)
            total = zero(ComplexF64)
            for column in axes(atoms, 1)
                total += belief.covariance[row, column] *
                    conj(atoms[column, term, observation])
            end
            workspace.channel_atom_projection[row, term] = total
        end
    end
    @inbounds for right in axes(atoms, 2)
        problem.basis.source_carriers[right, observation] == 0 && continue
        for left in axes(atoms, 2)
            problem.basis.source_carriers[left, observation] == 0 && continue
            total = zero(ComplexF64)
            for path in axes(atoms, 1)
                total += atoms[path, left, observation] *
                    workspace.channel_atom_projection[path, right]
            end
            workspace.response_covariance[left, right] = total
        end
    end
    nothing
end

function _conditional_loglikelihood(problem::Problem,
                                    belief::GaussianChannelBelief,
                                    observation::Int, bit_llrs,
                                    target_bit::Int, target_value::Bool,
                                    workspace)
    fill!(workspace.symbol_means, 0)
    fill!(workspace.symbol_variances, 0)
    predicted_mean = zero(ComplexF64)
    @inbounds for term in axes(problem.basis.atoms, 2)
        problem.basis.source_carriers[term, observation] == 0 && continue
        symbol_mean, symbol_variance = _symbol_moments(problem, term,
            observation, bit_llrs, target_bit, target_value)
        workspace.symbol_means[term] = symbol_mean
        workspace.symbol_variances[term] = symbol_variance
        predicted_mean += symbol_mean * workspace.response_means[term]
    end
    variance = problem.noise_variances[observation]
    @inbounds for right in axes(problem.basis.atoms, 2)
        problem.basis.source_carriers[right, observation] == 0 && continue
        for left in axes(problem.basis.atoms, 2)
            problem.basis.source_carriers[left, observation] == 0 && continue
            variance += real(workspace.symbol_means[left] *
                conj(workspace.symbol_means[right]) *
                workspace.response_covariance[left, right])
        end
        variance += workspace.symbol_variances[right] *
            (real(workspace.response_covariance[right, right]) +
             abs2(workspace.response_means[right]))
    end
    variance = max(problem.noise_variances[observation], variance)
    residual = problem.observations[observation] - predicted_mean
    -log(variance) - abs2(residual) / variance
end

"""
Compute observation-to-bit LLRs after marginalizing the full Gaussian channel
covariance and the independent QPSK moments of the other coded bits.
"""
function covariance_aware_llrs!(result, problem::Problem,
                                belief::GaussianChannelBelief, bit_llrs,
                                workspace=_Workspace(problem);
                                llr_clip::Real=50.0)
    length(result) == problem.nbits == length(bit_llrs) ||
        throw(DimensionMismatch("bit LLR vectors must match the codeword"))
    isfinite(llr_clip) && llr_clip > 0 ||
        throw(ArgumentError("llr_clip must be finite and positive"))
    fill!(result, 0.0)
    evaluations = 0
    seen = workspace.seen_bits
    touched = workspace.touched_bits
    fill!(seen, false)
    @inbounds for observation in eachindex(problem.observations)
        _response_moments!(workspace, problem, belief, observation)
        empty!(touched)
        for term in axes(problem.i_bits, 1)
            problem.basis.source_carriers[term, observation] == 0 && continue
            ibit = problem.i_bits[term, observation]
            qbit = problem.q_bits[term, observation]
            if ibit > 0 && !seen[ibit]
                seen[ibit] = true
                push!(touched, ibit)
            end
            if qbit > 0 && !seen[qbit]
                seen[qbit] = true
                push!(touched, qbit)
            end
        end
        for bit in touched
            log_zero = _conditional_loglikelihood(problem, belief, observation,
                bit_llrs, bit, false, workspace)
            log_one = _conditional_loglikelihood(problem, belief, observation,
                bit_llrs, bit, true, workspace)
            result[bit] += log_zero - log_one
            seen[bit] = false
            evaluations += 2
        end
    end
    @inbounds for bit in eachindex(result)
        result[bit] = clamp(result[bit], -Float64(llr_clip), Float64(llr_clip))
    end
    all(isfinite, result) || throw(ArgumentError("nonfinite conditional channel LLR"))
    evaluations
end

function _crc_gate(problem::Problem, posterior, payload_nbits)
    payload_nbits === nothing && return nothing
    problem.m === nothing && return nothing
    RC._frame_crc_valid_from_metrics(
        problem.m, problem.code, -posterior, Int(payload_nbits))
end

function _offdiagonal_norm(matrix)
    total = 0.0
    @inbounds for column in axes(matrix, 2), row in axes(matrix, 1)
        row == column && continue
        total += abs2(matrix[row, column])
    end
    sqrt(total)
end

function _basis_sha256(problem::Problem)
    context = SHA.SHA2_256_CTX()
    SHA.update!(context, reinterpret(UInt8, vec(problem.basis.atoms)))
    SHA.update!(context, reinterpret(UInt8, vec(problem.basis.source_carriers)))
    SHA.update!(context, reinterpret(UInt8, problem.basis.observed_carriers))
    SHA.update!(context, reinterpret(UInt8, vec(problem.i_bits)))
    SHA.update!(context, reinterpret(UInt8, vec(problem.q_bits)))
    bytes2hex(SHA.digest!(context))
end

"""
    solve(problem; payload_nbits=nothing, options=Options(), deadline=Inf)

Alternate a full-covariance Gaussian physical-channel update, covariance-aware
conditional channel LLRs, and exactly one binary sum-product sweep. The code
never invokes a decoder entry point, point-channel optimizer, CCCP/D-root
update, normalized min-sum, or a terminal fallback.
"""
function solve(problem::Problem; payload_nbits=nothing,
               options::Options=Options(), deadline=Inf)
    solve_started = time()
    _validate_options(options)
    isfinite(deadline) || deadline == Inf ||
        throw(ArgumentError("deadline must be finite or Inf"))
    payload_nbits === nothing || Int(payload_nbits) >= 0 ||
        throw(ArgumentError("payload_nbits must be nonnegative"))

    workspace = _Workspace(problem)
    belief = GaussianChannelBelief(problem)
    # The problem already carries the complete fixed-bit mask, so initialize
    # the persistent Tanner-edge state directly from the physical-factor LLRs.
    # This avoids a second modem-specific clamp pass.
    messages = PersistentEdge._initialize_messages_applied(
        problem, workspace.channel_llrs)
    syndrome_history = sizehint!(Int[], options.iterations)
    known_bits_history = sizehint!(Bool[], options.iterations)
    crc_history = sizehint!(Union{Nothing,Bool}[], options.iterations)
    posterior_rms_history = sizehint!(Float64[], options.iterations)
    message_change_history = sizehint!(Float64[], options.iterations)
    precision_change_history = sizehint!(Float64[], options.iterations)
    information_change_history = sizehint!(Float64[], options.iterations)
    covariance_trace_history = sizehint!(Float64[], options.iterations)
    covariance_offdiagonal_history = sizehint!(Float64[], options.iterations)
    conditional_evaluations = 0
    status = :iteration_limit
    crc_valid = nothing
    iterations = 0

    for iteration in 1:options.iterations
        time() >= deadline && (status = :time_limit; break)
        iterations = iteration
        _coded_cavity_llrs!(workspace.bit_cavity_llrs, messages, problem)
        gaussian = _update_gaussian_channel!(belief, problem,
            workspace.bit_cavity_llrs, workspace, options)
        conditional_evaluations += covariance_aware_llrs!(
            workspace.channel_llrs, problem, belief,
            workspace.bit_cavity_llrs, workspace; llr_clip=options.llr_clip)
        PersistentEdge._rebase_applied_messages!(messages, problem,
            workspace.channel_llrs; retention=1.0,
            factor_counting_weight=1.0)
        sweep = PersistentEdge.message_sweep!(messages, problem;
            check_rule=:sum_product, damping=options.message_damping,
            factor_counting_weight=1.0)

        known_bits_valid = all(messages.bits[problem.fixed] .==
                               problem.fixed_bits[problem.fixed])
        crc_valid = _crc_gate(problem, messages.posterior, payload_nbits)
        gate_valid = messages.syndrome == 0 && known_bits_valid &&
            crc_valid !== false
        push!(syndrome_history, messages.syndrome)
        push!(known_bits_history, known_bits_valid)
        push!(crc_history, crc_valid)
        push!(posterior_rms_history, sweep.posterior_rms_change)
        push!(message_change_history, sweep.max_message_change)
        push!(precision_change_history, gaussian.precision_change)
        push!(information_change_history, gaussian.information_change)
        push!(covariance_trace_history, real(tr(belief.covariance)))
        push!(covariance_offdiagonal_history,
            _offdiagonal_norm(belief.covariance))
        if options.early_exit && iteration >= options.minimum_iterations && gate_valid
            status = :certified_exit
            break
        end
    end

    decoder_bits = copy(messages.bits)
    syndrome = messages.syndrome
    known_bits_valid = all(decoder_bits[problem.fixed] .==
                           problem.fixed_bits[problem.fixed])
    crc_valid = _crc_gate(problem, messages.posterior, payload_nbits)
    valid = status !== :time_limit && syndrome == 0 && known_bits_valid &&
        crc_valid !== false
    status === :iteration_limit && valid && (status = :iteration_limit_valid)
    parity_edges = sum(length, problem.code.check_vars; init=0)
    audit = (;
        requested_sweeps=options.iterations,
        sum_product_sweeps=messages.sweeps,
        message_state_initializations=1,
        message_state_resets=0,
        parity_check_to_variable_message_updates=parity_edges * messages.sweeps,
        parity_variable_to_check_message_updates=parity_edges * messages.sweeps,
        observation_factor_updates=length(problem.observations) * belief.updates,
        gaussian_channel_updates=belief.updates,
        covariance_aware_llr_evaluations=conditional_evaluations,
        point_channel_updates=0,
        channel_gradient_steps=0,
        cccp_updates=0,
        droot_updates=0,
        normalized_minsum_calls=0,
        decoder_fallback_calls=0,
        decoder_entrypoint_calls=0,
    )
    solve_seconds = time() - solve_started
    trace = (;
        attempt_id=ATTEMPT_ID,
        formulation=:binary_sum_product_full_covariance_gaussian_physical_channel,
        update_operator=:gaussian_moment_update_then_exact_sum_product,
        check_rule=:sum_product,
        channel_representation=:shared_proper_complex_gaussian_natural_parameters,
        channel_parameter_count=CHANNEL_PARAMETER_COUNT,
        delay_count=length(unique(problem.basis.delays_samples)),
        doppler_count=length(unique(problem.basis.dopplers_bins)),
        channel_precision_shape=size(belief.precision),
        basis_sha256=_basis_sha256(problem),
        delays_samples=copy(problem.basis.delays_samples),
        dopplers_bins=copy(problem.basis.dopplers_bins),
        iterations,
        solve_seconds,
        status,
        valid,
        syndrome_history,
        known_bits_history,
        crc_history,
        posterior_rms_history,
        message_change_history,
        precision_change_history,
        information_change_history,
        covariance_trace_history,
        covariance_offdiagonal_history,
        no_point_channel_gradient=true,
        no_cccp_or_droot=true,
        no_decoder_fallback=true,
        audit,
    )
    (; messages, decoder_bits, posterior=copy(messages.posterior),
       metrics=-copy(messages.posterior), channel_mean=copy(belief.mean),
       channel_covariance=copy(belief.covariance),
       channel_precision=copy(belief.precision),
       channel_information=copy(belief.information), valid, status, syndrome,
       known_bits_valid, crc_valid, trace, belief)
end

solve(problem::Problem, payload_nbits; kwargs...) =
    solve(problem; payload_nbits, kwargs...)

end # module PhysicalBasisGaussianSP
