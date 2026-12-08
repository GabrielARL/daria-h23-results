using LinearAlgebra
using SparseArrays
using Test

include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_channel_pcg_01.jl"))

const Candidate = JointCBZTemporalChannelPCG01
const S6 = Candidate.S6

function channel_pcg_fixture()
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
           smooth_edges=[(1, 2), (2, 3)])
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
    fixed_bits = BitVector([false, true, false, true, false, true])
    problem = (; y, C0, nbits, variances=[1.3, 1.1],
        locals=[local_problem(), local_problem()], fixed, fixed_bits,
        code=(; check_vars=checks))
    jc = S6.JC.Config(expected_variance_weight=0.8,
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        beta=0.8, rho=3.0)
    robust = S6.JR.RobustConfig(jc, 0.9)
    prior = S6.JT.TemporalPrior(
        ComplexF64[0.9+0.1im], Float64[0.25])
    config = S6.JT.TemporalConfig(robust, prior)
    initial_b = Float64.(fixed_bits)
    plan = S6.JC.prepare(checks, nbits)
    (; problem, initial_C=copy(C0), initial_b, config, plan)
end

function maximum_coordinate_error(left, right)
    isempty(left) && return 0.0
    maximum(abs.(left .- right))
end

@testset "DARIA-CHANNEL-PCG-01 one-step work is exact" begin
    normal = sparse(ComplexF64[
        4.0+0.0im  1.0+0.5im;
        1.0-0.5im  3.0+0.0im
    ])
    rhs = ComplexF64[1.0+2.0im, -0.5+0.25im]
    system = (; normal, rhs, variable_count=2,
        symbol_counts=[2], offsets=[0, 2])
    factor = cholesky(Hermitian(normal); check=true)
    cache = Candidate.SolveCache()
    probe = Candidate._pcg_probe!(cache, system, factor,
        zeros(ComplexF64, 2), 1e-10)

    @test probe.accepted
    @test probe.iterations == 1
    @test probe.preconditioner_applications == 1
    @test probe.matrix_vector_products == 3
    @test cache.counters.pcg_iterations == 1
    @test cache.counters.preconditioner_applications == 1
    @test cache.counters.matrix_vector_products == 3
    @test probe.blocks.maximum_relative_kkt <= 1e-10
end

@testset "DARIA-CHANNEL-PCG-01 converges and matches the direct block" begin
    fixture = channel_pcg_fixture()
    (; problem, initial_C, initial_b, config, plan) = fixture
    common = (; plan, config, iterations=2,
        channel_kkt_tolerance=1e-10,
        nonincrease_tolerance=1e-10,
        accept_word=word -> false,
        early_stop_on_accepted=false,
        audit_systems=false)

    reference = S6.solve(problem, initial_C, initial_b; common...)
    cache = Candidate.SolveCache()
    result = Candidate.solve(problem, initial_C, initial_b;
        common..., cache)
    system = Candidate.cached_system(cache)
    direct = cholesky(Hermitian(system.normal); check=true) \ system.rhs
    gathered = result.state.C[system.global_indices]
    record = Candidate.pcg_record(cache)
    second = result.trace.updates[2]

    @test result.numerical_status == :passed
    @test result.trace.updates[1].pcg_attempted == false
    @test result.trace.updates[1].pcg_preconditioner_applications == 0
    @test result.trace.updates[1].pcg_matrix_vector_products == 0
    @test second.pcg_attempted
    @test second.pcg_accepted
    @test second.pcg_iterations <= Candidate.PCG_CAP
    @test second.pcg_preconditioner_applications == second.pcg_iterations
    @test second.pcg_matrix_vector_products == second.pcg_iterations + 2
    @test second.fallback_reason === nothing
    @test !second.direct_fallback
    @test second.maximum_relative_kkt <= 1e-10
    @test maximum_coordinate_error(gathered, direct) <= 1e-8
    @test maximum_coordinate_error(result.state.C, reference.state.C) <= 1e-8
    @test isequal(result.state.b, reference.state.b)
    @test isequal(result.state.x, reference.state.x)
    @test isequal(result.state.parity.z, reference.state.parity.z)
    @test isequal(result.state.parity.dual, reference.state.parity.dual)
    @test isequal(result.word, reference.word)
    @test isequal(result.hard_word_history, reference.hard_word_history)
    @test eltype(system.normal) == ComplexF64
    @test ishermitian(Matrix(system.normal))
    @test record.channel_blocks == 2
    @test record.initial_direct_solves == 1
    @test record.direct_solves == 1
    @test record.pcg_attempts == 1
    @test record.pcg_accepted == 1
    @test record.direct_fallbacks == 0
    @test record.preconditioner_applications ==
        second.pcg_preconditioner_applications
    @test record.matrix_vector_products ==
        second.pcg_matrix_vector_products
    @test record.completed_probe_preconditioner_applications ==
        second.pcg_preconditioner_applications
    @test record.completed_probe_matrix_vector_products ==
        second.pcg_matrix_vector_products
    @test record.preconditioner_work_accounting_passed
    @test record.matrix_vector_work_accounting_passed
    @test record.integrity_passed
    @test result.pcg_counters == record
    @test Candidate.cache_record(cache).numeric_factorizations ==
        record.direct_solves

    objective_fallback = Candidate._objective_fallback!(problem,
        result.state, cache, second, (; passed=false, finite=true);
        kkt_tolerance=1e-10)
    fallback_record = Candidate.pcg_record(cache)
    @test objective_fallback.fallback_reason == :objective_increase
    @test objective_fallback.direct_fallback
    @test objective_fallback.maximum_relative_kkt <= 1e-10
    @test maximum_coordinate_error(
        result.state.C[system.global_indices], direct) <= 1e-12
    @test fallback_record.objective_fallbacks == 1
    @test fallback_record.pcg_accepted == 0
    @test fallback_record.direct_fallbacks == 1
    @test objective_fallback.pcg_preconditioner_applications ==
        second.pcg_preconditioner_applications
    @test objective_fallback.pcg_matrix_vector_products ==
        second.pcg_matrix_vector_products
    @test fallback_record.preconditioner_work_accounting_passed
    @test fallback_record.matrix_vector_work_accounting_passed
    @test fallback_record.integrity_passed

    cache.counters.preconditioner_applications += 1
    cache.counters.matrix_vector_products += 1
    tampered_record = Candidate.pcg_record(cache)
    @test !tampered_record.preconditioner_work_accounting_passed
    @test !tampered_record.matrix_vector_work_accounting_passed
    @test !tampered_record.integrity_passed
    cache.counters.preconditioner_applications -= 1
    cache.counters.matrix_vector_products -= 1
    @test Candidate.pcg_record(cache).integrity_passed
