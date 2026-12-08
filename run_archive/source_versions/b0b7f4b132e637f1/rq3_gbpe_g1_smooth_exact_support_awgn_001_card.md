# Prospective globally smooth parity-polytope AWGN extension

Experiment ID: **RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001**

Card date: 11 November 2026

Status: **prospective source-and-population card**. The user's instruction
authorizes preparation and execution only for the four previously unavailable
labels named below. No AWGN case may open until the source gates pass and this
card, solver, runner, tests, retained input table, environment, and exact
launch command are hash-bound in a fresh frozen manifest.

## Research objective branch and one question

This experiment remains on the check-local parity-polytope AWGN branch. It
does not alter or consume the separate two-hop \(J_C\) reservation.

It asks:

> Can a globally smooth fixed-depth decoder whose check-local probability
> distribution has support only on even-parity patterns give the four missing
> \(G=1,E=1\) labels useful AWGN decoding performance?

Only these labels may run:

| GBPE | binary attraction \(B\) | persistent check-local state \(P\) |
|---|---:|---:|
| 1001 | 0 | 0 |
| 1011 | 0 | 1 |
| 1101 | 1 | 0 |
| 1111 | 1 | 1 |

Here \(G=1\) means that the fixed-depth map from the channel LLR vector to the
terminal soft output is globally continuously differentiable as a
mathematical map. \(E=1\) means that every check-local probability
distribution assigns probability only to the 32 even-parity sign patterns,
so its mean lies in that check's parity polytope.

Classification: **exposed-population sequential \(B\)-by-\(P\) mechanism
study**. It fills four performance rows with a newly defined operation. It is
not a prospective \(2^4\) factorial, untouched confirmation, or a clean
measurement of a \(G\) main effect.

## Closest retained experiments and anti-duplication boundary

**RQ3-GBPE-G1-PRODUCT-AWGN-001** is the closest globally smooth population
experiment. It used the same graph, exposed cases, \(\tanh\) shared
coordinates, binary-attraction switch, persistence labels, fixed 100-update
depth, and terminal readout. It measured only 1000, 1010, 1100, and 1110.
Those rows all recovered \(0/200\) transmitted words at every tested SNR and
must not run again under this card.

**RQ3-CHECK-LOCAL-STRICT-FACTORIAL-AWGN-001** is the closest experiment with
check-local means constrained to the parity polytope. It used exact
active-set projection and a different block recurrence, so its complete map
was only piecewise differentiable. None of its eight \(G=0\) rows may run
again under this card.

This experiment replaces both the product-parity term and the active-set
projector by a softmax layer defining a probability distribution over the
sign-coordinate images of all 32 even-parity binary vectors. The resulting
check-local mean lies in the parity polytope without calling a projector.

The earlier four \(G=1,E=1\) catalogue entries were unavailable under the
active-set-projector definition. This card therefore does not claim to
execute those old formal indicator-cost updates unchanged. It prospectively
defines a different executable representation for the same four property
labels.

## Locked graph, channel, and exposed population

The graph and channel are frozen as follows:

~~~text
regular (3,6) LDPC graph
n = 10200 coded bits
k = 5100 information bits
checks = 5100
Tanner-graph edges = 30600
graph seed = 169616412
graph SHA-256 = 94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d
~~~

The channel is known-unit-gain binary-equivalent QPSK AWGN. A positive
clipped channel LLR favours sign \(+1\), hence bit zero. Every arm uses:

~~~text
physical Es/N0 = 1.00, 1.25, 1.50, 1.75, 2.00 dB
frames = 1:200 at every SNR
unit-noise seed = 20261012 + frame
transmitted word = the all-zero valid word
LLR clipping = [-20,20]
~~~

There is no case selection, replacement, or outcome-based extension. Each
new arm processes 1,000 cases, for 4,000 primary cases and 4,000 repeated
executions in total.

The retained input table is read-only:

/home/gabiel/Documents/GitHub/bp-gd-runs/rq3-check-local-factorial-awgn-001-20261110/strict_input_freeze.csv

Its required SHA-256 is

a1b838f12e88a12965c94b4a90afa27a12951777265cce4a708f0694c605f8e3.

Every received-vector, unit-noise, and clipped-LLR hash must reproduce the
retained table before a candidate runs. Reproducing an input does not
authorize executing any of the 12 rows that already have results.

## Smooth parity-polytope representation

Let \(V\in\{-1,+1\}^{6\times32}\) contain, in a frozen lexicographic order,
the sign-coordinate images of the 32 degree-six even-parity binary vectors.
Every column \(v_r\) obeys

\[
\prod_{j=1}^{6}(v_r)_j=+1.
\]

For each check \(c\), let \(a_c\in\mathbb R^6\) be a check-local natural
parameter. Define

