# BIIA actual-host baseline shard validation

The 14-case native-versus-SPEED-01 gate passed on this host. All 84
canonical input-hash comparisons and 252 receiver-score comparisons also
match the published ThinkPad witnesses exactly. These diagnostic cases
are validation evidence; they do not add completed production inputs.

The separate owner assignment contains 4,509 inputs / 9,018 paired
Standard OFDM and Partial FFT BP8 evaluations. Eight assigned preflight
inputs run next, followed by a measured storage gate before campaign
batches. The local pipeline runs offline in `C:\payload-biiaja2-20261224`.

This directory contains scalar reports and host/source bindings only.
Full gate receiver states remain local; their hashes and durable readback
attestations are included in the gate result. Parent sources are in the
published queue capsule; the separate host consumer and guard are under
`tools/`. No recording or waveform arrays are published here.
