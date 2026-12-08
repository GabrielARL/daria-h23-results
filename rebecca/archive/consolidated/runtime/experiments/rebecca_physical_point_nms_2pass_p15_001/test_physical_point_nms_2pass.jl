#!/usr/bin/env julia

using LinearAlgebra
using Test
using TOML
using JadeJcade

include("receiver_extension.jl")

const RX = PhysicalPointNMS2PassReceiver
const P2 = RX.P2
const REF = RX.PhysicalBasisGaussianSP
const FAST = RX.PhysicalBasisGaussianSPSpeed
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
    RC._Code(k, n, length(check_vars), "point-nms-toy", 1, false,
        collect(1:n), falses(k, n), H, check_vars, var_edges,
        collect(1:n))
end

"""Build the smallest plan accepted by the point-response/LLR kernels."""
function toy_plan(; active_terms=1)
    1 <= active_terms <= 3 || throw(ArgumentError("active_terms must be in 1:3"))
    code = toy_code([[1, 2]], 2)
    sources = zeros(Int, 3, 1)
    sources[1:active_terms, 1] .= 1
    atoms = zeros(ComplexF64, 12, 3, 1)
    delays = repeat(collect(REF.DEFAULT_DELAYS);
                    inner=length(REF.DEFAULT_DOPPLERS))
    dopplers = repeat(collect(REF.DEFAULT_DOPPLERS);
                      outer=length(REF.DEFAULT_DELAYS))
    basis = REF.PhysicalBasis(
        atoms, sources, [1], [1], [0.0], delays, dopplers)
    i_bits = zeros(Int, 3, 1)
    q_bits = zeros(Int, 3, 1)
    i_bits[1:active_terms, 1] .= 1
    q_bits[1:active_terms, 1] .= 2
    physical = REF.Problem(; code, observations=ComplexF64[0],
        noise_variances=[1.0], basis, i_bits, q_bits,
        fixed_symbols=zeros(ComplexF64, 3, 1))
    local_problem = (;
        active=[1],
        neighbor_idx=copy(sources),
        fixed_symbols=zeros(ComplexF64, 1),
        data_idx=[1],
        bit_indices=reshape([1, 2], 2, 1),
        inner_mask=falses(2),
        inner_bits=falses(2),
    )
    workspace = FAST._Workspace(physical, nothing)
    belief = FAST.GaussianChannelBelief(physical)
    options = FAST.Options(iterations=P2.TOTAL_SWEEPS,
        minimum_iterations=P2.TOTAL_SWEEPS, early_exit=false,
        message_damping=1.0, channel_natural_damping=1.0,
        llr_clip=P2.APPLIED_LLR_CLIP, precision_jitter=1e-10)
    P2.PreparedPlan(
        nothing, code, nothing, [local_problem], physical, workspace, belief,
        options, 0, 0.0, 1.0, copy(atoms), [1],
        [zeros(ComplexF64, 1, 1)], zeros(ComplexF64, 1),
        [zeros(ComplexF64, 1)], [Int[]], [ComplexF64[]], [Float64[]],
        [ComplexF64[]], zeros(ComplexF64, 1, 1), zeros(Float64, 1),
        ones(Float64, 1), zeros(Float64, 1),
        zeros(ComplexF64, 3, 1, 1), zeros(Float64, 2),
        zeros(Float64, 2), falses(2), zeros(ComplexF64, 1),
        zeros(ComplexF64, 1), ReentrantLock())
end

@testset "point likelihood has the expected QPSK bit signs and clipping" begin
    plan = toy_plan(; active_terms=1)
    plan.point_response[1, 1, 1] = 1
    @test plan.point_response[1, 1, 1] == 1

    plan.workspace.bit_means .= 0
    plan.normalized_y[1, 1] = (1 + im) / sqrt(2)
    positive = copy(P2._point_likelihood!(plan))
    @test positive ≈ [2.0, 2.0] rtol=2e-15 atol=2e-15
    @test all(>(0), positive)

    plan.normalized_y[1, 1] = (-1 - im) / sqrt(2)
    negative = copy(P2._point_likelihood!(plan))
    @test negative ≈ [-2.0, -2.0] rtol=2e-15 atol=2e-15
    @test all(<(0), negative)

    plan.normalized_y[1, 1] = 1000(1 + im) / sqrt(2)
    clipped = copy(P2._point_likelihood!(plan))
    @test clipped == fill(P2.APPLIED_LLR_CLIP, 2)
    @test all(plan.assigned_bits)
end

