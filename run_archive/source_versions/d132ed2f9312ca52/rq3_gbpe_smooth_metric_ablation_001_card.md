# Prospective smooth-metric consistency ablation

Experiment ID: **RQ3-GBPE-SMOOTH-METRIC-ABLATION-001**

Card date: 11 November 2026

Status: **prospective two-stage exposed-population card**. This card and its
source must be frozen before any case opens. Stage A is authorized by the
user's instruction to implement and run the three new metric arms. Stage B
requires the Stage-A candidate commit, post-commit score, deterministic
winner record, and a separately materialized follow-up activation. No
untouched population is authorized.

## Research branch and question

This experiment remains on the globally smooth, check-local, even-pattern
AWGN branch. It leaves the separate two-hop matrix applied to the partial
derivatives of \(J_C\) and all of that branch's reserved ranges untouched.

It asks one controlled question:

> With the constrained problem, state, initialization, even-pattern local
> representation, two-evaluation schedule, and 100-update depth held fixed,
> does removing one saturation factor from the shared and/or local update
> establish shared-to-local consistency and produce a parity-valid
> hard-decision estimate at 1.5 dB?

Classification: **solver-metric ablation on an exposed population**. This is
not a new objective, a causal four-factor GBPE experiment, an untouched
confirmation, or a cross-SNR waterfall result.

## Closest retained result and nonduplicate operation

The closest retained arm is `1111` from
**RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001**. It used persistent check-local
natural parameters and scaled multipliers, binary attraction, a probability
distribution supported on the 32 even-parity patterns of each degree-six
check, and Euclidean predictor-corrector updates. On the 200 exposed 1.5-dB
frames it recovered 0/200 transmitted words and produced 0/200 parity-valid
hard-decision estimates. On the exact Stage-A comparator subset, frames
1:24 at 1.5 dB, its medians were residual infinity norm
`0.6667997012758258`, residual RMS `0.03281990546195105`, syndrome weight
`641`, fractionality `0.20411989173948258`, minimum covariance trace
`0.0020606523673208`, maximum even-pattern probability
`0.9997423902443057`, and a median of 289 information-bit errors per frame. It had zero
parity-valid estimates, zero transmitted-word recoveries, zero wrong valid
words, and zero ties. That retained arm is the control and **will not run
again** under this card.

The comparator is bound to retained `scored_frames.csv` SHA-256
`8a488ce33239781edf8cd9ca156fcf7d0e10c8891657604bef57fb975743b0a1`
and retained `candidate/arm_1111.csv` SHA-256
`21abd4b796c28c98f69f3aa843cb5c183aed894a7006318eb5c8459bf99c63fe`.

At one check, write

\[
r_c=S_cx-z_c(a_c),\qquad q_c=y_c+r_c,
\]

and let

\[
C_c(a_c)=\frac{\partial z_c}{\partial a_c}
\]

be the covariance of its even-pattern probability distribution. In the
retained Euclidean update,

\[
\Delta a_c=\eta_a\rho C_cq_c,
\qquad
\Delta z_c\simeq\eta_a\rho C_c^2q_c.
\]

For the shared coordinate \(x_i=\tanh u_i\), let
\(s_i=1-x_i^2\) and write the bracketed shared partial derivative as
\(h_i\), so the retained update gives approximately

\[
\Delta x_i\simeq-\eta_us_i^2h_i.
\]

This experiment changes only the state-dependent update metric applied to
those partial derivatives. The three new arms are:

| arm | shared update | local update |
|---|---|---|
| `NE` | \(\widehat u=u-\eta_uh\) | retained \(\widehat a=a+\eta_a\rho Cq\) |
| `EN` | retained \(\widehat u=u-\eta_u(sh)\) | \(\widehat a=a+\eta_a\rho q\) |
| `NN` | \(\widehat u=u-\eta_uh\) | \(\widehat a=a+\eta_a\rho q\) |

The first letter identifies the shared metric and the second the local
metric: `E` is the retained Euclidean-coordinate update and `N` removes one
coordinate-Jacobian factor. These labels are experiment-arm identifiers, not
new decoder names. `EE` denotes the retained control only and is forbidden
from population execution.

The predictor is formed from the current state; all quantities are then
reevaluated at the predictor; and the corrector starts from the original
state with the same selected metric. The multiplier update remains

\[
\widehat y=y+\gamma r,
\qquad y^+=y+\gamma\widehat r.
\]

