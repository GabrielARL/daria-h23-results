module FixFastFullC01

using LinearAlgebra
using JadeJcade

# Reuse the registered p025/p05/p15 plan, waveform materialization, CRC gate,
# payload reconstruction, and persistent normalized-min-sum implementation.
include(joinpath(@__DIR__, "..",
                 "rebecca_physical_point_nms_2pass_red_curve_001",
                 "geometry_generalized_receiver.jl"))

# Reuse DARIA's frozen robust temporal full-C channel block.  CAJODE imports
# the JadeJcade package already loaded above; the identity assertion below is
# a hard guard against accidentally mixing two ReceiverCore implementations.
include(joinpath(@__DIR__, "..", "..", "..", "..", "daria",
                 "runtime", "src", "CAJODE.jl"))

const Curve = PhysicalPointNMS2PassRedCurve
const P15 = Curve.P15
const PB = Curve.PB
const RC = JadeJcade.ReceiverCore
const PersistentEdge = RC.PersistentEdge

const S2 = CAJODE.Implementation
const JT = CAJODE.TemporalObjective
const JR = CAJODE.RobustObjective
const JC = CAJODE.CoordinateADMM

const ATTEMPT_ID = "FIX-FAST-FULLC-01"
const SOURCE_ATTEMPT_IDS = (
    fast_curve=Curve.ATTEMPT_ID,
    fast_p15=P15.ATTEMPT_ID,
    daria_channel=CAJODE.FROZEN_ATTEMPT_ID,
)
const FIRST_SWEEPS = 3
const SECOND_SWEEPS = 3
const MAXIMUM_SWEEPS = FIRST_SWEEPS + SECOND_SWEEPS
const TOTAL_SWEEPS = MAXIMUM_SWEEPS
const KERNEL_HALF_WIDTH = 1
const NMS_ALPHA = 0.8
const KKT_TOLERANCE = 1e-10

const CHANNEL_CONFIG = JC.Config(
    expected_variance_weight=1.0,
    channel_anchor_weight=4.0,
    channel_smoothness_weight=0.2,
    beta=0.8,
    rho=3.0,
)
const ROBUST_CONFIG = JR.RobustConfig(CHANNEL_CONFIG, 0.926)

S2.Core === RC || error(
    "FIX-FAST-FULLC-01 loaded DARIA with a different JadeJcade ReceiverCore")
JC.Core === RC || error(
    "FIX-FAST-FULLC-01 loaded the full-C state with a different ReceiverCore")

export ATTEMPT_ID, SOURCE_ATTEMPT_IDS, prepare_registered_plan,
       cached_registered_plan, decode_prepared, decode_registered,
       clear_plan_cache!, plan_cache_snapshot, dynamic_scrub_issues,
       FIRST_SWEEPS, SECOND_SWEEPS, TOTAL_SWEEPS, NMS_ALPHA,
       KERNEL_HALF_WIDTH

const prepare_registered_plan = Curve.prepare_registered_plan
const cached_registered_plan = Curve.cached_registered_plan
const clear_plan_cache! = Curve.clear_plan_cache!
const plan_cache_snapshot = Curve.plan_cache_snapshot
const dynamic_scrub_issues = Curve.dynamic_scrub_issues

@inline _seconds_since(started::UInt64) =
    Float64(time_ns() - started) / 1.0e9

function _validate_noise_power(noise_power::Real)
    value = Float64(noise_power)
    isfinite(value) && value >= 0 || throw(ArgumentError(
        "noise_power must be finite and nonnegative"))
    value
end

function _native_problem(plan)
    problem = RC._joint_cz_problem_from_full_ffts(
        plan.modem, plan.code, plan.layouts, plan.full_ffts; cfo=0.0)
    Int(plan.modem.joint_cz_ici_half_width) == KERNEL_HALF_WIDTH || error(
        "FIX-FAST-FULLC-01 requires K=1")
    size(problem.C0) == (3, Int(plan.modem.nc), length(plan.layouts)) ||
        error("native K=1 channel shape changed")
    problem.nbits == plan.code.n || error("native code length changed")
    problem.fixed == plan.physical.fixed &&
        problem.fixed_bits == plan.physical.fixed_bits || error(
        "native and fast-plan fixed-coordinate mappings differ")
    size(problem.y) == size(plan.normalized_y) || error(
        "native and fast-plan observation shapes differ")
    isapprox(problem.y, plan.normalized_y; rtol=1e-12, atol=1e-12) || error(
        "native and fast-plan normalized observations differ")
    isapprox(problem.variances, plan.noise_variances;
             rtol=1e-12, atol=1e-12) || error(
        "native and fast-plan normalized variances differ")
    problem
