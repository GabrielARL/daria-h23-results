# DARIA and REBECCA experiments

Receiver implementations, authenticated BER results, and historical research records.

## Start here

| Looking for | Location |
| --- | --- |
| Active normalized-error N=2048 campaign | [Experiment, implementation and attempt results](experiments/normalized-error-n2048/README.md) |
| Paper-DARIA grid extension (EXP-04) | [Plan and implementation](paper_grid/README.md) · [published progress](paper_grid/results/README.md) |
| Complete N=1024 receiver comparisons | [Results guide](docs/RESULTS_GUIDE.md#complete-n1024-results) · [figures](plots/README.md) |
| DARIA used in the v4 paper | [Frozen implementation and results](paper_v4/README.md) |
| REBECCA | [Implementation, results and figures](rebecca/README.md) |
| Repository structure and publication rules | [Layout guide](docs/REPOSITORY_LAYOUT.md) · [machine-readable catalog](catalog.json) |

## Repository structure

```text
experiments/       Maintained experiments: shared harness + versioned attempts
paper_grid/        Paper-DARIA grid extension and its publisher-owned results
code/, results/    Established N=1024 normalized-error package and results
plots/            Derived comparison figures and their recorded input hashes
docs/             Results guide, layout rules and migration record
tools/            Repository consistency checks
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
