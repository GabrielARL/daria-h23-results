# Experiment card: DARIA-OBJECTIVE-CARRY-02

attempt ID: `DARIA-OBJECTIVE-CARRY-02`

approval: Requested by Gabriel on 2026-11-29 as an algorithm-level DARIA
speed optimization that must retain the existing BER result, after asking for
Julia stack-versus-heap and algorithm-level speed work. This is a new
implementation-repair attempt after `DARIA-OBJECTIVE-CARRY-01` was rejected
at its no-allocation-increase gate.

classification: Route-3 exact implementation experiment for the unchanged
DARIA objective, feasible set, `[b -> C -> (z, phi)]` update order, direct
channel solver, parity-polytope consensus, tolerances, acceptance predicate,
and stopping rule. It is not a new receiver, objective, schedule, solver,
approximation, BER curve, or reader-visible name.

mechanism fingerprint: Shared relaxed bit probabilities, one exact even-
parity-polytope copy and one persistent scaled dual per Tanner-graph edge,
pseudo-Huber expected-residual fit, full banded channel state, frequency and
pilot regularization, adjacent-symbol temporal prior, binary-valuedness term,
and ADMM consensus. Initialization, precision, robust-weight refreshes,
channel factorizations, consensus projections, update ceilings, and strict
syndrome/fixed-coordinate/CRC acceptance are inherited from
`DARIA-SPEED-02`.

protocol fingerprint: Use the isolated uncommitted
`codex/daria-speed-01-20261129` worktree at base
`dd474aa88f500ece98c0092eb171a8e06134fbec`, and the isolated harness
worktree at base `4e259ef976861e923352660d055139db12f08963`. Run Julia
1.12.6 with one Julia, BLAS, FFTW, OMP, and OpenBLAS thread. Measured inputs
and the authenticated 752-case comparison population are registered by
paper-fill plan
`b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d`.

closest retained and rejected attempts:

- retained `DARIA-SPEED-02`, the exact heap-workspace and direct-solver
  baseline;
- rejected `DARIA-OBJECTIVE-CARRY-01`, whose scalar carry was exact and
  4.43% faster on the registered 50-update anchor but whose candidate-only
  accounting added about 3,603 bytes per solve;
- rejected `DARIA-SCHEDULE-01`, which changed channel-refresh cadence;
- rejected `DARIA-CHANNEL-PCG-01`, which changed the channel solver; and
- rejected `DARIA-TERMINAL-C-ELISION-01`, which changed the accepted terminal
  tail and failed its elapsed-time gate.

anti-duplicate audit: Searches of the route ledger, CAJODE refs and
worktrees, candidate sources, tests, harnesses, and retained runs found only
the rejected `DARIA-OBJECTIVE-CARRY-01` implementation. The route ledger
explicitly requires a new ID for an allocation-neutral repair that removes
candidate-only heap accounting instead of weakening the gate. No second
allocation-neutral carry implementation exists.

blocking observation: At the end of every successful update, SPEED-02
computes and records `after_update`; absent a continuing opaque acceptance
callback, no receiver state changes before the next bit block recomputes the
bitwise-identical `before_b`. The rejected `-01` implementation correctly
removed that traversal and passed exactness, but it introduced a wrapper
cache, an 88-byte mutable counter payload, enlarged trace/result objects, and
candidate-only carry-record extraction. Allocation profiling attributes the
failed approximately 3.6 kB delta to that observability scaffolding, not to
the scalar carry.

only causal difference from retained SPEED-02: Inside one `solve`, retain the
same callback-safe scalar `after_update` carry tested by `-01`, but store its
state only in solve-local isbits values: one `Bool` and one `Float64`. Use
`S6.SolveCache` and `S6.EvaluationCache` directly. Do not create a wrapper
cache, mutable carry counters, `carry_record`, closure-captured carry state,
or candidate-only result/trace fields. Return exactly the SPEED-02 result,
top-level trace, and per-update schemas. Derive validation evidence after the
timed solve from the existing SPEED-02 evaluation counters and common trace.

