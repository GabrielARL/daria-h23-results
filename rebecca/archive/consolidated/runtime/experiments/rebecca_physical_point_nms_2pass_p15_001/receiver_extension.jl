module PhysicalPointNMS2PassReceiver

using JadeJcade

include(joinpath(@__DIR__, "..",
                 "rebecca_physical_basis_gaussian_sp_001",
                 "physical_basis_gaussian_sp.jl"))
include(joinpath(@__DIR__, "..",
                 "rebecca_physical_basis_gaussian_sp_speed_002",
                 "physical_basis_gaussian_sp_speed.jl"))
include("physical_point_nms_2pass.jl")

const P2 = PhysicalPointNMS2Pass

export prepare_physical_point_nms_2pass,
       decode_physical_point_nms_2pass

prepare_physical_point_nms_2pass(receiver, payload_length, fc, fs) =
    P2.prepare(receiver, payload_length, fc, fs)

decode_physical_point_nms_2pass(plan, waveform;
                                time_limit=120.0, observer=nothing) =
    P2.decode(plan, waveform; time_limit, observer)

end # module PhysicalPointNMS2PassReceiver
