# Allocation-specialized construction of the native SPEED-S1 channel cache.
# The CSC coordinate maps are read-only: each column is sorted by sparse(), so
# a direct search finds the same stored-entry pointer without retaining a Dict.
struct CSCPointers
    normal::SparseMatrixCSC{ComplexF64,Int}
end

@inline function _csc_pointer(pointers::CSCPointers, row::Int, column::Int)
    A = pointers.normal
    pointer = 0
    if 1 <= column <= size(A, 2)
        left = A.colptr[column]
        right = A.colptr[column + 1] - 1
        rows = rowvals(A)
        @inbounds while left <= right
            middle = left + ((right - left) >>> 1)
            stored_row = rows[middle]
            if stored_row < row
                left = middle + 1
            elseif stored_row > row
                right = middle - 1
            else
                pointer = middle
                break
            end
        end
    end
    pointer > 0 || error(
        "the frozen coupled-channel sparsity pattern lacks entry ($row, $column)")
    pointer
end

function S2.S1._local_pattern(problem::SCProblem, system, symbol::Int, offset::Int,
                        config::JT.TemporalConfig)
    local_problem = problem.locals[symbol]
    pointers = CSCPointers(system.normal)
    response_count = size(problem.C0, 1)
    N = size(problem.C0, 2)

    # Recreate ROBUST-001's static local-id assignment exactly.
    id = zeros(Int, response_count, N)
    global_indices = Int[]
    sizehint!(global_indices, system.variable_count)
    for carrier in local_problem.active
        @inbounds for response_slot in axes(problem.C0, 1)
            local_problem.neighbor_idx[response_slot, carrier] == 0 && continue
            id[response_slot, carrier] = length(global_indices) + 1
            push!(global_indices,
                LinearIndices(problem.C0)[response_slot, carrier, symbol])
        end
    end
    global_indices == system.global_indices || error(
        "local channel-variable order differs from the frozen assembly")

    carriers = S2.S1.CarrierPattern[]
    sizehint!(carriers, length(local_problem.active))
    for carrier in local_problem.active
        local_ids = Int[]
        neighbors = Int[]
        variance_ptrs = Int[]
        @inbounds for response_slot in axes(problem.C0, 1)
            neighbor = local_problem.neighbor_idx[response_slot, carrier]
            neighbor == 0 && continue
            local_id = id[response_slot, carrier]
            push!(local_ids, local_id)
            push!(neighbors, neighbor)
            tone = local_problem.symbol_slots[neighbor]
            push!(variance_ptrs, tone == 0 ? 0 : _csc_pointer(pointers, local_id, local_id))
        end
        normal_ptrs = Matrix{Int}(undef, length(local_ids), length(local_ids))
        @inbounds for a in eachindex(local_ids), b in eachindex(local_ids)
            normal_ptrs[a, b] = _csc_pointer(pointers, local_ids[a], local_ids[b])
        end
        push!(carriers, S2.S1.CarrierPattern(carrier, JC._row_index(N, symbol, carrier),
            local_ids, neighbors, normal_ptrs, variance_ptrs))
    end

    anchor_ptrs = [_csc_pointer(pointers, local_id, local_id)
                   for local_id in eachindex(global_indices)]
    smooth = S2.S1.SmoothPattern[]
    sizehint!(smooth, length(local_problem.smooth_edges) * response_count)
    if config.robust.jc.channel_smoothness_weight > 0
        @inbounds for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for response_slot in axes(problem.C0, 1)
                left_id = id[response_slot, left]
                right_id = id[response_slot, right]
                left_id > 0 && right_id > 0 || continue
                delta0 = problem.C0[global_indices[right_id]] -
                    problem.C0[global_indices[left_id]]
                push!(smooth, S2.S1.SmoothPattern(left_id, right_id,
                    _csc_pointer(pointers, left_id, left_id),
                    _csc_pointer(pointers, right_id, right_id),
                    _csc_pointer(pointers, left_id, right_id),
                    _csc_pointer(pointers, right_id, left_id), delta0))
            end
        end
    end
    normal = copy(system.normal)
    S2.S1.LocalPattern(symbol, offset, normal, global_indices, carriers,
        anchor_ptrs, smooth, Int[], falses(nnz(normal)), copy(normal.colptr),
        copy(rowvals(normal)), copy(global_indices))
end

