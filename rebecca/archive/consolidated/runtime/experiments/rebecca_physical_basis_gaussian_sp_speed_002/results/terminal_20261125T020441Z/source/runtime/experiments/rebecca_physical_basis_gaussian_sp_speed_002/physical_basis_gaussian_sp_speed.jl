module PhysicalBasisGaussianSPSpeed

using LinearAlgebra
using SHA
using JadeJcade

# The retained implementation is loaded by the enclosing receiver/test module.
# This speed-only module reuses its immutable problem representation and its
# scalar kernels, and replaces only allocation-heavy orchestration kernels.
using ..PhysicalBasisGaussianSP

const Reference = PhysicalBasisGaussianSP
const RC = JadeJcade.ReceiverCore
const PersistentEdge = RC.PersistentEdge

export ATTEMPT_ID, SOURCE_ATTEMPT_ID, DEFAULT_DELAYS, DEFAULT_DOPPLERS,
       Options, PhysicalBasis, Problem, GaussianChannelBelief,
       build_basis, from_joint_cz_problem, covariance_aware_llrs!, solve

const ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-SPEED-002"
const SOURCE_ATTEMPT_ID = Reference.ATTEMPT_ID
const DEFAULT_DELAYS = Reference.DEFAULT_DELAYS
const DEFAULT_DOPPLERS = Reference.DEFAULT_DOPPLERS
const CHANNEL_PARAMETER_COUNT = Reference.CHANNEL_PARAMETER_COUNT
const _FIXED_LLR = Reference._FIXED_LLR

const Options = Reference.Options
const PhysicalBasis = Reference.PhysicalBasis
const Problem = Reference.Problem
const GaussianChannelBelief = Reference.GaussianChannelBelief
const build_basis = Reference.build_basis
const from_joint_cz_problem = Reference.from_joint_cz_problem

"""Reusable storage for one exact Gaussian/SP solve."""
mutable struct _Workspace
    bit_cavity_llrs::Vector{Float64}
    bit_means::Vector{Float64}
    channel_llrs::Vector{Float64}
    mean_design::Vector{ComplexF64}
    design_second::Matrix{ComplexF64}
    target_precision::Matrix{ComplexF64}
    target_information::Vector{ComplexF64}
    response_means::Vector{ComplexF64}
    response_covariance::Matrix{ComplexF64}
    channel_atom_projection::Matrix{ComplexF64}
    base_symbol_means::Vector{ComplexF64}
    base_symbol_variances::Vector{Float64}
    symbol_means::Vector{ComplexF64}
    symbol_variances::Vector{Float64}
    seen_bits::BitVector
    touched_bits::Vector{Int}
    check_tanh_buffer::Vector{Float64}
    old_precision::Matrix{ComplexF64}
    old_information::Vector{ComplexF64}
    factor_storage::Matrix{ComplexF64}
    crc_framed_metrics::Vector{Float64}
end

function _Workspace(problem::Problem, payload_nbits)
    paths = size(problem.basis.atoms, 1)
    terms = size(problem.basis.atoms, 2)
    framed_nbits = if payload_nbits === nothing || problem.m === nothing
        0
    else
        Int(payload_nbits) + Int(problem.m.frame_crc_bits)
    end
    _Workspace(
        zeros(problem.nbits),
        zeros(problem.nbits),
        zeros(problem.nbits),
        zeros(ComplexF64, paths),
        zeros(ComplexF64, paths, paths),
        zeros(ComplexF64, paths, paths),
        zeros(ComplexF64, paths),
        zeros(ComplexF64, terms),
        zeros(ComplexF64, terms, terms),
        zeros(ComplexF64, paths, terms),
        zeros(ComplexF64, terms),
        zeros(Float64, terms),
        zeros(ComplexF64, terms),
        zeros(Float64, terms),
        falses(problem.nbits),
        sizehint!(Int[], 2terms),
        zeros(Float64, maximum(length, problem.code.check_vars; init=0)),
        zeros(ComplexF64, paths, paths),
        zeros(ComplexF64, paths),
        zeros(ComplexF64, paths, paths),
        Vector{Float64}(undef, framed_nbits),
    )
end

