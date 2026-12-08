# R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002

Status: preregistered implementation-speed anchor.

## Mechanism fingerprint

- Route 3 with bit beliefs, conditioned parity-check beliefs and one persistent
  marginal-consistency multiplier per Tanner edge.
- Unchanged temperature-one pure Bethe objective, CCCP touching bound,
  independent-QPSK three-diagonal channel likelihood and analytical channel
  descent.
- Each convex CCCP belief bound begins with one exact
  signed sum-product coordinate sweeps, then runs the retained analytic
  Newton--PCG solver to the original feasibility and decrease gate.
- The warm start is only an initialization for the exact inner solve.  It may
  not be accepted as a receiver output, relax the marginal tolerance, replace
  the legacy probability/objective oracle, invoke BP or min-sum decoding, or
  alter the hard-word certificate.
- Multipliers initialize once per frame and persist across accepted outer
  updates.  No multiplier reset or truth-dependent decision is allowed.

## Protocol fingerprint

- Authenticated case `p05-snr10-red1-h1-f36`, Red 1, hydrophone 1, 10 dB,
  frame 36 and 2,024 payload bits.
- Configuration, corrected waveform, truth and conditioned graph identities
  are inherited unchanged from `RUN-REBECCA-RED-ANCHOR-01` and the terminal
  `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001` comparison.
- One Julia, BLAS, FFTW and OMP thread; full-call warmup before timing; CPU
  affinity and unrelated workload disclosed.
- Compare against the frozen exact analytic solver on the same serialized
  input.  Truth is read only after candidate output is saved.

## Classification and causal hypothesis

- Closest retained attempts:
  `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001` and the rejected
  `R3-REBECCA-EXACT-COORD-SPEED-001`.
- Classification: exact implementation optimization, not a new receiver or
  objective.
- Only causal difference: one coordinate sweep is stopped early and used to
  warm-start Newton rather than being required to converge by themselves.
- Blocking observation addressed: the exact coordinate solver needed hundreds
  of sweeps, while analytic Newton spent 279 Newton steps, 1,166 analytic
  evaluations and 5,246 Hessian products, including 650 dual evaluations in
  the first outer update.
- Predicted diagnostic change: fewer Newton steps, line-search evaluations and
  Hessian products with the same accepted beliefs and terminal payload.

## Anchor gates

1. Same zero-error payload hash, 12 accepted outer updates, valid syndrome,
   known bits and CRC, with no BP/min-sum/fallback work.
2. Every accepted belief and channel block passes the original feasibility,
   touching-bound and fixed-objective decrease guards; terminal objective
   agrees with the frozen exact solver within its registered tolerance.
3. The warmed candidate is timed only after one complete candidate call.
4. Launch eligibility requires either end-to-end time below 2.000 seconds per
   frame or below 1.000 second per 1,000 payload bits, equivalent to below
   2.024 seconds for this frame.

If the timing gate fails, preserve the result and do not launch the Red curve.
Heap/layout changes may continue under a new causal implementation checkpoint;
a fixed-budget BP/min-sum-like receiver must receive a separate attempt ID and
must not be described as exact REBECCA or exact Bethe descent.
