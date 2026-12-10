**Partial snapshot: 5/36 validated complete cases; 6 receipts captured. No speed winner is declared.**

# DARIA S1/S2/S5/S6 isolated warm-decode latency

**Coverage: 5/36 valid complete cases.** Four measured repeats per variant/case; warmups excluded.

N=1024, rate=1/4; Red1–4 × H1–3 × pilots 2.5%, 5%, 15%. SNR 0, 18, 30 dB are Latin-assigned. Every solve uses 50 updates with early exit disabled. This is a representative screen, not a full BER campaign.

The primary timing includes the common frontend and complete decoder adapter. Capture reconstruction, source loading, immutable plans, scoring, and validation are excluded.

**This measures isolated warm-decode latency, not continuous campaign throughput.** Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. Their duration is recorded separately; natural GC inside the timed calls remains included.

The plan uses a `1600M` Julia heap hint and one Julia, BLAS, and FFTW thread. Each receipt must match these settings and the `full_gc_and_allocator_trim_before_each_arm` policy.

**No winner is declared:** coverage or validation is incomplete. The values below are descriptive results on the same valid cases for every variant.

| Variant | Geometric mean of case medians (ms) | Median (ms) | P90 (ms) | Speedup vs S1 [95% CI] | Allocated MiB | BER |
|---|---:|---:|---:|---|---:|---:|
| `speed_s6` | 2165.224 | 2368.542 | 2499.222 | 1.377× [1.171, 1.661] | 441.334 | 1.055777% |
| `speed_s5` | 2320.333 | 2231.907 | 2658.519 | 1.285× [1.213, 1.345] | 739.897 | 1.055777% |
| `speed_s2` | 2535.986 | 2495.402 | 2672.722 | 1.176× [1.109, 1.262] | 908.139 | 1.055777% |
| `speed_s1` | 2981.877 | 2987.750 | 3233.880 | 1.000× [1.000, 1.000] | 1618.951 | 1.055777% |

Each variant's BER uses **5 unique frames and 5,020 payload bits**. Timing repetitions are never counted as additional BER observations.

| Variant | Frontend median (ms) | Decoder median (ms) | Solver median (ms) | GC median (ms) |
|---|---:|---:|---:|---:|
| `speed_s6` | 7.022 | 2361.520 | 2354.931 | 9.042 |
| `speed_s5` | 6.705 | 2225.652 | 2219.182 | 27.697 |
| `speed_s2` | 5.739 | 2489.577 | 2482.835 | 31.435 |
| `speed_s1` | 5.713 | 2980.254 | 2973.058 | 126.338 |

Component medians are computed separately and need not sum to the median total. Solver time is contained within decoder time; GC time is contained within total time.

| Variant | Excluded pretrial GC/trim median (ms) | Live GC heap before (MiB) | JIT before (MiB) | RSS before (MiB) | Timed GC pauses / full sweeps / heap-limit full sweeps |
|---|---:|---:|---:|---:|---|
| `speed_s6` | 784.107 | 283.350 | 9.997 | 1076.818 | 26 / 0 / 0 |
| `speed_s5` | 681.300 | 300.450 | 9.997 | 1076.818 | 52 / 0 / 0 |
| `speed_s2` | 709.379 | 299.655 | 9.997 | 1077.154 | 80 / 0 / 0 |
| `speed_s1` | 712.133 | 302.440 | 9.997 | 1077.160 | 287 / 3 / 0 |

Pretrial memory values are medians of per-case medians. GC event counts sum all measured repeats and exclude warmups. RSS before a trial is not peak RSS. Allocator trim return values are retained in `summary.json` and the receipts; zero means no memory was released by that call.

Confidence intervals use 10,000 paired channel-block resamples (seed 20261210). The displayed intervals are nominal 95%; winner selection uses conservative family-wise 95% intervals across all six pairs.

## Pending or failed checks

- `cases/p15-snr18-red2-h3-f01.toml`: receipt status is warming: 

## Interpretation

- Warmups are excluded; four timing repeats contribute one BER frame per case.
- Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. This measures isolated warm-decode latency, not continuous campaign throughput.
- Pretrial GC/trim duration is reported separately; natural GC during the timed frontend and decoder remains included.
- The three SNRs are Latin-assigned across channel/pilot cases, not a full channel×pilot×SNR grid.
- Channel-block bootstrap is conditional on this screen; hydrophones within a Red capture may be correlated.
- Elapsed time describes the recorded machine/load; the existing campaign can cause contention.
- Allocation totals measure bytes allocated, not peak resident memory.

Source hashes, per-case medians, paired ratios, and coverage diagnostics are retained in `summary.json`.


## Reproduce this report

`receipts.tar.gz` contains 6 captured original `cases/*.toml` receipts,
including completed cases and any captured in-progress case. Only validated
complete cases contribute to the speed analysis. The archive uses sorted entries, zero
timestamps, and normalized ownership. Logs and received capture data are omitted.
`SHA256.json` records artifact hashes (excluding itself), receipt hashes, and the
source commit. The immutable plan's file hashes identify the executed source bytes.

From the repository root, extract into a new directory and rerun the analyzer:

```sh
mkdir replay-speed
tar -xzf experiments/receiver-compatibility-n1024/results/paper-speed-005/receipts.tar.gz -C replay-speed
python -c "import shutil; shutil.copyfile('experiments/receiver-compatibility-n1024/results/paper-speed-005/plan.toml', 'replay-speed/plan.toml')"
python -B experiments/receiver-compatibility-n1024/speed_analysis.py --input replay-speed
```

This recreates `replay-speed/summary.json` and `replay-speed/REPORT.md` without
Julia, raw captures, or internet access. Use the analyzer revision pinned in
`plan.toml`; the report creation timestamp will change when regenerated.
