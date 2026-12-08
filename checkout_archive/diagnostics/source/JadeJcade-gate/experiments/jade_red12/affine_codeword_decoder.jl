module AffineCodewordDecoder

import JadeJcade

export AffinePlan, prepare, codeword, objective, greedy_decode, osd_decode

struct AffinePlan
    base::BitVector
    columns::Vector{Vector{Int}}
    by_position::Vector{Vector{Int}}
    payload_positions::Vector{Int}
    payload_bits::Int
end

function prepare(receiver, code, payload_bits::Integer)
    core = JadeJcade.ReceiverCore
    receiver.ldpc_scope === :frame && code.method == "frame_sparse" ||
        throw(ArgumentError("affine decoding requires the frame-sparse code"))
    receiver.frame_crc_bits == 16 ||
        throw(ArgumentError("affine decoding requires the configured frame CRC"))
    receiver.pilot_placement === :before_encoding ||
        throw(ArgumentError("affine decoding requires before-encoding pilots"))
    payload_count = Int(payload_bits)
    0 < payload_count < code.k || throw(ArgumentError("invalid payload length"))

    message_positions = [position for position in 1:code.k
                         if !core._message_is_pilot(receiver, position, code.k)]
    length(message_positions) == payload_count + receiver.frame_crc_bits ||
        throw(ArgumentError("affine decoding requires a full unpadded payload"))
    parity_bits = code.n - code.k
    payload_positions = [code.invperm[parity_bits + position]
                         for position in message_positions[1:payload_count]]

    payload = falses(payload_count)
    encode_payload() = BitVector(core._encode(code, core._build_message(
        receiver, code, core._frame_crc_append(payload, receiver.frame_crc_bits))))
    base = encode_payload()
    columns = Vector{Vector{Int}}(undef, payload_count)
    by_position = [Int[] for _ in 1:code.n]
    for payload_bit in 1:payload_count
        payload[payload_bit] = true
        changed = encode_payload()
        payload[payload_bit] = false
        indices = Int[]
        @inbounds for position in 1:code.n
            xor(base[position], changed[position]) || continue
            push!(indices, position)
            push!(by_position[position], payload_bit)
        end
        payload_positions[payload_bit] in indices ||
            error("affine generator lost a systematic payload bit")
        columns[payload_bit] = indices
    end
    AffinePlan(base, columns, by_position, payload_positions, payload_count)
end

function codeword(plan::AffinePlan, payload::AbstractVector{Bool})
    length(payload) == plan.payload_bits ||
        throw(DimensionMismatch("payload length differs from the affine code"))
    word = copy(plan.base)
    @inbounds for payload_bit in eachindex(payload)
        payload[payload_bit] || continue
        for position in plan.columns[payload_bit]
            word[position] = !word[position]
        end
    end
    word
end

function objective(word::AbstractVector{Bool}, channel_llr_bit0)
    length(word) == length(channel_llr_bit0) ||
        throw(DimensionMismatch("codeword and likelihood lengths differ"))
    sum((word[position] ? 1.0 : 0.0) * channel_llr_bit0[position]
        for position in eachindex(word))
end

function greedy_decode(plan::AffinePlan,
                       channel_llr_bit0::AbstractVector{<:Real};
                       initial_payload=nothing,
                       max_flips::Integer=2plan.payload_bits)
    length(channel_llr_bit0) == length(plan.base) ||
        throw(DimensionMismatch("likelihood length differs from the affine code"))
    all(isfinite, channel_llr_bit0) ||
        throw(ArgumentError("likelihoods must be finite"))
    max_flips >= 0 || throw(ArgumentError("max_flips must be nonnegative"))
    likelihood = Float64.(channel_llr_bit0)
    payload = initial_payload === nothing ?
        BitVector(likelihood[plan.payload_positions] .< 0) :
        BitVector(initial_payload)
    length(payload) == plan.payload_bits ||
        throw(DimensionMismatch("initial payload length differs"))
    word = codeword(plan, payload)
    initial_objective = objective(word, likelihood)
    gains = Vector{Float64}(undef, plan.payload_bits)
    @inbounds for payload_bit in eachindex(gains)
        gain = 0.0
        for position in plan.columns[payload_bit]
            gain += (word[position] ? -1.0 : 1.0) * likelihood[position]
        end
        gains[payload_bit] = gain
    end

    flips = 0
    threshold = 1e-12 * sum(abs, likelihood)
    while flips < max_flips
        payload_bit = argmin(gains)
        gains[payload_bit] < -threshold || break
        @inbounds for position in plan.columns[payload_bit]
            contribution = (word[position] ? -1.0 : 1.0) * likelihood[position]
            for neighbor in plan.by_position[position]
                gains[neighbor] -= 2contribution
            end
            word[position] = !word[position]
        end
        payload[payload_bit] = !payload[payload_bit]
        flips += 1
    end
    word == codeword(plan, payload) ||
        error("incremental affine word differs from reconstruction")
    (; word, payload, objective=objective(word, likelihood), initial_objective,
       flips, candidates=flips + 1,
       status=flips == max_flips ? :flip_limit : :local_minimum,
       message_passing=:none, bp_calls=0, minsum_calls=0)