end

function _initial_state(problem, plan)
    P15._initial_bit_means!(plan.workspace.bit_means, plan.physical)
    initial_b = Vector{Float64}(undef, problem.nbits)
    initial_x = Vector{Float64}(undef, problem.nbits)
    @inbounds for bit in eachindex(initial_b)
        initial_x[bit] = plan.workspace.bit_means[bit]
        initial_b[bit] = clamp((1.0 - initial_x[bit]) / 2.0, 0.0, 1.0)
    end
    # SPEED-S2's channel-only API is typed on JC.State, but never reads its
    # parity field.  An inert state avoids constructing a 43,350-edge parity
    # plan and, crucially, avoids 7,650 parity-polytope projections that are
    # outside this Route-2 mechanism.
    parity = JC.Parity.ParityState(
        Float64[], Float64[], Float64[], Float64[], Float64[], Int8[],
        Float64[], falses(0), 0, 0, 0, 0)
    state = JC.State(copy(problem.C0), initial_b, initial_x, parity, 0)
    state.steps == 0 || error("DARIA state ran a step during initialization")
    state
end

function _temporal_config(problem, noise_power::Float64)
    pilot_noise = JT.pilot_noise_variance(problem, noise_power)
    derived = JT.derive_prior(
        problem;
        anchor_weight=CHANNEL_CONFIG.channel_anchor_weight,
        pilot_noise,
    )
    all(isfinite, derived.prior.gain) || error(
        "nonfinite temporal transition gain")
    all(value -> isfinite(value) && value > 0,
        derived.prior.precision) || error(
        "nonpositive temporal precision")
    JT.TemporalConfig(ROBUST_CONFIG, derived.prior), pilot_noise, derived.records
end

function _weight_stats(problem, state, config)
    stats = JR.weights(problem, state, config.robust)
    all(value -> isfinite(value) && 0 < value <= 1, stats.w) || error(
        "pseudo-Huber weights left (0,1]")
    stats
end

function _fullc_likelihood!(plan, problem, state)
    PersistentEdge._channel_llrs!(
        plan.point_llrs, plan.assigned_bits, plan.symbol_workspace,
        plan.sufficient_workspace, problem, state;
        variance_weight=CHANNEL_CONFIG.expected_variance_weight)
    PersistentEdge._applied_likelihoods!(
        plan.applied_llrs, problem, plan.point_llrs;
        temperature=1.0, channel_llr_scale=1.0)
    all(isfinite, plan.applied_llrs) || throw(ArgumentError(
        "nonfinite full-C channel likelihood"))
    plan.applied_llrs
end

function _set_cavity_state!(state, plan, messages, problem)
    PB.Reference._coded_cavity_llrs!(
        plan.workspace.bit_cavity_llrs, messages, plan.physical)
    PB._bipolar_means!(
        plan.workspace.bit_means, plan.workspace.bit_cavity_llrs)
    @inbounds for bit in eachindex(state.x)
        value = plan.workspace.bit_means[bit]
        if problem.fixed[bit]
            value = PersistentEdge._fixed_bipolar(problem, bit)
        end
        state.x[bit] = value
        state.b[bit] = clamp((1.0 - value) / 2.0, 0.0, 1.0)
    end
    nothing
end

