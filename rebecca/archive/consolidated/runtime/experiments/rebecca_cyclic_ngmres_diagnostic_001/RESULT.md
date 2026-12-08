# Cyclic N-GMRES synthetic diagnostic result

Date: 2026-11-25 (Asia/Shanghai)

This was a solver-only diagnostic for the unchanged exact REBECCA CCCP
tangent.  It did not load a Red recording, decode a receiver frame, or launch
a campaign.

## Correctness

Command:

```text
env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  julia --project=. --startup-file=no \
  experiments/jade_awgn/test_bethe_cccp_cyclic_ngmres.jl
```

All 204 checks passed.  They cover ordinary and centered dual arithmetic,
saturated fields, agreement with analytic Newton, monotone accepted objective
values, the fixed synthetic sweep gate, cache reuse, timeout behavior, and
zero BP, min-sum, decoder-derivative, and fallback-output counters.

## Preregistered 96-bit synthetic gate

The regular `(3,6)` graph had 96 bits, 48 checks, and 288 edges.  Over 31
alternating warmed calls, the median results were:

| Solver | Complete sweeps | Pattern residual | Median time |
| --- | ---: | ---: | ---: |
| Exact cyclic coordinate | 19 | `4.98862801068e-9` | `4.901385 ms` |
| Exact cyclic N-GMRES | 10 | `4.50787085438e-9` | `3.167935 ms` |

The final dual values and bit means agreed within the registered tolerances.
The candidate used 1.90 times fewer full sweeps and was 1.547 times faster on
this small synthetic tangent.

## Protocol-scale synthetic diagnostic

The unchanged algorithm was then tested on a fully synthetic graph with
10,200 bits, 7,452 checks, and 36,012 edges.  No receiver input or measured
waveform was used.

| Kernel or solve | Result |
| --- | ---: |
| One exact cyclic sweep | `27.483079 ms`, `0` allocated bytes |
| One exact fast analytic dual evaluation | `8.785614 ms`, `0` allocated bytes |
| One enumerated-pattern oracle evaluation | `8.912924 ms`, `0` allocated bytes |
| Pure cyclic coordinate, 200-sweep cap | `8.504599 s`, residual `1.19308493071e-6`, iteration limit |
| Cyclic N-GMRES | `5.200673 s`, 99 sweeps, residual `9.77676303804e-9`, converged |

The full N-GMRES call allocated 59,600 bytes after compilation, accepted 97
accelerated steps, reset its history twice, and used one enumerated-pattern
safeguard when the two exact partition implementations differed at the ulp
level.  The pure coordinate call allocated 6,868,544 bytes.

## Verdict

The causal convergence hypothesis passed: nonlinear preconditioning by a full
ordered sweep made N-GMRES converge where 200 unaccelerated sweeps did not,
while preserving the exact objective and final pattern oracle.  It is not a
launch-speed solution by itself.  One synthetic tangent still took 5.20
seconds, already above the two-second whole-frame gate before any channel step
or additional CCCP outer tangent.  Therefore this diagnostic does not
authorize a Red anchor or campaign.

## Source hashes

```text
2465f9514c560dad0bc2aa979212856329c94e34a1a6b1e3963210a345eeeed1  experiments/jade_awgn/bethe_cccp_cyclic_ngmres.jl
02aba65eefa61133c8b58b973c02a4d7da6a92b6a8f743fc64bc0845a1f5e94d  experiments/jade_awgn/test_bethe_cccp_cyclic_ngmres.jl
507f186bc99329f87d5053c7324c3da68c9763bea9294d2f8fbdd227e0f253ae  experiments/rebecca_cyclic_ngmres_diagnostic_001/EXPERIMENT_CARD.md
d03c870e937000e63c3b0d548304034e20dd671310703c20241851719683c829  experiments/rebecca_cyclic_ngmres_diagnostic_001/benchmark_synthetic.jl
eea6db5e47d507c135a01da0b74e2e85b4301695acdc5234b7ae130d5585dc43  experiments/rebecca_cyclic_ngmres_diagnostic_001/benchmark_protocol_scale_synthetic.jl
```
