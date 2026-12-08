module JointCBZTemporalSpeedS1

# R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001
#
# This is an opt-in implementation variant of the frozen temporal receiver.  It
# changes only the mechanics of the coupled channel solve.  The old receiver
# rebuilt two layers of sparse triplets and asked CHOLMOD to analyse the same
# sparsity pattern at every update.  Here that pattern and its symbolic factor
# are built once per receiver invocation.  Later updates refill the numerical
# values and right-hand side in the frozen assembly order, then use the public
# `cholesky!` API for a fresh numeric factorization.

using LinearAlgebra
using SparseArrays

# Reuse the exact module stack already loaded by a runner.  PROFILE-002 is the
# registered parent used by SPEED-S1's harness; the final branch is only for
# focused core tests run directly.
const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :RX)
    const RX = getfield(_INCLUDING_SCOPE, :RX)
elseif isdefined(_INCLUDING_SCOPE, :TEMPORALPRACTICALITYPROFILE002Runner)
    const RX = getfield(_INCLUDING_SCOPE, :TEMPORALPRACTICALITYPROFILE002Runner).RX
elseif isdefined(_INCLUDING_SCOPE, :JointCBZTemporalReceiver)
    const RX = getfield(_INCLUDING_SCOPE, :JointCBZTemporalReceiver)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_receiver.jl"))
    const RX = JointCBZTemporalReceiver
end
const JT = RX.JT
const JR = RX.JR
const JC = RX.JC
const Core = JT.Core

export RX, JT, JR, JC, CacheCounters, SolveCache, cache_record,
       build_channel_cache, cached_system, refill!, pattern_matches,
       audit_records, channel_update!, step!, solve

# ----------------------------------------------------------- cached structure

mutable struct CacheCounters
    pattern_builds::Int
    symbolic_analysis_attempts::Int
    symbolic_analyses::Int
    numeric_factorization_attempts::Int
    numeric_factorizations::Int
    linear_solve_attempts::Int
    linear_solves::Int
    numeric_refills::Int
    pattern_mismatches::Int
    pattern_fallbacks::Int
    postbuild_triplet_rebuilds::Int
    postbuild_sparse_rebuilds::Int
    postbuild_findnz_calls::Int
    audit_assemblies::Int
end

