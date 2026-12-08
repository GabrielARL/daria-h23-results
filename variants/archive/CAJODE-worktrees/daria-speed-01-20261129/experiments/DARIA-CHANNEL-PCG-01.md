# Experiment card: DARIA-CHANNEL-PCG-01

attempt ID: `DARIA-CHANNEL-PCG-01`

approval: Requested by Gabriel on 2026-11-29 as an algorithm-level DARIA
speed optimization after the exact `DARIA-SPEED-02` allocation optimization.

classification: Route-3 numerical-solver experiment for the unchanged DARIA
objective and state. It is not a new receiver, objective, feasible set,
stopping rule, update cadence, or reader-visible name. Unlike the rejected
`DARIA-SCHEDULE-01`, it retains one certified channel block in every completed
`b -> C -> (z, phi)` update.

mechanism fingerprint: Shared relaxed bit probabilities, one exact even-
parity-polytope copy and one persistent scaled dual per Tanner-graph edge,
pseudo-Huber expected-residual fit, full banded channel state, frequency and
pilot regularization, adjacent-symbol temporal prior, binary-valuedness term,
and ADMM consensus. The bit and parity blocks, initialization, precision,
robust-weight refreshes, CRC role, update ceilings, and strict acceptance rule
are inherited unchanged from `DARIA-SPEED-02`.

protocol fingerprint: Use the isolated uncommitted
`codex/daria-speed-01-20261129` worktree at base
`dd474aa88f500ece98c0092eb171a8e06134fbec`. Run Julia 1.12.6 with one Julia,
BLAS, FFTW, OMP, and OpenBLAS thread. The primary numerical/timing anchor is
the registered `n2048-p05`, Red-1, hydrophone-1, frame-1, 18 dB case with 50
updates and early acceptance disabled. Candidate and `DARIA-SPEED-02` share
the reconstructed input, plan, initialization, configuration, tolerances, and
acceptance predicate. Warm both arms and use 11 balanced paired repetitions.

closest retained attempts:

- `R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002`, which measured the
  coupled channel block at 58.5% of update CPU and numerical factorization at
  21.1%;
- `R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002`, which reuses the sparse pattern and
  symbolic analysis but still performs a fresh numerical factorization in
  every channel block;
- `DARIA-SPEED-02`, which keeps that direct channel solver and measures the
  channel block at 14,332,480 of 15,237,568 allocated bytes in one warmed
  cached update; and
- `DARIA-SCHEDULE-01`, which skipped channel blocks for long fixed phases and
  failed its paired BER gate. This attempt skips no channel block.

anti-duplicate audit: Searches across the attempt ledger, CAJODE refs and
worktrees, JadeJcade worktrees and run archives, and retained REBECCA source
found no PCG, Krylov, or other iterative solver for DARIA's coupled channel
normal equations. Retained PCG attempts apply to Bethe/REBECCA bit or dual
Newton systems and are not this channel subproblem.

blocking observation: After exact implementation optimizations, the repeated
numeric sparse factorization remains the dominant avoidable channel cost.
Successive DARIA channel systems have identical sparsity and often change
gradually because their bit state and robust weights change by one receiver
update. The immediately preceding exact factor is therefore a causal
preconditioner for the next conditional channel system.

only causal difference: The first channel block uses the retained direct
Cholesky solve. Each later block refills the identical Hermitian positive-
definite normal equations and warm-starts from the preceding channel. It takes
one preconditioned conjugate-gradient step using the last direct factor. It
continues only when that observed residual contraction predicts reaching the
existing tolerance within a hard total cap of four PCG steps. A PCG result is
admissible only when the existing maximum per-symbol relative KKT residual is
at most `1e-10`. Failure, nonfinite arithmetic, nonpositive curvature,
insufficient predicted contraction, cap exhaustion, or channel-objective
increase invokes the retained direct factorization and solve; that direct
factor becomes the next preconditioner. Every probe, acceptance, and fallback
is counted. No tolerance is relaxed.

prediction: Later channel blocks will often pass in at most four PCG steps,
reducing numerical-factorization count and warmed 50-update elapsed time while
preserving the hard-word trajectory on the registered anchor. The primary
speed gate requires at least 20% fewer numerical factorizations and paired
median elapsed time at most 95% of `DARIA-SPEED-02`. The candidate must not
allocate more bytes on average.

stage-1 numerical and speed gates:

1. Bounds-checked focused tests cover complex Hermitian PCG, convergence,
   direct fallback, counter integrity, KKT certification, and the unchanged
   bit/parity mechanism.
