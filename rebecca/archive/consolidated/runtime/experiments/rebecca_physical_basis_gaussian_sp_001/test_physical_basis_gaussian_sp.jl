#!/usr/bin/env julia

using LinearAlgebra
using Test
using JadeJcade

include("physical_basis_gaussian_sp.jl")
using .PhysicalBasisGaussianSP

const PG = PhysicalBasisGaussianSP
const RC = JadeJcade.ReceiverCore
const FPC = PG.FixedPathChannel

function toy_code(checks, n)
    check_vars = [Int.(collect(check)) for check in checks]
    var_edges = [Tuple{Int,Int}[] for _ in 1:n]
    H = falses(length(check_vars), n)
    for (check, variables) in enumerate(check_vars),
        (edge, variable) in enumerate(variables)
        H[check, variable] = true
        push!(var_edges[variable], (check, edge))
    end
    k = max(1, n - length(check_vars))
    RC._Code(k, n, length(check_vars), "toy", 1, false, collect(1:n),
        falses(k, n), H, check_vars, var_edges, collect(1:n))
end

function dictionary_vectors()
    tau = repeat(collect(PG.DEFAULT_DELAYS); inner=length(PG.DEFAULT_DOPPLERS))
    nu = repeat(collect(PG.DEFAULT_DOPPLERS); outer=length(PG.DEFAULT_DELAYS))
    tau, nu
end

@testset "fixed 12-variable physical basis" begin
    sources = [4 5; 5 6; 0 7]
    basis = build_basis(16, 1, [1, 1], [4, 5], sources;
        atom_scales=[0.5, 2.0])
    @test size(basis.atoms) == (12, 3, 2)
    @test basis.delays_samples ==
        repeat(collect(DEFAULT_DELAYS); inner=length(DEFAULT_DOPPLERS))
    @test basis.dopplers_bins ==
        repeat(collect(DEFAULT_DOPPLERS); outer=length(DEFAULT_DELAYS))
    @test iszero(norm(@view basis.atoms[:, 3, 1]))
    model = FPC.Model(basis.delays_samples, basis.dopplers_bins)
    expected = 0.5FPC.partial_fft_atom(model, 16, 1, 1, 4, 4, 2)
    @test basis.atoms[2, 1, 1] == expected

    phase_basis = build_basis(16, 1, [1, 1], [4, 4],
        reshape([4, 4], 1, 2); sample_offsets=[0, 16])
    @test isapprox(phase_basis.atoms[2, 1, 2],
        phase_basis.atoms[2, 1, 1]; atol=2e-15, rtol=2e-15)
    @test isapprox(phase_basis.atoms[3, 1, 2],
        -phase_basis.atoms[3, 1, 1]; atol=2e-15, rtol=2e-15)
end

@testset "O(1) full-FFT atom equals the sampled geometric sum" begin
    for N in (8, 63, 64, 1024)
        carrier_pairs = ((1, 1), (2, min(N, 5)), (N, 1), (1, N),
                         (max(1, N ÷ 2), min(N, N ÷ 2 + 1)))
        for (observed, source) in carrier_pairs,
            delay in (0.0, 2.5, 7.0, 10.0),
            doppler in (-0.5, -0.125, 0.0, 1e-12, 0.5)
            fast = PG._full_fft_atom(N, observed, source, delay, doppler)
            sampled = FPC.partial_fft_atom(
                N, 1, 1, observed, source, delay, doppler)
            @test isapprox(fast, sampled; atol=5e-13, rtol=5e-13)

            sample_offset = 3N + 7
            phase = cis(2pi * doppler * sample_offset / N)
            @test isapprox(phase * fast, phase * sampled;
                atol=5e-13, rtol=5e-13)
        end
    end
    @test PG._full_fft_geometric_mean(64, 0.0) == 1 + 0im
    @test PG._full_fft_geometric_mean(64, 1.0) == 0 + 0im
    @test PG._full_fft_geometric_mean(64, -17.0) == 0 + 0im
    @test PG._full_fft_geometric_mean(64, 64.0) == 1 + 0im

    # Partial-FFT branches deliberately retain the vendored sampled path.
    sources = [8 9; 9 10; 10 11]
    branches = [1, 3]
    observed = [9, 10]
    offsets = [71.0, 137.0]
    scales = [0.8, 1.2]
    basis = build_basis(64, 4, branches, observed, sources;
        sample_offsets=offsets, atom_scales=scales)
    model = FPC.Model(basis.delays_samples, basis.dopplers_bins)
    for observation in axes(sources, 2), term in axes(sources, 1),
        path in axes(basis.atoms, 1)
        reference = scales[observation] *
            cis(2pi * basis.dopplers_bins[path] * offsets[observation] / 64) *
            FPC.partial_fft_atom(model, 64, 4, branches[observation],
                observed[observation], sources[term, observation], path)
        @test basis.atoms[path, term, observation] == reference
    end
end

