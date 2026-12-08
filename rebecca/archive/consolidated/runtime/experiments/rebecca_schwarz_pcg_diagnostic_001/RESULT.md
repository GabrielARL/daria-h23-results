# Exact check-plus-bit Schwarz PCG diagnostic result

Attempt: `R3-REBECCA-SCHWARZ-PCG-DIAGNOSTIC-001`  
Date: 2026-11-25  
Verdict: passed the focused exactness and synthetic linear-system speed gate;
eligible for integration testing, not a receiver or Red launch.

## What changed

Only the inverse used to precondition the unchanged shifted Newton system was
changed.  The retained exact check-block principal inverses were averaged with
exact shared-bit principal inverses.  Each bit inverse is a diagonal-plus-one-
rank-one Sherman--Morrison solve.  The resulting additive Schwarz operator is
symmetric positive definite.  It changes neither the dual objective, Hessian,
Newton direction at convergence, line search, CCCP outer update, nor receiver
certificate.

## Correctness

Command:

```text
env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  julia --project=. --startup-file=no \
  experiments/jade_awgn/test_bethe_cccp_schwarz_preconditioner.jl
```

All 360 assertions passed:

- 192 checks covered dense Hessian agreement, symmetry and positive
  definiteness of the Hessian and Schwarz inverse, every exact shared-bit
  block solve, zero allocation per warmed preconditioner application, and
  fixed-tolerance PCG agreement with a dense direct solution;
- 168 checks covered the retained inexact-Newton residual, descent, and direct
  solution comparison on additional loopy systems.

## Protocol-scale synthetic benchmark

Command:

```text
env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  taskset -c 1 julia --project=. --startup-file=no \
  experiments/jade_awgn/benchmark_bethe_cccp_schwarz_preconditioner.jl
```

The deterministic synthetic graph has 9,492 bit coordinates, 7,452 checks,
36,012 edges, maximum bit degree 10, and maximum check degree 5.  It matches
the authenticated anchor's coordinate counts but uses no Red input, payload,
graph file, received samples, or receiver state.  Nine warmed timings were
taken per arm.  A separate production Julia worker was active and could run on
the same four-core host, so these are disclosed contended kernel timings.

| Synthetic linear system | Check-block products | Schwarz products | Check-block median | Schwarz median | Median speed ratio |
|---|---:|---:|---:|---:|---:|
| Ordinary deterministic fields | 5 | 3 | 5.992 ms | 4.982 ms | 1.203x |
| Shared-bit-coupling stress | 8 | 5 | 9.114 ms | 7.695 ms | 1.184x |
| Shared-bit stress, late-Newton tolerance | 43 | 29 | 65.516 ms | 47.287 ms | 1.386x |

Every arm converged to its unchanged retained residual target.  The late-
Newton case reduced products by 32.6 percent.  Both whole-PCG calls allocated
1,441,336 bytes because the diagnostic deliberately constructs fresh direction
and scratch arrays for each timing; the warmed Schwarz application itself
allocated zero bytes.

## Interpretation and boundary

The omitted shared-bit coupling was a real source of PCG work on these
systems.  The exact two-family preconditioner reduces both Hessian products and
kernel time, with the largest measured median gain about 1.39x.  This is useful
but cannot by itself close an approximately 11x end-to-end launch-speed gap.
The result authorizes only integration/regression measurement of the unchanged
exact solver.  It is not a decoded frame, BER result, accuracy result, or Red
campaign authorization.

## Source and environment

- Julia 1.12.6; one Julia, BLAS, and OMP thread; logical CPU 1.
- Host CPU: Intel Core i3-4100M, two physical cores/four logical CPUs.
- Consolidated runtime is not a Git checkout, so no source commit is claimed.
- Implementation SHA-256:
  `654879003823b4bd3964f8ff3260ba28ddcc69ac6843122be75b007a21e6bca2`.
- Test SHA-256:
  `58a51c90a5fa33cef7c92f8a7d12fc9418d6566bec4889e7ae9f588ad63b046c`.
- Benchmark SHA-256:
  `12ada9693e529655f6b74d8a5dfeb2429c23a5b8730594985186866d4e4fd277`.
- Experiment-card SHA-256:
  `8a37c6ed86e65573266c4f1a0ed00a13065185277755cc70478120118071fd3f`.
