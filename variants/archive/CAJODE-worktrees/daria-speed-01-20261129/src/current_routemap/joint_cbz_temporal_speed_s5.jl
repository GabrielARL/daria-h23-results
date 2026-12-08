module JointCBZTemporalSpeedS5

# R3-PARITY-ADMM-TEMPORAL-SPEED-S5-001
#
# SPEED-S5 changes only storage ownership in SPEED-S2's bit block.  The first
# update is assembled by Julia's `sparse(I,J,V)` and `dropzeros!` path.  Its
# full pre-drop CSC topology and the original triplet contribution order are
# then frozen.  Later updates refill those contributions in the same order and
# compact exact zeros into one reusable CSC matrix.  Every topology mismatch
# poisons the solve-local cache; there is no rebuild or fallback path.

using LinearAlgebra
using SparseArrays
using Statistics

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS2)
    const S2 = getfield(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS2)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s2.jl"))
    const S2 = JointCBZTemporalSpeedS2
end

const S1 = S2.S1
const RX = S2.RX
const JT = S2.JT
const JR = S2.JR
const JC = S2.JC
const Core = S2.Core
const Parity = S2.Parity

export RX, JT, JR, JC, BitCSCPlan, BitWorkspaceCache, SolveCache,
       cache_record, workspace_record, build_channel_cache, cached_system,
       refill!, pattern_matches, audit_records, bit_workspace!, majorizer!,
       channel_update!, step!, solve

const build_channel_cache = S1.build_channel_cache
const refill! = S1.refill!
const majorizer! = S2.majorizer!

"""Frozen contribution order plus reusable full and compact CSC storage."""
mutable struct BitCSCPlan
    nrows::Int
    ncols::Int
    expected_rows::Vector{Int}
    expected_columns::Vector{Int}
    triplet_to_full_slot::Vector{Int}
    first_contribution::BitVector
    last_contribution::BitVector
    full_colptr::Vector{Int}
    full_rowval::Vector{Int}
    full_values::Vector{Float64}
    full_to_compact::Vector{Int}
    slot_epoch::Vector{Int}
    K::SparseMatrixCSC{Float64,Int}
    cursor::Int
    zero_pattern_changed::Bool
    topology_fingerprint::UInt64
    built::Bool
    poisoned::Bool
    pattern_builds::Int
    numeric_refills::Int
    compactions::Int
    stable_fast_refills::Int
    zero_pattern_rebuilds::Int
    topology_checks::Int
    poison_events::Int
    fallbacks::Int
end

function BitCSCPlan(nrows::Integer, ncols::Integer)
    nrows >= 0 && ncols >= 0 || throw(ArgumentError(
        "CSC dimensions must be nonnegative"))
    rows = Int(nrows)
    columns = Int(ncols)
    BitCSCPlan(rows, columns, Int[], Int[], Int[], BitVector(), BitVector(),
        Int[], Int[], Float64[], Int[], Int[],
        spzeros(Float64, rows, columns), 0, false, zero(UInt64), false, false,
        0, 0, 0, 0, 0, 0, 0, 0)
end

@noinline function _poison!(plan::BitCSCPlan, message::AbstractString)
    if !plan.poisoned
        plan.poisoned = true
        plan.poison_events += 1
    end
    error(message)
end

@inline function _mix_fingerprint(value::UInt64, item::Int)
    xor(value, UInt64(reinterpret(UInt, item))) *
        UInt64(0x00000100000001b3)
end

function _topology_fingerprint(plan::BitCSCPlan)
    value = UInt64(0xcbf29ce484222325)
    value = _mix_fingerprint(value, plan.nrows)
    value = _mix_fingerprint(value, plan.ncols)
    for item in plan.expected_rows
        value = _mix_fingerprint(value, item)
    end
    for item in plan.expected_columns
        value = _mix_fingerprint(value, item)
    end
    for item in plan.triplet_to_full_slot
        value = _mix_fingerprint(value, item)
    end
    for item in plan.first_contribution
        value = _mix_fingerprint(value, item ? 1 : 0)
    end
    for item in plan.last_contribution
        value = _mix_fingerprint(value, item ? 1 : 0)
    end
    for item in plan.full_colptr
        value = _mix_fingerprint(value, item)
    end
    for item in plan.full_rowval
        value = _mix_fingerprint(value, item)
    end
    value
end

@inline function _find_full_slot(colptr::Vector{Int}, rowval::Vector{Int},
                                 row::Int, column::Int)
    low = colptr[column]
    high = colptr[column + 1] - 1
    while low <= high
        middle = (low + high) >>> 1
        candidate = rowval[middle]
        candidate < row && (low = middle + 1; continue)
        candidate > row && (high = middle - 1; continue)
        return middle
    end
    0
