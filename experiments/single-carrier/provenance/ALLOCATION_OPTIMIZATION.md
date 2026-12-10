# Julia allocation optimization

This records the allocation-optimization stage before the subsequent runtime
work. Current runtime and allocation measurements are in
`DECODE_SPEED_OPTIMIZATION.md` and `results/decode_speed.toml`.

The user requested allocation optimization in the single-carrier package. Numerical operations, update order, tolerances, stopping rules and receiver names are preserved.

The benchmark uses the same 10,200-bit code and 2,024-bit payload as the demo, at 25 dB. Each row is the median of six warmed fresh decodes, with a prepared frame plan, alternating receiver order, one Julia thread and one BLAS thread. Setup and compilation are excluded. MB means 1,000,000 bytes.

| Case | Before (MB) | After (MB) | Fewer bytes | Allocation count before / after |
| --- | ---: | ---: | ---: | ---: |
| DARIA default (one outer update) | 126.33 | 66.69 | 47.2% | 193,183 / 62,395 |
| REBECCA default (two channel solves) | 113.90 | 62.19 | 45.4% | 153,934 / 41,843 |
| DARIA forced 50 updates | 1002.86 | 643.19 | 35.9% | 1,713,709 / 68,569 |
| REBECCA forced 3 + 3 message iterations | 113.90 | 62.19 | 45.4% | 154,055 / 41,849 |

The coordinate and robust objective hot loops allocate zero Julia heap bytes after warm-up. Large arrays use owned heap buffers; concrete scalar and temporary computations allow Julia/LLVM to choose register or stack placement. The reported totals measure cumulative allocated bytes, including SuiteSparse allocation accounting. Native factorization and solve workspaces remain.

Storage changes:

- Cache fixed parity incidence in `FramePlan`; initialize replicas, duals and messages afresh for each decode.
- Own symbol, energy, likelihood, channel-solution and residual scratch within each decode.
- Cache temporal coefficient pairs and retain independent frozen stage weights.
- Reserve sparse triplet capacity and reuse small row buffers without changing insertion or reduction order.
- Locate CSC entries through sorted-column searches and use a dense global-to-local index map.
- Use a concrete-factor function barrier, native `ldiv!` and `mul!`, direct CRC checks and independent flat message snapshots.

All 852 regression assertions passed with exit status 0. Original vendor files match all 25 recorded upstream hashes. Baseline comparisons require exact decisions, channel coefficients, soft values, likelihoods, messages, objective traces and work counters, both with early stopping and forced full budgets. The regression suite also checks 1/3/5-tap channels, CSC structure, CRC rejection, scratch ownership and allocation limits.

Reproduce from this folder:

```bash
julia --project=. test/runtests.jl
julia --startup-file=no --threads=1 --project=. scripts/benchmark_allocations.jl
```

Detailed measured values: `results/allocations.toml`. The retained adapter is under `provenance/baseline_before_allocations/`.
