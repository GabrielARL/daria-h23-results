module JointCBZTemporalSpeedS3

# R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001
#
# SPEED-S3 delegates every numerical operation to SPEED-S2. Its only change is
# a fail-closed maximum-update policy driven by the finite SNR specified by an
# offline campaign. The policy is not a receiver-side SNR estimator.

const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS2)
    const S2 = getfield(_INCLUDING_SCOPE, :JointCBZTemporalSpeedS2)
else
    include(joinpath(@__DIR__, "joint_cbz_temporal_speed_s2.jl"))
    const S2 = JointCBZTemporalSpeedS2
end

const RX = S2.RX
const JT = S2.JT
const JR = S2.JR
const JC = S2.JC
const Core = S2.Core
const Parity = S2.Parity
const BitWorkspaceCache = S2.BitWorkspaceCache
const SolveCache = S2.SolveCache
const cache_record = S2.cache_record
const workspace_record = S2.workspace_record
const build_channel_cache = S2.build_channel_cache
const cached_system = S2.cached_system
const refill! = S2.refill!
const pattern_matches = S2.pattern_matches
const audit_records = S2.audit_records
const bit_workspace! = S2.bit_workspace!
const majorizer! = S2.majorizer!
const channel_update! = S2.channel_update!
const step! = S2.step!

const LOW_SNR_THRESHOLD_DB = 2.0
const LOW_SNR_MAXIMUM_UPDATES = 10
const NORMAL_MAXIMUM_UPDATES = 50

export RX, JT, JR, JC, Core, Parity, BitWorkspaceCache, SolveCache,
       cache_record, workspace_record, build_channel_cache, cached_system,
       refill!, pattern_matches, audit_records, bit_workspace!, majorizer!,
       channel_update!, step!, maximum_updates, solve,
       LOW_SNR_THRESHOLD_DB, LOW_SNR_MAXIMUM_UPDATES,
       NORMAL_MAXIMUM_UPDATES

"""Return the frozen SPEED-S3 update ceiling for a finite specified SNR."""
function maximum_updates(specified_snr_db::Real)
    snr = Float64(specified_snr_db)
    isfinite(snr) || throw(ArgumentError("specified SNR must be finite"))
    snr <= LOW_SNR_THRESHOLD_DB ?
        LOW_SNR_MAXIMUM_UPDATES : NORMAL_MAXIMUM_UPDATES
end

"""
Run the unchanged SPEED-S2 calculation under the SPEED-S3 update policy.

`specified_snr_db` is campaign metadata. Supplying an explicit `iterations`
value is allowed only when it equals the policy result, which prevents a caller
from silently bypassing SPEED-S3 while retaining compatibility with shared
simulation helpers. The returned SPEED-S2 result is not wrapped or modified.
"""
function solve(problem, initial_C, initial_b;
               specified_snr_db::Real,
               iterations::Union{Nothing,Integer}=nothing,
               kwargs...)
    expected = maximum_updates(specified_snr_db)
    requested = iterations === nothing ? expected : Int(iterations)
    requested == expected || throw(ArgumentError(
        "iteration budget $requested does not match the SPEED-S3 policy " *
        "($expected at specified SNR $(Float64(specified_snr_db)) dB)"))
    S2.solve(problem, initial_C, initial_b;
        iterations=expected, kwargs...)
end

end # module
