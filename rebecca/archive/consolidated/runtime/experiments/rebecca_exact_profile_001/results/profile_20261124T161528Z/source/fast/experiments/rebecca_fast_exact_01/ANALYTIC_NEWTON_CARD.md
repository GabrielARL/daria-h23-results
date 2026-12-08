# R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001

Status: terminal paired comparison passed on 2026-11-24.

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

## Terminal outcome

The six-pair alternating comparison passed every numerical, certificate,
no-hidden-decoder, source-integrity and speed gate.  The candidate was faster
in all six pairs.  Median paired old/candidate ratios were `1.42625494954774`
end to end and `1.426875440999769` for the solve phase; the observed paired
end-to-end ratios ranged from `1.3460240518652244` to
`1.6280689004255375`.  Median measured times were `73.9106773135` versus
`52.155277624` seconds end to end and `73.8216301202774` versus
`52.05009460449219` seconds in the solve phase.  Median allocation fell from
`609908960` to `545771056` bytes.

Both arms accepted 12 outer updates, returned the same zero-error payload hash,
and passed syndrome, known-bit and CRC checks in every call.  The maximum
terminal-objective difference was `1.2696473277173936e-6`; every BP, min-sum
and decoder-derivative counter remained zero.  The run was pinned to logical
CPU 0 with a separate single-thread Red-curve worker active, so these are
contended paired ratios rather than idle-machine latency measurements.

Artifacts are under
`results/red_anchor_analytic_structured_paired6_20261124T143600Z`.  The
`summary.toml`, `runs.csv`, `manifest.toml` and `completion.toml` SHA-256 values
are, respectively, `893e565ef2fa562fceea3cbd0d2a4202a42f86680eac254f1ad8f75638b9d239`,
`a969172410f03fa1db703c1b2ef3e9517375c08929704d3d82d3fca90625eae3`,
`1643807634c74c911e49b725f77afa0ac6b2d2c7aef0405cf2cd33d74166843f`,
and `49a0c892d117caedd29fb215495a1a7d0e3d191f5a848305908fabb4921c4785`.