function _sum_product_check!(out, incoming, tanh_buffer)
    length(out) == length(incoming) ||
        throw(DimensionMismatch("check-message buffers must have equal length"))
    length(tanh_buffer) >= length(incoming) ||
        throw(DimensionMismatch("cached tanh buffer is too short"))
    count = length(incoming)
    count == 0 && return out
    if count == 1
        out[1] = RC._LLR_CLIP
        return out
    end
    limit = tanh(0.5 * RC._LLR_CLIP)
    @inbounds for edge in 1:count
        tanh_buffer[edge] = tanh(0.5 * clamp(Float64(incoming[edge]),
            -RC._LLR_CLIP, RC._LLR_CLIP))
    end
    @inbounds for recipient in 1:count
        product = 1.0
        for edge in 1:count
            edge == recipient && continue
            product *= tanh_buffer[edge]
        end
        out[recipient] = clamp(2atanh(clamp(product, -limit, limit)),
                               -RC._LLR_CLIP, RC._LLR_CLIP)
    end
    out
end

"""Exact SP sweep with each incoming-edge tanh evaluated once per check."""
function _message_sweep!(messages::PersistentEdge.MessageState,
                         problem, workspace::_Workspace;
                         damping::Real=0.5,
                         factor_counting_weight::Real=1.0)
    isfinite(damping) && 0 < damping <= 1 ||
        throw(ArgumentError("damping must lie in (0,1]"))
    isfinite(factor_counting_weight) && 0 < factor_counting_weight <= 1 ||
        throw(ArgumentError("factor counting weight must lie in (0,1]"))
    code = problem.code
    length(messages.q) == length(code.check_vars) == length(messages.r) ||
        throw(DimensionMismatch(
            "persistent edge state differs from the Tanner graph"))
    maximum(length, code.check_vars; init=0) <= length(messages.check_buffer) ||
        throw(DimensionMismatch("check-message workspace is too short"))

    max_message_change = 0.0
    @inbounds for check in eachindex(code.check_vars)
        q = messages.q[check]
        r = messages.r[check]
        trial = @view messages.check_buffer[1:length(q)]
        _sum_product_check!(trial, q, workspace.check_tanh_buffer)
        for edge in eachindex(r)
            old = r[edge]
            new = (1 - damping) * old + damping * trial[edge]
            r[edge] = clamp(new, -RC._LLR_CLIP, RC._LLR_CLIP)
            max_message_change = max(max_message_change,
                                     abs(r[edge] - old))
        end
    end

    posterior_square_change = 0.0
    edge_square_change = 0.0
    max_edge_change = 0.0
    edge_count = 0
    hard_flips = 0
    @inbounds for bit in eachindex(messages.lch)
        old_posterior = messages.posterior[bit]
        old_bit = messages.bits[bit]
        if problem.fixed[bit]
            total = PersistentEdge._fixed_bipolar(problem, bit) * RC._LLR_CLIP
            messages.posterior[bit] = total
            messages.bits[bit] = problem.fixed_bits[bit]
            for (check, edge) in code.var_edges[bit]
                difference = total - messages.q[check][edge]
                messages.q[check][edge] = total
                edge_square_change += abs2(difference)
                max_edge_change = max(max_edge_change, abs(difference))
                edge_count += 1
            end
        else
            total = messages.lch[bit]
            if factor_counting_weight == 1
                for (check, edge) in code.var_edges[bit]
                    total += messages.r[check][edge]
                end
            else
                for (check, edge) in code.var_edges[bit]
                    total += factor_counting_weight * messages.r[check][edge]
                end
            end
            messages.posterior[bit] = total
            messages.bits[bit] = total < 0
            for (check, edge) in code.var_edges[bit]
                updated = total - messages.r[check][edge]
                difference = updated - messages.q[check][edge]
                messages.q[check][edge] = updated
                edge_square_change += abs2(difference)
                max_edge_change = max(max_edge_change, abs(difference))
                edge_count += 1
            end
        end
        posterior_square_change +=
            abs2(messages.posterior[bit] - old_posterior)
        hard_flips += messages.bits[bit] != old_bit
    end
    messages.syndrome = RC._syndrome_weight(code, messages.bits)
    messages.sweeps += 1
    (; syndrome=messages.syndrome, hard_flips,
       posterior_rms_change=
           sqrt(posterior_square_change / length(messages.lch)),
       max_message_change,
       edge_fixed_point_rms=edge_count == 0 ? 0.0 :
           sqrt(edge_square_change / edge_count),
       edge_fixed_point_max=max_edge_change)
end

function _base_symbol_moments!(workspace::_Workspace, problem::Problem,
                               observation::Int)
    fill!(workspace.base_symbol_means, 0)
    fill!(workspace.base_symbol_variances, 0)
    @inbounds for term in axes(problem.basis.atoms, 2)
        problem.basis.source_carriers[term, observation] == 0 && continue
        symbol_mean, symbol_variance = _symbol_moments(
            problem, term, observation, workspace.bit_means)
        workspace.base_symbol_means[term] = symbol_mean
        workspace.base_symbol_variances[term] = symbol_variance
    end
    nothing