end

@testset "DARIA-CHANNEL-PCG-01 rejects a stale preconditioner and falls back" begin
    fixture = channel_pcg_fixture()
    (; problem, initial_C, initial_b, config, plan) = fixture
    state = S6.JC.initialize(problem, initial_C, initial_b; plan)
    cache = Candidate.SolveCache()

    first = Candidate.step!(problem, state, plan, cache; config,
        channel_kkt_tolerance=1e-10,
        nonincrease_tolerance=1e-10)
    @test first.completed

    channel = cache.base.base.channel.channel
    stale_matrix = copy(Candidate.cached_system(cache).normal)
    fill!(nonzeros(stale_matrix), 0.0 + 0.0im)
    for index in axes(stale_matrix, 1)
        stale_matrix[index, index] = 1.0 + 0.0im
    end
    cholesky!(channel.factor, Hermitian(stale_matrix); check=true)

    second = Candidate.step!(problem, state, plan, cache; config,
        channel_kkt_tolerance=1e-10,
        nonincrease_tolerance=1e-10)
    system = Candidate.cached_system(cache)
    direct = cholesky(Hermitian(system.normal); check=true) \ system.rhs
    gathered = state.C[system.global_indices]
    record = Candidate.pcg_record(cache)

    @test second.completed
    @test second.pcg_attempted
    @test !second.pcg_accepted
    @test second.direct_fallback
    @test second.fallback_reason in (
        :insufficient_predicted_contraction, :cap_exhausted)
    @test second.pcg_preconditioner_applications == second.pcg_iterations
    @test second.pcg_matrix_vector_products == second.pcg_iterations + 1
    @test second.maximum_relative_kkt <= 1e-10
    @test maximum_coordinate_error(gathered, direct) <= 1e-12
    @test record.channel_blocks == 2
    @test record.initial_direct_solves == 1
    @test record.direct_solves == 2
    @test record.pcg_attempts == 1
    @test record.pcg_accepted == 0
    @test record.direct_fallbacks == 1
    @test record.preconditioner_applications ==
        second.pcg_preconditioner_applications
    @test record.matrix_vector_products == second.pcg_matrix_vector_products
    @test record.completed_probe_preconditioner_applications ==
        second.pcg_preconditioner_applications
    @test record.completed_probe_matrix_vector_products ==
        second.pcg_matrix_vector_products
    @test record.preconditioner_work_accounting_passed
    @test record.matrix_vector_work_accounting_passed
    @test record.integrity_passed
    @test Candidate.cache_record(cache).numeric_factorizations ==
        record.direct_solves
end
