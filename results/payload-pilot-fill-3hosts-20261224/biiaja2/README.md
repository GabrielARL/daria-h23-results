# BIIA actual-host baseline shard validation

The 14-case native-versus-SPEED-01 gate passed on this host. All 84
canonical input-hash comparisons and 252 receiver-score comparisons also
match the published ThinkPad witnesses exactly. These diagnostic cases
are validation evidence; they do not add completed production inputs.

The separate owner assignment contains 4,509 inputs / 9,018 paired
Standard OFDM and Partial FFT BP8 evaluations. All eight assigned preflight
inputs passed (16 receiver evaluations). The published compact receipts now
contain 2,400 completed inputs / 4,800 receiver evaluations from closed
attempts through `000018-campaign`. This includes the original 1,884-input
publication plus an incremental 516-input batch recorded in
`partial-publish-20261224T030445Z.json` and covered by
`increment-20261224T030445Z-manifest.json` (SHA-256
`fc719fa795ca4555bcf83121aa7a18a65753f98ff12dc9f3b6c9721d5cc21fe9`).
The worker is still running; open attempt `000019-campaign` is intentionally
excluded until it closes. The latest sufficient projection was
2,238,713,699 bytes against 15,442,313,216 bytes free, retaining the
required 10 GiB reserve. These results are included in the assignment total
and will not be recomputed. The local pipeline runs offline in
`C:\payload-biiaja2-20261224`.

This directory contains scalar reports and host/source bindings only.
Full gate receiver states remain local; their hashes and durable readback
attestations are included in the gate result. Parent sources are in the
published queue capsule; the separate host consumer and guard are under
`tools/`. No recording or waveform arrays are published here.
