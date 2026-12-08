module ParityADMMDecoderFlat

using LinearAlgebra

# S2 deliberately reuses the frozen S1 projector implementation.  Keeping the
# include here also makes this file self-contained for provenance archiving.
include(joinpath(@__DIR__, "parity_admm_decoder.jl"))
using .ParityADMMDecoder

const S1 = ParityADMMDecoder
const CHECK_DEGREE = 6

export FlatParityPlan, S1, decode_flat, prepare_flat, syndrome_weight_flat

"""Flat Tanner topology with both traversals in the frozen S1 order."""
struct FlatParityPlan
    nbits::Int
    check_offsets::Vector{Int}
    edge_bits::Vector{Int}
    variable_offsets::Vector{Int}
    variable_edge_indices::Vector{Int}
    variable_degrees::Vector{Int}
    edge_count::Int
end

function prepare_flat(checks, nbits::Integer)
    n = Int(nbits)
    n > 0 || throw(ArgumentError("codeword length must be positive"))
    isempty(checks) && throw(ArgumentError("at least one parity check is required"))

    check_offsets = Int[1]
    edge_bits = Int[]
    variable_degrees = zeros(Int, n)
    sizehint!(edge_bits, CHECK_DEGREE * length(checks))
    for source in checks
        check = Int.(source)
        length(check) == CHECK_DEGREE || throw(ArgumentError(
            "S2 requires degree-six parity checks"))
        length(unique(check)) == CHECK_DEGREE || throw(ArgumentError(
            "a parity check contains a repeated variable"))
        @inbounds for bit in check
            1 <= bit <= n || throw(ArgumentError(
                "parity variable lies outside the codeword"))
            push!(edge_bits, bit)
            variable_degrees[bit] += 1
        end
        push!(check_offsets, length(edge_bits) + 1)
    end
    all(>(0), variable_degrees) || throw(ArgumentError(
        "every code bit must participate in a parity check"))

    variable_offsets = Vector{Int}(undef, n + 1)
    variable_offsets[1] = 1
    @inbounds for bit in 1:n
        variable_offsets[bit + 1] =
            variable_offsets[bit] + variable_degrees[bit]
    end
    variable_edge_indices = Vector{Int}(undef, length(edge_bits))
    next_position = copy(variable_offsets[1:n])
    # Scanning edge indices preserves S1's check-major insertion order for
    # every shared-coordinate consensus sum.
    @inbounds for edge in eachindex(edge_bits)
        bit = edge_bits[edge]
        position = next_position[bit]
        variable_edge_indices[position] = edge
        next_position[bit] = position + 1
    end

    FlatParityPlan(n, check_offsets, edge_bits, variable_offsets,
                   variable_edge_indices, variable_degrees,
                   length(edge_bits))
end

@inline function syndrome_weight_flat(plan::FlatParityPlan,
                                      word::AbstractVector{Bool})
    length(word) == plan.nbits || throw(DimensionMismatch(
        "the hard word must match the codeword length"))
    syndrome = 0
    @inbounds for check_index in 1:(length(plan.check_offsets) - 1)
        parity = false
        for edge in plan.check_offsets[check_index]:(
                plan.check_offsets[check_index + 1] - 1)
            parity = xor(parity, word[plan.edge_bits[edge]])
        end
        syndrome += parity
    end
    syndrome
end

function _candidate!(hard_float::Vector{Float64}, plan::FlatParityPlan,
                     hard, fixed_mask, fixed_bits, channel, accept_word)
    syndrome = syndrome_weight_flat(plan, hard)
    fixed_bits_valid = true
    @inbounds for bit in 1:plan.nbits
        if fixed_mask[bit] && hard[bit] != fixed_bits[bit]
            fixed_bits_valid = false
            break
        end
    end
    codeword_valid = syndrome == 0 && fixed_bits_valid
    accepted = codeword_valid && Bool(accept_word(hard))
    objective = if codeword_valid
        @inbounds for bit in 1:plan.nbits
            hard_float[bit] = Float64(hard[bit])
        end
        dot(channel, hard_float)
    else
        Inf
    end
    (; syndrome, fixed_bits_valid, codeword_valid, accepted, objective)
end

function decode_flat(checks, channel_llr_bit0::AbstractVector{<:Real}; kwargs...)
    decode_flat(prepare_flat(checks, length(channel_llr_bit0)),
                channel_llr_bit0; kwargs...)
end

