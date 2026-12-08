# R3-REBECCA-SCHWARZ-PCG-DIAGNOSTIC-001

## Classification

This is an exact linear-solver diagnostic inside the retained pure REBECCA
belief update.  It is not a receiver variant, a new objective, a channel-model
change, a BER experiment, or authority to launch a Red campaign.

## Mechanism fingerprint

- State and objective: unchanged temperature-one Bethe bit/check beliefs,
  conditioned parity support, persistent marginal-consistency multipliers,
  and the unchanged convex CCCP tangent dual.
- Outer operation: unchanged CCCP outer bound and Newton line search.
- Linear system: unchanged shifted exact dual Hessian.  Its edge-coordinate
  sparsity is the union of an exact covariance clique for every check and an
  exact rank-one clique for all edges incident on each shared bit.
- Baseline preconditioner: exact principal solve on each disjoint check block;
  shared-bit coupling is retained in the Hessian product but omitted from the
  preconditioner outside each block.
- Candidate preconditioner: equal-weight additive Schwarz.  It sums the exact
  principal check-block inverse and the exact principal shared-bit-block
  inverse, then scales by one half.  Every bit block is diagonal plus one
  positive rank-one term and is solved analytically.  The preconditioner is
  symmetric positive definite; it changes neither the Hessian nor the Newton
  solution.
- Forbidden operations: no BP, min-sum, decoder derivative, fallback word,
  truth-dependent selection, relaxed consistency tolerance, or changed output
  certificate.

## Closest retained attempts

- `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001` is the direct baseline.  It uses
  the same exact analytic Hessian but only check-block preconditioning.
- `R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002` exposed 3,272 Hessian products in
  99 Newton solves on its authenticated anchor; this diagnostic addresses that
  inner linear work only.
- `R3-BETHE-TERNARY-BLOCK-PCG-AWGN-002` used overlapping blocks on a different
  reduced ternary formulation and failed its frozen system.  It is not evidence
  for this Hessian, and this diagnostic must not be described as reopening or
  superseding that receiver attempt.

## Only causal difference and predicted diagnostic

The only change is that the PCG preconditioner now represents shared-bit edge
coupling as well as check covariance.  If the omitted bit cliques caused the
observed PCG work, the candidate must reduce Hessian products and wall time for
the same residual target.  If it does not, this additive construction is
closed; no receiver or Red run follows from it.

## Protocol fingerprint and gates

1. Small deterministic loopy graphs: materialize the unchanged shifted
   Hessian and both inverse operators.  Require symmetry and positive
   definiteness, agreement of the Hessian product with the dense matrix, a
   final linear residual at the requested tolerance, and agreement with the
   dense direct solution.
2. One deterministic synthetic graph with 9,492 bit coordinates, 7,452
   checks, and 36,012 edges, matching the authenticated conditioned-anchor
   dimensions but using no Red samples, payload, graph file, or receiver
   state.  Both arms receive the identical Hessian and right-hand side, one
   Julia/BLAS/OMP thread, warmup before timing, at most 200 PCG products, and
   the retained inexact-Newton residual rule.
3. Advancement requires fewer products and lower median PCG wall time than the
   retained check-block preconditioner, with equal solver status and a residual
   no larger than the arm-specific retained target.  Allocation is diagnostic.

No authenticated frame, decoded word, BER point, or campaign launch is part of
this diagnostic.
