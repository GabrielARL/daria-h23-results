# Solve-owned structure for the frozen-channel bit quadratic. A solve with only
# one bit update retains the native assembly and never constructs this cache.
struct BitPatternCache
    column_pointers::Vector{Int}
    row_indices::Vector{Int}
    triplet_slots::Vector{Int}
    first_contribution::BitVector
    values::Vector{Float64}
    matrix::SparseMatrixCSC{Float64,Int}
end

function BitPatternCache(rows::Vector{Int}, columns::Vector{Int},
                         values::Vector{Float64}, n::Int)
    # Keep numerical zeros while discovering the complete structural pattern.
    # Native sparse combines repeats in their original insertion order.
    pattern = sparse(rows, columns, values, n, n)
    pointers = copy(pattern.colptr)
    indices = copy(pattern.rowval)
    slots = Vector{Int}(undef, length(rows))
    first = falses(length(rows))
    seen = falses(length(indices))
    @inbounds for triplet in eachindex(rows)
        column = columns[triplet]
        lo = pointers[column]
        hi = pointers[column + 1] - 1
        row = rows[triplet]
        while lo < hi
            middle = lo + ((hi - lo) >>> 1)
            if indices[middle] < row
                lo = middle + 1
            else
                hi = middle
            end
        end
        indices[lo] == row || error("bit-quadratic pattern mapping failed")
        slots[triplet] = lo
        first[triplet] = !seen[lo]
        seen[lo] = true
    end
    BitPatternCache(pointers, indices, slots, first,
        copy(pattern.nzval), pattern)
end

function _compact_bit_quadratic!(cache::BitPatternCache,
                                 triplets::Vector{Float64})
    length(triplets) == length(cache.triplet_slots) || error(
        "the cached bit-quadratic triplet structure changed")
    values = cache.values
    @inbounds for triplet in eachindex(triplets)
        slot = cache.triplet_slots[triplet]
        # sparse! assigns the first value, then folds subsequent repeats. In
        # particular, starting every slot at +0 would lose a first signed zero.
        values[slot] = cache.first_contribution[triplet] ? triplets[triplet] :
            values[slot] + triplets[triplet]
    end
    K = cache.matrix
    resize!(K.rowval, length(cache.row_indices))
    resize!(K.nzval, length(cache.row_indices))
    write = 1
    K.colptr[1] = 1
    @inbounds for column in 1:size(K, 2)
        for slot in cache.column_pointers[column]:(cache.column_pointers[column + 1] - 1)
            value = values[slot]
            iszero(value) && continue
            K.rowval[write] = cache.row_indices[slot]
            K.nzval[write] = value
            write += 1
        end
        K.colptr[column + 1] = write
    end
    resize!(K.rowval, write - 1)
    resize!(K.nzval, write - 1)
    K
end
