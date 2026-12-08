# Faster REBECCA: terminal paired result

Attempt: `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001`  
Status: passed  
Case: `p05-snr10-red1-h1-f36`

The faster implementation computes the same temperature-one REBECCA objective
with the same CCCP outer bound, Newton--PCG tolerances, channel update,
persistent multipliers and certified stopping rule.  Its numerical change is
inside Newton--PCG: exact analytic parity partitions and moments replace the
repeated pattern sums, and each nonzero-field check covariance is retained as a
diagonal plus signed rank-one block.  This makes its Hessian product and block
preconditioner linear in check degree.  The analytic workspaces are reused
across outer updates.  Dense exact fallbacks remain for zero fields and unsafe
shifted diagonals.

## Apples-to-apples speed

Six full calls per arm were measured after one full warmup per arm.  Pair order
alternated old--fast and fast--old.  Julia, BLAS, FFTW and OMP used one thread,
and the benchmark was pinned to logical CPU 0.

| Measurement | Old REBECCA median | Faster REBECCA median | Paired old/fast ratio |
|---|---:|---:|---:|
| End to end | 73.9107 s | 52.1553 s | 1.4263x |
| Solve phase | 73.8216 s | 52.0501 s | 1.4269x |
| Allocated bytes | 609.909 MB | 545.771 MB | 1.1175x |

The faster arm won all six end-to-end and all six solve comparisons.  The
paired end-to-end ratios ranged from 1.3460x to 1.6281x.  A paired median ratio
of 1.4263x corresponds to 29.89% less elapsed time.  The median allocated-byte
reduction was 10.52%.

## Equivalence gates

- All 12 measured calls returned the same payload hash and zero payload errors.
- Every call accepted 12 outer updates and passed syndrome, known-bit and CRC
  checks.
- The maximum terminal-objective difference was
  `1.2696473277173936e-6`, inside the frozen tolerance.
- No BP, min-sum, decoder derivative, fallback decoding, multiplier reset or
  truth-dependent selection was used.
- The candidate retained one legacy pattern materialization per outer belief
  block as the unchanged feasibility/objective acceptance oracle.
- The run completed with `source_unchanged = true` and an empty failure field.

The machine also ran an unrelated single-thread Red-curve worker, so the
absolute seconds are contended-machine measurements.  Alternating pairs and
CPU pinning make the ratio the primary result.

## Evidence and claim boundary

Artifacts are in
`results/red_anchor_analytic_structured_paired6_20261124T143600Z/`:

- `summary.toml`: aggregate distributions and speed gate;
- `runs.csv`: all 12 measurements and solver-work counters;
- `manifest.toml`: source hashes, environment, affinity and protocol;
- `completion.toml`: terminal status and hashes of every retained artifact;
- `source/old/` and `source/fast/`: the two executed source snapshots.

This establishes exact-output implementation equivalence and a measured speed
ratio on one authenticated Red anchor.  It does not establish BER equivalence,
population-wide speed, stationary convergence, or an idle-machine latency.