const PACKAGE_ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."))
const P15_CONFIG = joinpath(PACKAGE_ROOT, "runs",
    "r3-rebecca-droot-single-sweep-approx-red-curve-001-a2", "frozen",
    "sonique", "research", "jade", "experiments", "two_lfm", "configs",
    "n1024-p15.toml")

function p15_receiver()
    parsed = TOML.parsefile(P15_CONFIG)
    modem_config = parsed["modem"]
    option_names = Dict("jade_ici_half_width" => "joint_cz_ici_half_width")
    symbol_options = Set((
        "sync_profile", "compatibility_profile", "ldpc_method",
        "pilot_placement", "ldpc_scope", "partial_fft_combiner",
        "baseline_likelihood", "joint_cz_algorithm", "candidate_selection",
        "decoding_route",
    ))
    tuple_options = Set((
        "residual_cfo_candidates", "relaxed_bit_initialization_temperatures",
    ))
    fields = Set(fieldnames(RC.Modulation))
    options = Dict{Symbol,Any}()
    for (raw_key, raw_value) in modem_config
        key = get(option_names, String(raw_key), String(raw_key))
        symbol = Symbol(key)
        symbol in fields || error("unmapped p15 modem option: $raw_key")
        options[symbol] = if key in symbol_options
            Symbol(raw_value)
        elseif key in tuple_options && raw_value isa AbstractVector
            Tuple(raw_value)
        else
            raw_value
        end
    end
    receiver = JadeJcade.Jade.Modulation(; options...)
    receiver.code = RC._code(receiver)
    campaign = parsed["campaign"]
    receiver, Int(campaign["payload_bits"]),
        Float64(campaign["modem_fc"]), Float64(campaign["modem_fs"])
end

function synthetic_frame(plan)
    count = RC._frame_sample_count(plan.modem, plan.fs)
    ComplexF64[
        complex(sin(0.137index) + 0.31cos(0.071index),
                cos(0.173index) - 0.23sin(0.053index))
        for index in 1:count
    ]
end

allzero(values) = all(iszero, values)

function test_dynamic_state_scrubbed(plan)
    @test all(allzero, plan.observations)
    @test allzero(plan.fft_chunk)
    @test all(allzero, plan.full_ffts)
    @test all(allzero, plan.pilot_responses)
    @test all(allzero, plan.pilot_response_errors)
    @test all(allzero, plan.interpolated_responses)
    @test allzero(plan.normalized_y)
    @test allzero(plan.scales)
    @test allzero(plan.noise_variances)
    @test allzero(plan.pilot_scores)
    @test allzero(plan.physical.observations)
    @test allzero(plan.physical.noise_variances)
    @test allzero(plan.physical.basis.atoms)
    @test allzero(plan.point_response)
    @test allzero(plan.point_llrs)
    @test allzero(plan.applied_llrs)
    @test !any(plan.assigned_bits)
    @test allzero(plan.symbol_workspace)
    @test allzero(plan.sufficient_workspace)
    for field in fieldnames(typeof(plan.workspace))
        value = getfield(plan.workspace, field)
        value isa AbstractArray && @test allzero(value)
    end
    @test isempty(plan.workspace.touched_bits)
    @test plan.belief.precision == plan.belief.prior_precision
    @test plan.belief.information == plan.belief.prior_information
    @test plan.belief.mean == plan.physical.prior_mean
    @test plan.belief.covariance ≈ plan.physical.prior_covariance
    @test plan.belief.updates == 0
    @test plan.modem.decoder_audit === nothing
    @test !islocked(plan.call_lock)
    nothing
end

function test_mechanism_audit(result)
    audit = result.trace.audit
    @test audit.point_channel_updates == 2
    @test audit.point_likelihood_passes == 2
    @test audit.gaussian_channel_updates == 2
    @test audit.message_state_initializations == 1
    @test audit.message_rebases == 1
    @test audit.normalized_minsum_sweeps == 6
    @test audit.normalized_minsum_calls == 6
    @test audit.first_pass_sweeps == 3
    @test audit.second_pass_sweeps == 3
    @test audit.decision_directed_refits == 1
    @test audit.certificate_evaluations == 6
    @test audit.coded_cavity_refits == 1
    @test audit.likelihood_refreshes == 2
    @test audit.dynamic_state_reuses == 0
    @test audit.sum_product_sweeps == 0
    @test audit.covariance_aware_llr_evaluations == 0
    @test audit.channel_gradient_steps == 0
    @test audit.cccp_updates == 0
    @test audit.droot_updates == 0
    @test audit.decoder_entrypoint_calls == 0
    @test audit.fallback_calls == 0
    @test result.messages.sweeps == 6
    @test result.messages.rebases == 1
    @test length(result.trace.syndrome_history) == 6
    @test length(result.trace.certificate_history) == 6
    @test result.trace.check_rule == :normalized_min_sum
    @test result.trace.normalized_minsum_alpha == 0.8
    @test result.trace.message_retention == 1.0
    @test result.trace.covariance_used_in_likelihood === false
    @test result.trace.no_external_decoder === true
    @test result.trace.no_fallback_output === true
    @test result.trace.truth_dependent_selection === false
    @test result.trace.decoder_audit.bp_calls == 0
    @test all(iszero, values(result.trace.decoder_audit.work))
    nothing