exact-order and callback boundary: Public standalone `step!` remains the
unmodified SPEED-02 operation. A no-carry solve iteration calls the unmodified
SPEED-02 step. A carried iteration preserves SPEED-02's order inside the bit
block: evaluation-cache validation, bit-workspace refill, supplied
`before_b`, first surrogate evaluation, bit arithmetic, second surrogate,
and `after_b`. Failed updates never seed a carry. Every invocation of the
opaque `accept_word` callback invalidates the carry if execution continues,
including accepted callbacks with early stopping disabled. Callback
exceptions and terminal callbacks cannot seed another attempt. No weights,
surrogates, terms, arrays, or mutable buffers are carried.

one active hypothesis: Removing heap-owned carry observability while retaining
the scalar shortcut will preserve `-01`'s exact trajectory and approximately
0.9557 timing ratio, but reduce candidate mean allocation to no more than
SPEED-02. No other optimization may be combined under this ID.

external carry proof: For a successful solve with `U` completed updates and
candidate evaluation record `E`, infer the carry count independently as

`C = 4U - E.robust_objective_evaluations`

and require the same value from
`6U - E.base_objective_evaluations`,
`6U - E.diagnostic_weight_refills`, and
`6U - E.temporal_evaluations`. With `M` local symbol blocks and `S` solve
invocations, require
`E.symbol_refills = M * (15U - S - 2C)`. Independently reconstruct `C` from
the common hard-word history by counting callback-free transitions that run a
next attempt. For nonexception failed attempts, also use attempt/channel/
consensus counts so a carry consumed before failure remains visible. Carry
evidence must be extracted symmetrically outside the timed region.

structural focused gates:

1. `Candidate.SolveCache === S6.SolveCache`; no candidate carry counter type,
   cache wrapper, or carry-record API exists.
2. Matched candidate and SPEED-02 solves have exactly equal result, top-level
   trace, and per-update key sets and types, plus equal retained
   `Base.summarysize` for result and cache.
3. At 1, 10, and 50 updates, candidate and SPEED-02 match bitwise in word,
   `C`, `b`, `x`, every parity-state field, hard-word history, numerical and
   termination results, all trace fields, cache counters, and workspace
   counters. Inferred carry counts are 0, 9, and 49 on syndrome-invalid
   controls.
4. Bounds-checked tests cover false callbacks, accepted callbacks with early
   stopping disabled, early accepted stopping, callback exception, mutation
   by an opaque callback, a failed second attempt after consuming a carry,
   and standalone `step!`. Every continuing callback must force the next
   bit-start objective to be recomputed.
5. A warmed synthetic callback-every-update control, on which neither arm can
   carry, must allocate no more bytes in the candidate solve than SPEED-02.
   This isolates the allocation cost of candidate scaffolding before any Red
   measurement.

stage-1 registered gate: On `n2048-p05`, Red-1, hydrophone-1, frame-1,
18 dB, both arms must complete the same 50 updates; the candidate must infer
exactly 49 carries, reduce robust-objective evaluations from 200 to 151,
base/diagnostic/temporal evaluations from 300 to 251, and symbol refills from
2,247 to 1,953; retain all 50 channel factorizations and consensus updates;
and make zero external-decoder calls. Require complete state and trace
equality, not merely common-field equality. After warm-up, use 11 balanced
paired repetitions. Candidate median elapsed time must be at most 0.98 times
the reference median and candidate mean Julia allocation must not exceed the
reference. Any source-lock drift invalidates the run independently of these
numeric gates.