The constrained problem, augmented Lagrangian, and exact partial derivatives
are unchanged. Consequently this is a solver-metric ablation, not ordinary
Euclidean gradient descent and not a changed cost function.

## Frozen decoder fingerprint

- Graph: regular \((3,6)\) LDPC graph, \(n=10{,}200\), \(k=5{,}100\),
  5,100 checks, 30,600 Tanner-graph edges, graph seed 169616412.
- Graph SHA-256:
  `94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d`.
- Channel evidence: one clipped channel LLR per coded bit; positive LLR
  favours sign \(+1\), hence bit zero; clipping is \([-20,20]\).
- Shared state: \(u\in\mathbb R^n\), with soft output
  \(x=\tanh u\).
- Check-local state: six natural parameters and six scaled multipliers per
  check, retained between updates.
- Local parity calculation: the exact mean and covariance action of the
  probability distribution supported on the 32 even-parity sign patterns.
  A two-state even/odd log-domain recurrence evaluates these quantities in
  work linear in the check degree; the production update does not enumerate
  the 32 patterns. The resulting mean lies in the check parity polytope.
- Objective: the fixed `B=1` constrained problem and augmented Lagrangian
  registered by the retained `1111` arm.
- Initialization: \(u^{(0)}=L/2\),
  \(a_c^{(0)}=S_cu^{(0)}\), and \(y_c^{(0)}=0\).
- Frozen constants: \(T=100\), \(w_b=0.2\), \(\rho=4\),
  \(\gamma=1/4\), and \(\eta_u=\eta_a=1/32\).
- Schedule: exactly two operator evaluations per update, no line search,
  early stop, restart, fallback, clipping, or active-set projection.
- Soft output: \(x^{(100)}\). Hard decision and syndrome calculation occur
  only after the fixed-depth soft output.
- Hard decision: \(x_i>0\) gives bit zero, \(x_i<0\) gives bit one, and
  \(x_i=0\) is recorded as a tie.
- Validity: every parity check must be satisfied by the hard-decision
  estimate. Parity validity and transmitted-word recovery are separate.
- Intended work: \(O(T(n+E))\) scalar state work on this fixed degree-six
  graph. Runtime, allocations, and peak memory are measured separately and
  are not members of scientific repeated-execution equality.

## Input freeze and inference firewall

The retained read-only input table is

~~~text
/home/gabiel/Documents/GitHub/bp-gd-runs/rq3-check-local-factorial-awgn-001-20261110/strict_input_freeze.csv
~~~

and its required SHA-256 is

~~~text
a1b838f12e88a12965c94b4a90afa27a12951777265cce4a708f0694c605f8e3
~~~

Every generated unit-noise vector, received vector, noise variance, and
clipped channel-LLR vector must match the retained table before decoding.

The candidate receives only the graph, clipped channel LLRs, frozen
constants, and its arm label. It may not read the transmitted word,
information-bit positions, recovery result, BP state, normalized-min-sum
state, another arm's terminal state, or any truth-derived statistic.
Syndrome weight and parity validity may be calculated from the candidate's
own hard-decision estimate before scoring. The scorer may open the
transmitted word only after every Stage-A candidate artifact has been
hash-committed.

## Stage A: frozen three-arm screen

Stage A runs exactly:

~~~text
physical Es/N0 = 1.5 dB
frames = 1:24
arms = NE, EN, NN
primary executions = 72
repeated executions = 72
updates per execution = 100
~~~

These are exposed cases previously used by the retained `1111` arm. There is
no case selection, replacement, SNR extension, or population rerun of `EE`.
Before population execution, a production-size benchmark must project the
whole Stage-A campaign inside the frozen 7,200-second monotonic wall with a
1.5 scheduling margin.

For every execution, record candidate-only quantities before scoring:

- arm, SNR, frame, input and source hashes;
- terminal soft-state, unconstrained-state, check-local-state, multiplier,
  hard-decision, trajectory, and scientific-state hashes;
- update count, tie count, syndrome weight, and parity validity;
- shared-to-local residual infinity norm and RMS;
- exact local-support violation;
- minimum \(s_i=1-x_i^2\), minimum local covariance trace, and the recorded
  covariance-attenuation ratio;
- terminal fractionality and the retained objective diagnostics exposed by
  the solver; and
- operation counts, runtime, allocations, garbage-collection time, and
  before/after process peak-memory telemetry.

The repeated execution must agree exactly on the deterministic scientific
trace and state. Timing, allocation, garbage-collection, and peak-memory
telemetry are measured independently and excluded from that equality.

