# H2 offline receiver results — storage-held snapshot

Snapshot taken 2026-12-15T23:00:43Z (2026-12-16 Singapore time) from the
offline campaign at `C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete, with no failed or incomplete cases.
- IRIS: 5,848/9,024 cases complete, with no failed or incomplete cases.
- The controller entered `storage_hold` after the completed worker and retained
  all lossless states; no cases were discarded.
- `results.csv`, `summary.json`, and `status.json` contain the published
  aggregates and exact storage-held state.
- Full lossless states remain local under the output root; this commit contains
  aggregates and run metadata, not the multi-gigabyte state population.
