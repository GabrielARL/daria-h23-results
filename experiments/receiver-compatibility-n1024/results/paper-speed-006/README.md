**Partial snapshot: 12/36 validated complete cases; 13 receipts captured. No speed winner is declared.**

# DARIA S1/S2/S5/S6 isolated warm-decode latency

**Coverage: 12/36 valid complete cases.** Four measured repeats per variant/case; warmups excluded.

N=1024, rate=1/4; Red1–4 × H1–3 × pilots 2.5%, 5%, 15%. SNR 0, 18, 30 dB are Latin-assigned. Every solve uses 50 updates with early exit disabled. This is a representative screen, not a full BER campaign.

The primary timing includes the common frontend and complete decoder adapter. Capture reconstruction, source loading, immutable plans, scoring, and validation are excluded.

**This measures isolated warm-decode latency, not continuous campaign throughput.** Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. Their duration is recorded separately; natural GC inside the timed calls remains included.

The plan uses a `1600M` Julia heap hint and one Julia, BLAS, and FFTW thread. Each receipt must match these settings and the `full_gc_and_allocator_trim_before_each_arm` policy.

**S6 / SPEED-02 (workspace ownership fix)** is registered as `speed_s6` in this run. It preserves the archived cost function and numerical equations while owning and releasing the CHOLMOD solve workspaces. The archive, ownership helper, and effective transformed source have separate pinned hashes. These timings do not describe the earlier implementation that lost native workspace handles.

**No winner is declared:** coverage or validation is incomplete. The values below are descriptive results on the same valid cases for every variant.

| Variant | Geometric mean of case medians (ms) | Median (ms) | P90 (ms) | Speedup vs S1 [95% CI] | Allocated MiB | BER |
|---|---:|---:|---:|---|---:|---:|
| S6 / SPEED-02 (workspace ownership fix) | 1867.484 | 1853.496 | 1971.805 | 1.691× [1.581, 1.809] | 442.633 | 0.813413% |
| speed_s5 | 2101.894 | 2103.432 | 2281.894 | 1.502× [1.390, 1.618] | 741.196 | 0.813413% |
| speed_s2 | 2447.087 | 2401.905 | 2931.838 | 1.290× [1.195, 1.376] | 909.437 | 0.813413% |
| speed_s1 | 3157.428 | 3188.190 | 3560.754 | 1.000× [1.000, 1.000] | 1620.262 | 0.813413% |

Each variant's BER uses **12 unique frames and 12,048 payload bits**. Timing repetitions are never counted as additional BER observations.

| Variant | Frontend median (ms) | Decoder median (ms) | Solver median (ms) | GC median (ms) |
|---|---:|---:|---:|---:|
| S6 / SPEED-02 (workspace ownership fix) | 5.254 | 1845.813 | 1839.505 | 8.116 |
| speed_s5 | 5.036 | 2098.502 | 2092.061 | 28.791 |
| speed_s2 | 5.524 | 2396.579 | 2387.675 | 37.685 |
| speed_s1 | 4.619 | 3183.083 | 3175.380 | 722.869 |

Component medians are computed separately and need not sum to the median total. Solver time is contained within decoder time; GC time is contained within total time.

| Variant | Excluded pretrial GC/trim median (ms) | Live GC heap before (MiB) | JIT before (MiB) | RSS before (MiB) | Timed GC pauses / full sweeps / heap-limit full sweeps |
|---|---:|---:|---:|---:|---|
| S6 / SPEED-02 (workspace ownership fix) | 676.658 | 127.503 | 10.057 | 975.377 | 83 / 0 / 0 |
| speed_s5 | 678.411 | 173.206 | 10.057 | 975.375 | 136 / 0 / 0 |
| speed_s2 | 679.187 | 141.318 | 10.057 | 975.375 | 284 / 0 / 0 |
| speed_s1 | 685.228 | 132.916 | 10.057 | 975.376 | 776 / 35 / 0 |

Pretrial memory values are medians of per-case medians. GC event counts sum all measured repeats and exclude warmups. RSS before a trial is not peak RSS. Allocator trim return values are retained in `summary.json` and the receipts; zero means no memory was released by that call.

Confidence intervals use 10,000 paired channel-block resamples (seed 20261210). The displayed intervals are nominal 95%; winner selection uses conservative family-wise 95% intervals across all six pairs.

## Pending or failed checks

- `cases/p05-snr18-red1-h2-f01.toml`: receipt status is running: 

## Interpretation

- Warmups are excluded; four timing repeats contribute one BER frame per case.
- Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. This measures isolated warm-decode latency, not continuous campaign throughput.
- Pretrial GC/trim duration is reported separately; natural GC during the timed frontend and decoder remains included.
- S6 / SPEED-02 includes the workspace ownership fix for CHOLMOD handles while preserving the archived objective and equations. Its timing describes that pinned implementation, not the earlier implementation with lost native handles.
- The three SNRs are Latin-assigned across channel/pilot cases, not a full channel×pilot×SNR grid.
- Channel-block bootstrap is conditional on this screen; hydrophones within a Red capture may be correlated.
- Elapsed time describes the recorded machine/load; the existing campaign can cause contention.
- Allocation totals measure bytes allocated, not peak resident memory.

Source hashes, per-case medians, paired ratios, and coverage diagnostics are retained in `summary.json`.


## Reproduce this report

`receipts.tar.gz` contains 13 captured original `cases/*.toml` receipts,
including completed cases and any captured in-progress case. Only validated
complete cases contribute to the speed analysis. The archive uses sorted entries, zero
timestamps, and normalized ownership. Logs and received capture data are omitted.
`SHA256.json` records artifact hashes (excluding itself), receipt hashes, and the
source commit. The immutable plan's file hashes identify the executed source bytes.

From the repository root, extract into a new directory and rerun the analyzer:

```sh
mkdir replay-speed
tar -xzf experiments/receiver-compatibility-n1024/results/paper-speed-006/receipts.tar.gz -C replay-speed
python -c "import shutil; shutil.copyfile('experiments/receiver-compatibility-n1024/results/paper-speed-006/plan.toml', 'replay-speed/plan.toml')"
python -B experiments/receiver-compatibility-n1024/speed_analysis.py --input replay-speed
```

This recreates `replay-speed/summary.json` and `replay-speed/REPORT.md` without
Julia, raw captures, or internet access. Use the analyzer revision pinned in
`plan.toml`; the report creation timestamp will change when regenerated.
