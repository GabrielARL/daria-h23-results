module PhysicalPointNMS2PassRedCurvePilotGrid

using FFTW
using LinearAlgebra
using JadeJcade

# This opt-in module reuses the already loaded frozen P15 core and only
# generalizes the geometry registry.  The six-sweep NMS/point-MAP cost
# function is unchanged.  It is deliberately separate from the frozen
# campaign module so old p025/p05/p15 receipts remain reproducible.
using ..PhysicalPointNMS2Pass
const P15 = PhysicalPointNMS2Pass
const PB = P15.PB
const RC = P15.RC

const ATTEMPT_ID = "R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001"
const SOURCE_ATTEMPT_ID = P15.ATTEMPT_ID

const REGISTERED_GEOMETRIES = (
    p025=(payload_bits=2_284, pilots_per_symbol=25, fixed_bits=250),
    p05=(payload_bits=2_024, pilots_per_symbol=51, fixed_bits=510),
    p07=(payload_bits=1_824, pilots_per_symbol=71, fixed_bits=710),
    p10=(payload_bits=1_514, pilots_per_symbol=102, fixed_bits=1_020),
    p12=(payload_bits=1_314, pilots_per_symbol=122, fixed_bits=1_220),
    p18=(payload_bits=694, pilots_per_symbol=184, fixed_bits=1_840),
    p20=(payload_bits=494, pilots_per_symbol=204, fixed_bits=2_040),
    p22=(payload_bits=294, pilots_per_symbol=224, fixed_bits=2_240),
    p15=(payload_bits=1_004, pilots_per_symbol=153, fixed_bits=1_530),
    p07r05=(payload_bits=4_374, pilots_per_symbol=71, fixed_bits=710),
    p10r05=(payload_bits=4_064, pilots_per_symbol=102, fixed_bits=1_020),
    p12r05=(payload_bits=3_864, pilots_per_symbol=122, fixed_bits=1_220),
    p18r05=(payload_bits=3_244, pilots_per_symbol=184, fixed_bits=1_840),
    p20r05=(payload_bits=3_044, pilots_per_symbol=204, fixed_bits=2_040),
    p22r05=(payload_bits=2_844, pilots_per_symbol=224, fixed_bits=2_240),
)

const PLAN_CACHE = Dict{Symbol,Any}()
const PLAN_PREPARATIONS = Dict{Symbol,Int}()
const PLAN_CACHE_LOCK = ReentrantLock()

export ATTEMPT_ID, SOURCE_ATTEMPT_ID, REGISTERED_GEOMETRIES,
       prepare_registered_plan, cached_registered_plan,
       decode_prepared, decode_registered, clear_plan_cache!, plan_cache_snapshot,
       dynamic_scrub_issues

function _registered_spec(payload_length)
    payload = RC._positive_nbits(payload_length)
    for configuration in keys(REGISTERED_GEOMETRIES)
        spec = getproperty(REGISTERED_GEOMETRIES, configuration)
        payload == spec.payload_bits && return merge(spec, (; configuration))
    end
    throw(ArgumentError(
        "registered pilot-grid transfer has no payload geometry for $payload bits"))
end

function _validate_receiver_boundary(receiver, payload_length, fc, fs)
    receiver.mode === :joint_cz && receiver.ldpc_scope === :frame ||
        throw(ArgumentError("candidate requires frame-scoped joint CZ"))
    receiver.sync && throw(ArgumentError(
        "candidate requires already-acquired corrected samples"))
    receiver.decoder_feedback_adapter === nothing || throw(ArgumentError(
        "candidate may not use a decoder feedback adapter"))
    isvalid(receiver, fc, fs) || throw(ArgumentError("invalid receiver geometry"))
    payload = RC._require_frame_payload(
        receiver, RC._positive_nbits(payload_length))
    spec = _registered_spec(payload)
    payload == spec.payload_bits || error("registered payload validation changed")
    spec
end

