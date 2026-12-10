# Algorithmic speed optimization

This records the stage before the subsequent decode-speed pass. Current
measurements are in `DECODE_SPEED_OPTIMIZATION.md` and `results/decode_speed.toml`.

This stage compares against the immediately preceding allocation-optimized implementation. Both process the same full 10,200-bit code and 2,024-bit payload at 25 dB. Results are medians of eight warmed fresh decodes with alternating order, one Julia thread and one BLAS thread. Frame preparation and compilation are excluded.

Environment: Julia 1.12.6, x86_64-linux-gnu, CPU target haswell.

| Case | Before (ms) | After (ms) | Speedup | Before / after allocated MB |
| --- | ---: | ---: | ---: | ---: |
| DARIA default (one update) | 55.43 | 45.98 | 1.21x | 66.69 / 43.99 |
| REBECCA default (two channel solves) | 66.67 | 55.65 | 1.20x | 62.19 / 39.49 |
| DARIA forced 50 updates | 1532.96 | 1306.78 | 1.17x | 643.19 / 396.24 |
| REBECCA forced 3 + 3 message iterations | 81.15 | 68.37 | 1.19x | 62.19 / 39.49 |

Changes:

- Construct the causal channel graph directly in sorted CSC order, removing both triplet-assembly layers and pointer searches. Numerical refill and AMD factorization retain their original order.
- Cache DARIA bit-quadratic connectivity from the second update. Refill numeric entries in native duplicate-sum order and compact exact zeros in native CSC order. The first update uses the native path.
- Reuse coordinate-objective predictions and symbol moments when computing robust objective energies and surrogates. Standalone coordinate evaluation also fills these reusable energies.

The objectives, model, update operator, numerical tolerances, 50-update DARIA budget, mandatory two REBECCA channel solves, 3 + 3 message budget, CRC and stopping rules are unchanged. No approximate solve or terminal decoder was introduced. All four paired benchmark cases were accepted and recovered the payload without errors.

All 1,419 regression assertions passed with exit status 0. Tests cover exact CSC arrays and reductions, numeric zero disappearance/reappearance, 1/3/5 taps, 2/3 blocks, zero smoothness and coupling terms, factor matrices, cache metadata, fallback assembly, fused energies, scratch ownership and complete receiver trajectories. Decisions, channels, likelihoods, messages, objective traces and work counters match the retained implementation bitwise on the checked cases.

Compare the current source against this stage's earlier reference:

```bash
julia --project=. test/runtests.jl
julia --startup-file=no --threads=1 --project=. scripts/benchmark_speed.jl
```

Detailed paired timings and allocation measurements are in `results/speed.toml`. The CPU profile of the preceding source is in `results/speed_profile_before.txt`; `scripts/profile_speed.jl` reproduces that profile. Timings describe the fixed synthetic test frame on this machine.
