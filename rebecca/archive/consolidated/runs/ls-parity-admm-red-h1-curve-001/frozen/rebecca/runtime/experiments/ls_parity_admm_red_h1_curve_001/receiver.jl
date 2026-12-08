module LSParityADMMRedH1Receiver

using JadeJcade

# Reuse the registered p025/p05/p15 static plan, modem/code/layout validation,
# and dynamic-state scrub audit from the authenticated fast-full campaign.
include(joinpath(@__DIR__, "..",
    "rebecca_physical_point_nms_2pass_red_curve_001",
    "geometry_generalized_receiver.jl"))

# Reuse the frozen DARIA coordinate/parity implementation.  The campaign
# preparation step copies the pinned least-squares source beside this file;
# receiver_adapter.jl verifies its SHA-256 before loading it.
include(joinpath(@__DIR__, "..", "..", "..", "..", "daria",
    "runtime", "src", "CAJODE.jl"))
include(joinpath(@__DIR__, "receiver_adapter.jl"))

const Curve = PhysicalPointNMS2PassRedCurve
const Adapter = LSParityADMMRedH1Adapter
const LS_SOURCE = joinpath(@__DIR__, "least_squares_parity_admm.jl")

const ATTEMPT_ID = Adapter.ATTEMPT_ID
const prepare_registered_plan = Curve.prepare_registered_plan
const dynamic_scrub_issues = Curve.dynamic_scrub_issues

CAJODE.CoordinateADMM.Core === JadeJcade.ReceiverCore || error(
    "least-squares campaign loaded DARIA with another ReceiverCore")

function decode_prepared(plan, waveform;
                         noise_power::Real,
                         time_limit::Real=60.0)
    Adapter.decode_prepared(
        CAJODE.CoordinateADMM, LS_SOURCE, plan, waveform;
        noise_power, time_limit)
end

export ATTEMPT_ID, prepare_registered_plan, dynamic_scrub_issues,
       decode_prepared

end # module LSParityADMMRedH1Receiver
