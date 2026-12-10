# Repository layout

## Maintained experiments

New work belongs in `experiments/<experiment>/`. The normalized-error N=2048
campaign establishes this layout:

```text
experiments/normalized-error-n2048/
  README.md
  experiment.json
  current.json
  harness/                         Shared, authenticated harness files
  scripts/                         Launch, supervise, validate and publish
  attempts/
    optgc-003/
      manifest.json                Exact source paths and SHA-256 values
      implementation/candidate.jl
      results/h1/final/
      results/h2/partial/
    active-set-005/
      manifest.json
      implementation/candidate.jl
      results/h1/partial/
```

`current.json` selects the active attempt. A source file has one canonical copy;
attempt manifests reference shared files when their bytes match. A changed
candidate gets a distinct attempt. Shared files referenced by earlier attempts
must not be overwritten with different bytes; introduce a new shared revision
when that is necessary.

Result artifacts retain their original bytes, identities and completion hashes.
Absolute paths inside historical campaign manifests describe the original
execution environment; the attempt's `manifest.json` resolves the published
implementation. The runtime campaign directories on the compute machine are
independent of this repository layout.

## Ownership and publication

| Path | Owner / update rule |
| --- | --- |
| `paper_v6/` | Current manuscript draft; keep its PDF, sources and frozen evidence together. Follow-up requests do not establish completed experiments. |
| `experiments/normalized-error-n2048/` | N=2048 publisher; stage only this experiment |
| `paper_grid/results/` | EXP-04 publisher; independent of N=2048 normalized error |
| `code/`, `results/h1`, `results/h2`, `results/h3` | Established N=1024 package; preserve historical variant identities |
| `plots/` | Reproduction tools; recorded provenance identifies each generated snapshot |
| `paper_v4/`, `rebecca/`, `variants/`, `run_archive/`, `checkout_archive/` | Historical packages with their own source/receipt inventories |

Publish results into `attempts/<attempt>/results/hN/partial` or `final`, never
into a mixed-attempt hydrophone directory. Keep the latest partial checkpoint;
older checkpoints are recoverable from Git history. A partial from a different
attempt is a distinct result and must be kept separately. A superseded partial
may be retired only after confirming the complete result contains its cases.

Do not duplicate a source tree into each result export. Link to a candidate and
shared harness through the attempt manifest. Do not check in bytecode, caches,
runtime binaries, depots or raw captures.

## Historical collections

These packages remain at their existing paths to keep their reproduction
scripts and sealed inventories valid. Identical files inside a frozen snapshot
can be intentional evidence; Git already stores identical file contents once.
The repository checker rejects duplicate implementation files in the maintained
N=2048 tree, while leaving sealed historical packages intact.

Release metadata and plot source use LF line endings on every platform, and
the release seal uses portable slash-separated paths. Sealed archive payloads
retain their exact original bytes.

The root [catalog](../catalog.json) provides one index for all collections.
See [the migration record](REORGANIZATION.json) for old-to-new paths and the
Git revision containing retired duplicates.
