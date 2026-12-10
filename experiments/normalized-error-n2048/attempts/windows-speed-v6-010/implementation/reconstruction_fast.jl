# The authenticated input record and identity checks are preserved from the
# frozen N=2048 worker. Only SNR-independent replay and search work are cached.
module DARIAFastReconstruction
using Random, Statistics
const FrozenLFM=getfield(parentmodule(@__MODULE__),:FrozenLFM)
const Generic=getfield(parentmodule(@__MODULE__),:Generic)
include("frontend_fast.jl")
include("replay_fast.jl")
const FrameCache=DARIAFastReplay.FrameCache

function reconstruct_frame(modules, paper, context, capture, reference,
                           snr, frame; cache=FrameCache(context,capture))
    replay = modules.replay
    support, lfm = paper.support, paper.lfm
    settings = context.settings
    hydrophone = capture.hydrophone
    cache.context === context && cache.capture === capture || error("frame cache belongs to another context or capture")
    1 <= frame <= length(cache.entries) || throw(BoundsError(cache.entries,frame))
    entry=cache.entries[frame]
    if entry === nothing
        entry=DARIAFastReplay.prepare_frame(modules,paper,context,capture,frame,cache.backend)
        cache.entries[frame]=entry
    end
    (;bits,payload_seed,noise_seed,replayed,reference_power,unit_noise)=entry
    noise_power = reference_power / 10.0^(Float64(snr) / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = DARIAFastFrontend.acquire(received, context.geometry;
        fc=settings.fc, pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error(
        "two-arrival acquisition failed before decoder")
    case_id = Generic.case_identifier(
        context.pilot, capture.capture_id, snr, frame, hydrophone)
    expected = reference[case_id]
    registered_identity = (
        configuration=context.configuration,
        pilot_id=context.pilot,
        capture=capture.capture_id,
        hydrophone,
        snr_db=Float64(snr),
        frame,
        payload_bits=settings.nbits,
    )
    Generic.compare_identity(registered_identity, expected, case_id)
    get(expected, "reference_mode", "") ==
        "deterministic_n2048_coordinate_registry" ||
        error("N=2048 coordinate registry mode changed at $case_id")
    actual = (
        snapshot=capture.schedule.starts[frame], payload_seed, noise_seed,
        payload_bits=settings.nbits,
        payload_sha256=entry.payload_sha256,
        transmitted_sha256=entry.transmitted_sha256,
        replayed_sha256=entry.replayed_sha256,
        noise_sha256=support.sha_signal(noise),
        received_sha256=support.sha_signal(received),
        corrected_sha256=support.sha_signal(acquired.waveform),
    )
    capture.capture_entry.sha256 == expected["capture_sha256"] ||
        error("capture hash mismatch at $case_id")
    input_record = Dict{String,Any}(
        "case_id" => case_id,
        "configuration" => context.configuration,
        "pilot_id" => context.pilot,
        "capture" => capture.capture_id,
        "hydrophone" => hydrophone,
        "snr_db" => Float64(snr),
        "frame" => frame,
        "snapshot" => actual.snapshot,
        "payload_seed" => payload_seed,
        "noise_seed" => noise_seed,
        "payload_bits" => settings.nbits,
        "capture_sha256" => capture.capture_entry.sha256,
        "payload_sha256" => actual.payload_sha256,
        "transmitted_sha256" => actual.transmitted_sha256,
        "replayed_sha256" => actual.replayed_sha256,
        "noise_sha256" => actual.noise_sha256,
        "received_sha256" => actual.received_sha256,
        "corrected_sha256" => actual.corrected_sha256,
        "reference_power" => reference_power,
        "noise_power" => noise_power,
        "graph_sha256" => context.graph.parity_sha256,
        "reference_match" => true,
    )
    (; case_id, bits, waveform=acquired.waveform,
       diagnostics=acquired.diagnostics, input_record, noise_power)
end

end
