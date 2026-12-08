module DARIAMinimalSearchAdapter

using LinearAlgebra
using SHA
using JadeJcade

Base.@kwdef struct ReceiverProfile
    attempt_id::String
    source_sha256::String
    config::Dict{Symbol,Float64}
    outer_updates::Int = 50
    bit_kkt_tolerance::Float64 = 1e-8
    bit_max_sweeps::Int = 50
    channel_kkt_tolerance::Float64 = 1e-10
end

module SolverBackend end
const SOLVER_LOADED = Ref(false)
const SOLVER_MODULE = Ref{Any}()
const COORDINATE_MODULE = Ref{Any}()
const LOADED_SOURCE = Ref("")
const LOADED_SOURCE_SHA256 = Ref("")
const REGISTERED_CONFIG_KEYS = Set((
    :beta,
    :expected_variance_weight,
    :frequency_weight,
    :lambda,
    :noise_subtraction,
    :rho,
    :temporal_weight,
))

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function validate(profile::ReceiverProfile)
    isempty(strip(profile.attempt_id)) && throw(ArgumentError(
        "attempt_id must not be empty"))
    occursin(r"^[0-9a-f]{64}$", profile.source_sha256) ||
        throw(ArgumentError("source_sha256 must be a lowercase SHA-256"))
    Set(keys(profile.config)) == REGISTERED_CONFIG_KEYS || throw(ArgumentError(
        "plain normalized-error config must contain exactly the seven " *
        "registered keys and must omit delta"))
    all(key -> !isempty(String(key)), keys(profile.config)) ||
        throw(ArgumentError("candidate config keys must not be empty"))
    all(isfinite, values(profile.config)) || throw(ArgumentError(
        "candidate config values must be finite"))
    profile.outer_updates > 0 || throw(ArgumentError(
        "outer_updates must be positive"))
    isfinite(profile.bit_kkt_tolerance) &&
        profile.bit_kkt_tolerance >= 0 || throw(ArgumentError(
            "bit_kkt_tolerance must be finite and nonnegative"))
    profile.bit_max_sweeps > 0 || throw(ArgumentError(
        "bit_max_sweeps must be positive"))
    isfinite(profile.channel_kkt_tolerance) &&
        profile.channel_kkt_tolerance >= 0 || throw(ArgumentError(
            "channel_kkt_tolerance must be finite and nonnegative"))
    profile
end

function load_solver!(coordinate_module::Module, source_path::AbstractString,
                      expected_sha256::AbstractString)
    source = realpath(abspath(source_path))
    expected = lowercase(String(expected_sha256))
    actual = sha_file(source)
    actual == expected || error(
        "candidate source hash mismatch: expected $expected, got $actual")
    if SOLVER_LOADED[]
        COORDINATE_MODULE[] === coordinate_module || error(
            "adapter was already loaded with another coordinate module")
        LOADED_SOURCE[] == source || error(
            "adapter was already loaded from another source path")
        LOADED_SOURCE_SHA256[] == expected || error(
            "adapter source hash identity changed")
        return SOLVER_MODULE[]
    end

    # Reuse the frozen DARIA coordinate/parity implementation and its existing
    # ReceiverCore type universe. Loading another package copy would make the
    # problem and state types incompatible even if the source text matched.
    Core.eval(SolverBackend, :(const CoordinateADMM = $coordinate_module))
    Base.include(SolverBackend, source)
    isdefined(SolverBackend, :LeastSquaresParityADMM) || error(
        "candidate source did not define LeastSquaresParityADMM")
    solver = getfield(SolverBackend, :LeastSquaresParityADMM)
    Base.invokelatest(getfield, solver, :Coordinate) === coordinate_module || error(
        "candidate source did not reuse the frozen coordinate module")
    Base.invokelatest(getfield, solver, :Core) === JadeJcade.ReceiverCore || error(
        "candidate source loaded another ReceiverCore")
    SOLVER_MODULE[] = solver
    COORDINATE_MODULE[] = coordinate_module
    LOADED_SOURCE[] = source
    LOADED_SOURCE_SHA256[] = expected
    SOLVER_LOADED[] = true
    solver
end

