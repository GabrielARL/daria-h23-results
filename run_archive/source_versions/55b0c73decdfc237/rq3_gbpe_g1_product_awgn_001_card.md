# Prospective smooth-product GBPE AWGN completion

Experiment ID: `RQ3-GBPE-G1-PRODUCT-AWGN-001`

Card date: 11 November 2026

Status: **prospective source-and-population card**.  No AWGN case may open
until the source gates pass and the card, runner, solver, tests, input table,
environment, and launch command are hash-bound in a new frozen manifest.

## Question and classification

This experiment measures the four executable but unmeasured cells at fixed
`G=1,E=0`:

| GBPE | binary attraction `B` | persistent check-local state `P` |
|---|---:|---:|
| `1000` | 0 | 0 |
| `1010` | 0 | 1 |
| `1100` | 1 | 0 |
| `1110` | 1 | 1 |

It asks whether globally smooth product-parity executions, with and without
binary attraction and persistent check-local state, show a decoding waterfall
on the already exposed regular `(3,6)` AWGN population.

Classification: **exposed-population paired `B`-by-`P` mechanism study**.  It
is not untouched confirmation and is not a completed `2^4` factorial.

The launcher must reject every `G=0` cell and every `G=1,E=1` label.  The eight
registered `G=0` cells already have results and must not be executed again.
The four `G=1,E=1` cells remain unavailable under the current definition that
requires the exact active-set parity-polytope projector; they are not replaced
by a smooth approximation in this experiment.

## Fixed graph, channel, and population

- regular `(3,6)` LDPC graph;
- `n=10,200`, `k=5,100`, 5,100 checks, and 30,600 Tanner-graph edges;
- graph seed `169616412`;
- graph SHA-256
  `94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d`;
- all-zero valid transmitted word;
- unit-gain QPSK AWGN and positive channel LLR favouring `x_i>0`;
- LLR clipping at `[-20,20]`;
- `MersenneTwister(20261012 + frame)` unit-noise construction;
- physical `E_s/N_0` grid `1.00,1.25,1.50,1.75,2.00` dB;
- frames `1:200` at every level, with no selection or replacement;
- 1,000 cases per arm, 4,000 new cases in total;
- one primary and one replay execution per case.

The retained input table is read-only:

`/home/gabiel/Documents/GitHub/bp-gd-runs/rq3-check-local-factorial-awgn-001-20261110/strict_input_freeze.csv`

Its required SHA-256 is
`a1b838f12e88a12965c94b4a90afa27a12951777265cce4a708f0694c605f8e3`.
The new input stage must reproduce every listed noise, received-vector, and
LLR hash.  Reproduction does not authorize rerunning an old decoder arm.

## Coordinates and common constants

For every bit and Tanner-graph edge `e=(c,i)`, define

\[
x_i=\tanh u_i,\qquad z_e=\tanh v_e,\qquad r_e=x_i-z_e.
\]

The constants are frozen prospectively:

\[
T=100,\quad w_p=2,\quad w_b=0.2,\quad
\eta_u=\eta_v=\frac1{32},\quad \rho=4,\quad \gamma=\frac14.
\]

`B=0` sets the binary coefficient to zero.  `B=1` uses `w_b=0.2`.
Every case attempts exactly 100 updates.  There is no projection, clipping of
the state, line search, early syndrome stop, restart, fallback, or
data-dependent branch before the terminal soft output.

The initialization is

\[
u^{(0)}=L/2.
\]

For `P=1`, additionally

\[
v_e^{(0)}=u_{i(e)}^{(0)},\qquad y_e^{(0)}=0,
\]

which gives exact initial consensus `z_e^{(0)}=x_{i(e)}^{(0)}`.

## `P=0`: one-scalar smooth product descent

The one fixed normalized objective is

\[
J_{B,0}(u;L)=
-\frac{L^{\mathsf T}x}{2n}
+\frac{w_p}{n}\sum_c\left(1-\prod_{i\in c}x_i\right)
+\frac{B w_b}{n}\sum_i(1-x_i^2)^2.
\]

The executed direction is the block-size-normalized derivative

\[
g_u=n\nabla_u J_{B,0},
\]

and the frozen update is

\[
u^{(t+1)}=u^{(t)}-\eta_u g_u(u^{(t)};L).
\]

