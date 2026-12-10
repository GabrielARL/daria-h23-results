# Decode speed optimization

This pass compares the current package with the source retained immediately before this request in `baseline_before_decode_speed/src/`. Both process the same 10,200-bit code and 2,024-bit payload at 25 dB. Each timing covers a complete fresh decode with its traces, certificates and work audit. Frame/observation preparation and compilation are excluded.

Results are medians of eight warmed pairs in one process, with alternating order, one Julia thread and one BLAS thread. Environment: Julia 1.12.6, x86_64-linux-gnu, CPU target haswell. Other pre-existing work on the machine remained running; raw paired samples are retained.

| Case | Before (ms) | After (ms) | Speedup | Before / after allocated MB |
| --- | ---: | ---: | ---: | ---: | ---: |
| DARIA default (one update) | 50.56 | 48.55 | 1.04x | 43.77 / 43.89 |
| REBECCA default (two solves, one message iteration) | 57.00 | 49.92 | 1.14x | 39.27 / 36.85 |
| DARIA forced 50 updates | 1338.73 | 1074.50 | 1.25x | 396.02 / 271.45 |
| REBECCA forced 3 + 3 message iterations | 67.90 | 54.20 | 1.25x | 39.27 / 36.85 |

The one-update DARIA timing shows a small reduction amid sample variation. Its new retained conversion adds about 122 kB to total allocations. Repeated updates avoid rebuilding CHOLMOD storage: the 50-update run allocates 31.5% fewer bytes. These are cumulative allocated bytes, including native solver workspaces, rather than peak memory measurements.

Changes:

- Retain the CHOLMOD matrix conversion within each decode. Refresh values while preserving its graph, exactly real diagonals and the original AMD ordering; keep every symbolic/numeric factorization and solve counter. Copy only the active CSC prefix, including for matrices with spare storage.
- For validated causal geometry, assign each observation clique once before adding uncertainty, anchor, smoothness and temporal terms in native order. Generic geometry retains the preceding assembly path.
- Evaluate DARIA objective and fixed-weight surrogate from shared moments before and after the bit update. After the parity/dual update, recompute only the changed consensus term.
- Use the prepared flat Tanner incidence for REBECCA initialization, likelihood replacement and normalized-min-sum updates. Reuse the freshly computed syndrome at its certificate check.
- Reuse sample products in likelihood evaluation for one through eight FIR taps, keeping each target reduction in its original order. Larger channel maps use the original kernel. Warm likelihood workspace evaluation still allocates zero heap bytes.

The causal channel model, original source files, receiver names, robust weights, parity constraints, initialization, exact projections, majorized bit operator, numerical tolerances, CRC and stopping rules are unchanged. DARIA retains its 50-update budget; REBECCA retains exactly two channel solves and at most 3 + 3 message iterations. Trace collection remains enabled in both compared versions.

All 2,281 assertions in 24 regression groups passed. They cover native complete trajectories, objective/surrogate sharing, changed consensus terms, channel failure before parity updates, mixed check degrees and tied/signed-zero messages, likelihood boundaries and uncertainty, generic fallback, causal refills, complete cache metadata, factors, solves, GC ownership, complex diagonals and spare CSC storage. All four full-size paired cases recovered the payload with zero errors and matched decisions, channels, likelihoods, directed messages, objective traces, final state and work counters bitwise.

Reproduce from this folder:

```bash
julia --startup-file=no --threads=1 --project=. test/runtests.jl
julia --startup-file=no --threads=1 --project=. scripts/benchmark_decode_speed.jl
```

`results/decode_speed.toml` contains all timing samples, allocation totals and update counts. `results/decode_speed_tests.log` contains the successful suite. `scripts/profile_decode_speed.jl` reproduces the preceding-source CPU profile in `results/decode_speed_profile_before.txt`. The 12 reference source files have their own `baseline_before_decode_speed/SHA256SUMS`; the original package checksum manifest is also retained. These measurements describe one fixed synthetic frame on this machine.
