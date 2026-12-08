# R3-REBECCA-EXACT-OUTER-SCHEDULE-DIAGNOSTIC-001 — terminal result

## Decision

No exact outer-schedule candidate has a credible path to the launch gate on
the retained evidence. No new solver was implemented, no Red frame or truth
was opened, and no campaign was launched.

The fused fast-moment Newton kernel is still the strongest exact
schedule-preserving implementation candidate and is worth one integrated
anchor measurement before declaring the exact implementation exhausted. It
does not, however, make an outer-schedule launch plausible: Amdahl projections
from the sampled profile remain between 10.22 and 17.13 seconds per frame,
well above both thresholds.

## Why the exact schedule costs 12 belief solves

For locally consistent beliefs $b\in\mathcal L$, bit means $m(b)$, and
channel response $C$, the retained objective has the form

\[
  F(b,C)=F_{\mathrm{Bethe}}(b)+\Phi(C,m(b)).
\]

At exact outer update $k$, CCCP constructs the touching majorizer

\[
  U_k(b)=U(b\mid b^k,C^k),\qquad
  U_k(b)\ge F(b,C^k),\qquad U_k(b^k)=F(b^k,C^k),
\]

then solves

\[
  \widehat b^{k+1}=\arg\min_{b\in\mathcal L}U_k(b)
\]

to the retained marginal-consistency tolerance. Only after that exact belief
solve does the receiver update $C$. The next majorizer depends on the newly
accepted bit/check probabilities, so later exact tangents cannot be evaluated
or fused before the preceding state exists.

The authenticated hard-word syndromes after the 12 accepted tangents were

```text
1699, 1355, 1140, 943, 742, 573, 446, 274, 136, 37, 2, 0
```

CRC happened to be valid from update 9 onward, but the parity certificate did
not pass until update 12. Lowering the outer limit therefore does not preserve
the output certificate.

## Candidate audit

### Exact channel-block minimization

For fixed beliefs, the physical term is quadratic in the complex channel. An
exact block update would solve the normal equation

\[
  H_C(m)\,\operatorname{vec}(C)=r_C(m),
\]

instead of the current diagonally preconditioned descent direction

\[
  \Delta C=-D_C^{-1}\nabla_{\bar C}\Phi,
\]

followed by Armijo acceptance. This cannot change the first belief solve,
because the channel block is called afterward. In the sampled profile the
complete channel step was only 85 of 34,767 samples (0.24%). In the unprofiled
trace, channel moves supplied 1,665.012 of the 24,545.181 total objective
decrease (6.78%); 1,394.074 of that channel decrease (83.73%) occurred in the
first update, leaving only 270.937 across updates 2--12. Every current channel
step accepted a full step with zero backtracks.

An exact channel normal-equation solve could improve the channel block, but
the retained blocker is eleven further belief tangents, not channel-kernel
time or failed channel descent. It has no measured causal basis for an
eleven-fold frame reduction, so implementing it for this speed gate would be
noncausal.

### Safeguarded outer extrapolation

A convex combination of two feasible belief states preserves normalization,
parity support, and marginal consistency. Over-relaxation beyond the segment
can be guarded for positivity and fixed-objective decrease. However, an outer
Anderson, SQUAREM, quasi-Newton, or secant step requires at least two distinct
exact map evaluations.

One-map extrapolation from the uniform initialization cannot certify this
anchor. Since $m^0=0$, every positive step on the first direction has

\[
  m(\alpha)=m^0+\alpha(\widehat m^1-m^0)=\alpha\widehat m^1,
  \qquad \alpha>0,
\]

and therefore the same hard signs and the same syndrome 1699 as the first
accepted state. The first two retained exact maps already consumed
4.539374 seconds. Even applying the fused kernel's optimistic 6.433084x
synthetic component ratio to the entire 30.82% sampled analytic-Newton region
projects those two maps to 3.357814 seconds. This is a diagnostic Amdahl
projection, not an end-to-end timing claim, but it already exceeds both launch
thresholds before extrapolation, objective checks, or channel work.

### Fewer or inexact inner updates

One coordinate/message sweep per outer update does not satisfy the retained
marginal residual and touching-bound certificate. The exact coordinate attempt
was already slower than the Newton route, while the single-loop persistent
message schedule is the separately retained Route-2 mechanism. Calling that
schedule REBECCA would change the solver contract and duplicate RED-SP rather
than accelerate exact CCCP.

A direct indefinite Newton solve of the unsplit Bethe KKT equations would be a
different nonconvex solver. No retained result shows a monotone feasible step,
a valid hard word, or an order-of-magnitude timing gain from that operation;
generic solver substitution is not a causal speed candidate under the
anti-circularity gate.

## Fused exact-kernel extrapolation

The authenticated unprofiled call took 22.404596455 seconds for 2,024 payload
bits. The sampled profile assigned 30.82% to the analytic Newton bound and
64.40% to the whole CCCP decode. The new exact fused kernel measured 4.237604x
on an ordinary protocol-scale synthetic Newton system and 6.433084x on an
explicitly synthetic late-Newton right-hand-side stress case.

Using

\[
  T_{\mathrm{new}}=T_{\mathrm{old}}\left[(1-s)+\frac{s}{r}\right],
\]

gives:

| Extrapolation | Projected frame time |
| --- | ---: |
| Replace the 30.82% analytic region at 4.237604x | 17.128981 s |
| Replace the 30.82% analytic region at 6.433084x | 16.572873 s |
| Unrealistically accelerate the entire 64.40% CCCP decode at 6.433084x | 10.218905 s |

The last row deliberately credits the component speedup to code it does not
replace; it is an unrealistically optimistic stress projection, not a
prediction. The kernel
also implies about 0.87--0.99 seconds for 99 synthetic evaluate--assemble--PCG
directions alone, before the 12 tangent setups, extra line-search evaluations,
coordinate warm sweeps, exact pattern oracles, allocations, channel work,
acquisition, and hard certificates.

The first retained exact outer update alone took 2.605725 seconds and ended at
syndrome 1699. The fused-kernel share projection lowers it only to about
1.99 seconds; a second exact map is still mandatory before any history-based
outer accelerator can change the hard-sign pattern. Thus kernel integration
is a legitimate exact measurement, but neither it nor an exact schedule
change is presently credible for the launch gate.

## Evidence and claim boundary

- Authenticated unprofiled trace:
  `experiments/rebecca_speed_s2_002/results/warmstart_anchor_20261124T151013Z/measured/trace.bin`
  (SHA-256 `fa5f7033388b68f690fe33c1017882bb334da8255c6e5585df70a2ed44d9ef06`).
- Sampled exact profile and terminal interpretation:
  `experiments/rebecca_exact_profile_001/`.
- Fused exact-kernel tests and timings:
  `experiments/rebecca_fast_moment_newton_001/`.

This diagnostic does not prove that no future exact nonconvex algorithm can
solve the objective quickly. It establishes the narrower operational result:
none of the audited exact channel or CCCP schedule changes has evidence
capable of closing the current gate, and the only retained gate-passing
BP-like schedule is a separate Route-2 receiver, not exact REBECCA.
