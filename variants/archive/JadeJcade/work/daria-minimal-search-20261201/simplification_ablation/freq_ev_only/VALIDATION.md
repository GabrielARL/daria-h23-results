# Validation record

Validated on 2026-12-02 before activation.

- This package runs only the preregistered `DARIA-SIMP-FREQ-EV-001`
  candidate. Static inspection found exactly one stage call and one full
  campaign call, both with `beta=0.8`, `expected_variance_weight=0`,
  `temporal_weight=1`, `delta=0.926`, `frequency_weight=0`, and
  `noise_subtraction=1`.
- The candidate source remains pinned to
  `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
  The profile runner and adapter remain pinned to
  `35b225f457459c7abe7446e0f66ef06796499b6e76af8d9c496bd7a798c9acec`
  and
  `ef68aab2e83366269c2cdf51211b1f09def65c066ba3354d421ef3fa1bc7525e`.
- `bash -n` passed for `run_freq_ev_only_after_baseline.sh`.
- Python 3.11 syntax compilation passed for all four Python programs.
- `systemd-analyze --user verify` passed for the service and path units.
- Regenerating the staged case registry produced SHA-256
  `a6c4680a08c7b0b0695c4e27b6f7007586493c1b18fb06cacca1e88218d32d64`,
  matching the preregistered 381-entry anchor, screen, and slab registry.
- The unchanged paired full scorer verifies 9,024 matched cases and accepts
  only when aggregate candidate payload errors are no greater than 1.05 times
  both the authenticated full-objective baseline and old DARIA. Per-cell,
  packet-success, and syndrome comparisons remain diagnostics.
- Anchor and screen failures stop the candidate. A 376-case slab miss is
  recorded but does not prevent the full campaign. Full-score exit 2 is a
  valid scientific rejection rather than an infrastructure failure.
- The wrapper authenticates the baseline's terminal status, case/chunk counts,
  controller check, and aggregation hashes before launching any candidate
  case. It uses the shared Route-3 lock and releases it only while the full
  controller runs.
- Stage and full receipts validate attempt, exact configuration, source and
  completion identities, stage-score hashes, campaign-completion hashes, and
  paired-score hashes before reuse.
- Independent read-only review found no launch blocker. The old seven-variant
  service has no enabled path trigger, and the earlier H1-to-H2/H3 wrapper is
  absent, so this package is the only downstream path consumer.

The remaining inherited limitation is fail-closed behavior for a partially
written stage profile: it is preserved for audit and requires inspection
before a deterministic rerun. The full 9,024-case controller itself is
resumable from authenticated chunk receipts.