\[
p_c(a_c)=\operatorname{softmax}(V^{\mathsf T}a_c),
\qquad
z_c(a_c)=Vp_c(a_c).
\]

Thus \(p_c\) is a probability distribution over only even-parity patterns,
and

\[
z_c(a_c)\in\mathcal P_c^\pm
\]

for every finite \(a_c\), where \(\mathcal P_c^\pm\) is the sign-coordinate
parity polytope.

Because every softmax probability is strictly positive for finite
\(a_c\), \(z_c(a_c)\) lies in the relative interior of the parity polytope.
This is exact local convex-hull membership, not a binary local pattern. It
does not imply that the shared soft values satisfy the check while the
shared-to-local residual remains nonzero.

The scientific implementation must evaluate all 32 weights from the frozen
table using a numerically stable softmax layer. An approximation or subset of
the even patterns requires another experiment ID.

## Fixed constrained problem and partial derivatives

For every bit \(i\), define

\[
x_i=\tanh u_i,\qquad s_i=1-x_i^2.
\]

For check \(c\), define \(r_c=S_cx-z_c(a_c)\). For \(B\in\{0,1\}\), the
one fixed constrained problem is

\[
\begin{aligned}
\min_{u,\{a_c\}}\quad
H_B(u;L)
&=-\frac{L^{\mathsf T}x}{2n}
+\frac{Bw_b}{n}\sum_i(1-x_i^2)^2,\\
\text{subject to}\quad&r_c=0\quad\text{for every check }c.
\end{aligned}
\]

The augmented Lagrangian used to define the fixed execution is

\[
\mathcal A_B(u,a,y;L)
=H_B(u;L)
+\frac{\rho}{n}\sum_c
\left[y_c^{\mathsf T}r_c+\frac12\lVert r_c\rVert_2^2\right].
\]

Define the check-local covariance matrix

\[
C_c(a_c)
=V\left[\operatorname{Diag}(p_c)-p_cp_c^{\mathsf T}\right]V^{\mathsf T}.
\]

This is also the Jacobian of \(z_c(a_c)\). The exact \(n\)-scaled partial
derivatives of the objective function are

\[
g_{u_i}:=
n\frac{\partial\mathcal A_B}{\partial u_i}
=s_i\left[
-\frac{L_i}{2}
-4Bw_bx_is_i
+\rho\sum_{c\ni i}(y_{ci}+r_{ci})
\right],
\]

\[
g_{a_c}:=
n\nabla_{a_c}\mathcal A_B
=-\rho C_c(a_c)(y_c+r_c),
\qquad
n\nabla_{y_c}\mathcal A_B=\rho r_c.
\]

The primal variables descend while the multiplier ascends. This is not
ordinary gradient descent on all variables and does not imply monotone
decrease of \(\mathcal A_B\).

## Frozen two-evaluation predictor-corrector update

The constants are frozen before a case opens:

\[
T=100,\qquad
w_b=0.2,\qquad
\rho=4,\qquad
\gamma=\frac14,\qquad
\eta_u=\eta_a=\frac1{32}.
\]

\(B=0\) sets the binary-attraction coefficient to zero. \(B=1\) uses
\(w_b=0.2\). No product-parity coefficient is present because the local
probability distribution uses only even-parity patterns and shared-to-local
consistency is represented by \(r_c=0\).

One update first evaluates \(g_u,g_a,r\) at the current state and forms

\[
\widehat u=u-\eta_ug_u,\qquad
\widehat a=a-\eta_ag_a,\qquad
\widehat y=y+\gamma r.
\]

The same quantities are reevaluated at the predictor. The correction starts
from the original state:

\[
u^+=u-\eta_u\widehat g_u,\qquad
a^+=a-\eta_a\widehat g_a,\qquad
y^+=y+\gamma\widehat r.
\]

No line search, active-set projection, componentwise clipping, restart,
fallback, or data-dependent branch enters this map.

Initialization is \(u^{(0)}=L/2\). The persistence operation is:

- \(P=1\): set \(a_c^{(0)}=S_cu^{(0)}\), \(y_c^{(0)}=0\), then carry
  \(a^+,y^+\) to every later update.
- \(P=0\): at the start of every update set \(a_c=S_cu\), set \(y_c=0\),
  execute the same two-evaluation update, retain only \(u^+\), and discard
  the new check-local state.

Within this four-cell slice, \(P\) therefore changes persistence, not the
local map, step sizes, update order, or operator-evaluation count.

## Soft output, readout, and stopping rule

The soft decoder output is always \(x^{(100)}=\tanh u^{(100)}\). Every case
attempts exactly 100 updates. There is no early stop when an intermediate
hard decision satisfies all parity checks.