Equivalently, this is ordinary gradient descent on the displayed normalized
cost with raw step size `n/32`.  Multiplying the objective by `n` does not
change its minimizers.  Only `u`, one scalar per bit, persists.  Prefix and
suffix products are temporary zero-safe scratch and are discarded after each
evaluation.

## `P=1`: lifted smooth primal-dual product execution

The one fixed constrained problem is

\[
\begin{aligned}
\min_{u,v}\quad
F_B(u,v;L)={}&
-\frac{L^{\mathsf T}x}{2n}
+\frac{B w_b}{n}\sum_i(1-x_i^2)^2\\
&+\frac{w_p}{n}\sum_c\left(1-\prod_{e\in c}z_e\right),\\
\text{subject to}\quad&r_e=x_{i(e)}-z_e=0\quad\forall e.
\end{aligned}
\]

The scaled augmented Lagrangian used to define the fixed execution is

\[
\mathcal A_B=F_B+\frac{\rho}{n}\sum_e
\left(y_e r_e+\frac12r_e^2\right).
\]

The factor `1/n` on the consensus terms is essential: omitting it would make
`rho=4` overwhelm the normalized signal and parity terms by a factor near
`n`.

Writing

\[
\ell_e=\prod_{\substack{f\in c(e)\\f\ne e}}z_f,
\]

the exact `n`-scaled partial derivatives are

\[
g_{u_i}=(1-x_i^2)\left[
-\frac{L_i}{2}-4B w_bx_i(1-x_i^2)
+\rho\sum_{e\in N(i)}(y_e+r_e)
\right],
\]

\[
g_{v_e}=(1-z_e^2)\left[-w_p\ell_e-\rho(y_e+r_e)\right].
\]

Each update is the following two-evaluation extragradient map.  First form the
predictor

\[
\widehat u=u-\eta_u g_u,\qquad
\widehat v=v-\eta_v g_v,\qquad
\widehat y=y+\gamma r.
\]

Re-evaluate the same derivatives and residual at the predictor, then correct
from the original state:

\[
u^+=u-\eta_u\widehat g_u,\qquad
v^+=v-\eta_v\widehat g_v,\qquad
y^+=y+\gamma\widehat r.
\]

The primal variables descend and the multiplier ascends.  This is a smooth
primal-dual execution of one fixed constrained problem, not gradient descent
on all variables and not a claim of monotone decrease of `A_B`.

## Soft output, readout, and work

The soft decoder output is always

\[
x^{(100)}=\tanh u^{(100)}.
\]

The hard decision, tie count, and syndrome check are outside the smooth map.
A positive value reads as bit zero, a negative value as bit one, and an exact
zero is recorded as a readout tie.

- `P=0` retains `n` floating-point state values and performs one `O(n+E)`
  operator sweep per update.
- `P=1` retains `n+2E` state values and performs two `O(n+E)` operator sweeps
  per update.
- On this graph both are `O(E)` per update.  The factor-of-two operator count
  for the extragradient arm must be reported rather than hidden in `O(E)`.

No reverse tape is used in population decoding.  A full fixed-depth backward
test may retain `O(T(n+2E))` values or use recomputation; that test is source
validation, not population work.

## Source and correctness gates

No population frame may open until all gates pass:

1. five-point finite differences of the normalized objective and all
   `u`, `v`, and `y` partial derivatives, including exact zero coordinates and
   two zeros in one check;
2. dense leave-one-out enumeration against the zero-safe prefix/suffix path;
3. an independent one-update oracle for both `P` levels and both `B` levels;
4. exact consensus initialization for `P=1`;
5. one-step analytical directional derivative or pullback against central
   finite differences;
6. complete depth-five and depth-100 finite-map derivative checks on small
   stable graphs where implemented;
7. poisoned-scratch and interleaved `A/B/A` replay tests;
8. exactly 100 updates even when the initial hard readout is parity-valid;
9. finite-state stress at LLR values `-20,0,20`;
10. exact primary/replay equality of every terminal scientific-state field
    and its canonical hash;
11. linear sparse-work counters;
12. static and dynamic rejection of projector, BP, normalized-min-sum,
    transmitted-word, and syndrome-dependent stopping calls in the candidate.

