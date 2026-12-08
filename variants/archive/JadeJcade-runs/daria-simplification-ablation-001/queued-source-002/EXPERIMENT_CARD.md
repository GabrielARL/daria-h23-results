# DARIA simplification ablation suite

Registered on 2026-12-01 before execution under Gabriel's request to test a
few simpler objective variants and report the best one.  These are
user-requested ablations of the frozen Route-3 candidate, not new receiver
methods or names.

The suite must not start until the active 9,024-case baseline campaign has a
valid terminal aggregation and releases `/tmp/jadejcade-r3-exclusive.lock`.
It reuses, without editing, candidate source SHA-256
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.

## Common mechanism and protocol fingerprint

- **Optimized state:** the full banded complex channel `C`, one probability
  scalar per coded bit `b`, check-local parity-polytope replicas `z`, and
  persistent scaled duals.
- **Parity and coupling:** exact local parity-polytope projection and the
  unchanged ADMM consensus update; fixed pilot bits are imposed directly.
- **Schedule:** fresh state per invocation; robust weights, one
  Gershgorin-majorized bit update, refreshed robust weights, coupled channel
  update, then replica and dual updates; 50 complete outer updates.
- **Frozen coefficients:** `lambda=4`, `beta=0.8`, `rho=3`,
  `temporal_weight=1`, `delta=0.926`, and `noise_subtraction=1`.
- **Execution:** one Julia/BLAS/FFTW/OpenMP thread, pinned Julia 1.12.6,
  identical replay samples, graph, seeds, front end, source and truth-after-
  durable-output boundary.  No BP, min-sum, external decoder, list, oracle,
  CRC rescue or fallback is permitted.
- **Baseline:**
  `R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001`
  with `expected_variance_weight=1` and `frequency_weight=0.2`.

## Attempt 1: `DARIA-SIMP-FREQ-001`

```text
attempt ID: DARIA-SIMP-FREQ-001
mechanism fingerprint: common fingerprint above
protocol fingerprint: common protocol above
closest retained attempt: R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001
only causal difference: frequency_weight changes from 0.2 to 0
blocking observation addressed: the retained frequency addition did not improve the closed parent screen syndrome
predicted diagnostic change: comparable errors and validity with one complete objective term removed
anchor case and matched baseline: p05-snr30-red1-h1-f23, two deterministic repeats
iteration and runtime budgets: 50 updates, 60 seconds, 6 GiB
correctness, parity, and consistency gates: authenticated output, numerical validity, independently checked fixed bits and parity, no decoder calls
stop rule after failure: retain artifacts and do not run the 376-case slab
```

Classification: an explicitly reopened, noncausal simplification ablation.
It is allowed only because Gabriel requested this comparison.  It is not a
new route.

## Attempt 2: `DARIA-SIMP-EV-001`

```text
attempt ID: DARIA-SIMP-EV-001
mechanism fingerprint: common fingerprint above
protocol fingerprint: common protocol above
closest retained attempt: R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001
only causal difference: expected_variance_weight changes from 1 to 0
blocking observation addressed: whether the expected-symbol-variance correction is needed once the full temporal/noise mechanism is retained
predicted diagnostic change: no more than five percent additional payload errors on the population slab
anchor case and matched baseline: p05-snr30-red1-h1-f23, two deterministic repeats
iteration and runtime budgets: 50 updates, 60 seconds, 6 GiB
correctness, parity, and consistency gates: authenticated output, numerical validity, independently checked fixed bits and parity, no decoder calls
stop rule after failure: retain artifacts and do not run the 376-case slab
```

Classification: an explicitly reopened, noncausal simplification ablation.
The older 24-case scalar-route change from 6,410 to 6,432 errors is motivation,
not evidence for this receiver.

## Attempt 3: `DARIA-SIMP-FREQ-EV-001`

