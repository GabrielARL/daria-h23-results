# s2-log H2 partial result snapshot

This snapshot publishes **5,350 of 9,024 cases** from the running H2
campaign. It is a fixed prefix of the registered case list, not a finished
BER curve. The execution stopped before completion; `failure.toml` is included below.

- Scope: N=1024, code rate 1/4; p025/p05/p15; Red captures 1--4;
  SNR 0:2:30 dB; frames 1--47. There are 192 cells, with 47 frames per cell.
- Source commit: `d6a6858588a32c48cd00f7139af1e37de1f62a5c`.
- Attempt: `DARIA-S2LOG-FULLCURVES-20261211-001`; host: `DESKTOP-BIIAJA2`.
- Export started: `2026-12-12T07:56:35.529459+00:00`.
- Last included case: `p05-snr02-red4-h2-f39`.
- Origins: 5,350 new solves and 0 authenticated imports.
- Included outcomes: 551,794 errors in 11,610,480
  payload bits, 1499 strict successes,
  0 false accepts. Every included case is scored,
  including wrong and rejected words. The totals describe only this prefix.

`frames.csv` records each included case and its identities. `cells.csv` lists
all 192 cells, including missing cells; `ber_observed` is errors/bits for the
available frames only. Incomplete cells must not be presented as finished
curves or pooled with missing captures to claim receiver performance.

`receipts.tar.gz` contains exactly 5,350 case receipts and 5,350
completion markers. The exporter checked every receipt/marker/run binding,
every included saved-state SHA-256, source hashes, configuration, input axes,
import lineage, error counts and acceptance flags. It did not deserialize
states or repeat scoring. The worker's existing validation and any included
independent audit have their own, narrower recorded scopes.

Full `.jls` solver states remain in the local execution root in `snapshot.json`;
they are not included in Git. `run.toml` records their source closure, and the
receipts record their hashes. Raw status/progress/launch/log files retain their
individual read boundaries; `snapshot.json` defines the authoritative fixed
population for this export. The preserved failure receipt records: `SystemError: opening file "/mnt/c/DARIA_S2LOG_H2_20261211-execution008/progress.toml": No such file or directory`.

Imported cases are excluded from new timing measurements. This read-only
export performs concurrent disk I/O; no speed comparison is claimed.
`SHA256.json` authenticates all files in this snapshot except itself.
