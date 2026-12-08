using Test
include(joinpath(@__DIR__, "replay.jl"))
using .ReplayLane

@testset "independent convolution and cubic channel evolution" begin
    data = Dict("h_hat" => reshape(ComplexF64[2, 1, 2, 1, 2, 1], 2, 1, 3),
                "phi_hat" => zeros(1, 40),
                "params" => Dict("fs_delay" => 10.0, "fs_time" => 1.0,
                                 "fc" => 100.0))
    capture = capture_from_dict(data)
    @test apply_capture(capture, ComplexF64[3, 4]) ≈ ComplexF64[6, 11, 4, 0]
    taps = reshape(ComplexF64[(i - 1)^3 for i in 1:6], 1, :)
    changing = ReplayCapture(taps, zeros(80), 16, 100, 4, 1, "cubic")
    actual = apply_capture(changing, ones(ComplexF64, 9); snapshot=2)
    @test actual[1:9] ≈ ComplexF64[(1 + (i - 1) / 4)^3 for i in 1:9]
end

@testset "phase indices and strict measured support" begin
    phase = collect(0.0:0.1:3.0)
    capture = ReplayCapture(ones(ComplexF64, 1, 4), phase, 10, 100, 2, 1, "phase")
    actual = apply_capture(capture, ones(ComplexF64, 2); snapshot=2)
    @test actual[1:2] ≈ cis.(phase[3:4])
    @test_throws ArgumentError apply_capture(capture, ones(ComplexF64, 20))
    @test_throws ArgumentError apply_capture(capture, ones(ComplexF64, 2); snapshot=0)
end

@testset "delay warp preserves both boundaries" begin
    for offset in (-1, 1)
        capture = ReplayCapture(ones(ComplexF64, 1, 32),
            fill(offset * 2pi * 100 / 10, 64), 10, 100, 1, 1, "delay";
            tracking=:delay_phase)
        input = zeros(ComplexF64, 6)
        input[offset > 0 ? 1 : end] = 1
        support = replay_support(capture, length(input))
        output = apply_capture(capture, input)
        @test maximum(abs, output) ≈ 1
        @test length(output) == support.guarded_output_samples
        @test support.pre_guard_samples == max(0, offset)
        @test support.post_guard_samples == max(0, -offset)
    end
    bad_phase = zeros(64)
    bad_phase[2] = -2 * 2pi * 100 / 10
    folded = ReplayCapture(ones(ComplexF64, 1, 32), bad_phase, 10, 100, 1, 1,
                           "folded"; tracking=:delay_phase)
    @test_throws ArgumentError replay_support(folded, 6)
end
