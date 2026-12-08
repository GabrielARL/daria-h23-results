# Experiment card: DARIA-OBJECTIVE-CARRY-01

attempt ID: `DARIA-OBJECTIVE-CARRY-01`

approval: Requested by Gabriel on 2026-11-29 as an algorithm-level DARIA
speed optimization that must retain the existing BER result. This is a new
attempt after the terminal rejection of `DARIA-TERMINAL-C-ELISION-01`.

classification: Route-3 exact implementation experiment for the unchanged
DARIA objective, feasible set, `[b -> C -> (z, phi)]` update order, direct
channel solver, parity-polytope consensus, tolerances, acceptance predicate,
and stopping rule. It is not a new receiver, objective, schedule, solver,
approximation, or reader-visible name.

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
`dd474aa88f500ece98c0092eb171a8e06134fbec`. Run Julia 1.12.6 with one Julia,
BLAS, FFTW, OMP, and OpenBLAS thread. Measured inputs and the authenticated
752-case comparison population are registered by paper-fill plan
`b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d`.

closest retained attempts:

- `DARIA-SPEED-02`, the exact heap-workspace and direct-solver baseline;
- rejected `DARIA-SCHEDULE-01`, which changed channel-refresh cadence;
- rejected `DARIA-CHANNEL-PCG-01`, which changed the channel linear solver;
  and
- rejected `DARIA-TERMINAL-C-ELISION-01`, which applied to only accepted
  terminal updates and failed its elapsed-time gate.

anti-duplicate audit: Searches of the route ledger, all CAJODE worktrees,
candidate sources, tests, and retained runs found no DARIA implementation that
carries the completed update's objective scalar into the next bit block.
Cadence tuning, PCG tuning, terminal-channel-only elision, S4+S5 composition,
and heap-buffer reuse are rejected or already retained attempts and are not
reopened here.

blocking observation: At the end of every successful update, SPEED-02
computes and records `after_update`. Before the next bit update, no receiver
state changes: hard-word construction, syndrome checking, fixed-coordinate
checking, and history recording are read-only. The next bit block nevertheless
recomputes the full objective as `before_b`. Across all 752 retained traces,
all 26,626 adjacent-update pairs satisfy bitwise
`after_update[k] == before_b[k+1]`; no mismatch was found.

only causal difference: Inside one `solve` call, carry only the scalar
`after_update` from a completed update and use it as the next bit block's
`before_b`. The first update, standalone `step!` calls, new solves/caches,
and callback-invalidated transitions use the unchanged full evaluation.
Failed updates never produce a carry; an attempt that receives a valid carry
may still consume it before failing later in that attempt. Invalidate the
carry whenever the opaque `accept_word` callback is invoked and execution
continues, because a closure could mutate captured problem or cache state. Do
not carry robust weights, observation energies, surrogate values, terms, or
buffers. Continue to compute every end-of-update objective and every returned
diagnostic.

dependency and exactness boundary: `before_b` is used only by the retained
bit-objective nonincrease check and trace. Reusing the bitwise-identical scalar
therefore preserves that branch and value. All weights, both surrogate
evaluations, bit arithmetic, channel assembly/factorization/solve, consensus,
acceptance, and stopping execute in the retained order. The candidate must be
bitwise identical to SPEED-02 in the complete scientific state and all common
trace values; only evaluation-work counters may differ.

prediction: The retained population has 27,378 completed updates and 26,626
adjacent pairs. Forty-four pairs follow an acceptance-callback invocation and
must recompute. The candidate should therefore record exactly 26,582 carries
and 796 start-of-bit full objective evaluations, versus 27,378 currently.
Each carry removes one base-objective traversal, one robust-objective
traversal, one diagnostic-weight refill, one temporal-term evaluation, and
six mapped-symbol refills for this three-symbol configuration. It does not
remove any bit, channel, consensus, or end-of-update work.

stage-1 focused and paired gates:

1. Bounds-checked tests cover first-update, carried, callback-invalidated,
   callback-exception, failed-update, early-stop-disabled, and standalone
   `step!` behavior. A caller-visible callback followed by continuation must
   force the next bit block to recompute.
