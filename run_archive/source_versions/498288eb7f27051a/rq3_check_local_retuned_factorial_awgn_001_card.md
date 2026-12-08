# Prospective equal-budget retuned check-local factorial AWGN ablation

Experiment ID: `RQ3-CHECK-LOCAL-RETUNED-FACTORIAL-AWGN-001`

Registration date: 10 November 2026

Status: **prospectively registered and activated by the user's 10 November
2026 approval of the ablation plan; conditional on a valid source freeze for
the strict factorial mechanism; no tuning or evaluation case had been opened
when this card was written**

The approval authorizes the deterministic tuning and evaluation protocol
below after its source-ready gates pass.  It does not authorize adapting the
grid or tie-break after seeing a score.  Any change to the factors, grid,
development cases, evaluation cases, objective, budget, or selector requires
a new experiment ID.

## Research objective branch and one question

This is the equal-budget companion to
`RQ3-CHECK-LOCAL-STRICT-FACTORIAL-AWGN-001`.  It does not replace or repair the
strict result.

The question is:

> After every `B x P x E` arm receives the same small deterministic schedule
> search, which 1.5 dB performance gaps remain, and which strict gaps were
> interactions with the retained `B1P1E1` schedule rather than robust
> consequences of the factor operation?

Classification: **exposed-population arm-specific parameter study following a
full-factorial ablation**.  Because each arm may select a different schedule,
its between-arm contrasts are descriptive equal-opportunity comparisons, not
pure one-operation causal effects.

## Closest retained work and anti-duplication boundary

The closest retained population method is
`R3-TRAINED-PARITY-ADMM-AWGN-001`.  Its full `B1P1E1` schedule supplies the
center of this grid.  The closest new record is the strict companion card,
which holds that schedule fixed across all eight arms.  This card changes only
schedule scaling and uses separate development cases for selection.

The modular source-only record `RQ3-MODULAR-CHECK-LOCAL-AWGN-001` still does
not authorize a population under its own ID.  No BP, normalized-min-sum,
Bethe, scalar parity-product, or `J_C` result is retuned here.  No strict-tier
outcome may alter this grid or selector.

## Inherited graph, arm definitions, and source identity

The graph is the regular `(3,6)`, `n=10200`, `k=5100`, 30,600-edge graph with
seed `169616412` and SHA-256
`94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d`.
The known-unit-gain binary-equivalent QPSK AWGN channel, bit-zero-positive LLR
convention, clipping, all-zero valid transmitted word, and hard-decision rule
are identical to the strict card.

The eight arms and their operations are inherited byte-for-byte:

- `B=1` uses `alpha=0.8`; `B=0` uses `alpha=0` and changes no other objective
  term;
- `P=1` carries one replica and one multiplier per Tanner-graph edge;
  `P=0` reconstructs an `E`-specific local replica and zero multipliers at the
  start of every update and discards the calculated edge state before the
  next update; and
- `E=1` uses exact `Pi_P(q)`, while `E=0` uses the finite squared-distance
  proximal map

  ```math
  T_0(q,\rho)=\frac{\rho q+2\mu\Pi_{\mathcal P_c}(q)}{\rho+2\mu},
  \qquad \mu=48.
  ```

The finite arm still invokes exact projection inside this formula but does
not require its replica to lie in the parity polytope.  `P=0` removes
persistence, not the fresh check-local calculation.  `B=0` makes the stated
arm problem convex, but finite-depth output is not asserted globally optimal.

The center schedule is the retained 100-update file:

| Frozen object | SHA-256 |
|---|---|
| schedule file | `8b18d95d1161cf3da6892801b9e5f1da7747cfd40034dba7cf24b6fb2ecc8e8f` |
| schedule scientific content | `f072904165f227e1993459de7dbe9d1e8cbca4c744f75416ce3ffc69efbd48db` |

