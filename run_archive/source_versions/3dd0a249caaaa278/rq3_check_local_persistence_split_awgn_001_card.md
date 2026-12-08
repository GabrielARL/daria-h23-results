# Prospective check-local persistence split on AWGN

Experiment ID: `RQ3-CHECK-LOCAL-PERSISTENCE-SPLIT-AWGN-001`

Registration date: 11 November 2026

Status: **prospectively registered and activated by the user's 11 November
2026 instruction to launch the experiment; no scientific case had been opened
when this card was written**

Prospective correction, still before source/input freeze or any scientific
case: the pre-run algebra gate proved that `Z1L0` is identically equal to
`Z0L0`.  The four-cell notation is retained to make that structural identity
explicit, but the duplicate cell is verified synthetically and aliased rather
than consuming a second population run.  No outcome motivated this change.

Prospective semantic clarification, also before the freeze: a reset replica
uses the same reset operation as the old `P=0` arm,
`z=Pi_P(S_c b)`.  It does not add the retained multiplier to that reset map.
The multiplier remains present in the bit update and in the ordinary
post-bit local and multiplier equations.  This makes the two carry switches
independent interventions; a multiplier-aware *refresh* would introduce a
second, unregistered timing operation and is outside this card.

This card freezes the question, mixed-arm semantics, population, schedule,
metrics, predictions, gates, and stopping rule before any outcome is opened.
Changing one of those items requires a new experiment ID.

## Research branch and one question

This is a Route-3 causal follow-up to
`RQ3-CHECK-LOCAL-STRICT-FACTORIAL-AWGN-001`.  It leaves every binary-attraction
and exact-parity operation at the retained `B=1,E=1` setting and splits that
factorial's bundled persistence factor into two operations:

- `Z`: carry each check-local replica `z_c` to the next update;
- `Lambda`: carry each check-local multiplier `lambda_c` to the next update.

The one question is:

> How much of the pre-2 dB recovery is supplied by multiplier memory alone,
> and how much additionally requires carrying the associated replica state,
> under the frozen 100-update schedule?

Classification: **paired, untouched-population, three-trajectory mechanism
ablation with one prospectively proved duplicate cell**.  It is confirmation
evidence for this graph, schedule, and new population, not a universal decoder
theorem.

## Closest retained work and anti-duplication boundary

The strict factorial is the closest retained result.  It bundled the two
operations:

- its `B1P0E1` arm reset both replicas and multipliers (`Z0,Lambda0`);
- its `B1P1E1` arm carried both (`Z1,Lambda1`).

Neither mixed cell (`Z1,Lambda0` or `Z0,Lambda1`) has a registered population.
The original and trained parity-polytope ADMM studies likewise carried both
arrays together.  This experiment therefore answers a new causal question;
it does not reopen schedule, penalty, depth, or objective tuning.

The pre-run update audit establishes that `Z1L0` is not a new trajectory.  If
`lambda` is reset, the local update gives

```math
z^{(t)}=\Pi_{\mathcal P}(S_cb^{(t)}).
```

The reset cell reconstructs exactly this value before its bit update, while
the carry cell retains exactly this value from the preceding local update.
They have the same initialization, so induction makes every subsequent
`b`, `z`, ephemeral `lambda`, and hard decision identical.  This identity is
an analytical result plus a required complete-trace test, not a measured
population outcome.

The two diagonal cells must reproduce their old operations exactly on identity
fixtures before a scientific case opens.  The frozen factorial sources remain
unchanged and serve as the implementation oracle.

## Mechanism and protocol fingerprints

Mechanism fingerprint:

```text
shared state b_i in [0,1]
check-local state z_c and lambda_c on every Tanner-graph edge
exact projection onto each degree-six even-parity polytope
binary-attraction coefficient alpha = 0.8
three distinct carry/reset trajectories; the fourth cell is an exact alias
```

Protocol fingerprint:

```text
(3,6) LDPC graph, n=10200, k=5100, 30600 edges
graph SHA-256 94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d
known-unit-gain QPSK AWGN
Es/N0 = 1.25 and 1.50 dB
frames 225:424, paired across all four cells
noise seed = 20261012 + frame
100 attempted updates, no early stop, no retuning
primary and deterministic scientific replay
```

Frames `1:200` were exposed by the prior factorial and frames `201:224` were
used for its tuning tier.  Frames `225:424` have not been used by either tier.
All received samples and clipped channel LLRs are generated and hash-sealed
before candidate decoding.  There is no case selection.

## Frozen forward operations

The initialization, channel term, binary-attraction term, exact local
projector, update order, and learned values of `rho_t`, `gamma_t`, and `tau`
are byte-for-byte those of the retained `B1P1E1` arm.  Write

```math
T(q)=\Pi_{\mathcal P_c}(q)
```

for exact projection onto check `c`'s even-parity polytope.  A retained update
uses

```math
\begin{aligned}
b_i^+&=\Pi_{[0,1]}\!\left(
\frac{\rho_t\sum_{e\in N(i)}z_e-\sum_{e\in N(i)}\lambda_e-L_i-0.8}
{\rho_t d_i-1.6}\right),\\
z_c^+&=T(S_cb^++\lambda_c/\rho_t),\\
\lambda_c^+&=\lambda_c+\gamma_t\rho_t(S_cb^+-z_c^+).
\end{aligned}
```

At the start of update `t`, the four cells supply the state used by the bit
update as follows:

