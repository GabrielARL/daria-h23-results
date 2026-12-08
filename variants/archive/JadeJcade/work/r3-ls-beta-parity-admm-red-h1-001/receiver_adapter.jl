module LSParityADMMRedH1Adapter

using LinearAlgebra
using SHA
using JadeJcade

const ATTEMPT_ID = "R3-LS-BETA-PARITY-ADMM-RED-H1-001"
const EXPECTED_LS_SOURCE_SHA256 =
    "1acfe500bff3b96871577eeb0f07f0aead79b55254eb57a57e08e288828966b8"
const OUTER_UPDATES = 50
const LAMBDA = 4.0
const BETA = 0.8
const RHO = 3.0
const BIT_KKT_TOLERANCE = 1e-8
const BIT_MAX_SWEEPS = 50
const CHANNEL_KKT_TOLERANCE = 1e-10

module SolverBackend end
const SOLVER_LOADED = Ref(false)
const SOLVER_MODULE = Ref{Any}()
const COORDINATE_MODULE = Ref{Any}()
const LOADED_SOURCE = Ref("")

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function load_solver!(coordinate_module::Module, source_path::AbstractString)
    source = realpath(abspath(source_path))
    sha_file(source) == EXPECTED_LS_SOURCE_SHA256 || error(
        "least-squares source hash changed: $source")
    if SOLVER_LOADED[]
        COORDINATE_MODULE[] === coordinate_module || error(
            "least-squares adapter was already loaded with another coordinate module")
        LOADED_SOURCE[] == source || error(
            "least-squares adapter was already loaded from another source path")
        return SOLVER_MODULE[]
    end

    # The experimental source deliberately reuses the already loaded, frozen
    # DARIA coordinate/parity implementation.  Injecting that exact module
    # avoids loading a second JadeJcade/ReceiverCore type universe.
    Core.eval(SolverBackend, :(const CoordinateADMM = $coordinate_module))
    Base.include(SolverBackend, source)
    solver = Base.invokelatest(
        getfield, SolverBackend, :LeastSquaresParityADMM)
    solver_coordinate = Base.invokelatest(getfield, solver, :Coordinate)
    solver_core = Base.invokelatest(getfield, solver, :Core)
    solver_coordinate === coordinate_module || error(
        "least-squares source did not reuse the frozen coordinate module")
    solver_core === JadeJcade.ReceiverCore || error(
        "least-squares source loaded another ReceiverCore")
    SOLVER_MODULE[] = solver
    COORDINATE_MODULE[] = coordinate_module
    LOADED_SOURCE[] = source
    SOLVER_LOADED[] = true
    solver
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

