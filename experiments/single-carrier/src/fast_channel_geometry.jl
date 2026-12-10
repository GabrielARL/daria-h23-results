# The causal FIR map fixes the channel graph before any numerical update:
# dense delay cliques at each received time, same-delay adjacent-time edges,
# and same-coefficient adjacent-block edges. Construct that sorted CSC graph
# directly, retaining the native block/time/delay variable order and numerical
# contribution order. Other observation maps use the generic cache builder.
function _causal_channel_geometry(problem::SCProblem, config::JT.TemporalConfig)
    L, nr, S = size(problem.C0)
    n = nr - L + 1
    L > 0 && n > 0 && S == length(problem.locals) || return nothing
    length(config.prior.precision) == S - 1 || return nothing
    length(config.prior.gain) == S - 1 || return nothing
    smooth = config.robust.jc.channel_smoothness_weight > 0
    for local_problem in problem.locals
        length(local_problem.active) == nr || return nothing
        size(local_problem.neighbor_idx) == (L, nr) || return nothing
        length(local_problem.symbol_slots) >= n || return nothing
        @inbounds for k in 1:nr
            local_problem.active[k] == k || return nothing
            for l in 1:L
                q = k - l + 1
                expected = 1 <= q <= n ? q : 0
                local_problem.neighbor_idx[l, k] == expected || return nothing
            end
        end
        @inbounds for q in 1:n
            local_problem.symbol_slots[q] > 0 || return nothing
        end
        if smooth
            length(local_problem.smooth_edges) == nr - 1 || return nothing
            @inbounds for k in 1:nr-1
                local_problem.smooth_edges[k] == (k, k + 1) || return nothing
            end
        end
    end

    id = zeros(Int, L, nr)
    times = Vector{Int}(undef, L * n)
    slots = similar(times)
    coefficient_count = 0
    for k in 1:nr, l in max(1, k - n + 1):min(L, k)
        coefficient_count += 1
        id[l, k] = coefficient_count
        times[coefficient_count] = k
        slots[coefficient_count] = l
    end
    # The cached temporal pairs are part of the frozen map. Require their
    # native time/delay ordering before using direct inter-block pointers.
    linear = LinearIndices(problem.C0)
    for s in 1:S-1
        config.prior.precision[s] > 0 || continue
        pairs = JT.coupled_indices(problem, s)
        length(pairs) == coefficient_count || return nothing
        @inbounds for j in eachindex(pairs)
            k, l = times[j], slots[j]
            pairs[j] == (linear[l, k, s], linear[l, k, s + 1]) || return nothing
        end
    end
    (; L, nr, S, n, smooth, id, times, slots, coefficient_count)
end

function _causal_local_csc(geometry)
    (; L, nr, smooth, id, times, slots, coefficient_count) = geometry
    colptr = Vector{Int}(undef, coefficient_count + 1)
    diagonal_ptrs = Vector{Int}(undef, coefficient_count)
    colptr[1] = 1
    @inbounds for j in 1:coefficient_count
        k, l = times[j], slots[j]
        first_slot = max(1, k - geometry.n + 1)
        last_slot = min(L, k)
        previous = smooth && k > 1 && id[l, k - 1] > 0
        next = smooth && k < nr && id[l, k + 1] > 0
        diagonal_ptrs[j] = colptr[j] + previous + l - first_slot
        colptr[j + 1] = colptr[j] + previous + last_slot - first_slot + 1 + next
    end
    rows = Vector{Int}(undef, colptr[end] - 1)
    @inbounds for j in 1:coefficient_count
        k, l = times[j], slots[j]
        pointer = colptr[j]
        if smooth && k > 1 && id[l, k - 1] > 0
            rows[pointer] = id[l, k - 1]
            pointer += 1
        end
        for slot in max(1, k - geometry.n + 1):min(L, k)
            rows[pointer] = id[slot, k]
            pointer += 1
        end
        if smooth && k < nr && id[l, k + 1] > 0
            rows[pointer] = id[l, k + 1]
        end
    end
    (; colptr, rows, diagonal_ptrs)
end