end

function _compact_pattern_matches(plan::BitCSCPlan)
    K = plan.K
    size(K, 1) == plan.nrows && size(K, 2) == plan.ncols || return false
    length(K.colptr) == plan.ncols + 1 || return false
    length(K.rowval) == length(K.nzval) || return false
    length(plan.full_colptr) == plan.ncols + 1 || return false
    length(plan.full_rowval) == length(plan.full_values) || return false
    maximum_nnz = length(plan.full_rowval)
    length(plan.full_to_compact) == maximum_nnz || return false
    plan.full_colptr[1] == 1 &&
        plan.full_colptr[end] == maximum_nnz + 1 || return false
    cursor = 1
    for column in 1:plan.ncols
        K.colptr[column] == cursor || return false
        first_slot = plan.full_colptr[column]
        after_slot = plan.full_colptr[column + 1]
        1 <= first_slot <= after_slot <= maximum_nnz + 1 || return false
        @inbounds for slot in first_slot:(after_slot - 1)
            value = plan.full_values[slot]
            if iszero(value)
                plan.full_to_compact[slot] == 0 || return false
                continue
            end
            cursor <= length(K.rowval) || return false
            plan.full_to_compact[slot] == cursor || return false
            K.rowval[cursor] == plan.full_rowval[slot] || return false
            isequal(K.nzval[cursor], value) || return false
            cursor += 1
        end
    end
    K.colptr[end] == cursor && length(K.rowval) == cursor - 1
end

"""Expensive whole-cache audit for build gates and explicit diagnostics."""
function _audit_csc!(plan::BitCSCPlan)
    plan.poisoned && error("the SPEED-S5 CSC cache is poisoned")
    plan.built || _poison!(plan,
        "the SPEED-S5 CSC topology has not been built")
    _topology_fingerprint(plan) == plan.topology_fingerprint || _poison!(plan,
        "the SPEED-S5 frozen CSC topology changed")
    _compact_pattern_matches(plan) || _poison!(plan,
        "the SPEED-S5 compact CSC differs from its full numeric buffer")
    true
end

function _build_csc!(plan::BitCSCPlan, rows::Vector{Int}, columns::Vector{Int},
                     values::Vector{Float64})
    plan.poisoned && error("the SPEED-S5 CSC cache is poisoned")
    plan.built && _poison!(plan,
        "the SPEED-S5 CSC topology may be built only once")
    length(rows) == length(columns) == length(values) || _poison!(plan,
        "the SPEED-S5 triplet arrays differ in length")
    @inbounds for index in eachindex(values)
        row = rows[index]
        column = columns[index]
        1 <= row <= plan.nrows && 1 <= column <= plan.ncols || _poison!(plan,
            "the SPEED-S5 triplet coordinate is outside the bit matrix")
        isfinite(values[index]) || _poison!(plan,
            "the SPEED-S5 triplet stream contains a nonfinite value")
    end

    full = sparse(rows, columns, values, plan.nrows, plan.ncols)
    full_colptr = copy(full.colptr)
    full_rowval = copy(full.rowval)
    full_values = copy(full.nzval)
    @inbounds for value in full_values
        isfinite(value) || _poison!(plan,
            "the SPEED-S5 duplicate accumulation became nonfinite")
    end

    expected_rows = copy(rows)
    expected_columns = copy(columns)
    triplet_to_full_slot = Vector{Int}(undef, length(rows))
    first_contribution = falses(length(rows))
    last_contribution = falses(length(rows))
    slot_seen = falses(length(full_rowval))
    last_index = zeros(Int, length(full_rowval))
    accumulated = Vector{Float64}(undef, length(full_rowval))
    @inbounds for index in eachindex(rows)
        slot = _find_full_slot(
            full_colptr, full_rowval, rows[index], columns[index])
        slot > 0 || _poison!(plan,
            "the SPEED-S5 triplet is absent from Julia's full CSC topology")
        triplet_to_full_slot[index] = slot
        last_index[slot] = index
        if !slot_seen[slot]
            first_contribution[index] = true
            slot_seen[slot] = true
            accumulated[slot] = values[index]
        else
            accumulated[slot] += values[index]
            isfinite(accumulated[slot]) || _poison!(plan,
                "the SPEED-S5 ordered duplicate accumulation became nonfinite")
        end
    end
    @inbounds for slot in eachindex(slot_seen)
        slot_seen[slot] || _poison!(plan,
            "the SPEED-S5 full CSC contains an unvisited coordinate")
        isequal(accumulated[slot], full_values[slot]) || _poison!(plan,
            "the SPEED-S5 contribution order differs from Julia sparse")
        last_contribution[last_index[slot]] = true
    end

    plan.expected_rows = expected_rows
    plan.expected_columns = expected_columns
    plan.triplet_to_full_slot = triplet_to_full_slot
    plan.first_contribution = first_contribution
    plan.last_contribution = last_contribution
    plan.full_colptr = full_colptr
    plan.full_rowval = full_rowval
    plan.full_values = full_values
    plan.full_to_compact = zeros(Int, length(full_rowval))
    plan.slot_epoch = zeros(Int, length(full_rowval))
    dropzeros!(full)
    sizehint!(full.rowval, length(full_rowval))
    sizehint!(full.nzval, length(full_rowval))
    plan.K = full
    compact_index = 1
    @inbounds for slot in eachindex(plan.full_values)
        if !iszero(plan.full_values[slot])
            plan.full_to_compact[slot] = compact_index
            compact_index += 1
        end
    end
    compact_index == nnz(full) + 1 || _poison!(plan,
        "the SPEED-S5 initial full-to-compact map differs from dropzeros!")
    plan.cursor = length(rows)
    plan.built = true
    plan.pattern_builds = 1
    plan.compactions = 1
    plan.topology_checks = 1
    plan.topology_fingerprint = _topology_fingerprint(plan)
    _audit_csc!(plan)
    plan.K