"""Frozen DARIA hard channel-LLR initialization used by Figure 13."""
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
                        time_limit::Float64)
    receiver_core = JadeJcade.ReceiverCore
    before = copy(waveform)
    plan.modem.decoder_audit === nothing || error(
        "candidate decoder audit is already active")
    audit = receiver_core._SolverDecoderAudit(
        strategy=:least_squares_beta_parity_admm_red_anchor)
    plan.modem.decoder_audit = audit
    materialized = initialization = parity_plan = result = timed = nothing
    try
        materialized = _materialize_problem(plan, waveform)
        problem = materialized.problem
        initialization = _hard_channel_llr_initialization(problem)
        parity_plan = solver.prepare(problem)
        workspace = solver.prepare_workspace(problem)
        config = solver.Config(lambda=LAMBDA, beta=BETA, rho=RHO)
        timed = @timed solver.solve(
            problem, problem.C0, initialization.b;
            plan=parity_plan,
            config,
            iterations=OUTER_UPDATES,
            bit_kkt_tolerance=BIT_KKT_TOLERANCE,
            bit_max_sweeps=BIT_MAX_SWEEPS,
            channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE,
            accept_word=word -> _crc_valid(plan, word),
            early_stop_on_accepted=false,
            workspace,
        )
        result = timed.value
    finally
        plan.modem.decoder_audit = nothing
    end
    waveform == before || error("least-squares adapter modified its waveform")
    decoder_audit = _audit_record(receiver_core, audit)
    decoder_audit.zero || error("least-squares adapter invoked a decoder path")

    problem = materialized.problem
    word = BitVector(result.word)
    payload = _payload_from_word(plan, word)
    crc_valid = _crc_valid(plan, word)
    independent_syndrome = solver.syndrome_weight(parity_plan, word)
    independent_known_bits_valid = all(
        word[problem.fixed] .== problem.fixed_bits[problem.fixed])
    independent_syndrome == result.syndrome || error(
        "returned-word syndrome differs from the solver record")
    independent_known_bits_valid == result.known_bits_valid || error(
        "returned-word fixed-bit check differs from the solver record")
    numerical_valid = result.numerical_status === :passed &&
        all(isfinite, result.state.C) && all(isfinite, result.state.b)
    deadline_passed = timed.time <= time_limit
    usable_output = numerical_valid && deadline_passed &&
        length(word) == problem.nbits && length(payload) == plan.payload_length
    posterior = 2.0 .* result.state.b .- 1.0
    status = !deadline_passed ? :post_return_time_limit :
        result.termination_reason
    initialization_bits = BitVector(initialization.b .>= 0.5)
    trace = merge(result.trace, (;
        attempt_id=ATTEMPT_ID,
        adapter=:authenticated_fast_full_reconstruction_to_ls_problem,
        problem_materialization=:_joint_cz_acquisition_candidates_argmin_pilot_score,
        initialization_rule=initialization.rule,
        initialization_temperature=nothing,
        initialization_bits_sha256=bytes2hex(SHA.sha256(
            Vector{UInt8}(initialization_bits))),
        initialization_llr_min=minimum(initialization.llr),
        initialization_llr_max=maximum(initialization.llr),
        initialization_llr_rms=norm(initialization.llr) /
            sqrt(length(initialization.llr)),
        source_sha256=EXPECTED_LS_SOURCE_SHA256,
        outer_updates=OUTER_UPDATES,
        lambda=LAMBDA,
        beta=BETA,
        rho=RHO,
        exact_replay_noise_power=noise_power,
        exact_replay_noise_power_used_by_objective=false,
        objective_variances=:pilot_interpolated_problem_variances,
        selected_candidate=materialized.selected_index,
        acquisition_candidates=materialized.candidates,
        solve_seconds=timed.time,
        allocated_bytes=timed.bytes,
        gc_seconds=timed.gctime,
        compile_seconds=timed.compile_time,
        requested_time_limit_seconds=time_limit,
        deadline_enforcement=:post_return_only_solver_has_no_deadline_hook,
        deadline_passed,
        early_stop_on_accepted=false,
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

"""
Decode one authenticated acquired waveform with the least-squares objective.

The static fast-full plan supplies the frozen modem, code, and OFDM layouts.
The native joint-CZ problem, parity plan, and solve workspace are rebuilt for
each frame because the least-squares workspace is problem-bound.
"""
function decode_prepared(coordinate_module::Module,
                         least_squares_source::AbstractString,
                         plan, waveform;
                         noise_power::Real,
                         time_limit::Real=1_800.0)
    noise = Float64(noise_power)
    isfinite(noise) && noise >= 0 || throw(ArgumentError(
        "noise_power must be finite and nonnegative"))
    limit = Float64(time_limit)
    isfinite(limit) && limit > 0 || throw(ArgumentError(
        "time_limit must be finite and positive"))
    solver = load_solver!(coordinate_module, least_squares_source)
    lock(plan.call_lock)
    try
        Base.invokelatest(
            _decode_loaded, solver, plan, waveform, noise, limit)
    finally
        unlock(plan.call_lock)
    end
end

export ATTEMPT_ID, EXPECTED_LS_SOURCE_SHA256, OUTER_UPDATES, LAMBDA, BETA, RHO,
       BIT_KKT_TOLERANCE, BIT_MAX_SWEEPS, CHANNEL_KKT_TOLERANCE,
       load_solver!, decode_prepared

end # module LSParityADMMRedH1Adapter
