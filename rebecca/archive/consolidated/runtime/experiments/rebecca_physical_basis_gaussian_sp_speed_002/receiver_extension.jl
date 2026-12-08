module PhysicalBasisGaussianSPSpeedReceiver

using LinearAlgebra
using JadeJcade

include(joinpath(@__DIR__, "..",
                 "rebecca_physical_basis_gaussian_sp_001",
                 "physical_basis_gaussian_sp.jl"))
include("physical_basis_gaussian_sp_speed.jl")
const PB = PhysicalBasisGaussianSPSpeed
const RC = JadeJcade.ReceiverCore

export decode_physical_basis_gaussian_sp_speed

const ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-SPEED-002"
const SOURCE_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-001"
const DEFAULT_TIME_LIMIT_SECONDS = 120.0

function _finite_result(result)
    all(isfinite, result.posterior) || return false
    all(isfinite, result.channel_mean) || return false
    all(isfinite, result.channel_covariance) || return false
    true
end

function _payload_from_bits(modem, code, bits, payload_length)
    metrics = Vector{Float64}(undef, length(bits))
    @inbounds for index in eachindex(bits)
        metrics[index] = bits[index] ? 1.0 : -1.0
    end
    payload_metrics = Vector{Float64}(undef, payload_length)
    written = RC._write_payload_metrics!(
        payload_metrics, 1, modem, code, metrics, payload_length)
    written == payload_length + 1 ||
        error("payload reconstruction length changed")
    payload = BitVector(undef, payload_length)
    @inbounds for index in eachindex(payload)
        payload[index] = payload_metrics[index] > 0
    end
    payload, metrics
end

function _known_bits_valid(bits, fixed, fixed_bits)
    @inbounds for bit in eachindex(fixed)
        fixed[bit] || continue
        bits[bit] == fixed_bits[bit] || return false
    end
    true
end

function _candidate_problem(modem, code, layouts, observations)
    acquisition = RC._joint_cz_candidate_acquisition(
        modem, code, layouts, observations, RC._joint_cz_problem, nothing)
    zero_index = findfirst(candidate -> iszero(candidate.cfo), acquisition)
    zero_index === nothing &&
        error("missing zero residual-frequency candidate")
    order = sortperm(acquisition; by=candidate ->
        (candidate.pilot_score, abs(candidate.cfo), candidate.cfo))
    retained = [zero_index; filter(!=(zero_index), order)[
        1:min(length(order) - 1, modem.residual_cfo_keep_count - 1)]]
    reference = acquisition[zero_index].pilot_score
    eligible = filter(index -> RC._joint_cz_pilot_screen_passes(
        acquisition[index].pilot_score, reference, reference), retained)
    isempty(eligible) &&
        error("no pilot-screened residual-frequency candidate")
    selected = first(sort(eligible; by=index ->
        (acquisition[index].pilot_score,
         abs(acquisition[index].cfo), acquisition[index].cfo)))
    RC._joint_cz_release_unretained_spectra!(acquisition, [selected])
    native = RC._joint_cz_materialize_candidate(
        modem, code, layouts, observations, RC._joint_cz_problem,
        acquisition[selected])
    native, acquisition, selected
end

