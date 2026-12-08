using LinearAlgebra
using Random
using Test

BLAS.set_num_threads(1)

include(joinpath(@__DIR__, "smooth_exact_solver.jl"))
using .SmoothExactGBPEAWGN

function five_point_derivative(f, center; step=1.0e-5)
    (f(center - 2step) - 8f(center - step) +
     8f(center + step) - f(center + 2step)) / (12step)
end

const REGULAR_CHECKS = [collect(1:6) for _ in 1:3]
const PLAN = prepare_plan(REGULAR_CHECKS, 6)
const LLR = [0.6, -0.3, 0.9, -0.7, 0.2, -0.4]

function independent_even_patterns()
    columns = Vector{Float64}[]
    choices = ntuple(_ -> (1.0, -1.0), 6)
    for values in Iterators.product(choices...)
        prod(values) == 1.0 || continue
        push!(columns, collect(values))
    end
    hcat(columns...)
end

const INDEPENDENT_PATTERNS = independent_even_patterns()

function independent_dense_local(a, q=zeros(6))
    scores = vec(transpose(INDEPENDENT_PATTERNS) * a)
    weights = exp.(scores .- maximum(scores))
    probabilities = weights ./ sum(weights)
    z = INDEPENDENT_PATTERNS * probabilities
    centered = INDEPENDENT_PATTERNS .- reshape(z, :, 1)
    covariance = (centered .* reshape(probabilities, 1, :)) * centered'
    (; probabilities, z, covariance,
       covariance_action=covariance * q)
end

function independent_dense_operator(plan, llr, u, a, y, arm)
    schedule = frozen_schedule()
    x = tanh.(u)
    s = 1.0 .- x.^2
    wb = arm.binary_attraction ? schedule.binary_weight : 0.0
    gradient_u = s .* (-0.5 .* llr .- 4.0 .* wb .* x .* s)
    gradient_a = zeros(plan.edge_count)
    residual = zeros(plan.edge_count)
    for check in 1:plan.nchecks
        edges = plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
        local_stats = independent_dense_local(a[edges])
        q = Vector{Float64}(undef, 6)
        for (local_index, edge) in enumerate(edges)
            bit = plan.edge_bits[edge]
            residual[edge] = x[bit] - local_stats.z[local_index]
            q[local_index] = y[edge] + residual[edge]
            gradient_u[bit] += s[bit] * schedule.rho * q[local_index]
        end
        gradient_a[edges] .= -schedule.rho .* (local_stats.covariance * q)
    end
    (; gradient_u, gradient_a, residual)
end

function independent_one_update(plan, llr, u, arm)
    schedule = frozen_schedule()
    a = [u[plan.edge_bits[edge]] for edge in 1:plan.edge_count]
    y = zeros(plan.edge_count)
    first = independent_dense_operator(plan, llr, u, a, y, arm)
    u_hat = u .- schedule.eta_u .* first.gradient_u
    a_hat = a .- schedule.eta_a .* first.gradient_a
    y_hat = y .+ schedule.gamma .* first.residual
    second = independent_dense_operator(plan, llr, u_hat, a_hat, y_hat, arm)
    (; u=u .- schedule.eta_u .* second.gradient_u,
       local_parameters=a .- schedule.eta_a .* second.gradient_a,
       scaled_multipliers=y .+ schedule.gamma .* second.residual)
end