stage-2 BER-retention gate: Only after Stage 1 passes, run authenticated paired
canaries at frame-1/0 dB, frame-1/18 dB, frame-15/16 dB, and frame-31/30 dB.
Their maximum/completed-update and inferred-carry targets are respectively
10/10/9, 50/50/49, 50/50/38 with 12 callbacks and 11 continuing
invalidations, and 50/19/18 with terminal strict acceptance. Then run one
fresh candidate evaluation over all 752 retained `n2048-p05-red1-h1` cases.
Require all six physical-input hashes and, per case, payload-bit errors, CRC,
syndrome validity, fixed-coordinate validity, receiver/strict acceptance,
maximum/completed/attempted updates, numerical status/reason, and termination
reason to match exactly. Require exact per-SNR payload-error and strict-
success totals, zero numerical failures, zero external-decoder calls, 27,378
updates, 26,582 externally inferred carries, unchanged channel and consensus
counts, and bitwise equality of complete terminal state and trace on all four
canaries.

dependency-lock boundary: Commit identity alone is insufficient because the
candidate tree contains modified and untracked numerical sources. Before any
focused receipt or measured process, create a sorted path-and-SHA-256 lock and
verify it before module loading and again after process exit. The lock must
cover:

- this card, the `-02` candidate, its focused test, benchmark, bridge, curve,
  and every recursively included harness source;
- the full CAJODE numerical closure: temporal SPEED-S1, S2, S5, S6,
  receiver, temporal ADMM, robust ADMM, coordinate ADMM, and
  `joint_parity_admm.jl`;
- harness `Project.toml` and `Manifest.toml`;
- every source and project file in each path dependency resolved by that
  manifest, including the clean locked `Project.toml` plus `src` package
  closure in the JadeJcade worktree at
  `57599f73ead8fa6d968ca1525d2866eb3fca5eea` and the clean JadeCore tree at
  `590347bb8fb09af2e8b4f8bd5d7322a411853a1e`; and
- the experiment plan, retained baseline completion/frames, configuration,
  and runtime reconstruction sources used by the registered case builder.

The current nine-file CAJODE numerical closure digest is
`b9775e1d11e5d6e64f1fe69f1d195d3026a4ee86c1ac696e0d6a21c75fa87192`.
The harness Project/Manifest hashes are respectively
`885c89d099f03b8ac8316b66fb2da690b61ac6a84e614c9d5142947ecdaa99b3`
and
`adcc9fbc4181bd957bf9159adb2065e3cbdd180ea0bde2a4e9880b4b61e0838c`.
An edit to any locked file while a test or measured process is alive
invalidates that stage; it may not be repaired by recording only the final
on-disk hash.

pre-measurement provenance clarification (2026-11-29): Before any `-02`
focused receipt or Red measurement, the resolved JadeJcade checkout was found
to contain 35 untracked files under `experiments/current_routemap`. They are
outside the manifest-loaded package boundary and are neither loaded nor used
by this attempt. The checkout is therefore not claimed clean as a whole; the
lock authenticates its clean tracked `Project.toml` and complete `src` tree,
and the benchmark fail-closes the actually loaded JadeJcade package path to
that locked closure. This clarification changes no hypothesis, algorithm,
input, threshold, or comparison population.

claim boundary: Passing establishes an allocation-neutral, exact state- and
trace-preserving implementation speedup on the registered population and
machine. It does not establish a new receiver, objective, BER curve,
convergence result, reduced channel complexity, or benefit for arbitrary
callbacks outside the guarded carry policy.

retained-result boundary: Existing BER and paper artifacts are read-only. The
registered retained `frames.csv` SHA-256 is
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`;
its completion SHA-256 is
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.
Candidate output must use a fresh direct child of a separate `-02` attempt
root.

stop rule: Stop after the first failed dependency-lock, focused, schema,
exactness, counter, paired speed, allocation, canary, identity, per-case,
per-SNR, or population-count gate. Preserve the diagnostic and retain
`DARIA-SPEED-02`; do not weaken a threshold, add returned carry diagnostics,
or combine another optimization under this ID.
