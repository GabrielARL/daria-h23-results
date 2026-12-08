using Test
using LinearAlgebra
using Random

include(joinpath(@__DIR__, "..", "rq3_gbpe_smooth_exact_awgn_001",
                 "smooth_exact_solver.jl"))
include(joinpath(@__DIR__, "smooth_metric_solver.jl"))

const Retained = SmoothExactGBPEAWGN
const Metric = SmoothMetricGBPEAWGN

function enumerated_statistics(a, q)
    patterns = hcat(([
        ((mask >> (local_index - 1)) & 1) == 0 ? 1.0 : -1.0
        for local_index in 1:Metric.CHECK_DEGREE
    ] for mask in 0:((1 << Metric.CHECK_DEGREE) - 1)
      if iseven(count_ones(mask)))...)
    scores = transpose(patterns) * a
    weights = exp.(scores .- maximum(scores))
    probabilities = weights ./ sum(weights)
    z = patterns * probabilities
    covariance = patterns * Diagonal(probabilities) * transpose(patterns) -
                 z * transpose(z)
    (; z, covariance_action=covariance * q, covariance_trace=tr(covariance))
end

function oracle_operator(llr, u, a, y, label)
    x = tanh.(u)
    s = 1.0 .- x.^2
    bracket = -0.5 .* llr .-
              4.0 .* Metric.FROZEN_BINARY_WEIGHT .* x .* s
    residual = zeros(18)
    local_direction = zeros(18)
    for check in 1:3
        first_edge = 6(check - 1) + 1
        edges = first_edge:(first_edge + 5)
        local_a = a[edges]
        local_bits = CHECKS[check]
        first_statistics = enumerated_statistics(local_a, zeros(6))
        local_residual = x[local_bits] - first_statistics.z
        local_q = y[edges] + local_residual
        statistics = enumerated_statistics(local_a, local_q)
        residual[edges] = local_residual
        for local_index in 1:6
            bracket[local_bits[local_index]] +=
                Metric.FROZEN_RHO * local_q[local_index]
        end
        local_direction[edges] = Metric.FROZEN_RHO .* (
            label[2] == 'E' ? statistics.covariance_action : local_q)
    end
    shared_direction = label[1] == 'E' ? s .* bracket : bracket
    (; shared_direction, local_direction, residual)
end

function oracle_one_update(llr, label)
    u = Metric.INITIALIZATION_SCALE .* llr
    a = vcat((u[check] for check in CHECKS)...)
    y = zeros(18)
    first = oracle_operator(llr, u, a, y, label)
    u_hat = u - Metric.FROZEN_ETA_U .* first.shared_direction
    a_hat = a + Metric.FROZEN_ETA_A .* first.local_direction
    y_hat = y + Metric.FROZEN_GAMMA .* first.residual
    second = oracle_operator(llr, u_hat, a_hat, y_hat, label)
    tanh.(u - Metric.FROZEN_ETA_U .* second.shared_direction)
end

const CHECKS = [collect(1:6), collect(1:6), collect(1:6)]
const METRIC_PLAN = Metric.prepare_plan(CHECKS, 6)
const RETAINED_PLAN = Retained.prepare_plan(CHECKS, 6)

@testset "linear even-parity kernel" begin
    Random.seed!(0x6b7065)
    for scale in (0.01, 1.0, 20.0)
        a = scale .* randn(6)
        q = randn(6)
        expected = enumerated_statistics(a, q)
        actual = Metric.even_parity_statistics_linear(a, q)
        @test actual.z ≈ expected.z atol=2e-12 rtol=2e-12
        @test isapprox(actual.covariance_action,
                       expected.covariance_action; atol=2e-11, rtol=2e-11)
        @test isapprox(actual.covariance_trace,
                       expected.covariance_trace; atol=2e-11, rtol=2e-11)
    end

    odd_direction = [0.7, -0.2, 1.1, -0.5, 0.3, 0.9]
    for magnitude in (8.0, 12.0, 18.0, 20.0)
        a = [magnitude, magnitude, magnitude,
             magnitude, magnitude, -magnitude]
        expected = enumerated_statistics(a, odd_direction)
        actual = Metric.even_parity_statistics_linear(a, odd_direction)
        @test isapprox(actual.z, expected.z; atol=2e-10, rtol=2e-10)
        @test isapprox(actual.covariance_action,
                       expected.covariance_action; atol=2e-10, rtol=2e-10)
    end

    # The log-domain recurrence remains defined for an overwhelmingly likely
    # odd unconstrained sign pattern, where product-of-tanh formulas can round
    # their conditioning denominator to zero.
    for a in ([20.0, 20, 20, 20, 20, -20],
              [1000.0, 1000, 1000, 1000, 1000, -1000])
        actual = Metric.even_parity_statistics_linear(a, ones(6))
        @test all(isfinite, actual.z)
        @test all(isfinite, actual.covariance_action)
        @test actual.covariance_trace >= 0.0
    end
end

@testset "EE reproduces the retained forward map" begin
    llr = [1.0, -0.5, 0.2, -1.1, 0.7, -0.3]
    retained_arm = Retained.arm_from_label("1111")
    metric_arm = Metric.arm_from_label("EE")
    for depth in (0, 1, 3, 100)
        retained = Retained.decode_soft_depth(
            RETAINED_PLAN, llr, retained_arm, depth)
        metric = Metric.decode_soft_depth(METRIC_PLAN, llr, metric_arm, depth)
        @test metric ≈ retained atol=4e-14 rtol=4e-14
    end
end

@testset "independent one-update metric oracle" begin
    llr = [1.0, -0.5, 0.2, -1.1, 0.7, -0.3]
    for label in ("EE", "NE", "EN", "NN")
        actual = Metric.decode_soft_depth(
            METRIC_PLAN, llr, Metric.arm_from_label(label), 1)
        expected = oracle_one_update(llr, label)
        @test actual ≈ expected atol=3e-14 rtol=3e-14
    end
