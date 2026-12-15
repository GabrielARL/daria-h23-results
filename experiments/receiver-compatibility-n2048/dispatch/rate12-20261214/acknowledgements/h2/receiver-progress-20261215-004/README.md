# H2 offline receiver results — partial snapshot 004

Snapshot taken 2026-12-15T09:12:48Z from the offline campaign at
`C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete, with no failed or incomplete cases.
- IRIS: 3,337/9,024 cases complete. Worker 3291–3337 exited successfully and
  the controller remained active offline.
- `results.csv` and `summary.json` contain the latest flushed aggregate;
  `status.json` records the per-case count and disk state at this snapshot.
- Full lossless states remain local under the output root; this commit contains
  aggregates and run metadata, not the multi-gigabyte state population.