Hard decision, tie counting, and the syndrome check occur after the terminal
soft output and are not members of the globally smooth map:

- \(x_i>0\) reads as bit zero;
- \(x_i<0\) reads as bit one;
- \(x_i=0\) is recorded as a readout tie.

Inference may read only the graph, clipped channel LLRs, frozen constants,
and arm label. It may not read the transmitted word, information-bit labels,
retained recovery outcomes, BP state, normalized-min-sum state, or a
truth-derived statistic.

## Frozen counterfactual predictions

These predictions are fixed before a population output opens:

1. Every calculated \(z_c\) satisfies all parity-polytope inequalities to an
   absolute tolerance of \(10^{-10}\).
2. At 1.5 dB, persistence lowers median terminal syndrome weight for both
   paired \(B\) comparisons: 1011 versus 1001, and 1111 versus 1101.
3. At least one of 1011 or 1111 recovers at least \(1/200\) transmitted words
   at 1.5 dB.
4. At 1.5 dB, 1111 has information-bit error rate below the retained 1110
   value \(0.083596\).
5. No new cell reaches \(190/200\) transmitted-word recoveries at 1.5 dB
   under this untuned schedule.
6. No new cell produces a wrong parity-valid word or a terminal exact-zero
   readout tie.

The predictions may be falsified without invalidating a correctly completed
experiment. Retained 1110 is a descriptive comparator and must not be rerun.

## Source, derivative, and identity gates

No AWGN case may open until all gates pass and the source bundle is frozen:

1. **Even-pattern table.** Verify exactly 32 unique columns, lexicographic
   ordering, sign entries only, product \(+1\), and exclusion of every odd
   pattern.
2. **Probability-distribution oracle.** Compare the production softmax,
   local mean, and covariance matrix with an independent dense enumeration on
   zero, tied, random, and extreme finite fields.
3. **Parity-polytope membership.** Check probability normalization,
   nonnegativity, permutation equivariance, and every odd-set inequality.
   Require maximum violation at most \(10^{-10}\).
4. **Local Jacobian.** Compare \(C_c\) and its products with centered finite
   differences. Require maximum absolute error \(10^{-8}\) and relative
   error \(10^{-5}\).
5. **Partial derivatives of the objective function.** Independently
   recalculate every \(u,a,y\) partial derivative and compare it with centered
   finite differences under the same tolerances.
6. **One-update oracle.** Independently calculate the complete predictor and
   correction for all four labels. Require maximum discrepancy \(10^{-12}\).
7. **Fixed-depth derivative.** On small overlapping-check graphs, compare
   depth-five and depth-100 channel-LLR pullbacks with finite differences.
8. **Binary-attraction isolation.** Prove that \(B=0\) changes only the
   binary-attraction coefficient.
9. **Persistence isolation.** A poisoned-state fixture must prove that prior
   \(a,y\) cannot affect \(P=0\), while \(P=1\) carries both arrays.
10. **Fixed depth and finite state.** Require exactly 100 updates and finite
    values for LLR entries \(-20,0,20\), including tied local fields.
11. **Inference firewall.** Changing truth-like or scoring-only fixtures
    cannot change a candidate trace.
12. **Repeated execution.** Primary and repeated-execution scientific
    fields, terminal states, and canonical hashes agree exactly. Timing,
    allocation, and resident-memory telemetry are measured separately.
13. **Work counters.** Count bit, edge, check, even-pattern, softmax, and
    operator evaluations. Doubling a synthetic graph doubles the
    graph-dependent counts.
14. **Forbidden calls.** Reject active-set projection, product-parity
    penalties, BP, normalized-min-sum, truth substitution, and
    syndrome-dependent stopping in the candidate.
15. **Input identity.** Every retained received-vector, unit-noise, and
    clipped-LLR hash agrees before inference.

Failure of any source gate prevents the population from opening.

## Candidate commit and scorer boundary

Before truth is opened, each candidate records:

- label, SNR, frame, graph hash, and all input hashes;
- update count and stop reason **update_cap**;
- terminal \(u,x\), and, where persistent, \(a,y\) hashes;
- a canonical full-trajectory hash and repeated-execution equality;
- tie count, syndrome weight, and parity-valid flag;
- fractionality, saturation count, consensus RMS, maximum residual, and
  multiplier RMS;
- local distribution entropy and smallest and largest local probabilities;
- maximum parity-polytope inequality violation;
- gradient infinity norms and objective components;
- exact work counters;
- separately measured wall time, allocated bytes, and process-lifetime
  resident-memory samples.

All candidate artifacts are committed and hash-bound before the scorer opens
the transmitted word. The scorer then adds:

- coded-bit errors out of \(200\times10200\) bits per label and SNR;
- information-bit errors out of \(200\times5100\) bits per label and SNR;
- exact transmitted-word recoveries out of 200;
- wrong parity-valid, parity-invalid, and tie counts.