CacheCounters() = CacheCounters(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

struct CarrierPattern
    carrier::Int
    row_index::Int
    local_ids::Vector{Int}
    neighbors::Vector{Int}
    normal_ptrs::Matrix{Int}
    variance_ptrs::Vector{Int}
end

struct SmoothPattern
    left_id::Int
    right_id::Int
    left_diagonal_ptr::Int
    right_diagonal_ptr::Int
    left_right_ptr::Int
    right_left_ptr::Int
    delta0::ComplexF64
end

mutable struct LocalPattern
    symbol::Int
    offset::Int
    normal::SparseMatrixCSC{ComplexF64,Int}
    global_indices::Vector{Int}
    carrier_patterns::Vector{CarrierPattern}
    anchor_ptrs::Vector{Int}
    smooth_patterns::Vector{SmoothPattern}
    local_to_global_ptr::Vector{Int}
    seen::BitVector
    expected_colptr::Vector{Int}
    expected_rowval::Vector{Int}
    expected_global_indices::Vector{Int}
end

struct TemporalEntry
    pointer::Int
    value::ComplexF64
end

mutable struct CoupledChannelCache
    problem::Any
    config_snapshot::NamedTuple
    locals::Vector{LocalPattern}
    temporal_entries::Vector{TemporalEntry}
    normal::SparseMatrixCSC{ComplexF64,Int}
    rhs::Vector{ComplexF64}
    global_indices::Vector{Int}
    offsets::Vector{Int}
    symbol_counts::Vector{Int}
    coupled_entries::Int
    expected_colptr::Vector{Int}
    expected_rowval::Vector{Int}
    expected_global_indices::Vector{Int}
    expected_offsets::Vector{Int}
    expected_symbol_counts::Vector{Int}
    expected_coupled_entries::Int
    seen::BitVector
    factor::Any
end

mutable struct SolveCache
    channel::Union{Nothing,CoupledChannelCache}
    counters::CacheCounters
    audit_records::Vector{NamedTuple}
    solve_claimed::Bool
    poisoned::Bool
end

SolveCache() = SolveCache(nothing, CacheCounters(), NamedTuple[], false, false)
audit_records(cache::SolveCache) = cache.audit_records

function cache_record(cache::SolveCache)
    c = cache.counters
    (; pattern_builds=c.pattern_builds,
       symbolic_analysis_attempts=c.symbolic_analysis_attempts,
       symbolic_analyses=c.symbolic_analyses,
       symbolic_analysis_successes=c.symbolic_analyses,
       numeric_factorization_attempts=c.numeric_factorization_attempts,
       numeric_factorizations=c.numeric_factorizations,
       numeric_factorization_successes=c.numeric_factorizations,
       linear_solve_attempts=c.linear_solve_attempts,
       linear_solves=c.linear_solves,
       linear_solve_successes=c.linear_solves,
       numeric_refills=c.numeric_refills,
       pattern_mismatches=c.pattern_mismatches,
       pattern_fallbacks=c.pattern_fallbacks,
       postbuild_triplet_rebuilds=c.postbuild_triplet_rebuilds,
       postbuild_sparse_rebuilds=c.postbuild_sparse_rebuilds,
       postbuild_findnz_calls=c.postbuild_findnz_calls,
       audit_assemblies=c.audit_assemblies,
       system_audits=length(cache.audit_records),
       system_audits_passed=all(record -> record.passed, cache.audit_records),
       cache_present=cache.channel !== nothing,
       solve_claimed=cache.solve_claimed,
       poisoned=cache.poisoned,
       pattern_intact=cache.channel === nothing || pattern_matches(cache))
end

@inline function _pointer_map(A::SparseMatrixCSC{ComplexF64,Int})
    pointers = Dict{Tuple{Int,Int},Int}()
    rows = rowvals(A)
    @inbounds for column in axes(A, 2)
        for pointer in nzrange(A, column)
            pointers[(rows[pointer], column)] = pointer
        end
    end
    pointers
end

@inline function _pointer(pointers, row::Int, column::Int)
    get(pointers, (row, column), 0) > 0 || error(
        "the frozen coupled-channel sparsity pattern lacks entry ($row, $column)")
    pointers[(row, column)]
end

function _config_snapshot(config::JT.TemporalConfig)
    jc = config.robust.jc
    (; expected_variance_weight=jc.expected_variance_weight,
       channel_anchor_weight=jc.channel_anchor_weight,
       channel_smoothness_weight=jc.channel_smoothness_weight,
       gain=copy(config.prior.gain), precision=copy(config.prior.precision))
end

function _same_channel_config(snapshot, config::JT.TemporalConfig)
    jc = config.robust.jc
    isequal(snapshot.expected_variance_weight, jc.expected_variance_weight) &&
        isequal(snapshot.channel_anchor_weight, jc.channel_anchor_weight) &&
        isequal(snapshot.channel_smoothness_weight, jc.channel_smoothness_weight) &&
        isequal(snapshot.gain, config.prior.gain) &&
        isequal(snapshot.precision, config.prior.precision)
end

function _local_pattern(problem, system, symbol::Int, offset::Int,
                        config::JT.TemporalConfig)
    local_problem = problem.locals[symbol]
    pointers = _pointer_map(system.normal)
    response_count = size(problem.C0, 1)
    N = size(problem.C0, 2)

    # Recreate ROBUST-001's static local-id assignment exactly.
    id = zeros(Int, response_count, N)
    global_indices = Int[]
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

    carriers = CarrierPattern[]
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
            push!(variance_ptrs, tone == 0 ? 0 : _pointer(pointers, local_id, local_id))
        end
        normal_ptrs = Matrix{Int}(undef, length(local_ids), length(local_ids))
        @inbounds for a in eachindex(local_ids), b in eachindex(local_ids)
            normal_ptrs[a, b] = _pointer(pointers, local_ids[a], local_ids[b])
        end
        push!(carriers, CarrierPattern(carrier, JC._row_index(N, symbol, carrier),
            local_ids, neighbors, normal_ptrs, variance_ptrs))
    end

    anchor_ptrs = [_pointer(pointers, local_id, local_id)
                   for local_id in eachindex(global_indices)]
    smooth = SmoothPattern[]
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
                push!(smooth, SmoothPattern(left_id, right_id,
                    _pointer(pointers, left_id, left_id),
                    _pointer(pointers, right_id, right_id),
                    _pointer(pointers, left_id, right_id),
                    _pointer(pointers, right_id, left_id), delta0))
            end
        end
    end
    normal = copy(system.normal)
    LocalPattern(symbol, offset, normal, global_indices, carriers,
        anchor_ptrs, smooth, Int[], falses(nnz(normal)), copy(normal.colptr),
        copy(rowvals(normal)), copy(global_indices))
end

function pattern_matches(channel::CoupledChannelCache)
    channel.normal.colptr == channel.expected_colptr &&
        rowvals(channel.normal) == channel.expected_rowval
end
pattern_matches(cache::SolveCache) = cache.channel === nothing || pattern_matches(cache.channel)

"""The current cached coupled system in TEMPORAL-001's named-tuple convention."""
function cached_system(channel::CoupledChannelCache)
    (; normal=channel.normal, rhs=channel.rhs,
       global_indices=channel.global_indices,
       variable_count=length(channel.global_indices), offsets=channel.offsets,
       symbol_counts=channel.symbol_counts, coupled_entries=channel.coupled_entries)
end
cached_system(cache::SolveCache) = cache.channel === nothing ? nothing : cached_system(cache.channel)

"""
Build the fixed CSC pattern and the first numeric factor in the frozen two-level
assembly order.  This is called once, at the first channel block of one solve.
"""
function build_channel_cache(problem, state::JC.State, w::AbstractVector{<:Real};
                             config::JT.TemporalConfig,
                             counters::CacheCounters=CacheCounters())
    JT.active_prior(config.prior) || error(
        "SPEED-S1 is registered only for the active coupled temporal prior")
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    S = length(problem.locals)
    systems = [JR.assemble_channel_system(problem, state, w, s, problem.locals[s];
                                           config=config.robust) for s in 1:S]
    offsets = zeros(Int, S + 1)
    for s in 1:S
        offsets[s + 1] = offsets[s] + systems[s].variable_count
    end
    variable_count = offsets[end]
    variable_count > 0 || error("SPEED-S1 requires a nonempty coupled channel system")

    locals = LocalPattern[_local_pattern(problem, systems[s], s, offsets[s], config)
                          for s in 1:S]
    rows = Int[]
    columns = Int[]
    values = ComplexF64[]
    rhs = zeros(ComplexF64, variable_count)
    global_indices = Int[]
    local_of = Dict{Int,Int}()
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
    coupled_entries = 0
    for s in 1:S-1
        p = config.prior.precision[s]
        p > 0 || continue
        a = config.prior.gain[s]
        for (i, j) in JT.coupled_indices(problem, s)
            row_i = get(local_of, i, 0)
            row_j = get(local_of, j, 0)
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
    global_pointers = _pointer_map(normal)
    temporal_entries = TemporalEntry[TemporalEntry(
        _pointer(global_pointers, row, column), value)
        for (row, column, value) in temporal_coordinates]
    for local_pattern in locals
        local_pattern.local_to_global_ptr = Vector{Int}(undef, nnz(local_pattern.normal))
        local_rows = rowvals(local_pattern.normal)
        @inbounds for column in axes(local_pattern.normal, 2)
            for pointer in nzrange(local_pattern.normal, column)
                local_pattern.local_to_global_ptr[pointer] = _pointer(global_pointers,
                    local_pattern.offset + local_rows[pointer], local_pattern.offset + column)
            end
        end
    end

    counters.pattern_builds += 1
    counters.symbolic_analysis_attempts += 1
    counters.numeric_factorization_attempts += 1
    factor = cholesky(Hermitian(normal); check=true)
    counters.symbolic_analyses += 1
    counters.numeric_factorizations += 1
    symbol_counts = [system.variable_count for system in systems]
    CoupledChannelCache(problem, _config_snapshot(config), locals,
        temporal_entries, normal, rhs, global_indices, offsets,
        symbol_counts, coupled_entries, copy(normal.colptr), copy(rowvals(normal)),
        copy(global_indices), copy(offsets), copy(symbol_counts), coupled_entries,
        falses(nnz(normal)), factor)
end

function _validate_cache!(channel::CoupledChannelCache, problem,
                          config::JT.TemporalConfig, counters::CacheCounters)
    local_metadata_valid = all(channel.locals) do local_pattern
        local_pattern.normal.colptr == local_pattern.expected_colptr &&
            rowvals(local_pattern.normal) == local_pattern.expected_rowval &&
            isequal(local_pattern.global_indices,
                local_pattern.expected_global_indices) &&
            length(local_pattern.local_to_global_ptr) == nnz(local_pattern.normal)
    end
    valid = problem === channel.problem &&
        _same_channel_config(channel.config_snapshot, config) &&
        length(nonzeros(channel.normal)) == length(channel.expected_rowval) &&
        pattern_matches(channel) && local_metadata_valid &&
        isequal(channel.global_indices, channel.expected_global_indices) &&
        isequal(channel.offsets, channel.expected_offsets) &&
        isequal(channel.symbol_counts, channel.expected_symbol_counts) &&
        isequal(channel.coupled_entries, channel.expected_coupled_entries)
    if !valid
        counters.pattern_mismatches += 1
        error("the coupled channel pattern or its frozen numeric configuration changed")
    end
    nothing
end

# `sparse(I,J,V)` assigns the first contribution to a coordinate and applies
# `+` only to later duplicates.  Starting every entry at +0 and using `+=`
# would differ for signed zero and is therefore not the frozen reduction.
@inline function _accumulate!(values::Vector{ComplexF64}, seen::BitVector,
                              pointer::Int, value::Number)
    converted = ComplexF64(value)
    if seen[pointer]
        values[pointer] += converted
    else
        values[pointer] = converted
        seen[pointer] = true
    end
    nothing
end

function _refill_local!(channel::CoupledChannelCache, local_pattern::LocalPattern,
                        problem, state::JC.State, w::AbstractVector{<:Real},
                        config::JT.TemporalConfig)
    values = nonzeros(local_pattern.normal)
    fill!(values, 0.0 + 0.0im)
    fill!(local_pattern.seen, false)
    offset = local_pattern.offset
    rhs = channel.rhs
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        rhs[offset + local_id] = 0.0 + 0.0im
    end

    local_problem = problem.locals[local_pattern.symbol]
    symbols = Core._joint_cz_symbols(local_problem, state.x)
    scale = 1.0 / problem.variances[local_pattern.symbol]
    expected_weight = config.robust.jc.expected_variance_weight
    for carrier in local_pattern.carrier_patterns
        weight = scale * w[carrier.row_index]
        @inbounds for a_index in eachindex(carrier.local_ids)
            left_id = carrier.local_ids[a_index]
            left_symbol = symbols[carrier.neighbors[a_index]]
            rhs[offset + left_id] += weight * conj(left_symbol) *
                problem.y[carrier.carrier, local_pattern.symbol]
            for b_index in eachindex(carrier.local_ids)
                _accumulate!(values, local_pattern.seen,
                    carrier.normal_ptrs[a_index, b_index],
                    weight * conj(left_symbol) * symbols[carrier.neighbors[b_index]])
            end
        end
        @inbounds for index in eachindex(carrier.local_ids)
            pointer = carrier.variance_ptrs[index]
            pointer == 0 && continue
            variance = Core._joint_cz_expected_qpsk_variance(
                symbols[carrier.neighbors[index]])
            _accumulate!(values, local_pattern.seen, pointer,
                weight * expected_weight * variance)
        end
    end

    anchor_weight = scale * config.robust.jc.channel_anchor_weight
    @inbounds for local_id in eachindex(local_pattern.global_indices)
        _accumulate!(values, local_pattern.seen,
            local_pattern.anchor_ptrs[local_id], anchor_weight)
        rhs[offset + local_id] += anchor_weight *
            problem.C0[local_pattern.global_indices[local_id]]
    end

    smooth_weight = scale * config.robust.jc.channel_smoothness_weight
    if smooth_weight > 0
        @inbounds for edge in local_pattern.smooth_patterns
            _accumulate!(values, local_pattern.seen,
                edge.left_diagonal_ptr, smooth_weight)
            _accumulate!(values, local_pattern.seen,
                edge.right_diagonal_ptr, smooth_weight)
            _accumulate!(values, local_pattern.seen,
                edge.left_right_ptr, -smooth_weight)
            _accumulate!(values, local_pattern.seen,
                edge.right_left_ptr, -smooth_weight)
            rhs[offset + edge.left_id] -= smooth_weight * edge.delta0
            rhs[offset + edge.right_id] += smooth_weight * edge.delta0
        end
    end
    all(local_pattern.seen) || error(
        "the frozen local channel pattern contains an unfilled numerical entry")
    nothing
end

"""Refill numeric values and RHS without rebuilding any sparse structure."""
function refill!(channel::CoupledChannelCache, problem, state::JC.State,
                 w::AbstractVector{<:Real}; config::JT.TemporalConfig,
                 counters::CacheCounters=CacheCounters())
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    _validate_cache!(channel, problem, config, counters)
    for local_pattern in channel.locals
        _refill_local!(channel, local_pattern, problem, state, w, config)
    end
    values = nonzeros(channel.normal)
    fill!(values, 0.0 + 0.0im)
    fill!(channel.seen, false)
    for local_pattern in channel.locals
        local_values = nonzeros(local_pattern.normal)
        @inbounds for pointer in eachindex(local_values)
            global_pointer = local_pattern.local_to_global_ptr[pointer]
            values[global_pointer] = local_values[pointer]
            channel.seen[global_pointer] = true
        end
    end
    @inbounds for entry in channel.temporal_entries
        _accumulate!(values, channel.seen, entry.pointer, entry.value)
    end
    all(channel.seen) || error(
        "the frozen coupled channel pattern contains an unfilled numerical entry")
    counters.numeric_refills += 1
    cached_system(channel)
end

function refill!(cache::SolveCache, problem, state::JC.State,
                 w::AbstractVector{<:Real}; config::JT.TemporalConfig)
    cache.poisoned && error(
        "the SPEED-S1 solve cache is poisoned after a failed factorization or solve")
    cache.channel === nothing && error("the solve cache has not built a channel pattern")
    refill!(cache.channel, problem, state, w; config, counters=cache.counters)
end

# ------------------------------------------------------------ channel update

function channel_update!(problem, state::JC.State, w::AbstractVector{<:Real},
                         cache::SolveCache; config::JT.TemporalConfig,
                         kkt_tolerance::Real=1e-10)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch(
        "weights differ from the observations"))
    JT.active_prior(config.prior) || error(
        "SPEED-S1 is registered only for the active coupled temporal prior")
    cache.poisoned && error(
        "the SPEED-S1 solve cache is poisoned after a failed factorization or solve")

    try
        channel = cache.channel
        if channel === nothing
            channel = build_channel_cache(problem, state, w; config,
                counters=cache.counters)
            cache.channel = channel
        else
            system = refill!(channel, problem, state, w; config,
                counters=cache.counters)
            cache.counters.numeric_factorization_attempts += 1
            cholesky!(channel.factor, Hermitian(system.normal); check=true)
            cache.counters.numeric_factorizations += 1
        end
        system = cached_system(channel)
        cache.counters.linear_solve_attempts += 1
        solution = channel.factor \ system.rhs
        cache.counters.linear_solves += 1
        residual = Hermitian(system.normal) * solution - system.rhs
        blocks = JT.block_residuals(system, residual)
        @inbounds for (local_id, global_index) in enumerate(system.global_indices)
            state.C[global_index] = solution[local_id]
        end
        return (; solved_variables=system.variable_count,
           maximum_absolute_kkt=blocks.maximum_absolute_kkt,
           maximum_relative_kkt=blocks.maximum_relative_kkt,
           system_relative_kkt=blocks.system_relative_kkt,
           kkt_tolerance=Float64(kkt_tolerance),
           stationarity_passed=blocks.maximum_relative_kkt <= kkt_tolerance,
           symbol_kkt=blocks.symbol_kkt,
           solver=:sparse_cholesky_weighted_normal_equations_coupled,
           conditional_exact=true, coupled=true,
           coupled_entries=system.coupled_entries)
    catch
        # A failed `cholesky`, `cholesky!`, or triangular solve may leave the
        # retained numeric factor in an unspecified state.  No retry or silent
        # rebuild is permitted under the registered implementation.
        cache.poisoned = true
        rethrow()
    end