Before tuning, the complete implementation and all eight center-grid cells
must have the same source hashes and pass the same baseline-identity,
factor-isolation, oracle, firewall, and deterministic-replay gates as the
strict card.  A strict scientific outcome is not a prerequisite, but a valid
common source freeze is.

## Locked development and evaluation populations

Only physical `Es/N0=1.5 dB` is used in this card.

| Stage | Frames | Cases per arm | Purpose |
|---|---:|---:|---|
| deterministic tuning | `201:224` | 24 | select one schedule triple per arm |
| locked evaluation | `1:200` | 200 | compare the eight frozen selections |

Every case uses noise seed `20261012 + frame`.  The 24 development frames are
disjoint from the 200 evaluation frames.  Before any tuning score is opened,
the graph, received samples, clipped LLRs, and per-case hashes for both sets
must be sealed.  Evaluation frames `1:200` are exposed retained development
cases, not untouched confirmation.  Development frames `201:224` become
tuning data and may never be included in evaluation counts.

The parity-check matrix, transmitted word, noise realization, and LLR vector
are paired across all arms and candidates for a given frame.  There is no
case selection, replacement, SNR selection, or extension after scoring.

## Equal deterministic schedule grid

For center values `rho_t`, `gamma_t`, and `tau`, every arm evaluates exactly
the Cartesian product

```text
rho_scale   in {0.75, 1.00, 1.25}
gamma_scale in {0.85, 1.00, 1.15}
tau_scale   in {0.75, 1.00, 1.25}
```

with

```math
\rho_t'=s_\rho\rho_t,\qquad
\gamma_t'=s_\gamma\gamma_t,\qquad
\tau'=s_\tau\tau.
```

This gives 27 candidates per arm and 216 candidates total.  Every candidate
uses exactly 100 updates, the same update order, its arm's fixed objective and
factor operations, no early stop, no restart, and no fallback.  Positivity of
every scaled `rho_t` and `tau`, `0<gamma_t'<2`, and every bit-update
denominator are checked before a development case opens.  An invalid grid
member fails the source-ready gate; it is not silently dropped.

Each candidate runs all 24 development frames in primary and replay passes.
After candidate outputs are committed, a separate scorer supplies truth and
computes exact transmitted-word recovery and information-bit errors.  For
each arm, choose the candidate by this fixed ordered key:

1. largest number of exact transmitted-word recoveries out of 24;
2. smallest total information-bit-error count over `24*5100` bits;
3. smallest total distance to the center
   `|s_rho-1|+|s_gamma-1|+|s_tau-1|`;
4. lexicographically smallest tuple
   `(|s_rho-1|,|s_gamma-1|,|s_tau-1|,s_rho,s_gamma,s_tau)`.

The selected triple and its complete ordered score key are written to a
hash-bound frozen-parameter file before any evaluation output is opened.  No
strict-tier result, syndrome statistic, BER plot, runtime, or evaluation case
may influence selection.

## Counterfactual predictions frozen before tuning

1. Arm-specific scaling will improve or preserve the 1.5 dB development score
   of at least one arm relative to its center schedule.
2. Some strict gaps may shrink because the retained schedule was learned for
   `B1P1E1`.
3. Persistence and exact local feasibility are expected to retain a positive
   association with evaluation recovery after equal search, but neither the
   sign nor magnitude of any retuned contrast is a registered pass condition.
4. No selected triple, recovery count, BER, or effect magnitude is predicted.

These are prospective predictions, not evidence.

## Evaluation, inference firewall, and wall rule

The eight frozen selected schedules are each evaluated on all frames `1:200`
at 1.5 dB, in primary and replay passes.  Inference reads only graph, clipped
LLRs, arm constants, and its frozen schedule.  It cannot read the transmitted
word, information-bit labels, tuning scores, BP or normalized-min-sum state,
retained outcome labels, or another arm's selected schedule.

Every evaluation case performs exactly 100 updates.  The hard-decision
estimate is bit one iff `b_i>0.5`; an exact tie is read as bit zero and counted
separately.  Syndrome testing and truth scoring occur after the terminal soft
output and cannot change its trace.

