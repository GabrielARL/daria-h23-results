# DARIA-PILOT-TEMPORAL-ENDPOINT-DIAGNOSTIC-001

## Purpose

Explain the rejected registered anchor of
`R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001` without changing or rerunning the
receiver.  The anchor completed all 50 registered updates in both repeats but
returned the same parity-infeasible hard vector with two payload errors and
syndrome weight 11.  This diagnostic asks whether that endpoint is explained
by the current five-term objective, by residual outliers, or by the geometry
of the historical frequency-smoothness term.

## Frozen input and truth boundary

- Case: `p05-snr30-red1-h1-f23` only.
- Anchor artifacts must be complete, durable, repeat-deterministic, and
  authenticated by their completion and case-receipt hashes before truth is
  accessed.
- Candidate source SHA-256 must be
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`.
- The temporal anchor manifest, completion, and case receipt are pinned to
  SHA-256 `323dbc3417f9f85bdcf13999fe728073b2929e39dc688e9fa9eb92dc474a489e`,
  `df71942f39eefe94c50468740a360d95ae44c2974a93a84ceabf336c97fd8573`,
  and `cb100271654762f7baeed4b8245531180c530ed640a614c7371b05664022d521`,
  respectively.
- Registered coefficients are fixed at `lambda=4`, `beta=0.8`,
  `expected_variance_weight=1`, `rho=3`, and `temporal_weight=1`.
- The truth-containing offline reconstruction cache is permitted only after:
  (1) its SHA-256 equals
  `8643ecb81ea6053e80dc160138acdd31d9ca7a65e4210dca7289ab02f3b7914c`;
  and (2) the new anchor's case and all eight authenticated identity hashes
  equal the independently authenticated execution-005 report (SHA-256
  `b5aed86a480c8ee285f40856831683685c7202f2dca7f1337897856ae31f30af`).
- The cache is diagnostic-only and must never be supplied to a receiver run.
  Only its reconstructed problem and truth word may be reused; its old
  endpoint, old profiles, influence ordering, and rankings are excluded.  The
  cached problem variances and acquisition record must also equal the new
  temporal anchor trace before the cached problem is used.

## Registered analyses

1. Build three separate fixed-bit channel problems using the candidate's
   coupled temporal channel solve:
   the stored soft endpoint, the returned infeasible hard vector, and the
   reconstructed truth word.
2. For each bit vector, evaluate the current five-term objective at `C0`, the
   stored temporal terminal channel, and its own coupled profiled channel.
   The five terms are weighted physical least squares, expected QPSK
   variance, the variance-scaled full-array channel anchor, binary attraction,
   and the registered pilot-only temporal term.  ADMM augmentation is excluded.
3. Require the candidate's coupled conditional-solve certificate and an
   independently evaluated direct gradient of the five-term channel equations
   for every profile; the independent check must not reuse the frozen coupled
   system builder.  The soft profile must reproduce the stored terminal channel
   to relative Frobenius error at most `1e-10`.  The earlier independent-row closed-form identity
   is not applicable and is not a validity condition.
4. On the fixed states only, report the historical pseudo-Huber replacement
   with fixed delta `0.926` and the historical frequency-correction smoothness
   term with fixed weight `0.2/v_s`.  These are offline rescoring terms, not a
   combined objective and not a re-solve.
5. At the stored temporal terminal channel, compare returned-hard and truth
   row residuals using the preregistered absolute-influence ordering.  Report
   K50/K90 concentration and descriptive overlap/cosine metrics for the exact
   current temporal, historical frequency, and anchor gradients on the active
   coefficient mask.

## Exclusions

- No receiver edit, additional receiver update, BER result, parameter sweep,
  threshold choice, early stopping, pseudo-Huber candidate, or frequency-prior
  candidate.
- No rowwise/current-profile closed-form claim.
- No use of replay-noise metadata in the candidate objective or profile.
- No selection of a successor from this script; it produces diagnostic facts
  only.

## Validity and output

The report is `complete_valid` only if all artifact/source/cache identity
checks pass, both repeats are scientifically equal, all three coupled profiles
pass their registered and independently evaluated KKT checks, the soft profile
reproduces the stored terminal channel within tolerance, and every reported
number is finite.  Write one immutable TOML report atomically.  The diagnostic
source and this card must be copied to distinct-inode frozen snapshots and
re-hashed before and after execution.