end

"""
Compare the cached assembly with the frozen implementation on the candidate's
own pre-channel state.  This intentionally performs the expensive duplicate
assembly and fresh factor only in equivalence stages; timed calls leave it off.
"""
function _record_system_audit!(cache::SolveCache, reference)
    candidate = cached_system(cache)
    candidate === nothing && error("a system audit requires a built cache")
    reference_factor = cholesky(Hermitian(reference.normal); check=true)
    dimensions_equal = size(candidate.normal) == size(reference.normal) &&
        candidate.variable_count == reference.variable_count
    colptr_equal = candidate.normal.colptr == reference.normal.colptr
    rowval_equal = rowvals(candidate.normal) == rowvals(reference.normal)
    nzval_bitwise_equal = isequal(nonzeros(candidate.normal), nonzeros(reference.normal))
    rhs_bitwise_equal = isequal(candidate.rhs, reference.rhs)
    global_indices_equal = candidate.global_indices == reference.global_indices
    offsets_equal = candidate.offsets == reference.offsets
    symbol_counts_equal = candidate.symbol_counts == reference.symbol_counts
    coupled_entries_equal = candidate.coupled_entries == reference.coupled_entries
    permutation_equal = cache.channel.factor.p == reference_factor.p
    finite = all(isfinite, nonzeros(candidate.normal)) && all(isfinite, candidate.rhs) &&
        all(isfinite, nonzeros(reference.normal)) && all(isfinite, reference.rhs)
    passed = dimensions_equal && colptr_equal && rowval_equal &&
        nzval_bitwise_equal && rhs_bitwise_equal && global_indices_equal &&
        offsets_equal && symbol_counts_equal && coupled_entries_equal &&
        permutation_equal && finite
    record = (; update=length(cache.audit_records) + 1, dimensions_equal,
        colptr_equal, rowval_equal, nzval_bitwise_equal, rhs_bitwise_equal,
        global_indices_equal, offsets_equal, symbol_counts_equal,
        coupled_entries_equal, permutation_equal, finite, passed)
    push!(cache.audit_records, record)
    cache.counters.audit_assemblies += 1
    record