function solver_config(solver, profile::ReceiverProfile)
    validate(profile)
    config_type = Base.invokelatest(getfield, solver, :Config)
    fields = fieldnames(config_type)
    unsupported = sort!([name for name in keys(profile.config)
                         if name ∉ fields]; by=String)
    isempty(unsupported) || error(
        "candidate Config does not expose registered keys: " *
        join(String.(unsupported), ", "))
    Base.invokelatest(config_type; profile.config...)
end

function _effective_config(config)
    Dict(String(name) => Float64(getfield(config, name))
         for name in fieldnames(typeof(config)))
end

function _audit_registered_mechanism(result, config,
                                     profile::ReceiverProfile,
                                     time_limit::Float64)
    trace = result.trace
    haskey(profile.config, :delta) && error(
        "plain normalized-error profile must omit delta")
    isinf(config.delta) || error(
        "plain normalized-error source default delta is not Inf")
    trace.data_fit === :quadratic_expected_observation_energy || error(
        "solver trace does not identify normalized expected squared error")
    trace.pseudo_huber_active === false || error(
        "pseudo-Huber fitting is active in a normalized-error run")
    trace.frozen_robust_delta_is_infinite === true || error(
        "solver trace does not authenticate the infinite-delta limit")
    trace.half_quadratic_weights === :unit_regression || error(
        "normalized-error observation weights are not all one")
    trace.conditional_channel_minimization === true || error(
        "normalized-error channel update is not an exact conditional solve")
    trace.temporal_observation_weights === :unit || error(
        "normalized-error temporal observations are not unit weighted")
    trace.iterations_requested == profile.outer_updates || error(
        "solver changed the registered outer-update request")
    trace.update_attempts == length(trace.updates) || error(
        "solver update-attempt accounting is inconsistent")
    1 <= trace.update_attempts <= profile.outer_updates || error(
        "solver update-attempt count is outside the registered schedule")
    completed = count(update -> update.completed, trace.updates)
    trace.iterations_run == completed || error(
        "completed-update trace accounting is inconsistent")
    result.state.steps == completed || error(
        "terminal state step count differs from completed updates")
    result.numerical_status === trace.numerical_status || error(
        "result and trace numerical status differ")
    trace.time_limit_seconds == time_limit || error(
        "solver time limit differs from the registered deadline")
    trace.deadline_enforcement === :between_completed_outer_updates || error(
        "solver deadline enforcement is not at complete-update boundaries")
    trace.early_stop_on_accepted === true || error(
        "solver CRC early-stop policy differs")
    endpoint_complete = false
    if result.numerical_status === :passed
        all(update -> update.completed &&
            update.numerical_status === :passed, trace.updates) || error(
                "numerically passed result contains a failed update")
        if result.termination_reason === :iteration_budget_exhausted
            completed == profile.outer_updates || error(
                "iteration-budget endpoint did not complete the schedule")
            trace.update_attempts == profile.outer_updates || error(
                "iteration-budget endpoint did not attempt the schedule")
            trace.deadline_reached === false || error(
                "full-schedule endpoint claims a deadline")
        elseif result.termination_reason === :crc_accepted
            result.accepted === true || error(
                "CRC endpoint is not marked accepted")
            result.syndrome == 0 || error(
                "CRC endpoint has a nonzero syndrome")
            trace.first_accepted_iteration == completed || error(
                "CRC endpoint iteration differs")
            trace.deadline_reached === false || error(
                "CRC endpoint also claims a deadline")
        elseif result.termination_reason === :time_limit
            completed < profile.outer_updates || error(
                "deadline endpoint completed the full schedule")
            result.accepted === false || error(
                "deadline endpoint is also marked accepted")
            trace.deadline_reached === true || error(
                "deadline endpoint omits the deadline receipt")
            trace.solver_elapsed_seconds >= time_limit || error(
                "deadline endpoint stopped before the limit")
        else
            error("numerically passed result has an unregistered endpoint")
        end
        endpoint_complete = true
    elseif result.numerical_status === :failed
        completed < profile.outer_updates || error(
            "numerically failed result claims the full schedule")
        trace.updates[end].completed === false || error(
            "numerically failed result has no incomplete terminal update")
        trace.updates[end].numerical_status === :failed || error(
            "incomplete terminal update is not marked failed")
        all(update -> update.completed &&
            update.numerical_status === :passed, trace.updates[1:end-1]) ||
            error("a nonterminal update is incomplete or failed")
    else
        error("solver returned an unregistered numerical status")
    end
    trace.bit_kkt_tolerance == profile.bit_kkt_tolerance || error(
        "solver bit KKT tolerance differs from the registered value")
    trace.bit_max_sweeps == profile.bit_max_sweeps || error(
        "solver bit-sweep budget differs from the registered value")
    trace.channel_kkt_tolerance == profile.channel_kkt_tolerance || error(
        "solver channel KKT tolerance differs from the registered value")
    effective = _effective_config(config)
    for (name, value) in effective
        property = Symbol(name)
        hasproperty(trace, property) || error(
            "solver trace omits effective Config field $name")
        Float64(getproperty(trace, property)) == value || error(
            "solver trace Config field $name differs from the constructed Config")
    end
    state = result.state
    terminal_state_finite = all(isfinite, state.C) && all(isfinite, state.b) &&
        all(isfinite, state.x) && all(isfinite, state.parity.q) &&
        all(isfinite, state.parity.z) && all(isfinite, state.parity.dual)
    (; effective_config=effective,
       protocol_consistent=true,
       schedule_complete=completed == profile.outer_updates &&
           result.numerical_status === :passed,
       endpoint_complete,
       termination_reason=result.termination_reason,
       updates_requested=profile.outer_updates,
       updates_attempted=trace.update_attempts,
       updates_completed=completed,
       terminal_state_finite)
