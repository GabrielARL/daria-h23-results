# EXP-04: paper-DARIA grid preparation and benchmark

EXP-04 extends the paper implementation to three configurations on H1–H3.
The owner approved preparation, benchmarking, full-grid execution and publication.
Both benchmark stages passed. Under EXP-04-HOST, the owner selected this
laptop with one memory-limited worker. The resumable runner checks all 18
benchmark cases before starting the grid. [Published coverage and BER
plots](results/README.md) update after each completed curve.

| Configuration | Planned curves | Evaluations before reuse |
| --- | ---: | ---: |
| N=1024, rate 1/2 | 36 | 27,072 |
| N=2048, rate 1/4 | 36 | 27,072 |
| N=2048, rate 1/2 | 36 | 27,072 |
| Total | 108 | 81,216 |

Each configuration covers Red 1–4, H1–H3, 2.5%, 5% and 15% pilots,
SNR 0:2:30 dB and 47 frames per condition. The
[prepared plan](plan/manifest.json) enumerates every curve and pins the
[nine configuration files](plan/configs/). Historical results will be reused
after verification of the implementation, settings and generated samples.
Five complete historical curves passed the exact-source and artifact checks:
3,760 cases are reused, leaving 77,456 new evaluations. These are N=2048,
rate 1/4: Red1/H1 at all three pilot ratios and Red1/H2 at 2.5% and 5%.
The table gives the full population size. Other historical variants remain
separate from this execution.

## Implementation

The benchmark uses the original SPEED-S1 numerical implementation through
`run_paper_curve_completion.jl` at commit
`e3a994d5dcfdb78ba5eba14876b0e65b17f80735`. The original 50-update limit,
initialization, coefficients and early stopping rule are preserved.
[Experiment settings](experiment.json) record the scientific specification.
The later normalized-error implementation has its own results elsewhere
in this repository.

The [Julia memory revision](memory/README.md) reduces temporary allocation in
the same implementation. It uses a separately hashed method overlay and checks
the complete numerical traces against the original worker. Continuations retain
the original receipts for completed cases and record the implementation hashes
for new cases.

