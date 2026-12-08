# Robust pilot-temporal candidate: independent terminal audit

Date: 2026-12-01  
Candidate: `R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001`  
Candidate source SHA-256: `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`

## Verdict

The anchor passes the registered two-repeat gate and reproduces the retained
DARIA output exactly at the returned-word level. The subsequent five-case
screen stops correctly at its first case: the payload and CRC are correct, but
the returned full codeword has syndrome 8, whereas retained DARIA has syndrome
0. This is a scientific parity failure, not a provenance, numerical,
resource, determinism, or early-stopping failure. The full 9,024-case campaign
must therefore remain unlaunched for this candidate.

## Provenance and durability

For the anchor, the audit independently rehashed the top-level completion
map, the case receipt map, and both repeat completion maps. All 46 recorded
artifact-hash checks passed. The candidate and frozen harness identities also
match the run manifest:

- adapter: `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`;
- profile runner: `d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a`;
- cases registry: `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`;
- reference index: `535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19`;
- frozen source lock: `74d71d8996ad1cd9188d0f545b847c57ca24b97ce145148ef9827ae3043e1c1e`.

All 194 entries in the frozen source lock were rehashed successfully. The
retained Red-1 DARIA table rehashes to
`6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`.
The anchor reference row rehashes to
`30838ce83dac6d2f11c2d6acc0bdcef1a2d729bfc39ad5d278315273d0350dd5`.

The same checks pass for the screen. Its completion SHA-256 is
`2e9a0a63b6f891a3f7bf67fe6a0107bcaa7eb9ccc623d909d27121a97590a29f`,
its manifest SHA-256 is
`5bf291a539ee628abe29a645f32586caf4326030bc6a0a58f7127235f81a1a45`,
and the failed-case receipt SHA-256 is
`30edfa3954c76f4e148937e51bf2901aea20e018748d2ae65f53fe69280ff5f5`.
All 19 top-level completion hashes, 9 case hashes, 6 repeat hashes, and 7
unscored-warm-up hashes reverify. The screen reference row rehashes to
`6f3cc801c5825019f4fbd71cb56dfaabad761c9ecb577b34beb8af721a46e017`.
Raw outputs were durable before truth scoring in both profiles.

## Anchor mechanism audit

Both anchor repeats completed all 50 registered outer updates. Each repeat
records exactly 100 pseudo-Huber weight refreshes, with the registered
`before_bit`, `before_channel` phase ordering and refresh indices 1 through
100. All 50 bit-block nested certificates and all 50 channel-block nested
certificates pass in each repeat. The largest recorded channel relative KKT
residual is `3.3010189903213357e-16`.

The trace arithmetic independently confirms that the pseudo-Huber fit is
counted once. Across every before/after block objective, the largest residual
between the recorded total and

`robust_fit + anchor + binary + consensus + temporal + smoothness`

is `1.8189894035458565e-12`. If the quadratic physical-plus-expected-variance
diagnostic were added a second time, the smallest mismatch would be
`1497.946319733564`; therefore the trace does not hide a double-counted data
term.

Both repeats report zero decoder, BP, min-sum, decoder-derivative, fallback,
truth-selection, and replay-noise-objective ingress. The scientific update
records, posterior, terminal channel, returned word, and payload are exactly
equal across repeats. Their canonical returned-word SHA-256 is
`3da5f1dc0130035acbd6df3fdab471cb551c03b5268026b607434b59c1902bc4`,
which is also the authenticated retained-DARIA returned-word hash. Each repeat
therefore has one payload error, zero syndrome, valid known bits, and an
invalid CRC, exactly matching the retained anchor outcome.

The warmed repeat used `3.151289375` solver seconds and `2173863960` bytes at
the receipt boundary, below the registered 60-second and 6-GiB limits.

## Screen failure audit

The first registered screen case is `p025-snr12-red1-h1-f42`. Its scored run
completes 50 updates, 100 weight refreshes, 50 bit certificates, and 50 channel
certificates. The largest channel relative KKT residual is
`3.135283449069158e-16`, and the largest independent objective-arithmetic
residual is `1.8189894035458565e-12`. No forbidden decoder, truth, fallback, or
replay-noise ingress occurs. The run uses `2.704444406` solver seconds and
`2185810176` bytes at the receipt boundary, so the resource gate passes.

The authenticated unscored warm-up and the scored run have identical
scientific update records, posterior, terminal channel, returned word, and
payload. The screen outcome is therefore reproducible even though the screen
profile requires only one scored repeat.

The per-update syndrome trajectory is

`3393, 3318, 2850, 2288, 2120, 1995, 1884, 1735, 1564, 1437, 1322, 1240, 1139, 1030, 970, 918, 854, 757, 708, 648, 598, 550, 494, 469, 438, 415, 376, 343, 314, 292, 258, 237, 226, 224, 209, 169, 139, 116, 101, 84, 64, 56, 50, 37, 26, 24, 17, 15, 8, 8`.

It never reaches zero. Accordingly,
`first_accepted_iteration = nothing`, `acceptance_checks = 0`, and
`accepted = false`. The fixed 50-update schedule did not move away from an
earlier valid codeword.

The final payload SHA-256 is the authenticated truth payload
`cc29053ce22761588d8beb506cdb7815614e771a543557c97a2baebca2795686`,
and the payload CRC is valid. However, the returned full-word SHA-256 is
`916383cb937a0548d7cfbb4bd2fd037c93081f2a6526ac77b685e3aeb3365c03`
with syndrome 8. Retained DARIA returns the authenticated full-word hash
`5133e37b582955e72ea0badf2ff067c17690c95c6a011bbdbc1cb89310ad8496`
with zero payload errors, syndrome 0, and a valid CRC. The candidate therefore
fails the registered old-DARIA screen gate despite recovering the payload.

## Boundary of this audit

This audit only rehashed existing artifacts and deserialized the stored
scientific traces. It did not rerun the receiver, perform additional outer
updates, reconstruct truth before verifying raw durability, or alter any
receiver source or run artifact. The bit-block KKT diagnostic converges in
only one of 50 anchor updates, but conditional bit minimization is not a
registered claim; the registered nested majorization certificates all pass.

The candidate's terminal result is recorded in
`robust_pilot_temporal/TERMINAL_RESULT.md`, SHA-256
`f0baa0710c5a4360ad085f8689a42d45842e8f5500d3ecc4e3be03410f9da590`.