end

function _audit_record(receiver_core, audit)
    work = receiver_core._joint_cz_decoder_message_work(audit)
    minsum_calls = hasproperty(audit, :minsum_calls) ? audit.minsum_calls : 0
    zero = audit.bp_calls == 0 && minsum_calls == 0 &&
        all(iszero, values(work))
    (; bp_calls=audit.bp_calls, minsum_calls,
       decoder_derivative_calls=0, work, zero)
end

function _materialize_problem(plan, waveform)
    receiver_core = JadeJcade.ReceiverCore
    received = receiver_core._require_finite_waveform(
        receiver_core._complex_waveform(waveform))
    length(received) >= receiver_core._frame_sample_count(plan.modem, plan.fs) ||
        throw(ArgumentError("received waveform is shorter than configured frame"))
    observations = receiver_core._frame_observations(
        plan.modem, received, length(plan.layouts))
    acquisition = receiver_core._joint_cz_acquisition_candidates(
        plan.modem, plan.layouts, observations)
    isempty(acquisition) && error("residual-CFO acquisition returned no candidates")
    selected_index = argmin([
        (item.pilot_score, abs(item.cfo), item.cfo) for item in acquisition
    ])
    selected = acquisition[selected_index]
    problem = receiver_core._joint_cz_materialize_candidate(
        plan.modem, plan.code, plan.layouts, observations,
        receiver_core._joint_cz_problem, selected)
    candidates = [(;
        index,
        cfo_subcarriers=item.cfo,
        pilot_score=item.pilot_score,
        selected=index == selected_index,
    ) for (index, item) in enumerate(acquisition)]
    receiver_core._joint_cz_release_unretained_spectra!(
        acquisition, [selected_index])
    (; problem, selected_index, candidates)
end

"""Frozen DARIA hard channel-LLR initialization used by the retained curves."""
function _hard_channel_llr_initialization(problem)
    receiver_core = JadeJcade.ReceiverCore
    seed = receiver_core._joint_cz_initial_state(
        problem, zeros(problem.nbits))
    seed.C == problem.C0 || error("candidate channel start differs from C0")
    all(iszero, seed.x) || error("candidate seed is not x=zeros")
    llr = receiver_core._joint_cz_channel_llrs(problem, seed)
    all(isfinite, llr) || error("conditional channel LLR is nonfinite")
    b = Float64.(llr .< 0.0)
    b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    all(value -> value == 0.0 || value == 1.0, b) || error(
        "hard channel-LLR initialization is not binary")
    b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed]) || error(
        "fixed coordinates changed during initialization")
    (; b, llr,
       rule="b_i=1 iff conditional channel LLR_i<0, then overwrite fixed coordinates")
