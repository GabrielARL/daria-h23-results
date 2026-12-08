using Test
using Random
using SHA

include(joinpath(@__DIR__, "bethe_cccp_conditioning.jl"))
using .BetheCCCPConditioning

function binary_words(n)
    [BitVector(((word >> (i - 1)) & 1) == 1 for i in 1:n)
        for word in 0:(Int(1) << n)-1]
end

function satisfies(checks, signs, word)
    all((isodd(count(i -> word[i], check)) ? -1 : 1) == sign
        for (check, sign) in zip(checks, signs))
end

word_key(word) = join(Int.(word), "")

function exhaustive_equivalence(checks, n, mask, bits, signs)
    original = Set(word_key(word) for word in binary_words(n)
        if all(!mask[i] || word[i] == bits[i] for i in 1:n) &&
            satisfies(checks, signs, word))
    conditioned = try
        condition_checks(checks, n, mask, bits; check_signs=signs)
    catch err
        @test err isa ArgumentError
        @test isempty(original)
        return
    end
    reduced = Set(word_key(reconstruct_bits(conditioned, word))
        for word in binary_words(length(conditioned.free_indices))
        if satisfies(conditioned.checks, conditioned.check_signs, word))
    @test reduced == original
    @test all(length(check) >= 2 for check in conditioned.checks)
    @test conditioned.free_indices == findall(.!conditioned.fixed_mask)
    @test conditioned.full_to_free[conditioned.free_indices] ==
        collect(eachindex(conditioned.free_indices))
    @test all(iszero, conditioned.full_to_free[conditioned.fixed_mask])
    @test conditioned.free_degrees == [count(check -> i in check, conditioned.checks)
        for i in eachindex(conditioned.free_indices)]
    @test issorted(conditioned.source_checks)
end

@testset "Exact pilot parity and reconstruction" begin
    checks = [[1, 2, 3], [3, 4, 5]]
    mask = Bool[1, 0, 0, 1, 0]
    bits = Bool[1, 0, 0, 0, 0]
    saved_checks, saved_mask, saved_bits = deepcopy(checks), copy(mask), copy(bits)
    c = condition_checks(checks, 5, mask, bits)
    @test c.free_indices == [2, 3, 5]
    @test c.full_to_free == [0, 1, 2, 0, 3]
    @test c.checks == [[1, 2], [2, 3]]
    @test c.check_signs == [-1, 1]
    @test c.source_checks == [1, 2]
    @test c.free_degrees == [1, 2, 1]
    @test isempty(c.propagated_indices)
    @test reconstruct_bits(c, [0, 1, 1]) == Bool[1, 0, 1, 0, 1]
    @test reconstruct_means(c, [0.2, -0.7, 1.0]) == [-1.0, 0.2, -0.7, 1.0, 1.0]
    @test reconstruct_means(c, [1, -1, -1]) ==
        1 .- 2 .* Int.(reconstruct_bits(c, [0, 1, 1]))
    @test checks == saved_checks && mask == saved_mask && bits == saved_bits
    exhaustive_equivalence(checks, 5, mask, bits, [1, 1])
    exhaustive_equivalence(checks, 5, mask, bits, [-1, 1])
end

@testset "Singleton propagation and contradictions" begin
    c = condition_checks([[1, 2], [2, 3], [3, 4], [4]], 5,
        falses(5), falses(5); check_signs=[1, -1, 1, -1])
    @test c.free_indices == [5]
    @test c.fixed_mask == Bool[1, 1, 1, 1, 0]
    @test c.fixed_bits[1:4] == Bool[0, 0, 1, 1]
    @test c.propagated_indices == [4, 3, 2, 1]
    @test isempty(c.checks) && isempty(c.check_signs)
    @test c.free_degrees == [0]
    @test reconstruct_bits(c, [1]) == Bool[0, 0, 1, 1, 1]
    @test_throws ArgumentError condition_checks([[1], [1]], 1, [0], [0];
        check_signs=[1, -1])
    @test_throws ArgumentError condition_checks([[1, 2], [2]], 2, [1, 0], [1, 0])
    @test_throws ArgumentError condition_checks([Int[]], 0, Bool[], Bool[];
        check_signs=[-1])
    @test_throws ArgumentError condition_checks([[1, 2]], 2, [1, 1], [0, 1])
    @test isempty(condition_checks([Int[]], 0, Bool[], Bool[]).checks)
    @test isempty(condition_checks([[1, 2]], 2, [1, 1], [1, 1]).free_indices)
    @test isempty(reconstruct_bits(condition_checks([], 0, Bool[], Bool[]), Bool[]))
    @test isempty(reconstruct_means(condition_checks([], 0, Bool[], Bool[]), Float64[]))
    isolated = condition_checks([], 3, [0, 1, 0], [0, 1, 0])
    @test isolated.free_indices == [1, 3]
    @test isolated.free_degrees == [0, 0]
end

