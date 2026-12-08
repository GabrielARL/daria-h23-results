module PhysicalPointNMS2Pass

using FFTW
using LinearAlgebra
using JadeJcade

using ..PhysicalBasisGaussianSP
using ..PhysicalBasisGaussianSPSpeed

const RC = JadeJcade.ReceiverCore
const PersistentEdge = RC.PersistentEdge
const PB = PhysicalBasisGaussianSPSpeed

const ATTEMPT_ID = "R2-PHYSICAL-POINT-NMS-2PASS-P15-001"
const SOURCE_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-SPEED-002"
const PAYLOAD_BITS = 1004
const CODED_BITS = 10_200
const FIXED_BITS = 1_530
const OFDM_SYMBOLS = 5
const PILOTS_PER_SYMBOL = 153
const PILOT_SYMBOLS = 765
const ACTIVE_OBSERVATIONS = 5_100
const PARITY_CHECKS = 7_650
const TANNER_EDGES = 43_350
const FIRST_SWEEPS = 3
const SECOND_SWEEPS = 3
const TOTAL_SWEEPS = FIRST_SWEEPS + SECOND_SWEEPS
const NMS_ALPHA = 0.8
const APPLIED_LLR_CLIP = 50.0

export PreparedPlan, prepare, decode

"""Prepared, serially reusable state for the frozen p15 diagnostic.

Only geometry, immutable mappings, unscaled physical atoms, and empty numeric
workspaces persist. `decode` holds `call_lock` and scrubs every waveform-derived
buffer both before and after a call.
"""
mutable struct PreparedPlan{M,C,L,SL,P,W,B,O}
    modem::M
    code::C
    layouts::L
    locals::SL
    physical::P
    workspace::W
    belief::B
    options::O
    payload_length::Int
    fc::Float64
    fs::Float64
    unscaled_atoms::Array{ComplexF64,3}
    observation_symbols::Vector{Int}
    observations::Vector{Matrix{ComplexF64}}
    fft_chunk::Vector{ComplexF64}
    full_ffts::Vector{Vector{ComplexF64}}
    pilot_positions::Vector{Vector{Int}}
    pilot_responses::Vector{Vector{ComplexF64}}
    pilot_response_errors::Vector{Vector{Float64}}
    interpolated_responses::Vector{Vector{ComplexF64}}
    normalized_y::Matrix{ComplexF64}
    scales::Vector{Float64}
    noise_variances::Vector{Float64}
    pilot_scores::Vector{Float64}
    point_response::Array{ComplexF64,3}
    point_llrs::Vector{Float64}
    applied_llrs::Vector{Float64}
    assigned_bits::BitVector
    symbol_workspace::Vector{ComplexF64}
    sufficient_workspace::Vector{ComplexF64}
    call_lock::ReentrantLock
end

function _static_local(modem, code, layout)
    template = RC._joint_cz_local_problem(
        modem, code, layout, zeros(ComplexF64, Int(modem.nc));
        ici_half_width=1, frame_slice=true)
    # Omit h0 and full_fft: they are waveform-derived fields of the general
    # joint-CZ local problem and are recomputed into call workspaces below.
    (; m=template.m, code=template.code, layout=template.layout,
       active=template.active, active_slots=template.active_slots,
       symbol_slots=template.symbol_slots,
       fixed_symbols=template.fixed_symbols,
       pilot_idx=template.pilot_idx, data_idx=template.data_idx,
       bit_indices=template.bit_indices, inner_mask=template.inner_mask,
       inner_bits=template.inner_bits, fixed_mask=template.fixed_mask,
       fixed_bits=template.fixed_bits,
       ici_half_width=template.ici_half_width,
       offsets=template.offsets, neighbor_idx=template.neighbor_idx,
       smooth_edges=template.smooth_edges)
end