```text
attempt ID: DARIA-SIMP-FREQ-EV-001
mechanism fingerprint: common fingerprint above
protocol fingerprint: common protocol above
closest retained attempts: DARIA-SIMP-FREQ-001 and DARIA-SIMP-EV-001
only causal difference: combine the two independently passing deletions
blocking observation addressed: possible interaction between the two deletions
predicted diagnostic change: retain the five-percent population gate with both simplifications
anchor case and matched baseline: p05-snr30-red1-h1-f23, two deterministic repeats
iteration and runtime budgets: 50 updates, 60 seconds, 6 GiB
correctness, parity, and consistency gates: identical to the two single ablations
stop rule after failure: retain artifacts; select the passing single ablation and do not tune
```

This interaction attempt is eligible only if both single ablations pass every
preceding stage.  It does not run merely because one deletion passes.

## Staged gates

1. **Anchor:** two fresh deterministic repeats of
   `p05-snr30-red1-h1-f23`.  Each repeat must be authenticated, numerically
   valid, fixed-schedule complete, independently checked fixed-bit valid,
   syndrome zero, and have at
   most two payload errors.
2. **Five-case screen:** the frozen cross-pilot/capture cases used by the
   baseline.  All five must be authenticated and numerically valid, every
   syndrome must be zero, and their total payload errors must be at most two.
3. **Population slab:** frozen ordinals 1--376: 2.5-percent pilots, Red 1,
   hydrophone 1, all 47 frames at 0, 2, ..., 14 dB.  Against the authenticated
   baseline, both the total and every SNR cell must satisfy
   `100 * candidate_errors <= 105 * baseline_errors`.  Strict successes and
   zero-syndrome outputs may not fall below the baseline counts.  Every case
   must pass authentication, numerical, fixed-bit and output-availability
   checks.  The same five-percent cell and total checks are also applied to
   old DARIA.

The two single ablations run first.  The combined ablation runs only if both
single ablations pass.  There is no coefficient sweep, extra iteration budget,
adjacent value, rescue term or post-output selection.

## Selection and expansion

The 376-case slab is a qualification gate, not the final selection.  Here,
"best" means the simplest objective that passes the full-population gate.
Only slab-qualified variants may proceed to the unchanged 9,024-case
campaign, in the fixed simplicity order: remove both terms, remove only the
frequency term, then remove only the expected-variance correction.  Removing
the frequency term is a larger reader-visible simplification than removing an
inner expected-variance correction.  There are no result-dependent tie
breakers because this order is strict.

Execution stops at the first full-population pass.  A
full-campaign failure closes that exact simplification and advances to the next
already-qualified variant; there is no tuning between attempts.  If none
passes, retain the frozen baseline.  Every full campaign requires the
five-percent integer test overall and in every cell against both the frozen
baseline and old DARIA; zero-error cells must remain zero, and strict-success
and zero-syndrome counts may not decrease.

The selected campaign keeps the frozen worker, controller, aggregator, full
case registry, source, schedule, and reconstruction scaffold.  Its launch
authorization is a separately hashed record that pins the passing anchor,
five-case, and 376-case score and completion hashes.  It does not relabel the
legacy `anchor` or `screen5` gates: the manifest says explicitly that the
authorization basis is this preregistered simplification protocol.  Final
pairing also compares every raw replay identity field, including the code-graph
hash, against the completed baseline campaign.

## Closed removals not repeated

- Removing the finite nonlinear observation expression: the closest matched
  retained result changed from one error/syndrome zero to two errors/syndrome
  eleven.
- Removing adjacent-symbol channel coupling: the retained anchor changed from
  seven errors/syndrome 188 to two errors/syndrome eleven when it was added.
- Removing the soft-bit binary term: the retained anchor changed from 56
  errors/syndrome 1185 to 22 errors/syndrome 587 when it was added.
- Removing the channel anchor has no safe retained ablation and would let the
  channel absorb arbitrary data-symbol changes.

