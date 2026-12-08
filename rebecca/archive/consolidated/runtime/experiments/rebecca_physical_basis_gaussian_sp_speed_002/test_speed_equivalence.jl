#!/usr/bin/env julia

using LinearAlgebra
using Test
using TOML
using JadeJcade

include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01",
                 "run_paired_benchmark.jl"))
include(joinpath(@__DIR__, "..",
                 "rebecca_physical_basis_gaussian_sp_001",
                 "physical_basis_gaussian_sp.jl"))
include("physical_basis_gaussian_sp_speed.jl")

const AUTH = RunRebeccaFastPairedBenchmark
const REF = PhysicalBasisGaussianSP
const FAST = PhysicalBasisGaussianSPSpeed
const RC = JadeJcade.ReceiverCore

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

function synthetic_joint_problem()
    code = toy_code([[1, 2, 3, 4]], 4)
    pilots = 16
    data = 2
    observations = pilots + data
    N = 32
    observed = collect(1:observations)
    sources = reshape(
        [mod1(3index + 1, N) for index in 1:observations], 1, :)
    basis = REF.build_basis(
        N, 1, ones(Int, observations), observed, sources)
    i_bits = zeros(Int, 1, observations)
    q_bits = zeros(Int, 1, observations)
    i_bits[1, pilots + 1] = 1
    q_bits[1, pilots + 1] = 2
    i_bits[1, pilots + 2] = 3
    q_bits[1, pilots + 2] = 4
    fixed_symbols = zeros(ComplexF64, 1, observations)
    fixed_symbols[1, 1:pilots] .= 1
    true_channel = zeros(ComplexF64, 12)
    true_channel[2] = 1
    y = Vector{ComplexF64}(undef, observations)
    for observation in 1:observations
        symbol = observation <= pilots ? 1.0 + 0im : (1 + im) / sqrt(2)
        design = @view basis.atoms[:, 1, observation]
        y[observation] = symbol * transpose(design) * true_channel
    end
    REF.Problem(; code, observations=y,
        noise_variances=fill(0.015, observations), basis, i_bits, q_bits,
        fixed_symbols, prior_covariance=
            5.0 .* Matrix{ComplexF64}(I, 12, 12))
end

raw_equal(left::AbstractArray, right::AbstractArray) =
    size(left) == size(right) &&
    reinterpret(UInt8, vec(left)) == reinterpret(UInt8, vec(right))

raw_equal(left::Float64, right::Float64) =
    reinterpret(UInt64, left) == reinterpret(UInt64, right)

function compare_message_state(reference, candidate)
    @test raw_equal(reference.lch, candidate.lch)
    @test raw_equal(reference.posterior, candidate.posterior)
    @test reference.bits == candidate.bits
    @test raw_equal(reference.q.data, candidate.q.data)
    @test raw_equal(reference.r.data, candidate.r.data)
    @test raw_equal(reference.check_buffer, candidate.check_buffer)
    @test reference.syndrome == candidate.syndrome
    @test reference.sweeps == candidate.sweeps
    @test reference.rebases == candidate.rebases
end

function authenticated_crc_problem()
    config = joinpath(AUTH.PACKAGE_ROOT, "evidence", "terminal",
                      "config.toml")
    @test AUTH.sha_file(config) == AUTH.CONFIG_SHA256
    parsed = TOML.parsefile(config)
    campaign = parsed["campaign"]
    payload_nbits = Int(campaign["payload_bits"])
    modem = JadeJcade.Jade.Modulation(;
        AUTH.receiver_options(parsed["modem"])...)
    code = RC._code(modem)
    modem.code = code
    @test payload_nbits == 2024
    @test modem.frame_crc_bits == 16
    @test code.n == 10200
    @test code.k == 2550
    @test length(code.check_vars) == 7650
    @test sum(length, code.check_vars) == 43350
    flat_graph = reduce(vcat,
        [[length(check); check] for check in code.check_vars])
    @test AUTH.sha_indices(flat_graph) == AUTH.GRAPH_SHA256

    delays = repeat(collect(REF.DEFAULT_DELAYS);
                    inner=length(REF.DEFAULT_DOPPLERS))
    dopplers = repeat(collect(REF.DEFAULT_DOPPLERS);
                      outer=length(REF.DEFAULT_DELAYS))
    basis = REF.PhysicalBasis(
        zeros(ComplexF64, 12, 1, 1), zeros(Int, 1, 1), [1], [1],
        [0.0], delays, dopplers)
    problem = REF.Problem(; m=modem, code,
        observations=ComplexF64[0], noise_variances=[1.0], basis,
        i_bits=zeros(Int, 1, 1), q_bits=zeros(Int, 1, 1))
    problem, payload_nbits
