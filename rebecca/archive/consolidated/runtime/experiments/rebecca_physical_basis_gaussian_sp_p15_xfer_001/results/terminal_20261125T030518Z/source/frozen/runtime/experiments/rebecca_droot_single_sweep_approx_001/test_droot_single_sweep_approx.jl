#!/usr/bin/env julia

using LinearAlgebra
using Random
using SparseArrays
using Test

include("droot_single_sweep_approx.jl")
using .DRootSingleSweepApprox
const DA = DRootSingleSweepApprox
const BC = DA.BC
const Conditioning = DA.Conditioning
const Physical = DA.Physical

function coupled_matrix(n)
    K = zeros(n,n)
    for i in 1:n
        j = mod1(i+1,n)
        value = 0.07 + 0.01i
        K[i,j] = K[j,i] = value
    end
    K
end

@testset "one D-root sweep equals retained exact coordinate primitive" begin
    rng = MersenneTwister(20261125)
    graph = BC.prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
        parity_signs=[1,-1,1])
    beliefs = randn(rng,6)
    lambda0 = 0.3randn(rng,length(graph.edge_bits))
    q = randn(rng,6)
    K = coupled_matrix(6)
    candidate = initialize_droot_state(graph; belief_llr=beliefs,
        multipliers=lambda0)
    prepare_droot_field!(candidate,q,K)
    base = copy(candidate.base_field)
    diagonal = copy(candidate.curvature_diagonal)
    reference_lambda = copy(lambda0)
    reference_coordinate = BC.CoordinateWorkspace(graph,reference_lambda)
    reference = BC.coordinate_sweep!(reference_lambda,base,graph,diagonal,
        reference_coordinate;deadline=time()+30)
    observed = droot_coordinate_sweep!(candidate;deadline=time()+30)
    @test reference.completed && observed.completed
    @test candidate.multipliers == reference_lambda
    @test candidate.coordinate.theta == reference_coordinate.theta
    @test observed.root_iterations == reference.root_iterations
    @test observed.check_messages == reference.check_messages == length(graph.edge_bits)
    @test observed.max_theta_change == reference.max_theta_change
end

@testset "exact signed check moments remain conditioned" begin
    graph = BC.prepare_bethe_cccp([[1,2,3,4],[2,4,5,6]],6;
        parity_signs=[-1,1])
    theta = [0.0,2.0,-3.0,4.0,0.7,-1.3,2.2,-0.4]
    state = initialize_droot_state(graph; multipliers=-theta./2)
    enumerated = BC.DualWorkspace(graph)
    gradient = zeros(length(theta))
    BC.dual_value_gradient!(gradient,state.multipliers,zeros(graph.n),graph,enumerated)
    for edge in eachindex(theta)
        message = BC.coordinate_check_message(state.coordinate,graph,edge)
        mean = tanh((state.coordinate.theta[edge]+message)/2)
        @test isapprox(mean,enumerated.check_means[edge];atol=5e-13,rtol=5e-13)
    end

    checks = [[1,2,3,4],[2,4,5,6],[1,3,5,6]]
    fixed = BitVector([true,false,false,false,false,false])
    fixed_bits = BitVector([true,false,false,false,false,false])
    conditioned = Conditioning.condition_checks(checks,6,fixed,fixed_bits)
    conditioned_state = initialize_conditioned_droot_state(conditioned)
    @test conditioned_state.graph.n == length(conditioned.free_indices)
    @test conditioned_state.graph.parity_signs == Int8.(conditioned.check_signs)
    @test conditioned.check_signs[1] == -1
end

@testset "previous-belief and D-root field is not the BP variable rule" begin
    graph = BC.prepare_bethe_cccp([[1,2,3],[1,3,4],[1,4,5]],5)
    beliefs = [0.9,-0.4,0.2,0.6,-0.7]
    state = initialize_droot_state(graph; belief_llr=beliefs)
    q = [0.3,-0.2,0.1,0.5,-0.4]
    K = coupled_matrix(5)
    prepare_droot_field!(state,q,K)
    L = -2q-2K*state.means
    expected = (L .+ graph.degrees.*beliefs .+
        2state.curvature_diagonal.*state.means)./2
    @test isapprox(state.base_field,expected;atol=2e-15,rtol=2e-15)
    @test any(abs.(graph.degrees.*beliefs .+
        2state.curvature_diagonal.*state.means) .> 1e-8)
