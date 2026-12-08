module BetheCCCPConditioning

export ConditionedChecks, condition_checks, reconstruct_bits, reconstruct_means

struct ConditionedChecks
    n::Int
    original_check_count::Int
    free_indices::Vector{Int}
    full_to_free::Vector{Int}
    fixed_mask::BitVector
    fixed_bits::BitVector
    checks::Vector{Vector{Int}}
    check_signs::Vector{Int}
    source_checks::Vector{Int}
    free_degrees::Vector{Int}
    propagated_indices::Vector{Int}
end

function binary_vector(values, n, name)
    length(values) == n || throw(DimensionMismatch("$name must have length $n"))
    all(v -> v isa Integer && (v == 0 || v == 1), values) ||
        throw(ArgumentError("$name must contain only binary integers or Bool values"))
    BitVector(values)
end

# Bits use 0/1. Bipolar means use xi = 1 - 2b, and each supplied check has
# product(xi[i]) = check_signs[c], +1 for even parity and -1 for odd parity.
# No input is modified. Isolated unfixed variables remain in free_indices
# with degree zero. Empty, satisfied checks are removed; contradictions throw.
# This is substitution and unit propagation, not a general satisfiability test.
function condition_checks(checks, n::Integer, fixed_mask, fixed_bits;
        check_signs=ones(Int, length(checks)))
    n >= 0 && !(n isa Bool) || throw(ArgumentError("n must be a nonnegative integer"))
    n <= typemax(Int) || throw(ArgumentError("n exceeds supported index range"))
    n = Int(n)
    mask = binary_vector(fixed_mask, n, "fixed_mask")
    bits = binary_vector(fixed_bits, n, "fixed_bits")
    nc = length(checks)
    length(check_signs) == nc || throw(DimensionMismatch("one sign is required per check"))
    all(s -> s isa Integer && !(s isa Bool) && (s == -1 || s == 1), check_signs) ||
        throw(ArgumentError("check_signs must contain integer +1 or -1"))
    original = Vector{Vector{Int}}(undef, nc)
    incident = [Int[] for _ in 1:n]
    remaining = zeros(Int, nc)
    rhs = falses(nc)
    for (c, check) in enumerate(checks)
        all(i -> i isa Integer && !(i isa Bool) && 1 <= i <= n, check) ||
            throw(ArgumentError("check $c contains an invalid bit index"))
        indices = Int.(collect(check))
        length(unique(indices)) == length(indices) ||
            throw(ArgumentError("check $c contains a repeated bit index"))
        original[c] = indices
        rhs[c] = check_signs[c] == -1
        for i in indices
            push!(incident[i], c)
            if mask[i]
                rhs[c] = xor(rhs[c], bits[i])
            else
                remaining[c] += 1
            end
        end
    end
    queue = Int[]
    for c in 1:nc
        if remaining[c] == 0
            rhs[c] && throw(ArgumentError("fixed bits contradict check $c"))
        elseif remaining[c] == 1
            push!(queue, c)
        end
    end
    propagated = Int[]
    next = 1
    while next <= length(queue)
        c = queue[next]
        next += 1
        if remaining[c] == 0
            rhs[c] && throw(ArgumentError("propagated fixed bits contradict check $c"))
            continue
        end
        remaining[c] == 1 || error("internal singleton-count inconsistency")
        position = findfirst(i -> !mask[i], original[c])
        position === nothing && error("internal fixed-mask inconsistency")
        i = original[c][position]
        forced_bit = rhs[c]
        mask[i] = true
        bits[i] = forced_bit
        push!(propagated, i)
        for affected in incident[i]
            remaining[affected] -= 1
            rhs[affected] = xor(rhs[affected], forced_bit)
            if remaining[affected] == 0
                rhs[affected] && throw(ArgumentError(
                    "propagated fixed bits contradict check $affected"))
            elseif remaining[affected] == 1
                push!(queue, affected)
            end
        end
    end
    free_indices = findall(.!mask)
    full_to_free = zeros(Int, n)
    full_to_free[free_indices] .= eachindex(free_indices)
    reduced = Vector{Vector{Int}}()
    signs = Int[]
    source_checks = Int[]
    free_degrees = zeros(Int, length(free_indices))
    for c in 1:nc
        remaining[c] == 0 && continue
        remaining[c] >= 2 || error("internal unpropagated singleton")
        indices = [full_to_free[i] for i in original[c] if !mask[i]]
        length(indices) == remaining[c] || error("internal reduced-degree inconsistency")
        push!(reduced, indices)
        push!(signs, rhs[c] ? -1 : 1)
        push!(source_checks, c)
        for i in indices
            free_degrees[i] += 1
        end
    end
    ConditionedChecks(n, nc, free_indices, full_to_free, mask, bits, reduced,
        signs, source_checks, free_degrees, propagated)
end

function reconstruct_bits(conditioned::ConditionedChecks, free_bits)
    bits = binary_vector(free_bits, length(conditioned.free_indices), "free_bits")
    full = copy(conditioned.fixed_bits)
    full[conditioned.free_indices] .= bits
    full
end

function reconstruct_means(conditioned::ConditionedChecks, free_means)
    length(free_means) == length(conditioned.free_indices) ||
        throw(DimensionMismatch("one bipolar mean is required per free bit"))
    all(m -> m isa Real && isfinite(m) && -1 <= m <= 1, free_means) ||
        throw(ArgumentError("free_means must be finite real values in [-1,1]"))
    full = 1.0 .- 2.0 .* conditioned.fixed_bits
    full[conditioned.free_indices] .= free_means
    full
end

end