end

function valid_crc_posterior(problem, payload_nbits)
    payload = BitVector(mod(index, 7) in (1, 2, 5)
                        for index in 1:payload_nbits)
    framed = RC._frame_crc_append(payload, 16)
    metrics = fill(-1.0, problem.code.n)
    framed_code_indices = Int[]
    position = 1
    parity_bits = problem.code.n - problem.code.k
    @inbounds for message_bit in 1:problem.code.k
        RC._message_is_pilot(
            problem.m, message_bit, problem.code.k) && continue
        position > length(framed) && break
        code_bit = problem.code.invperm[parity_bits + message_bit]
        metrics[code_bit] = framed[position] ? 1.0 : -1.0
        push!(framed_code_indices, code_bit)
        position += 1
    end
    @test position == length(framed) + 1
    @test length(framed_code_indices) == payload_nbits + 16
    -metrics, framed_code_indices
end

@testset "authenticated CRC differential without payload truth" begin
    problem, payload_nbits = authenticated_crc_problem()
    workspace = FAST._Workspace(problem, payload_nbits)
    posterior, framed_code_indices = valid_crc_posterior(
        problem, payload_nbits)

    @test REF._crc_gate(problem, posterior, payload_nbits) === true
    @test FAST._crc_gate!(
        workspace, problem, posterior, payload_nbits) === true

    corrupted = copy(posterior)
    corrupted[last(framed_code_indices)] *= -1
    @test REF._crc_gate(problem, corrupted, payload_nbits) === false
    @test FAST._crc_gate!(
        workspace, problem, corrupted, payload_nbits) === false

    for seed in 1:20
        random_like = [sin((seed + 0.25) * index)
                       for index in 1:problem.code.n]
        @test FAST._crc_gate!(workspace, problem, random_like,
                              payload_nbits) ===
              REF._crc_gate(problem, random_like, payload_nbits)
    end
end