function _build_static_physical(modem, code, locals)
    N = Int(modem.nc)
    observations = sum(local_problem -> length(local_problem.active), locals; init=0)
    terms = size(first(locals).neighbor_idx, 1)
    observed_carriers = Vector{Int}(undef, observations)
    source_carriers = zeros(Int, terms, observations)
    branches = ones(Int, observations)
    sample_offsets = Vector{Float64}(undef, observations)
    observation_symbols = Vector{Int}(undef, observations)
    i_bits = zeros(Int, terms, observations)
    q_bits = zeros(Int, terms, observations)
    fixed_symbols = zeros(ComplexF64, terms, observations)
    row = 0
    @inbounds for (symbol, local_problem) in enumerate(locals)
        fft_start = (symbol - 1) * (N + Int(modem.np)) + Int(modem.np)
        for carrier in local_problem.active
            row += 1
            observed_carriers[row] = carrier
            sample_offsets[row] = fft_start
            observation_symbols[row] = symbol
            for term in 1:terms
                neighbor = local_problem.neighbor_idx[term, carrier]
                source_carriers[term, row] = neighbor
                neighbor == 0 && continue
                slot = local_problem.symbol_slots[neighbor]
                if slot == 0
                    fixed_symbols[term, row] = local_problem.fixed_symbols[neighbor]
                else
                    i_bits[term, row] = local_problem.bit_indices[1, slot]
                    q_bits[term, row] = local_problem.bit_indices[2, slot]
                end
            end
        end
    end
    row == observations || error("static physical observation count changed")

    unscaled_basis = PB.build_basis(
        N, 1, branches, observed_carriers, source_carriers;
        atom_scales=ones(Float64, observations), sample_offsets,
        delays=PB.DEFAULT_DELAYS, dopplers=PB.DEFAULT_DOPPLERS)
    scaled_basis = PB.PhysicalBasis(
        zeros(ComplexF64, size(unscaled_basis.atoms)),
        unscaled_basis.source_carriers,
        unscaled_basis.observed_carriers,
        unscaled_basis.branches,
        unscaled_basis.sample_offsets,
        unscaled_basis.delays_samples,
        unscaled_basis.dopplers_bins)
    fixed = first(locals).inner_mask
    fixed_bits = first(locals).inner_bits
    all(local_problem -> local_problem.inner_mask == fixed &&
            local_problem.inner_bits == fixed_bits,
        locals) || error("fixed-coordinate mapping differs across OFDM symbols")
    physical = PB.Problem(;
        m=modem, code, fixed, fixed_bits,
        observations=zeros(ComplexF64, observations),
        noise_variances=ones(Float64, observations),
        basis=scaled_basis, i_bits, q_bits, fixed_symbols,
        prior_mean=zeros(ComplexF64, 12),
        prior_covariance=10.0 .* Matrix{ComplexF64}(I, 12, 12))
    physical, copy(unscaled_basis.atoms), observation_symbols
end

function _validate_frozen_geometry(modem, code, layouts, payload_length,
                                   physical)
    payload_length == PAYLOAD_BITS || throw(ArgumentError(
        "this preregistered receiver accepts exactly $PAYLOAD_BITS payload bits"))
    Int(modem.nc) == 1024 && modem.bpc == 2 || throw(ArgumentError(
        "the preregistered p15 FFT/QPSK geometry changed"))
    modem.mode === :joint_cz && modem.ldpc_scope === :frame ||
        throw(ArgumentError("prepared receiver requires frame-scoped joint CZ"))
    modem.joint_cz_ici_half_width == 1 || throw(ArgumentError(
        "the frozen point response requires centre plus two adjacent terms"))
    length(layouts) == OFDM_SYMBOLS || throw(ArgumentError(
        "the preregistered frame must contain $OFDM_SYMBOLS OFDM symbols"))
    all(layout -> length(layout.pilot_idx) == PILOTS_PER_SYMBOL, layouts) &&
        sum(layout -> length(layout.pilot_idx), layouts; init=0) == PILOT_SYMBOLS ||
        throw(ArgumentError("the p15 carrier-pilot geometry changed"))
    code.n == CODED_BITS || throw(ArgumentError("the frozen code length changed"))
    count(physical.fixed) == FIXED_BITS || throw(ArgumentError(
        "the fixed coded-coordinate count changed"))
    length(physical.observations) == ACTIVE_OBSERVATIONS || throw(ArgumentError(
        "the active observation count changed"))
    length(code.check_vars) == PARITY_CHECKS || throw(ArgumentError(
        "the parity-check count changed"))
    sum(length, code.check_vars; init=0) == TANNER_EDGES || throw(ArgumentError(
        "the Tanner-edge count changed"))
    size(physical.basis.atoms) == (12, 3, ACTIVE_OBSERVATIONS) ||
        throw(ArgumentError("the frozen physical-basis shape changed"))
    nothing
