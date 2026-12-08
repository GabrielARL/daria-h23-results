module CAJODE

# CAJODE (ka-JODE): Code-Aided Joint OFDM Demodulation and Error Correction.
#
# This source-only facade exposes the frozen temporal parity-polytope receiver.
# SPEED-S3 retains SPEED-S2 arithmetic and selects a fail-closed maximum number
# of updates from the finite SNR specified by an offline campaign: 10 updates
# at or below 2 dB and 50 otherwise. Strict parity/CRC acceptance is unchanged.
include(joinpath(@__DIR__, "current_routemap", "joint_cbz_temporal_speed_s1.jl"))
include(joinpath(@__DIR__, "current_routemap", "joint_cbz_temporal_speed_s2.jl"))
include(joinpath(@__DIR__, "current_routemap", "joint_cbz_temporal_speed_s3.jl"))

const Implementation = JointCBZTemporalSpeedS3
const TemporalReceiver = Implementation.RX
const TemporalObjective = Implementation.JT
const RobustObjective = Implementation.JR
const CoordinateADMM = Implementation.JC
const ParityADMM = CoordinateADMM.Parity

const ChannelBitConfig = CoordinateADMM.Config
const RobustConfig = RobustObjective.RobustConfig
const TemporalPrior = TemporalObjective.TemporalPrior
const TemporalConfig = TemporalObjective.TemporalConfig
const JointPlan = CoordinateADMM.Plan
const JointState = CoordinateADMM.State
const SolveCache = Implementation.SolveCache

const prepare = CoordinateADMM.prepare
const initialize = CoordinateADMM.initialize
const derive_prior = TemporalObjective.derive_prior
const pilot_noise_variance = TemporalObjective.pilot_noise_variance
const solve = Implementation.solve
const step! = Implementation.step!
const decode_llr = TemporalReceiver.decode_llr
const hard_word = CoordinateADMM.hard_word
const syndrome_weight = CoordinateADMM.syndrome_weight
const build_channel_cache = Implementation.build_channel_cache
const cache_record = Implementation.cache_record

const SOURCE_BASE_COMMIT = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const FROZEN_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001"
const SOURCE_SHA256 = (
    coordinate_admm="23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    robust_admm="14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    temporal_admm="10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    temporal_receiver="47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
    temporal_speed_s1="eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    temporal_speed_s2="f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd",
    temporal_speed_s3="228455661aabb7db5c954d3b1436d2d08efe9d57c122ec98e7d1d8cc70ebaa52",
    parity_admm="37e98816939f4d9724c9795c04bc148cc4fc17b343645fa9aa3e70c75f299d02",
)

export Implementation, TemporalReceiver, TemporalObjective, RobustObjective,
       CoordinateADMM, ParityADMM,
       ChannelBitConfig, RobustConfig, TemporalPrior, TemporalConfig,
       JointPlan, JointState, SolveCache,
       prepare, initialize, derive_prior, pilot_noise_variance,
       solve, step!, decode_llr, hard_word, syndrome_weight,
       build_channel_cache, cache_record,
       SOURCE_BASE_COMMIT, FROZEN_ATTEMPT_ID, SOURCE_SHA256

end # module