function _record_sweep!(syndrome_history, known_bits_history, crc_history,
                        certificate_history, posterior_rms_history,
                        message_change_history, plan, messages)
    sweep = PersistentEdge.message_sweep!(
        messages, plan.physical;
        check_rule=:normalized_min_sum,
        damping=1.0,
        normalized_minsum_alpha=NMS_ALPHA,
        factor_counting_weight=1.0)
    certificate = P15._certificate!(plan, messages)
    push!(syndrome_history, certificate.syndrome)
    push!(known_bits_history, certificate.known_bits_valid)
    push!(crc_history, certificate.crc_valid)
    push!(certificate_history, certificate.certificate_valid)
    push!(posterior_rms_history, sweep.posterior_rms_change)
    push!(message_change_history, sweep.max_message_change)
    certificate
end

function _channel_movement_rms(left, right)
    size(left) == size(right) || throw(DimensionMismatch(
        "channel movement operands differ"))
    sqrt(sum(abs2(left[index] - right[index]) for index in eachindex(left)) /
         length(left))
end

function _decode_locked(plan, waveform, noise_power::Float64,
                        time_limit::Real, observer)
    decode_started = time_ns()
    deadline = time() + Float64(time_limit)
    received = RC._require_finite_waveform(RC._complex_waveform(waveform))
    length(received) >= RC._frame_sample_count(plan.modem, plan.fs) ||
        throw(ArgumentError(
            "received waveform is shorter than configured frame"))
    decoder_audit = RC._SolverDecoderAudit(strategy=:fix_fast_fullc_01)
    plan.modem.decoder_audit = decoder_audit

    P15._frame_observations!(plan, received)
    P15._materialize_dynamic_problem!(plan)
    problem = _native_problem(plan)
    observer === nothing || observer(
        :problem_materialized, (; problem=plan.physical, native=problem))

    solve_started = time_ns()
    state = _initial_state(problem, plan)
    initial_parity = (;
        total_updates=state.parity.total_updates,
        projection_calls=state.parity.projection_calls,
        violated_facets=state.parity.violated_facets,
        bisection_steps=state.parity.bisection_steps,
    )
    config, pilot_noise, prior_records =
        _temporal_config(problem, noise_power)
    cache = S2.SolveCache()

    first_weights = _weight_stats(problem, state, config)
    first_channel_update = S2.channel_update!(
        problem, state, first_weights.w, cache;
        config, kkt_tolerance=KKT_TOLERANCE)
    first_channel = copy(state.C)
    first_channel_movement_rms =
        _channel_movement_rms(first_channel, problem.C0)
    _fullc_likelihood!(plan, problem, state)
    first_likelihood = copy(plan.applied_llrs)
    messages = PersistentEdge._initialize_messages_applied(
        problem, plan.applied_llrs)

    syndrome_history = Int[]
    known_bits_history = Bool[]
    crc_history = Union{Nothing,Bool}[]
    certificate_history = Bool[]
    posterior_rms_history = Float64[]
    message_change_history = Float64[]
    sizehint!(syndrome_history, MAXIMUM_SWEEPS)
    sizehint!(known_bits_history, MAXIMUM_SWEEPS)
    sizehint!(crc_history, MAXIMUM_SWEEPS)
    sizehint!(certificate_history, MAXIMUM_SWEEPS)
    sizehint!(posterior_rms_history, MAXIMUM_SWEEPS)
    sizehint!(message_change_history, MAXIMUM_SWEEPS)

    final_certificate = nothing
    first_block_certificate_reached = false
    first_pass_sweeps = 0
    for _ in 1:FIRST_SWEEPS
        final_certificate = _record_sweep!(
            syndrome_history, known_bits_history, crc_history,
            certificate_history, posterior_rms_history,
            message_change_history, plan, messages)
        first_pass_sweeps += 1
        if final_certificate.certificate_valid
            first_block_certificate_reached = true
            break
        end
    end

    # The second channel fit is mandatory even if the first message block has
    # already found a certified word.  Thus every call exercises exactly two
    # cached full-C updates; early exit can only save message sweeps.
    _set_cavity_state!(state, plan, messages, problem)
    second_weights = _weight_stats(problem, state, config)
    second_channel_update = S2.channel_update!(
        problem, state, second_weights.w, cache;
        config, kkt_tolerance=KKT_TOLERANCE)
    terminal_channel = copy(state.C)
    between_channel_fits_rms =
        _channel_movement_rms(terminal_channel, first_channel)
    terminal_channel_movement_rms =
        _channel_movement_rms(terminal_channel, problem.C0)
    _fullc_likelihood!(plan, problem, state)
    terminal_channel_llr = copy(plan.applied_llrs)
    PersistentEdge._rebase_applied_messages!(
        messages, problem, plan.applied_llrs;
        retention=1.0, factor_counting_weight=1.0)

    post_rebase_certificate = P15._certificate!(plan, messages)
    final_certificate = post_rebase_certificate
    early_exit_stage = post_rebase_certificate.certificate_valid ?
        :after_rebase : :none
    second_pass_sweeps = 0
    if !post_rebase_certificate.certificate_valid
        for _ in 1:SECOND_SWEEPS
            final_certificate = _record_sweep!(
                syndrome_history, known_bits_history, crc_history,
                certificate_history, posterior_rms_history,
                message_change_history, plan, messages)
            second_pass_sweeps += 1
            if final_certificate.certificate_valid
                early_exit_stage = :second_message_block
                break
            end
        end
    end
    final_certificate === nothing && error(
        "certificate schedule produced no result")

    cache_record = S2.cache_record(cache)
    workspace_record = S2.workspace_record(cache)
    cache_record.pattern_builds == 1 || error(
        "full-C channel pattern was not built exactly once")
    cache_record.symbolic_analyses == 1 || error(
        "full-C symbolic analysis was not performed exactly once")
    cache_record.numeric_factorizations == 2 || error(
        "full-C channel was not factorized exactly twice")
    cache_record.linear_solves == 2 || error(
        "full-C channel was not solved exactly twice")
    cache_record.numeric_refills == 1 || error(
        "full-C cache was not refilled exactly once")
    cache_record.pattern_mismatches == 0 &&
        cache_record.pattern_fallbacks == 0 &&
        !cache_record.poisoned && cache_record.pattern_intact || error(
        "full-C cache integrity failed")
    workspace_record.bit_workspace_builds == 0 || error(
        "DARIA bit workspace was invoked")
    state.steps == 0 || error("DARIA joint step was invoked")
    state.parity.total_updates == initial_parity.total_updates || error(
        "DARIA parity consensus update was invoked")
    state.parity.projection_calls == initial_parity.projection_calls || error(
        "DARIA parity projection was invoked after initialization")

    status = time() <= deadline ? :completed : :time_limit
    numerical_valid = all(isfinite, messages.posterior) &&
        all(isfinite, terminal_channel) &&
        all(isfinite, terminal_channel_llr) &&
        first_channel_update.stationarity_passed &&
        second_channel_update.stationarity_passed &&
        cache_record.pattern_intact && !cache_record.poisoned
    certificate_valid = final_certificate.certificate_valid
    usable_output = numerical_valid && status !== :time_limit
    decoder_bits = BitVector(messages.bits)
    payload = P15._payload_from_bits(plan, decoder_bits)
    posterior = copy(messages.posterior)
    solve_seconds = _seconds_since(solve_started)

    external_work = RC._joint_cz_decoder_message_work(decoder_audit)
    decoder_audit.bp_calls == 0 &&
        (!hasproperty(decoder_audit, :minsum_calls) ||
         decoder_audit.minsum_calls == 0) &&
        all(iszero, values(external_work)) || error(
        "candidate invoked an external decoder operation")

    edge_count = sum(length, plan.code.check_vars; init=0)
    registered = Curve._registered_spec(plan.payload_length)
    audit = (;
        full_channel_updates=2,
        full_channel_likelihood_passes=2,
        point_channel_updates=0,
        gaussian_channel_updates=0,
        message_state_initializations=1,
        message_rebases=messages.rebases,
        normalized_minsum_sweeps=messages.sweeps,
        normalized_minsum_calls=messages.sweeps,
        maximum_normalized_minsum_sweeps=MAXIMUM_SWEEPS,
        first_pass_sweeps,
        second_pass_sweeps,
        coded_cavity_refits=1,
        decision_directed_refits=1,
        likelihood_refreshes=2,
        certificate_evaluations=messages.sweeps + 1,
        parity_check_to_variable_message_updates=edge_count * messages.sweeps,
        parity_variable_to_check_message_updates=edge_count * messages.sweeps,
        daria_joint_steps=state.steps,
        daria_bit_workspace_builds=workspace_record.bit_workspace_builds,
        daria_parity_updates=
            state.parity.total_updates - initial_parity.total_updates,
        daria_parity_projections_after_initialization=
            state.parity.projection_calls - initial_parity.projection_calls,
        daria_initialization_projection_calls=
            initial_parity.projection_calls,
        sum_product_sweeps=0,
        channel_gradient_steps=0,
        cccp_updates=0,
        droot_updates=0,
        decoder_entrypoint_calls=0,
        fallback_calls=0,
    )
    audit.full_channel_updates == 2 || error(
        "full-C update count changed")
    audit.message_rebases == 1 || error("message rebase count changed")
    audit.normalized_minsum_sweeps ==
        first_pass_sweeps + second_pass_sweeps || error(
        "normalized-min-sum sweep accounting changed")

    trace = (;
        attempt_id=ATTEMPT_ID,
        source_attempt_id=Curve.ATTEMPT_ID,
        source_attempt_ids=SOURCE_ATTEMPT_IDS,
        daria_source_base_commit=CAJODE.SOURCE_BASE_COMMIT,
        daria_source_sha256=CAJODE.SOURCE_SHA256,
        formulation=:persistent_nms_with_full_k1_robust_temporal_channel,
        update_operator=:fullc_three_nms_cavity_fullc_three_nms,
        implementation=:cached_speed_s2_channel_only,
        check_rule=:normalized_min_sum,
        normalized_minsum_alpha=NMS_ALPHA,
        nms_alpha=NMS_ALPHA,
        message_damping=1.0,
        message_retention=1.0,
        factor_counting_weight=1.0,
        maximum_first_pass_sweeps=FIRST_SWEEPS,
        maximum_second_pass_sweeps=SECOND_SWEEPS,
        first_pass_sweeps,
        second_pass_sweeps,
        normalized_minsum_sweeps=messages.sweeps,
        message_state_initializations=1,
        message_rebases=messages.rebases,
        geometry_generalization=:registered_p025_p05_p15,
        registered_configuration=registered.configuration,
        registered_payload_bits=registered.payload_bits,
        registered_pilots_per_symbol=registered.pilots_per_symbol,
        registered_fixed_coordinate_count=registered.fixed_bits,
        channel_representation=:full_banded_k1_per_carrier_per_symbol,
        ici_half_width=Int(plan.modem.joint_cz_ici_half_width),
        channel_shape=size(problem.C0),
        channel_parameter_count=length(problem.C0),
        channel_updates=2,
        full_channel_updates=2,
        full_channel_likelihood_passes=2,
        point_channel_updates=0,
        gaussian_channel_updates=0,
        coded_cavity_refits=1,
        fallback_calls=0,
        expected_variance_weight=CHANNEL_CONFIG.expected_variance_weight,
        channel_anchor_weight=CHANNEL_CONFIG.channel_anchor_weight,
        channel_smoothness_weight=CHANNEL_CONFIG.channel_smoothness_weight,
        robust_delta=ROBUST_CONFIG.delta,
        beta_unused_by_channel_only_adapter=CHANNEL_CONFIG.beta,
        rho_unused_by_channel_only_adapter=CHANNEL_CONFIG.rho,
        kkt_tolerance=KKT_TOLERANCE,
        first_channel_update,
        second_channel_update,
        first_channel_movement_rms,
        between_channel_fits_rms,
        terminal_channel_movement_rms,
        first_weight_mean=first_weights.weight_mean,
        first_weight_min=first_weights.weight_min,
        first_weights_below_half=first_weights.weights_below_half,
        second_weight_mean=second_weights.weight_mean,
        second_weight_min=second_weights.weight_min,
        second_weights_below_half=second_weights.weights_below_half,
        pilot_noise_variances=copy(pilot_noise),
        noise_power,
        prior_gain=copy(config.prior.gain),
        prior_precision=copy(config.prior.precision),
        prior_records,
        cache_record,
        workspace_record,
        initial_parity,
        syndrome_history,
        known_bits_history,
        crc_history,
        certificate_history,
        posterior_rms_history,
        message_change_history,
        first_block_certificate_reached,
        post_rebase_certificate,
        early_exit_stage,
        early_exit_used=messages.sweeps < MAXIMUM_SWEEPS,
        first_channel_llr=first_likelihood,
        terminal_channel_llr=copy(terminal_channel_llr),
        normalization_scales=copy(problem.scales),
        normalized_noise_variances=copy(problem.variances),
        pilot_score=problem.pilot_score,
        residual_cfo_subcarriers=0.0,
        cfo_candidate_count=1,
        coded_coordinate_count=problem.nbits,
        fixed_coordinate_count=count(problem.fixed),
        active_observation_count=sum(
            local_problem -> length(local_problem.active), problem.locals;
            init=0),
        parity_check_count=length(problem.code.check_vars),
        tanner_edge_count=edge_count,
        solve_seconds,
        decode_seconds_internal=_seconds_since(decode_started),
        status,
        numerical_valid,
        syndrome=final_certificate.syndrome,
        known_bits_valid=final_certificate.known_bits_valid,
        crc_valid=final_certificate.crc_valid,
        certificate_valid,
        truth_dependent_selection=false,
        no_external_decoder=true,
        no_decoder_derivative=true,
        no_daria_bit_or_parity_step=true,
        no_fallback_output=true,
        campaign_launch_authorized=false,
        bp_calls=0,
        minsum_calls=0,
        decoder_derivative_calls=0,
        decoder_audit=(; bp_calls=decoder_audit.bp_calls,
                       minsum_calls=hasproperty(decoder_audit, :minsum_calls) ?
                           decoder_audit.minsum_calls : 0,
                       decoder_derivative_calls=0,
                       work=external_work),
        audit,
    )
    result = (;
        payload,
        decoder_bits,
        posterior,
        terminal_channel,
        terminal_channel_mean=terminal_channel,
        channel_mean=terminal_channel,
        terminal_channel_llr,
        channel_llr=terminal_channel_llr,
        messages,
        status,
        syndrome=final_certificate.syndrome,
        known_bits_valid=final_certificate.known_bits_valid,
        crc_valid=final_certificate.crc_valid,
        certificate_valid,
        numerical_valid,
        usable_output,
        trace,
    )
    observer === nothing || observer(
        :solved, (; problem=plan.physical, native=problem, result))
    result
