module PhysicalPointNMS2PassRedCurveReceiver

include("geometry_generalized_receiver.jl")

const Core = PhysicalPointNMS2PassRedCurve

export prepare_physical_point_nms_2pass_red_curve,
       decode_physical_point_nms_2pass_red_curve,
       prepare_physical_point_nms_2pass,
       decode_physical_point_nms_2pass,
       clear_physical_point_nms_2pass_red_curve_cache!,
       physical_point_nms_2pass_red_curve_cache_snapshot

prepare_physical_point_nms_2pass(receiver, payload_length, fc, fs) =
    Core.prepare_registered_plan(receiver, payload_length, fc, fs)

decode_physical_point_nms_2pass(plan, waveform;
                                time_limit=5.0, observer=nothing) =
    Core.decode_prepared(plan, waveform; time_limit, observer)

prepare_physical_point_nms_2pass_red_curve(receiver, payload_length, fc, fs) =
    Core.cached_registered_plan(receiver, payload_length, fc, fs)

decode_physical_point_nms_2pass_red_curve(
        receiver, waveform, payload_length, fc, fs;
        time_limit=5.0, observer=nothing) =
    Core.decode_registered(
        receiver, waveform, payload_length, fc, fs;
        time_limit, observer)

clear_physical_point_nms_2pass_red_curve_cache!() = Core.clear_plan_cache!()

physical_point_nms_2pass_red_curve_cache_snapshot() =
    Core.plan_cache_snapshot()

end # module PhysicalPointNMS2PassRedCurveReceiver
