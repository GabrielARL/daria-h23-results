# R3-REBECCA-FAST-MOMENT-NEWTON-KERNEL-001

## Question

Can one exact REBECCA Newton system be assembled directly from the exact
moments already produced by `FastParityMomentWorkspace`, while avoiding a
second coordinate-tree reconstruction and a second set of parity
transcendental evaluations?

## Candidate fixed before measurement

- The dual objective, conditioned parity support, bit response, Hessian, and
  Newton equation are unchanged.
- Safe parity checks transfer the already-computed exact
  diagonal-plus-signed-rank-one covariance.
- Numerical-safety fallback checks transfer the already-computed dense exact
  covariance.
- PCG uses positive additive Schwarz with the fixed weight ratio
  bit:check = 8:1. The weighting changes only the linear-system
  preconditioner, not the Newton operator.
- All Krylov vectors and all moment/Hessian buffers are reusable.

## Required gates

1. Match the retained analytic value, gradient, covariance, Hessian-vector
   product, and converged Newton direction on moderate structured fields.
2. Repeat the comparison with centered arithmetic, nonzero bit diagonals,
   and an exact-zero field that forces the dense covariance fallback.
3. On the protocol-scale synthetic graph (9,492 bits, 7,452 checks, 36,012
   edges), the complete evaluate, Hessian-build, and PCG call must allocate
   zero bytes after warmup.
4. Benchmark the complete candidate against:
   - retained analytic evaluation plus nested Hessian storage and check-block
     PCG; and
   - retained analytic evaluation plus flat Hessian storage and check-block
     PCG.

## Scope boundary

This is a deterministic synthetic kernel experiment. It reads no Red sample,
runs no receiver frame, measures no BER, and cannot by itself satisfy the
end-to-end launch gate. The explicitly labelled late-Newton stress case scales
the freshly evaluated linear-system right-hand side by `1e-4`; it is a PCG
stress diagnostic, not an observed dual iterate.

## Reproduction

From `rebecca/runtime`, with one Julia and BLAS thread:

```sh
JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  julia --startup-file=no --project=. \
  experiments/jade_awgn/test_bethe_cccp_fast_moment_newton.jl

JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  julia --startup-file=no --project=. \
  experiments/jade_awgn/benchmark_bethe_cccp_fast_moment_newton.jl
```