end

function _validate_refill_dimensions!(plan::BitCSCPlan)
    plan.poisoned && error("the SPEED-S5 CSC cache is poisoned")
    plan.built || _poison!(plan,
        "the SPEED-S5 CSC topology has not been built")
    triplet_count = length(plan.expected_rows)
    length(plan.expected_columns) == triplet_count &&
        length(plan.triplet_to_full_slot) == triplet_count &&
        length(plan.first_contribution) == triplet_count &&
        length(plan.last_contribution) == triplet_count || _poison!(plan,
        "the SPEED-S5 frozen triplet topology dimensions changed")
    maximum_nnz = length(plan.full_rowval)
    length(plan.full_values) == maximum_nnz &&
        length(plan.full_to_compact) == maximum_nnz &&
        length(plan.slot_epoch) == maximum_nnz || _poison!(plan,
        "the SPEED-S5 full CSC numeric dimensions changed")
    length(plan.full_colptr) == plan.ncols + 1 &&
        plan.full_colptr[1] == 1 &&
        plan.full_colptr[end] == maximum_nnz + 1 || _poison!(plan,
        "the SPEED-S5 full CSC column dimensions changed")
    size(plan.K, 1) == plan.nrows && size(plan.K, 2) == plan.ncols &&
        length(plan.K.colptr) == plan.ncols + 1 &&
        length(plan.K.rowval) == length(plan.K.nzval) || _poison!(plan,
        "the SPEED-S5 reusable compact CSC dimensions changed")
    plan.numeric_refills < typemax(Int) || _poison!(plan,
        "the SPEED-S5 refill epoch is exhausted")
    nothing
end

function _begin_numeric_refill!(plan::BitCSCPlan)
    _validate_refill_dimensions!(plan)
    plan.cursor = 0
    plan.zero_pattern_changed = false
    nothing
end

function _begin_refill!(plan::BitCSCPlan)
    _audit_csc!(plan)
    _begin_numeric_refill!(plan)
end

const _begin_trusted_refill! = _begin_numeric_refill!

@inline function _accumulate_refill!(plan::BitCSCPlan, index::Int,
                                     value::Float64)
    slot = @inbounds plan.triplet_to_full_slot[index]
    if @inbounds plan.first_contribution[index]
        @inbounds plan.full_values[slot] = value
    else
        @inbounds plan.full_values[slot] += value
    end
    if @inbounds plan.last_contribution[index]
        accumulated = @inbounds plan.full_values[slot]
        isfinite(accumulated) || _poison!(plan,
            "the SPEED-S5 ordered duplicate accumulation became nonfinite")
        compact_index = @inbounds plan.full_to_compact[slot]
        is_nonzero = !iszero(accumulated)
        if is_nonzero == (compact_index != 0)
            is_nonzero && (@inbounds plan.K.nzval[compact_index] = accumulated)
        else
            plan.zero_pattern_changed = true
        end
    end
    plan.cursor = index
    nothing
end