Parity validity and transmitted-word recovery are reported separately.

## Work and resource budget

Each case performs 100 updates and exactly two evaluations of the displayed
operator per update. The degree-six calculation evaluates all 32 even
patterns for every check and operator evaluation. The report must state this
constant rather than hiding it inside \(O(E)\). For fixed check degree, the
graph-dependent work is \(O(T(n+E))\).

- \(P=0\) retains \(n\) values between updates; check-local arrays are
  scratch.
- \(P=1\) retains \(n+2E\) values; the 32 weights per check are temporary.
- A complete backward tape may use \(O(T(n+2E))\) storage or recomputation.
  It is source validation, not population inference work.

Before activation, five one-thread production-size synthetic rehearsals for
each \(P\) level must confirm work counts and provide a conservative
total-campaign wall projection.

The launch uses one Julia thread with BLAS and OpenMP restricted to one
thread. The fail-closed wall limit is **43,200 seconds**. The monotonic clock
covers retained-input verification, primary and repeated executions,
candidate writing, and candidate commit. It excludes post-commit scoring and
figure rendering.

Reaching the limit retains a partial packet but publishes no complete
four-cell comparison.

## Primary and secondary metrics

For every label and SNR, report:

- exact transmitted-word recoveries out of 200;
- coded-bit error rate with denominator \(200\times10200\);
- information-bit error rate with denominator \(200\times5100\);
- parity-valid, wrong-valid, parity-invalid, and tie counts;
- medians and declared quantiles of syndrome weight, fractionality,
  consensus RMS, multiplier RMS, local entropy, and maximum local
  parity-polytope violation;
- median wall time per 5,100-information-bit word and per 1,000 information
  bits;
- exact work counters;
- first tested SNR with at least \(190/200\) recoveries, without
  interpolation.

Within the four new cells, report paired \(B\), \(P\), and \(B:P\) contrasts
at 1.5 dB using physical frame as the pairing key. A bootstrap uses 10,000
joint frame resamples with seed **2026111103**.

The 12 retained rows may appear only in a visibly labelled descriptive
overlay. Their graph, transmitted word, frame, SNR, noise realization, and
channel-LLR identities must be stated explicitly. They are not rerun and are
not pooled into a new factorial analysis.

## Prune, continue, and failure rules

- If every new cell completes with \(0/200\) recoveries and no parity-valid
  output at every SNR, prune only this frozen probability representation,
  update, initialization, constants, and 100-update budget.
- Any parity-valid recovery makes the representation eligible for a
  separately registered development parameter study. It does not authorize
  retuning under this ID.
- At least \(190/200\) recoveries at 1.5 dB, zero wrong valid words, and exact
  repeated-execution agreement make that cell eligible for separately
  registered untouched confirmation.
- A nonfinite state, parity-polytope violation above \(10^{-10}\), source
  drift, input-hash mismatch, scientific-field disagreement, missing case,
  or wall failure prevents a complete result.

## Prohibited claims

Even if all four cells complete, the combined old-and-new table must not be
described as:

- a prospective or clean \(2^4\) factorial;
- an estimate of a \(G\) main effect;
- a pooled \(E\) main effect or a four-way interaction;
- evidence that global smoothness alone helps or harms decoding;
- evidence that the earlier active-set exact-projector cells ran;
- proof that a local mean in the parity polytope makes the shared hard output
  parity-valid;
- proof that the local mean is a binary even-parity pattern;
- an exact Euclidean-projection method;
- a guarantee of binary output, maximum-likelihood decoding, convergence, or
  monotone descent;
- a BP comparison or a near-BP result.

The strongest allowed combined description is:

> Four newly measured globally smooth rows whose check-local probability
> distributions use only even-parity patterns, shown beside 12 retained rows
> produced by earlier formulations and experiment cards.

The new rows can estimate \(B\), \(P\), and \(B:P\) contrasts only within
this frozen representation. Comparisons with retained \(E=0\) or \(G=0\)
rows are descriptive because the objective function, parity representation,
state, and update operator do not remain fixed across those boundaries.

## Activation, output path, and immutable scope

The fresh output directory is:

/home/gabiel/Documents/GitHub/bp-gd-runs/rq3-gbpe-g1-smooth-exact-support-awgn-001-20261111

Before launch, the frozen manifest binds this card, solver, runner, tests,
analysis source, the 32-column table, retained input table, graph, Julia
project and manifest, environment, thread restrictions, launch command, and
fresh empty output-directory identity.

After any population output opens, no constant, operation, case, metric,
prediction, tolerance, or rule in this card may change. Any change requires a
new experiment ID. The old 12 decoder rows remain read-only throughout.
