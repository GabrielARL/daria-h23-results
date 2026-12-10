**Partial snapshot: 24/36 validated complete cases; 25 receipts captured. No speed winner is declared.**

# DARIA S1/S2/S5/S6 isolated warm-decode latency

**Coverage: 24/36 valid complete cases.** Four measured repeats per variant/case; warmups excluded.

N=1024, rate=1/4; Red1–4 × H1–3 × pilots 2.5%, 5%, 15%. SNR 0, 18, 30 dB are Latin-assigned. Every solve uses 50 updates with early exit disabled. This is a representative screen, not a full BER campaign.

The primary timing includes the common frontend and complete decoder adapter. Capture reconstruction, source loading, immutable plans, scoring, and validation are excluded.

**This measures isolated warm-decode latency, not continuous campaign throughput.** Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. Their duration is recorded separately; natural GC inside the timed calls remains included.

The plan uses a `1600M` Julia heap hint and one Julia, BLAS, and FFTW thread. Each receipt must match these settings and the `full_gc_and_allocator_trim_before_each_arm` policy.

**S6 / SPEED-02 (workspace ownership fix)** is registered as `speed_s6` in this run. It preserves the archived cost function and numerical equations while owning and releasing the CHOLMOD solve workspaces. The archive, ownership helper, and effective transformed source have separate pinned hashes. These timings do not describe the earlier implementation that lost native workspace handles.

**No winner is declared:** coverage or validation is incomplete. The values below are descriptive results on the same valid cases for every variant.

| Variant | Geometric mean of case medians (ms) | Median (ms) | P90 (ms) | Speedup vs S1 [95% CI] | Allocated MiB | BER |
|---|---:|---:|---:|---|---:|---:|
| S6 / SPEED-02 (workspace ownership fix) | 1894.564 | 1871.382 | 2116.908 | 1.765× [1.689, 1.844] | 442.895 | 5.479414% |
| speed_s5 | 2132.665 | 2149.441 | 2298.939 | 1.568× [1.507, 1.631] | 741.458 | 5.479414% |
| speed_s2 | 2471.649 | 2441.885 | 2878.345 | 1.353× [1.286, 1.416] | 927.759 | 5.479414% |
| speed_s1 | 3344.846 | 3453.203 | 3800.635 | 1.000× [1.000, 1.000] | 1809.987 | 5.479414% |

Each variant's BER uses **24 unique frames and 36,336 payload bits**. Timing repetitions are never counted as additional BER observations.

| Variant | Frontend median (ms) | Decoder median (ms) | Solver median (ms) | GC median (ms) |
|---|---:|---:|---:|---:|
| S6 / SPEED-02 (workspace ownership fix) | 5.161 | 1863.812 | 1856.688 | 8.258 |
| speed_s5 | 4.862 | 2142.017 | 2133.414 | 28.791 |
| speed_s2 | 5.181 | 2436.865 | 2427.749 | 38.362 |
| speed_s1 | 5.118 | 3448.100 | 3440.675 | 747.237 |

Component medians are computed separately and need not sum to the median total. Solver time is contained within decoder time; GC time is contained within total time.

| Variant | Excluded pretrial GC/trim median (ms) | Live GC heap before (MiB) | JIT before (MiB) | RSS before (MiB) | Timed GC pauses / full sweeps / heap-limit full sweeps |
|---|---:|---:|---:|---:|---|
| S6 / SPEED-02 (workspace ownership fix) | 680.358 | 128.711 | 10.057 | 973.688 | 131 / 0 / 0 |
| speed_s5 | 697.567 | 175.502 | 10.057 | 973.691 | 263 / 0 / 0 |
| speed_s2 | 687.395 | 149.473 | 10.057 | 973.689 | 521 / 0 / 0 |
| speed_s1 | 687.873 | 133.449 | 10.057 | 973.691 | 1443 / 81 / 0 |

Pretrial memory values are medians of per-case medians. GC event counts sum all measured repeats and exclude warmups. RSS before a trial is not peak RSS. Allocator trim return values are retained in `summary.json` and the receipts; zero means no memory was released by that call.

Confidence intervals use 10,000 paired channel-block resamples (seed 20261210). The displayed intervals are nominal 95%; winner selection uses conservative family-wise 95% intervals across all six pairs.

## Pending or failed checks

- `cases/p025-snr00-red1-h2-f01.toml`: receipt status is warming: 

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

`receipts.tar.gz` contains 25 captured original `cases/*.toml` receipts,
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