end

"""Decode one waveform with an explicitly prepared registered plan."""
function decode_prepared(plan, waveform;
                         noise_power::Real,
                         time_limit::Real=5.0,
                         observer=nothing)
    isfinite(time_limit) && time_limit > 0 || throw(ArgumentError(
        "positive finite time limit required"))
    noise = _validate_noise_power(noise_power)
    spec = Curve._registered_spec(plan.payload_length)
    Curve._validate_registered_geometry(
        plan.modem, plan.code, plan.layouts, plan.physical, spec)
    before = copy(waveform)
    lock(plan.call_lock)
    outcome = nothing
    try
        P15._scrub_dynamic!(plan)
        outcome = _decode_locked(
            plan, waveform, noise, time_limit, observer)
        observer === nothing || observer(:finished, (; result=outcome))
    finally
        P15._scrub_dynamic!(plan)
        unlock(plan.call_lock)
    end
    waveform == before || error("receiver modified the supplied waveform")
    issues = dynamic_scrub_issues(plan)
    isempty(issues) || error(
        "prepared plan retained dynamic frame state: " * join(issues, "; "))
    outcome
end

"""Decode with the registered per-configuration fast-plan cache."""
function decode_registered(receiver, waveform, payload_length, fc, fs;
                           noise_power::Real,
                           time_limit::Real=5.0,
                           observer=nothing)
    spec = Curve._validate_receiver_boundary(
        receiver, payload_length, fc, fs)
    plan = cached_registered_plan(
        receiver, spec.payload_bits, Float64(fc), Float64(fs))
    decode_prepared(
        plan, waveform; noise_power, time_limit, observer)
end

end # module FixFastFullC01
