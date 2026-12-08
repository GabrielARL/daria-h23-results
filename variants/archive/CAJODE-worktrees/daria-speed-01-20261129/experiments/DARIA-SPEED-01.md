# Experiment card: DARIA-SPEED-01

attempt ID: `DARIA-SPEED-01`

approval: Approved by Gabriel on 2026-11-29 as an explicit composition test.

classification: Implementation-only composition of the retained S4 exact
parity-polytope projector and S5 sparse bit-Hessian refill on top of DARIA
SPEED-S2. This is the same Route-3 receiver, objective, feasible set, block
order, stopping policy, and update budget. It is not the aggressive schedule
tested separately by `DARIA-SCHEDULE-01`.

mechanism fingerprint: Shared relaxed bit probabilities, one check-local copy
and scaled dual per Tanner-graph edge, exact Euclidean projection onto each
even-parity polytope, pseudo-Huber expected-residual fit, coupled five-symbol
channel solve with the temporal prior, persistent parity state, and the frozen
`b -> C -> (z, phi)` update order. CRC is used only for post-update acceptance.
No BP, min-sum, or external decoder is permitted.

protocol fingerprint: Start from CAJODE commit
`dd474aa88f500ece98c0092eb171a8e06134fbec`. Compare SPEED-S2 with the composed
implementation in one Julia 1.12.6 process using one Julia, BLAS, FFTW, and OMP
thread. Reconstruct identical registered cases, reuse the same plan, initial
`C`, initial `b`, configuration, tolerance, acceptance predicate, and update
budget, and compare the full result tree at zero tolerance. Time only after
warm-up and exactness checks.

closest retained attempts:

- `R3-PARITY-ADMM-TEMPORAL-SPEED-S4-001`, an exact active-set implementation
  of the existing parity-polytope projection; and
- `R3-PARITY-ADMM-TEMPORAL-SPEED-S5-001`, an exact sparse bit-Hessian numeric
  refill that preserves SPEED-S2 contribution order.

only causal difference: Compose those two storage/arithmetic-preserving
implementations. S4 owns check-local projection scratch; S5 owns the bit-block
sparse numeric refill. Their state does not overlap. Any topology, projection,
or exactness mismatch fails closed.

prediction: Preserve every tested scientific result bit for bit while reducing
elapsed time or Julia allocation traffic relative to SPEED-S2. Because both
individual optimizations missed their original whole-receiver promotion gates,
no minimum combined speedup is claimed in advance.

correctness gates:

1. S4 projector tests and S5 sparse-refill tests pass independently under
   bounds checking.
2. At 1, 10, and 50 updates, terminal word, syndrome, fixed-coordinate
   validity, acceptance, stopping reason, hard-word history, full `C`, `b`,
   `x`, check-local copies, scaled duals, common trace fields, and numerical
   status are bitwise identical to SPEED-S2.
3. Registered measured controls include the 18 dB accepted anchor, a 0 dB
   budget-exhausting control, and a 30 dB early-accepting control.
4. Channel-cache counts remain one pattern build and symbolic analysis plus
   one numeric channel solve per completed frozen update. External decoder,
   BP, and min-sum call counts remain zero.
5. No reduced precision, `@fastmath`, tolerance change, schedule change,
   changed penalty, approximate projection, or outcome-dependent fallback is
   allowed.

BER retention rule: Bitwise trajectory and terminal-word equality on a paired
case proves its BER result is retained. Existing paper and campaign artifacts
are immutable and are never used as an output directory. The composition may
be used in a new BER run only after all exactness gates pass.

stop rule: On any mismatch, preserve the reproducer and do not benchmark,
promote, or run BER. If exactness passes but resources do not improve, retain
the composition as a diagnostic without changing the DARIA default.

## Executed result

The composition passed all exactness gates. The S4 projector suite passed
31,999 of 31,999 checks, the S5 sparse-refill suite passed 187 of 187 checks,
and the combined run passed all 32,186 checks. Measured replay against frozen
SPEED-S2 at 1, 10, and 50 updates was bit-for-bit identical in the decoded
word, syndrome, acceptance, full `C`, `b`, and `x` state, check-local copies,
scaled duals, counters, hard-word history, and trace; the maximum absolute
numeric difference was zero. No cache poisoning, fallback, BP, min-sum, or
external-decoder call occurred.

For the 18 dB `n2048-p05` frame-1 timing control with early stopping disabled,
the median of 11 timed repetitions was:

| updates | SPEED-S2 | composed S4+S5 | elapsed change | allocation change |
|---:|---:|---:|---:|---:|
| 1 | 0.130252 s | 0.133112 s | 2.20% slower | 9.04% more |
| 10 | 0.551299 s | 0.501617 s | 9.01% faster | 11.67% less |
| 50 | 2.580425 s | 2.105734 s | 18.40% faster | 22.36% less |

Because this is an exact implementation-only composition, every paired case
for which the replay equality holds retains its BER result by construction.
The implementation is preserved in
`src/current_routemap/joint_cbz_temporal_speed_s5.jl`; no existing paper or
campaign BER artifact was rewritten.

Durable summary receipts are under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-speed-01/composite-001`.
Their SHA-256 values are:

- `evidence.json`: `99b325b050963da0c51d249598cee725b001c1a95293bf0be35d66a350359a19`;
- `completion.json`: `08ec4cc72af4913d3aedf3ae966156f7146c809092799fb2ce8537fa77c4f015`.

