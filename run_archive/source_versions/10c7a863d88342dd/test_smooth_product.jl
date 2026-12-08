using LinearAlgebra
using Test

BLAS.set_num_threads(1)

include(joinpath(@__DIR__, "smooth_product_solver.jl"))
using .SmoothProductGBPEAWGN

function five_point_derivative(f, center; step=1.0e-5)
    (f(center - 2step) - 8f(center - step) +
     8f(center + step) - f(center + 2step)) / (12step)
end

const REGULAR_CHECKS = [collect(1:6) for _ in 1:3]
const PLAN = prepare_plan(REGULAR_CHECKS, 6)
const LLR = [0.6, -0.3, 0.9, -0.7, 0.2, -0.4]

@testset "frozen G1 B/P E0 smooth-product solver" begin
    @testset "closed arm, graph, and schedule contract" begin
        @test arm_label(arm_from_label("1000")) == "1000"
        @test arm_label(arm_from_label("1010")) == "1010"
        @test arm_label(arm_from_label("1100")) == "1100"
        @test arm_label(arm_from_label("1110")) == "1110"
        @test_throws ArgumentError arm_from_label("0000")
        @test_throws ArgumentError arm_from_label("1011")

        schedule = frozen_schedule()
        @test schedule.updates == 100
        @test schedule.parity_weight == 2.0
        @test schedule.binary_weight == 0.2
        @test schedule.eta_u == 1 / 32
        @test schedule.eta_v == 1 / 32
        @test schedule.rho == 4.0
        @test schedule.gamma == 1 / 4
        @test schedule.initialization_scale == 0.5

        @test PLAN.nbits == 6
        @test PLAN.nchecks == 3
        @test PLAN.edge_count == 18
        @test PLAN.variable_degrees == fill(3, 6)
        @test_throws ArgumentError prepare_plan([[1, 2, 3]], 3)
        @test_throws ArgumentError prepare_plan([collect(1:6)], 6)
        @test_throws ArgumentError prepare_plan([[1, 1, 2, 3, 4, 5]], 5;
                                                require_regular_3_6=false)
        @test_throws ArgumentError decode(PLAN, fill(20.0001, 6),
                                          arm_from_label("1000"))
    end

    @testset "P=0 normalized cost and exact partial derivatives" begin
        u = [0.0, -0.25, 0.4, 0.7, -0.15, 0.3]
        for label in ("1000", "1100")
            arm = arm_from_label(label)
            evaluated = p0_objective_gradient(PLAN, LLR, u, arm)
            @test evaluated.scaled_gradient_u ≈
                  PLAN.nbits .* evaluated.gradient_u atol=2e-15 rtol=0.0
            @test evaluated.objective ≈
                  sum(values(evaluated.terms)) atol=2e-15 rtol=0.0
            for bit in eachindex(u)
                numerical = five_point_derivative(u[bit]) do replacement
                    trial = copy(u)
                    trial[bit] = replacement
                    p0_objective_gradient(PLAN, LLR, trial, arm).objective
                end
                @test evaluated.gradient_u[bit] ≈ numerical atol=2e-10 rtol=2e-9
            end
        end

        without_binary = p0_objective_gradient(
            PLAN, LLR, u, arm_from_label("1000"))
        with_binary = p0_objective_gradient(
            PLAN, LLR, u, arm_from_label("1100"))
        @test without_binary.terms.binary == 0.0
        @test with_binary.terms.binary > 0.0
    end

    @testset "P=1 augmented cost and exact partial derivatives" begin
        u = [0.0, -0.25, 0.4, 0.7, -0.15, 0.3]
        v = collect(range(-0.45, 0.4; length=PLAN.edge_count))
        v[1] = 0.0
        v[2] = 0.0
        v[7] = 0.0
        y = collect(range(-0.2, 0.25; length=PLAN.edge_count))

        for label in ("1010", "1110")
            arm = arm_from_label(label)
            evaluated = p1_augmented_gradient(PLAN, LLR, u, v, y, arm)
            @test evaluated.scaled_gradient_u ≈
                  PLAN.nbits .* evaluated.gradient_u atol=2e-15 rtol=0.0
            @test evaluated.scaled_gradient_v ≈
                  PLAN.nbits .* evaluated.gradient_v atol=2e-15 rtol=0.0
            @test evaluated.gradient_y ≈ ((FROZEN_RHO / PLAN.nbits) .*
                  evaluated.residual) atol=2e-15 rtol=0.0
            @test evaluated.augmented_objective ≈
                  (evaluated.primal_objective +
                   sum(values(evaluated.consensus_terms))) atol=2e-15 rtol=0.0
            @test all(isfinite, evaluated.scaled_gradient_v)

            for bit in eachindex(u)
                numerical = five_point_derivative(u[bit]) do replacement
                    trial = copy(u)
                    trial[bit] = replacement
                    p1_augmented_gradient(
                        PLAN, LLR, trial, v, y, arm).augmented_objective
                end
                @test evaluated.gradient_u[bit] ≈ numerical atol=3e-10 rtol=3e-9
            end
            for edge in eachindex(v)
                numerical = five_point_derivative(v[edge]) do replacement
                    trial = copy(v)
                    trial[edge] = replacement
                    p1_augmented_gradient(
                        PLAN, LLR, u, trial, y, arm).augmented_objective
                end
                @test evaluated.gradient_v[edge] ≈ numerical atol=3e-10 rtol=3e-9
            end
            for edge in (1, 2, 7, PLAN.edge_count)
                numerical = five_point_derivative(y[edge]) do replacement
                    trial = copy(y)
                    trial[edge] = replacement
                    p1_augmented_gradient(
                        PLAN, LLR, u, v, trial, arm).augmented_objective
                end
                @test evaluated.gradient_y[edge] ≈ numerical atol=3e-10 rtol=3e-9
            end
        end
    end

    @testset "lift agrees with the P=0 primal cost at consensus" begin
        u = [0.1, -0.2, 0.3, -0.4, 0.25, -0.15]
        v = [u[PLAN.edge_bits[edge]] for edge in 1:PLAN.edge_count]
        y = zeros(PLAN.edge_count)
        for labels in (("1000", "1010"), ("1100", "1110"))
            p0 = p0_objective_gradient(PLAN, LLR, u,
                                       arm_from_label(labels[1]))
            p1 = p1_augmented_gradient(PLAN, LLR, u, v, y,
                                       arm_from_label(labels[2]))
            @test p1.residual == zeros(PLAN.edge_count)
            @test p1.primal_objective ≈ p0.objective atol=2e-15 rtol=0.0
            @test p1.augmented_objective ≈ p0.objective atol=2e-15 rtol=0.0
        end
    end

    @testset "zero-safe leave-one-out products" begin
        arm = arm_from_label("1010")
        u = zeros(6)
        y = zeros(PLAN.edge_count)
        one_zero = fill(atanh(0.5), PLAN.edge_count)
        one_zero[1] = 0.0
        evaluated_one = p1_augmented_gradient(PLAN, zeros(6), u,
                                              one_zero, y, arm)
        @test isfinite(evaluated_one.gradient_v[1])
        @test abs(evaluated_one.gradient_v[1]) > 0.0

        two_zeros = copy(one_zero)
        two_zeros[2] = 0.0
        evaluated_two = p1_augmented_gradient(PLAN, zeros(6), u,
                                              two_zeros, y, arm)
        @test all(isfinite, evaluated_two.gradient_v)
        # The first check's parity derivative at either zero contains the
        # other zero; no division by the current coordinate is used.
        @test evaluated_two.gradient_v[1] == 0.0
        @test evaluated_two.gradient_v[2] == 0.0
    end

    @testset "fixed execution, work accounting, and scientific replay" begin
        hashes = String[]
        outputs = Dict{String,Vector{Float64}}()
        for label in ("1000", "1010", "1100", "1110")
            arm = arm_from_label(label)
            first = decode(PLAN, LLR, arm)
            replay = decode(PLAN, LLR, arm)
            @test first.diagnostics.updates == 100
            @test first.diagnostics.finite
            @test isequal(first.soft_output, replay.soft_output)
            @test isequal(first.u, replay.u)
            @test isequal(first.v, replay.v)
            @test isequal(first.scaled_multipliers,
                          replay.scaled_multipliers)
            @test scientific_sha256(first) == scientific_sha256(replay)
            @test length(scientific_sha256(first)) == 64
            @test first.work.operator_evaluations ==
                  (arm.persistent_state ? 200 : 100)
            @test first.work.total_operator_edge_visits ==
                  first.work.operator_evaluations * PLAN.edge_count *
                  (arm.persistent_state ? 5 : 3)
            @test first.work.diagnostic_evaluations == 1
            if arm.persistent_state
                @test length(first.v) == PLAN.edge_count
                @test length(first.scaled_multipliers) == PLAN.edge_count
                @test first.diagnostics.residual_inf !== nothing
            else
                @test isempty(first.v)
                @test isempty(first.scaled_multipliers)
                @test first.diagnostics.residual_inf === nothing
            end
            state_copy = scientific_state(first)
            state_copy.soft_output[1] += 1.0
            @test state_copy.soft_output != first.soft_output
            push!(hashes, scientific_sha256(first))
            outputs[label] = first.soft_output
        end
        @test length(unique(hashes)) == 4
        @test outputs["1000"] != outputs["1100"]
        @test outputs["1010"] != outputs["1110"]
    end

    @testset "complete analytical channel-evidence JVP" begin
        direction = [0.4, -0.3, 0.2, 0.1, -0.25, 0.15]
        epsilon = 1.0e-6
        for label in ("1000", "1010", "1100", "1110")
            arm = arm_from_label(label)
            analytic = decode_jvp(PLAN, LLR, direction, arm)
            direct = decode(PLAN, LLR, arm)
            @test isequal(analytic.soft_output, direct.soft_output)
            plus = decode(PLAN, LLR .+ epsilon .* direction, arm).soft_output
            minus = decode(PLAN, LLR .- epsilon .* direction, arm).soft_output
            numerical = (plus .- minus) ./ (2epsilon)
            @test analytic.tangent ≈ numerical atol=2e-7 rtol=2e-6
        end
    end

    @testset "bounded-input finite-state stress and no early exit" begin
        stress_llr = [20.0, -20.0, 0.0, 10.0, -10.0, 0.1]
        for label in ("1000", "1010", "1100", "1110")
            result = decode(PLAN, stress_llr, arm_from_label(label))
            @test result.diagnostics.updates == FROZEN_UPDATES
            @test result.diagnostics.finite
            @test all(isfinite, result.soft_output)
            @test all(value -> -1.0 <= value <= 1.0, result.soft_output)
        end

        initially_valid = fill(5.0, 6)
        @test syndrome_weight(PLAN, hard_decision(tanh.(initially_valid ./ 2))) == 0
        result = decode(PLAN, initially_valid, arm_from_label("1110"))
        @test result.diagnostics.updates == 100
        @test result.work.operator_evaluations == 200
    end
end