function _validate_registered_geometry(modem, code, layouts, physical, spec)
    Int(modem.nc) == 1024 && modem.bpc == 2 || throw(ArgumentError(
        "registered Red transfer requires the n1024 QPSK geometry"))
    modem.mode === :joint_cz && modem.ldpc_scope === :frame ||
        throw(ArgumentError("registered Red transfer requires frame-scoped joint CZ"))
    modem.joint_cz_ici_half_width == 1 || throw(ArgumentError(
        "registered point response requires centre plus two adjacent terms"))
    modem.residual_cfo_candidates == (0.0,) &&
        modem.residual_cfo_keep_count == 1 || throw(ArgumentError(
        "registered speed approximation is the zero-residual-CFO mechanism"))
    length(layouts) == P15.OFDM_SYMBOLS || throw(ArgumentError(
        "registered frame must contain $(P15.OFDM_SYMBOLS) OFDM symbols"))
    all(layout -> length(layout.pilot_idx) == spec.pilots_per_symbol,
        layouts) || throw(ArgumentError(
        "pilot count does not match registered $(spec.configuration) geometry"))
    sum(layout -> length(layout.pilot_idx), layouts; init=0) ==
        P15.OFDM_SYMBOLS * spec.pilots_per_symbol || throw(ArgumentError(
        "registered pilot total changed"))
    code.n == P15.CODED_BITS || throw(ArgumentError(
        "registered code length changed"))
    count(physical.fixed) == spec.fixed_bits || throw(ArgumentError(
        "fixed-coordinate count does not match registered $(spec.configuration) geometry"))
    spec.payload_bits + spec.fixed_bits + 16 == code.k || throw(ArgumentError(
        "registered payload/fixed-coordinate partition changed"))
    length(physical.observations) == P15.ACTIVE_OBSERVATIONS ||
        throw(ArgumentError("active-observation count changed"))
    length(code.check_vars) > 0 || throw(ArgumentError(
        "parity-check graph is empty"))
    sum(length, code.check_vars; init=0) > 0 ||
        throw(ArgumentError("Tanner graph is empty"))
    size(physical.basis.atoms) == (12, 3, P15.ACTIVE_OBSERVATIONS) ||
        throw(ArgumentError("physical-basis shape changed"))
    nothing
end