2. On the 50-update anchor, candidate and reference have identical hard-word
   history, terminal word, syndrome, known-coordinate validity, acceptance,
   termination, completed-update count, numerical status, bit state, local
   parity copies, and scaled duals. Every candidate channel block passes the
   frozen `1e-10` KKT and objective-nonincreasing gates. Continuous channel
   differences must be at most `1e-7` coordinatewise.
3. PCG is accepted in at least one channel block, no external decoder, BP, or
   min-sum call occurs, no poisoned state is returned, and direct fallbacks
   are fully counted.
4. Across 11 balanced warmed repetitions, numerical factorizations fall by at
   least 20%, candidate median elapsed time is at most 95% of the reference,
   and candidate mean Julia allocation does not exceed the reference.

stage-2 BER-retention gate: Only after Stage 1 passes, run authenticated
paired canaries at the registered 0 dB, 4 dB, 18 dB, and 30 dB cases, then a
fresh candidate evaluation over the retained 752-case
`n2048-p05-red1-h1` population. Require all payload, transmitted, replayed,
noise, received, and corrected identities to match the immutable baseline.
At every SNR, candidate aggregate payload-bit errors and strict-success count
must equal the retained DARIA values; zero numerical failures and zero
external-decoder calls are mandatory. Report candidate timing separately.
The existing BER and paper artifacts are immutable and must never be used as
candidate output directories.

claim boundary: Passing KKT and objective gates establishes a tolerance-
certified conditional channel solution, not bitwise equality to sparse
Cholesky. Until the full paired gate passes, do not say that BER is retained,
replace a DARIA curve, or promote the solver. A passed result is a numerical
algorithm speed result for the registered population and machine, not a new
receiver or a general complexity guarantee.

stop rule: Stop after the first failed focused, numerical, speed, canary, or
per-SNR BER gate. Preserve the diagnostic and retain `DARIA-SPEED-02`; do not
tune the PCG cap, prediction rule, tolerance, or preconditioner under this ID.

## Executed result — rejected at Stage 1

execution date: 2026-11-29

terminal state: `rejected`. The bounds-checked focused suite passed 85/85,
including exact reconciliation of every preconditioner application and matrix-
vector product. The registered 50-update anchor then completed both warm arms
with identical terminal word, hard-word history, bit state, parity copies,
scaled duals, numerical status, and channel state; the maximum coordinatewise
difference was zero and neither arm called an external decoder.

blocking result: All 49 eligible PCG probes were rejected by the frozen first-
step contraction rule. The candidate therefore accepted zero PCG channel
solves and performed 50 numerical factorizations, exactly the same number as
`DARIA-SPEED-02`. Its counters recorded 49 one-step probes, 49 prediction
rejections, 49 direct fallbacks, 49 preconditioner applications, and 98 matrix-
vector products. This independently fails the preregistered requirements that
at least one PCG solve be accepted and that factorization count fall by at
least 20%.

diagnostic boundary: The Stage-1 harness also stopped before paired timing
collection because an independent trace-iteration reconciliation check exposed
an aggregation defect in the validation harness. That defect does not change
the terminal decision: the authenticated candidate counters and per-update
records already prove a factorization ratio of `50/50 = 1.0` and zero accepted
PCG solves. The two warm-up elapsed times are not reported as a speed result.

downstream action: Per the frozen stop rule, no cap, contraction rule,
tolerance, or preconditioner was tuned; the authenticated canaries and 752-case
BER gate were not launched. Retain `DARIA-SPEED-02`. The existing retained BER
artifacts were not modified: `frames.csv` remains
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`
and its completion remains
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.

evidence:

- candidate source SHA-256:
  `67967be2a890eb4b3a2544d6df1b93fad9743c77098c9000be390aaeb6578674`;
- focused-test source SHA-256:
  `287fb3a54a2cb0036f2564106b98254547c5e65f36bce279a5f0388c642e0cde`;
- focused receipt SHA-256:
  `8a1a2015a7b4e6b1dcd4af28fc4de312e02ebb7b1629db1d37068656559e751b`;
- Stage-1 benchmark SHA-256:
  `06a7a99adef7c945b30a2804009dcfdf61e4d8a3bbe125b45e63a199cd0a045e`;
- Stage-1 completion SHA-256:
  `fd5fe6d28788adeebc2fd6344d3afc83e478ce754b4f94543d9eaae3d51f1d87`;
  and
- Stage-1 diagnostic SHA-256:
  `3b1b6000a75f73ca0dc822240c822119d8710f74b0dabf58a7ae53fa53d483cf`.

The candidate and harness changes remain uncommitted in their isolated dirty
worktrees. No commit, merge, push, paper edit, or BER-artifact overwrite was
performed.

