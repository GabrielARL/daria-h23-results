# Keep CHOLMOD's converted CSC graph with the decode-owned numerical scratch.
# The public Julia conversion copies zero-based column/row indices every time;
# a channel cache freezes that graph, so later factorizations need only values.
mutable struct ChannelSolveStorage
    y::Base.RefValue{Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}}
    e::Base.RefValue{Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}}
end

function _release_channel_solve_storage!(storage::ChannelSolveStorage)
    for handle in (storage.y, storage.e)
        if handle[] != C_NULL
            SparseArrays.CHOLMOD.free!(handle[])
            handle[] = C_NULL
        end
    end
    nothing
end

function ChannelSolveStorage()
    pointer_type = Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}
    storage = ChannelSolveStorage(Ref(pointer_type(C_NULL)), Ref(pointer_type(C_NULL)))
    finalizer(_release_channel_solve_storage!, storage)
    storage
end

struct ChannelNumericStorage
    normal::SparseMatrixCSC{ComplexF64,Int}
    matrix::SparseArrays.CHOLMOD.Sparse{ComplexF64,Int}
    diagonal_pointers::Vector{Int}
    solve::ChannelSolveStorage
end

function ChannelNumericStorage(normal::SparseMatrixCSC{ComplexF64,Int})
    matrix = SparseArrays.CHOLMOD.Sparse(Hermitian(normal))
    diagonal_pointers = Vector{Int}(undef, size(normal, 2))
    rows = rowvals(normal)
    @inbounds for column in axes(normal, 2)
        first = normal.colptr[column]
        last = normal.colptr[column + 1] - 1
        pointer = searchsortedfirst(rows, column, first, last, Base.Order.Forward)
        pointer <= last && rows[pointer] == column || error(
            "channel normal matrix has no diagonal entry")
        diagonal_pointers[column] = pointer
    end
    ChannelNumericStorage(normal, matrix, diagonal_pointers, ChannelSolveStorage())
end

# Use the same CHOLMOD_A solve2 operation as Julia's ldiv!, retaining its two
# optional work buffers until this decode's numeric storage is released.
function _channel_ldiv!(solution::Vector{ComplexF64},
                         factor::SparseArrays.CHOLMOD.Factor{ComplexF64,Int},
                         rhs::Vector{ComplexF64}, storage::ChannelNumericStorage)
    solution === rhs && throw(ArgumentError("output array must not be aliased with input array"))
    size(factor, 1) == length(rhs) && size(factor, 2) == length(solution) ||
        throw(DimensionMismatch("channel factor, solution and RHS must have equal dimensions"))
    if !issuccess(factor)
        native = unsafe_load(pointer(factor))
        native.is_ll == 1 ? throw(PosDefException(native.minor)) :
            throw(ZeroPivotException(native.minor))
    end
    dense_solution, solution_pointer = SparseArrays.CHOLMOD.wrap_dense_and_ptr(solution)
    dense_rhs, _ = SparseArrays.CHOLMOD.wrap_dense_and_ptr(rhs)
    output = Ref(Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}(solution_pointer))
    work = storage.solve
    status = GC.@preserve solution dense_solution rhs dense_rhs factor storage work begin
        @static if Int === Int64
            SparseArrays.CHOLMOD.cholmod_l_solve2(SparseArrays.CHOLMOD.CHOLMOD_A,
                factor, Ref(dense_rhs), C_NULL, output, C_NULL, work.y, work.e,
                SparseArrays.CHOLMOD.getcommon(Int))
        else
            SparseArrays.CHOLMOD.cholmod_solve2(SparseArrays.CHOLMOD.CHOLMOD_A,
                factor, Ref(dense_rhs), C_NULL, output, C_NULL, work.y, work.e,
                SparseArrays.CHOLMOD.getcommon(Int))
        end
    end
    @assert !iszero(status)
    solution
end

function _refresh_channel_numeric!(storage::ChannelNumericStorage)
    values = nonzeros(storage.normal)
    # The CHOLMOD input matrix owns its C allocation. Preserving the storage
    # owner keeps that allocation and the source vector alive for both writes.
    GC.@preserve storage values begin
        numeric = Ptr{ComplexF64}(unsafe_load(pointer(storage.matrix)).x)
        unsafe_copyto!(numeric, pointer(values), nnz(storage.normal))
        # Match CHOLMOD.Sparse(Hermitian(normal)): its complex conversion makes
        # each diagonal exactly real, including a positive-zero imaginary part.
        @inbounds for pointer in storage.diagonal_pointers
            unsafe_store!(numeric, ComplexF64(real(values[pointer])), pointer)
        end
    end
    storage.matrix
end

function _initial_channel_factor!(problem::SCProblem,
                                   normal::SparseMatrixCSC{ComplexF64,Int})
    storage = ChannelNumericStorage(normal)
    problem.channel_numeric[] = storage
    cholesky(storage.matrix; check=true)
end

