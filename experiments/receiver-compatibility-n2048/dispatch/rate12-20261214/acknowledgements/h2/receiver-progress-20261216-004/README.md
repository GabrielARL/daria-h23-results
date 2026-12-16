# H2 offline receiver results — partial snapshot 004

Snapshot taken 2026-12-16T08:51:07Z from the offline campaign at
`C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete, with no failed or incomplete cases.
- IRIS: 7,211/9,024 cases complete. Worker 7,212–7,258 was active at the
  snapshot.
- `results.csv`, `summary.json`, and `status.json` contain the published
  aggregate and exact completed-case snapshot.
- Full lossless states remain local under the output root; this commit contains
  aggregates and run metadata, not the multi-gigabyte state population.
