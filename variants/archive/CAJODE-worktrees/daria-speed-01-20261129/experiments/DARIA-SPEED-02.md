# Experiment card: DARIA-SPEED-02

attempt ID: `DARIA-SPEED-02`

approval: Requested by Gabriel on 2026-11-29 as a Julia allocation
optimization on top of the retained `DARIA-SPEED-01` composition.

classification: Implementation-only allocation-lifetime change. This attempt
keeps the Route-3 receiver, objective, feasible set, `b -> C -> (z, phi)` block
order, stopping policy, update budget, trace schema, and returned hard-word
history unchanged. It does not revive the rejected `DARIA-SCHEDULE-01`
cadence.

mechanism fingerprint: Shared relaxed bit probabilities, one check-local copy
and scaled dual per Tanner-graph edge, exact Euclidean projection onto each
even-parity polytope, pseudo-Huber expected-residual fit, coupled five-symbol
channel solve with the temporal prior, persistent parity state, and one channel
update per completed ADMM update. CRC remains a post-update acceptance test.
No BP, min-sum, or external decoder is permitted.

protocol fingerprint: Use the uncommitted `DARIA-SPEED-01` composite in the
isolated `codex/daria-speed-01-20261129` worktree as the reference. Run Julia
1.12.6 with one Julia, BLAS, FFTW, and OMP thread. Reconstruct one registered
`n2048-p05`, Red-1, hydrophone-1, frame-1, 18 dB case and use identical plans,
initial states, configuration, tolerance, acceptance predicate, and update
budgets. Warm both arms before measuring. Compare the complete scientific
state and common trace at zero tolerance at 1, 10, and 50 updates.

closest retained attempts:

- `DARIA-SPEED-01`, the exact S4+S5 composition retained by this attempt;
- `R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002`, which caches the coupled-channel
  sparse pattern and symbolic analysis; and
- `R3-PHYSICAL-GAUSSIAN-SP-SPEED-002`, whose relevant implementation lesson
  is to retain large solve-local workspaces on the heap and refill them.

blocking observation: A warmed 50-update `DARIA-SPEED-01` solve allocates
`892599152` Julia bytes on the registered control. Allocation sampling assigns
the largest avoidable traffic to repeated objective/robust-weight evaluation
and mapped-symbol construction. Dynamic arrays, sparse matrices, and CHOLMOD
factors are necessarily heap or C-heap objects; attempting to force these
runtime-sized objects onto the stack is not an admissible mechanism.

only causal difference: Extend the solve-local cache with reusable heap
buffers for observation energies, robust weights, active-row topology, mapped
symbols, and temporal-pair topology; refill those buffers in place. A channel
mapped-symbol buffer may also be retained if it reproduces the frozen refill
operation exactly. Small nonescaping scalar and isbits temporaries remain for
Julia's compiler to scalar-replace. Loop order, reduction order, sparse
contribution order, factorization, precision, and returned records must not
change.

prediction: The candidate will remain bitwise identical and reduce warmed
50-update Julia allocation by at least 10% relative to `892599152` bytes. Its
paired median elapsed time must not regress by more than 5%. A smaller
allocation reduction is retained only as diagnostic evidence, not promoted as
the allocation optimization.

correctness gates:

1. Focused cache tests pass with bounds checking and demonstrate that buffers
   are reused rather than reallocated.
2. At 1, 10, and 50 updates, terminal word, syndrome, fixed-coordinate
   validity, acceptance, stopping reason, hard-word history, full `C`, `b`,
   `x`, check-local copies, scaled duals, common trace fields, numerical
   status, and common counters are bitwise identical to `DARIA-SPEED-01`.
3. Maximum absolute numeric difference is zero. No cache poisoning, fallback,
   BP, min-sum, or external-decoder call is allowed.
4. The measured 50-update candidate allocates at most 90% of the warmed
   `DARIA-SPEED-01` bytes, and its paired median elapsed time is at most 105%
   of the reference.
5. No `@fastmath`, reduced precision, tolerance change, reordered reduction,
   alternate sparse solver, schedule change, omitted trace, or disabled
   hard-word history is allowed.

BER retention rule: Zero-tolerance trajectory and terminal-word equality on a
paired case retains that case's BER result exactly. Existing campaign and
paper BER files are immutable and are never output directories for this
attempt. A new BER campaign is unnecessary for an implementation-only
candidate that passes the full equality gate.

stop rule: On any exactness mismatch, preserve the reproducer and do not time,
promote, or run BER. If exactness passes but either resource gate fails,
preserve the candidate as diagnostic and keep `DARIA-SPEED-01` as the retained
implementation.

## Executed result

The candidate passed. Bounds-checked focused tests passed 24 of 24 checks:
13 cached-evaluation checks and 11 full two-update state, trace, and counter
comparisons against `DARIA-SPEED-01`. The registered measured replay at 1, 10,
and 50 updates was bitwise identical in the terminal word, syndrome,
acceptance and stopping fields, hard-word history, complete `C`, `b`, and `x`
state, check-local copies, scaled duals, common trace, and common cache
counters. Maximum absolute numeric difference was zero.

With 11 paired repetitions after warm-up, early stopping disabled, the
measured results were:

| updates | SPEED-01 median | SPEED-02 median | elapsed change | SPEED-01 mean allocation | SPEED-02 mean allocation | allocation change |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 0.129497 s | 0.127281 s | 1.71% less | 145.456 MB | 139.576 MB | 4.04% less |
| 10 | 0.455746 s | 0.423536 s | 7.07% less | 282.687 MB | 211.000 MB | 25.36% less |
| 50 | 1.965752 s | 1.785785 s | 9.16% less | 892.606 MB | 528.438 MB | 40.80% less |

The 50-update allocation and elapsed-time promotion gates both passed. The
implementation keeps runtime-sized state, sparse matrices, and factorization
objects on the heap and reuses them; it does not add StaticArrays, unsafe
CHOLMOD access, reduced precision, reordered reductions, or a changed solver.

The retained BER artifacts were not used as output directories and remain
unchanged. The retained 752-row `frames.csv` SHA-256 is
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`;
its completion SHA-256 is
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.
The exact state/trace replay establishes the BER-preserving implementation
equivalence for the measured path; no replacement BER curve was written.

Candidate source SHA-256 is
`75343b944a9bad45200767919cac348b4ab2cbca39a36a89534fe64dc8ef02d7`;
the focused test SHA-256 is
`72a7e7a113aa08decda2964a58ee5af485236dfba141bb8b77921c8fb539755a`;
the benchmark harness SHA-256 is
`5af5bdf6608689553b9078f6909337731dd8eec263e758efdbe25931ce6a42fb`.
