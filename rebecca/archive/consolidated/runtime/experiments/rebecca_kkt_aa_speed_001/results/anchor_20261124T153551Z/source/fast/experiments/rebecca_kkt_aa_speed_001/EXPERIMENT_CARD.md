# R3-REBECCA-KKT-AA-SPEED-001

## Authority and classification

The user requested continued algorithmic and Julia-level speed work until the
new REBECCA is below either 2 seconds per frame or 1 second per 1,000 payload
bits, followed by an apples-to-apples Red campaign only if that gate passes.
This attempt is an exact Route-3 inner-solver change.  It does not define a new
receiver route, objective, feasible set, channel model, BER result, or
reader-visible receiver name.

## Mechanism fingerprint

- **State:** the retained channel state, normalized bit/check beliefs,
  persistent bit-check multipliers, and temporary fixed-depth Anderson history.
- **Parity:** exact conditioned even/odd parity support.
- **Coupling:** one exact bit-check marginal equality per Tanner edge.
- **Objective:** the pure temperature-one joint Bethe objective with
  `penalty_beta=0` and the existing CCCP touching bound.
- **Solver:** replace Newton--PCG for each convex belief bound by a safeguarded
  Anderson-accelerated solve of the exact signed sum-product KKT map.  No BP
  decoder, min-sum approximation, list, projection, decoder derivative, or
  fallback word is allowed.
- **Schedule:** solve each belief bound to the existing KKT tolerance, apply
  the unchanged independent-QPSK channel step, retain multipliers, and repeat.
- **Stop:** retain the current numerical, objective, syndrome, known-bit, CRC,
  timeout, and budget gates.

## Causal difference and hypothesis

For a frozen multiplier vector, compute every signed check-to-bit message in
linear Tanner-edge work.  Solve the existing scalar quadratic bit response and
form the simultaneous exact KKT map `F(theta)`.  A fixed point of this map has
the same bit/check marginal consistency equations as the current exact inner
problem.  Depth-five Anderson acceleration proposes a multisecant combination
of recent maps.  Accept it only through a finite, nonworsening exact-dual
safeguard with backtracking; otherwise take one exact cyclic coordinate sweep
and clear the history.  The unchanged pattern oracle remains the final
feasibility and objective authority.

The falsifiable speed hypothesis is that Anderson reduces the current
410--702 coordinate sweeps per inner solve to an average of at most 20 KKT maps
per accepted outer update.  More than 20 maps per outer means the two-second
anchor target is not credible even if the solver is correct.

## Closest retained attempts

- `RUN-REBECCA-RED-ANCHOR-01`: pure REBECCA, 75.61 seconds on the anchor.
- `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001`: exact structured Newton,
  52.16-second median.
- `R3-REBECCA-EXACT-COORD-SPEED-001`: exact coordinate KKT solve, rejected at
  the 120-second limit after four outer updates.
- `R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002`: one exact coordinate sweep before
  Newton, 22.40 seconds and 11.07 seconds per 1,000 bits; both launch gates
  failed.
- `R2-PERSIST-SP-001`, `R3-BETHE-KKT-SP-AWGN-001`, and
  `RED-SP-PAPERGRAPH-XFER-001`: related single-loop sum-product schedules.  A
  nonconverged one-sweep schedule would duplicate that family and must not be
  called exact REBECCA/CCCP.

No retained Anderson, DIIS, or multisecant implementation was found in the
attempt ledger or repository audit.

## Correctness gates

1. On small signed-parity graphs, match the current analytic-Newton dual value,
   bit/check means, and accepted CCCP objective within the production KKT
   tolerance.
2. Exercise zero fields, saturated fields, both parity signs, nonzero quadratic
   diagonal, rejected Anderson proposals, coordinate fallback, and timeout.
3. Require final marginal residual at most `1e-7` and retain the independent
   pattern-based feasibility/objective oracle.
4. Require all BP, min-sum, decoder-derivative, and fallback-output counters to
   remain zero.

## Authenticated speed protocol and launch gate

First run the same source-frozen `n1024-p05`, Red 1, hydrophone 1, 10 dB,
frame 36 anchor with 2,024 payload bits used by the retained exact attempts.
Use one full warmup, then warmed end-to-end timing with one Julia, BLAS, FFTW,
and OMP thread on a pinned CPU.  Save output before loading truth and require
the same payload/corrected-sample identities, certificate, objective gates,
and no-hidden-decoder audit.  Disclose unrelated machine contention.

The anchor passes only if either:

- end-to-end time is below 2.000 seconds per frame, or
- normalized time is below 1.000 second per 1,000 payload bits
  (2.024 seconds for this payload).

If the anchor passes, run at least one registered low-SNR/outer-budget canary
under the same gate before starting the full apples-to-apples Red matrix.  If a
timing or correctness gate fails, do not launch; preserve and ledger the result
before opening another causal speed attempt.