@testset "Input validation" begin
    @test_throws ArgumentError condition_checks([[1, 1]], 1, [0], [0])
    @test_throws ArgumentError condition_checks([[0]], 1, [0], [0])
    @test_throws ArgumentError condition_checks([[2]], 1, [0], [0])
    @test_throws ArgumentError condition_checks([[1.0]], 1, [0], [0])
    @test_throws ArgumentError condition_checks([[true]], 1, [0], [0])
    @test_throws ArgumentError condition_checks([], -1, [], [])
    @test_throws ArgumentError condition_checks([], true, [0], [0])
    @test_throws DimensionMismatch condition_checks([], 2, [0], [0, 0])
    @test_throws DimensionMismatch condition_checks([], 1, [0], [])
    @test_throws ArgumentError condition_checks([], 1, [2], [0])
    @test_throws ArgumentError condition_checks([], 1, [0], [2])
    @test_throws ArgumentError condition_checks([], 1, [0.0], [0])
    @test_throws ArgumentError condition_checks([], 1, [0], [NaN])
    @test_throws DimensionMismatch condition_checks([[1]], 1, [0], [0]; check_signs=[])
    @test_throws ArgumentError condition_checks([[1]], 1, [0], [0]; check_signs=[0])
    @test_throws ArgumentError condition_checks([[1]], 1, [0], [0]; check_signs=[1.0])
    @test_throws ArgumentError condition_checks([[1]], 1, [0], [0]; check_signs=[true])
    c = condition_checks([], 2, [1, 0], [0, 0])
    @test_throws DimensionMismatch reconstruct_bits(c, [0, 1])
    @test_throws ArgumentError reconstruct_bits(c, [2])
    @test_throws ArgumentError reconstruct_bits(c, [0.5])
    @test_throws DimensionMismatch reconstruct_means(c, [0.0, 0.0])
    @test_throws ArgumentError reconstruct_means(c, [NaN])
    @test_throws ArgumentError reconstruct_means(c, [Inf])
    @test_throws ArgumentError reconstruct_means(c, [1.001])
    @test_throws ArgumentError reconstruct_means(c, [-1.001])
    @test_throws ArgumentError reconstruct_means(c, [0im])
end

@testset "Exhaustive short-code equivalence" begin
    rng = MersenneTwister(20261015)
    for n in 0:6, repetition in 1:40
        checks = [sort(randperm(rng, n)[1:rand(rng, 0:n)])
            for _ in 1:rand(rng, 0:8)]
        signs = [rand(rng, Bool) ? -1 : 1 for _ in checks]
        mask, bits = bitrand(rng, n), bitrand(rng, n)
        exhaustive_equivalence(checks, n, mask, bits, signs)
    end
    for encoded in 0:3^5-1
        state = digits(encoded; base=3, pad=5)
        mask = state .!= 0
        bits = state .== 2
        exhaustive_equivalence([[1, 2], [2, 3, 4], [3, 4]], 5,
            mask, bits, [1, -1, 1])
    end
end

# Reproduce only check generation from src/core/common.jl at 57599f7;
# no code substitution, LDPC decoder, channel data or external dependency.
function target_checks(n=10200, k=2550, npc=14, seed=169616412)
    rng = MersenneTwister(seed)
    checks = [Int[] for _ in 1:n-k]
    chosen = Vector{Int}(undef, npc)
    for column in 1:k
        used = 0
        while used < npc
            row = rand(rng, 1:n-k)
            any(i -> chosen[i] == row, 1:used) && continue
            used += 1
            chosen[used] = row
            push!(checks[row], column)
        end
    end
    for row in 1:n-k
        push!(checks[row], k + row)
    end
    checks
end

@testset "Recorded 7.5 percent pilot graph" begin
    checks = target_checks()
    sha = bytes2hex(SHA.sha256(join(reduce(vcat, [[length(c)]; c] for c in checks), ",")))
    @test sha == "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
    @test sum(length, checks) == 43350
    @test count(c -> length(c) == 1, checks) == 77
    mask, bits = falses(10200), falses(10200)
    mask[1:760] .= true
    bits[1:760] .= iseven.(1:760)
    c = condition_checks(checks, 10200, mask, bits)
    @test length(c.free_indices) == 9146
    @test count(c.fixed_mask) == 1054
    @test length(c.propagated_indices) == 294
    @test length(c.checks) == 7356
    @test maximum(length, c.checks) == 13
    @test minimum(length, c.checks) == 2
    @test sum(check -> Int(1) << (length(check)-1), c.checks) == 201730
    @test all(>(0), c.free_degrees)
    @test any(==(-1), c.check_signs)
    @test all(i -> i > 2550, c.propagated_indices)
    rng = MersenneTwister(20261016)
    for trial in 1:20
        word = falses(10200)
        word[1:2550] .= bitrand(rng, 2550)
        word[1:760] .= bits[1:760]
        for (row, check) in enumerate(checks)
            word[2550 + row] = isodd(count(i -> word[i], check[1:end-1]))
        end
        @test satisfies(checks, ones(Int, length(checks)), word)
        @test satisfies(c.checks, c.check_signs, word[c.free_indices])
        @test reconstruct_bits(c, word[c.free_indices]) == word
        @test reconstruct_means(c, 1 .- 2 .* Int.(word[c.free_indices])) ==
            1 .- 2 .* Int.(word)
    end
    println("target_graph_sha256=", sha)
    println("free_bits=", length(c.free_indices), " checks=", length(c.checks),
        " patterns=", sum(check -> Int(1) << (length(check)-1), c.checks),
        " propagated_bits=", length(c.propagated_indices))
end