@inline function _emit_refill!(plan::BitCSCPlan, row::Int, column::Int,
                               value::Float64)
    index = plan.cursor + 1
    index <= length(plan.expected_rows) || _poison!(plan,
        "the SPEED-S5 triplet stream is longer than the frozen stream")
    plan.expected_rows[index] == row &&
        plan.expected_columns[index] == column || _poison!(plan,
        "the SPEED-S5 triplet coordinate order changed")
    1 <= row <= plan.nrows && 1 <= column <= plan.ncols || _poison!(plan,
        "the SPEED-S5 refill coordinate is outside the bit matrix")
    isfinite(value) || _poison!(plan,
        "the SPEED-S5 triplet refill contains a nonfinite value")
    slot = plan.triplet_to_full_slot[index]
    1 <= slot <= length(plan.full_rowval) || _poison!(plan,
        "the SPEED-S5 triplet-to-CSC slot is outside the full topology")
    first_slot = plan.full_colptr[column]
    after_slot = plan.full_colptr[column + 1]
    1 <= first_slot <= slot < after_slot <= length(plan.full_rowval) + 1 ||
        _poison!(plan,
            "the SPEED-S5 mapped slot is outside its frozen CSC column")
    plan.full_rowval[slot] == row || _poison!(plan,
        "the SPEED-S5 mapped slot row differs from the frozen coordinate")
    epoch = plan.numeric_refills + 1
    if plan.first_contribution[index]
        plan.slot_epoch[slot] != epoch || _poison!(plan,
            "the SPEED-S5 first-contribution map changed")
        plan.slot_epoch[slot] = epoch
    else
        plan.slot_epoch[slot] == epoch || _poison!(plan,
            "the SPEED-S5 duplicate contribution arrived before its first value")
    end
    _accumulate_refill!(plan, index, value)
end

@inline function _emit_trusted_refill!(plan::BitCSCPlan, value::Float64)
    index = plan.cursor + 1
    index <= length(plan.expected_rows) || _poison!(plan,
        "the SPEED-S5 trusted triplet stream is longer than the frozen stream")
    _accumulate_refill!(plan, index, value)
end

function _compact_refill!(plan::BitCSCPlan)
    maximum_nnz = length(plan.full_rowval)
    resize!(plan.K.rowval, maximum_nnz)
    resize!(plan.K.nzval, maximum_nnz)
    fill!(plan.full_to_compact, 0)
    write_index = 1
    plan.K.colptr[1] = 1
    for column in 1:plan.ncols
        first_slot = plan.full_colptr[column]
        after_slot = plan.full_colptr[column + 1]
        1 <= first_slot <= after_slot <= maximum_nnz + 1 || _poison!(plan,
            "the SPEED-S5 full CSC column boundary changed")
        @inbounds for slot in first_slot:(after_slot - 1)
            value = plan.full_values[slot]
            iszero(value) && continue
            plan.full_to_compact[slot] = write_index
            plan.K.rowval[write_index] = plan.full_rowval[slot]
            plan.K.nzval[write_index] = value
            write_index += 1
        end
        plan.K.colptr[column + 1] = write_index
    end
    resize!(plan.K.rowval, write_index - 1)
    resize!(plan.K.nzval, write_index - 1)
    plan.compactions += 1
    plan.K
end

function _finish_refill!(plan::BitCSCPlan)
    plan.cursor == length(plan.expected_rows) || _poison!(plan,
        "the SPEED-S5 triplet stream is shorter than the frozen stream")
    K = if plan.zero_pattern_changed
        plan.zero_pattern_rebuilds += 1
        _compact_refill!(plan)
    else
        plan.stable_fast_refills += 1
        plan.K
    end
    plan.numeric_refills += 1
    plan.topology_checks += 1
    K
end

"""Internal test/audit entry point for an already-frozen triplet stream."""
function _refill_csc!(plan::BitCSCPlan, rows::Vector{Int}, columns::Vector{Int},
                      values::Vector{Float64})
    length(rows) == length(columns) == length(values) || _poison!(plan,
        "the SPEED-S5 refill triplet arrays differ in length")
    _begin_refill!(plan)
    @inbounds for index in eachindex(rows)
        _emit_refill!(plan, rows[index], columns[index], values[index])
    end
    K = _finish_refill!(plan)
    _audit_csc!(plan)
    K
end

struct LocalTopologySeal
    active::Vector{Int}
    active_axes::Tuple
    neighbor_idx::Matrix{Int}
    neighbor_axes::Tuple
    symbol_slots::Vector{Int}
    symbol_slot_axes::Tuple
    bit_indices::Matrix{Int}
    bit_index_axes::Tuple
    data_idx::Vector{Int}
    data_axes::Tuple
    inner_mask::BitVector
    inner_mask_axes::Tuple
    inner_bits::BitVector
    inner_bit_axes::Tuple
    fixed_symbol_axes::Tuple
end