end

@testset "all metric arms execute the frozen map" begin
    llr = [1.0, -0.5, 0.2, -1.1, 0.7, -0.3]
    for label in ("EE", "NE", "EN", "NN")
        arm = Metric.arm_from_label(label)
        result = Metric.decode(METRIC_PLAN, llr, arm)
        replay = Metric.decode(METRIC_PLAN, llr, arm)
        @test Metric.arm_label(result.arm) == label
        @test result.diagnostics.updates == 100
        @test result.diagnostics.finite
        @test result.diagnostics.exact_support_max_violation <= 2e-14
        @test result.diagnostics.consensus_residual_inf >= 0.0
        @test result.diagnostics.consensus_residual_rms >= 0.0
        @test 0.0 <= result.diagnostics.minimum_shared_s <= 1.0
        @test result.diagnostics.minimum_covariance_trace >= -2e-14
        @test result.diagnostics.covariance_attenuation_norm_ratio >= 0.0
        @test result.soft_output == replay.soft_output
        @test result.trajectory_sha256 == replay.trajectory_sha256
        @test Metric.scientific_sha256(result) ==
              Metric.scientific_sha256(replay)
        @test result.work.operator_evaluations == 200
        @test result.work.diagnostic_evaluations == 1
        @test result.work.core_check_evaluations == 600
        @test result.work.diagnostic_check_evaluations == 3
        @test result.work.pairwise_logadd_calls == 12 * 6 * 603
        @test result.work.parity_branch_contributions == 24 * 6 * 603
        @test result.work.enumerated_pattern_evaluations == 0
        @test result.work.core_consensus_edge_visits == 200 * 18
        @test result.work.diagnostic_consensus_edge_visits == 18
        @test result.work.consensus_edge_visits == 201 * 18
        @test result.work.core_bit_coordinate_evaluations == 200 * 6
        @test result.work.diagnostic_bit_coordinate_evaluations == 6
        @test result.work.bit_coordinate_evaluations == 201 * 6
    end
end

@testset "natural-local analytical derivatives" begin
    Random.seed!(0x766a70)
    llr = randn(6)
    direction = randn(6)
    terminal_adjoint = randn(6)
    epsilon = 1e-6
    for label in ("EN", "NN"), depth in (0, 1, 3, 100)
        arm = Metric.arm_from_label(label)
        jvp = Metric.decode_jvp_depth(
            METRIC_PLAN, llr, direction, arm, depth)
        plus = Metric.decode_soft_depth(
            METRIC_PLAN, llr .+ epsilon .* direction, arm, depth)
        minus = Metric.decode_soft_depth(
            METRIC_PLAN, llr .- epsilon .* direction, arm, depth)
        finite_difference = (plus .- minus) ./ (2epsilon)
        @test jvp.tangent ≈ finite_difference atol=3e-8 rtol=3e-7

        vjp = Metric.decode_vjp_depth(
            METRIC_PLAN, llr, terminal_adjoint, arm, depth)
        @test isapprox(dot(terminal_adjoint, jvp.tangent),
                       dot(vjp.llr_adjoint, direction);
                       atol=2e-10, rtol=2e-10)
        @test all(isfinite, vjp.llr_adjoint)
        @test all(isfinite, values(vjp.parameter_adjoint))
    end
end

@testset "schedule-parameter reverse derivative" begin
    Random.seed!(0x706172)
    llr = randn(6)
    terminal_adjoint = randn(6)
    depth = 3
    schedule = Metric.frozen_schedule()
    values0 = [schedule.eta_u, schedule.eta_a,
               schedule.rho, schedule.gamma]
    names = (:eta_u, :eta_a, :rho, :gamma)
    function replaced_schedule(values)
        Metric.MetricSchedule(
            schedule.updates, schedule.binary_weight,
            values[1], values[2], values[3], values[4],
            schedule.initialization_scale)
    end
    epsilon = 1e-6
    for label in ("EN", "NN")
        arm = Metric.arm_from_label(label)
        reverse = Metric.decode_vjp_depth(
            METRIC_PLAN, llr, terminal_adjoint, arm, depth; schedule)
        for parameter in eachindex(values0)
            values_plus = copy(values0)
            values_minus = copy(values0)
            values_plus[parameter] += epsilon
            values_minus[parameter] -= epsilon
            plus = Metric.decode_soft_depth(
                METRIC_PLAN, llr, arm, depth;
                schedule=replaced_schedule(values_plus))
            minus = Metric.decode_soft_depth(
                METRIC_PLAN, llr, arm, depth;
                schedule=replaced_schedule(values_minus))
            finite_difference = dot(terminal_adjoint, plus - minus) / (2epsilon)
            analytical = getproperty(reverse.parameter_adjoint, names[parameter])
            @test analytical ≈ finite_difference atol=2e-8 rtol=2e-7
        end
    end
end

@testset "depth-100 boundary stress" begin
    llr = [20.0, 20, 20, 20, 20, -20]
    for label in ("EN", "NN")
        arm = Metric.arm_from_label(label)
        jvp = Metric.decode_jvp_depth(
            METRIC_PLAN, llr, ones(6), arm, 100)
        reverse = Metric.decode_vjp_depth(
            METRIC_PLAN, llr, ones(6), arm, 100)
        @test all(isfinite, jvp.soft_output)
        @test all(isfinite, jvp.tangent)
        @test all(isfinite, reverse.llr_adjoint)
        @test isapprox(sum(jvp.tangent), sum(reverse.llr_adjoint);
                       atol=2e-10, rtol=2e-10)
    end
end