function _causal_local_pattern(problem::SCProblem, geometry, structure,
                               symbol::Int, offset::Int, template=nothing)
    (; L, nr, n, smooth, id, times, slots, coefficient_count) = geometry
    (; colptr, rows, diagonal_ptrs) = structure
    global_indices = Vector{Int}(undef, coefficient_count)
    linear = LinearIndices(problem.C0)
    @inbounds for j in eachindex(global_indices)
        global_indices[j] = linear[slots[j], times[j], symbol]
    end
    carriers = Vector{S2.S1.CarrierPattern}(undef, nr)
    for k in 1:nr
        if template !== nothing
            shared = template[k]
            carriers[k] = S2.S1.CarrierPattern(k, JC._row_index(nr, symbol, k),
                shared.local_ids, shared.neighbors, shared.normal_ptrs,
                shared.variance_ptrs)
            continue
        end
        first_slot = max(1, k - n + 1)
        last_slot = min(L, k)
        count = last_slot - first_slot + 1
        local_ids = Vector{Int}(undef, count)
        neighbors = Vector{Int}(undef, count)
        variance_ptrs = Vector{Int}(undef, count)
        normal_ptrs = Matrix{Int}(undef, count, count)
        @inbounds for a in 1:count
            l = first_slot + a - 1
            local_ids[a] = id[l, k]
            neighbors[a] = k - l + 1
            variance_ptrs[a] = diagonal_ptrs[local_ids[a]]
        end
        @inbounds for b in 1:count, a in 1:count
            normal_ptrs[a, b] = diagonal_ptrs[local_ids[b]] + a - b
        end
        carriers[k] = S2.S1.CarrierPattern(k, JC._row_index(nr, symbol, k),
            local_ids, neighbors, normal_ptrs, variance_ptrs)
    end
    edges = S2.S1.SmoothPattern[]
    if smooth
        sizehint!(edges, L * (nr - 1))
        @inbounds for k in 1:nr-1, l in 1:L
            left_id, right_id = id[l, k], id[l, k + 1]
            left_id > 0 && right_id > 0 || continue
            delta0 = problem.C0[global_indices[right_id]] -
                problem.C0[global_indices[left_id]]
            push!(edges, S2.S1.SmoothPattern(left_id, right_id,
                diagonal_ptrs[left_id], diagonal_ptrs[right_id],
                colptr[right_id], colptr[left_id + 1] - 1, delta0))
        end
    end
    normal = SparseMatrixCSC(coefficient_count, coefficient_count,
        copy(colptr), copy(rows), zeros(ComplexF64, length(rows)))
    S2.S1.LocalPattern(symbol, offset, normal, global_indices, carriers,
        copy(diagonal_ptrs), edges, Vector{Int}(undef, length(rows)),
        falses(length(rows)), copy(colptr), copy(rows), copy(global_indices))
end