After the candidate commit, the scorer adds coded-bit errors,
information-bit errors, transmitted-word recovery, and wrong-valid-word
classification.

## Correctness and identity gates

Before any Stage-A case opens:

1. all three forward arms pass finite-state and retained-`EE` identity tests;
   the `EN` and `NN` arms additionally pass analytical directional-derivative,
   reverse-derivative, adjoint-identity, parameter-derivative, and centered-
   difference tests at the registered source depths;
2. the retained `EE` source identity is checked on synthetic fixtures, but
   no `EE` population case runs;
3. each local probability distribution is finite, normalized, nonnegative,
   and supported only on even patterns;
4. every terminal local mean has parity-polytope violation at most
   \(10^{-10}\);
5. the three arm labels differ only in the two registered metric switches;
6. input hashes reproduce the retained freeze;
7. the source audit finds no BP, normalized-min-sum, active-set projector,
   truth, or data-dependent stopping call in the candidate path; and
8. the production-size benchmark, source archive, schedule, environment,
   and launch command are hash-bound before execution.

Any failed gate, nonfinite state, source change after freeze, repeated-
execution mismatch, unexpected case, support violation, wall overrun, or
truth access before the candidate commit fails closed. It is not replaced by
another case or retuned under this experiment ID.

## Frozen predictions

Before Stage A opens, the predictions are:

1. `NE` will reduce shared-coordinate attenuation but retain the local
   \(C_c^2q_c\) bottleneck.
2. `EN` will reduce local covariance attenuation and should lower the
   shared-to-local residual more than `NE`.
3. `NN` will give the lowest median residual because it removes one
   saturation factor on both sides.
4. A lower residual need not imply a parity-valid hard-decision estimate:
   the shared state may remain fractional even when local consistency
   improves.

These are counterfactual predictions, not retained results.

## Continue, prune, and winner rules

An arm passes the Stage-A continuation gate if it produces at least one
parity-valid hard-decision estimate among the 24 frames **or** both residual
medians improve by at least a factor of ten from the retained `EE` control:

\[
\operatorname{median}_{24}\lVert Sx-z\rVert_\infty
\le 0.06667997012758258
\]

and

\[
\operatorname{median}_{24}\operatorname{RMS}(Sx-z)
\le 0.003281990546195105.
\]

A nonfinite state, readout tie, support violation, or repeated-execution
mismatch makes that arm fail regardless of its residual or validity count.

If no arm passes the continuation gate, all three frozen metric realizations are
pruned at this 100-update schedule and Stage B does not run. This does not
close other metrics, objectives, iteration depths, or check-local solvers.

If one or more arms pass, select exactly one with this deterministic order:

1. more parity-valid hard-decision estimates;
2. more transmitted-word recoveries after scoring;
3. lower median terminal residual infinity norm;
4. lower information-bit BER after scoring; and
5. lexicographically smaller stable arm label.

The winner record must bind the Stage-A candidate commit, scorer receipt,
scored table, analyzer source, all arm summaries, and the ordered tie-break
values.

## Stage B: exposed extension only

Stage B is dormant until a separate follow-up activation binds the exact
Stage-A winner record. It evaluates the selected arm on the complete exposed
1.5-dB frame population 1:200. To avoid duplicating scientific executions,
the Stage-A rows for frames 1:24 are carried forward and Stage B executes
only frames 25:200, each with an exact repeated execution. The combined
Stage-A and Stage-B result then has denominator 200.

Stage B may not change the selected arm, constants, state, objective,
initialization, update schedule, readout, or stopping rule. It may not open
an untouched range or another SNR. A full waterfall, training run, or
untouched confirmation requires another prospective card.

## Claim boundary

A Stage-A pass shows only that one frozen metric change either substantially
reduced both registered consistency-residual summaries or produced at least
one parity-valid estimate on 24 exposed 1.5-dB frames. A Stage-B result describes the selected frozen arm
on 200 exposed 1.5-dB frames. Neither result establishes a globally smooth
receiver waterfall, a causal `G` effect, a general code threshold, a claim of
performance comparable with BP, or an OFDM result.

Adding a reverse calculation alone cannot change these BER values. It enables
derivatives of a fixed execution for later parameter learning; only a later
forward change produced by such learning could change decoding performance.
The present source supplies that genuine reverse calculation for the two
natural-local arms `EN` and `NN`. `NE` is retained only as a forward
mechanism-isolation arm; it does not yet have a scalable reverse calculation
and may not be represented as though it does.
