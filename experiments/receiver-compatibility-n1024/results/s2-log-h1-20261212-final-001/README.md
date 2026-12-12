# s2-log H1 complete results

This snapshot publishes **all 9,024 registered H1 cases**. The worker completed
at `2026-12-11T20:19:35.744` UTC and exited successfully.

- Scope: N=1024, code rate 1/4; p025/p05/p15; Red captures 1--4;
  SNR 0:2:30 dB; frames 1--47. All 192 cells contain exactly 47 frames.
- Source commit: `d6a6858588a32c48cd00f7139af1e37de1f62a5c`.
- Attempt: `DARIA-S2LOG-FULLCURVES-20261211-001`; host: `gabiel-ThinkPad-L440`.
- Origins: 9,012 new solves and 12 authenticated imports.
- Outcomes: 880,009 errors in 15,978,496
  payload bits, 4012 strict successes, and
  0 false accepts. Every registered case contributes,
  including wrong and rejected words.

`frames.csv` records all cases and their identities. `cells.csv` records the
192 complete pilot/capture/SNR cells. `ber_vs_snr.csv` contains 48 rows: for each
pilot ratio and SNR, it sums errors and payload bits across all four captures
and 47 frames per capture, then computes BER as total errors / total bits.
These are H1 results only; no speed comparison is claimed.

`completion.toml` and `summary.toml` retain the worker's terminal receipts.
The exporter checked their run/source identity and hash bindings, independently
recomputed all summary totals and imported-case counts from the 9,024 receipts,
and checked the summary's complete case-receipt hash map. It also checked every
receipt/marker/run binding, saved-state SHA-256, source hash, frozen configuration,
input axis, import lineage, error count and acceptance flag. `receipts.tar.gz`
contains all 9,024 receipts and 9,024 completion markers. The exporter did not
deserialize states or repeat scoring; the historical first-case audit retains
its own narrower scope.

Full `.jls` solver states remain in the local execution root named in
`snapshot.json`; they are not included in Git. Their hashes are retained in the
case receipts. Imported cases are excluded from new timing measurements.
No failure receipt was present in this execution at export; the earlier setup
failure remains preserved locally. `SHA256.json` authenticates every published
snapshot file except itself.
