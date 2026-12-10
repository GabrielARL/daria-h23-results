module SingleCarrierReceivers

using LinearAlgebra
using Random
using SHA
using SparseArrays
using Statistics
using TOML
import JadeJcade

const RC = JadeJcade.ReceiverCore
const PE = RC.PersistentEdge

# Retain the upstream implementations for shared kernels and reference checks.
include(joinpath(@__DIR__, "..", "vendor", "daria", "runtime", "src", "CAJODE.jl"))
const S2 = CAJODE.Implementation
const JT = CAJODE.TemporalObjective
const JR = CAJODE.RobustObjective
const JC = CAJODE.CoordinateADMM
const Parity = JC.Parity

const CHANNEL_CONFIG = JC.Config(expected_variance_weight=1.0,
    channel_anchor_weight=4.0, channel_smoothness_weight=0.2, beta=0.8, rho=3.0)
const ROBUST_CONFIG = JR.RobustConfig(CHANNEL_CONFIG, 0.926)
const DARIA_ITERATIONS = 50
const FIRST_SWEEPS = 3
const SECOND_SWEEPS = 3
const NMS_ALPHA = 0.8
const EXTRINSIC_LLR_CLIP = 50.0
const KKT_TOLERANCE = 1e-10

export SCConfig, FramePlan, TransmittedFrame, Observation, prepare, encode,
       simulate, prepare_observation, channel_matrix, decode_daria,
       decode_rebecca_fast_full, compare_receivers, payload_length,
       decode_iris_bp, save_samples, load_samples, verify_upstream

include("iris_bp_speed.jl")
include("waveform.jl")
include("observation.jl")
include("bit_pattern_cache.jl")
include("optimized_objectives.jl")
include("decode_channel_speed.jl")
include("optimized_assembly.jl")
include("fast_channel_geometry.jl")
include("optimized_channel_build.jl")
include("optimized_channel.jl")
include("optimized_bits.jl")
include("decode_bit_speed.jl")
include("optimized_steps.jl")
include("optimized_messages.jl")
include("rebecca_julia_speed.jl")
include("receivers.jl")
include("iris_kernels.jl")
include("iris_bp.jl")
include("io.jl")

end