Failure of any required gate prevents population activation.  Timing and
allocation are measured separately for each pass.  `Sys.maxrss()` is sampled
after each pass as a process-lifetime maximum, not claimed as an isolated
per-pass peak.  Telemetry is not a member of deterministic scientific-state
equality.

## Candidate, commit, and scorer boundary

For every primary and replay case, the candidate records:

- arm, SNR, frame, and all input hashes;
- fixed update count and stop reason `update_cap`;
- terminal soft, unconstrained-coordinate, local-state, multiplier,
  hard-readout, and canonical scientific-state hashes as applicable;
- exact replay equality;
- normalized objective components, gradient infinity norms, fractionality,
  saturation count, product-parity sum, tie count, syndrome weight, and
  parity-valid flag;
- for `P=1`, consensus RMS, replica product cost, and multiplier RMS;
- separately measured wall time and allocated bytes for each pass, plus the
  process-lifetime maximum resident-memory sample observed after each pass.

The candidate artifacts for all four arms are committed and hash-bound before
the scorer may compare a hard output with the transmitted word.  The scorer
then adds coded-bit errors, information-bit errors, exact-word recovery,
wrong-valid-word status, and the partition into tie, exact word, wrong valid
word, and parity-invalid output.

## Frozen predictions

These predictions are registered before any new population case opens:

1. `1100`, ordinary smooth product descent with binary attraction, recovers
   `0/200` exact words at 1.5 dB.
2. At 1.5 dB, persistent state improves information BER for at least one
   matched `B` pair (`1010` versus `1000`, or `1110` versus `1100`).
3. No new `G=1,E=0` cell reaches `190/200` exact recoveries at 1.5 dB.
4. No cell emits a wrong parity-valid word or an exact-zero readout tie.

Every prediction may be falsified.  A recovery of at least `1/200` for `1100`
falsifies prediction 1; `190/200` or more at 1.5 dB falsifies prediction 3.

## Analysis and reporting

For each arm and SNR, report:

- information and coded BER with denominators `200*5100` and `200*10200`;
- exact transmitted-word recoveries out of 200;
- parity-valid, wrong-valid, parity-invalid, and tie counts;
- terminal diagnostic medians and runtime/resource summaries;
- first tested SNR with at least `190/200` recoveries, without interpolation.

At 1.5 dB, report the paired `B`, `P`, and `B:P` recovery contrasts within
this new `G=1,E=0` slice.  Any bootstrap uses 10,000 joint frame resamples with
seed `2026111102`.

The old `G=0` aggregate may be imported for a visibly labelled descriptive
overlay only.  Required retained hashes are:

- old strict scored frames:
  `10c56287a839b78dcabb56b0498b26b33d016f8e928b758da2d7db70fb9cf4b9`;
- old strict aggregate:
  `bb228fcff033f2522ec77241427f6af0baec4004f31e56b50df2115c55d01b85`.

## Interpretation boundary

The old `G=0,E=0` rows use a finite squared distance to the parity polytope;
the new `G=1,E=0` rows use an unsquared product penalty in tanh coordinates.
Their coordinates and solvers also differ.  Therefore the overlay does not
estimate a `G` main effect, and this study must not report a `2^4` factorial
interaction.

Within the new slice, `B` is the cleanest switch because the schedule and
state architecture are shared at each `P` level.  `P` changes both the state
space and the solver from one-scalar descent to a lifted primal-dual map, so a
measured `P` effect is a bundled architectural effect.

Failure of these four frozen executions closes only these objectives,
coordinates, updates, schedule, and 100-update budget.  It does not prove that
all smooth product decoders fail, and it does not close smooth exact-support
methods under a different definition of `E`.

## Activation and wall limit

The fresh output directory is

`/home/gabiel/Documents/GitHub/bp-gd-runs/rq3-gbpe-g1-product-awgn-001-20261111`.

After the source gates pass, the activation revision of this card must insert
the exact card, solver, runner, test, analysis, imported-input, and environment
hashes into `frozen_manifest.toml`.  The launch is single-threaded Julia with
`OPENBLAS_NUM_THREADS=1` and `OMP_NUM_THREADS=1`.  The fail-closed scientific
wall limit is 10,800 seconds.  A wall, nonfinite-state, source-drift,
input-hash, replay, or missing-case failure retains partial artifacts but does
not publish a complete comparison.

