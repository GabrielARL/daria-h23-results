# REBECCA/RED-SP mechanism-equivalence audit

Date: 2026-11-25  
Attempt: `R3-REBECCA-RED-SP-EQUIVALENCE-AUDIT-001`  
Scope: read-only equation, implementation, provenance, and anti-circularity
audit. No receiver was run, no transmitted truth was opened, and no campaign
was launched.

## Binary recommendation

**Reuse `RED-SP-PAPERGRAPH-XFER-001` only as a clearly separated Route-2
persistent-sum-product curve. Do not implement or label another one-sweep
receiver as fast or inexact REBECCA under the current hypothesis.**

RED-SP is the already retained BP-inspired engineering approximation and has
already passed the requested speed scale on its registered 47-frame anchor.
It is not, however, the implemented solver of REBECCA's constrained CCCP
subproblem, and the current joint update is not literally the stationary
system of the same scalar objective. Calling its curve `REBECCA`, `fast
REBECCA`, or evidence for REBECCA objective descent would be scientific
rebranding.

## What is genuinely shared

Both implementations use:

- a three-response frequency-domain channel state;
- independent-QPSK symbol means and variances in the channel block;
- persistent edge-local scalar state (one equality multiplier per edge in
  REBECCA and two directed LLRs per edge in RED-SP);
- the exact finite-temperature check rule
  \(R_{c\to i}=2\operatorname{atanh}\prod_{j\ne i}
  \tanh(Q_{j\to c}/2)\); and
- a syndrome/known-bit/CRC hard-word certificate.

For a fixed channel and compatible unary fields, an interior sum-product fixed
point satisfies the KKT marginal equations of the ordinary Bethe problem.
This explains the shared check kernel and why the updates look alike. The
retained `R3-BETHE-KKT-SP-AWGN-001` result already tested this correspondence:
its KKT-labelled fixed-point path and native sum-product BP were bit-exact over
2,600 known-channel cases. That result also recorded marginal disagreement as
large as `0.9006791028658903` at parity-valid early stopping, so finite BP
execution was not a feasible Bethe optimizer.

## REBECCA mechanism fingerprint

State and domain:

- channel response \(C\);
- normalized bit beliefs \(b_i(\pm1)\);
- normalized check beliefs \(b_c(v_c)\), supported only on the residual signed
  parity patterns after fixed coordinates and parity implications are
  eliminated; and
- one multiplier \(\lambda_{ci}\) for every remaining bit/check marginal
  equality.

The authenticated p05 anchor's conditioned graph has 9,492 free bits, 7,452
checks, and 36,012 edges. Its feasible set is the local marginal polytope:
positivity, normalization, parity support, and equality between every bit
marginal and its corresponding check marginal.

At temperature one and `beta=0`, the implemented objective is

\[
F_R(C,b)=E_{\mathrm{fix}\,\sigma}(C,b)
+\sum_c\sum_{v_c}b_c(v_c)\log b_c(v_c)
-\sum_i(d_i-1)\sum_a b_i(a)\log b_i(a),
\]

where \(E_{\mathrm{fix}\,\sigma}\) is the independent-QPSK expected squared
residual, including symbol uncertainty, channel anchoring, and channel
smoothness, all evaluated with the fixed observation-noise variance.

The solver forms a touching CCCP bound, solves its convex dual until the
edge-marginal residual is at most `1e-7`, and accepts a belief state only when
normalization, feasibility, bound decrease, and original-objective decrease
all pass. It then takes a line-searched channel-descent step on the same
physical term. The multiplier state is transactional: it persists only after
an accepted feasible bound.

## The proposed \(B_i,\theta_{ci}\) sweep

Writing \(\theta_{ci}=-2\lambda_{ci}\), exact cyclic coordinate maximization
of one CCCP tangent gives

\[
(1+d_i)B_i+2D_{ii}
\left[\tanh(B_i/2)-m_i^{(t)}\right]
=L_i^{(t)}+d_iB_i^{(t)}+\sum_{c\in\partial i}R_{c\to i},
\qquad
\theta_{ci}=B_i-R_{c\to i}.
\]

For a fixed independent channel, \(D_{ii}=0\), reducing this to

\[
B_i=\frac{L_i+d_iB_i^{(t)}+\sum_cR_{c\to i}}{1+d_i},
\qquad \theta_{ci}=B_i-R_{c\to i}.
\]

Repeated sweeps to the residual tolerance are an exact alternative solver for
one REBECCA tangent. One sweep is not: it leaves bit/check marginals
inconsistent, removes the CCCP descent certificate, and becomes a persistent
edge fixed-point schedule. Thus cutting the inner loop to one sweep changes
the scientific mechanism from Route 3 to Route 2 even though the equations
were derived from the Route-3 tangent.

## RED-SP mechanism fingerprint

`RED-SP-PAPERGRAPH-XFER-001` stores \(C\), bit means, and one variable-to-check
and check-to-variable LLR per edge on the original 10,200-bit, 7,650-check,
43,350-edge paper graph. Fixed bits remain in that graph and are clamped with
finite message clipping.