end

function _crc_valid(plan, word)
    metrics = ifelse.(word, 1.0, -1.0)
    result = JadeJcade.ReceiverCore._frame_crc_valid_from_metrics(
        plan.modem, plan.code, metrics, plan.payload_length)
    result === nothing && error("CRC-16 acceptance returned no decision")
    Bool(result)
end

function _payload_from_word(plan, word)
    metrics = ifelse.(word, 1.0, -1.0)
    payload_metrics = Vector{Float64}(undef, plan.payload_length)
    written = JadeJcade.ReceiverCore._write_payload_metrics!(
        payload_metrics, 1, plan.modem, plan.code, metrics,
        plan.payload_length)
    written == plan.payload_length + 1 || error(
        "word does not contain the complete payload")
    BitVector(payload_metrics .> 0)
end

function _decode_loaded(solver, plan, waveform, noise_power::Float64,
                        time_limit::Float64, profile::ReceiverProfile,
                        frontend)
    receiver_core = JadeJcade.ReceiverCore
    before = copy(waveform)
    plan.modem.decoder_audit === nothing || error(
        "candidate decoder audit is already active")
    audit = receiver_core._SolverDecoderAudit(
        strategy=:daria_minimal_search_parity_admm)
    plan.modem.decoder_audit = audit
    materialized = initialization = parity_plan = result = timed = config = nothing
    try
        materialized = _materialize_problem(plan, waveform)
        problem = materialized.problem
        initialization = _hard_channel_llr_initialization(problem)
        parity_plan = Base.invokelatest(getfield(solver, :prepare), problem)
        workspace = Base.invokelatest(
            getfield(solver, :prepare_workspace), problem)
        config = solver_config(solver, profile)
        timed = @timed Base.invokelatest(
            getfield(solver, :solve),
            problem, problem.C0, initialization.b;
            plan=parity_plan,
            config,
            iterations=profile.outer_updates,
            bit_kkt_tolerance=profile.bit_kkt_tolerance,
            bit_max_sweeps=profile.bit_max_sweeps,
            channel_kkt_tolerance=profile.channel_kkt_tolerance,
            accept_word=word -> _crc_valid(plan, word),
            early_stop_on_accepted=true,
            time_limit_seconds=time_limit,
            workspace,
            frontend,
        )
        result = timed.value
    finally
        plan.modem.decoder_audit = nothing
    end
    waveform == before || error("candidate adapter modified its waveform")
    decoder_audit = _audit_record(receiver_core, audit)
    decoder_audit.zero || error("candidate adapter invoked a decoder path")

    mechanism = _audit_registered_mechanism(
        result, config, profile, time_limit)
    problem = materialized.problem
    word = BitVector(result.word)
    payload = _payload_from_word(plan, word)
    crc_valid = _crc_valid(plan, word)
    independent_syndrome = Base.invokelatest(
        getfield(solver, :syndrome_weight), parity_plan, word)
    independent_known_bits_valid = all(
        word[problem.fixed] .== problem.fixed_bits[problem.fixed])
    independent_syndrome == result.syndrome || error(
        "returned-word syndrome differs from the solver record")
    independent_known_bits_valid == result.known_bits_valid || error(
        "returned-word fixed-bit check differs from the solver record")
    numerical_valid = mechanism.endpoint_complete &&
        mechanism.terminal_state_finite
    deadline_passed = timed.time <= time_limit
    usable_output = numerical_valid &&
        length(word) == problem.nbits && length(payload) == plan.payload_length
    posterior = 2.0 .* result.state.b .- 1.0
    status = result.termination_reason
    initialization_bits = BitVector(initialization.b .>= 0.5)
    trace = merge(result.trace, (;
        attempt_id=profile.attempt_id,
        adapter=:authenticated_fast_full_reconstruction_to_candidate_problem,
        problem_materialization=:_joint_cz_acquisition_candidates_argmin_pilot_score,
        initialization_rule=initialization.rule,
        initialization_temperature=nothing,
        initialization_bits_sha256=bytes2hex(SHA.sha256(
            Vector{UInt8}(initialization_bits))),
        initialization_llr_min=minimum(initialization.llr),
        initialization_llr_max=maximum(initialization.llr),
        initialization_llr_rms=norm(initialization.llr) /
            sqrt(length(initialization.llr)),
        source_sha256=profile.source_sha256,
        outer_updates=profile.outer_updates,
        config=Dict(String(key) => value
                    for (key, value) in profile.config),
        effective_config=mechanism.effective_config,
        registered_mechanism_verified=mechanism.protocol_consistent,
        registered_schedule_complete=mechanism.schedule_complete,
        registered_endpoint_complete=mechanism.endpoint_complete,
        registered_updates_requested=mechanism.updates_requested,
        registered_updates_attempted=mechanism.updates_attempted,
        registered_updates_completed=mechanism.updates_completed,
        terminal_state_finite=mechanism.terminal_state_finite,
        exact_replay_noise_power=noise_power,
        exact_replay_noise_power_used_by_objective=false,
        exact_replay_noise_power_passed_to_solver=false,
        frontend_record_passed_to_solver=frontend !== nothing,
        objective_variances=:pilot_interpolated_problem_variances,
        problem_variances=copy(problem.variances),
        channel_revision_abs2_per_symbol=[
            sum(abs2, @view(result.state.C[:, :, symbol]) .-
                @view(problem.C0[:, :, symbol]))
            for symbol in axes(problem.C0, 3)
        ],
        selected_candidate=materialized.selected_index,
        acquisition_candidates=materialized.candidates,
        solve_seconds=timed.time,
        allocated_bytes=timed.bytes,
        gc_seconds=timed.gctime,
        compile_seconds=timed.compile_time,
        requested_time_limit_seconds=time_limit,
        deadline_enforcement=:inside_solver_between_completed_updates,
        deadline_passed,
        deadline_triggered=result.termination_reason === :time_limit,
        deadline_overrun_seconds=max(0.0, timed.time - time_limit),
        early_stop_on_accepted=true,
        decoder_audit,
        decoder_derivative_calls=0,
        fallback_calls=0,
        no_external_decoder=decoder_audit.zero,
        no_fallback_output=true,
        truth_dependent_selection=false,
        campaign_launch_authorized=false,
        returned_decoder_bits=copy(word),
        returned_decoder_bits_sha256=bytes2hex(SHA.sha256(
            Vector{UInt8}(word))),
        returned_fixed_mask=copy(problem.fixed),
        returned_fixed_bits=copy(problem.fixed_bits),
        independently_recomputed_syndrome=independent_syndrome,
        independently_recomputed_known_bits_valid=
            independent_known_bits_valid,
        independently_recomputed_crc_valid=crc_valid,
    ))
    (; payload,
       decoder_bits=word,
       posterior,
       terminal_channel=copy(result.state.C),
       terminal_channel_llr=nothing,
       status,
       syndrome=result.syndrome,
       known_bits_valid=result.known_bits_valid,
       crc_valid,
       certificate_valid=result.syndrome == 0 &&
           result.known_bits_valid && crc_valid,
       numerical_valid,
       usable_output,
       trace)
end

function decode_prepared(coordinate_module::Module,
                         candidate_source::AbstractString,
                         plan, waveform;
                         profile::ReceiverProfile,
                         noise_power::Real,
                         time_limit::Real=60.0,
                         frontend=nothing)
    validate(profile)
    noise = Float64(noise_power)
    isfinite(noise) && noise >= 0 || throw(ArgumentError(
        "noise_power must be finite and nonnegative"))
    limit = Float64(time_limit)
    isfinite(limit) && limit > 0 || throw(ArgumentError(
        "time_limit must be finite and positive"))
    solver = load_solver!(
        coordinate_module, candidate_source, profile.source_sha256)
    lock(plan.call_lock)
    try
        Base.invokelatest(
            _decode_loaded, solver, plan, waveform, noise, limit, profile,
            frontend)
    finally
        unlock(plan.call_lock)
    end
end

export ReceiverProfile, validate, sha_file, load_solver!, solver_config,
       decode_prepared

end # module DARIAMinimalSearchAdapter
