# s2-log H2 code-rate 1/2 partial result snapshot

This snapshot publishes **6,000 of 9,024 cases** from the running H2
campaign. It is a fixed prefix of the registered case list, not a finished
BER curve. The worker continues independently of this publication.

- Scope: N=1024, code rate 1/2; p025/p05/p15; Red captures 1--4;
  SNR 0:2:30 dB; frames 1--47. There are 192 cells, with 47 frames per cell.
- Source commit: `e45394774fbe3a056ca328d6b6b0b4746c3a7850`.
- Attempt: `DARIA-S2LOG-R12-FULLCURVES-20261212-001`; host: `DESKTOP-BIIAJA2`.
- Export started: `2026-12-13T01:00:37.003589+00:00`.
- Last included case: `p05-snr30-red4-h2-f31`.
- Origins: 6,000 new solves and 0 authenticated imports.
- Included outcomes: 4,620,515 errors in 28,226,080
  payload bits, 0 strict successes,
  0 false accepts. Every included case is scored,
  including wrong and rejected words. The totals describe only this prefix.

`frames.csv` records each included case and its identities. `cells.csv` lists
all 192 cells, including missing cells; `ber_observed` is errors/bits for the
available frames only. Incomplete cells must not be presented as finished
curves or pooled with missing captures to claim receiver performance.

`receipts.tar.gz` contains exactly 6,000 case receipts and 6,000
completion markers. The exporter checked every receipt/marker/run binding,
every included saved-state SHA-256, source hashes, configuration, input axes,
import lineage, error counts and acceptance flags. It did not deserialize
states or repeat scoring. The worker's existing validation and any included
independent audit have their own, narrower recorded scopes.

Full `.jls` solver states remain in the local execution root in `snapshot.json`;
they are not included in Git. `run.toml` records their source closure, and the
receipts record their hashes. Raw status/progress/launch/log files retain their
individual read boundaries; `snapshot.json` defines the authoritative fixed
population for this export. No failure receipt was present at export. Any earlier failed execution roots remain preserved locally.

Imported cases are excluded from new timing measurements. This read-only
export performs concurrent disk I/O; no speed comparison is claimed.
`SHA256.json` authenticates all files in this snapshot except itself.
