# Validation record

Validated on 2026-12-01 before queue activation.

- Python 3.11 syntax parsing passed for all four Python programs.
- `bash -n` passed for `run_after_baseline.sh`.
- `systemd-analyze --user verify` passed for the path and service units.
- The frozen candidate source SHA-256 is
  `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
  A pinned-Julia adapter check confirmed that omitting `delta` reaches the
  source default `delta=Inf`; the frozen wrappers reject a non-finite value if
  it is supplied explicitly.
- The generated case registry parsed as TOML and contained one two-repeat
  anchor case, five screen cases, and exactly 376 Red-1/H1 slab cases: 47
  frames at each SNR from 0 through 14 dB. Its deterministic SHA-256 is
  `a6c4680a08c7b0b0695c4e27b6f7007586493c1b18fb06cacca1e88218d32d64`.
- Static validation found exactly seven independent variant calls in the
  preregistered order: two-term, beta-only, temporal-only, quadratic core,
  finite-`delta` core, no-frequency-penalty, and no-`Var[X]`-correction. One
  variant's result does not control whether another receives the 376-case slab.
- Synthetic anchor and screen fixtures with nonzero diagnostic error and
  syndrome counts passed when authentication, numerical validity, fixed-bit
  validity, durable output, schedule completion, and deterministic decoder
  output all passed. This confirms that those stages are integrity checks, not
  hidden zero-error performance gates.
- The synthetic 376-case scorer diagnosed a candidate with 4.25 percent more
  aggregate errors as within tolerance even when one SNR cell exceeded five
  percent and packet and syndrome diagnostics were worse. It diagnosed six
  percent more aggregate errors as outside tolerance. Both outcomes remain
  eligible for a full-population campaign after the integrity stages pass.
- The full paired scorer was exercised with complete synthetic populations of
  9,024 cases and 192 cells. It accepted about four percent more aggregate
  errors despite worse cell, packet, and syndrome diagnostics, and rejected
  six percent more aggregate errors. It also checked exact paired case IDs,
  input identity fields, configuration, authentication, and summary hashes.
- The campaign preparer passed an isolated end-to-end fixture for both Boolean
  slab outcomes. Its generated candidate configuration omitted `delta`,
  recorded the effective value as the pinned source default, authorized all
  seven variants in the fixed order, and was accepted by the frozen
  controller's read-only `check` command.
- The fixed full-campaign order is two-term, beta-only, temporal-only,
  quadratic core, finite-`delta` core, no-frequency-penalty, then
  no-`Var[X]`-correction. Slab performance is diagnostic only; the sequence
  stops at the first full-population aggregate pass.
- The suite holds the exclusive Route-3 lock during preparation and scoring,
  releases it only for the frozen campaign controller, and reacquires it before
  inspecting or launching another result. Infrastructure exits are retried by
  the service; full-population rejection is recorded and advances to the next
  eligible variant.
- Stage, full-outcome, and suite receipts are immutable: a restart validates
  and reuses a matching receipt and refuses a different existing receipt.

No receiver case was launched by these checks, and the active 9,024-case
baseline campaign was not modified.