end

function prepare(receiver, payload_length, fc, fs)
    receiver.mode === :joint_cz && receiver.ldpc_scope === :frame ||
        throw(ArgumentError("candidate requires frame-scoped joint CZ"))
    receiver.sync && throw(ArgumentError(
        "prepared receiver requires already-acquired corrected samples"))
    receiver.decoder_feedback_adapter === nothing || throw(ArgumentError(
        "candidate may not use a decoder feedback adapter"))
    isvalid(receiver, fc, fs) || throw(ArgumentError("invalid receiver geometry"))
    payload = RC._require_frame_payload(
        receiver, RC._positive_nbits(payload_length))

    modem = deepcopy(receiver)
    modem.residual_cfo_candidates = (0.0,)
    modem.residual_cfo_keep_count = 1
    modem.decoder_audit = nothing
    code = RC._code(modem)
    layouts = RC._frame_layouts(modem, fs)
    locals = [_static_local(modem, code, layout) for layout in layouts]
    physical, unscaled_atoms, observation_symbols =
        _build_static_physical(modem, code, locals)
    _validate_frozen_geometry(modem, code, layouts, payload, physical)

    workspace = PB._Workspace(physical, payload)
    belief = PB.GaussianChannelBelief(physical)
    options = PB.Options(
        iterations=TOTAL_SWEEPS, minimum_iterations=TOTAL_SWEEPS,
        early_exit=false, message_damping=1.0,
        channel_natural_damping=1.0, llr_clip=APPLIED_LLR_CLIP,
        precision_jitter=1e-10)
    N = Int(modem.nc)
    B = Int(modem.partial_fft_parts)
    symbols = length(layouts)
    observations = [zeros(ComplexF64, B, N) for _ in 1:symbols]
    full_ffts = [zeros(ComplexF64, N) for _ in 1:symbols]
    pilot_positions = [Int.(layout.active_rank[layout.pilot_idx])
                       for layout in layouts]
    pilot_responses = [zeros(ComplexF64, length(layout.pilot_idx))
                       for layout in layouts]
    pilot_response_errors = [zeros(Float64, length(layout.pilot_idx))
                             for layout in layouts]
    interpolated_responses = [zeros(ComplexF64, length(layout.active))
                              for layout in layouts]
    PreparedPlan(
        modem, code, layouts, locals, physical, workspace, belief, options,
        payload, Float64(fc), Float64(fs), unscaled_atoms,
        observation_symbols, observations, zeros(ComplexF64, N), full_ffts,
        pilot_positions, pilot_responses, pilot_response_errors,
        interpolated_responses, zeros(ComplexF64, N, symbols),
        zeros(Float64, symbols), zeros(Float64, symbols),
        zeros(Float64, symbols), zeros(ComplexF64, 3, N, symbols),
        zeros(Float64, code.n), zeros(Float64, code.n), falses(code.n),
        zeros(ComplexF64, N), zeros(ComplexF64, N), ReentrantLock())
end

function _frame_observations!(plan::PreparedPlan, waveform)
    modem = plan.modem
    N = Int(modem.nc)
    L = Int(modem.np)
    block_length = N + L
    @inbounds for symbol in eachindex(plan.observations)
        parts = plan.observations[symbol]
        block_start = (symbol - 1) * block_length
        for branch in axes(parts, 1)
            lo, hi = RC._part_bounds(N, Int(modem.partial_fft_parts), branch)
            fill!(plan.fft_chunk, zero(ComplexF64))
            for index in lo:hi
                plan.fft_chunk[index] = waveform[block_start + L + index]
            end
            FFTW.fft!(plan.fft_chunk)
            for carrier in 1:N
                parts[branch, carrier] = plan.fft_chunk[carrier]
            end
        end
        full = plan.full_ffts[symbol]
        for carrier in 1:N
            value = zero(ComplexF64)
            for branch in axes(parts, 1)
                value += parts[branch, carrier]
            end
            full[carrier] = value
        end
    end
    nothing