end

@testset "multipliers persist deterministically without resets" begin
    graph = BC.prepare_bethe_cccp([[1,2,3,4],[2,4,5,6],[1,3,5,6]],6;
        parity_signs=[1,-1,1])
    q = [-0.8,0.3,0.1,-0.4,0.6,-0.2]
    K = coupled_matrix(6)
    first = initialize_droot_state(graph)
    second = initialize_droot_state(graph)
    for _ in 1:4
        @test droot_outer_update!(first,q,K).completed
        @test droot_outer_update!(second,q,K).completed
    end
    @test first.belief_llr == second.belief_llr
    @test first.means == second.means
    @test first.multipliers == second.multipliers
    @test first.coordinate.theta == second.coordinate.theta
    @test first.completed_sweeps == 4
    @test first.multiplier_initializations == 1
    @test first.multiplier_resets == 0

    fresh = initialize_droot_state(graph)
    droot_outer_update!(fresh,q,K)
    @test fresh.multipliers != first.multipliers
    residual = tangent_consistency_residual!(first)
    @test isfinite(residual) && residual >= 0
end

function small_physical_problem()
    rng = MersenneTwister(817)
    n = 8
    tones = 4
    fixed = BitVector([true,true,false,false,false,false,false,false])
    fixed_bits = BitVector([false,true,false,false,false,false,false,false])
    neighbor = [0 1 2 3; 1 2 3 4; 2 3 4 0]
    p = (; fixed_symbols=zeros(ComplexF64,tones),data_idx=collect(1:tones),
        bit_indices=reshape(collect(1:n),2,tones),inner_mask=fixed,
        inner_bits=fixed_bits,active=collect(1:tones),neighbor_idx=neighbor,
        symbol_slots=collect(1:tones),smooth_edges=[(1,2),(2,3),(3,4)])
    C0 = randn(rng,ComplexF64,3,tones,2)
    problem = (; nbits=n,fixed,fixed_bits,locals=[p,p],C0,
        y=randn(rng,ComplexF64,tones,2),variances=[0.3,0.9],
        m=(;channel_anchor_weight=4.0,channel_smoothness_weight=0.2))
    checks = [[1,2,3,4],[3,4,5,6],[5,6,7,8]]
    conditioned = Conditioning.condition_checks(checks,n,fixed,fixed_bits)
    problem,conditioned
end

@testset "one actual independent-QPSK physical/channel outer update" begin
    problem,conditioned = small_physical_problem()
    variances = copy(problem.variances)
    workspace = initialize_droot_joint_workspace(problem,conditioned)
    result = droot_joint_outer_update!(workspace,problem;deadline=time()+30)
    @test result.completed
    @test result.outer_update == workspace.outer_updates == 1
    @test result.sweep.check_messages == length(workspace.sweep.graph.edge_bits)
    @test result.physical_likelihood ==
        "independent-symbol expected squared error; fixed noise variance"
    @test problem.variances == variances
    @test workspace.full_means[conditioned.fixed_mask] ==
        workspace.fixed_means[conditioned.fixed_mask]
    @test result.audited_decoder_calls == 0
    @test !result.exact_inner_consistency_required
    @test !result.monotone_bethe_bound_required
end

@testset "candidate source has no retained Route-2 or decoder call" begin
    source = read(joinpath(@__DIR__,"droot_single_sweep_approx.jl"),String)
    for forbidden in ("PersistentEdge", "persistent_edge.jl",
                      "normalized_minsum", "minsum_decode",
                      "decoder_feedback_adapter", "decode_bethe")
        @test !occursin(forbidden,source)
    end
end

