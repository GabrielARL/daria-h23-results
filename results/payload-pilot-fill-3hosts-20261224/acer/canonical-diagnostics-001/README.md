# Acer canonical diagnostic supplement

This is a post-production diagnostic executed on the actual Acer host on 2026-12-24. It does not rewrite or replace the original production run.

- Cases: 14; diagnostic receiver evaluations: 56.
- Native vs SPEED-01: 84/84 input-hash equalities and 252/252 receiver-field equalities.
- Canonical-parent comparison: native and SPEED-01 each matched 28/84 input hashes and 233/252 receiver fields; the exact failures are in `comparison/comparison.json`.
- The four canonical input hashes that differ in every case are `transmitted_sha256`, `replayed_sha256`, `received_sha256`, and `corrected_sha256`; no threshold or expected value was changed.
- The isolated production bad state remains unresolved and quarantined; no backup matching the recorded hash was found, and the original file was not changed.
- The 460-file parent-source audit is recorded in `provenance/source_inventory_audit.json`.
- Controller provenance remains limited because the controller was not in the original registered source inventory.

Record contents are compact TOML/JSON/log/source-binding files. Recordings, waveform arrays, and saved-state arrays are excluded.
