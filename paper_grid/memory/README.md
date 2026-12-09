# Julia memory revision

The bit update constructs a sparse system on each iteration. Two allocation
changes reduce the temporary storage needed for this construction:

- Sort each short row in place, moving its coefficients with its bit indices.
  The stable ordering preserves the order of additions for duplicate indices.
- Reserve the three sparse-triplet arrays before filling them. The existing
  fill order, sparse constructor, zero removal and matrix products are retained.

[`memory_overlay.jl`](../memory_overlay.jl) installs these two method replacements
after authenticating the original source files. The original source checkout
remains unchanged. Each new case records both its worker hash and the overlay
hash. The iteration limit, stopping rule and numerical settings remain those
of the paper implementation.

## Validation

[`test_overlay.jl`](test_overlay.jl) compares the original and revised row kernels,
including unsorted and duplicate indices, cancellation, signed zeros, empty rows
and 1,000 randomized rows. It checks the exact floating-point bit patterns and
verifies that the workspace edit consists solely of capacity reservation.

[`profile_allocations.jl`](profile_allocations.jl) runs the selected worker's
unchanged case function on the 18-case benchmark: frames 1 and 2 at 0, 18 and
30 dB for each of the three configurations. It records cumulative allocation,
GC time, live heap, RSS, process peak RSS, stack mapping and swap. The first case
of each configuration warms the process; the second is allocation-sampled.

[`compare_memory.py`](compare_memory.py) requires identical scientific receipt
fields and byte-identical complete traces for all 18 cases. Its paired medians
use the four warm, unsampled cases per configuration. RSS describes resident
memory; cumulative allocation counts all storage allocated during a case,
including storage later reclaimed. `VmStk` describes the main-thread Linux stack
mapping. The measured stack size and heap allocation are reported separately.

The evidence package retains both runs' native receipts, traces, profile
measurements, resource reports and executed source snapshots. Benchmark cases
remain separate from campaign coverage.

## Measured result

All 18 complete numerical traces and scientific receipts agree exactly.
The 4,048 Julia assertions and 28 Python tests passed. The tested six-entry
row kernel allocates 384 bytes in the original implementation and zero in
the revision. Paired warm, unsampled medians are:

| Configuration | Original solver allocation | Revised solver allocation | Reduction |
| --- | ---: | ---: | ---: |
| N=1024, rate 1/2, 15% pilots | 1.692 GB | 1.304 GB | 23.0% |
| N=2048, rate 1/4, 2.5% pilots | 2.307 GB | 1.632 GB | 29.3% |
| N=2048, rate 1/2, 15% pilots | 2.240 GB | 1.515 GB | 32.4% |

GB here is decimal cumulative allocation per solve. Full-case allocation
fell by 11.4%, 17.1% and 18.3%, respectively, and allocation counts fell by
27.6–28.5%. The main-thread stack mapping stayed at 460 KiB. Both processes
used zero swap. Profiled peak RSS was 1.60 GiB originally and 1.64 GiB with
the revision; post-GC median RSS increased by 2.1–5.0% in these runs. Thus
the measured improvement is reduced temporary allocation. The production
memory limits and bounded worker lifetime remain in force.

These paired measurements comprise four warm, unsampled cases per
configuration. The accompanying report retains timing, heap and RSS details,
including the sampled and warm-up cases excluded from these medians.

[Comparison report](../evidence/memory-001/comparison.json) ·
[Verified evidence archive](../evidence/memory-001/memory-evidence.tar.gz) ·
[Archive manifest](../evidence/memory-001/report.json)

## Reproduce

Use the recorded Julia environment and external recordings described in the
[grid README](../README.md). Run each experiment serially under the campaign's
one-thread, one-CPU, 5 GiB memory and zero-swap limits. Each run requires fresh
case and profile output directories.

```sh
julia --startup-file=no --threads=1 paper_grid/memory/test_overlay.jl

# Set the same source/configuration environment as grid_controller.py.
julia --startup-file=no --history-file=no --threads=1 --heap-size-hint=3G \
  --project=SOURCE paper_grid/memory/profile_allocations.jl \
  WORKER SOURCE DATA_ROOT JOB_TOML CASE_ROOT PROFILE_ROOT

/usr/bin/python3.11 -B paper_grid/memory/compare_memory.py \
  --baseline-cases BASELINE_CASES --baseline-profile BASELINE_PROFILE \
  --baseline-resources BASELINE_RESOURCES \
  --candidate-cases CANDIDATE_CASES --candidate-profile CANDIDATE_PROFILE \
  --candidate-resources CANDIDATE_RESOURCES --output comparison.json
```

Run the profiler through `/usr/bin/time -v -o RESOURCES` to produce the resource
file used by the comparison. The job file pins the selected worker's SHA-256.
Use the archived original worker for the baseline and the worker with the
adjacent overlay file for the candidate. Sampling defaults to 0.001; setting
`EXP04_PROFILE_RATE=0` disables allocation sampling.

## Continue a campaign

Deploy a new execution with `--prior-run` pointing to each earlier execution
whose cases should be reused and `--memory-report` pointing to the passed
comparison report. Deployment freezes the old source evidence and a hash
inventory of committed receipts and traces. Old cases keep their original
worker identity and `origin=new`; historical imports retain `origin=import`.

The controller verifies prior cases, runs the optimized worker's 18-case gate,
then skips every previously completed case. Uncommitted old directories remain
in the prior execution. New attempts are written in the new execution. A
partially completed curve stays local until all 752 cases are available; its
published archive can then contain authenticated receipts from both workers.

The gate compares every scientific benchmark field. The warm benchmark's
`warmup` and `historical_anchor_verified` annotations describe its measurement
schedule and are excluded from the production-receipt comparison. Completed
gate cases from the identical worker and overlay can be retained across a
controller restart; their receipts and traces are verified again.

Execution retains the original resource limits, garbage collection between
cases, and Julia restarts after chunks of at most 128 cases.
