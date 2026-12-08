# Pilot-temporal candidate source audit

Date: 2026-12-01

Scope: read-only design/source audit of
`R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001`. This note is not a receiver
execution, performance result, or launch authorization.

## Authenticated inputs

- Experiment card:
  `pilot_temporal/EXPERIMENT_CARD.md`, SHA-256
  `ecdc1d7a117d7882cc6878ebd83fcb34e72dfab8a30c53cbd92989d4979484d9`.
- Candidate source:
  `pilot_temporal/least_squares_pilot_temporal_parity_admm.jl`, SHA-256
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`.
- Immediate parent source:
  `majorized/least_squares_majorized_parity_admm.jl`, SHA-256
  `826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`.

## Verdict

No static pre-test blocker remains in the audited candidate SHA. The source is
an isolated Route-3 temporal-prior transfer: it does not change the state,
parity layer, majorized bit operator, robust fit, frequency regularizer, or
registered outer schedule.

Two issues found during the audit were corrected before this SHA was frozen:

1. `temporal_weight` now accepts only `0` (parent regression) or `1`
   (registered candidate), preventing an unregistered strength sweep.
2. The nonfunctional coordinate-only include fallback was removed. The source
   now requires the frozen CAJODE type universe and asserts the recovered
   Coordinate, Robust, Temporal, and ReceiverCore identities and required
   temporal APIs.

## Checklist evidence

- The active prior is derived once per solve-local problem/configuration from
  the frozen pilot regression with a zero pilot-noise vector. The candidate API
  accepts no replay-noise value, and the cache is guarded by exact problem
  identity and keyed by `(lambda, temporal_weight)`.
- The coupled channel assembly receives an all-one observation-weight vector,
  `delta=Inf`, and channel smoothness `0`. Thus it adds neither pseudo-Huber
  reweighting nor frequency smoothing.
- Sparse Cholesky is checked. The coupled normal-equation residual and its
  per-symbol relative residuals are computed before `state.C` is mutated. A
  failed certificate returns without a partial channel write.
- On a passing certificate, the complete stored channel array is first reset
  to `C0`; only the frozen system's active global indices are then overwritten.
  This preserves the literal full-array variance-scaled anchor, including
  padding.
- The temporal term is included exactly once in the scientific/augmented
  objective and exactly once in the post-consensus reported total.
- The parent Gershgorin majorizer, simultaneous bit update, replica projection,
  and dual update bodies are unchanged. The temporal term is constant during
  the bit block and is included only in its before/after descent certificates.
- The trace exposes the effective temporal weight, gain, base and applied
  precisions, derivation records/count, no-noise flags, unit weights,
  infinite-delta/non-robust flag, zero smoothness, coupled solver, and unchanged
  bit/channel tolerances.

## Operational guard

`Config.temporal_weight` defaults to `0` solely so the complete parent suite can
be rerun unchanged. Every anchor, screen, or campaign command and frozen
manifest for this candidate must explicitly record `temporal_weight=1`; an
omitted value would run the parent receiver rather than the registered
candidate.

Independent mathematical tests and authenticated anchor/screen gates remain
required. This source audit makes no BER or parity-performance claim.

## Pre-launch wrapper audit

The anchor wrapper `pilot_temporal/run_profile.sh`, SHA-256
`d4849cf5b518b3bb30f483ab08d5c4adf9a7d2a90bc36977eb186bd96cc73570`,
pins the audited candidate SHA and explicitly supplies
`lambda=4`, `beta=0.8`, `expected_variance_weight=1`, `rho=3`, and
`temporal_weight=1`. Its default harness values are 60 seconds, 50 outer
updates, compatibility bit fields `1e-8/50`, and channel relative-KKT
tolerance `1e-10`. The execution root was absent and the global Route-3 lock
was free at the 2026-12-01 pre-launch check.

The snapshotted runner, adapter, and cases registry have SHA-256 values
`d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a`,
`afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`,
and `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`.
They are byte-identical to the harness snapshot used by the immediate
majorized parent. The wrapper uses one Julia/OpenBLAS/OpenMP thread; the
harness sets BLAS and FFTW to one thread, disables early CRC stopping, audits
zero decoder calls, verifies source/frozen identities after the run, and
scores truth only after raw output is durable. Exact replay-noise power is
passed to the adapter for provenance only; the candidate API never receives it
and the trace records that it is not used by the objective.

The anchor invocation is ready. The shared wrapper does not itself require a
passed anchor receipt before accepting `screen5`; therefore the screen must not
be launched until the anchor completion independently verifies
`status=complete_passed` and `screen_eligible=true`, unless that prerequisite is
added to the wrapper. The wrapper is not executable and should be invoked with
`bash` unless its mode is changed deliberately.
