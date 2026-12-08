# Frequency pilot-temporal terminal gate audit

Date: 2026-12-01

## Frozen identities

- Attempt:
  `R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-MAJOR-RED-H1-001`
- Candidate source SHA-256:
  `8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314`
- Experiment-card SHA-256:
  `b721856047f9e94f1dd03d5ab2838d0865c3c458c4d1a1f41983aa012e9fd331`
- Implementation test source SHA-256:
  `84e467aee4612da420df10faf593facb76344093ff5138b0184c516f7c4dae60`
- Implementation test log SHA-256:
  `b8d5251d1d2adbaa12f6c35f3666db141ff3ec5ba5ad743a8e0b3376e75ac72f`
- Anchor completion SHA-256:
  `4f35d78b17d095347bcf4e34d5d909b0e7acc7a10d95c0b13fbc364939d32701`
- Anchor case-receipt SHA-256:
  `2c8e2e9c915601107a0448ce55a3811f2cd93c2f8802b9a5ccc653e64de9471d`
- Screen completion SHA-256:
  `bf1587d82b98977432b7e98fcd29c09501f7794bee0311a034aabc3ce098c1c2`
- Failed screen-case receipt SHA-256:
  `a4c0cb0019d87f090df07f2d0b2239dbcce4cdce89b1e139f5a87ff7a298ee55`
- Old-DARIA source CSV SHA-256:
  `6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`

Every completion-, case-, and repeat-receipt artifact hash was independently
recomputed with no mismatch. Candidate, harness, configuration and physical
sample hashes agree across the frozen manifests and the authenticated
old-DARIA rows.

## Anchor gate

Both p05/s30/Red1/H1/frame23 repeats returned one payload error, syndrome
zero, valid fixed coordinates and invalid CRC, exactly matching the registered
old-DARIA case metrics. The scientific updates, hard output, terminal channel
and channel-revision summaries were deterministic. Both traces completed all
50 updates. In each trace all 50 bit tangent, surrogate-descent,
Gershgorin-majorization, half-quadratic, actual-monotonicity, channel tangent,
channel-surrogate, channel half-quadratic, channel-stationarity, padding-reset
and consensus checks passed. Each trace had the expected 100 fresh robust
weight evaluations, one cached pilot-only temporal-prior derivation,
`frequency_weight=0.2`, and no use of exact replay noise in the objective.
The warm solve was 3.952781671 seconds, allocated 3,493,545,416 bytes and
stayed below the 6-GiB gate.

The per-result field `certificate_valid=false` is not a failed numerical
certificate: the adapter defines that field as syndrome zero **and** fixed
bits valid **and** CRC valid. The old-DARIA anchor and candidate both have
invalid CRC. The numerical schedule and every nested per-update certificate
passed.

## Screen gate and first failure

The registered screen stopped at its first case,
p025/s12/Red1/H1/frame42. The candidate returned zero payload errors, valid
CRC and valid fixed coordinates, but syndrome eight. Actual old DARIA returned
zero payload errors, valid CRC and syndrome zero. The unchanged parity and
strict-packet gate therefore failed; the other four registered screen cases
were correctly not run.

This is not a numerical or resource failure. The screen trace completed all
50 updates with all 50 instances of every nested bit/channel certificate and
consensus check passing. The largest channel relative KKT residual was
`4.998482710290842e-16`; there were 100 expected fresh robust-weight
evaluations, one cached temporal-prior derivation, one-count robust and
frequency objectives, and no replay-noise use. Syndrome decreased from 3393
at update one to 67 at update 40 and eight at updates 49 and 50. It never
reached zero; `acceptance_checks=0`, so early stopping or CRC acceptance did
not cause the failure. The solve took 4.171669595 seconds and allocated
3,505,525,712 bytes.

## Endpoint comparison to the immediate parent

The immediate robust pilot-temporal parent and this frequency successor both
end with syndrome eight. Their durable 10,200-bit returned vectors differ at
exactly two coordinates: 3680 and 7175. The frequency successor corrects the
parent's known mismatch at 7175 but introduces the replacement mismatch at
3680; the other seven authenticated parent mismatch coordinates remain.
Thus the frequency term changes the endpoint and improves intermediate
syndrome values, but it does not close the final parity defect on this case.
This post-output comparison is diagnostic only and does not authorize another
objective term, coefficient change, or iteration change.

## Verdict

The retained historical frequency-objective transfer/repeat is **rejected and
closed** on the first screen parity gate. No complete H1 campaign is eligible
or authorized. The result does not show that frequency correction is inert or
that it fails universally; it shows that the registered weight, objective,
operator and 50-update schedule do not meet the unchanged old-DARIA-level
screen gate. Any successor requires a new, independently causal observation
and card; no automatic restoration of replay-noise subtraction, parameter
sweep, extra iterations, or bundled old-DARIA objective is licensed.