function _refactor_channel_factor!(problem::SCProblem, factor,
                                    normal::SparseMatrixCSC{ComplexF64,Int})
    storage = problem.channel_numeric[]
    if !(storage isa ChannelNumericStorage) || storage.normal !== normal
        storage = ChannelNumericStorage(normal)
        problem.channel_numeric[] = storage
    end
    _refactor_channel_factor!(storage, factor)
end

function _refactor_channel_factor!(storage::ChannelNumericStorage, factor)
    _refresh_channel_numeric!(storage)
    cholesky!(factor, storage.matrix; check=true)
end

# A valid causal channel graph has one received-row observation clique per
# channel coefficient time. Consequently each clique entry is assigned once,
# before variance, anchor and smoothness terms add in their native order.
# This helper is entered only after _causal_channel_geometry has checked that
# graph; the generic cached assembly retains its first-contribution markers.
function _refill_causal_local!(channel::S2.S1.CoupledChannelCache,
                               local_pattern::S2.S1.LocalPattern,
                               problem::SCProblem, state::JC.State,
                               w::AbstractVector{<:Real},
                               config::JT.TemporalConfig)
    values = nonzeros(local_pattern.normal)
    offset = local_pattern.offset
    rhs = channel.rhs
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        rhs[offset + local_id] = 0.0 + 0.0im
    end
    local_problem = problem.locals[local_pattern.symbol]
    symbols = RC._joint_cz_symbols!(problem.symbols[local_pattern.symbol],
        local_problem, state.x)
    scale = 1.0 / problem.variances[local_pattern.symbol]
    expected_weight = config.robust.jc.expected_variance_weight
    @inbounds for carrier in local_pattern.carrier_patterns
        weight = scale * w[carrier.row_index]
        observation = problem.y[carrier.carrier, local_pattern.symbol]
        for a_index in eachindex(carrier.local_ids)
            left_id = carrier.local_ids[a_index]
            weighted_left = weight * conj(symbols[carrier.neighbors[a_index]])
            rhs[offset + left_id] += weighted_left * observation
            for b_index in eachindex(carrier.local_ids)
                values[carrier.normal_ptrs[a_index, b_index]] =
                    weighted_left * symbols[carrier.neighbors[b_index]]
            end
        end
        for index in eachindex(carrier.local_ids)
            pointer = carrier.variance_ptrs[index]
            pointer == 0 && continue
            variance = RC._joint_cz_expected_qpsk_variance(
                symbols[carrier.neighbors[index]])
            values[pointer] += ComplexF64(weight * expected_weight * variance)
        end
    end
    anchor_weight = scale * config.robust.jc.channel_anchor_weight
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        values[local_pattern.anchor_ptrs[local_id]] += ComplexF64(anchor_weight)
        rhs[offset + local_id] += anchor_weight *
            problem.C0[local_pattern.global_indices[local_id]]
    end
    smooth_weight = scale * config.robust.jc.channel_smoothness_weight
    if smooth_weight > 0
        @inbounds for edge in local_pattern.smooth_patterns
            values[edge.left_diagonal_ptr] += ComplexF64(smooth_weight)
            values[edge.right_diagonal_ptr] += ComplexF64(smooth_weight)
            values[edge.left_right_ptr] = ComplexF64(-smooth_weight)
            values[edge.right_left_ptr] = ComplexF64(-smooth_weight)
            rhs[offset + edge.left_id] -= smooth_weight * edge.delta0
            rhs[offset + edge.right_id] += smooth_weight * edge.delta0
        end
    end
    fill!(local_pattern.seen, true)
    nothing
end

function _refill_causal_channel!(channel::S2.S1.CoupledChannelCache,
                                 problem::SCProblem, state::JC.State,
                                 w::AbstractVector{<:Real};
                                 config::JT.TemporalConfig,
                                 counters::S2.S1.CacheCounters=S2.S1.CacheCounters())
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    S2.S1._validate_cache!(channel, problem, config, counters)
    values = nonzeros(channel.normal)
    for local_pattern in channel.locals
        _refill_causal_local!(channel, local_pattern, problem, state, w, config)
        local_values = nonzeros(local_pattern.normal)
        @inbounds for pointer in eachindex(local_values)
            values[local_pattern.local_to_global_ptr[pointer]] = local_values[pointer]
        end
    end
    entries = channel.temporal_entries
    # The validated causal builder emits diagonal-left, diagonal-right,
    # upper offdiagonal, lower offdiagonal for each temporal edge.
    @inbounds for index in 1:4:length(entries)
        left, right = entries[index], entries[index + 1]
        upper, lower = entries[index + 2], entries[index + 3]
        values[left.pointer] += left.value
        values[right.pointer] += right.value
        values[upper.pointer] = upper.value
        values[lower.pointer] = lower.value
    end
    fill!(channel.seen, true)
    counters.numeric_refills += 1
    S2.S1.cached_system(channel)
end
