# DARIA and REBECCA experiments

Receiver implementations, authenticated BER results, and historical research records.

## Start here

| Looking for | Location |
| --- | --- |
| DARIA V6 paper | [16-page draft through the results: PDF, sources and evidence](paper_v6/README.md) |
| Requested S2 follow-up runs | [Check existing coverage before running the three additional N/rate configurations](paper_v6/S2_RUN_REQUEST.md) |
| Active normalized-error N=2048 campaign | [Experiment, implementation and attempt results](experiments/normalized-error-n2048/README.md) |
| Common N=1024 DARIA, REBECCA and IRIS-BP runners | [Implementation, offline runner and validation](experiments/receiver-compatibility-n1024/README.md) |
| s2-log campaign results | [Complete H1 and completed H3 cases 6001–9024; H3 remains incomplete](experiments/receiver-compatibility-n1024/S2_LOG.md#published-campaign-results) |
| Current paper-DARIA speed comparison | [Completed: updated S2 fastest across the same 36 cases](experiments/receiver-compatibility-n1024/results/paper-speed-007/README.md) |
| Previous paper-DARIA speed comparison | [Run006: repaired S6 fastest across 36 cases at its pinned revision](experiments/receiver-compatibility-n1024/results/paper-speed-006/README.md) |
| Paper-DARIA grid extension (EXP-04) | [Plan and implementation](paper_grid/README.md) · [published progress](paper_grid/results/README.md) |
| Complete N=1024 receiver comparisons | [Results guide](docs/RESULTS_GUIDE.md#complete-n1024-results) · [figures](plots/README.md) |
| DARIA used in the v4 paper | [Frozen implementation and results](paper_v4/README.md) |
| REBECCA | [Implementation, results and figures](rebecca/README.md) |
| Repository structure and publication rules | [Layout guide](docs/REPOSITORY_LAYOUT.md) · [machine-readable catalog](catalog.json) |

## Published plots

### Complete N=1024 comparisons

![Complete H1–H3 N=1024 BER comparison](plots/h1_h2_h3_overview.png)

Each plotted receiver has 9,024 frames per hydrophone. See the
[pilot-ratio panels, PDFs and source tables](plots/README.md#complete-n1024-populations)
for the full comparisons and their sampling qualifications.

### Current normalized-error N=2048 attempt

![Current normalized-error N=2048 BER and scored coverage](plots/n2048_partial_coverage.png)

Latest published snapshot: **10 December 2026, 11:07 SGT (UTC+8)**,
attempt `active-set-005`. H1 has **97 scored cases out of 9,024 planned**;
H2/H3 have no published results for this attempt. This is published coverage,
not live campaign status. [Snapshot, PDF and provenance](plots/README.md#normalized-error-n2048-progress)
identify the exact inputs. Results from earlier attempts remain
[separate](experiments/normalized-error-n2048/README.md).

## Repository structure

```text
experiments/       Maintained experiments: shared harness + versioned attempts
paper_grid/        Paper-DARIA grid extension and its publisher-owned results
code/, results/    Established N=1024 normalized-error package and results
plots/            Derived comparison figures and their recorded input hashes
docs/             Results guide, layout rules and migration record
tools/            Repository consistency checks
paper_v6/         Current manuscript draft, build sources and frozen results
paper_v4/         Frozen paper implementation and evidence
rebecca/          REBECCA implementation, results and earlier experiments
variants/         Historical DARIA implementation and experiment evidence
run_archive/      Additional JunaV2 and BP-GD run/source records
checkout_archive/ Additional recovered checkout records
```

Historical packages retain their established paths because their checksums and
reproduction tools identify files by those paths. The [catalog](catalog.json)
distinguishes maintained experiments, derived figures, and archival collections.

## Results and reproducibility

Each N=2048 attempt owns its implementation manifest and its H1–H3 result
directories. `partial/` is incomplete coverage; `final/` is a completed,
authenticated population. Read `snapshot.json` or `summary.json` for the exact
case count and candidate hash. Attempts are never pooled into one BER curve.

Run the repository consistency check with Python 3.11+:

```sh
python -B tools/verify_repository.py
```

The [results guide](docs/RESULTS_GUIDE.md#verify-and-regenerate) lists the separate
verification and figure-reproduction commands for the historical packages.
Published figures are dated snapshots; their provenance describes the inputs
used when they were generated.

Raw recordings, receiver-state binaries, Julia runtimes and package depots are
excluded. Replaying a campaign requires its recorded local environment and data.
Original notices and package-specific publication records remain in place;
no new blanket license is assigned.
