# R3-LS-BETA-PARITY-ADMM-RED-H1-001

Status: preregistered before implementation and measured execution on
2026-12-01.

- attempt ID: `R3-LS-BETA-PARITY-ADMM-RED-H1-001`
- mechanism fingerprint: Route 3 with the linked implementation's full banded
  channel `C`, one shared soft value `b_i` per coded bit, one exact
  parity-polytope replica `z_e` and one persistent scaled dual `u_e` per
  Tanner-graph edge, and the unchanged `b -> C -> (z,u)` schedule.  The
  objective is the current variance-weighted least-squares residual plus the
  current unscaled full-array `4||C-C0||_F^2` anchor, the unchanged scaled-ADMM
  consensus term, and exactly one restored term,
  `0.8 sum_{i not fixed} b_i(1-b_i)`.
- protocol fingerprint: authenticated `n1024-p05`, Red 1, hydrophone 1,
  frame 23, specified SNR 30 dB, snapshot 2147, payload seed 100027, noise
  seed 10101027, 2,024 payload bits, hard conditional-channel-LLR
  initialization, `rho=3`, 50 complete updates, bit projected-KKT tolerance
  `1e-8`, at most 50 coordinate sweeps per bit block, channel KKT tolerance
  `1e-10`, no early acceptance stop, two fresh-state deterministic repeats,
  and zero BP, normalized-min-sum, external-decoder, list, oracle, CRC-rescue,
  or fallback calls.
- closest retained attempt: `R3-LS-PARITY-ADMM-RED-H1-REPEAT-001` on the
  identical authenticated case.  It returned 56 payload-bit errors and
  syndrome weight 1185 in both repeats.  The historical DARIA reference for
  the same physical case has one payload-bit error and syndrome zero.
- only causal difference: set `beta=0.8` in the bit objective and its exact
  coordinate gradient and curvature.  Keep the received-signal term, channel
  anchor, row-wise ridge channel solve, parity projection, persistent state,
  initialization, `rho`, tolerances, update budget, output rule, and case
  unchanged.
- blocking observation addressed: the linked receiver's available transferred
  outputs are numerically usable but do not reach parity-valid/CRC-valid hard
  words; on this anchor its hard word has syndrome 1185.  The restored term
  directly penalizes fractional soft bits while remaining zero at binary
  endpoints.
- predicted diagnostic change: lower terminal integrality RMS and maximum,
  lower syndrome weight, and ideally a parity-valid hard word.  Because the
  term is zero at every binary word, it is not predicted to repair a
  truth-versus-wrong-valid-word objective ordering defect.
- anchor case and matched baseline: the case above, reconstructed through the
  frozen physical-identity index.  The current LS baseline receipt and the
  historical DARIA/Fast-Full row are read-only references; neither is rerun.
- iteration and runtime budgets: exactly 50 requested updates and a
  60-second post-return limit per solve; two repeats; one Julia, BLAS, FFTW,
  and OpenMP thread under the shared Route-3 lock.
- correctness, parity, and consistency gates: authenticated input identities;
  exact repeat equality of the hard word, payload, continuous terminal state,
  and scientific trace; finite state; all 50 complete updates; exact fixed
  coordinates; independently recomputed syndrome and CRC; zero forbidden
  decoder/fallback calls; warmed time below 60 seconds and allocation no more
  than 6 GiB.  The scientific anchor passes only if both repeats have at most
  one payload-bit error and syndrome zero, matching the retained old-DARIA
  anchor accuracy.  CRC validity is reported but is not required because the
  retained one-error DARIA anchor is CRC-invalid.
- stop rule after failure: preserve the complete candidate output and mark
  this ID rejected.  Do not change `beta`, `lambda`, `rho`, tolerances,
  initialization, budget, case, or add expected-symbol variance, robust loss,
  channel smoothness, or temporal coupling under this ID.  Do not launch a
  preflight set or BER curve.  Any next one-factor mechanism requires a new
  registered ID and explicit user direction.

Anti-circularity classification: causal Route-3 objective ablation.  Searches
of the route ledger, local refs, worktrees, run roots, and nearby experiment
sources found no retained least-squares/full-array-anchor receiver that adds
only the binary-attraction term.  This is not the older quadratic joint
objective, which also used expected-symbol variance, a variance-scaled active
channel anchor, and frequency smoothness; it is not robust or temporal DARIA.

Claim boundary: a pass would identify a minimal anchor-level compatibility
repair, not establish BER-curve parity with old DARIA.  A failure would close
this exact one-term repair only.  No paper equation, plot, receiver name, or
retained result is changed by this attempt.