@testset "raw per-sweep equivalence" begin
    problem = synthetic_joint_problem()
    options = REF.Options(iterations=5, minimum_iterations=1,
        early_exit=false, message_damping=1.0,
        channel_natural_damping=1.0)
    reference_workspace = REF._Workspace(problem)
    candidate_workspace = FAST._Workspace(problem, nothing)
    reference_belief = REF.GaussianChannelBelief(problem)
    candidate_belief = FAST.GaussianChannelBelief(problem)
    reference_messages = RC.PersistentEdge._initialize_messages_applied(
        problem, reference_workspace.channel_llrs)
    candidate_messages = RC.PersistentEdge._initialize_messages_applied(
        problem, candidate_workspace.channel_llrs)
    compare_message_state(reference_messages, candidate_messages)

    for _ in 1:options.iterations
        REF._coded_cavity_llrs!(reference_workspace.bit_cavity_llrs,
                                reference_messages, problem)
        REF._coded_cavity_llrs!(candidate_workspace.bit_cavity_llrs,
                                candidate_messages, problem)
        @test raw_equal(reference_workspace.bit_cavity_llrs,
                        candidate_workspace.bit_cavity_llrs)
        FAST._bipolar_means!(candidate_workspace.bit_means,
                             candidate_workspace.bit_cavity_llrs)

        reference_gaussian = REF._update_gaussian_channel!(
            reference_belief, problem, reference_workspace.bit_cavity_llrs,
            reference_workspace, options)
        candidate_gaussian = FAST._update_gaussian_channel!(
            candidate_belief, problem, candidate_workspace.bit_means,
            candidate_workspace, options)
        @test raw_equal(reference_belief.precision,
                        candidate_belief.precision)
        @test raw_equal(reference_belief.information,
                        candidate_belief.information)
        @test raw_equal(reference_belief.covariance,
                        candidate_belief.covariance)
        @test raw_equal(reference_belief.mean, candidate_belief.mean)
        @test raw_equal(reference_gaussian.precision_change,
                        candidate_gaussian.precision_change)
        @test raw_equal(reference_gaussian.information_change,
                        candidate_gaussian.information_change)
        @test reference_gaussian.jitter == candidate_gaussian.jitter

        reference_evaluations = REF.covariance_aware_llrs!(
            reference_workspace.channel_llrs, problem, reference_belief,
            reference_workspace.bit_cavity_llrs, reference_workspace;
            llr_clip=options.llr_clip)
        candidate_evaluations = FAST._covariance_aware_llrs_from_means!(
            candidate_workspace.channel_llrs, problem, candidate_belief,
            candidate_workspace;
            llr_clip=options.llr_clip)
        @test reference_evaluations == candidate_evaluations
        @test raw_equal(reference_workspace.channel_llrs,
                        candidate_workspace.channel_llrs)

        RC.PersistentEdge._rebase_applied_messages!(
            reference_messages, problem, reference_workspace.channel_llrs;
            retention=1.0, factor_counting_weight=1.0)
        RC.PersistentEdge._rebase_applied_messages!(
            candidate_messages, problem, candidate_workspace.channel_llrs;
            retention=1.0, factor_counting_weight=1.0)
        reference_sweep = RC.PersistentEdge.message_sweep!(
            reference_messages, problem; check_rule=:sum_product,
            damping=options.message_damping, factor_counting_weight=1.0)
        candidate_sweep = FAST._message_sweep!(
            candidate_messages, problem, candidate_workspace;
            damping=options.message_damping, factor_counting_weight=1.0)
        compare_message_state(reference_messages, candidate_messages)
        @test reference_sweep == candidate_sweep
    end
end

@testset "raw terminal equivalence" begin
    problem = synthetic_joint_problem()
    options = REF.Options(iterations=5, minimum_iterations=1,
        early_exit=false, message_damping=1.0,
        channel_natural_damping=1.0)
    reference = REF.solve(problem; options)
    candidate = FAST.solve(problem; options)
    compare_message_state(reference.messages, candidate.messages)
    @test reference.decoder_bits == candidate.decoder_bits
    @test raw_equal(reference.posterior, candidate.posterior)
    @test raw_equal(reference.metrics, candidate.metrics)
    @test raw_equal(reference.channel_mean, candidate.channel_mean)
    @test raw_equal(reference.channel_covariance,
                    candidate.channel_covariance)
    @test raw_equal(reference.channel_precision, candidate.channel_precision)
    @test raw_equal(reference.channel_information,
                    candidate.channel_information)
    @test reference.valid == candidate.valid
    @test reference.status == candidate.status
    @test reference.syndrome == candidate.syndrome
    @test reference.known_bits_valid == candidate.known_bits_valid
    @test reference.crc_valid == candidate.crc_valid
    for field in (
            :syndrome_history, :known_bits_history, :crc_history,
            :posterior_rms_history, :message_change_history,
            :precision_change_history, :information_change_history,
            :covariance_trace_history, :covariance_offdiagonal_history)
        reference_value = getproperty(reference.trace, field)
        candidate_value = getproperty(candidate.trace, field)
        if reference_value isa AbstractArray{<:Union{Float64,ComplexF64}}
            @test raw_equal(reference_value, candidate_value)
        else
            @test reference_value == candidate_value
        end
    end
    @test reference.trace.audit == candidate.trace.audit
    @test candidate.trace.source_attempt_id == REF.ATTEMPT_ID
end