@testset "joint-CZ adapter uses normalized physical atoms, not C0" begin
    n = 4
    code = toy_code([[1, 2, 3, 4]], n)
    N = 8
    neighbors = zeros(Int, 3, N)
    neighbors[:, 2] .= (1, 2, 3)
    neighbors[:, 3] .= (2, 3, 4)
    symbol_slots = zeros(Int, N)
    symbol_slots[2] = 1
    symbol_slots[3] = 2
    fixed_symbols = zeros(ComplexF64, N)
    fixed_symbols[1] = 1
    fixed_symbols[4] = -1
    local_problem = (; active=[2, 3], neighbor_idx=neighbors,
        symbol_slots, fixed_symbols, bit_indices=[1 3; 2 4])
    source = (; m=(; nc=N), code, fixed=falses(n), fixed_bits=falses(n),
        locals=[local_problem], scales=[2.0],
        y=reshape(ComplexF64.(1:N), N, 1), variances=[0.25],
        C0=fill(999.0 + 999.0im, 3, N, 1))
    problem = Problem(source; prior_variance=3.0)
    @test length(problem.observations) == 2
    @test problem.observations == ComplexF64[2, 3]
    @test problem.noise_variances == [0.25, 0.25]
    @test problem.i_bits[:, 1] == [0, 1, 3]
    @test problem.q_bits[:, 1] == [0, 2, 4]
    model = FPC.Model(problem.basis.delays_samples,
                      problem.basis.dopplers_bins)
    expected = FPC.partial_fft_atom(model, N, 1, 1, 2, 2, 2) / 2
    @test problem.basis.atoms[2, 2, 1] == expected
    @test maximum(abs, problem.basis.atoms) < 999
end

function one_symbol_problem(channel_variance)
    code = toy_code([[2]], 2)
    tau, nu = dictionary_vectors()
    atoms = zeros(ComplexF64, 12, 1, 1)
    atoms[1, 1, 1] = 1
    basis = PhysicalBasis(atoms, ones(Int, 1, 1), [1], [1], tau, nu)
    prior_mean = zeros(ComplexF64, 12)
    prior_mean[1] = 1
    covariance = Float64(channel_variance) .* Matrix{ComplexF64}(I, 12, 12)
    Problem(; code, fixed=BitVector([false, true]),
        fixed_bits=BitVector([false, false]),
        observations=ComplexF64[(1 + im) / sqrt(2)],
        noise_variances=[0.1], basis, i_bits=reshape([1], 1, 1),
        q_bits=reshape([2], 1, 1), prior_mean,
        prior_covariance=covariance)
end

@testset "conditional LLR marginalizes full channel covariance" begin
    sharp = one_symbol_problem(1e-8)
    diffuse = one_symbol_problem(3.0)
    sharp_llr = zeros(2)
    diffuse_llr = zeros(2)
    bit_cavity = [0.0, 50.0]
    @test covariance_aware_llrs!(sharp_llr, sharp,
        GaussianChannelBelief(sharp), bit_cavity) == 4
    @test covariance_aware_llrs!(diffuse_llr, diffuse,
        GaussianChannelBelief(diffuse), bit_cavity) == 4
    @test sharp_llr[1] > diffuse_llr[1] > 0
    @test isfinite(sharp_llr[1]) && isfinite(diffuse_llr[1])
end

function synthetic_joint_problem()
    code = toy_code([[1, 2, 3, 4]], 4)
    pilots = 16
    data = 2
    observations = pilots + data
    N = 32
    observed = collect(1:observations)
    sources = reshape([mod1(3i + 1, N) for i in 1:observations], 1, :)
    basis = build_basis(N, 1, ones(Int, observations), observed, sources)
    i_bits = zeros(Int, 1, observations)
    q_bits = zeros(Int, 1, observations)
    i_bits[1, pilots + 1] = 1
    q_bits[1, pilots + 1] = 2
    i_bits[1, pilots + 2] = 3
    q_bits[1, pilots + 2] = 4
    fixed_symbols = zeros(ComplexF64, 1, observations)
    fixed_symbols[1, 1:pilots] .= 1
    true_channel = zeros(ComplexF64, 12)
    true_channel[2] = 1 # delay zero, Doppler zero
    y = Vector{ComplexF64}(undef, observations)
    for observation in 1:observations
        symbol = observation <= pilots ? 1.0 + 0im : (1 + im) / sqrt(2)
        design = @view basis.atoms[:, 1, observation]
        y[observation] = symbol * transpose(design) * true_channel
    end
    Problem(; code, observations=y, noise_variances=fill(0.015, observations),
        basis, i_bits, q_bits, fixed_symbols, prior_covariance=
            5.0 .* Matrix{ComplexF64}(I, 12, 12))
end

