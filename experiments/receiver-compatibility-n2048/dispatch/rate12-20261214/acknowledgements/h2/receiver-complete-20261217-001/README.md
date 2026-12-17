# H2 offline receiver results — complete campaign

Completion snapshot taken 2026-12-17T02:12:51Z (2026-12-17 Singapore time)
from `C:\DARIA_N2048_RECEIVER_H2_20261214_004`.

- Configuration: N=2048, rate 1/2, H2, DARIA followed by IRIS.
- DARIA: 9,024/9,024 cases complete.
- IRIS: 9,024/9,024 cases complete.
- Failed or incomplete cases: zero for both receivers.
- The campaign ran offline and transitioned from DARIA to IRIS automatically.
- `results.csv`, `summary.json`, `progress.json`, and `status.json` provide
  the final aggregate, completion state, and checksum.
- Full lossless states remain local under the output root; this commit contains
  aggregates and run metadata, not the multi-gigabyte state population.
