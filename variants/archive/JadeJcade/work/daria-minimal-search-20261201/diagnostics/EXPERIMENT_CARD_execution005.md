# DARIA-MAJORIZED-ENDPOINT-DIAGNOSTIC-001

Registered 2026-12-01 after the fixed majorized anchor completed all 50
certified updates but missed its accuracy gate (seven payload errors and
syndrome weight 188 in both repeats). This is a read-only, post-output
diagnostic. It does not define a receiver candidate and cannot pass an anchor,
screen, or campaign gate.

- Frozen input: authenticated case `p05-snr30-red1-h1-f23` from
  `R3-LS-EV-SCALED-ANCHOR-MAJOR-RED-H1-001`, repeat 1, using the already
  durable raw terminal channel, posterior, and returned word. Repeat 2 must
  have the same terminal channel and posterior before repeat 1 is analysed.
- Information boundary: verify every raw artifact against its completion
  receipt and reconstruct the authenticated waveform before deriving or
  loading the transmitted codeword. Truth is used only after those checks and
  is never supplied to the candidate or used to alter its output.
- Objective table: evaluate the unchanged scientific objective (weighted
  received-signal least squares, expected-symbol-variance term with weight 1,
  quadratic channel anchor with coefficient 4, and binary-attraction term
  with coefficient 0.8; ADMM augmentation excluded) for each of three bit
  vectors: the terminal soft vector, the returned parity-infeasible hard
  vector, and the
  transmitted valid codeword. For each bit vector evaluate three channel
  choices: the pilot channel `C0`, the stored terminal channel, and the exact
  conditional channel minimizer produced by the unchanged candidate channel
  solve.
- Residual diagnostic: for the terminal soft endpoint and the truth-profiled
  endpoint, record per-symbol distributions of the normalized physical row
  residual `|predicted-received|^2/v_s`, including count, sum, mean, RMS,
  median, p90, p95, p99, and maximum.
- Channel diagnostic: for the stored terminal channel and the truth-profiled
  channel, record per-symbol movement from `C0` and neighboring-carrier
  roughness of that correction. Record both all stored adjacent carrier pairs
  and adjacent active-carrier pairs. These are descriptive diagnostics, not
  additional objective terms.
- Hard-word structural check: measure the off-diagonal and padding energy of
  `C0`, verify constant unit QPSK symbol energy on every valid hard-symbol row,
  and compare the exact solver's conditional hard-word objective with the
  row-closed-form expression. The row identity is general; when every hard
  word gives the same row energy, additionally test the scalar proportionality
  between profiled and fixed-`C0` weighted least squares. Call the stored
  syndrome-188 output the returned parity-infeasible hard vector, not a
  feasible wrong codeword. This is a report-only identity check, not a
  receiver modification.
- Conditional solve certificate: retain the exact channel-solve result and
  KKT/descent certificate for each of the three bit vectors. A failed
  certificate makes the diagnostic terminally invalid; it must not be
  repaired by changing the solver, coefficients, or data.
- Operator-lag diagnostic: at the stored soft endpoint, rebuild the unchanged
  bit quadratic and report the free-coordinate Gershgorin curvature `h`, the
  parity/binary part `rho*degree-2*beta`, their sum, and `h`'s fraction of the
  full simultaneous-update denominator. No parity replica or dual is needed
  for these curvature-only measurements, and no bit update is performed.
- Historical-term rescore: without changing or re-solving any endpoint, apply
  the frozen historical formulas to `C0`, the stored terminal channel, and the
  independently least-squares-profiled returned-hard and truth channels.
  Report the exact `smooth_edges` frequency-correction energy (coefficient
  0.2), pseudo-Huber row fit (delta 0.926), and exact `coupled_indices`
  temporal energy term by term. These values are not combined into a proposed
  objective and are not a new receiver result.
- Temporal counterfactual: derive the historical temporal gain and precision
  once with the authenticated injected replay-noise variance and once with
  the noise subtraction set to zero, keeping `C0`, raw innovation, floor, and
  anchor coefficient 4 fixed. The registered exact-noise form uses oracle
  replay metadata and must not be described as deployable pilot-only
  information. Report whether its precision differs from the zero-subtraction
  counterfactual.
- Localization: compare the frequency and temporal prior gradients with the
  carrier rows that contribute most to the truth-minus-returned residual gap.
  This descriptive overlap/correlation is used only to choose one later causal
  hypothesis; it is not an endpoint update or parameter sweep.
- Reuse artifact: alongside the TOML, save a hashed diagnostic-only serialized
  bundle of the authenticated numerical problem arrays and reconstructed
  endpoints. It contains truth and therefore must never be used as receiver
  input; its purpose is to avoid replay reconstruction for later offline-only
  checks.
- Output: one atomic TOML report containing source and input hashes, exact
  metric definitions, all registered measurements, and the diagnostic source
  SHA-256. No BER result is generated and no receiver artifact is replaced.
- Interpretation boundary: the comparisons may identify whether the endpoint
  is limited mainly by its bits, its channel correction, or their coupling.
  They do not establish population performance and do not authorize a new
  candidate without a separately registered causal change.