function S2.S1.build_channel_cache(problem::SCProblem, state::JC.State, w::AbstractVector{<:Real};
                             config::JT.TemporalConfig,
                             counters::S2.S1.CacheCounters=S2.S1.CacheCounters())
    JT.active_prior(config.prior) || error(
        "SPEED-S1 is registered only for the active coupled temporal prior")
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    geometric=fast_build_channel_cache(problem,state,w;config,counters)
    geometric===nothing || return geometric
    S = length(problem.locals)
    systems = [JR.assemble_channel_system(problem, state, w, s, problem.locals[s];
                                           config=config.robust) for s in 1:S]
    offsets = zeros(Int, S + 1)
    for s in 1:S
        offsets[s + 1] = offsets[s] + systems[s].variable_count
    end
    variable_count = offsets[end]
    variable_count > 0 || error("SPEED-S1 requires a nonempty coupled channel system")

    locals = S2.S1.LocalPattern[S2.S1._local_pattern(problem, systems[s], s, offsets[s], config)
                          for s in 1:S]
    temporal_count = 0
    for s in 1:S-1
        config.prior.precision[s] > 0 || continue
        temporal_count += length(JT.coupled_indices(problem, s))
    end
    triplet_count = sum(nnz(system.normal) for system in systems) + 4 * temporal_count
    rows = Int[]
    columns = Int[]
    values = ComplexF64[]
    sizehint!(rows, triplet_count)
    sizehint!(columns, triplet_count)
    sizehint!(values, triplet_count)
    rhs = zeros(ComplexF64, variable_count)
    global_indices = Int[]
    sizehint!(global_indices, variable_count)
    local_of = zeros(Int, length(problem.C0))
    for s in 1:S
        system = systems[s]
        system.variable_count == 0 && continue
        r, c, v = findnz(system.normal)
        append!(rows, r .+ offsets[s])
        append!(columns, c .+ offsets[s])
        append!(values, v)
        rhs[offsets[s]+1:offsets[s + 1]] .= system.rhs
        for (local_id, global_index) in enumerate(system.global_indices)
            push!(global_indices, global_index)
            local_of[global_index] = offsets[s] + local_id
        end
    end

    temporal_coordinates = Tuple{Int,Int,ComplexF64}[]
    sizehint!(temporal_coordinates, 4 * temporal_count)
    coupled_entries = 0
    for s in 1:S-1
        p = config.prior.precision[s]
        p > 0 || continue
        a = config.prior.gain[s]
        for (i, j) in JT.coupled_indices(problem, s)
            row_i = 1 <= i <= length(local_of) ? local_of[i] : 0
            row_j = 1 <= j <= length(local_of) ? local_of[j] : 0
            row_i > 0 && row_j > 0 || error(
                "a coupled coefficient is not a solved variable")
            entries = ((row_i, row_i, ComplexF64(p * abs2(a))),
                       (row_j, row_j, ComplexF64(p)),
                       (row_i, row_j, ComplexF64(-p * conj(a))),
                       (row_j, row_i, ComplexF64(-p * a)))
            for entry in entries
                push!(rows, entry[1]); push!(columns, entry[2]); push!(values, entry[3])
                push!(temporal_coordinates, entry)
            end
            coupled_entries += 1
        end
    end
    normal = sparse(rows, columns, values, variable_count, variable_count)
    global_pointers = CSCPointers(normal)
    temporal_entries = S2.S1.TemporalEntry[S2.S1.TemporalEntry(
        _csc_pointer(global_pointers, row, column), value)
        for (row, column, value) in temporal_coordinates]
    for local_pattern in locals
        local_pattern.local_to_global_ptr = Vector{Int}(undef, nnz(local_pattern.normal))
        local_rows = rowvals(local_pattern.normal)
        @inbounds for column in axes(local_pattern.normal, 2)
            for pointer in nzrange(local_pattern.normal, column)
                local_pattern.local_to_global_ptr[pointer] = _csc_pointer(global_pointers,
                    local_pattern.offset + local_rows[pointer], local_pattern.offset + column)
            end
        end
    end

    counters.pattern_builds += 1
    counters.symbolic_analysis_attempts += 1
    counters.numeric_factorization_attempts += 1
    factor = _initial_channel_factor!(problem, normal)
    counters.symbolic_analyses += 1
    counters.numeric_factorizations += 1
    symbol_counts = [system.variable_count for system in systems]
    S2.S1.CoupledChannelCache(problem, S2.S1._config_snapshot(config), locals,
        temporal_entries, normal, rhs, global_indices, offsets,
        symbol_counts, coupled_entries, copy(normal.colptr), copy(rowvals(normal)),
        copy(global_indices), copy(offsets), copy(symbol_counts), coupled_entries,
        falses(nnz(normal)), factor)
end
