using Test

include(joinpath(@__DIR__, "persistence_split_solver.jl"))
using .CheckLocalPersistenceSplitAWGN

const SPLIT = CheckLocalPersistenceSplitAWGN
const FAC = SPLIT.FAC
const CLP = SPLIT.CLP

checks = [collect(1:6), collect(1:6), collect(1:6)]
plan = CLP.prepare_plan(checks, 6)
llr = [0.31, -0.77, 1.13, -0.42, 0.58, -1.07]
rho = [3.0, 3.2, 2.9, 3.1]
gamma = [1.0, 1.1, 0.9, 1.2]
schedule = FAC.scaled_schedule(rho, gamma, 1.2,
                               FAC.arm_from_label("111"))

function independently_project(plan, bits, multipliers, rho;
                               include_multiplier)
    result = zeros(Float64, plan.edge_count)
    input = zeros(Float64, CLP.CHECK_DEGREE)
    output = similar(input)
    workspace = CLP.ProjectionWorkspace()
    for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CLP.CHECK_DEGREE
            edge = edge_start + local_index - 1
            input[local_index] = bits[plan.edge_bits[edge]]
            include_multiplier &&
                (input[local_index] += multipliers[edge] / rho)
        end
        CLP.project_even!(output, input, workspace)
        result[edge_start:(edge_start + CLP.CHECK_DEGREE - 1)] .= output
    end
    result
end

@testset "split labels" begin
    @test [SPLIT.arm_label(SPLIT.arm_from_label(label)) for label in
           ("Z0L0", "Z1L0", "Z0L1", "Z1L1")] ==
          ["Z0L0", "Z1L0", "Z0L1", "Z1L1"]
    @test_throws ArgumentError SPLIT.arm_from_label("Z2L0")
end

@testset "endpoint implementations are bit-for-bit identical" begin
    for (split_label, old_label) in (("Z0L0", "101"), ("Z1L1", "111"))
        arm = SPLIT.arm_from_label(split_label)
        explicit = SPLIT.decode_explicit(plan, llr, schedule, arm)
        old = FAC.decode(plan, llr, schedule, FAC.arm_from_label(old_label))
        routed = SPLIT.decode(plan, llr, schedule, arm)
        for field in (:values, :replicas, :multipliers)
            @test getproperty(explicit, field) == getproperty(old, field)
            @test getproperty(routed, field) == getproperty(old, field)
        end
    end
end

@testset "replica-only carry is an exact structural alias" begin
    for depth in 1:length(rho)
        local_schedule = FAC.scaled_schedule(rho[1:depth], gamma[1:depth],
                                             1.2,
                                             FAC.arm_from_label("111"))
        reset = SPLIT.decode_explicit(plan, llr, local_schedule,
                                      SPLIT.arm_from_label("Z0L0"))
        replica_only = SPLIT.decode_explicit(
            plan, llr, local_schedule, SPLIT.arm_from_label("Z1L0"))
        @test reset.values == replica_only.values
        @test reset.replicas == replica_only.replicas
        @test reset.multipliers == replica_only.multipliers
    end
end

@testset "multiplier-only state is retained but reset replica comes from bits" begin
    active_llr = [-5.0, 5.0, 5.0, 5.0, 5.0, 5.0]
    captured = SPLIT.decode_explicit(plan, active_llr, schedule,
        SPLIT.arm_from_label("Z0L1"); capture_trace=true)
    @test length(captured.trace) == length(schedule.rho)
    first_step, second_step = captured.trace[1], captured.trace[2]
    @test second_step.pre_multipliers == first_step.post_multipliers
    expected = independently_project(
        plan, second_step.pre_bits, second_step.pre_multipliers,
        schedule.rho[2]; include_multiplier=false)
    @test second_step.pre_replicas == expected
    @test any(!iszero, second_step.pre_multipliers)
    probe_replicas = fill(0.5, plan.edge_count)
    zeroed_bit_update = zeros(plan.nbits)
    retained_bit_update = zeros(plan.nbits)
    FAC._bit_update!(zeroed_bit_update, plan, zeros(plan.nbits),
                     probe_replicas, zeros(plan.edge_count), 3.0,
                     schedule.alpha)
    FAC._bit_update!(retained_bit_update, plan, zeros(plan.nbits),
                     probe_replicas, fill(0.2, plan.edge_count), 3.0,
                     schedule.alpha)
    @test retained_bit_update != zeroed_bit_update
end

@testset "replica-only state carries replicas and resets multipliers" begin
    captured = SPLIT.decode_explicit(plan, llr, schedule,
        SPLIT.arm_from_label("Z1L0"); capture_trace=true)
    first_step, second_step = captured.trace[1], captured.trace[2]
    @test second_step.pre_replicas == first_step.post_replicas
    @test all(iszero, second_step.pre_multipliers)
end

@testset "finite box output, exact local replicas, and replay" begin
    for label in ("Z0L0", "Z0L1", "Z1L1")
        arm = SPLIT.arm_from_label(label)
        first = SPLIT.decode(plan, llr, schedule, arm)
        replay = SPLIT.decode(plan, llr, schedule, arm)
        @test first.values == replay.values
        @test first.replicas == replay.replicas
        @test first.multipliers == replay.multipliers
        @test all(isfinite, first.values)
        @test all(value -> 0.0 <= value <= 1.0, first.values)
        for check in 1:plan.nchecks
            start = plan.check_offsets[check]
            local_replica =
                first.replicas[start:(start + CLP.CHECK_DEGREE - 1)]
            @test CLP.parity_polytope_contains(local_replica; atol=1.0e-12)
        end
        diagnostics = SPLIT.terminal_diagnostics(plan, llr, first,
                                                 schedule, arm)
        @test diagnostics.tie_count >= 0
        @test isfinite(diagnostics.primal_rms)
        @test isfinite(diagnostics.multiplier_rms)
    end
end

