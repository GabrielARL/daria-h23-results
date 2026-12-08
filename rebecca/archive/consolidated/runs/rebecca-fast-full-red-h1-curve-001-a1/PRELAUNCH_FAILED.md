# Prelaunch failure

This immutable `-a1` package was stopped before any scientific BER case ran.
Its repeated three-layout preflight could not load the receiver because the
frozen source list omitted
`experiments/rebecca_physical_point_nms_2pass_red_curve_001/fixed_path_channel.jl`.

The `FIX-FAST-FULLC-01` receiver source itself was not changed. This package is
retained as a forensic preparation failure and must not be launched or resumed.
