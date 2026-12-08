# Pilot-temporal anchor terminal audit

Date: 2026-12-01

Attempt: `R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001`

This is an independent read-only audit of the already durable anchor output. It
does not authorize a screen/campaign and makes no population-performance claim.

## Terminal verdict

The anchor is authentic, deterministic, numerically valid, and rejected by its
registered performance gate. Both repeats return two payload errors and
syndrome weight 11. The authenticated old-DARIA result for the same physical
case has one payload error and syndrome zero. Therefore
`status=complete_rejected`, `profile_gate_passed=false`, and
`screen_eligible=false` are correct. Do not launch `screen5` for this candidate.

The temporal-only intervention materially improves the immediate parent's
seven-error/syndrome-188 anchor endpoint, but it does not meet the preregistered
`<=1` error and zero-syndrome target. This directional improvement is not a
pass and does not justify coefficient or iteration tuning under this ID.

## Durable identity

- Candidate source SHA-256:
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`.
- Anchor completion SHA-256:
  `df71942f39eefe94c50468740a360d95ae44c2974a93a84ceabf336c97fd8573`.
- Case receipt SHA-256:
  `cb100271654762f7baeed4b8245531180c530ed640a614c7371b05664022d521`.
- Manifest SHA-256:
  `323dbc3417f9f85bdcf13999fe728073b2929e39dc688e9fa9eb92dc474a489e`.
- The manifest records `lambda=4`, `beta=0.8`, expected-variance weight `1`,
  `rho=3`, `temporal_weight=1`, 50 outer updates, bit compatibility fields
  `1e-8/50`, channel relative-KKT tolerance `1e-10`, Julia 1.12.6, and one
  Julia/BLAS/FFTW thread.
- Every completion-, case-, and repeat-level artifact hash was independently
  recomputed with zero mismatches. The current candidate, adapter, runner, and
  cases files still match their manifest hashes after the run. No candidate
  process or Route-3 lock remains.

## Physical case and old reference

The case is authenticated
`p05-snr30-red1-h1-f23` (N=1024, Red 1, hydrophone 1, frame 23, snapshot 2147,
payload seed 100027, noise seed 10101027). Its capture, payload, transmitted,
replayed, noise, received, and corrected hashes match the old-DARIA row.

The retained source is
`R3-CAJODE-P0-SLIDE-009-003` at the registered `frames.csv`, SHA-256
`6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`.
The exact row independently hashes to
`30838ce83dac6d2f11c2d6acc0bdcef1a2d729bfc39ad5d278315273d0350dd5`.
It records 50/50 passed updates, one payload error, syndrome zero, valid known
bits, and returned-word hash
`3da5f1dc0130035acbd6df3fdab471cb551c03b5268026b607434b59c1902bc4`.

## Numerical and mechanism audit

Both traces contain exactly 50 attempted and 50 completed updates, with
`numerical_status=passed` and `iteration_budget_exhausted`. Their complete
scientific update arrays are exactly equal. For all 50 updates:

- the simultaneous Gershgorin-majorized bit block performs one update, zero
  cyclic sweeps, and has no bit-KKT stopping gate;
- surrogate-descent, majorization, bit-objective nonincrease, and the combined
  bit certificate all pass;
- the channel block is the coupled sparse Cholesky solve with all observation
  weights one, no pseudo-Huber fit, frequency smoothness zero, and 12,224
  coupled entries over 15,280 solved coefficients;
- the normal-equation residual is checked before mutation, the solve is marked
  conditionally exact, and the complete stored channel is reset to `C0` before
  active coefficients are written;
- channel stationarity and channel-objective nonincrease both pass.

The worst per-symbol relative channel residual is
`3.02479094018973e-16`, and the worst whole-system relative residual is
`2.712602500958675e-16`, far below `1e-10`. The maximum absolute residual is
`9.832039432118719e-14`. Every recorded objective total independently equals
physical + expected variance + anchor + binary + temporal + consensus exactly
in Float64 arithmetic (maximum discrepancy `0.0`).

The pilot-only prior is derived once and cached. Its four precisions are
`[3.945692114519919, 4.069260369221521, 3.9348993272943456,
4.488124623098905]`; every floor is inactive. The trace records no noise
subtraction, no noise-metadata use, unit observation weights, infinite robust
delta, and zero decoder/BP/min-sum/fallback calls.

The hard-word syndrome decreases through the fixed schedule:
`1514, 1055, 765, 551, 398, 234, 124, 48, 21, 11` at updates
`5,10,...,50`. The final diagnostic projected bit-KKT residual is
`0.6841224645227184`; as registered for the one-step majorized operator, this is
diagnostic and not a stopping gate. It does not invalidate the descent or
channel certificates, but the hard endpoint remains parity-infeasible.

## Determinism and resources

The two repeats have identical deserialized hard words, payloads, posteriors,
terminal channels, initialization, selected acquisition candidate, temporal
prior, and full scientific update trace. The logical decoder-word hash is
`b1af4f581d2e43c02e5bf7af3d8e305d9518e5be57fcbaf7fb031ef506b8d0ba`
and the logical payload hash is
`e298533a954b0ed139102c1fef7f9c59837ba769958507fea419145ced07c098`
in both repeats. Byte hashes of timing-bearing traces and serialized bit-vector
containers can differ without violating the harness's logical determinism
check.

The warmed repeat uses `2.126932676` solver seconds and `2,071,913,384`
allocated bytes, passing the registered 60-second/6-GiB resource gate. The
first repeat includes compilation and uses `11.294394337` solver seconds and
`2,829,590,952` allocated bytes. The overall wrapper exits 2 because the
scientific anchor gate rejects the result, not because of an infrastructure or
numerical failure.

`certificate_valid=false` in the case result refers to the hard endpoint's
syndrome/CRC certificate; it is not the numerical descent/KKT certificate.
`correctness_gate_passed=true` and `numerical_valid=true` are consistent with
the all-50 audit above.
