# Storage-only specialization of the native first channel-system assembly in
# vendor/daria/runtime/src/current_routemap/joint_cbz_robust_admm.jl.
# All arithmetic, triplet insertion/reduction order, zero entries and the sparse
# constructor are retained. Small row scratch is reused within this call.
function JR.assemble_channel_system(problem::WorkspaceProblem, state::JC.State, w::AbstractVector{<:Real},
                                 symbol::Int, local_problem; config::JR.RobustConfig)
    response_count = size(state.C, 1)
    N = size(state.C, 2)
    symbols = RC._joint_cz_symbols!(problem.symbols[symbol], local_problem, state.x)
    scale = 1.0 / problem.variances[symbol]
    id = zeros(Int, response_count, N)
    global_indices = Int[]
    sizehint!(global_indices, response_count * length(local_problem.active))
    for carrier in local_problem.active
        @inbounds for response_slot in axes(state.C, 1)
            local_problem.neighbor_idx[response_slot, carrier] == 0 && continue
            id[response_slot, carrier] = length(global_indices) + 1
            push!(global_indices, LinearIndices(state.C)[response_slot, carrier, symbol])
        end
    end
    variable_count = length(global_indices)
    rows = Int[]
    columns = Int[]
    values = ComplexF64[]
    # Bound each received row's dense local product, variance/anchor diagonals,
    # and four entries per possible smoothness edge. Insertion order below is
    # identical to the native assembly, including duplicates and signed zeros.
    triplet_bound = length(local_problem.active) * response_count^2 +
        2 * variable_count + 4 * length(local_problem.smooth_edges) * response_count
    sizehint!(rows, triplet_bound)
    sizehint!(columns, triplet_bound)
    sizehint!(values, triplet_bound)
    rhs = zeros(ComplexF64, variable_count)
    variable_count == 0 && return (; normal=spzeros(ComplexF64, 0, 0), rhs, global_indices, variable_count)

    local_ids = Int[]
    local_symbols = ComplexF64[]
    sizehint!(local_ids, response_count)
    sizehint!(local_symbols, response_count)
    for carrier in local_problem.active
        weight = scale * w[JC._row_index(N, symbol, carrier)]
        empty!(local_ids)
        empty!(local_symbols)
        @inbounds for response_slot in axes(state.C, 1)
            neighbor = local_problem.neighbor_idx[response_slot, carrier]
            neighbor == 0 && continue
            push!(local_ids, id[response_slot, carrier])
            push!(local_symbols, symbols[neighbor])
        end
        for a_index in eachindex(local_ids)
            left_id = local_ids[a_index]
            left_symbol = local_symbols[a_index]
            rhs[left_id] += weight * conj(left_symbol) * problem.y[carrier, symbol]
            for b_index in eachindex(local_ids)
                JC._add_entry!(rows, columns, values, left_id, local_ids[b_index],
                    weight * conj(left_symbol) * local_symbols[b_index])
            end
        end
        @inbounds for response_slot in axes(state.C, 1)
            neighbor = local_problem.neighbor_idx[response_slot, carrier]
            neighbor == 0 && continue
            tone = local_problem.symbol_slots[neighbor]
            tone == 0 && continue
            variance = RC._joint_cz_expected_qpsk_variance(symbols[neighbor])
            JC._add_entry!(rows, columns, values,
                id[response_slot, carrier], id[response_slot, carrier],
                weight * config.jc.expected_variance_weight * variance)
        end
    end

    for (local_id, global_index) in enumerate(global_indices)
        anchor_weight = scale * config.jc.channel_anchor_weight
        JC._add_entry!(rows, columns, values, local_id, local_id, anchor_weight)
        rhs[local_id] += anchor_weight * problem.C0[global_index]
    end

    smooth_weight = scale * config.jc.channel_smoothness_weight
    if smooth_weight > 0
        @inbounds for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for response_slot in axes(state.C, 1)
                left_id = id[response_slot, left]
                right_id = id[response_slot, right]
                left_id > 0 && right_id > 0 || continue
                JC._add_entry!(rows, columns, values, left_id, left_id, smooth_weight)
                JC._add_entry!(rows, columns, values, right_id, right_id, smooth_weight)
                JC._add_entry!(rows, columns, values, left_id, right_id, -smooth_weight)
                JC._add_entry!(rows, columns, values, right_id, left_id, -smooth_weight)
                delta0 = problem.C0[global_indices[right_id]] - problem.C0[global_indices[left_id]]
                rhs[left_id] -= smooth_weight * delta0
                rhs[right_id] += smooth_weight * delta0
            end
        end
    end
    normal = sparse(rows, columns, values, variable_count, variable_count)
    (; normal, rhs, global_indices, variable_count)
end