The complete tuning-plus-evaluation campaign has a 7,200-second monotonic wall
limit on one Julia thread, with BLAS and OpenMP also limited to one thread.
The limit includes input verification, tuning primary/replay, scoring and
selection, parameter freeze, evaluation primary/replay, and result writing.
It excludes later figure rendering.  A wall stop retains the partial packet
but authorizes no retuned comparison claim.

## Correctness, replay, and freeze gates

Before a development case opens:

1. bind this card, source, tests, exact graph, center schedule, grid, input
   tables, environment, and launch command in a source manifest;
2. pass the strict card's baseline identity, `alpha=0` oracle, persistence
   reset oracle, finite-prox oracle, eight-arm isolation, and inference
   firewall gates;
3. verify the selector on synthetic tied-score tables, including every
   tie-break level;
4. verify that changing evaluation truth or any unavailable evaluation field
   cannot change tuning candidate traces or the selected triple;
5. verify exact primary/replay equality for representative candidates in all
   eight arms; and
6. prove by manifest and test that development and evaluation frame keys are
   disjoint.

During the campaign, every tuning candidate and every evaluation case must
have exact primary/replay equality on soft state, replica, multiplier,
hard-decision, trace, residual, and branch/counter fields.  Timing,
allocations, and peak memory are measured separately and are not replay
identity fields.  A mismatch, nonfinite state, truth leak, missing candidate,
missing case, invalid schedule, changed selector, or hash mismatch fails
closed.

## Registered evidence and analysis

Tuning outputs are:

- `tuning/candidates.csv`, one row per arm, grid triple, and development
  frame after scoring;
- `tuning/aggregate.csv`, with exact recovery and total information errors for
  every candidate;
- `tuning/frozen_parameters.toml`, containing one selected triple and complete
  score key per arm; and
- `tuning/manifest.toml` and `tuning/completion.toml`.

Evaluation candidate-only and scorer fields match the strict card.  The
durable evaluation outputs are `retuned/frames.csv`,
`retuned/aggregate.csv`, `retuned/effects.csv`, `retuned/timing.csv`,
`retuned/manifest.toml`, and `retuned/completion.toml`.

At 1.5 dB, report for every arm:

- summed information-bit errors and BER over `200*5100` information bits;
- coded-bit errors and coded BER;
- exact transmitted-word recovery out of 200;
- parity-valid, wrong-valid, and parity-invalid counts;
- tie cases, fractionality, normalized consensus residual, and normalized
  shared-bit parity distance; and
- the selected schedule scales and warmed engineering timing.

Use the same factorial coding, per-frame contrast formula, 10,000 joint paired
frame bootstraps, seed `2026111001`, and percentile 95% interval convention as
the strict card.  Because different arm schedules were selected using truth,
label these retuned contrasts **arm-optimized descriptive contrasts**, not
isolated causal effects.

The strict-versus-retuned slide must show both tiers separately.  It may say a
strict gap is schedule-sensitive if the registered retuned comparison shrinks
it, but it may not overwrite the strict estimate or attribute a retuned
difference solely to `B`, `P`, or `E`.

## Continue, prune, and claim rules

All 27 candidates must complete for all eight arms before selection.  No
candidate or arm may be pruned from early development performance.  After the
parameter freeze, all 200 evaluation frames must complete in all eight arms.
There is no second grid, local refinement, extra depth, SNR adjustment,
case-specific schedule, or post-evaluation reselection under this ID.

A completed result applies only to this graph, 1.5 dB population, 27-point
grid, 100-update budget, selector, and factor implementations.  It cannot show
that an absent property is universally unnecessary, establish an AWGN
threshold, constitute untouched confirmation, or turn a finite arm into exact
parity enforcement.  It answers only whether the strict 1.5 dB conclusions
survive this declared equal-budget schedule search.
