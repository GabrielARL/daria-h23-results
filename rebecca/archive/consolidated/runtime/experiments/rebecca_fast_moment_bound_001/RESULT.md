# Result: R3-REBECCA-FAST-MOMENT-NEWTON-BOUND-001

## Correctness

All 54 focused checks passed. On small graphs the candidate and retained
analytic Newton solver converged to matching multipliers, objective, gradient,
bit log probabilities, means, and enumerated check probabilities. The suite
covered ordinary and centered arithmetic, nonzero bit diagonals, an exact-zero
dense fallback, and one-step in-place multiplier persistence.

## Complete protocol-scale bound

The deterministic graph had 9,492 bits, 7,452 checks, and 36,012 Tanner edges.
Both solvers started from the same multiplier vector and base field, used one
coordinate warm sweep and `gradient_tol=1e-8`, and were measured in eight
alternating-order calls after two warmups.

| Solver | Newton steps | Dual evaluations | Hessian products | Median | Minimum | Allocation |
|---|---:|---:|---:|---:|---:|---:|
| Retained analytic nested | 6 | 8 | 54 | 373.344001 ms | 365.989237 ms | 2,595,368 B |
| Fast moment + Schwarz 8:1 | 5 | 7 | 22 | 136.790594 ms | 131.290774 ms | 1,056 B |

The complete-bound median speedup was **2.729310x**. The candidate reduced the
Hessian products from 54 to 22 and allocation by about 2,458x. It converged
with infinity-norm gradient `1.782241743e-9`; the retained solver reached
`4.985544616e-11`. Their final objectives differed by
`5.456968211e-11`, and their maximum multiplier difference was
`2.682478181e-9`.

The last candidate evaluation reported 7,439 structured fast checks and 13
exact fallback checks. No line-search backtrack was needed in this synthetic
case.

## Interpretation

This closes the gap between an isolated-kernel gain and a complete convex
bound: the exact fused implementation remains materially faster under the full
stopping, line-search, warm-sweep, and pattern-oracle schedule. It is still not
an authenticated frame measurement. The synthetic bound needed five Newton
steps, whereas the retained Red anchor needed 99 steps over 12 outer bounds;
those counts and field distributions are not interchangeable.

The minimal coupled hook is a new inner-solver branch that passes the existing
`lambda`, `base_field`, `DualWorkspace`, exact acceptance callback, centered
reference, deadline, warm-sweep count, and one graph-owned cache to
`fast_moment_newton_bound!`. No objective or outer guard needs to change.

`max_inner=1` is technically valid and preserves the multiplier vector across
calls, but one Armijo-accepted Newton step is not the same as one accepted
CCCP outer step. Under the unchanged outer residual tolerance, an early
one-step result will normally be rejected and rolled back; persisting it after
that rejection would be a schedule change, not a speed-only integration.

Environment: Julia 1.12.6, one Julia/BLAS/OpenMP thread, Intel Core i3-4100M,
logical CPU 3. An unrelated one-thread production Julia process and desktop
activity were present, so the same-process ratio is stronger evidence than
the absolute milliseconds.

Source hashes:

```text
d2ec39dfa171705c742c8df9ca0f5184f7aeaf9a26e387ede6b324763bb44698  bethe_cccp_fast_moment_newton_bound.jl
88655493b6cba658d69f17bd3a27abc1caf3c613e49f8bf8e48d4d90bfb4a219  test_bethe_cccp_fast_moment_newton_bound.jl
8a8b2a5a6b7e85cf00d341a2edbc6f7d6f8fea004da2447eb22c35669f95c5ef  benchmark_bethe_cccp_fast_moment_newton_bound.jl
```

No Red data, BER result, or launch authorization follows from this result.
