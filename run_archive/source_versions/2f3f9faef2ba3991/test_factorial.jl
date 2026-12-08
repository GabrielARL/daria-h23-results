using Test
using LinearAlgebra

include(joinpath(@__DIR__, "factorial_solver.jl"))
using .CheckLocalFactorialAWGN
const FAC = CheckLocalFactorialAWGN
const CLP = FAC.CLP

checks = [collect(1:6), collect(1:6), collect(1:6)]
plan = CLP.prepare_plan(checks, 6)
llr = [0.31, -0.77, 1.13, -0.42, 0.58, -1.07]
rho = [3.0, 3.2, 2.9, 3.1]
gamma = [1.0, 1.1, 0.9, 1.2]

@testset "arm labels" begin
    @test [FAC.arm_label(FAC.arm_from_label(label)) for label in
           ("000", "001", "010", "011", "100", "101", "110", "111")] ==
          ["000", "001", "010", "011", "100", "101", "110", "111"]
    @test_throws ArgumentError FAC.arm_from_label("11")
    @test_throws ArgumentError FAC.arm_from_label("12x")
end

@testset "retained exact persistent operation is unchanged" begin
    arm = FAC.arm_from_label("111")
    schedule = FAC.scaled_schedule(rho, gamma, 1.2, arm)
    candidate = FAC.decode(plan, llr, schedule, arm)
    retained = CLP.forward(plan, CLP.AWGNLLRSignal(llr), schedule).output
    @test candidate.values == retained.values
    @test candidate.replicas == retained.replicas
    @test candidate.multipliers == retained.multipliers
end

@testset "finite local map is its independent proximal formula" begin
    source = [0.93, 0.12, 0.18, 0.07, 0.15, 0.11]
    replicas = zeros(18)
    multipliers = zeros(18)
    projection_input = zeros(6)
    projection_output = zeros(6)
    workspace = CLP.ProjectionWorkspace()
    rho_value = 3.0
    weight = 48.0
    FAC._local_map!(replicas, plan, source, multipliers, rho_value, false,
                    weight, projection_input, projection_output, workspace;
                    include_multiplier=false)
    projection = zeros(6)
    CLP.project_even!(projection, source, CLP.ProjectionWorkspace())
    expected = (rho_value .* source .+ 2weight .* projection) ./
               (rho_value + 2weight)
    @test replicas[1:6] == expected
    @test replicas[7:12] == expected
    @test replicas[13:18] == expected
    @test !CLP.parity_polytope_contains(replicas[1:6]; atol=1.0e-12)

    inside = fill(0.5, 6)
    @test CLP.parity_polytope_contains(inside; atol=1.0e-12)
    FAC._local_map!(replicas, plan, inside, multipliers, rho_value, false,
                    weight, projection_input, projection_output, workspace;
                    include_multiplier=false)
    @test replicas[1:6] ≈ inside atol=1.0e-14

    # The closed form tends to q as the finite weight vanishes and to the
    # exact projection as that weight grows.
    outside = copy(source)
    exact_projection = zeros(6)
    CLP.project_even!(exact_projection, outside, CLP.ProjectionWorkspace())
    FAC._local_map!(replicas, plan, outside, multipliers, rho_value, false,
                    1.0e-12, projection_input, projection_output, workspace;
                    include_multiplier=false)
    @test replicas[1:6] ≈ outside atol=1.0e-11
    FAC._local_map!(replicas, plan, outside, multipliers, rho_value, false,
                    1.0e12, projection_input, projection_output, workspace;
                    include_multiplier=false)
    @test replicas[1:6] ≈ exact_projection atol=1.0e-11
end

@testset "persistence-off returns a finite last ephemeral state" begin
    for label in ("000", "001", "100", "101")
        arm = FAC.arm_from_label(label)
        schedule = FAC.scaled_schedule(rho, gamma, 1.2, arm)
        result = FAC.decode(plan, llr, schedule, arm)
        @test all(isfinite, result.multipliers)
        @test length(result.multipliers) == plan.edge_count
        @test all(isfinite, result.values)
        @test all(value -> 0.0 <= value <= 1.0, result.values)
    end
end

@testset "persistence-off cannot carry a multiplier into later bits" begin
    arm = FAC.arm_from_label("101")
    schedule_a = FAC.scaled_schedule(rho, gamma, 1.2, arm)
    schedule_b = FAC.scaled_schedule(rho, [0.55, 1.35, 0.65, 1.45], 1.2, arm)
    result_a = FAC.decode(plan, llr, schedule_a, arm)
    result_b = FAC.decode(plan, llr, schedule_b, arm)
    # gamma changes the discarded/terminal ephemeral multiplier only.
    @test result_a.values == result_b.values
    @test result_a.replicas == result_b.replicas
    @test result_a.multipliers != result_b.multipliers
end

@testset "all eight arms replay exactly" begin
    for value in 0:7
        label = lpad(string(value; base=2), 3, '0')
        arm = FAC.arm_from_label(label)
        schedule = FAC.scaled_schedule(rho, gamma, 1.2, arm)
        first = FAC.decode(plan, llr, schedule, arm)
        replay = FAC.decode(plan, llr, schedule, arm)
        @test first.values == replay.values
        @test first.replicas == replay.replicas
        @test first.multipliers == replay.multipliers
        diagnostics = FAC.terminal_diagnostics(plan, llr, first, schedule, arm)
        @test isfinite(diagnostics.fractionality)
        @test isfinite(diagnostics.primal_rms)
        @test isfinite(diagnostics.soft_parity_distance)
        @test isfinite(diagnostics.replica_parity_distance)
    end
end


include(joinpath(@__DIR__, "run_factorial.jl"))
const RUN = RunCheckLocalFactorialAWGN

@testset "retuned selector tie breaks are frozen" begin
    @test RUN.tuning_score(11, 100, 1.25, 1.0, 1.0) <
          RUN.tuning_score(10, 0, 1.0, 1.0, 1.0)
    @test RUN.tuning_score(10, 5, 1.25, 1.0, 1.0) <
          RUN.tuning_score(10, 6, 1.0, 1.0, 1.0)
    @test RUN.tuning_score(10, 5, 1.0, 1.0, 1.0) <
          RUN.tuning_score(10, 5, 1.25, 1.0, 1.0)
    @test RUN.tuning_score(10, 5, 0.75, 1.0, 1.0) <
          RUN.tuning_score(10, 5, 1.25, 1.0, 1.0)
    @test isempty(intersect(Set(RUN.TUNING_FRAMES), Set(RUN.STRICT_FRAMES)))
end

@testset "binary-attraction switch changes only alpha" begin
    with_binary = FAC.scaled_schedule(rho, gamma, 1.2,
                                      FAC.arm_from_label("111"))
    without_binary = FAC.scaled_schedule(rho, gamma, 1.2,
                                         FAC.arm_from_label("011"))
    @test with_binary.rho == without_binary.rho
    @test with_binary.gamma == without_binary.gamma
    @test with_binary.tau == without_binary.tau
    @test with_binary.alpha == 0.8
    @test without_binary.alpha == 0.0
end

