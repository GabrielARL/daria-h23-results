# BIIA actual-host baseline shard validation

The 14-case native-versus-SPEED-01 gate passed on this host. All 84
canonical input-hash comparisons and 252 receiver-score comparisons also
match the published ThinkPad witnesses exactly. These diagnostic cases
are validation evidence; they do not add completed production inputs.

The separate owner assignment contains 4,509 inputs / 9,018 paired
Standard OFDM and Partial FFT BP8 evaluations. All eight assigned preflight
inputs passed (16 receiver evaluations), and the first campaign batch is
running. The remaining 4,501 inputs project 3,988,421,377 bytes of growth
against 16,868,569,088 bytes free, retaining the required 10 GiB reserve.
These preflight results are included in the assignment total and will
not be recomputed. The local pipeline runs offline in
`C:\payload-biiaja2-20261224`.

This directory contains scalar reports and host/source bindings only.
Full gate receiver states remain local; their hashes and durable readback
attestations are included in the gate result. Parent sources are in the
published queue capsule; the separate host consumer and guard are under
`tools/`. No recording or waveform arrays are published here.
