# R3-REBECCA-SYMMETRIC-SCHWARZ-DIAGNOSTIC-001

- attempt ID: `R3-REBECCA-SYMMETRIC-SCHWARZ-DIAGNOSTIC-001`
- classification: internal exact-linear-solver diagnostic; not a receiver run,
  Red transfer, BER result, or new route
- mechanism fingerprint: unchanged pure temperature-one REBECCA Bethe/CCCP
  state and exact analytic shifted dual Hessian; PCG alone receives an exact
  symmetric multiplicative Schwarz preconditioner made from check-principal
  and bit-principal solves
- protocol fingerprint: deterministic synthetic graph matching the recorded
  Red anchor dimensions and degree-square totals (9,492 bits, 7,452 checks,
  36,012 edges, maximum degrees 14, bit-degree-square sum 407,292 and
  check-degree-square sum 200,098); one Julia/BLAS thread; logical CPU 1;
  unrelated one-thread OFDM campaign contention disclosed; no Red samples
  loaded
- closest retained attempt: `R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002` and the
  exact equal-additive check-plus-bit Schwarz diagnostic
- only causal difference: replace block-Jacobi check preconditioning with a
  palindromic sequence of exact local check and bit corrections, intended to
  reduce the retained 3,272 Hessian products
- blocking observation addressed: analytic Newton time is dominated by PCG
  Hessian products rather than objective evaluations or allocation traffic
- predicted diagnostic change: more than 3x fewer outer PCG products and more
  than 2x lower total PCG time than equal-additive Schwarz at the late-tolerance
  shared-bit stress point
- anchor and matched baseline: protocol-scale deterministic synthetic state;
  matched check-only and equal-additive preconditioners on the identical flat
  Hessian and gradient
- budgets: 200 unchanged PCG iterations; 7 timed repetitions for check-only,
  equal-additive and local palindromic sweep after warm-up; no parameter search
  after the primary timing comparison
- correctness gates: dense small-graph equality to the unchanged Hessian;
  numerical symmetry and positive definiteness; positive residual quadratic;
  exact PCG residual gate; zero allocation for a warmed application
- stop rule after failure: if total PCG time is not decisively more than 2x
  faster than equal-additive Schwarz, do not integrate or run Red and do not
  tune the ordering