"""
Run the frozen S1 parity-polytope ADMM update with flat persistent edge state.

`record_history=false` suppresses only per-update diagnostic vectors.  Final
scalar diagnostics, hard-word selection, stopping, and numerical updates are
still computed exactly as in the history-enabled path.
"""
function decode_flat(plan::FlatParityPlan,
                     channel_llr_bit0::AbstractVector{<:Real};
                     rho::Real=3.0, alpha::Real=0.6,
                     iterations::Integer=200,
                     fixed_mask::AbstractVector{Bool}=falses(plan.nbits),
                     fixed_bits::AbstractVector{Bool}=falses(plan.nbits),
                     residual_tolerance::Real=1e-6,
                     integrality_tolerance::Real=1e-8,
                     initial_relaxed=nothing,
                     early_stop_on_accepted::Bool=true,
                     accept_word::Function=word -> true,
                     record_history::Bool=true)
    n = plan.nbits
    length(channel_llr_bit0) == n && all(isfinite, channel_llr_bit0) ||
        throw(ArgumentError(
            "one finite bit-zero log-likelihood ratio is required per code bit"))
    length(fixed_mask) == n && length(fixed_bits) == n ||
        throw(ArgumentError("fixed-bit vectors must match the codeword length"))
    isfinite(rho) && rho > 0 ||
        throw(ArgumentError("rho must be positive and finite"))
    isfinite(alpha) && alpha >= 0 ||
        throw(ArgumentError("alpha must be nonnegative and finite"))
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    isfinite(residual_tolerance) && residual_tolerance >= 0 ||
        throw(ArgumentError(
            "residual tolerance must be finite and nonnegative"))
    isfinite(integrality_tolerance) && integrality_tolerance >= 0 ||
        throw(ArgumentError(
            "integrality tolerance must be finite and nonnegative"))

    if initial_relaxed !== nothing
        length(initial_relaxed) == n && all(isfinite, initial_relaxed) ||
            throw(ArgumentError(
                "the initial relaxed state must contain one finite coordinate per bit"))
        all(value -> 0 <= value <= 1, initial_relaxed) ||
            throw(ArgumentError(
                "the initial relaxed state must lie in [0,1]"))
    end

    channel = Float64.(channel_llr_bit0)
    rho64 = Float64(rho)
    alpha64 = Float64(alpha)
    bit_denominators = Vector{Float64}(undef, n)
    @inbounds for bit in 1:n
        denominator = rho64 * plan.variable_degrees[bit] - 2alpha64
        denominator > 0 || throw(ArgumentError(
            "penalty makes the bit subproblem nonconvex at variable $bit"))
        bit_denominators[bit] = denominator
    end

    initialization = initial_relaxed === nothing ?
        :channel_hard_decision : :provided_relaxed_state
    x = initial_relaxed === nothing ? Float64.(channel .< 0) :
        Float64.(initial_relaxed)
    @inbounds for bit in 1:n
        fixed_mask[bit] && (x[bit] = Float64(fixed_bits[bit]))
    end

    z = zeros(Float64, plan.edge_count)
    dual = zeros(Float64, plan.edge_count)
    projection_input = zeros(Float64, CHECK_DEGREE)
    projection_output = zeros(Float64, CHECK_DEGREE)
    projection_signs = zeros(Int8, CHECK_DEGREE)
    dual_accumulator = zeros(Float64, n)
    hard_float = zeros(Float64, n)
    hard = BitVector(x .>= 0.5)
    hard[fixed_mask] .= fixed_bits[fixed_mask]

    @inbounds for check_index in 1:(length(plan.check_offsets) - 1)
        first_edge = plan.check_offsets[check_index]
        for position in 1:CHECK_DEGREE
            edge = first_edge + position - 1
            projection_input[position] = x[plan.edge_bits[edge]]
        end
        S1.project_even!(projection_output, projection_input,
                         projection_signs, :auto)
        for position in 1:CHECK_DEGREE
            z[first_edge + position - 1] = projection_output[position]
        end
    end

    initial = _candidate!(hard_float, plan, hard, fixed_mask, fixed_bits,
                          channel, accept_word)
    best_valid_word = initial.codeword_valid ? copy(hard) : nothing
    best_valid_objective = initial.objective
    best_accepted_word = initial.accepted ? copy(hard) : nothing
    best_accepted_objective = initial.accepted ? initial.objective : Inf
    first_valid_iteration = initial.codeword_valid ? 0 : nothing
    first_accepted_iteration = initial.accepted ? 0 : nothing

    primal_history = Float64[]
    dual_history = Float64[]
    integrality_history = Float64[]
    integrality_max_history = Float64[]
    syndrome_history = Int[]
    if record_history
        sizehint!(primal_history, Int(iterations))
        sizehint!(dual_history, Int(iterations))
        sizehint!(integrality_history, Int(iterations))
        sizehint!(integrality_max_history, Int(iterations))
        sizehint!(syndrome_history, Int(iterations))
    end
    iterations_run = 0
    admm_converged = false
    primal_rms = 0.0
    dual_rms = 0.0
    integrality_rms = 0.0
    integrality_max = 0.0

    if !(early_stop_on_accepted && initial.accepted)
        for iteration in 1:Int(iterations)
            iterations_run = iteration
            @inbounds for bit in 1:n
                if fixed_mask[bit]
                    x[bit] = Float64(fixed_bits[bit])
                    continue
                end
                consensus = 0.0
                for position in plan.variable_offsets[bit]:(
                        plan.variable_offsets[bit + 1] - 1)
                    edge = plan.variable_edge_indices[position]
                    consensus += z[edge] - dual[edge]
                end
                x[bit] = clamp((rho64 * consensus - channel[bit] - alpha64) /
                               bit_denominators[bit], 0.0, 1.0)
            end

            fill!(dual_accumulator, 0.0)
            primal_squared = 0.0
            @inbounds for check_index in 1:(length(plan.check_offsets) - 1)
                first_edge = plan.check_offsets[check_index]
                for position in 1:CHECK_DEGREE
                    edge = first_edge + position - 1
                    projection_input[position] =
                        x[plan.edge_bits[edge]] + dual[edge]
                end
                S1.project_even!(projection_output, projection_input,
                                 projection_signs, :auto)
                for position in 1:CHECK_DEGREE
                    edge = first_edge + position - 1
                    bit = plan.edge_bits[edge]
                    projected = projection_output[position]
                    difference = projected - z[edge]
                    dual_accumulator[bit] += difference
                    z[edge] = projected
                    residual = x[bit] - projected
                    dual[edge] += residual
                    primal_squared += residual^2
                end
            end
            primal_rms = sqrt(primal_squared / plan.edge_count)
            dual_rms = rho64 * sqrt(sum(abs2, dual_accumulator) / n)
            integrality_rms =
                sqrt(sum(value -> min(value, 1 - value)^2, x) / n)
            integrality_max = maximum(value -> min(value, 1 - value), x)
            if record_history
                push!(primal_history, primal_rms)
                push!(dual_history, dual_rms)
                push!(integrality_history, integrality_rms)
                push!(integrality_max_history, integrality_max)
            end

            @inbounds for bit in 1:n
                hard[bit] = x[bit] >= 0.5
                fixed_mask[bit] && (hard[bit] = fixed_bits[bit])
            end
            candidate = _candidate!(hard_float, plan, hard, fixed_mask,
                                    fixed_bits, channel, accept_word)
            record_history && push!(syndrome_history, candidate.syndrome)
            if candidate.codeword_valid
                first_valid_iteration === nothing &&
                    (first_valid_iteration = iteration)
                if candidate.objective < best_valid_objective
                    best_valid_word = copy(hard)
                    best_valid_objective = candidate.objective
                end
            end
            if candidate.accepted
                first_accepted_iteration === nothing &&
                    (first_accepted_iteration = iteration)
                if candidate.objective < best_accepted_objective
                    best_accepted_word = copy(hard)
                    best_accepted_objective = candidate.objective
                end
            end
            admm_converged = primal_rms <= residual_tolerance &&
                dual_rms <= residual_tolerance
            early_stop_on_accepted && candidate.accepted && break
        end
    end

    word = best_accepted_word !== nothing ? best_accepted_word :
        best_valid_word !== nothing ? best_valid_word : copy(hard)
    final = _candidate!(hard_float, plan, word, fixed_mask, fixed_bits,
                        channel, accept_word)
    integral = integrality_max <= integrality_tolerance
    (; word, relaxed=x, syndrome=final.syndrome,
       fixed_bits_valid=final.fixed_bits_valid,
       codeword_valid=final.codeword_valid, valid=final.codeword_valid,
       accepted=final.accepted, objective=final.objective,
       first_valid_iteration, first_accepted_iteration,
       iterations_requested=Int(iterations), iterations_run,
       primal_residual_rms=primal_rms, dual_residual_rms=dual_rms,
       integrality_rms, integrality_max, integral, admm_converged,
       primal_history, dual_history, integrality_history,
       integrality_max_history, syndrome_history,
       rho=rho64, alpha=alpha64, initialization,
       projection_method=:auto, storage=:flat_tanner_edges,
       record_history,
       message_passing=:parity_polytope_admm_consensus,
       bp_calls=0, minsum_calls=0)
end

end # module