end

function _bipolar_means!(means, llrs)
    @inbounds for bit in eachindex(means)
        means[bit] = tanh(clamp(Float64(llrs[bit]),
            -_FIXED_LLR, _FIXED_LLR) / 2)
    end
    means
end

@inline function _symbol_moments(problem::Problem, term::Int,
                                 observation::Int, bit_means,
                                 target_bit::Int=0,
                                 target_value::Bool=false)
    ibit = problem.i_bits[term, observation]
    qbit = problem.q_bits[term, observation]
    if ibit == 0 && qbit == 0
        mean = complex(problem.fixed_i[term, observation],
                       problem.fixed_q[term, observation]) / Reference._SQRT2
        return mean, 0.0
    end
    target_mean = target_value ? -1.0 : 1.0
    imean = ibit == 0 ? problem.fixed_i[term, observation] :
        ibit == target_bit ? target_mean : bit_means[ibit]
    qmean = qbit == 0 ? problem.fixed_q[term, observation] :
        qbit == target_bit ? target_mean : bit_means[qbit]
    isecond = ibit == 0 ? abs2(problem.fixed_i[term, observation]) : 1.0
    qsecond = qbit == 0 ? abs2(problem.fixed_q[term, observation]) : 1.0
    mean = complex(imean, qmean) / Reference._SQRT2
    variance = max(0.0, (isecond + qsecond) / 2 - abs2(mean))
    mean, variance
end

function _design_moments!(mean_design, design_second, problem::Problem,
                          observation::Int, bit_means)
    fill!(mean_design, 0)
    fill!(design_second, 0)
    atoms = problem.basis.atoms
    @inbounds for term in axes(atoms, 2)
        problem.basis.source_carriers[term, observation] == 0 && continue
        symbol_mean, symbol_variance = _symbol_moments(
            problem, term, observation, bit_means)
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

@inline function _known_bits_valid(bits, problem::Problem)
    @inbounds for bit in eachindex(problem.fixed)
        problem.fixed[bit] || continue
        bits[bit] == problem.fixed_bits[bit] || return false
    end
    true
end

# Preserve the reference expression element by element while using a caller-
# owned matrix instead of allocating `(matrix + matrix') / 2`.
function _symmetrize_hermitian!(matrix, scratch)
    copyto!(scratch, matrix)
    @inbounds for column in axes(matrix, 2), row in axes(matrix, 1)
        matrix[row, column] =
            (scratch[row, column] + conj(scratch[column, row])) / 2
    end
    matrix
end

function _factorize_precision!(storage, precision, initial_jitter::Float64)
    used_jitter = initial_jitter
    for attempt in 1:8
        copyto!(storage, precision)
        if used_jitter > 0
            @inbounds for path in axes(storage, 1)
                storage[path, path] += used_jitter
            end
        end
        try
            return cholesky!(Hermitian(storage); check=true), used_jitter
        catch error
            error isa PosDefException || rethrow()
            used_jitter = used_jitter == 0 ? eps(Float64) : 10used_jitter
            attempt == 8 && rethrow()
        end
    end
    error("unreachable positive-definite factorization state")
end

"""Allocation-reduced natural-parameter refresh with the frozen arithmetic."""
function _refresh_gaussian!(belief::GaussianChannelBelief, target_precision,
                            target_information, workspace::_Workspace,
                            options::Options)
    damping = options.channel_natural_damping
    copyto!(workspace.old_precision, belief.precision)
    copyto!(workspace.old_information, belief.information)
    @. belief.precision = (1 - damping) * belief.precision +
        damping * target_precision
    @. belief.information = (1 - damping) * belief.information +
        damping * target_information
    _symmetrize_hermitian!(belief.precision, workspace.factor_storage)

    factor, used_jitter = _factorize_precision!(workspace.factor_storage,
        belief.precision, options.precision_jitter)
    if used_jitter > 0
        @inbounds for path in axes(belief.precision, 1)
            belief.precision[path, path] += used_jitter
        end
    end

    fill!(belief.covariance, zero(ComplexF64))
    @inbounds for path in axes(belief.covariance, 1)
        belief.covariance[path, path] = one(ComplexF64)
    end
    ldiv!(factor, belief.covariance)
    copyto!(belief.mean, belief.information)
    ldiv!(factor, belief.mean)
    _symmetrize_hermitian!(belief.covariance, workspace.factor_storage)
    belief.updates += 1

    # Reuse dead scratch storage for the two BLAS norm inputs. The scalar
    # subtraction and norm operation are identical to the retained version.
    @inbounds for index in eachindex(workspace.factor_storage)
        workspace.factor_storage[index] =
            belief.precision[index] - workspace.old_precision[index]
    end
    precision_change = norm(workspace.factor_storage)
    @inbounds for index in eachindex(workspace.old_information)
        workspace.old_information[index] =
            belief.information[index] - workspace.old_information[index]
    end
    information_change = norm(workspace.old_information)
    (; precision_change, information_change, jitter=used_jitter)