end

function _pilot_variance!(errors, layout, carriers)
    count = length(layout.pilot_idx)
    count >= 3 || throw(ArgumentError(
        "pilot-variance likelihood requires at least three pilots"))
    @inbounds for held in 1:count
        carrier = layout.pilot_idx[held]
        position = layout.active_rank[carrier]
        response = zero(ComplexF64)
        factor = 2.0
        if held == 1
            response = carriers[layout.pilot_idx[2]] / layout.pilot_syms[2]
        elseif held == count
            response = carriers[layout.pilot_idx[count - 1]] /
                layout.pilot_syms[count - 1]
        else
            left_row, right_row = held - 1, held + 1
            left = layout.active_rank[layout.pilot_idx[left_row]]
            right = layout.active_rank[layout.pilot_idx[right_row]]
            fraction = (position - left) / (right - left)
            left_response = carriers[layout.pilot_idx[left_row]] /
                layout.pilot_syms[left_row]
            right_response = carriers[layout.pilot_idx[right_row]] /
                layout.pilot_syms[right_row]
            response = (1 - fraction) * left_response +
                fraction * right_response
            factor = 1 + (1 - fraction)^2 + fraction^2
        end
        predicted = response * layout.pilot_syms[held]
        errors[held] = abs2(carriers[carrier] - predicted) / factor
    end
    error_power = sum(errors) / count
    active_power = 0.0
    @inbounds for carrier in layout.active
        active_power += abs2(carriers[carrier])
    end
    floor_value = max(eps(Float64),
        1e-8 * active_power / length(layout.active))
    max(error_power, floor_value)
end

function _materialize_dynamic_problem!(plan::PreparedPlan)
    N = Int(plan.modem.nc)
    @inbounds for symbol in eachindex(plan.layouts)
        layout = plan.layouts[symbol]
        full = plan.full_ffts[symbol]
        responses = plan.pilot_responses[symbol]
        positions = plan.pilot_positions[symbol]
        for pilot in eachindex(responses)
            responses[pilot] = full[layout.pilot_idx[pilot]] /
                layout.pilot_syms[pilot]
        end
        interpolated = plan.interpolated_responses[symbol]
        response_power = 0.0
        for (slot, carrier) in enumerate(layout.active)
            value = RC._interp_response(
                positions, responses, layout.active_rank[carrier])
            interpolated[slot] = value
            response_power += abs2(value)
        end
        scale = sqrt(max(response_power / length(interpolated), eps(Float64)))
        raw_variance = _pilot_variance!(
            plan.pilot_response_errors[symbol], layout, full)
        pilot_power = 0.0
        for carrier in layout.pilot_idx
            pilot_power += abs2(full[carrier])
        end
        plan.scales[symbol] = scale
        plan.noise_variances[symbol] = raw_variance / abs2(scale)
        plan.pilot_scores[symbol] = raw_variance /
            max(pilot_power / length(layout.pilot_idx), eps(Float64))
        for carrier in 1:N
            plan.normalized_y[carrier, symbol] = full[carrier] / scale
        end
    end

    scaled_atoms = plan.physical.basis.atoms
    row = 0
    @inbounds for (symbol, local_problem) in enumerate(plan.locals)
        inverse_scale = inv(plan.scales[symbol])
        for carrier in local_problem.active
            row += 1
            plan.physical.observations[row] =
                plan.normalized_y[carrier, symbol]
            plan.physical.noise_variances[row] =
                plan.noise_variances[symbol]
            for term in axes(scaled_atoms, 2), path in axes(scaled_atoms, 1)
                scaled_atoms[path, term, row] =
                    inverse_scale * plan.unscaled_atoms[path, term, row]
            end
        end
    end
    row == ACTIVE_OBSERVATIONS || error("dynamic observation count changed")
    all(isfinite, plan.normalized_y) && all(isfinite, scaled_atoms) &&
        all(value -> isfinite(value) && value > 0,
            plan.physical.noise_variances) ||
        throw(ArgumentError("nonfinite dynamic physical problem"))
    nothing
