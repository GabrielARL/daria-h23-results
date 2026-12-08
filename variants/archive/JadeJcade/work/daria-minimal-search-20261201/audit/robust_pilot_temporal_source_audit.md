# Robust pilot-temporal source audit

Date: 2026-12-01

Candidate: `R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001`

Frozen source:
`work/daria-minimal-search-20261201/robust_pilot_temporal/robust_pilot_temporal_parity_admm.jl`

SHA-256:
`ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`

Card SHA-256:
`7f6e3b4198021ef8576ab4dda0d906265561755879859eca3347b13b72e6bb9a`

## Verdict

**PASS for the registered source mechanism.** No static source blocker remains
for the pinned anchor replay. This is a source/mechanism verdict, not a test
result, replay result, screen authorization, or population-performance claim.
The independent test receipt and the frozen run wrapper remain separate launch
gates.

## Card-to-source checks

- Route identity is unchanged: the source recovers the frozen coordinate,
  robust, and temporal modules from one shared type universe and verifies their
  module identities (lines 49--66). Persistent parity state and the existing
  majorized bit operator remain in use; the observation weights are eliminated
  block auxiliaries, not new persistent graph state.
- The only registered objective change is the finite pseudo-Huber fit. Each
  active-row energy contains both the physical residual and the expected-QPSK
  variance before division by the symbol variance (lines 237--280). The robust
  objective applies `H_delta` to their sum and adds the scaled full-array
  anchor, binary term, pilot-only temporal term, and optional consensus term
  exactly once (lines 584--679). Physical and expected-variance totals are
  diagnostics and are not re-added at finite delta.
- The finite registered scale is restricted to `0.926`; `Inf` is the only
  alternate value and is reserved for parent regression. Temporal strength is
  restricted to zero or one, frequency smoothness is zero, and the pilot prior
  uses zero noise subtraction. No replay-noise value, truth word, payload,
  decoder, or diagnostic cache enters the receiver.
- Weights are recomputed at the two registered boundaries: immediately before
  the bit block and again after the bit change, immediately before the channel
  block (lines 1702--1705 and 1747--1758). Objective and surrogate evaluations
  do not refresh or overwrite the supplied frozen weight vector. Active row
  energies and derived weights have explicit finite/range guards (lines
  237--280 and 312--329).
- The weighted bit system applies the row weight to the physical quadratic and
  to expected-variance curvature. The unchanged beta/rho terms are outside that
  weighting. Its certificate nests the Gershgorin quadratic majorant inside the
  fixed-weight pseudo-Huber tangent and checks tangent contact, both
  majorization relations, and actual robust-objective nonincrease.
- The coupled channel assembly receives the frozen observation weights through
  the retained temporal system. In that retained assembly, weights multiply
  only the observation rank-one term, observation right-hand side, and
  expected-variance diagonal; the variance-scaled anchor and temporal prior are
  unweighted. Frequency smoothness remains zero.
- The coupled normal-equation residual is checked before any channel mutation.
  A failed KKT check leaves the channel untouched. A passing solve resets the
  complete stored band to `C0` before writing active coefficients, preserving
  the full-array padding convention (lines 1495--1557).
- Channel KKT is correctly scoped to the frozen-weight quadratic surrogate at
  finite delta. The source and trace do not claim exact conditional
  minimization of the nonlinear robust block. The global achieved
  `conditional_surrogate_exact` flag is non-vacuous: it requires that a channel
  block actually ran and that every such block passed its surrogate KKT check
  (lines 1921--1934).
- The `delta=Inf` surrogate requires unit active weights and returns the parent
  objective using the parent's separate physical/expected-variance summation
  order (lines 705--724). This removes a certificate-rounding difference while
  preserving the immediate parent's scientific-state path. The rowwise channel
  solver label is used only for zero temporal weight together with infinite
  delta; the registered finite-delta candidate is labelled as the coupled
  weighted solve.

## Provenance and anti-circularity

- The card pins the immediate parent source at
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`,
  the retained robust source at
  `14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0`,
  and the unchanged cases file at
  `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`.
  Those hashes were rechecked during this audit.
- This candidate is a retained robust-mechanism transfer inside the already
  coupled Route-3 objective, not a new route or a novel likelihood. The
  historical robust-only ranking limitation and the new diagnostic's lack of a
  ranking reversal remain recorded limitations. The anchor and later gates,
  rather than the motivating one-case rescore, decide performance.

## Remaining interpretation limits

- A tangent/KKT certificate is block-local with frozen weights and frozen ADMM
  duals. It is not a global convergence certificate and does not apply across
  the consensus/dual update.
- The bit KKT field remains diagnostic; the registered bit operator is one
  simultaneous majorized update, not a conditional bit minimizer.
- Passing the anchor would justify only the unchanged five-case screen. It
  would not establish old-DARIA-level population performance without the
  preregistered full campaign.
