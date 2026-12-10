**Partial snapshot: 24/36 validated complete cases; 25 receipts captured. No speed winner is declared.**

# DARIA S1/S2/S5/S6 isolated warm-decode latency

**Coverage: 24/36 valid complete cases.** Four measured repeats per variant/case; warmups excluded.

N=1024, rate=1/4; Red1–4 × H1–3 × pilots 2.5%, 5%, 15%. SNR 0, 18, 30 dB are Latin-assigned. Every solve uses 50 updates with early exit disabled. This is a representative screen, not a full BER campaign.

The primary timing includes the common frontend and complete decoder adapter. Capture reconstruction, source loading, immutable plans, scoring, and validation are excluded.

**This measures isolated warm-decode latency, not continuous campaign throughput.** Full GC and Linux allocator trimming run before every warmup and measured arm, outside the timer. Their duration is recorded separately; natural GC inside the timed calls remains included.

The plan uses a `1600M` Julia heap hint and one Julia, BLAS, and FFTW thread. Each receipt must match these settings and the `full_gc_and_allocator_trim_before_each_arm` policy.

**S6 / SPEED-02 (workspace ownership fix)** is registered as `speed_s6` in this run. It preserves the archived cost function and numerical equations while owning and releasing the CHOLMOD solve workspaces. The archive, ownership helper, and effective transformed source have separate pinned hashes. These timings do not describe the earlier implementation that lost native workspace handles.

**S1 (Julia workspace reuse), S2 (Julia workspace reuse)** use the plan's newer workspace implementations. Their implementation and effective-source hashes are composite digests of the archival source hash and the complete sorted helper path/hash inventory. Every helper must match the pinned plan. These results do not reuse the archived S1/S2 implementation timings from run006.

**No winner is declared:** coverage or validation is incomplete. The values below are descriptive results on the same valid cases for every variant.

| Variant | Geometric mean of case medians (ms) | Median (ms) | P90 (ms) | Speedup vs S1 [95% CI] | Allocated MiB | BER |
|---|---:|---:|---:|---|---:|---:|
| S2 (Julia workspace reuse) | 1620.188 | 1596.155 | 1826.740 | 1.661× [1.607, 1.727] | 265.462 | 5.479414% |
| S6 / SPEED-02 (workspace ownership fix) | 1913.763 | 1860.946 | 2143.021 | 1.406× [1.362, 1.459] | 442.895 | 5.479414% |
| speed_s5 | 2215.018 | 2138.891 | 2511.243 | 1.215× [1.171, 1.260] | 741.458 | 5.479414% |
| S1 (Julia workspace reuse) | 2691.567 | 2898.902 | 3166.399 | 1.000× [1.000, 1.000] | 1344.097 | 5.479414% |

Each variant's BER uses **24 unique frames and 36,336 payload bits**. Timing repetitions are never counted as additional BER observations.

| Variant | Frontend median (ms) | Decoder median (ms) | Solver median (ms) | GC median (ms) |
|---|---:|---:|---:|---:|
| S2 (Julia workspace reuse) | 5.401 | 1590.691 | 1581.041 | 7.333 |
| S6 / SPEED-02 (workspace ownership fix) | 5.185 | 1856.664 | 1849.673 | 9.396 |
| speed_s5 | 4.960 | 2133.702 | 2126.033 | 30.194 |
| S1 (Julia workspace reuse) | 4.958 | 2892.652 | 2882.704 | 535.150 |

Component medians are computed separately and need not sum to the median total. Solver time is contained within decoder time; GC time is contained within total time.

| Variant | Excluded pretrial GC/trim median (ms) | Live GC heap before (MiB) | JIT before (MiB) | RSS before (MiB) | Timed GC pauses / full sweeps / heap-limit full sweeps |
|---|---:|---:|---:|---:|---|
| S2 (Julia workspace reuse) | 680.634 | 127.392 | 10.540 | 936.962 | 107 / 0 / 0 |
| S6 / SPEED-02 (workspace ownership fix) | 660.018 | 123.444 | 10.540 | 936.961 | 159 / 0 / 0 |
| speed_s5 | 648.354 | 171.080 | 10.540 | 936.959 | 375 / 0 / 0 |
| S1 (Julia workspace reuse) | 670.452 | 127.699 | 10.540 | 936.963 | 845 / 63 / 0 |

Pretrial memory values are medians of per-case medians. GC event counts sum all measured repeats and exclude warmups. RSS before a trial is not peak RSS. Allocator trim return values are retained in `summary.json` and the receipts; zero means no memory was released by that call.

Confidence intervals use 10,000 paired channel-block resamples (seed 20261210). The displayed intervals are nominal 95%; winner selection uses conservative family-wise 95% intervals across all six pairs.

## Pending or failed checks

- `cases/p025-snr00-red1-h2-f01.toml`: receipt status is running: 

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
tar -xzf experiments/receiver-compatibility-n1024/results/paper-speed-007/receipts.tar.gz -C replay-speed
python -c "import shutil; shutil.copyfile('experiments/receiver-compatibility-n1024/results/paper-speed-007/plan.toml', 'replay-speed/plan.toml')"
python -B experiments/receiver-compatibility-n1024/speed_analysis.py --input replay-speed
```

This recreates `replay-speed/summary.json` and `replay-speed/REPORT.md` without
Julia, raw captures, or internet access. Use the analyzer revision pinned in
`plan.toml`; the report creation timestamp will change when regenerated.