function _construct_generalized_plan(receiver, payload_length, fc, fs, spec)
    # Keep the completed p15 preparation path byte-for-byte authoritative.
    spec.configuration === :p15 &&
        return P15.prepare(receiver, payload_length, fc, fs)

    modem = deepcopy(receiver)
    modem.residual_cfo_candidates = (0.0,)
    modem.residual_cfo_keep_count = 1
    modem.decoder_audit = nothing
    code = RC._code(modem)
    layouts = RC._frame_layouts(modem, fs)
    locals = [P15._static_local(modem, code, layout) for layout in layouts]
    physical, unscaled_atoms, observation_symbols =
        P15._build_static_physical(modem, code, locals)
    _validate_registered_geometry(modem, code, layouts, physical, spec)

    payload = spec.payload_bits
    workspace = PB._Workspace(physical, payload)
    belief = PB.GaussianChannelBelief(physical)
    options = PB.Options(
        iterations=P15.TOTAL_SWEEPS,
        minimum_iterations=P15.TOTAL_SWEEPS,
        early_exit=false,
        message_damping=1.0,
        channel_natural_damping=1.0,
        llr_clip=P15.APPLIED_LLR_CLIP,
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
    P15.PreparedPlan(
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

"""Construct an uncached plan for exactly one registered Red configuration."""
function prepare_registered_plan(receiver, payload_length, fc, fs)
    spec = _validate_receiver_boundary(receiver, payload_length, fc, fs)
    plan = _construct_generalized_plan(
        receiver, spec.payload_bits, Float64(fc), Float64(fs), spec)
    _validate_registered_geometry(
        plan.modem, plan.code, plan.layouts, plan.physical, spec)
    plan.payload_length == spec.payload_bits || error(
        "prepared payload length does not match registered configuration")
    # The completed core scrubs at the start and end of every decode.  Scrub
    # once here as well so a newly cached plan begins in that same empty state
    # rather than retaining constructor sentinels such as unit variances.
    P15._scrub_dynamic!(plan)
    plan
end

function _same_layout(left, right)
    for name in (
        :active, :pilot_idx, :pilot_syms, :data_idx, :bit_indices,
        :active_rank,
    )
        hasproperty(left, name) && hasproperty(right, name) || return false
        getproperty(left, name) == getproperty(right, name) || return false
    end
    true
end

function _require_cache_compatible(plan, receiver, spec, fc, fs)
    plan.payload_length == spec.payload_bits || error(
        "cached plan payload changed for $(spec.configuration)")
    plan.fc == Float64(fc) && plan.fs == Float64(fs) || error(
        "cached plan frequency geometry changed for $(spec.configuration)")
    for name in (
        :nc, :np, :bpc, :partial_fft_parts, :mode, :ldpc_scope,
        :joint_cz_ici_half_width,
    )
        getproperty(plan.modem, name) == getproperty(receiver, name) || error(
            "cached plan modem field `$name` changed for $(spec.configuration)")
    end
    code = RC._code(receiver)
    code.n == plan.code.n && code.k == plan.code.k &&
        code.check_vars == plan.code.check_vars || error(
        "cached plan code graph changed for $(spec.configuration)")
    layouts = RC._frame_layouts(receiver, fs)
    length(layouts) == length(plan.layouts) || error(
        "cached plan layout count changed for $(spec.configuration)")
    all(_same_layout(pair...) for pair in zip(layouts, plan.layouts)) || error(
        "cached plan layout mapping changed for $(spec.configuration)")
    _validate_registered_geometry(
        plan.modem, plan.code, plan.layouts, plan.physical, spec)
    plan
end

"""Return the one locked, reusable plan for a registered configuration."""
function cached_registered_plan(receiver, payload_length, fc, fs)
    spec = _validate_receiver_boundary(receiver, payload_length, fc, fs)
    lock(PLAN_CACHE_LOCK)
    try
        if haskey(PLAN_CACHE, spec.configuration)
            return _require_cache_compatible(
                PLAN_CACHE[spec.configuration], receiver, spec, fc, fs)
        end
        plan = prepare_registered_plan(
            receiver, spec.payload_bits, Float64(fc), Float64(fs))
        PLAN_CACHE[spec.configuration] = plan
        PLAN_PREPARATIONS[spec.configuration] =
            get(PLAN_PREPARATIONS, spec.configuration, 0) + 1
        plan
    finally
        unlock(PLAN_CACHE_LOCK)
    end
end

function clear_plan_cache!()
    lock(PLAN_CACHE_LOCK)
    try
        any(islocked(plan.call_lock) for plan in values(PLAN_CACHE)) &&
            error("cannot clear a plan cache during a decode call")
        empty!(PLAN_CACHE)
        empty!(PLAN_PREPARATIONS)
    finally
        unlock(PLAN_CACHE_LOCK)
    end
    nothing
end

function plan_cache_snapshot()
    lock(PLAN_CACHE_LOCK)
    try
        (; configurations=sort!(collect(keys(PLAN_CACHE)); by=string),
           preparations=copy(PLAN_PREPARATIONS),
           plans=copy(PLAN_CACHE))
    finally
        unlock(PLAN_CACHE_LOCK)
    end
end

function dynamic_scrub_issues(plan)
    issues = String[]
    all(parts -> all(iszero, parts), plan.observations) ||
        push!(issues, "partial-FFT observations survived the call")
    all(iszero, plan.fft_chunk) || push!(issues, "FFT chunk survived the call")
    all(parts -> all(iszero, parts), plan.full_ffts) ||
        push!(issues, "full FFTs survived the call")
    all(parts -> all(iszero, parts), plan.pilot_responses) ||
        push!(issues, "pilot responses survived the call")
    all(parts -> all(iszero, parts), plan.pilot_response_errors) ||
        push!(issues, "pilot-response errors survived the call")
    all(parts -> all(iszero, parts), plan.interpolated_responses) ||
        push!(issues, "interpolated responses survived the call")
    for name in (
        :normalized_y, :scales, :noise_variances, :pilot_scores,
        :point_response, :point_llrs, :applied_llrs, :assigned_bits,
        :symbol_workspace, :sufficient_workspace,
    )
        all(iszero, getproperty(plan, name)) ||
            push!(issues, "dynamic plan field `$name` survived the call")
    end
    for (name, value) in (
        (:physical_observations, plan.physical.observations),
        (:physical_noise_variances, plan.physical.noise_variances),
        (:scaled_physical_atoms, plan.physical.basis.atoms),
    )
        all(iszero, value) || push!(issues, "dynamic field `$name` survived the call")
    end
    for name in fieldnames(typeof(plan.workspace))
        value = getfield(plan.workspace, name)
        value isa AbstractArray || continue
        all(iszero, value) || push!(issues, "workspace field `$name` survived the call")
    end
    isempty(plan.workspace.touched_bits) ||
        push!(issues, "workspace touched-bit list survived the call")
    plan.belief.updates == 0 || push!(issues, "channel update count survived the call")
    plan.belief.mean == plan.physical.prior_mean ||
        push!(issues, "channel mean survived the call")
    plan.modem.decoder_audit === nothing ||
        push!(issues, "decoder audit survived the call")
    islocked(plan.call_lock) && push!(issues, "plan call lock remained locked")
    issues
end

function _audit_mechanism(trace, spec)
    trace.attempt_id == P15.ATTEMPT_ID || error(
        "completed p15 core attempt identity changed")
    trace.residual_cfo_subcarriers == 0.0 && trace.cfo_candidate_count == 1 ||
        error("zero-CFO mechanism changed")
    audit = trace.audit
    audit.point_channel_updates == 2 || error("point-channel update count changed")
    audit.gaussian_channel_updates == 2 || error("point-MAP solve count changed")
    audit.point_likelihood_passes == 2 || error("point-likelihood count changed")
    audit.message_state_initializations == 1 || error(
        "message-state initialization count changed")
    audit.message_rebases == 1 || error("message-rebase count changed")
    audit.normalized_minsum_sweeps == 6 || error(
        "normalized-min-sum sweep count changed")
    audit.coded_cavity_refits == 1 || error("coded-cavity refit count changed")
    audit.fallback_calls == 0 || error("fallback call count changed")
    trace.fixed_coordinate_count == spec.fixed_bits || error(
        "trace fixed-coordinate count changed")
    audit
end

function _campaign_trace(trace, spec)
    audit = _audit_mechanism(trace, spec)
    merge(trace, (;
        attempt_id=ATTEMPT_ID,
        source_attempt_id=SOURCE_ATTEMPT_ID,
        geometry_generalization=:registered_pilot_grid_n1024,
        registered_configuration=spec.configuration,
        registered_payload_bits=spec.payload_bits,
        registered_pilots_per_symbol=spec.pilots_per_symbol,
        registered_fixed_coordinate_count=spec.fixed_bits,
        campaign_launch_authorized=true,
        authorization_scope=:descriptive_red_population_transfer,
        # These three counters audit calls to an external decoder route.  The
        # six in-mechanism normalized-min-sum sweeps are recorded separately.
        bp_calls=0,
        minsum_calls=0,
        decoder_derivative_calls=0,
        point_channel_updates=audit.point_channel_updates,
        gaussian_channel_updates=audit.gaussian_channel_updates,
        point_likelihood_passes=audit.point_likelihood_passes,
        message_state_initializations=audit.message_state_initializations,
        message_rebases=audit.message_rebases,
        normalized_minsum_sweeps=audit.normalized_minsum_sweeps,
        coded_cavity_refits=audit.coded_cavity_refits,
        fallback_calls=audit.fallback_calls,
    ))
end

"""Decode with an explicitly prepared registered plan."""
function decode_prepared(plan, waveform;
                         time_limit::Real=5.0, observer=nothing)
    spec = _registered_spec(plan.payload_length)
    _validate_registered_geometry(
        plan.modem, plan.code, plan.layouts, plan.physical, spec)
    before = copy(waveform)
    outcome = P15.decode(plan, waveform; time_limit, observer)
    waveform == before || error("receiver modified the supplied waveform")
    issues = dynamic_scrub_issues(plan)
    isempty(issues) || error(
        "prepared plan retained dynamic frame state: " * join(issues, "; "))
    trace = _campaign_trace(outcome.trace, spec)
    merge(outcome, (; trace))
end

"""Campaign-compatible decode using the registered per-configuration cache."""
function decode_registered(receiver, waveform, payload_length, fc, fs;
                           time_limit::Real=5.0, observer=nothing)
    spec = _validate_receiver_boundary(receiver, payload_length, fc, fs)
    plan = cached_registered_plan(
        receiver, spec.payload_bits, Float64(fc), Float64(fs))
    decode_prepared(plan, waveform; time_limit, observer)
end

end # module PhysicalPointNMS2PassRedCurve
