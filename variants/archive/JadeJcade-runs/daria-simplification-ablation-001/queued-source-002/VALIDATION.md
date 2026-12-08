# Validation record

Validated on 2026-12-01 before queue activation.

- Python 3.11 compilation passed for all four Python programs.
- `bash -n` passed for `run_after_baseline.sh`.
- `systemd-analyze --user verify` passed for the path and service units.
- The generated registry parsed as TOML and contained one two-repeat anchor,
  five screen cases, and exactly 376 Red-1/H1 slab cases (47 frames at each
  SNR from 0 through 14 dB), with 381 unique case records.  Its deterministic
  SHA-256 is
  `a6c4680a08c7b0b0695c4e27b6f7007586493c1b18fb06cacca1e88218d32d64`.
- The stage scorer accepted the retained authenticated one-error/two-repeat
  anchor and the retained five zero-error screen cases after independently
  checking receipt, result, completion, decoder-word, and payload hashes.
- The campaign preparer passed an isolated end-to-end fixture, and the frozen
  controller's read-only `check` accepted its manifest and provenance.  The
  manifest points its anchor gate to the anchor score and its screen launch
  gate to a separate authorization record that pins all three stage scores.
- The full paired scorer passed an isolated 9,024-case/192-cell fixture after
  loading and comparing all 18,048 raw input records, including
  `graph_sha256` and the per-campaign configuration.
- The full-campaign controller order is fixed before results: combined
  deletion, frequency-only deletion, then expected-variance-only deletion.
  Only 376-case passes are eligible, and the sequence stops at the first
  full-population pass.
- The suite holds the exclusive Route-3 lock during preparation and scoring,
  releases it only for the frozen campaign controller, and reacquires it
  before inspecting or launching another result.  Infrastructure exits are
  retried by the service; scientific rejection is recorded and advances to
  the next already-qualified variant.
- Stage, full-outcome, and suite receipts are immutable: a restart validates
  and reuses matching receipts and refuses any different existing receipt.

No receiver was launched by these checks, and the active baseline campaign
was not modified.