The [source archive](source-e3a994d.tar.gz) preserves all tracked files of that
commit, including its environment files and original license-status notice.
Its SHA-256 is
`5e120630b4bb04b99869e7083c52428be14e262d34365d029a59b4c404758fc6`.
The numerical submodule at commit
`37bec8a345896e5660b0d715f7465430402d7877` is preserved in the existing
[paper source archive](../paper_v4/archive/joint/code/provenance/cajode_37bec/).
Its transitive sources and runtime are indexed by
[the paper archive](../paper_v4/README.md#what-is-included).
Historical file paths remain in those records. Fresh execution requires
the recorded Julia environment and external Red recordings.

## Benchmark on the ThinkPad L440

The cold benchmark replays three saved cases, one per configuration. Each
case is frame 1 at 18 dB. Every frame field except timing and allocation
count agrees exactly with the historical record, including the SHA-256 of
the complete numerical trace.

| Configuration and case | Solver time | Cold process time | Peak process memory |
| --- | ---: | ---: | ---: |
| N=1024, rate 1/2; Red1/H2, 15% pilots | 17.28 s | 135.19 s | 1.26 GiB |
| N=2048, rate 1/4; Red1/H1, 2.5% pilots | 15.96 s | 127.04 s | 1.27 GiB |
| N=2048, rate 1/2; Red1/H3, 15% pilots | 15.68 s | 122.09 s | 1.25 GiB |

All three cases ran 50 updates. These first solves include compilation;
they measure cold execution. The follow-up benchmark runs six cases per
configuration in one process: frames 1 and 2 at 0, 18 and 30 dB. The first
case in each configuration is recorded separately as warm-up. It also
checks the saved 18 dB trace before proceeding to the remaining cases.

All 18 consecutive cases passed the numerical checks and ran 50 updates.
The warm measurements use five cases per configuration:

| Configuration | Median solver time | Median case-processing time |
| --- | ---: | ---: |
| N=1024, rate 1/2 | 2.85 s | 4.53 s |
| N=2048, rate 1/4 | 2.90 s | 4.57 s |
| N=2048, rate 1/2 | 3.13 s | 4.90 s |

Peak process memory was **1.38 GiB**. Case-processing time includes signal
generation, acquisition, receiver preparation, solving, scoring and trace
output; it excludes the subsequent garbage collection and receipt write.
Multiplying these three medians by 27,072 cases each gives **4.38 days** of
case processing for the full grid on this laptop, before reuse, start-up
and execution overhead. This is an extrapolation from the 18-case benchmark.

![Benchmark memory and solver time](plots/benchmark.png)

[Cold report](evidence/benchmark-001/report.json) ·
[Warm report](evidence/benchmark-002/report.json) ·
[Case measurements](plots/cases.csv) · [PDF figure](plots/benchmark.pdf) ·
[Evidence checksums](evidence/SHA256.json).

Both benchmarks use one Julia thread and one library thread, a 4 GiB
memory-high threshold, a 5 GiB hard memory limit, zero permitted swap and
one CPU's quota. The consecutive-case adapter releases case arrays and
runs garbage collection between cases. Its outputs include measured memory
after each collection. These short tests support a one-worker execution
plan with bounded memory and per-case checkpoints. The controller runs at
most eight frames across all 16 SNR values per process, releasing case
arrays between solves and restarting Julia after each chunk. A stopped
chunk retains every complete case receipt for resumption.

These are correctness and resource measurements. The complete
[N=1024, rate-1/4 BER results](../paper_v4/README.md) retain their original
population and counts.

## Verification and execution

The Python tools require Python 3.11+. The recorded Julia version is 1.12.6.

```sh
python3.11 -B -m unittest discover -s paper_grid -p 'test_*.py' -v
python3.11 -B paper_grid/evidence.py --check
python3.11 -B paper_grid/verify_grid.py
# Python 3.10+ with Matplotlib; add tomli on Python 3.10:
python3 -B paper_grid/plot_benchmark.py --output /tmp/exp04-benchmark-plots
```

`benchmark.py` runs the three unmodified historical anchors.
`warm_benchmark.py` launches the separately pinned `warm_benchmark.jl`
adapter after the cold benchmark has passed. The adapter calls the same
physical-signal and receiver functions, checks the historical anchor and
baseline records, and writes a durable receipt for each completed case.
Both launchers accept explicit source, historical-run, data, Julia and
output paths; `--help` lists the arguments. Run them inside a service with
the memory limits above. A new output directory is required for each run.
The exact cold launcher used for the recorded measurements is preserved at
[`executed/benchmark-001.py`](executed/benchmark-001.py). The maintained
`benchmark.py` differs only by explicitly closing the file handle in its
SHA-256 helper.

`prepare.py` materializes the 108-curve plan and verifies all nine
configuration hashes. `evidence.py` exports derived records and verifies
their hashes, coverage and agreement with the historical anchors without
opening a recording.

`grid_controller.py` deploys an immutable copy of the execution scripts,
checks the 18-case worker-equivalence gate, and runs one chunk at a time.
It stops on a provenance, resource, integrity or publication failure.
`import_history.py` authenticates the five reused curves, including every
trace. `publish_grid.py` exports compressed frame records, native receipts
and traces, regenerates H1–H3 plots, and pushes only `paper_grid/results/`
from a dedicated publication checkout. The original recordings remain
external throughout. A numerical failure is recorded separately from a
decoding error; only numerically eligible cases enter the BER curves.

## Publication scope

EXP-04 authorizes publication of the implementation, verified derived
results, tables and plots. Original notices are preserved; this package
assigns no new license. Raw recordings, Julia binaries and package depots
remain external. Benchmark cases are kept separate from full-grid coverage.
Live local progress is recorded in the execution's `status.json`; the
public snapshot advances after each complete curve. A status file must be
read together with service/process state after an interruption.
