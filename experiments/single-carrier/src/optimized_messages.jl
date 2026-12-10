# REBECCA's fixed normalized-min-sum schedule uses the same read-only flat
# Tanner incidence prepared for DARIA. Directed message arrays, buffers, and
# diagnostics remain decode-owned and retain the upstream arithmetic order.

function PE._channel_llrs!(llrs, assigned, symbols, sufficient,
                           problem::SCProblem, state; variance_weight::Real=1.0)
    response_count = size(state.C, 1)
    # Small causal FIRs can keep these per-sample products in scalar tuples.
    # Larger maps retain the original generic implementation.
    # Explicit small cases avoid constructing a runtime-parametric Val and
    # keep this entry point inferred without adding a response-count field.
    if response_count == 1
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(1); variance_weight)
    elseif response_count == 2
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(2); variance_weight)
    elseif response_count == 3
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(3); variance_weight)
    elseif response_count == 4
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(4); variance_weight)
    elseif response_count == 5
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(5); variance_weight)
    elseif response_count == 6
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(6); variance_weight)
    elseif response_count == 7
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(7); variance_weight)
    elseif response_count == 8
        return _cached_response_llrs!(llrs, assigned, symbols, sufficient,
            problem, state, Val(8); variance_weight)
    end
    invoke(PE._channel_llrs!, Tuple{Any,Any,Any,Any,Any,Any},
        llrs, assigned, symbols, sufficient, problem, state; variance_weight)
end

function _cached_response_llrs!(llrs, assigned, symbols, sufficient,
                                problem, state, ::Val{L};
                                variance_weight::Real=1.0) where L
    isfinite(variance_weight) && variance_weight >= 0 ||
        throw(ArgumentError("variance weight must be finite and nonnegative"))
    symbol_count = length(first(problem.locals).fixed_symbols)
    length(llrs) == problem.nbits && length(assigned) == problem.nbits ||
        throw(DimensionMismatch("channel-likelihood workspace has the wrong length"))
    length(symbols) >= symbol_count && length(sufficient) >= symbol_count ||
        throw(DimensionMismatch("QPSK-symbol workspace has the wrong length"))
    fill!(llrs, 0.0)
    fill!(assigned, false)
    gamma = Float64(variance_weight)
    C = state.C
    @inbounds for (block, local_problem) in enumerate(problem.locals)
        local_symbols = @view symbols[1:length(local_problem.fixed_symbols)]
        local_sufficient = @view sufficient[1:length(local_problem.fixed_symbols)]
        RC._joint_cz_symbols!(local_symbols, local_problem, state.x)
        fill!(local_sufficient, zero(eltype(local_sufficient)))
        for carrier in local_problem.active
            neighbors = ntuple(Val(L)) do response_index
                local_problem.neighbor_idx[response_index, carrier]
            end
            responses = ntuple(Val(L)) do response_index
                C[response_index, carrier, block]
            end
            predictions = ntuple(Val(L)) do response_index
                neighbor = neighbors[response_index]
                neighbor == 0 ? zero(ComplexF64) :
                    responses[response_index] * local_symbols[neighbor]
            end
            variances = ntuple(Val(L)) do response_index
                neighbor = neighbors[response_index]
                neighbor == 0 ? 0.0 : gamma * abs2(responses[response_index]) *
                    max(0.0, 1 - abs2(local_symbols[neighbor]))
            end
            for target in 1:L
                bit_symbol = neighbors[target]
                bit_symbol == 0 && continue
                residual = problem.y[carrier, block]
                variance = problem.variances[block]
                for response_index in 1:L
                    (neighbors[response_index] == 0 || response_index == target) && continue
                    residual -= predictions[response_index]
                    variance += variances[response_index]
                end
                local_sufficient[bit_symbol] +=
                    conj(responses[target]) * residual / variance
            end
        end
        for (tone, carrier) in enumerate(local_problem.data_idx), coordinate in 1:2
            bit = local_problem.bit_indices[coordinate, tone]
            bit == 0 && continue
            assigned[bit] && throw(ArgumentError("duplicate coded-bit mapping"))
            llrs[bit] = 2sqrt(2.0) * (coordinate == 1 ?
                real(local_sufficient[carrier]) : imag(local_sufficient[carrier]))
            assigned[bit] = true
        end
    end
    all(assigned) || throw(ArgumentError("incomplete coded-bit mapping"))
    all(isfinite, llrs) || throw(ArgumentError("non-finite channel likelihood"))
    llrs
end

function _flat_syndrome_weight(plan::JC.Plan, bits)
    parity = plan.parity
    syndrome = 0
    @inbounds for check in 1:length(parity.offsets)-1
        value = false
        for edge in parity.offsets[check]:parity.offsets[check+1]-1
            value = xor(value, bits[parity.variables[edge]])
        end
        syndrome += value
    end
    syndrome
end

