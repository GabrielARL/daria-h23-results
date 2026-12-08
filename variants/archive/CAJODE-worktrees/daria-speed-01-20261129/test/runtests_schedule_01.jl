using Test

include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_schedule_01.jl"))

const Schedule01 = JointCBZTemporalSchedule01

function schedule_fixture()
    nbits = 6
    carriers = 3

    function local_problem()
        (; active=collect(1:carriers),
           fixed_symbols=zeros(ComplexF64, carriers),
           data_idx=collect(1:carriers),
           bit_indices=[1 3 5; 2 4 6],
           inner_mask=falses(nbits),
           inner_bits=falses(nbits),
           neighbor_idx=[1 2 3; 2 3 1],
           symbol_slots=collect(1:carriers),
           smooth_edges=Tuple{Int,Int}[])
    end

    C0 = Array{ComplexF64}(undef, 2, carriers, 2)
    C0[:, :, 1] .= ComplexF64[
        0.8+0.2im  -0.3+0.7im   0.5-0.1im;
        0.1-0.4im   0.6+0.3im  -0.2+0.9im
    ]
    C0[:, :, 2] .= ComplexF64[
        0.7+0.1im  -0.2+0.6im   0.4-0.2im;
        0.2-0.3im   0.5+0.4im  -0.1+0.8im
    ]
    y = ComplexF64[
         0.2-0.1im   0.3+0.2im;
        -0.7+0.4im  -0.5+0.1im;
         0.5+0.6im   0.4+0.7im
    ]
    checks = [[1, 2, 3, 4], [3, 4, 5, 6]]
    fixed = trues(nbits)
    fixed_bits = falses(nbits)
    problem = (; y, C0, nbits, variances=[1.3, 1.1],
        locals=[local_problem(), local_problem()], fixed, fixed_bits,
        code=(; check_vars=checks))

    jc = Schedule01.JC.Config(channel_smoothness_weight=0.0)
    robust = Schedule01.JR.RobustConfig(jc, Inf)
    prior = Schedule01.JT.TemporalPrior(
        ComplexF64[0.9+0.1im], Float64[0.25])
    config = Schedule01.JT.TemporalConfig(robust, prior)
    initial_b = zeros(Float64, nbits)
    (; problem, initial_C=copy(C0), initial_b, config)
end

@testset "DARIA-SCHEDULE-01 registered budget split" begin
    @test Schedule01.split_budget(50) == (k1=25, k2=25)
    @test Schedule01.split_budget(10) == (k1=5, k2=5)
    @test_throws ArgumentError Schedule01.split_budget(0)
end

@testset "DARIA-SCHEDULE-01 rejects an unregistered total budget" begin
    fixture = schedule_fixture()
    @test_throws ArgumentError Schedule01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        config=fixture.config, iterations=4, k1=1, k2=2,
        accept_word=_ -> false)
end

@testset "DARIA-SCHEDULE-01 budget exhaustion runs C/code/C/code" begin
    fixture = schedule_fixture()
    result = Schedule01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        config=fixture.config, iterations=4, k1=2, k2=2,
        accept_word=_ -> false)

    events = result.trace.schedule_events
    @test [event.event for event in events] ==
        [:channel, :code, :code, :channel, :code, :code]
    code_events = filter(event -> event.event === :code, events)
    channel_events = filter(event -> event.event === :channel, events)
    @test [event.phase for event in code_events] == [1, 1, 2, 2]
    @test [event.phase_step for event in code_events] == [1, 2, 1, 2]
    @test [event.code_steps_before for event in channel_events] == [0, 2]
    @test result.trace.iterations_run == 4
    @test result.trace.update_attempts == 4
    @test result.trace.channel_blocks_requested == 2
    @test result.trace.channel_blocks_run == 2
    @test length(result.trace.channel_updates) == 2
    @test result.termination_reason == :iteration_budget_exhausted
    @test result.numerical_status == :passed
end

@testset "DARIA-SCHEDULE-01 early acceptance skips midpoint C" begin
    fixture = schedule_fixture()
    result = Schedule01.solve(
        fixture.problem, fixture.initial_C, fixture.initial_b;
        config=fixture.config, iterations=4, k1=2, k2=2,
        accept_word=_ -> true)

    @test [event.event for event in result.trace.schedule_events] ==
        [:channel, :code]
    @test result.trace.iterations_run == 1
    @test result.trace.update_attempts == 1
    @test result.trace.channel_blocks_requested == 2
    @test result.trace.channel_blocks_run == 1
    @test length(result.trace.channel_updates) == 1
    @test result.accepted
    @test result.trace.first_accepted_iteration == 1
    @test result.termination_reason == :crc_accepted
    @test result.numerical_status == :passed
end