end

function _update_gaussian_channel!(belief::GaussianChannelBelief,
                                   problem::Problem, bit_means,
                                   workspace::_Workspace, options::Options)
    copyto!(workspace.target_precision, belief.prior_precision)
    copyto!(workspace.target_information, belief.prior_information)
    @inbounds for observation in eachindex(problem.observations)
        _design_moments!(workspace.mean_design, workspace.design_second,
                         problem, observation, bit_means)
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
    _symmetrize_hermitian!(workspace.target_precision,
                           workspace.factor_storage)
    _refresh_gaussian!(belief, workspace.target_precision,
        workspace.target_information, workspace, options)
end

# This traversal retains the column accumulation order of the reference for
# every output element, but walks both dense matrices down contiguous columns.
function _response_moments!(workspace::_Workspace, problem::Problem,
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
        for column in axes(atoms, 1)
            atom = conj(atoms[column, term, observation])
            for row in axes(atoms, 1)
                workspace.channel_atom_projection[row, term] +=
                    belief.covariance[row, column] * atom
            end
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
                                    observation::Int, bit_means,
                                    target_bit::Int, target_value::Bool,
                                    workspace::_Workspace)
    fill!(workspace.symbol_means, 0)
    fill!(workspace.symbol_variances, 0)
    predicted_mean = zero(ComplexF64)
    @inbounds for term in axes(problem.basis.atoms, 2)
        problem.basis.source_carriers[term, observation] == 0 && continue
        contains_target = problem.i_bits[term, observation] == target_bit ||
            problem.q_bits[term, observation] == target_bit
        symbol_mean, symbol_variance = if contains_target
            _symbol_moments(problem, term, observation, bit_means,
                            target_bit, target_value)
        else
            (workspace.base_symbol_means[term],
             workspace.base_symbol_variances[term])
        end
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

function _covariance_aware_llrs_from_means!(result, problem::Problem,
                                            belief::GaussianChannelBelief,
                                            workspace::_Workspace;
                                            llr_clip::Real=50.0)
    length(result) == problem.nbits == length(workspace.bit_means) ||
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
        _base_symbol_moments!(workspace, problem, observation)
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
            log_zero = _conditional_loglikelihood(problem, belief,
                observation, workspace.bit_means, bit, false, workspace)
            log_one = _conditional_loglikelihood(problem, belief,
                observation, workspace.bit_means, bit, true, workspace)
            result[bit] += log_zero - log_one
            seen[bit] = false
            evaluations += 2
        end
    end
    clip = Float64(llr_clip)
    @inbounds for bit in eachindex(result)
        result[bit] = clamp(result[bit], -clip, clip)
    end
    all(isfinite, result) ||
        throw(ArgumentError("nonfinite conditional channel LLR"))
    evaluations
end

function covariance_aware_llrs!(result, problem::Problem,
                                belief::GaussianChannelBelief, bit_llrs,
                                workspace=_Workspace(problem, nothing);
                                llr_clip::Real=50.0)
    length(result) == problem.nbits == length(bit_llrs) ||
        throw(DimensionMismatch("bit LLR vectors must match the codeword"))
    _bipolar_means!(workspace.bit_means, bit_llrs)
    _covariance_aware_llrs_from_means!(
        result, problem, belief, workspace; llr_clip)
end

struct _NegatedVector{V<:AbstractVector{Float64}} <: AbstractVector{Float64}
    values::V
end
Base.IndexStyle(::Type{<:_NegatedVector}) = IndexLinear()
Base.size(vector::_NegatedVector) = size(vector.values)
Base.length(vector::_NegatedVector) = length(vector.values)
@inline Base.getindex(vector::_NegatedVector, index::Int) = -vector.values[index]