end

function _reset_belief!(plan::PreparedPlan)
    belief = plan.belief
    copyto!(belief.precision, belief.prior_precision)
    copyto!(belief.information, belief.prior_information)
    copyto!(belief.covariance, plan.physical.prior_covariance)
    copyto!(belief.mean, plan.physical.prior_mean)
    belief.updates = 0
    belief
end

function _initial_bit_means!(means, problem)
    fill!(means, 0.0)
    @inbounds for bit in eachindex(means)
        problem.fixed[bit] || continue
        means[bit] = PersistentEdge._fixed_bipolar(problem, bit)
    end
    means
end

function _point_response!(plan::PreparedPlan)
    fill!(plan.point_response, zero(ComplexF64))
    atoms = plan.physical.basis.atoms
    row = 0
    @inbounds for (symbol, local_problem) in enumerate(plan.locals)
        for carrier in local_problem.active
            row += 1
            plan.physical.basis.observed_carriers[row] == carrier ||
                error("physical observation order changed")
            for term in axes(atoms, 2)
                source = local_problem.neighbor_idx[term, carrier]
                source == plan.physical.basis.source_carriers[term, row] ||
                    error("physical source-carrier mapping changed")
                source == 0 && continue
                value = zero(ComplexF64)
                # Do not use dot: Julia conjugates its first argument.
                for path in axes(atoms, 1)
                    value += atoms[path, term, row] * plan.belief.mean[path]
                end
                plan.point_response[term, carrier, symbol] = value
            end
        end
    end
    row == ACTIVE_OBSERVATIONS || error("point-response row count changed")
    plan.point_response
end

function _native_view(plan::PreparedPlan)
    (; m=plan.modem, code=plan.code, locals=plan.locals,
       y=plan.normalized_y, variances=plan.noise_variances,
       fixed=plan.physical.fixed, fixed_bits=plan.physical.fixed_bits,
       nbits=plan.code.n)
end

function _point_likelihood!(plan::PreparedPlan)
    state = (; C=plan.point_response, x=plan.workspace.bit_means)
    PersistentEdge._channel_llrs!(
        plan.point_llrs, plan.assigned_bits, plan.symbol_workspace,
        plan.sufficient_workspace, _native_view(plan), state;
        variance_weight=1.0)
    @inbounds for bit in eachindex(plan.point_llrs)
        plan.applied_llrs[bit] = clamp(
            plan.point_llrs[bit], -APPLIED_LLR_CLIP, APPLIED_LLR_CLIP)
    end
    all(isfinite, plan.applied_llrs) ||
        throw(ArgumentError("nonfinite point-channel likelihood"))
    plan.applied_llrs
end

function _certificate!(plan::PreparedPlan, messages)
    known = PB._known_bits_valid(messages.bits, plan.physical)
    crc = PB._crc_gate!(
        plan.workspace, plan.physical, messages.posterior,
        plan.payload_length)
    certificate = messages.syndrome == 0 && known && crc !== false
    (; syndrome=messages.syndrome, known_bits_valid=known,
       crc_valid=crc, certificate_valid=certificate)
end

function _payload_from_bits(plan::PreparedPlan, bits)
    metrics = Vector{Float64}(undef, length(bits))
    @inbounds for index in eachindex(bits)
        metrics[index] = bits[index] ? 1.0 : -1.0
    end
    payload_metrics = Vector{Float64}(undef, plan.payload_length)
    written = RC._write_payload_metrics!(
        payload_metrics, 1, plan.modem, plan.code, metrics,
        plan.payload_length)
    written == plan.payload_length + 1 ||
        error("payload reconstruction length changed")
    payload = BitVector(undef, plan.payload_length)
    @inbounds for index in eachindex(payload)
        payload[index] = payload_metrics[index] > 0
    end
    payload
end