function LocalTopologySeal(local_problem)
    LocalTopologySeal(Vector{Int}(local_problem.active),
        axes(local_problem.active), Matrix{Int}(local_problem.neighbor_idx),
        axes(local_problem.neighbor_idx),
        Vector{Int}(local_problem.symbol_slots),
        axes(local_problem.symbol_slots),
        Matrix{Int}(local_problem.bit_indices),
        axes(local_problem.bit_indices), Vector{Int}(local_problem.data_idx),
        axes(local_problem.data_idx), BitVector(local_problem.inner_mask),
        axes(local_problem.inner_mask), BitVector(local_problem.inner_bits),
        axes(local_problem.inner_bits), axes(local_problem.fixed_symbols))
end

struct ProblemTopologySeal
    nbits::Int
    fixed::BitVector
    fixed_axes::Tuple
    fixed_bits::BitVector
    fixed_bit_axes::Tuple
    y_axes::Tuple
    C0_axes::Tuple
    variance_axes::Tuple
    local_axes::Tuple
    locals::Vector{LocalTopologySeal}
end

function ProblemTopologySeal(problem)
    ProblemTopologySeal(problem.nbits, BitVector(problem.fixed),
        axes(problem.fixed), BitVector(problem.fixed_bits),
        axes(problem.fixed_bits), axes(problem.y), axes(problem.C0),
        axes(problem.variances), axes(problem.locals),
        LocalTopologySeal[LocalTopologySeal(local_problem)
                          for local_problem in problem.locals])
end

@inline function _same_topology_values(snapshot, current, sealed_axes)
    axes(current) == sealed_axes && length(snapshot) == length(current) ||
        return false
    @inbounds for index in 1:length(snapshot)
        snapshot[index] == current[index] || return false
    end
    true
end

function _validate_problem_topology!(cache, problem, state::JC.State)
    seal = cache.topology
    problem.nbits == seal.nbits && axes(problem.y) == seal.y_axes &&
        axes(problem.C0) == seal.C0_axes &&
        axes(problem.variances) == seal.variance_axes &&
        axes(problem.locals) == seal.local_axes &&
        axes(state.C) == seal.C0_axes &&
        axes(state.x) == seal.fixed_axes || _poison!(cache.csc,
        "the SPEED-S5 problem or state axes changed during a solve")
    _same_topology_values(seal.fixed, problem.fixed, seal.fixed_axes) ||
        _poison!(cache.csc,
            "the SPEED-S5 fixed-bit mask changed during a solve")
    _same_topology_values(
        seal.fixed_bits, problem.fixed_bits, seal.fixed_bit_axes) ||
        _poison!(cache.csc,
            "the SPEED-S5 fixed-bit values changed during a solve")
    length(seal.locals) == length(problem.locals) || _poison!(cache.csc,
        "the SPEED-S5 local problem count changed during a solve")
    @inbounds for symbol in eachindex(seal.locals, problem.locals)
        frozen = seal.locals[symbol]
        current = problem.locals[symbol]
        _same_topology_values(
            frozen.active, current.active, frozen.active_axes) ||
            _poison!(cache.csc,
                "the SPEED-S5 active-carrier topology changed")
        _same_topology_values(frozen.neighbor_idx, current.neighbor_idx,
            frozen.neighbor_axes) || _poison!(cache.csc,
                "the SPEED-S5 channel-neighbor topology changed")
        _same_topology_values(frozen.symbol_slots, current.symbol_slots,
            frozen.symbol_slot_axes) || _poison!(cache.csc,
                "the SPEED-S5 carrier-to-symbol topology changed")
        _same_topology_values(frozen.bit_indices, current.bit_indices,
            frozen.bit_index_axes) || _poison!(cache.csc,
                "the SPEED-S5 symbol-to-bit topology changed")
        _same_topology_values(frozen.data_idx, current.data_idx,
            frozen.data_axes) || _poison!(cache.csc,
                "the SPEED-S5 data-carrier topology changed")
        _same_topology_values(frozen.inner_mask, current.inner_mask,
            frozen.inner_mask_axes) || _poison!(cache.csc,
                "the SPEED-S5 inner fixed-bit mask changed")
        _same_topology_values(frozen.inner_bits, current.inner_bits,
            frozen.inner_bit_axes) || _poison!(cache.csc,
                "the SPEED-S5 inner fixed-bit values changed")
        axes(current.fixed_symbols) == frozen.fixed_symbol_axes || _poison!(
            cache.csc, "the SPEED-S5 symbol workspace axes changed")
    end
    nothing
end

