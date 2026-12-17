# Acer H1 quarter-rate handoff status

Status: **not ready for execution**.

This receipt records the queue and redistribution preflight only. No canonical
quarter-rate H1 input manifest, physical arrays, or numerical results are being
claimed or handed off to Acer.

The required handoff is:

- hydrophone 1, N=2048, rate 1/4;
- one complete 9,024-case manifest covering the three pinned pilot ratios,
  four captures, 16 SNR points, and 47 frames;
- authenticated object hashes bound to the pinned source, configuration, and
  LDPC graph;
- Acer's Red3-4 subset: global ranges `[1505,3008]`, `[4513,6016]`, and
  `[7521,9024]` (4,512 cases per receiver).

The active queue currently has `canonical_input_manifest_sha256`, source, and
graph pins unset and `registered=false`. Existing local input bundles are
rate-1/2 and are not compatible with this handoff. Do not launch or reconstruct
the shard independently until the complete manifest and subset hashes are
registered.