function _clear_workspace!(workspace)
    for field in fieldnames(typeof(workspace))
        value = getfield(workspace, field)
        if value isa AbstractArray
            fill!(value, zero(eltype(value)))
        end
    end
    empty!(workspace.touched_bits)
    nothing
end

function _scrub_dynamic!(plan::PreparedPlan)
    for parts in plan.observations
        fill!(parts, zero(ComplexF64))
    end
    fill!(plan.fft_chunk, zero(ComplexF64))
    for full in plan.full_ffts
        fill!(full, zero(ComplexF64))
    end
    for response in plan.pilot_responses
        fill!(response, zero(ComplexF64))
    end
    for errors in plan.pilot_response_errors
        fill!(errors, 0.0)
    end
    for response in plan.interpolated_responses
        fill!(response, zero(ComplexF64))
    end
    fill!(plan.normalized_y, zero(ComplexF64))
    fill!(plan.scales, 0.0)
    fill!(plan.noise_variances, 0.0)
    fill!(plan.pilot_scores, 0.0)
    fill!(plan.physical.observations, zero(ComplexF64))
    fill!(plan.physical.noise_variances, 0.0)
    fill!(plan.physical.basis.atoms, zero(ComplexF64))
    fill!(plan.point_response, zero(ComplexF64))
    fill!(plan.point_llrs, 0.0)
    fill!(plan.applied_llrs, 0.0)
    fill!(plan.assigned_bits, false)
    fill!(plan.symbol_workspace, zero(ComplexF64))
    fill!(plan.sufficient_workspace, zero(ComplexF64))
    _clear_workspace!(plan.workspace)
    _reset_belief!(plan)
    plan.modem.decoder_audit = nothing
    nothing
end