mutable struct BitWorkspaceCache
    base::S2.BitWorkspaceCache
    csc::BitCSCPlan
    topology::ProblemTopologySeal
    frozen_row_bits::Vector{Vector{Int}}
    row_pattern_built::Bool
end

function BitWorkspaceCache(problem)
    base = S2.BitWorkspaceCache(problem)
    BitWorkspaceCache(base, BitCSCPlan(problem.nbits, problem.nbits),
        ProblemTopologySeal(problem),
        [Int[] for _ in base.row_bits], false)
end

mutable struct SolveCache
    channel::S1.SolveCache
    bit::Union{Nothing,BitWorkspaceCache}
    solve_claimed::Bool
end

SolveCache() = SolveCache(S1.SolveCache(), nothing, false)

cache_record(cache::SolveCache) = S1.cache_record(cache.channel)
cached_system(cache::SolveCache) = S1.cached_system(cache.channel)
pattern_matches(cache::SolveCache) = S1.pattern_matches(cache.channel)
audit_records(cache::SolveCache) = S1.audit_records(cache.channel)

function workspace_record(cache::SolveCache)
    if cache.bit === nothing
        return (; bit_workspace_builds=0, bit_workspace_refills=0,
            csc_pattern_builds=0, csc_numeric_refills=0, csc_compactions=0,
            csc_stable_fast_refills=0, csc_zero_pattern_rebuilds=0,
            csc_topology_checks=0, csc_poison_events=0, csc_fallbacks=0,
            csc_poisoned=false)
    end
    bit = cache.bit::BitWorkspaceCache
    plan = bit.csc
    (; bit_workspace_builds=1, bit_workspace_refills=bit.base.refills,
       csc_pattern_builds=plan.pattern_builds,
       csc_numeric_refills=plan.numeric_refills,
       csc_compactions=plan.compactions,
       csc_stable_fast_refills=plan.stable_fast_refills,
       csc_zero_pattern_rebuilds=plan.zero_pattern_rebuilds,
       csc_topology_checks=plan.topology_checks,
       csc_poison_events=plan.poison_events,
       csc_fallbacks=plan.fallbacks,
       csc_poisoned=plan.poisoned)
end

@inline function _same_bits(left, right)
    length(left) == length(right) || return false
    @inbounds for index in eachindex(left, right)
        left[index] == right[index] || return false
    end
    true
end

function _validate_bit_cache!(cache::BitWorkspaceCache, problem,
                              state::JC.State, w)
    plan = cache.csc
    plan.poisoned && error("the SPEED-S5 bit workspace is poisoned")
    cache.base.problem === problem || _poison!(plan,
        "the SPEED-S5 bit workspace belongs to another problem")
    length(w) == length(cache.base.residual) || _poison!(plan,
        "the SPEED-S5 weights differ from the observations")
    length(cache.base.q) == problem.nbits || _poison!(plan,
        "the SPEED-S5 bit workspace dimensions changed")
    _validate_problem_topology!(cache, problem, state)
    nothing
end

@inline function _emit_triplet!(cache::BitWorkspaceCache, row::Int,
                                column::Int, value::Float64)
    if cache.csc.built
        _emit_trusted_refill!(cache.csc, value)
    else
        isfinite(value) || _poison!(cache.csc,
            "the SPEED-S5 triplet stream contains a nonfinite value")
        push!(cache.base.matrix_rows, row)
        push!(cache.base.matrix_columns, column)
        push!(cache.base.matrix_values, value)
    end
    nothing
end

