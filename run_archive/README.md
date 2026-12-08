# Additional receiver and decoder runs

This export preserves the variants and recorded results in `JunaV2-runs` and
`bp-gd-runs`, including their source snapshots, configurations, completion
records, diagnostic traces, and saved result figures. It supplements the
[paper package](../paper_v4/README.md), [DARIA variants](../variants/README.md),
and [REBECCA package](../rebecca/README.md).

## Find a run

| Collection | Contents | Index |
| --- | --- | --- |
| `JunaV2-runs` | OFDM and PFFT controls, `receiver3`–`receiver7`, `joint_cwz`, PFFT-RLS, earlier feedback variants, repair attempts and development tests | [Run tables](juna_runs.csv), [top-level folders](juna_folders.csv) |
| `bp-gd-runs` | Factorial, persistence, product, smooth exact-support, metric-ablation and predictor–corrector experiments | [Result tables](bp_results.csv), [top-level folders](bp_folders.csv) |
| Source revisions from the primary run audits | Recorded source hashes, recovery status and readable copies | [Source index](source_index.csv), [readable sources](source_versions/) |
| Every archived path | Includes additional historical evidence inside frozen source copies | [Compressed path indexes](data/), [directory inventory](directory_inventory.csv) |

The JunaV2 run index records the observed `N`, code rate, receiver identifiers,
hydrophones, row counts and completion labels. These describe the saved
evaluations. An empty field means the audit could not obtain that field from
the corresponding configuration. Repeated imports, repairs and nested source
copies retain their original identities; row counts are not pooled into a
new performance result.

The primary JunaV2 audit identified 743 frame tables across 70 of its 92
top-level folders. It verified 2,028 recorded artifact hashes. One manifest
in the older `v7-baseline-n2048-rate05-h1-20260917` attempt is malformed and is
preserved as recorded. A `fix4` attempt has separate records. Additional
tables inside frozen source copies are accessible through the full path index.

## BP–GD experiment coverage

These are AWGN decoder evaluations using the recorded 10,200-bit code with
5,100 information bits. They are kept separate from the H1–H3 OFDM recordings.

| Experiment directory prefix | Recorded evaluation |
| --- | --- |
| `rq3-check-local-factorial` | 8,000 strict rows, 1,600 retuned rows and 5,184 tuning rows |
| `rq3-check-local-persistence-split` | 1,200 rows across three variants and two SNR values |
| `rq3-gbpe-g1-product` | 4,000 rows across four variants and five SNR values |
| `rq3-gbpe-g1-smooth-exact-support` | 4,000 rows across four variants and five SNR values |
| `rq3-gbpe-smooth-metric-ablation` | 72 Stage-A rows; all three variants failed the continuation criteria |
| `rq3-check-local-predictor-corrector` | 24 anchor cases; the continuation criterion failed |
| `rq3-gbpe-g1-product-...-failed-freeze-001` | Failed setup record and source snapshot; no scored population |

There are eight distinct result tables; two extra `frames.csv` files duplicate
the corresponding `scored_frames.csv` bytes. Completion describes the evaluated
population, while the experiment's recorded decision describes whether it
passed its scientific criteria. The original analyses preserve this distinction.

## Read, verify and extract

Identical file contents are stored once. `data/files-*.csv.gz` maps each original
path to its SHA-256; `data/objects.csv.gz` maps that hash to a compressed record
in `data/packs/`. Every read verifies the original byte count and SHA-256.
Windows line endings and malformed historical files are preserved byte-for-byte.

Python 3.10 or later is sufficient for archive access. On Python 3.10,
`catalogue.py` also requires `tomli`; Python 3.11 includes the TOML reader.

```sh
python3 -B run_archive/verify_release.py
python3 -B run_archive/archive.py
python3 -B run_archive/catalogue.py
python3 -B -m unittest discover -s run_archive -p 'test_*.py' -v
python3 -B run_archive/archive.py --list --prefix bp-gd-runs/
python3 -B run_archive/archive.py --prefix bp-gd-runs/ --extract /tmp/bp-gd-export
```

Choose a new extraction directory. The prefix can select one campaign or one
file. Extraction retains original paths and refuses to overwrite existing files.
`source_versions/` also provides directly browsable copies of verified recorded
source revisions. Fresh receiver runs require the recorded environments,
workstation-path setup and, for Red experiments, external recordings.

## Source recovery and publication scope

The source index verifies 447 recorded source/dependency references. Three
historical Windows LDPC executables are excluded; the corresponding C sources
are retained. There are no unresolved references in this export's source index.
The eight historical gaps documented in the earlier
[DARIA variant export](../variants/SOURCE_INDEX.json) remain separate.
All eleven BP–GD source/configuration
hashes missing from the run directory were recovered exactly from companion
sources. The historical DARIA SPEED-S3 source was recovered from CAJODE commit
`486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af`, with SHA-256
`228455661aabb7db5c954d3b1436d2d08efe9d57c122ec98e7d1d8cc70ebaa52`.

The owner requested publication of these variants and results on 2026-12-08.
Original copyright and license notices are retained. This export assigns no
new blanket license. Raw recordings, receiver-state binaries, Julia runtimes, caches,
private Git metadata and manuscripts are excluded. Synthetic AWGN candidate
inputs and hard-decision files are included. Zip and tar containers are expanded
through the same filters. Receipt-pinned LDPC helper dependencies recovered
from Git retain their accompanying source and notices. Container members
use `.contents/` paths.
The [exclusion index](data/exclusions.csv.gz) records the boundaries.

[Export totals](SUMMARY.json) and [validation](VALIDATION.md) describe this
snapshot. No receiver campaign was launched for this publication. `build.py`
is the workstation assembly script and records its local source/audit paths;
the reader and verifier work entirely from the published package.