end

@testset "six-sweep two-pass schedule resets a prepared p15 plan" begin
    receiver, payload_bits, fc, fs = p15_receiver()
    plan = RX.prepare_physical_point_nms_2pass(
        receiver, payload_bits, fc, fs)
    @test payload_bits == P2.PAYLOAD_BITS
    @test count(plan.physical.fixed) == P2.FIXED_BITS
    @test size(plan.unscaled_atoms) == (12, 3, P2.ACTIVE_OBSERVATIONS)
    static_atoms = copy(plan.unscaled_atoms)

    @testset "point response is the unconjugated 12-path sum" begin
        atoms = plan.physical.basis.atoms
        @inbounds for row in axes(atoms, 3), term in axes(atoms, 2),
                      path in axes(atoms, 1)
            plan.physical.basis.source_carriers[term, row] == 0 && continue
            atoms[path, term, row] = complex(
                0.003path + 0.0002term + 0.00001row,
                -0.004path + 0.0001term - 0.00002row)
        end
        @inbounds for path in eachindex(plan.belief.mean)
            plan.belief.mean[path] =
                complex(0.07path - 0.3, 0.02path + 0.1)
        end
        expected = zeros(ComplexF64, size(plan.point_response))
        row = 0
        @inbounds for (symbol, local_problem) in enumerate(plan.locals)
            for carrier in local_problem.active
                row += 1
                for term in axes(atoms, 2)
                    plan.physical.basis.source_carriers[term, row] == 0 && continue
                    expected[term, carrier, symbol] = sum(
                        atoms[path, term, row] * plan.belief.mean[path]
                        for path in axes(atoms, 1))
                end
            end
        end
        @test row == P2.ACTIVE_OBSERVATIONS
        response = P2._point_response!(plan)
        @test response === plan.point_response
        @test response ≈ expected rtol=3e-15 atol=3e-15
        first_active = findfirst(value -> !iszero(value),
            @view(plan.physical.basis.source_carriers[:, 1]))
        @test first_active !== nothing
        term = something(first_active)
        unconjugated = sum(atoms[path, term, 1] * plan.belief.mean[path]
                           for path in axes(atoms, 1))
        conjugated = dot(@view(atoms[:, term, 1]), plan.belief.mean)
        @test unconjugated != conjugated
        P2._scrub_dynamic!(plan)
        test_dynamic_state_scrubbed(plan)
        @test plan.unscaled_atoms == static_atoms
    end

    waveform = synthetic_frame(plan)

    first = RX.decode_physical_point_nms_2pass(plan, waveform)
    test_mechanism_audit(first)
    test_dynamic_state_scrubbed(plan)
    @test plan.unscaled_atoms == static_atoms

    second = RX.decode_physical_point_nms_2pass(plan, waveform)
    test_mechanism_audit(second)
    test_dynamic_state_scrubbed(plan)
    @test plan.unscaled_atoms == static_atoms

    @test first.payload == second.payload
    @test first.decoder_bits == second.decoder_bits
    @test first.posterior == second.posterior
    @test first.terminal_channel_mean == second.terminal_channel_mean
    @test first.terminal_channel_llr == second.terminal_channel_llr
    @test first.messages.q.data == second.messages.q.data
    @test first.messages.r.data == second.messages.r.data
    @test first.trace.syndrome_history == second.trace.syndrome_history
    @test first.trace.certificate_history == second.trace.certificate_history
    @test first.trace.first_channel_mean == second.trace.first_channel_mean
    @test first.trace.first_channel_llr == second.trace.first_channel_llr
    @test first.trace.pilot_scores == second.trace.pilot_scores
    @test first.trace.normalization_scales == second.trace.normalization_scales
    @test first.trace.normalized_noise_variances ==
        second.trace.normalized_noise_variances
end
