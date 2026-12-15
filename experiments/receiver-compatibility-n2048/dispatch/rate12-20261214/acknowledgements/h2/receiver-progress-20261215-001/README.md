# H2 offline receiver results — partial snapshot

Snapshot taken 2026-12-15T02:38:14Z from the offline campaign at
`C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete, with no failed or incomplete cases.
- IRIS: 658/9,024 cases complete; the offline controller was still running.
- No network access, package download, or Git operation is required for the
  DARIA-to-IRIS transition.
- `results.csv` and `summary.json` are the controller's latest bounded-batch
  aggregate. The per-case receipt count in `status.json` is authoritative for
  the snapshot because the aggregate is flushed only at worker-batch edges.
- Full lossless states remain on the machine under the output root; this
  commit contains aggregates and run metadata, not the multi-gigabyte state
  population.

The campaign remains active after this snapshot. The next publication can
replace this snapshot or add a later timestamped directory.
