# R3-REBECCA-FAST-MOMENT-NEWTON-BOUND-001

## Question

Does the exact fused fast-moment Newton kernel remain faster when it solves a
complete convex CCCP belief bound, including warm sweep, repeated Hessian
builds, Armijo line searches, the `1e-8` convergence test, and the final
legacy-pattern oracle?

## Frozen candidate

- Same temperature-one exact dual objective and conditioned parity support as
  `analytic_sp_newton_bound!`.
- Exact fast parity moments, with the retained log-semiring dense fallback.
- Direct flat Hessian assembly from those already-computed moments.
- Fixed positive additive-Schwarz weight ratio bit:check = 8:1.
- Same PCG forcing rule and 200-product cap.
- Same Armijo coefficient `1e-4`, maximum 60 trials, rounding allowance,
  `1e-8` gradient tolerance, candidate-acceptance threshold, final
  legacy-pattern materialization, and maximum 80 Newton steps.
- One exact coordinate warm sweep in the protocol-scale benchmark, matching
  the retained authenticated speed attempt.

## Gates

1. On small graphs, match the retained analytic solver's converged
   multipliers, objective, gradient, bit/check beliefs, and pattern
   probabilities for ordinary and centered arithmetic, nonzero bit diagonals,
   and exact-zero dense fallback.
2. Demonstrate that `max_inner=1` performs one Armijo-accepted Newton update
   in place and that a second call starts from the retained multiplier vector.
3. On the deterministic protocol-scale synthetic graph, benchmark complete
   bounds from the same initial multipliers and base field, with one thread and
   alternating measurement order.

## Boundary

This is a synthetic exact-solver diagnostic. It does not call the coupled
receiver, does not test whether one Newton update passes the CCCP outer
feasibility guard, reads no Red input, and authorizes no campaign.