function _crc_gate!(workspace::_Workspace, problem::Problem, posterior,
                    payload_nbits)
    payload_nbits === nothing && return nothing
    problem.m === nothing && return nothing
    crc_bits = Int(problem.m.frame_crc_bits)
    crc_bits == 0 && return nothing
    crc_bits == 16 ||
        throw(ArgumentError("frame CRC width must be 0 or 16 bits"))
    payload_length = Int(payload_nbits)
    framed_nbits = payload_length + crc_bits
    length(workspace.crc_framed_metrics) == framed_nbits ||
        throw(DimensionMismatch("CRC workspace has the wrong length"))
    next_position = RC._write_payload_metrics!(workspace.crc_framed_metrics,
        1, problem.m, problem.code, _NegatedVector(posterior), framed_nbits)
    next_position == framed_nbits + 1 || throw(DimensionMismatch(
        "codeword does not contain the requested framed payload"))

    checksum = UInt16(0xffff)
    @inbounds for index in 1:payload_length
        bit = workspace.crc_framed_metrics[index] > 0
        feedback = xor(((checksum >> 15) & 0x0001) == 0x0001, bit)
        checksum <<= 1
        feedback && (checksum ⊻= UInt16(0x1021))
    end
    @inbounds for (offset, shift) in enumerate(15:-1:0)
        expected = ((checksum >> shift) & 0x0001) == 0x0001
        actual = workspace.crc_framed_metrics[payload_length + offset] > 0
        actual == expected || return false
    end
    true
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
    SHA.update!(context,
                reinterpret(UInt8, vec(problem.basis.source_carriers)))
    SHA.update!(context,
                reinterpret(UInt8, problem.basis.observed_carriers))
    SHA.update!(context, reinterpret(UInt8, vec(problem.i_bits)))
    SHA.update!(context, reinterpret(UInt8, vec(problem.q_bits)))
    bytes2hex(SHA.digest!(context))
end

"""Exact storage-optimized form of the retained Gaussian/SP solve."""
function solve(problem::Problem; payload_nbits=nothing,
               options::Options=Options(), deadline=Inf)
    solve_started = time()
    Reference._validate_options(options)
    isfinite(deadline) || deadline == Inf ||
        throw(ArgumentError("deadline must be finite or Inf"))
    payload_nbits === nothing || Int(payload_nbits) >= 0 ||
        throw(ArgumentError("payload_nbits must be nonnegative"))

    workspace = _Workspace(problem, payload_nbits)
    belief = GaussianChannelBelief(problem)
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
        Reference._coded_cavity_llrs!(workspace.bit_cavity_llrs,
                                      messages, problem)
        _bipolar_means!(workspace.bit_means, workspace.bit_cavity_llrs)
        gaussian = _update_gaussian_channel!(belief, problem,
            workspace.bit_means, workspace, options)
        conditional_evaluations += _covariance_aware_llrs_from_means!(
            workspace.channel_llrs, problem, belief, workspace;
            llr_clip=options.llr_clip)
        PersistentEdge._rebase_applied_messages!(messages, problem,
            workspace.channel_llrs; retention=1.0,
            factor_counting_weight=1.0)
        sweep = _message_sweep!(messages, problem, workspace;
            damping=options.message_damping, factor_counting_weight=1.0)

        known_bits_valid = _known_bits_valid(messages.bits, problem)
        crc_valid = _crc_gate!(workspace, problem, messages.posterior,
                               payload_nbits)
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
        if options.early_exit && iteration >= options.minimum_iterations &&
           gate_valid
            status = :certified_exit
            break
        end
    end

    decoder_bits = copy(messages.bits)
    syndrome = messages.syndrome
    known_bits_valid = _known_bits_valid(decoder_bits, problem)
    crc_valid = _crc_gate!(workspace, problem, messages.posterior,
                           payload_nbits)
    valid = status !== :time_limit && syndrome == 0 && known_bits_valid &&
        crc_valid !== false
    status === :iteration_limit && valid &&
        (status = :iteration_limit_valid)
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
        source_attempt_id=SOURCE_ATTEMPT_ID,
        formulation=:binary_sum_product_full_covariance_gaussian_physical_channel,
        update_operator=:gaussian_moment_update_then_exact_sum_product,
        implementation=:preallocated_heap_workspace,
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
    metrics = similar(messages.posterior)
    @inbounds for bit in eachindex(metrics)
        metrics[bit] = -messages.posterior[bit]
    end
    (; messages, decoder_bits, posterior=copy(messages.posterior), metrics,
       channel_mean=copy(belief.mean),
       channel_covariance=copy(belief.covariance),
       channel_precision=copy(belief.precision),
       channel_information=copy(belief.information), valid, status, syndrome,
       known_bits_valid, crc_valid, trace, belief)
end

solve(problem::Problem, payload_nbits; kwargs...) =
    solve(problem; payload_nbits, kwargs...)

end # module PhysicalBasisGaussianSPSpeed