end

# --------------------------------------------------------------- one update

"""The frozen receiver update with only its coupled channel call redirected."""
function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               config::JT.TemporalConfig, channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               audit_systems::Bool=false)
    attempt = state.steps + 1
    bit_weights = JR.weights(problem, state, config.robust)
    bit = RX.majorized_bit_block!(problem, state, plan, bit_weights.w; config)
    bit_monotonicity = RX._nonincrease(bit.before, bit.after, nonincrease_tolerance)
    surrogate_monotonicity = RX._nonincrease(bit.surrogate_before,
        bit.surrogate_after, nonincrease_tolerance)
    bit_trace = (; attempt, completed=false, completed_update=nothing,
        stopped_after=:bit_block, channel_ran=false, consensus_ran=false,
        before_b=bit.before, after_b=bit.after,
        bit_surrogate_before=bit.surrogate_before,
        bit_surrogate_after=bit.surrogate_after,
        bit_surrogate_change=bit.surrogate_change,
        bit_surrogate_monotonicity_passed=surrogate_monotonicity.passed,
        bit_monotonicity_tolerance=bit_monotonicity.tolerance,
        bit_monotonicity_passed=bit_monotonicity.passed,
        bit_objective_change=bit_monotonicity.change,
        bit_majorization_gap=bit.majorization_gap,
        bit_curvature_max=bit.curvature_max,
        bit_curvature_mean=bit.curvature_mean,
        bit_curvature_zeroed=bit.curvature_zeroed,
        bit_changed_coordinates=bit.changed_coordinates,
        bit_clipped_coordinates=bit.clipped_coordinates,
        bit_weight_mean=bit_weights.weight_mean,
        bit_weight_min=bit_weights.weight_min,
        bit_weights_below_half=bit_weights.weights_below_half)
    bit_ok = bit_monotonicity.passed && surrogate_monotonicity.passed
    if !bit_ok
        return merge(bit_trace, (; numerical_status=:failed,
            numerical_reason=!bit_monotonicity.finite ? :bit_objective_nonfinite :
                !surrogate_monotonicity.passed ? :bit_surrogate_increase :
                :bit_objective_increase))
    end

    channel_weights = JR.weights(problem, state, config.robust)
    before_C = bit.after
    audit_reference = audit_systems ?
        JT.coupled_system(problem, state, channel_weights.w; config) : nothing
    channel = channel_update!(problem, state, channel_weights.w, cache; config,
        kkt_tolerance=channel_kkt_tolerance)
    audit_systems && _record_system_audit!(cache, audit_reference)
    after_C = JT.objective(problem, state, plan; config).loss
    channel_monotonicity = RX._nonincrease(before_C, after_C, nonincrease_tolerance)
    channel_trace = (; channel_ran=true, before_C, after_C,
        channel_monotonicity_tolerance=channel_monotonicity.tolerance,
        channel_monotonicity_passed=channel_monotonicity.passed,
        channel_objective_change=channel_monotonicity.change,
        channel_weight_mean=channel_weights.weight_mean,
        channel_weight_min=channel_weights.weight_min,
        channel_weights_below_half=channel_weights.weights_below_half,
        channel...)
    if !channel.stationarity_passed || !channel_monotonicity.passed
        return merge(bit_trace, channel_trace, (; stopped_after=:channel_block,
            numerical_status=:failed,
            numerical_reason=JC._channel_failure_reason(channel, channel_monotonicity)))
    end

    consensus = JC.consensus_update!(problem, state, plan; config=config.robust.jc)
    state.steps += 1
    after_update_evaluation = JT.objective(problem, state, plan; config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed, numerical_reason=:complete_update_passed),
        consensus)