@testset "frozen G1 B/P E1 smooth exact-support solver" begin
    @testset "closed arm, graph, and schedule contract" begin
        for label in ("1001", "1011", "1101", "1111")
            @test arm_label(arm_from_label(label)) == label
        end
        @test_throws ArgumentError arm_from_label("0001")
        @test_throws ArgumentError arm_from_label("1010")
        @test_throws ArgumentError arm_from_label("1110")

        schedule = frozen_schedule()
        @test schedule.updates == 100
        @test schedule.binary_weight == 0.2
        @test schedule.eta_u == 1 / 32
        @test schedule.eta_a == 1 / 32
        @test schedule.rho == 4.0
        @test schedule.gamma == 1 / 4
        @test schedule.initialization_scale == 0.5
        @test EXPERIMENT_ID ==
              "RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001"

        @test PLAN.nbits == 6
        @test PLAN.nchecks == 3
        @test PLAN.edge_count == 18
        @test PLAN.variable_degrees == fill(3, 6)
        @test_throws ArgumentError prepare_plan([[1, 2, 3]], 3)
        @test_throws ArgumentError prepare_plan([collect(1:6)], 6)
        @test_throws ArgumentError prepare_plan(
            [[1, 1, 2, 3, 4, 5]], 5; require_regular_3_6=false)
        @test_throws ArgumentError decode(
            PLAN, fill(20.0001, 6), arm_from_label("1001"))
    end

    @testset "all and only the 32 even sign patterns" begin
        patterns = even_patterns()
        @test size(patterns) == (6, 32)
        @test length(unique(eachcol(patterns))) == 32
        expected_masks = [mask for mask in 0:63 if iseven(count_ones(mask))]
        expected = Matrix{Float64}(undef, 6, 32)
        for (column, mask) in enumerate(expected_masks), local_index in 1:6
            expected[local_index, column] =
                ((mask >> (local_index - 1)) & 1) == 0 ? 1.0 : -1.0
        end
        @test patterns == expected
        @test patterns == INDEPENDENT_PATTERNS
        for pattern in eachcol(patterns)
            @test all(value -> value == -1.0 || value == 1.0, pattern)
            @test prod(pattern) == 1.0
        end
        for mask in 0:63
            isodd(count_ones(mask)) || continue
            odd_pattern = [((mask >> (local_index - 1)) & 1) == 0 ?
                           1.0 : -1.0 for local_index in 1:6]
            @test !any(column -> column == odd_pattern, eachcol(patterns))
        end
    end

    @testset "gate 02: production kernel against independent dense enumeration" begin
        rng = MersenneTwister(20261112)
        fields = (
            zeros(6),
            fill(0.35, 6),
            randn(rng, 6),
            [12.0, -11.0, 9.0, -8.0, 6.0, -5.0],
        )
        directions = (
            [0.4, -0.2, 0.7, -0.6, 0.1, -0.3],
            zeros(6),
            randn(rng, 6),
            [-0.5, 0.25, 0.125, -0.75, 0.4, 0.2],
        )
        for (a, q) in zip(fields, directions)
            production = production_local_statistics(a, q)
            reference = independent_dense_local(a, q)
            @test isapprox(production.probabilities, reference.probabilities;
                           atol=3e-16, rtol=3e-15)
            @test production.z ≈ reference.z atol=5e-16 rtol=3e-15
            @test isapprox(production.covariance_action,
                           reference.covariance_action;
                           atol=2e-15, rtol=2e-14)
        end
    end

    @testset "exact local support and exponential-family covariance" begin
        rng = MersenneTwister(20261111)
        for a in (zeros(6), randn(rng, 6),
                  [8.0, -7.0, 6.0, -5.0, 4.0, -3.0])
            stats = local_even_statistics(a)
            @test sum(stats.probabilities) ≈ 1.0 atol=3e-15 rtol=0.0
            @test stats.minimum_even_weight >= 0.0
            @test stats.maximum_even_weight <= 1.0
            @test stats.entropy >= 0.0
            @test parity_polytope_max_violation(stats.z) <= 2e-14
            @test stats.covariance ≈ stats.covariance' atol=2e-15 rtol=0.0
            @test minimum(eigvals(Symmetric(stats.covariance))) >= -2e-14
            for coordinate in 1:6
                numerical = Vector{Float64}(undef, 6)
                for output in 1:6
                    numerical[output] = five_point_derivative(a[coordinate]) do replacement
                        trial = copy(a)
                        trial[coordinate] = replacement
                        local_even_statistics(trial).z[output]
                    end
                end
                @test isapprox(stats.covariance[:, coordinate], numerical;
                               atol=2e-9, rtol=2e-8)
            end
        end
        uniform = local_even_statistics(zeros(6))
        @test uniform.z == zeros(6)
        @test isapprox(uniform.covariance, Matrix{Float64}(I, 6, 6);
                       atol=2e-15, rtol=0.0)
        @test uniform.entropy ≈ log(32.0) atol=2e-15 rtol=0.0
    end

    @testset "channel-conditioned initialization" begin
        u = [0.1, -0.2, 0.3, -0.4, 0.5, -0.6]
        a = initialize_local_parameters(PLAN, u)
        @test length(a) == PLAN.edge_count
        for edge in 1:PLAN.edge_count
            @test a[edge] == u[PLAN.edge_bits[edge]]
        end
        first = local_even_statistics(a[1:6])
        direct_scores = [dot(pattern, u) for pattern in eachcol(even_patterns())]
        weights = exp.(direct_scores .- maximum(direct_scores))
        weights ./= sum(weights)
        @test first.probabilities ≈ weights atol=3e-16 rtol=2e-15
    end

    @testset "augmented objective and exact analytical partial derivatives" begin
        u = [0.0, -0.25, 0.4, 0.7, -0.15, 0.3]
        a = collect(range(-0.45, 0.4; length=PLAN.edge_count))
        a[1] = 0.0
        a[2] = 0.0
        y = collect(range(-0.2, 0.25; length=PLAN.edge_count))

        for label in ("1001", "1011", "1101", "1111")
            arm = arm_from_label(label)
            evaluated = augmented_gradient(PLAN, LLR, u, a, y, arm)
            @test evaluated.scaled_gradient_u ≈
                  PLAN.nbits .* evaluated.gradient_u atol=2e-15 rtol=0.0
            @test evaluated.scaled_gradient_a ≈
                  PLAN.nbits .* evaluated.gradient_a atol=2e-15 rtol=0.0
            @test isapprox(evaluated.gradient_y,
                  (FROZEN_RHO / PLAN.nbits) .* evaluated.residual;
                  atol=2e-15, rtol=0.0)
            @test isapprox(evaluated.augmented_objective,
                  evaluated.objective + sum(values(evaluated.consensus_terms));
                  atol=2e-15, rtol=0.0)
            @test evaluated.exact_support_max_violation <= 2e-14
            @test evaluated.local_weight_sum_error <= 3e-15
            @test evaluated.minimum_even_weight >= 0.0
            @test evaluated.maximum_even_weight <= 1.0
            @test evaluated.minimum_local_entropy >= 0.0
            @test evaluated.maximum_local_entropy <= log(32.0) + 2e-15

            for bit in eachindex(u)
                numerical = five_point_derivative(u[bit]) do replacement
                    trial = copy(u)
                    trial[bit] = replacement
                    augmented_gradient(
                        PLAN, LLR, trial, a, y, arm).augmented_objective
                end
                @test isapprox(evaluated.gradient_u[bit], numerical;
                               atol=4e-10, rtol=4e-9)
            end
            for edge in eachindex(a)
                numerical = five_point_derivative(a[edge]) do replacement
                    trial = copy(a)
                    trial[edge] = replacement
                    augmented_gradient(
                        PLAN, LLR, u, trial, y, arm).augmented_objective
                end
                @test isapprox(evaluated.gradient_a[edge], numerical;
                               atol=5e-10, rtol=5e-9)
            end
            for edge in (1, 2, 7, PLAN.edge_count)
                numerical = five_point_derivative(y[edge]) do replacement
                    trial = copy(y)
                    trial[edge] = replacement
                    augmented_gradient(
                        PLAN, LLR, u, a, trial, arm).augmented_objective
                end
                @test isapprox(evaluated.gradient_y[edge], numerical;
                               atol=3e-10, rtol=3e-9)
            end
        end

        without_binary = augmented_gradient(
            PLAN, LLR, u, a, y, arm_from_label("1001"))
        with_binary = augmented_gradient(
            PLAN, LLR, u, a, y, arm_from_label("1101"))
        @test without_binary.terms.binary == 0.0
        @test with_binary.terms.binary > 0.0
    end

    @testset "gate 06: independent one-update predictor-corrector oracle" begin
        u0 = 0.5 .* LLR
        for label in ("1001", "1011", "1101", "1111")
            arm = arm_from_label(label)
            production = one_update(PLAN, LLR, u0, arm)
            reference = independent_one_update(PLAN, LLR, u0, arm)
            @test production.u ≈ reference.u atol=1e-12 rtol=0.0
            expected_predictor =
                u0 .- FROZEN_ETA_U .* independent_dense_operator(
                    PLAN, LLR, u0,
                    initialize_local_parameters(PLAN, u0),
                    zeros(PLAN.edge_count), arm).gradient_u
            @test isapprox(production.predictor.u, expected_predictor;
                           atol=1e-12, rtol=0.0)
            if arm.persistent_state
                @test production.local_parameters ≈
                      reference.local_parameters atol=1e-12 rtol=0.0
                @test production.scaled_multipliers ≈
                      reference.scaled_multipliers atol=1e-12 rtol=0.0
            else
                @test isempty(production.local_parameters)
                @test isempty(production.scaled_multipliers)
            end
        end
    end

    @testset "gate 09: reset independence and persistent-state carry" begin
        u0 = 0.5 .* LLR
        poison_a = collect(range(-40.0, 35.0; length=PLAN.edge_count))
        poison_y = collect(range(25.0, -30.0; length=PLAN.edge_count))
        for label in ("1001", "1101")
            arm = arm_from_label(label)
            clean = one_update(PLAN, LLR, u0, arm)
            poisoned = one_update(PLAN, LLR, u0, arm;
                local_parameters=poison_a, scaled_multipliers=poison_y)
            @test isequal(clean.u, poisoned.u)
            @test isempty(poisoned.local_parameters)
            @test isempty(poisoned.scaled_multipliers)
        end
        for label in ("1011", "1111")
            arm = arm_from_label(label)
            clean = one_update(PLAN, LLR, u0, arm)
            poisoned = one_update(PLAN, LLR, u0, arm;
                local_parameters=poison_a, scaled_multipliers=poison_y)
            @test clean.u != poisoned.u
            @test clean.local_parameters != poisoned.local_parameters
            @test clean.scaled_multipliers != poisoned.scaled_multipliers
        end
    end

    @testset "fixed execution, persistence, work, and replay" begin
        hashes = String[]
        trajectory_hashes = String[]
        outputs = Dict{String,Vector{Float64}}()
        for label in ("1001", "1011", "1101", "1111")
            arm = arm_from_label(label)
            first = decode(PLAN, LLR, arm)
            replay = decode(PLAN, LLR, arm)
            @test first.diagnostics.updates == 100
            @test first.diagnostics.finite
            @test first.diagnostics.exact_support_max_violation <= 2e-14
            @test first.diagnostics.local_weight_sum_error <= 3e-15
            @test first.diagnostics.minimum_even_weight >= 0.0
            @test first.diagnostics.maximum_even_weight <= 1.0
            @test first.diagnostics.minimum_local_entropy >= 0.0
            @test first.diagnostics.maximum_local_entropy <= log(32.0) + 2e-15
            @test isequal(first.soft_output, replay.soft_output)
            @test isequal(first.u, replay.u)
            @test isequal(first.local_parameters, replay.local_parameters)
            @test isequal(first.scaled_multipliers,
                          replay.scaled_multipliers)
            @test first.trajectory_sha256 == replay.trajectory_sha256
            @test length(first.trajectory_sha256) == 64
            @test scientific_sha256(first) == scientific_sha256(replay)
            @test length(scientific_sha256(first)) == 64
            @test first.work.operator_evaluations == 200
            @test first.work.pattern_count == 32
            @test first.work.pattern_score_evaluations ==
                  200 * PLAN.nchecks * 32
            @test first.work.bit_coordinate_evaluations == 200 * PLAN.nbits
            @test first.work.edge_coordinate_evaluations ==
                  200 * PLAN.edge_count
            @test first.work.check_evaluations == 200 * PLAN.nchecks
            @test first.work.even_pattern_evaluations ==
                  first.work.pattern_score_evaluations
            @test first.work.softmax_exponential_evaluations ==
                  first.work.pattern_score_evaluations
            @test first.work.softmax_normalizations == 200 * PLAN.nchecks
            @test first.work.diagnostic_evaluations == 1
            if arm.persistent_state
                @test length(first.local_parameters) == PLAN.edge_count
                @test length(first.scaled_multipliers) == PLAN.edge_count
                @test first.diagnostics.max_abs_local_parameter !== nothing
            else
                @test isempty(first.local_parameters)
                @test isempty(first.scaled_multipliers)
                @test first.diagnostics.max_abs_local_parameter === nothing
            end
            state_copy = scientific_state(first)
            state_copy.soft_output[1] += 1.0
            @test state_copy.soft_output != first.soft_output
            push!(hashes, scientific_sha256(first))
            push!(trajectory_hashes, first.trajectory_sha256)
            outputs[label] = first.soft_output
        end
        @test length(unique(hashes)) == 4
        @test length(unique(trajectory_hashes)) == 4
        @test outputs["1001"] != outputs["1101"]
        @test outputs["1011"] != outputs["1111"]
    end

    @testset "gate 07: analytical depth-five and depth-100 pullbacks" begin
        direction = [0.4, -0.3, 0.2, 0.1, -0.25, 0.15]
        epsilon = 1.0e-6
        for label in ("1001", "1011", "1101", "1111")
            arm = arm_from_label(label)
            for depth in (5, 100)
                analytic = decode_jvp_depth(
                    PLAN, LLR, direction, arm, depth)
                direct = decode_soft_depth(PLAN, LLR, arm, depth)
                @test isequal(analytic.soft_output, direct)
                plus = decode_soft_depth(
                    PLAN, LLR .+ epsilon .* direction, arm, depth)
                minus = decode_soft_depth(
                    PLAN, LLR .- epsilon .* direction, arm, depth)
                numerical = (plus .- minus) ./ (2epsilon)
                @test analytic.tangent ≈ numerical atol=3e-7 rtol=3e-6
                if depth == 100
                    @test isequal(analytic.soft_output,
                                  decode(PLAN, LLR, arm).soft_output)
                    @test isequal(analytic.tangent,
                                  decode_jvp(PLAN, LLR, direction,
                                             arm).tangent)
                end
            end
        end
    end

    @testset "bounded-input stress and fixed update count" begin
        stress_llr = [20.0, -20.0, 0.0, 10.0, -10.0, 0.1]
        for label in ("1001", "1011", "1101", "1111")
            result = decode(PLAN, stress_llr, arm_from_label(label))
            @test result.diagnostics.updates == FROZEN_UPDATES
            @test result.diagnostics.finite
            @test result.diagnostics.exact_support_max_violation <= 1e-10
            @test all(isfinite, result.soft_output)
            @test all(value -> -1.0 <= value <= 1.0, result.soft_output)
        end

        initially_valid = fill(5.0, 6)
        @test syndrome_weight(
            PLAN, hard_decision(tanh.(initially_valid ./ 2))) == 0
        result = decode(PLAN, initially_valid, arm_from_label("1111"))
        @test result.diagnostics.updates == 100
        @test result.work.operator_evaluations == 200
    end

    @testset "gate 11: truth-like and scoring fixture firewall" begin
        truth_like = (
            transmitted_word=falses(PLAN.nbits),
            information_bits=falses(3),
            scorer=(estimate -> count(estimate)),
        )
        altered_truth_like = (
            transmitted_word=trues(PLAN.nbits),
            information_bits=trues(3),
            scorer=(_ -> -999),
        )
        arm = arm_from_label("1111")
        baseline = decode(PLAN, LLR, arm)
        @test_throws MethodError decode(PLAN, LLR, arm, truth_like)
        @test_throws MethodError decode(PLAN, LLR, arm, altered_truth_like)
        replay = decode(PLAN, LLR, arm)
        @test baseline.trajectory_sha256 == replay.trajectory_sha256
        state = scientific_state(baseline)
        @test !hasproperty(state, :transmitted_word)
        @test !hasproperty(state, :information_bits)
        @test !hasproperty(state, :scorer)
    end

    @testset "gate 13: graph-dependent work counters double" begin
        doubled_checks = vcat(REGULAR_CHECKS,
            [[bit + 6 for bit in check] for check in REGULAR_CHECKS])
        doubled_plan = prepare_plan(doubled_checks, 12)
        doubled_llr = vcat(LLR, LLR)
        for label in ("1001", "1011")
            single = decode(PLAN, LLR, arm_from_label(label)).work
            doubled = decode(
                doubled_plan, doubled_llr, arm_from_label(label)).work
            @test doubled.operator_evaluations == single.operator_evaluations
            @test doubled.pattern_count == single.pattern_count
            for field in (
                :pattern_score_evaluations,
                :pattern_coordinate_visits,
                :consensus_edge_visits,
                :covariance_action_coordinate_visits,
                :bit_coordinate_evaluations,
                :edge_coordinate_evaluations,
                :check_evaluations,
                :even_pattern_evaluations,
                :softmax_exponential_evaluations,
                :softmax_normalizations,
                :diagnostic_bit_coordinate_evaluations,
                :diagnostic_edge_coordinate_evaluations,
                :diagnostic_check_evaluations,
                :diagnostic_even_pattern_evaluations,
                :scalar_state_updates,
            )
                @test getproperty(doubled, field) ==
                      2 * getproperty(single, field)
            end
        end
    end
end