end

function _first_one(words::Vector{UInt64})
    @inbounds for index in eachindex(words)
        value = words[index]
        iszero(value) || return 64 * (index - 1) + trailing_zeros(value) + 1
    end
    0
end

function _packed_xor!(left::Vector{UInt64}, right::Vector{UInt64})
    @inbounds @simd for index in eachindex(left)
        left[index] ⊻= right[index]
    end
    left
end

@inline _packed_bit(words::Vector{UInt64}, bit::Int) =
    !iszero(words[(bit - 1) ÷ 64 + 1] & (UInt64(1) << ((bit - 1) % 64)))

function _solve_payload(basis_rows, basis_rhs, basis_combinations,
                        flipped_observations, payload_bits::Int)
    word_count = cld(payload_bits, 64)
    solved = zeros(UInt64, word_count)
    payload = falses(payload_bits)
    @inbounds for pivot in payload_bits:-1:1
        parity = basis_rhs[pivot]
        for observation in flipped_observations
            parity ⊻= _packed_bit(basis_combinations[pivot], observation)
        end
        for word in 1:word_count
            parity ⊻= isodd(count_ones(basis_rows[pivot][word] & solved[word]))
        end
        if parity
            solved[(pivot - 1) ÷ 64 + 1] |= UInt64(1) << ((pivot - 1) % 64)
            payload[pivot] = true
        end
    end
    payload
end

function osd_decode(plan::AffinePlan,
                    channel_llr_bit0::AbstractVector{<:Real};
                    order::Integer=0, window::Integer=12)
    length(channel_llr_bit0) == length(plan.base) ||
        throw(DimensionMismatch("likelihood length differs from the affine code"))
    all(isfinite, channel_llr_bit0) ||
        throw(ArgumentError("likelihoods must be finite"))
    order in 0:2 || throw(ArgumentError("OSD order must be zero, one, or two"))
    0 <= window <= plan.payload_bits || throw(ArgumentError("invalid OSD window"))
    likelihood = Float64.(channel_llr_bit0)
    payload_bits = plan.payload_bits
    word_count = cld(payload_bits, 64)
    basis_rows = Vector{Vector{UInt64}}(undef, payload_bits)
    basis_combinations = Vector{Vector{UInt64}}(undef, payload_bits)
    basis_rhs = falses(payload_bits)
    pivot_used = falses(payload_bits)
    selected_positions = Vector{Int}(undef, payload_bits)
    rank = 0
    positions = sortperm(likelihood; by=value -> -abs(value), alg=MergeSort)
    for position in positions
        isempty(plan.by_position[position]) && continue
        row = zeros(UInt64, word_count)
        @inbounds for payload_bit in plan.by_position[position]
            row[(payload_bit - 1) ÷ 64 + 1] ⊻=
                UInt64(1) << ((payload_bit - 1) % 64)
        end
        combination = zeros(UInt64, word_count)
        combination[rank ÷ 64 + 1] = UInt64(1) << (rank % 64)
        rhs = xor(likelihood[position] < 0, plan.base[position])
        while true
            pivot = _first_one(row)
            iszero(pivot) && break
            if pivot_used[pivot]
                _packed_xor!(row, basis_rows[pivot])
                _packed_xor!(combination, basis_combinations[pivot])
                rhs ⊻= basis_rhs[pivot]
            else
                basis_rows[pivot] = row
                basis_combinations[pivot] = combination
                basis_rhs[pivot] = rhs
                pivot_used[pivot] = true
                rank += 1
                selected_positions[rank] = position
                break
            end
        end
        rank == payload_bits && break
    end
    rank == payload_bits || error("affine generator lacks full payload rank")
    observation_order = sortperm(1:payload_bits;
        by=observation -> abs(likelihood[selected_positions[observation]]),
        alg=MergeSort)
    weakest = observation_order[1:Int(window)]

    best_payload = _solve_payload(
        basis_rows, basis_rhs, basis_combinations, (), payload_bits)
    best_word = codeword(plan, best_payload)
    best_objective = objective(best_word, likelihood)
    candidates = 1
    best_flips = 0
    function consider(observations)
        payload = _solve_payload(
            basis_rows, basis_rhs, basis_combinations, observations, payload_bits)
        word = codeword(plan, payload)
        value = objective(word, likelihood)
        candidates += 1
        if value < best_objective
            best_payload = payload
            best_word = word
            best_objective = value
            best_flips = length(observations)
        end
        nothing
    end
    if order >= 1
        for observation in weakest
            consider((observation,))
        end
    end
    if order >= 2
        for left in 1:length(weakest)-1, right in left+1:length(weakest)
            consider((weakest[left], weakest[right]))
        end
    end
    (; word=best_word, payload=best_payload, objective=best_objective,
       candidates, order=Int(order), window=Int(window), best_flips,
       rank, selected_basis_positions=copy(selected_positions),
       message_passing=:none, bp_calls=0, minsum_calls=0)
end

end # module