"""
Refill SPEED-S2's robust bit quadratic while caching only its invariant CSC
topology.  The numerical operation and contribution order are unchanged.
"""
function _bit_workspace_impl!(cache::BitWorkspaceCache, problem, state::JC.State,
                              w::AbstractVector{<:Real};
                              config::JR.RobustConfig)
    _validate_bit_cache!(cache, problem, state, w)
    scratch = cache.base
    N = size(problem.y, 1)
    symbol_count = size(problem.y, 2)
    length(w) == N * symbol_count || _poison!(cache.csc,
        "the SPEED-S5 weights differ from the observations")
    fill!(scratch.residual, 0.0 + 0.0im)
    fill!(scratch.row_weight, 0.0)
    fill!(scratch.variance_concavity, 0.0)
    fill!(scratch.gradient_x, 0.0)
    for row in eachindex(scratch.row_bits)
        empty!(scratch.row_bits[row])
        empty!(scratch.row_coefficients[row])
    end
    if cache.csc.built
        _begin_trusted_refill!(cache.csc)
    else
        empty!(scratch.matrix_rows)
        empty!(scratch.matrix_columns)
        empty!(scratch.matrix_values)
    end

    root_two = sqrt(2.0)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            scratch.symbols[symbol], local_problem, state.x)
        scale = 1.0 / problem.variances[symbol]
        @inbounds for carrier in local_problem.active
            row = JC._row_index(N, symbol, carrier)
            weight = scale * w[row]
            isfinite(weight) || _poison!(cache.csc,
                "the SPEED-S5 row weight is nonfinite")
            prediction = zero(ComplexF64)
            bits = scratch.row_bits[row]
            coefficients = scratch.row_coefficients[row]
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = state.C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                i_bit = local_problem.bit_indices[1, tone]
                j_bit = local_problem.bit_indices[2, tone]
                if !problem.fixed[i_bit]
                    push!(bits, i_bit)
                    push!(coefficients, response / root_two)
                    scratch.variance_concavity[i_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(bits, j_bit)
                    push!(coefficients, im * response / root_two)
                    scratch.variance_concavity[j_bit] += 2.0 * weight *
                        config.jc.expected_variance_weight * abs2(response)
                end
            end
            scratch.residual[row] = prediction - problem.y[carrier, symbol]
            scratch.row_weight[row] = weight
        end
    end

    for row in eachindex(scratch.row_bits)
        bits = scratch.row_bits[row]
        coefficients = scratch.row_coefficients[row]
        S2._combine_bits_noalloc!(bits, coefficients)
        if cache.row_pattern_built
            _same_bits(cache.frozen_row_bits[row], bits) || _poison!(cache.csc,
                "the SPEED-S5 row-to-bit incidence changed")
        else
            cache.frozen_row_bits[row] = copy(bits)
        end
        weight = scratch.row_weight[row]
        @inbounds for left_position in eachindex(bits)
            left_bit = bits[left_position]
            left_coefficient = coefficients[left_position]
            scratch.gradient_x[left_bit] += 2.0 * weight *
                real(conj(left_coefficient) * scratch.residual[row])
            for right_position in eachindex(bits)
                _emit_triplet!(cache, left_bit, bits[right_position],
                    2.0 * weight * real(conj(left_coefficient) *
                                        coefficients[right_position]))
            end
        end
    end
    cache.row_pattern_built = true
    @inbounds for bit in eachindex(scratch.variance_concavity)
        problem.fixed[bit] && continue
        _emit_triplet!(cache, bit, bit,
            -0.5 * scratch.variance_concavity[bit])
        scratch.gradient_x[bit] -=
            0.5 * scratch.variance_concavity[bit] * state.x[bit]
    end
    @inbounds for bit in eachindex(scratch.gradient_x)
        isfinite(scratch.gradient_x[bit]) &&
            isfinite(scratch.variance_concavity[bit]) || _poison!(cache.csc,
            "the SPEED-S5 bit gradient or variance curvature is nonfinite")
    end

    K = cache.csc.built ? _finish_refill!(cache.csc) :
        _build_csc!(cache.csc, scratch.matrix_rows,
            scratch.matrix_columns, scratch.matrix_values)
    mul!(scratch.Kx, K, state.x)
    @inbounds for bit in eachindex(scratch.q)
        scratch.q[bit] = scratch.gradient_x[bit] - scratch.Kx[bit]
        isfinite(scratch.Kx[bit]) && isfinite(scratch.q[bit]) || _poison!(
            cache.csc, "the SPEED-S5 bit quadratic product is nonfinite")
    end
    scratch.refills += 1
    JC.BitWorkspace(K, scratch.q, scratch.Kx, scratch.variance_concavity)
end

function bit_workspace!(cache::BitWorkspaceCache, problem, state::JC.State,
                        w::AbstractVector{<:Real}; config::JR.RobustConfig)
    try
        _bit_workspace_impl!(cache, problem, state, w; config)
    catch
        if !cache.csc.poisoned
            cache.csc.poisoned = true
            cache.csc.poison_events += 1
        end
        rethrow()
    end
end

function bit_workspace!(cache::SolveCache, problem, state::JC.State,
                        w::AbstractVector{<:Real}; config::JR.RobustConfig)
    cache.bit === nothing && (cache.bit = BitWorkspaceCache(problem))
    bit_workspace!(cache.bit, problem, state, w; config)
end

function majorized_bit_block!(problem, state::JC.State, plan::JC.Plan,
                              w::AbstractVector{<:Real}, cache::SolveCache;
                              config::JT.TemporalConfig)
    robust = config.robust
    workspace = bit_workspace!(cache, problem, state, w; config=robust)
    before = JT.objective(problem, state, plan; config).loss
    surrogate_before = JT.surrogate(problem, state, plan, w; config)
    scratch = cache.bit::BitWorkspaceCache
    base = scratch.base
    major = majorizer!(base, workspace.K,
        workspace.variance_concavity, problem.fixed)
    @inbounds for bit in eachindex(base.g)
        base.g[bit] = -2.0 * (workspace.q[bit] + workspace.Kx[bit])
    end
    copyto!(base.b0, state.b)
    update = RX.bit_update!(state.b, base.b0, base.g, major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=robust.jc.rho, beta=robust.jc.beta)
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
    end
    surrogate_after = JT.surrogate(problem, state, plan, w; config)
    after = JT.objective(problem, state, plan; config).loss
    free = 0
    @inbounds for bit in eachindex(major.h)
        problem.fixed[bit] && continue
        free += 1
        base.free_curvatures[free] = major.h[bit]
    end
    free == length(base.free_curvatures) || _poison!(scratch.csc,
        "the SPEED-S5 free-bit mask changed during a solve")
    (; before, after, surrogate_before, surrogate_after,
       surrogate_change=surrogate_after - surrogate_before,
       majorization_gap=surrogate_after - after,
       curvature_max=free == 0 ? 0.0 : maximum(base.free_curvatures),
       curvature_mean=free == 0 ? 0.0 : mean(base.free_curvatures),
       curvature_zeroed=major.zeroed_curvatures,
       update.changed_coordinates, update.clipped_coordinates)
end

function channel_update!(problem, state::JC.State, w::AbstractVector{<:Real},
                         cache::SolveCache; kwargs...)
    S1.channel_update!(problem, state, w, cache.channel; kwargs...)
end

function step!(problem, state::JC.State, plan::JC.Plan, cache::SolveCache;
               config::JT.TemporalConfig, channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               audit_systems::Bool=false)
    attempt = state.steps + 1
    bit_weights = JR.weights(problem, state, config.robust)
    bit = majorized_bit_block!(problem, state, plan, bit_weights.w, cache; config)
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
    audit_systems && S1._record_system_audit!(cache.channel, audit_reference)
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
            numerical_reason=JC._channel_failure_reason(
                channel, channel_monotonicity)))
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

