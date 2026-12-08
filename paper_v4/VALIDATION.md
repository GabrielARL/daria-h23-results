# Release validation

Validated on 2026-12-08 for PUB-01. The package contains 2,150 original
artifacts, including all 79 sources pinned by the paper. Original source and
result bytes are preserved, with lossless compression for larger tables.

## Integrity and source identity

- Every original artifact matches its SHA-256 in `SOURCE_INDEX.json`.
- The DARIA transitive source archive contains the original 167 files and
  reproduces its recorded aggregate digest:
  `af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181`.
- All three frozen IRIS/Standard source snapshots and environment records
  were checked against their retained hash lists. Private `.git` pointers
  are excluded; the original hash-list records remain unchanged.
- The 36 historical Partial FFT result files were linked to their original
  campaign manifests. All source-file hashes in those manifests were
  resolved: eight distinct byte snapshots across five recorded Git revisions.
  Platform-specific line endings are preserved where required by the hashes.
- The larger historical source registry contains hashes for experiments
  outside this paper. The `paper_sources` group identifies the exact 79
  artifacts read by the paper's builder.
- A file-extension and credential-pattern audit found no raw `.mat`/audio
  recordings, private keys or access tokens in the export. Original notices
  and copyright files remain with the archived code.

## Portable result reproduction

```sh
python3 -B paper_v4/reproduce.py --check
python3 -B -m unittest discover -s paper_v4 -p 'test_*.py' -v
python3 -B paper_v4/reproduce.py --output /tmp/daria-v4-rebuilt
```

The check reconstructed 2,880 receiver/condition rows, each containing 47
frames, and authenticated all 79 pinned inputs. All four integrity and
portability tests passed. The portability test rejects reads from the
original workstation tree while reconstructing the complete comparison.

Using Python 3.10.12 and Matplotlib 3.10.9, all eight generated outputs were
byte-for-byte identical to the paper's archived outputs:

- `data/comparison_points.csv`
- `data/sample_identity.csv`
- `data/summary.csv`
- `data/provenance.json`
- `paired_results.tex`
- `figures/replay_h1.pdf`
- `figures/replay_h2.pdf`
- `figures/replay_h3.pdf`

The manuscript identity in `SOURCE_INDEX.json` refers to the DARIA v4
source and PDF captured after the approved TR01--TR05 transition repairs.
A concurrent manuscript revision appeared during publication. Both
snapshots are identified in `MANUSCRIPT_SNAPSHOTS.json`; the current result
builder and all eight generated outputs still match this release byte for
byte. The concurrent manuscript edits were left unchanged.

## Implementation import checks

Julia 1.12.6 successfully loaded the unpacked DARIA facade and its JadeJcade
dependency, and the unpacked IRIS-BP implementation through JunaCore.
`CAJODE.solve` and `JunaCore.Juna._ofdm_bp_feedback_ici_candidate` were
present. The checks used disposable copies of the recorded Project/Manifest
files with local dependency paths relocated to the unpacked archive.
Original archived manifests and implementation files remained unchanged.

These checks establish source completeness for the recorded artifacts,
library loading, and exact reproduction of the saved comparison outputs.
They do not rerun the receiver campaigns. A fresh replay additionally needs
the separately supplied raw recordings and the historical launcher's
execution setup.