Each of at most 40 updates performs:

\[
\begin{aligned}
R_{c\to i}^{\rm trial}&=\operatorname{SP}
   (\{Q_{j\to c}:j\ne i\}),\\
R_{c\to i}&\leftarrow \tfrac12R_{c\to i}
                 +\tfrac12R_{c\to i}^{\rm trial},\\
B_i&=L_i^{\rm cond}+\sum_cR_{c\to i},\\
Q_{i\to c}&=B_i-R_{c\to i},
\end{aligned}
\]

followed by one channel step and a likelihood refresh. Messages are initialized
once per frame and retained without reset. There is no check-belief array,
local-polytope residual tolerance, exact tangent solve, or common-objective
acceptance guard.

The current RED-SP unary field is also not REBECCA's fixed-noise gradient
field. For each target contribution, RED-SP divides by

\[
\sigma^2+\sum_{j\ne i}|H_j|^2\operatorname{Var}(S_j),
\]

whereas REBECCA obtains \(L_i^{(t)}=-2[\nabla_m
E_{\mathrm{fix}\,\sigma}]_i\) from an expected squared-error objective whose
denominator remains \(\sigma^2\). RED-SP's channel step reports and decreases
the fixed-noise expected-fit scalar, but its belief-dependent conditional
variance is used only in the message likelihood and is not part of that
reported scalar. The implementation trace also states that the reported
scalar excludes the Bethe entropy and consistency Lagrangian. Therefore the
configuration flag `unified_free_energy_consistent=true` is a profile label,
not a numerical proof that every RED-SP update descends REBECCA's objective.

## Anti-circularity classification

Closest retained attempts:

- `R2-PERSIST-SP-001`: the same persistent sum-product/channel schedule on the
  earlier regular Red graph;
- `R3-BETHE-KKT-SP-AWGN-001`: KKT-derived fixed-channel updates already shown
  bit-exact to native sum-product BP;
- `R3-REBECCA-EXACT-COORD-SPEED-001`: exact coordinate sweeps for every CCCP
  tangent, rejected for runtime;
- `R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002`: one exact coordinate warm sweep
  followed by Newton restoration of feasibility, still `22.404596455` s per
  authenticated frame; and
- `R3-REBECCA-EXACT-OUTER-SCHEDULE-DIAGNOSTIC-001`: concludes that one-sweep
  BP/min-sum-like schedules are a separate Route-2 mechanism.

Classification:

- Reusing RED-SP as a Route-2 curve is a retained protocol transfer, not a new
  receiver or a REBECCA result.
- Calling RED-SP an inexact REBECCA solver is **rebranding**: it hides the
  domain, channel-field, feasibility, and descent differences above.
- Implementing the proposed one-sweep CCCP-coordinate schedule under a new
  REBECCA label would be a nearby Route-2 operator variant. Its
  degree-dependent damping, conditioned graph, fixed-noise field, and
  \(D_{ii}\) root make it numerically distinguishable from RED-SP, but there
  is no registered causal reason that those differences should improve the
  retained low-SNR/valid-packet behavior. Under the anti-circularity gate it
  is not justified merely to obtain another fast curve.

## Existing speed evidence and permitted claim

The retained RED-SP p05, Red-1, hydrophone-1, 18 dB anchor completed all 47
frames with mean/median decode times `0.1417532844`/`0.080240499` s per frame,
well below two seconds and below one second per 1,000 payload bits. It had 10
payload errors in 95,128 bits and 40 exact frames. This is existing Route-2
anchor evidence, not a REBECCA timing or BER result.

Permitted description:

> a single-loop joint receiver with persistent per-edge sum-product updates
> and analytical channel-gradient updates

Do not call it exact descent, a feasible CCCP iterate, or a solver that has
been shown to minimize one common REBECCA objective. If a future experiment
specifically asks whether the fixed-noise one-sweep coordinate map improves
over RED-SP, it requires a new preregistered Route-2 card and a matched RED-SP
anchor; it must not inherit the REBECCA name or exact-objective claim.

## Provenance inspected

- Exact REBECCA live sources:
  `experiments/jade_red12/bethe_cccp_{coupled,receiver,physical}.jl` and
  `experiments/jade_awgn/bethe_cccp_coordinate.jl` under the consolidated
  runtime.
- RED-SP clean worktree: commit
  `706ea726c6bafaca2373780442c09a804d97876a`, with
  `src/core/persistent_edge.jl` SHA-256
  `3d2412ddbddc5da29830e81f3bbb97f45be264d1edd6a36fe99805a6c718a963`.
- The archived anchor copy has the same persistent-edge source hash.
- RED-SP card and terminal anchor:
  `/home/gabiel/Documents/GitHub/JadeJcade-worktrees/red-sp-speed-20261123/experiments/jade_red12/RED-SP-PAPERGRAPH-XFER-001.md`
  and
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/red-sp-papergraph-xfer-001/anchor/attempt-004/n1024-p05-red1-h1-snr18/`.
- Known-channel KKT/BP correspondence:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-bethe-kkt-sp-awgn-001/curve-v2/`.