function fast_build_channel_cache(problem::SCProblem, state::JC.State,
                                  w::AbstractVector{<:Real};
                                  config::JT.TemporalConfig,
                                  counters::S2.S1.CacheCounters=S2.S1.CacheCounters())
    problem.causal_geometry[] = false
    geometry = _causal_channel_geometry(problem, config)
    geometry === nothing && return nothing
    size(state.C) == size(problem.C0) || return nothing
    JT.active_prior(config.prior) || return nothing
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    problem.causal_geometry[] = true
    (; S, coefficient_count) = geometry
    structure = _causal_local_csc(geometry)
    offsets = collect(0:coefficient_count:S * coefficient_count)
    symbol_counts = fill(coefficient_count, S)
    variable_count = offsets[end]
    locals = Vector{S2.S1.LocalPattern}(undef, S)
    locals[1] = _causal_local_pattern(problem, geometry, structure, 1, offsets[1])
    # The validated causal geometry is identical for every block. Its small
    # index arrays are read-only; values, RHS pointers and smoothness anchors
    # remain separate for each local pattern.
    for s in 2:S
        locals[s] = _causal_local_pattern(problem, geometry, structure, s,
            offsets[s], locals[1].carrier_patterns)
    end

    colptr = Vector{Int}(undef, variable_count + 1)
    colptr[1] = 1
    for s in 1:S
        previous = s > 1 && config.prior.precision[s - 1] > 0
        next = s < S && config.prior.precision[s] > 0
        @inbounds for j in 1:coefficient_count
            column = offsets[s] + j
            local_count = structure.colptr[j + 1] - structure.colptr[j]
            colptr[column + 1] = colptr[column] + previous + local_count + next
        end
    end
    rows = Vector{Int}(undef, colptr[end] - 1)
    for s in 1:S
        previous = s > 1 && config.prior.precision[s - 1] > 0
        next = s < S && config.prior.precision[s] > 0
        local_pattern = locals[s]
        @inbounds for j in 1:coefficient_count
            column = offsets[s] + j
            pointer = colptr[column]
            if previous
                rows[pointer] = offsets[s - 1] + j
                pointer += 1
            end
            for local_pointer in structure.colptr[j]:structure.colptr[j + 1]-1
                rows[pointer] = offsets[s] + structure.rows[local_pointer]
                local_pattern.local_to_global_ptr[local_pointer] = pointer
                pointer += 1
            end
            if next
                rows[pointer] = offsets[s + 1] + j
            end
        end
    end
    normal = SparseMatrixCSC(variable_count, variable_count, colptr, rows,
        zeros(ComplexF64, length(rows)))
    temporal_entries = S2.S1.TemporalEntry[]
    sizehint!(temporal_entries, 4 * coefficient_count * (S - 1))
    coupled_entries = 0
    for s in 1:S-1
        p = config.prior.precision[s]
        p > 0 || continue
        a = config.prior.gain[s]
        left_pattern, right_pattern = locals[s], locals[s + 1]
        for (j, _) in enumerate(JT.coupled_indices(problem, s))
            left_diagonal = left_pattern.local_to_global_ptr[structure.diagonal_ptrs[j]]
            right_diagonal = right_pattern.local_to_global_ptr[structure.diagonal_ptrs[j]]
            left_column, right_column = offsets[s] + j, offsets[s + 1] + j
            push!(temporal_entries, S2.S1.TemporalEntry(left_diagonal,
                ComplexF64(p * abs2(a))))
            push!(temporal_entries, S2.S1.TemporalEntry(right_diagonal,
                ComplexF64(p)))
            push!(temporal_entries, S2.S1.TemporalEntry(colptr[right_column],
                ComplexF64(-p * conj(a))))
            push!(temporal_entries, S2.S1.TemporalEntry(colptr[left_column + 1] - 1,
                ComplexF64(-p * a)))
            coupled_entries += 1
        end
    end
    global_indices = Vector{Int}(undef, variable_count)
    for local_pattern in locals
        copyto!(global_indices, local_pattern.offset + 1,
            local_pattern.global_indices, 1, coefficient_count)
    end
    channel = S2.S1.CoupledChannelCache(problem, S2.S1._config_snapshot(config),
        locals, temporal_entries, normal, zeros(ComplexF64, variable_count),
        global_indices, offsets, symbol_counts, coupled_entries, copy(colptr),
        copy(rows), copy(global_indices), copy(offsets), copy(symbol_counts),
        coupled_entries, falses(length(rows)), nothing)

    # Native sparse assembly assigns the first coordinate contribution and adds
    # later duplicates in this same order. Preserve signed zero as well as sums.
    values = nonzeros(normal)
    for local_pattern in locals
        S2.S1._refill_local!(channel, local_pattern, problem, state, w, config)
        @inbounds for pointer in eachindex(nonzeros(local_pattern.normal))
            global_pointer = local_pattern.local_to_global_ptr[pointer]
            values[global_pointer] = nonzeros(local_pattern.normal)[pointer]
            channel.seen[global_pointer] = true
        end
        fill!(local_pattern.seen, false)
    end
    @inbounds for entry in temporal_entries
        S2.S1._accumulate!(values, channel.seen, entry.pointer, entry.value)
    end
    all(channel.seen) || error("the causal channel graph contains an unfilled numerical entry")
    fill!(channel.seen, false)

    counters.pattern_builds += 1
    counters.symbolic_analysis_attempts += 1
    counters.numeric_factorization_attempts += 1
    channel.factor = _initial_channel_factor!(problem, normal)
    counters.symbolic_analyses += 1
    counters.numeric_factorizations += 1
    channel
end