end

step!(problem, state::JC.State, cache::SolveCache;
      plan::JC.Plan=JC.prepare(problem), kwargs...) =
    step!(problem, state, plan, cache; kwargs...)

# --------------------------------------------------------------- full solve

"""The frozen bounded receiver with one fresh SPEED-S1 cache per invocation."""
function solve(problem, initial_C, initial_b; plan::JC.Plan=JC.prepare(problem),
               config::JT.TemporalConfig, iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true, cache::SolveCache=SolveCache(),
               audit_systems::Bool=false)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    !cache.solve_claimed && !cache.poisoned && cache.channel === nothing &&
        cache_record(cache).pattern_builds == 0 ||
        throw(ArgumentError("a receiver solve requires a fresh empty SPEED-S1 cache"))
    # Claim before state construction or the first update.  A failed first
    # update must not turn this cache back into an apparently fresh cache.
    cache.solve_claimed = true
    state = JC.initialize(problem, initial_C, initial_b; plan)
    traces = NamedTuple[]
    hard_word_history = BitVector[]
    accepted = false
    first_accepted_iteration = nothing
    first_valid_iteration = nothing
    acceptance_checks = 0
    numerical_status = :passed
    numerical_reason = :all_completed_updates_passed
    numerical_failure_update = nothing
    termination_reason = :iteration_budget_exhausted
    exception = nothing
    for iteration in 1:Int(iterations)
        update = try
            step!(problem, state, plan, cache; config, channel_kkt_tolerance,
                nonincrease_tolerance, audit_systems)
        catch err
            record = RX._exception_record(state.steps + 1, err)
            exception = record.exception
            record
        end
        push!(traces, update)
        if !update.completed
            numerical_status = :failed
            numerical_reason = update.numerical_reason
            numerical_failure_update = iteration
            termination_reason = :numerical_failure
            accepted = false
            break
        end
        word = JC.hard_word(problem, state)
        push!(hard_word_history, copy(word))
        valid = JC.syndrome_weight(plan, word) == 0 &&
            all(word[problem.fixed] .== problem.fixed_bits[problem.fixed])
        if valid
            first_valid_iteration === nothing && (first_valid_iteration = iteration)
            acceptance_checks += 1
            accepted = try
                Bool(accept_word(word))
            catch err
                exception = first(sprint(showerror, err), 4000)
                numerical_status = :failed
                numerical_reason = :acceptance_exception
                numerical_failure_update = iteration
                termination_reason = :numerical_failure
                false
            end
            numerical_status == :failed && break
        else
            accepted = false
        end
        if accepted
            first_accepted_iteration = iteration
            if early_stop_on_accepted
                termination_reason = :crc_accepted
                break
            end
        end
    end
    word = JC.hard_word(problem, state)
    syndrome = JC.syndrome_weight(plan, word)
    known_bits_valid = all(word[problem.fixed] .== problem.fixed_bits[problem.fixed])
    last_consensus = nothing
    for update in Iterators.reverse(traces)
        if update.consensus_ran
            last_consensus = update
            break
        end
    end
    available = last_consensus !== nothing
    trace = (; algorithm=:majorized_jacobi_b_coupled_exact_C_parity_admm_pseudo_huber_temporal_prior,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        bit_block=:gershgorin_majorized_closed_form_jacobi,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true, parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=JT.active_prior(config.prior) ?
            :sparse_cholesky_weighted_normal_equations_coupled :
            :sparse_cholesky_weighted_normal_equations,
        conditional_channel_minimization=true,
        data_fit=:pseudo_huber_of_expected_residual_energy,
        half_quadratic_weights=:one_per_observation_recomputed_before_each_block,
        channel_prior=:cross_symbol_innovation_on_C,
        prior_gain=copy(config.prior.gain), prior_precision=copy(config.prior.precision),
        delta=config.robust.delta,
        expected_variance_weight=config.robust.jc.expected_variance_weight,
        channel_anchor_weight=config.robust.jc.channel_anchor_weight,
        channel_smoothness_weight=config.robust.jc.channel_smoothness_weight,
        beta=config.robust.jc.beta, rho=config.robust.jc.rho,
        channel_kkt_tolerance=Float64(channel_kkt_tolerance),
        nonincrease_relative_tolerance=Float64(nonincrease_tolerance),
        crc_role=:post_update_acceptance_only,
        acceptance_checks, first_valid_iteration,
        final_consensus_available=available,
        final_consensus_update=available ? last_consensus.completed_update : nothing,
        final_primal_rms=available ? last_consensus.primal_rms : nothing,
        final_dual_rms=available ? last_consensus.dual_rms : nothing,
        final_integrality_rms=available ? last_consensus.integrality_rms : nothing,
        final_integrality_max=available ? last_consensus.integrality_max : nothing,
        final_maximum_abs_b_minus_z=available ? last_consensus.maximum_abs_b_minus_z : nothing,
        numerical_status, numerical_reason, numerical_failure_update, termination_reason,
        exception,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status,
       numerical_reason, numerical_failure_update, termination_reason, trace,
       hard_word_history, cache_counters=cache_record(cache))
end

end # module