"""Run the exact storage-optimized physical-basis Gaussian/SP receiver."""
function decode_physical_basis_gaussian_sp_speed(
        receiver, waveform, payload_length, fc, fs;
        options=PB.Options(iterations=80),
        time_limit=DEFAULT_TIME_LIMIT_SECONDS, observer=nothing)
    started = time()
    isfinite(time_limit) && time_limit > 0 ||
        throw(ArgumentError("positive time limit required"))
    deadline = started + time_limit
    receiver.mode === :joint_cz && receiver.ldpc_scope === :frame ||
        throw(ArgumentError("candidate requires frame-scoped joint CZ"))
    receiver.sync &&
        throw(ArgumentError("runner must supply already-acquired samples"))
    receiver.decoder_feedback_adapter === nothing ||
        throw(ArgumentError(
            "candidate may not use a decoder feedback adapter"))
    isvalid(receiver, fc, fs) ||
        throw(ArgumentError("invalid receiver geometry"))

    received = RC._require_finite_waveform(RC._complex_waveform(waveform))
    payload_length = RC._require_frame_payload(
        receiver, RC._positive_nbits(payload_length))
    length(received) >= RC._frame_sample_count(receiver, fs) ||
        throw(ArgumentError(
            "received waveform is shorter than configured frame"))

    modem = deepcopy(receiver)
    code = RC._code(modem)
    layouts = RC._frame_layouts(modem, fs)
    observations = RC._frame_observations(modem, received, length(layouts))
    audit = RC._SolverDecoderAudit(;
        strategy=:physical_basis_gaussian_sp_speed)
    modem.decoder_audit = audit
    native, acquisition, selected = _candidate_problem(
        modem, code, layouts, observations)
    observer === nothing || observer(:problem_materialized, (; native))

    PB.ATTEMPT_ID == ATTEMPT_ID ||
        error("core/wrapper attempt identity disagreement")
    PB.SOURCE_ATTEMPT_ID == SOURCE_ATTEMPT_ID ||
        error("core/wrapper source identity disagreement")
    problem = PB.from_joint_cz_problem(native)
    result = PB.solve(
        problem; payload_nbits=payload_length, options, deadline)
    observer === nothing || observer(:solved, (; problem, result))

    decoder_bits = BitVector(result.decoder_bits)
    length(decoder_bits) == code.n ||
        throw(DimensionMismatch("decoder hard-word length changed"))
    numerical_valid = _finite_result(result)
    syndrome = RC._syndrome_weight(code, decoder_bits)
    known_bits_valid = _known_bits_valid(
        decoder_bits, native.fixed, native.fixed_bits)
    payload, metrics = _payload_from_bits(
        modem, code, decoder_bits, payload_length)
    crc_valid = RC._frame_crc_valid_from_metrics(
        modem, code, metrics, payload_length)
    certificate_valid = syndrome == 0 && known_bits_valid &&
        crc_valid !== false

    result.syndrome == syndrome ||
        error("core/wrapper syndrome disagreement")
    result.known_bits_valid == known_bits_valid ||
        error("core/wrapper known-bit disagreement")
    result.crc_valid == crc_valid ||
        error("core/wrapper CRC disagreement")
    Bool(result.valid) == certificate_valid ||
        error("core/wrapper certificate disagreement")

    work = RC._joint_cz_decoder_message_work(audit)
    audit.bp_calls == 0 &&
        (!hasproperty(audit, :minsum_calls) || audit.minsum_calls == 0) &&
        all(iszero, values(work)) ||
        error("candidate invoked an external decoder operation")
    result.trace.attempt_id == ATTEMPT_ID ||
        error("core result attempt identity changed")
    result.trace.source_attempt_id == SOURCE_ATTEMPT_ID ||
        error("core source identity changed")
    trace = merge(result.trace, (;
        attempt_id=ATTEMPT_ID,
        source_attempt_id=SOURCE_ATTEMPT_ID,
        core_update_operator=result.trace.update_operator,
        update_operator=:physical_basis_gaussian_sum_product_heap_optimized,
        no_external_decoder=true,
        no_decoder_derivative=true,
        no_fallback_output=true,
        truth_dependent_selection=false,
        decoder_audit=(; bp_calls=audit.bp_calls, work),
        cfo_selection=
            "pilot score before optimization; no decoder-based selection",
        acquisition_candidates=[(;
            cfo_subcarriers=candidate.cfo,
            pilot_score=candidate.pilot_score,
            selected=index == selected)
            for (index, candidate) in enumerate(acquisition)]))

    observer === nothing || observer(:finished, (; problem, result, trace))
    (; payload, usable_output=numerical_valid, numerical_valid,
       status=result.status, syndrome, known_bits_valid, crc_valid,
       certificate_valid, trace, messages=result.messages,
       posterior=copy(result.posterior),
       channel_mean=copy(result.channel_mean),
       channel_covariance=copy(result.channel_covariance))
end

end # module PhysicalBasisGaussianSPSpeedReceiver
