# H2 offline receiver results — partial snapshot 003

Snapshot taken 2026-12-16T08:04:33Z from the offline campaign at
`C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete, with no failed or incomplete cases.
- IRIS: 7,023/9,024 cases complete. Worker 6977–7023 exited successfully and
  the next offline worker was active.
- `results.csv`, `summary.json`, and `status.json` contain the published
  aggregate and exact per-case snapshot; the aggregate may lag until the next
  bounded worker flush.
- Full lossless states remain local under the output root; this commit contains
  aggregates and run metadata, not the multi-gigabyte state population.