function _decode_locked(plan::PreparedPlan, waveform, time_limit, observer)
    started = time()
    deadline = started + Float64(time_limit)
    received = RC._require_finite_waveform(RC._complex_waveform(waveform))
    length(received) >= RC._frame_sample_count(plan.modem, plan.fs) ||
        throw(ArgumentError("received waveform is shorter than configured frame"))
    audit = RC._SolverDecoderAudit(strategy=:physical_point_nms_2pass)
    plan.modem.decoder_audit = audit

    _frame_observations!(plan, received)
    _materialize_dynamic_problem!(plan)
    observer === nothing || observer(:problem_materialized,
        (; problem=plan.physical, native=_native_view(plan)))

    solve_started = time()
    _initial_bit_means!(plan.workspace.bit_means, plan.physical)
    first_gaussian = PB._update_gaussian_channel!(
        plan.belief, plan.physical, plan.workspace.bit_means,
        plan.workspace, plan.options)
    first_channel_mean = copy(plan.belief.mean)
    _point_response!(plan)
    _point_likelihood!(plan)
    first_likelihood = copy(plan.applied_llrs)
    messages = PersistentEdge._initialize_messages_applied(
        plan.physical, plan.applied_llrs)

    syndrome_history = Vector{Int}(undef, TOTAL_SWEEPS)
    known_bits_history = Vector{Bool}(undef, TOTAL_SWEEPS)
    crc_history = Vector{Union{Nothing,Bool}}(undef, TOTAL_SWEEPS)
    certificate_history = Vector{Bool}(undef, TOTAL_SWEEPS)
    posterior_rms_history = Vector{Float64}(undef, TOTAL_SWEEPS)
    message_change_history = Vector{Float64}(undef, TOTAL_SWEEPS)
    sweep_index = 0
    final_certificate = nothing
    for _ in 1:FIRST_SWEEPS
        sweep_index += 1
        sweep = PersistentEdge.message_sweep!(
            messages, plan.physical; check_rule=:normalized_min_sum,
            damping=1.0, normalized_minsum_alpha=NMS_ALPHA,
            factor_counting_weight=1.0)
        final_certificate = _certificate!(plan, messages)
        syndrome_history[sweep_index] = final_certificate.syndrome
        known_bits_history[sweep_index] = final_certificate.known_bits_valid
        crc_history[sweep_index] = final_certificate.crc_valid
        certificate_history[sweep_index] = final_certificate.certificate_valid
        posterior_rms_history[sweep_index] = sweep.posterior_rms_change
        message_change_history[sweep_index] = sweep.max_message_change
    end

    PB.Reference._coded_cavity_llrs!(
        plan.workspace.bit_cavity_llrs, messages, plan.physical)
    PB._bipolar_means!(
        plan.workspace.bit_means, plan.workspace.bit_cavity_llrs)
    @inbounds for bit in eachindex(plan.workspace.bit_means)
        plan.physical.fixed[bit] || continue
        plan.workspace.bit_means[bit] =
            PersistentEdge._fixed_bipolar(plan.physical, bit)
    end
    second_gaussian = PB._update_gaussian_channel!(
        plan.belief, plan.physical, plan.workspace.bit_means,
        plan.workspace, plan.options)
    _point_response!(plan)
    _point_likelihood!(plan)
    PersistentEdge._rebase_applied_messages!(
        messages, plan.physical, plan.applied_llrs;
        retention=1.0, factor_counting_weight=1.0)

    for _ in 1:SECOND_SWEEPS
        sweep_index += 1
        sweep = PersistentEdge.message_sweep!(
            messages, plan.physical; check_rule=:normalized_min_sum,
            damping=1.0, normalized_minsum_alpha=NMS_ALPHA,
            factor_counting_weight=1.0)
        final_certificate = _certificate!(plan, messages)
        syndrome_history[sweep_index] = final_certificate.syndrome
        known_bits_history[sweep_index] = final_certificate.known_bits_valid
        crc_history[sweep_index] = final_certificate.crc_valid
        certificate_history[sweep_index] = final_certificate.certificate_valid
        posterior_rms_history[sweep_index] = sweep.posterior_rms_change
        message_change_history[sweep_index] = sweep.max_message_change
    end
    sweep_index == TOTAL_SWEEPS || error("six-sweep schedule changed")

    final_certificate === nothing && error("certificate schedule produced no result")
    numerical_valid = all(isfinite, messages.posterior) &&
        all(isfinite, plan.belief.mean) &&
        all(isfinite, plan.belief.covariance) &&
        all(isfinite, plan.applied_llrs) &&
        all(isfinite, plan.point_response)
    status = time() <= deadline ? :completed : :time_limit
    certificate_valid = final_certificate.certificate_valid
    usable_output = numerical_valid && status !== :time_limit
    decoder_bits = BitVector(messages.bits)
    payload = _payload_from_bits(plan, decoder_bits)
    posterior = copy(messages.posterior)
    terminal_channel_mean = copy(plan.belief.mean)
    terminal_channel_llr = copy(plan.applied_llrs)
    solve_seconds = time() - solve_started

    external_work = RC._joint_cz_decoder_message_work(audit)
    audit.bp_calls == 0 &&
        (!hasproperty(audit, :minsum_calls) || audit.minsum_calls == 0) &&
        all(iszero, values(external_work)) ||
        error("candidate invoked an external decoder operation")
    edge_count = sum(length, plan.code.check_vars; init=0)
    mechanism_audit = (;
        point_channel_updates=2,
        point_likelihood_passes=2,
        gaussian_channel_updates=plan.belief.updates,
        message_state_initializations=1,
        message_rebases=messages.rebases,
        normalized_minsum_sweeps=messages.sweeps,
        normalized_minsum_calls=messages.sweeps,
        first_pass_sweeps=FIRST_SWEEPS,
        second_pass_sweeps=SECOND_SWEEPS,
        decision_directed_refits=1,
        certificate_evaluations=TOTAL_SWEEPS,
        dynamic_state_reuses=0,
        parity_check_to_variable_message_updates=edge_count * messages.sweeps,
        parity_variable_to_check_message_updates=edge_count * messages.sweeps,
        observation_factor_updates=length(plan.physical.observations) *
            plan.belief.updates,
        coded_cavity_refits=1,
        likelihood_refreshes=2,
        sum_product_sweeps=0,
        covariance_aware_llr_evaluations=0,
        channel_gradient_steps=0,
        cccp_updates=0,
        droot_updates=0,
        decoder_entrypoint_calls=0,
        fallback_calls=0)
    mechanism_audit.gaussian_channel_updates == 2 ||
        error("Gaussian update count changed")
    mechanism_audit.message_rebases == 1 || error("message rebase count changed")
    mechanism_audit.normalized_minsum_sweeps == TOTAL_SWEEPS ||
        error("normalized-min-sum sweep count changed")

    trace = (;
        attempt_id=ATTEMPT_ID,
        source_attempt_id=SOURCE_ATTEMPT_ID,
        formulation=:prepared_physical_point_map_persistent_normalized_min_sum,
        update_operator=:point_map_three_nms_coded_cavity_refit_three_nms,
        implementation=:prepared_unscaled_basis_and_reusable_workspaces,
        check_rule=:normalized_min_sum,
        normalized_minsum_alpha=NMS_ALPHA,
        nms_alpha=NMS_ALPHA,
        message_damping=1.0,
        message_retention=1.0,
        check_to_variable_retention=1.0,
        factor_counting_weight=1.0,
        applied_llr_clip=APPLIED_LLR_CLIP,
        llr_clip=APPLIED_LLR_CLIP,
        uncertainty_weight=1.0,
        channel_representation=:shared_12_complex_delay_doppler_point_map,
        channel_parameter_count=12,
        delay_count=length(plan.physical.basis.delays_samples),
        doppler_count=length(plan.physical.basis.dopplers_bins),
        delays_samples=copy(plan.physical.basis.delays_samples),
        dopplers_bins=copy(plan.physical.basis.dopplers_bins),
        channel_prior_variance=10.0,
        coded_coordinate_count=length(plan.physical.fixed),
        fixed_coordinate_count=count(plan.physical.fixed),
        active_observation_count=length(plan.physical.observations),
        parity_check_count=length(plan.code.check_vars),
        tanner_edge_count=edge_count,
        residual_cfo_subcarriers=0.0,
        residual_cfo=0.0,
        cfo_candidate_count=1,
        pilot_scores=copy(plan.pilot_scores),
        normalization_scales=copy(plan.scales),
        normalized_noise_variances=copy(plan.noise_variances),
        first_channel_mean,
        terminal_channel_mean=copy(terminal_channel_mean),
        first_channel_llr=first_likelihood,
        terminal_channel_llr=copy(terminal_channel_llr),
        first_gaussian,
        second_gaussian,
        syndrome_history,
        known_bits_history,
        crc_history,
        certificate_history,
        posterior_rms_history,
        message_change_history,
        solve_seconds,
        decode_seconds_internal=time() - started,
        status,
        numerical_valid,
        certificate_valid,
        covariance_used_in_likelihood=false,
        truth_dependent_selection=false,
        no_external_decoder=true,
        no_decoder_derivative=true,
        no_fallback_output=true,
        campaign_launch_authorized=false,
        decoder_audit=(; bp_calls=audit.bp_calls, work=external_work),
        audit=mechanism_audit)
    result = (;
        payload, decoder_bits, posterior, terminal_channel_mean,
        terminal_channel_llr, channel_mean=terminal_channel_mean,
        channel_llr=terminal_channel_llr, messages, status,
        syndrome=final_certificate.syndrome,
        known_bits_valid=final_certificate.known_bits_valid,
        crc_valid=final_certificate.crc_valid,
        certificate_valid, numerical_valid, usable_output, trace)
    observer === nothing || observer(:solved,
        (; problem=plan.physical, result))
    result
end

function decode(plan::PreparedPlan, waveform;
                time_limit::Real=120.0, observer=nothing)
    isfinite(time_limit) && time_limit > 0 ||
        throw(ArgumentError("positive finite time limit required"))
    lock(plan.call_lock)
    try
        _scrub_dynamic!(plan)
        result = _decode_locked(plan, waveform, time_limit, observer)
        observer === nothing || observer(:finished, (; result))
        result
    finally
        _scrub_dynamic!(plan)
        unlock(plan.call_lock)
    end
end

end # module PhysicalPointNMS2Pass
