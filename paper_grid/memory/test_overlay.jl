#!/usr/bin/env julia
# Pure row-kernel tests: no receiver construction, captures or campaign launch.
# Usage: julia --startup-file=no --threads=1 test_overlay.jl [FROZEN_ROUTEMAP]
using Test, Random
include(joinpath(@__DIR__, "..", "memory_overlay.jl"))
const M = EXP04MemoryOverlay
const FROZEN_ROOT = isempty(ARGS) ?
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002/timing-48/source/EVAL-001/experiments/current_routemap" :
    abspath(only(ARGS))

module FrozenCombineReference end
module OptimizedCombineCandidate end

coordinate = M.authenticated_source(joinpath(FROZEN_ROOT,
    "joint_cbz_coordinate_admm.jl"), M.COORDINATE_SHA256)
robust = M.authenticated_source(joinpath(FROZEN_ROOT,
    "joint_cbz_robust_admm.jl"), M.ROBUST_SHA256)
Base.include_string(FrozenCombineReference,
    M.function_source(coordinate, "_combine_bits!"), "authenticated_original_combine.jl")
Base.include_string(OptimizedCombineCandidate, M.COMBINE_SOURCE, "memory_overlay_combine.jl")

function compare_row(bits, coefficients)
    original_bits = copy(bits)
    optimized_bits = copy(bits)
    original_coefficients = copy(coefficients)
    optimized_coefficients = copy(coefficients)
    original_result = FrozenCombineReference._combine_bits!(original_bits, original_coefficients)
    optimized_result = OptimizedCombineCandidate._combine_bits!(optimized_bits, optimized_coefficients)
    @test original_result === optimized_result === nothing
    @test isequal(original_bits, optimized_bits)
    @test isequal(original_coefficients, optimized_coefficients)
    @test reinterpret(UInt64, original_coefficients) == reinterpret(UInt64, optimized_coefficients)
    original_bits, original_coefficients
end

@testset "only sparse triplet capacity insertion" begin
    original = M.function_source(robust, "bit_workspace")
    optimized = M.bit_workspace_source(robust)
    @test length(findall(M.CAPACITY_INSERTION, optimized)) == 1
    @test replace(optimized, M.CAPACITY_INSERTION => ""; count=1) == original
    @test Meta.parse(optimized).head === :function
    @test_throws ErrorException M.function_source("function another_name()\nend\n", "bit_workspace")
    @test_throws ErrorException M.bit_workspace_source("function bit_workspace()\nend\n")
    @test_throws ErrorException M.authenticated_source(joinpath(FROZEN_ROOT,
        "joint_cbz_coordinate_admm.jl"), repeat("0", 64))
end

@testset "stable combine exact equality" begin
    compare_row(Int[], ComplexF64[])
    compare_row([3], [ComplexF64(-0.0, 0.0)])
    compare_row([4, 1, 3, 2], ComplexF64[4, 1, 3, 2])
    compare_row([2, 1, 2, 1, 2, 3], ComplexF64[1e16, 3, -1e16, -3, 1, 7])
    # Equal-bit input order determines cancellation: (1e16 - 1e16) + 1 == 1.
    bits, coefficients = compare_row([2, 1, 2, 2], ComplexF64[1e16, 9, -1e16, 1])
    @test bits == [1, 2]
    @test coefficients == ComplexF64[9, 1]
    compare_row([1, 1, 2, 2], [ComplexF64(0.0, -0.0), ComplexF64(-0.0, 0.0),
        ComplexF64(-0.0, -0.0), ComplexF64(-0.0, -0.0)])
    compare_row([1, 1, 1], ComplexF64[1 + 2im, -1 - 2im, 0])
    # Infinity and NaN exercise data movement independently of finite receivers.
    compare_row([2, 1, 2, 1], [ComplexF64(Inf, 0), ComplexF64(NaN, -0.0),
        ComplexF64(-Inf, 0), ComplexF64(0, 1)])
    rng = MersenneTwister(20261209)
    for _ in 1:1_000
        n = rand(rng, 0:36)
        bits = rand(rng, 1:12, n)
        coefficients = ComplexF64.(randn(rng, n), randn(rng, n))
        compare_row(bits, coefficients)
    end
    for implementation in (FrozenCombineReference._combine_bits!,
                           OptimizedCombineCandidate._combine_bits!)
        bits = [1, 2]
        coefficients = ComplexF64[3]
        @test_throws DimensionMismatch implementation(bits, coefficients)
        @test bits == [1, 2]
        @test coefficients == ComplexF64[3]
    end
end

function allocation_count(implementation, original_bits, original_coefficients)
    bits, coefficients = copy(original_bits), copy(original_coefficients)
    # Warm the exact function specialization before measuring a fresh row.
    implementation(copy(bits), copy(coefficients))
    @allocated implementation(bits, coefficients)
end

@testset "row temporary allocation removed" begin
    bits = [5, 1, 4, 2, 3, 1]
    coefficients = ComplexF64[1, 2, 3, 4, 5, 6]
    original_bytes = allocation_count(FrozenCombineReference._combine_bits!, bits, coefficients)
    optimized_bytes = allocation_count(OptimizedCombineCandidate._combine_bits!, bits, coefficients)
    @test optimized_bytes < original_bytes
    @test optimized_bytes == 0
    println("row allocated bytes: original=$original_bytes optimized=$optimized_bytes")
end