@inline function _fixed_bits_valid(word, fixed, fixed_bits)
    @inbounds for bit in eachindex(fixed)
        fixed[bit] && word[bit] != fixed_bits[bit] && return false
    end
    true
end

"""SPEED-S2's bounded receiver with the exact CSC refill cache added."""
function solve(problem, initial_C, initial_b; plan::JC.Plan=JC.prepare(problem),
               config::JT.TemporalConfig,
               iterations::Integer=JC.DEFAULT_MAX_UPDATES,
               channel_kkt_tolerance::Real=1e-10,
               nonincrease_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               cache::SolveCache=SolveCache(), audit_systems::Bool=false)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    !cache.solve_claimed && cache.bit === nothing &&
        !cache.channel.solve_claimed && !cache.channel.poisoned &&
        cache.channel.channel === nothing &&
        cache_record(cache).pattern_builds == 0 || throw(ArgumentError(
            "a receiver solve requires a fresh empty SPEED-S5 cache"))
    cache.solve_claimed = true
    cache.channel.solve_claimed = true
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
            _fixed_bits_valid(word, problem.fixed, problem.fixed_bits)
        if valid
            first_valid_iteration === nothing &&
                (first_valid_iteration = iteration)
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
    known_bits_valid = _fixed_bits_valid(
        word, problem.fixed, problem.fixed_bits)
    last_consensus = nothing
    for update in Iterators.reverse(traces)
        if update.consensus_ran
            last_consensus = update
            break
        end
    end
    available = last_consensus !== nothing
    trace = (;
        algorithm=:majorized_jacobi_b_coupled_exact_C_parity_admm_pseudo_huber_temporal_prior,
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
        prior_gain=copy(config.prior.gain),
        prior_precision=copy(config.prior.precision),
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
        final_consensus_update=available ?
            last_consensus.completed_update : nothing,
        final_primal_rms=available ? last_consensus.primal_rms : nothing,
        final_dual_rms=available ? last_consensus.dual_rms : nothing,
        final_integrality_rms=available ?
            last_consensus.integrality_rms : nothing,
        final_integrality_max=available ?
            last_consensus.integrality_max : nothing,
        final_maximum_abs_b_minus_z=available ?
            last_consensus.maximum_abs_b_minus_z : nothing,
        numerical_status, numerical_reason, numerical_failure_update,
        termination_reason, exception,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted, numerical_status,
       numerical_reason, numerical_failure_update, termination_reason, trace,
       hard_word_history, cache_counters=cache_record(cache),
       workspace_counters=workspace_record(cache))
end

end # module


