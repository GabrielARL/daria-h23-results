using Test
using LinearAlgebra

include(joinpath(@__DIR__, "parity_admm_decoder.jl"))
using .ParityADMMDecoder

function parity_polytope_contains(point; tolerance=1e-10)
    all(value -> -tolerance <= value <= 1 + tolerance, point) || return false
    degree = length(point)
    for mask in 0:(1 << degree)-1
        isodd(count_ones(mask)) || continue
        lhs = 0.0
        members = 0
        for bit in 1:degree
            inside = !iszero(mask & (1 << (bit - 1)))
            lhs += inside ? point[bit] : -point[bit]
            members += inside
        end
        lhs <= members - 1 + tolerance || return false
    end
    true
end

@testset "Exact even-parity-polytope projection" begin
    for degree in 1:7
        signs = zeros(Int8, degree)
        projected = zeros(Float64, degree)
        for sample in 1:40
            input = [sin(0.37sample + 0.91bit) + 0.15cos(0.23sample * bit)
                     for bit in 1:degree]
            project_even!(projected, input, signs)
            @test parity_polytope_contains(projected)
            residual = input - projected
            for mask in 0:(1 << degree)-1
                iseven(count_ones(mask)) || continue
                vertex = [!iszero(mask & (1 << (bit - 1))) ? 1.0 : 0.0
                          for bit in 1:degree]
                @test dot(residual, vertex - projected) <= 2e-10
            end
        end
    end
end

@testset "Decoder sign, fixed bits, and diagnostics" begin
    checks = [[1, 2, 3], [2, 3, 4]]
    transmitted = BitVector([true, false, true, true])
    llr_bit0 = ifelse.(transmitted, -8.0, 8.0)
    fixed_mask = BitVector([false, true, true, false])
    fixed_bits = copy(transmitted)
    result = decode(checks, llr_bit0;
        rho=3.0, alpha=0.6, iterations=40, fixed_mask, fixed_bits)
    @test result.word == transmitted
    @test result.valid
    @test result.syndrome == 0
    @test result.fixed_bits_valid
    @test result.first_valid_iteration == 0
    @test result.first_accepted_iteration == 0
    @test result.iterations_run == 0
    @test isfinite(result.primal_residual_rms)
    @test isfinite(result.dual_residual_rms)
    @test isfinite(result.integrality_rms)
    @test isfinite(result.integrality_max)
    @test result.message_passing === :parity_polytope_admm_consensus
    @test result.bp_calls == 0
    @test result.minsum_calls == 0

    all_zero = decode([[1, 2, 3]], fill(5.0, 3);
        rho=3.0, alpha=0.0, iterations=16)
    @test all_zero.word == falses(3)
    @test all_zero.valid

    @test_throws ArgumentError decode(checks, llr_bit0;
        fixed_mask=trues(3), fixed_bits=falses(4))
    @test_throws ArgumentError decode(checks, llr_bit0;
        rho=0.0, alpha=0.0, iterations=8)
end

@testset "Convex setting agrees with exhaustive tiny-code ML" begin
    checks = [[1, 2, 3], [2, 3, 4]]
    llr_bit0 = [2.42, -0.16, 0.81, 0.58]
    valid_words = BitVector[]
    for mask in 0:15
        word = BitVector(!iszero(mask & (1 << (bit - 1))) for bit in 1:4)
        syndrome_weight(checks, word) == 0 && push!(valid_words, word)
    end
    objectives = [dot(llr_bit0, Float64.(word)) for word in valid_words]
    expected = valid_words[argmin(objectives)]
    result = decode(checks, llr_bit0;
        rho=3.0, alpha=0.0, iterations=200, residual_tolerance=1e-10,
        early_stop_on_accepted=false)
    @test result.valid
    @test result.word == expected
    @test result.first_valid_iteration == 2
    @test result.integral
    @test result.admm_converged

    fractional = decode(checks, [-1.4, 0.7, -0.2, 1.1];
        rho=3.0, alpha=0.0, iterations=200, residual_tolerance=1e-10,
        early_stop_on_accepted=false)
    @test fractional.admm_converged
    @test !fractional.integral
    @test !fractional.valid
end

@testset "Degree-one and degree-two checks" begin
    checks = [[1], [1, 2]]
    result = decode(checks, [-5.0, -5.0];
        rho=3.0, alpha=0.0, iterations=64,
        early_stop_on_accepted=false)
    @test result.word == falses(2)
    @test result.valid
    @test result.syndrome == 0

    infeasible = decode([[1]], [-5.0];
        rho=3.0, alpha=0.0, iterations=16,
        fixed_mask=trues(1), fixed_bits=trues(1),
        early_stop_on_accepted=false)
    @test infeasible.fixed_bits_valid
    @test !infeasible.codeword_valid
    @test infeasible.syndrome == 1
end
