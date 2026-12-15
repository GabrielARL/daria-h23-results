# H2 offline receiver results — partial snapshot 002

Snapshot taken 2026-12-15T05:46:25Z from the offline campaign at
`C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete, with no failed or incomplete cases.
- IRIS: 1,974/9,024 cases complete; the next IRIS case was in flight and the
  offline controller remained running.
- No network access, package download, or Git operation is required for the
  DARIA-to-IRIS sequence.
- `results.csv` and `summary.json` contain the latest completed aggregate;
  `status.json` records the per-case count and disk state at this snapshot.
- Full lossless states remain local under the output root; this commit contains
  aggregates and run metadata, not the multi-gigabyte state population.