| Cell | Replica supplied to the bit update | Multiplier supplied to the bit update | State carried after the update |
|---|---|---|---|
| `Z0L0` | reconstruct `z=T(S_cb)` | set `lambda=0` | neither |
| `Z1L0` | retained `z` | set `lambda=0` | `z^+` only; exactly aliases `Z0L0` |
| `Z0L1` | reconstruct `z=T(S_cb)` | retained `lambda` | `lambda^+` only |
| `Z1L1` | retained `z` | retained `lambda` | both |

The `Z0L1` multiplier still enters the shared-bit equation directly and the
ordinary post-bit map through `T(S_cb^++lambda/rho_t)`.  Only the reset
replica is rebuilt from the shared state alone, exactly as in the old reset
arm.  In `Z1L0`, the calculated multiplier is diagnostic only and is discarded
before the next update.

The multiplier-only mixed cell is an operational recurrence for causal
diagnosis.  This card does **not** claim that it is standard ADMM or that every
mixed update is the iteration of a separately fixed optimization problem.

## Blocking observation and frozen predictions

The prior strict factorial found 0/200 exact words for `B1P0E1` and 199/200
for `B1P1E1` at 1.5 dB, but it could not say whether replica memory,
multiplier memory, or their interaction caused that change.  At 1.25 dB the
full cell recovered 113/200, leaving more headroom for discrimination.

Predictions frozen before execution:

1. `Z0L0` and `Z1L1` pass bit-for-bit identity gates against old arms `101`
   and `111`, respectively; `Z1L0` equals `Z0L0` exactly.
2. At 1.25 dB, `Z0L1` retains at least half of the recovery increment from
   `Z0L0` to `Z1L1`.
3. At 1.5 dB, `Z0L1` recovers at least 100/200 words.
4. Carrying the associated replica state adds a positive increment over the
   multiplier-only recurrence at both SNRs, but that increment is smaller
   than the multiplier-only increment over `Z0L0`.

These are counterfactual mechanism predictions, not acceptance criteria.
They may be false without invalidating a correctly completed experiment.

## Candidate/scorer separation and fixed budget

The candidate may read only the graph, clipped channel LLRs, frozen schedule,
and cell constants.  It may not read the transmitted word, information-bit
positions, BP state, retained recovery labels, or any truth-derived score.

Each case performs exactly 100 updates.  There is no syndrome-dependent stop,
restart, fallback, case-specific tuning, or extra budget.  The hard decision
is bit one iff `b_i > 0.5`; exact ties are read as zero and counted.  The
candidate records the soft output, check-local arrays, hard word, syndrome,
diagnostics, and scientific hashes.  The complete candidate packet is
hash-committed before the scorer opens the transmitted word.

The primary wall limit is 3,600 seconds on one Julia thread, with BLAS and
OpenMP restricted to one thread.  Reaching the limit fails closed: retain the
partial artifacts and publish no complete split effect.

## Pre-run gates

No scientific case may open until all of the following pass and the card,
source, tests, schedule, environment, input table, and command are hash-bound.

1. **Endpoint and alias identity:** `Z0L0` equals old `101`, `Z1L1` equals old
   `111`, and `Z1L0` equals `Z0L0` for complete soft, replica, multiplier,
   hard, and scientific traces over multi-update fixtures.
2. **Mixed-state oracle:** a hand-auditable multi-update fixture proves that
   `Z1L0` carries only `z`, and that `Z0L1` carries only `lambda`; its reset
   replica equals `Pi_P(S_cb)`, while the retained multiplier changes the
   subsequent bit update and post-bit local map.
3. **Projection and box gates:** every local map matches the independent exact
   projector, all soft values remain finite and in `[0,1]`, and the hard-word
   syndrome is recomputed independently.
4. **Input identity:** all four cells read identical per-case received and LLR
   hashes, and those hashes match the prospective freeze.
5. **Replay:** primary and replay scientific traces are exactly equal.  Timing,
   allocation, and peak-memory telemetry are measured separately and excluded
   from replay equality.
6. **Candidate isolation:** source audit finds no candidate access to the
   transmitted word, payload positions, BP, normalized min-sum, or scorer.

## Primary and secondary endpoints

The primary endpoint is exact transmitted-word recoveries out of 200 for each
distinct trajectory and SNR.  Report paired differences with paired bootstrap
95% intervals for `Z0L1-Z0L0` (multiplier-memory increment) and
`Z1L1-Z0L1` (additional carried-replica increment).  Show `Z1L0=Z0L0` as an
analytical identity, not as an independently sampled population estimate.

Secondary endpoints are coded-bit BER, information-bit BER, parity-valid
readouts, wrong valid words, ties, syndrome weight, fractionality, primal RMS,
soft parity distance, replica parity distance, multiplier RMS, and measured
candidate time.  BER uses actual error counts and actual denominators; zero
observed errors are plotted at a declared visual floor but reported as zero.

## Continue, prune, and claim scope

- Complete and report all three distinct trajectories at both SNRs; show the
  fourth cell as the prospectively proved alias.  No result-dependent pruning
  is allowed inside this card.
- A gate failure, missing case, input mismatch, replay mismatch, truth leak, or
  wall-limit breach prevents a causal conclusion.
- If one mixed cell accounts for most of the paired recovery increment at both
  SNRs, it becomes the next candidate for a reduced-state runtime study.
- If multiplier-only memory remains poor while `Z1L1` succeeds, the retained
  claim is that carrying the coupled replica state is also necessary under
  this frozen schedule.
- The result applies only to this recurrence, graph, schedule, budget, and
  population.  It does not establish that replica or multiplier persistence
  is universally necessary or sufficient for iterative decoding.