function _rebecca_initialize_messages(problem, applied, plan::JC.Plan)
    length(applied) == problem.code.n || throw(DimensionMismatch(
        "applied channel likelihood length differs from the code"))
    all(isfinite, applied) ||
        throw(ArgumentError("applied channel likelihoods must be finite"))
    parity = plan.parity
    offsets = copy(parity.offsets)
    qdata = Vector{Float64}(undef, parity.edge_count)
    rdata = zeros(Float64, parity.edge_count)
    lch = copy(applied)
    @inbounds for edge in eachindex(parity.variables)
        bit = parity.variables[edge]
        qdata[edge] = problem.fixed[bit] ?
            PE._fixed_bipolar(problem, bit) * RC._LLR_CLIP : lch[bit]
    end
    posterior = copy(lch)
    bits = BitVector(posterior .< 0)
    @inbounds for bit in eachindex(bits)
        if problem.fixed[bit]
            bits[bit] = problem.fixed_bits[bit]
            posterior[bit] = PE._fixed_bipolar(problem, bit) * RC._LLR_CLIP
        end
    end
    PE.MessageState(lch, posterior, bits, PE._EdgeRows(qdata, offsets),
        PE._EdgeRows(rdata, offsets), zeros(Float64, parity.max_degree),
        _flat_syndrome_weight(plan, bits), 0, 0)
end

function _rebecca_rebase_messages!(messages::PE.MessageState, problem,
                                    applied, plan::JC.Plan)
    length(messages.lch) == length(applied) ||
        throw(DimensionMismatch("persistent message state has the wrong code length"))
    all(isfinite, applied) ||
        throw(ArgumentError("applied channel likelihoods must be finite"))
    copyto!(messages.lch, applied)
    q = messages.q.data
    r = messages.r.data
    @inbounds for bit in eachindex(messages.lch)
        edges = plan.variable_edges[bit]
        if problem.fixed[bit]
            total = PE._fixed_bipolar(problem, bit) * RC._LLR_CLIP
            messages.posterior[bit] = total
            messages.bits[bit] = problem.fixed_bits[bit]
            for edge in edges
                q[edge] = total
            end
        else
            total = messages.lch[bit]
            for edge in edges
                total += r[edge]
            end
            messages.posterior[bit] = total
            messages.bits[bit] = total < 0
            for edge in edges
                q[edge] = total - r[edge]
            end
        end
    end
    messages.syndrome = _flat_syndrome_weight(plan, messages.bits)
    messages.rebases += 1
    messages
end

function _rebecca_message_sweep!(messages::PE.MessageState, problem,
                                  plan::JC.Plan)
    parity = plan.parity
    length(messages.q) == length(problem.code.check_vars) == length(messages.r) ||
        throw(DimensionMismatch("persistent edge state differs from the Tanner graph"))
    parity.max_degree <= length(messages.check_buffer) ||
        throw(DimensionMismatch("check-message workspace is too short"))
    q = messages.q.data
    r = messages.r.data
    buffer = messages.check_buffer
    max_message_change = 0.0
    @inbounds for check in 1:length(parity.offsets)-1
        first_edge = parity.offsets[check]
        last_edge = parity.offsets[check+1]-1
        degree = last_edge-first_edge+1
        sign_product = 1.0
        minimum_magnitude = Inf
        second_minimum_magnitude = Inf
        minimum_index = 0
        for edge in first_edge:last_edge
            value = q[edge]
            sign_product *= ifelse(value < 0.0, -1.0, 1.0)
            magnitude = abs(value)
            if magnitude < minimum_magnitude
                second_minimum_magnitude = minimum_magnitude
                minimum_magnitude = magnitude
                minimum_index = edge
            elseif magnitude < second_minimum_magnitude
                second_minimum_magnitude = magnitude
            end
        end
        for edge in first_edge:last_edge
            sign_without_recipient = sign_product *
                ifelse(q[edge] < 0.0, -1.0, 1.0)
            magnitude = edge == minimum_index ?
                second_minimum_magnitude : minimum_magnitude
            trial = degree == 1 ? RC._LLR_CLIP :
                NMS_ALPHA * sign_without_recipient * magnitude
            buffer[edge-first_edge+1] = trial
            old = r[edge]
            # Retain the damping=1 arithmetic, including signed zeros.
            new = 0.0 * old + 1.0 * trial
            r[edge] = clamp(new, -RC._LLR_CLIP, RC._LLR_CLIP)
            max_message_change = max(max_message_change, abs(r[edge] - old))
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
        edges = plan.variable_edges[bit]
        if problem.fixed[bit]
            total = PE._fixed_bipolar(problem, bit) * RC._LLR_CLIP
            messages.posterior[bit] = total
            messages.bits[bit] = problem.fixed_bits[bit]
            for edge in edges
                difference = total - q[edge]
                q[edge] = total
                edge_square_change += abs2(difference)
                max_edge_change = max(max_edge_change, abs(difference))
                edge_count += 1
            end
        else
            total = messages.lch[bit]
            for edge in edges
                total += r[edge]
            end
            messages.posterior[bit] = total
            messages.bits[bit] = total < 0
            for edge in edges
                updated = total - r[edge]
                difference = updated - q[edge]
                q[edge] = updated
                edge_square_change += abs2(difference)
                max_edge_change = max(max_edge_change, abs(difference))
                edge_count += 1
            end
        end
        posterior_square_change += abs2(messages.posterior[bit] - old_posterior)
        hard_flips += messages.bits[bit] != old_bit
    end
    messages.syndrome = _flat_syndrome_weight(plan, messages.bits)
    messages.sweeps += 1
    (; syndrome=messages.syndrome, hard_flips,
       posterior_rms_change=sqrt(posterior_square_change / length(messages.lch)),
       max_message_change,
       edge_fixed_point_rms=edge_count == 0 ? 0.0 :
           sqrt(edge_square_change / edge_count),
       edge_fixed_point_max=max_edge_change)
end
