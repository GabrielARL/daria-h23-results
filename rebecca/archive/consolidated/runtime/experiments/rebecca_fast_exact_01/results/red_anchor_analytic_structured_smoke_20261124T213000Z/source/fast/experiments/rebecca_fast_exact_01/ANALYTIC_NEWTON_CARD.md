# R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001

Status: implementation and paired speed comparison authorized by the user's
request to make REBECCA faster and compare it apples to apples with retained
REBECCA.

## Classification

This is an implementation-only solver change inside the pure temperature-one
REBECCA objective.  It retains Newton--PCG but replaces parity-pattern sums in
ordinary dual evaluations, line searches, gradients, and Hessian construction
with exact signed sum-product log partitions and moments.  One legacy pattern
materialization per belief block remains as the unchanged feasibility,
objective, and probability acceptance oracle.

This is distinct from `R3-REBECCA-EXACT-COORD-SPEED-001`, whose exact cyclic
coordinate warm-up reached only four accepted Red outer updates before its
120-second limit.  That stopped result may not be called a speedup.

## Frozen mechanism

- Objective, feasible beliefs, channel tensor, CCCP outer bound, channel step,
  initialization, tolerances, hard-word certificate, and 120-second call limit
  are identical to retained pure REBECCA.
- Baseline inner solver: the frozen centered Newton--PCG implementation with
  enumerated conditioned-parity patterns.
- Candidate inner solver: the same Newton--PCG schedule and PCG tolerance, with
  exact sum-product parity log partition, marginals, and covariance.  Centered
  values are evaluated directly relative to the same fixed reference word.
  For every check with nonzero fields, the exact covariance is retained as a
  diagonal plus signed rank-one block.  Hessian products and the
  Sherman--Morrison block preconditioner therefore cost linear rather than
  quadratic work in check degree; a dense exact fallback handles zero fields
  and unsafe shifted diagonals.
- The analytic check and Hessian workspaces are allocated once per frame and
  reused across accepted outer updates.  This changes neither multiplier
  persistence nor any numerical stopping or acceptance rule.
- The candidate may not fall back to enumerated Newton, BP, min-sum, decoder
  derivatives, truth-dependent selection, or multiplier resets.

## Correctness gates

1. Analytic raw and centered values, gradients, check means, covariance blocks,
   and Hessian products agree with pattern enumeration on both parity signs,
   zero/random/concentrated fields, and zero/positive channel diagonals.
2. Analytic and retained Newton reach the same frozen tangent solution and the
   legacy candidate oracle passes the original marginal, probability, touching
   bound, and objective-decrease tests.
3. Existing retained REBECCA tests remain passing.
4. Every full Red call reaches the same certified zero-error word without BP,
   min-sum, fallback decoding, or a changed outer/channel rule.
5. The structured Hessian product agrees with the dense covariance product,
   and applying the structured preconditioner solves the same shifted local
   covariance system to the registered residual tolerance.

## Paired benchmark

Use the authenticated `p05-snr10-red1-h1-f36` corrected waveform and graph.
Load the old v4 closure and candidate closure from separate source snapshots.
Warm one full call per arm, then run six alternating old--fast / fast--old
pairs with one Julia, BLAS, FFTW, and OMP thread.  Record end-to-end and solve
time, allocations, GC/compile time, accepted outer updates, Newton/PCG work,
analytic versus pattern evaluations, objective, residual, certificate, and
payload hash.  Truth is read only after both arms' measured outputs are saved.

The primary result is the median paired old/candidate time ratio.  A passing
single-anchor comparison supports same-case implementation equivalence and a
measured solver speed ratio only.  It does not establish BER equivalence,
population speed, or elimination of all stored pattern tables.

The speed verdict additionally requires median end-to-end and solve ratios
above one, the candidate faster in at least five of six pairs, and no increase
in median allocated bytes.  Numerical equivalence and speed success are
reported separately.