function known_unit_channel_problem()
    code = toy_code([[1, 2, 3]], 6)
    tau, nu = dictionary_vectors()
    observations = 3
    atoms = zeros(ComplexF64, 12, 1, observations)
    atoms[1, 1, :] .= 1
    basis = PhysicalBasis(atoms, ones(Int, 1, observations),
        collect(1:observations), ones(Int, observations), tau, nu)
    i_bits = reshape([1, 2, 3], 1, observations)
    q_bits = reshape([4, 5, 6], 1, observations)
    real_parts = [0.72, -0.31, 1.05]
    y = complex.(real_parts, inv(sqrt(2.0)))
    prior_mean = zeros(ComplexF64, 12)
    prior_mean[1] = 1
    covariance = 1e-14 .* Matrix{ComplexF64}(I, 12, 12)
    problem = Problem(; code,
        fixed=BitVector([false, false, false, true, true, true]),
        fixed_bits=falses(6), observations=y,
        noise_variances=fill(0.4, observations), basis, i_bits, q_bits,
        prior_mean, prior_covariance=covariance)
    problem, real_parts
end

@testset "known h=1 reduces to native exact AWGN sum-product" begin
    problem, real_parts = known_unit_channel_problem()
    sweeps = 3
    candidate = solve(problem; options=Options(iterations=sweeps,
        minimum_iterations=1, early_exit=false, message_damping=1.0,
        channel_natural_damping=1.0, precision_jitter=0.0))
    awgn_llrs = zeros(6)
    awgn_llrs[1:3] .= 2sqrt(2.0) .* real_parts ./ 0.4
    awgn_llrs[4:6] .= 2sqrt(2.0) * inv(sqrt(2.0)) / 0.4
    native = RC.PersistentEdge._initialize_messages_applied(problem, awgn_llrs)
    for _ in 1:sweeps
        RC.PersistentEdge._rebase_applied_messages!(native, problem, awgn_llrs;
            retention=1.0, factor_counting_weight=1.0)
        RC.PersistentEdge.message_sweep!(native, problem;
            check_rule=:sum_product, damping=1.0,
            factor_counting_weight=1.0)
    end
    @test candidate.decoder_bits == native.bits
    @test isapprox(candidate.posterior, native.posterior; atol=2e-10, rtol=2e-10)
    @test isapprox(candidate.messages.q.data, native.q.data;
        atol=2e-10, rtol=2e-10)
    @test isapprox(candidate.messages.r.data, native.r.data;
        atol=2e-10, rtol=2e-10)
end

@testset "block Gaussian update plus exact persistent sum-product" begin
    problem = synthetic_joint_problem()
    options = Options(iterations=4, minimum_iterations=1, early_exit=false,
        message_damping=1.0, channel_natural_damping=1.0)
    result = solve(problem; options)
    @test result.status in (:iteration_limit, :iteration_limit_valid)
    @test result.decoder_bits == falses(4)
    @test result.syndrome == 0
    @test size(result.channel_covariance) == (12, 12)
    @test ishermitian(result.channel_covariance)
    @test isposdef(Hermitian(result.channel_covariance))
    @test norm(result.channel_covariance - Diagonal(diag(result.channel_covariance))) > 0
    @test result.trace.attempt_id == "R2-PHYSICAL-GAUSSIAN-SP-001"
    @test result.trace.check_rule == :sum_product
    @test result.trace.channel_parameter_count == 12
    @test result.trace.delay_count == 4
    @test result.trace.doppler_count == 3
    @test length(result.trace.basis_sha256) == 64
    @test result.trace.solve_seconds > 0
    @test result.trace.audit.requested_sweeps == 4
    @test result.trace.audit.sum_product_sweeps == 4
    @test result.trace.audit.message_state_initializations == 1
    @test result.trace.audit.message_state_resets == 0
    @test result.trace.audit.gaussian_channel_updates == 4
    @test result.trace.audit.parity_check_to_variable_message_updates == 16
    @test result.trace.audit.parity_variable_to_check_message_updates == 16
    @test result.trace.audit.observation_factor_updates == 72
    @test result.trace.audit.point_channel_updates == 0
    @test result.trace.audit.channel_gradient_steps == 0
    @test result.trace.audit.cccp_updates == 0
    @test result.trace.audit.droot_updates == 0
    @test result.trace.audit.normalized_minsum_calls == 0
    @test result.trace.audit.decoder_fallback_calls == 0
    @test result.trace.audit.decoder_entrypoint_calls == 0

    # With unit damping, the retained check-to-variable messages are exactly
    # the tanh-rule outputs from the channel LLRs entering the final sweep.
    q_in = result.messages.lch
    for edge in eachindex(q_in)
        product = prod(tanh(q_in[other] / 2) for other in eachindex(q_in)
                       if other != edge)
        expected = 2atanh(clamp(product, -tanh(25.0), tanh(25.0)))
        @test isapprox(result.messages.r[1][edge], expected;
            atol=2e-12, rtol=2e-12)
    end
end

@testset "deadline exits without a decoder fallback" begin
    problem = synthetic_joint_problem()
    result = solve(problem; options=Options(iterations=2), deadline=0.0)
    @test result.status == :time_limit
    @test !result.valid
    @test result.trace.audit.sum_product_sweeps == 0
    @test result.trace.audit.gaussian_channel_updates == 0
    @test result.trace.audit.decoder_fallback_calls == 0
end