2. At 1, 10, and 50 updates, candidate and SPEED-02 must match bitwise in
   word, `C`, `b`, `x`, parity copies, scaled duals, hard-word history,
   numerical and termination results, and every common update-trace field,
   including `before_b`, both surrogate values, `after_update`, and
   `after_update_terms`. Carry counts must be 0, 9, and 49 on controls with no
   continuing callback.
3. On registered `n2048-p05`, Red-1, hydrophone-1, frame-1, 18 dB, both arms
   must complete the same 50 updates and the candidate must use exactly 49
   carries, reduce robust-objective evaluations from 200 to 151 and
   base/diagnostic/temporal evaluations from 300 to 251, retain all channel
   factorizations and consensus updates, and make zero external-decoder calls.
4. After warm-up, use 11 balanced paired repetitions on that anchor.
   Candidate median elapsed time must be at most 0.98 times the reference
   median, candidate mean Julia allocation must not exceed the reference, and
   every repetition must reproduce the exact registered state and trace.

stage-2 BER-retention gate: Only after Stage 1 passes, run authenticated paired
canaries at frame-1/0 dB, frame-1/18 dB, frame-15/16 dB, and frame-31/30 dB.
These respectively cover a 10-update budget exit, a 50-update budget exit, 12
false CRC calls with 11 continuing-callback invalidations and 38 carries, and
strict acceptance at update 19. Then run one fresh candidate evaluation over
all 752 retained
`n2048-p05-red1-h1` cases. Require all six physical-input hashes and, per
case, payload-bit errors, CRC, syndrome validity, fixed-coordinate validity,
receiver/strict acceptance, maximum/completed/attempted updates, numerical
status/reason, and termination reason to match exactly. Require exact
per-SNR payload-error and strict-success totals, zero numerical failures, zero
external-decoder calls, 27,378 updates, 26,582 carries, unchanged channel and
consensus counts, and bitwise equality of complete terminal state and common
trace fields on the four canaries.

claim boundary: Passing establishes an exact state- and trace-preserving
implementation speedup on the registered population and machine. It does not
establish a new receiver, objective, BER curve, convergence result, reduced
channel complexity, or benefit for arbitrary callbacks outside the guarded
carry policy.

retained-result boundary: Existing BER and paper artifacts are read-only. The
registered retained `frames.csv` SHA-256 is
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`;
its completion SHA-256 is
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.
Candidate output must use a fresh direct child of a separate attempt root.

stop rule: Stop after the first failed focused, exactness, counter, paired
speed, canary, identity, per-case, per-SNR, or population-count gate. Preserve
the diagnostic and retain `DARIA-SPEED-02`; do not add surrogate/buffer carry,
change the 0.98 speed threshold, or combine terminal-tail elision under this
ID.

terminal result (2026-11-29): **rejected at Stage 1**. Bounds-checked focused
tests passed 245/245, and the registered 50-update comparison passed every
exact-state, common-trace, counter, channel, consensus, and zero-decoder-call
gate. The candidate used the predicted 49 carries, reduced symbol refills from
2,247 to 1,953, and reduced the median time from 1.833556872 s to
1.752413942 s (ratio 0.955745616, a 4.43% reduction). It nevertheless
allocated more bytes in every one of the 11 measured pairs: mean allocation
increased from 528,443,374.5 to 528,446,977.5 bytes, or about 3,603 bytes per
solve (ratio 1.000006818). The frozen no-allocation-increase gate therefore
failed. The benchmark harness was hardened while this process was alive, so
the artifact is additionally ineligible as promotion evidence; this does not
alter the rejection because all 11 candidate allocation samples exceeded
their paired references.

No canary or 752-case candidate replay was run. The retained BER artifacts
remain byte-for-byte unchanged. Candidate source SHA-256 is
`da2223ebc7776c6e7b3764f2b20885986daadbc964a7f636538294b03997adcc`;
focused-test receipt SHA-256 is
`e72360ebf1e34c4bad0cec3a44b526da6c1d5135b3b0b8024748394fdd739bdb`;
the rejected Stage-1 completion SHA-256 is
`3d4ceec4305b4c2e54d8a30403557b345d5205c646cd66fa729a93bc508c73eb`.
