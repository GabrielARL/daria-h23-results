# R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001

Registered 2026-12-01 after the majorized four-term candidate was closed on
its accuracy/parity gate. This card precedes receiver implementation. Gabriel
authorized continued causal successors and a full campaign after passing the
fixed anchor and screen. No paper or reference result is changed.

- Mechanism fingerprint: full banded channel C, shared soft bits b, exact
  local parity-polytope replicas z, and persistent scaled duals u. Retain
  weighted quadratic residual, expected QPSK variance weight 1, full-array
  variance-scaled anchor weight 4, beta 0.8, rho 3, and one certified
  Gershgorin-majorized simultaneous bit update per outer update.
- Closest retained attempts: the rejected
  R3-LS-EV-SCALED-ANCHOR-MAJOR-RED-H1-001, and the prior architecture of
  R3-PARITY-ADMM-TEMPORAL-001. This is an isolated retained-prior transfer,
  not a new receiver route or restoration of old DARIA's complete objective.
  Frequency smoothness and robust fitting remain absent. Historical negative
  word-ranking evidence remains in scope; an anchor pass is not a global
  optimality or population claim.
- Only causal difference: add the positive quadratic channel term
  T(C)=sum_s p_s sum_(slot,k shared active) |C[slot,k,s+1]-a_s C[slot,k,s]|^2.
  The gain a_s is the least-squares regression of shared diagonal pilot
  coefficients in C0. Set p_s=1/max(raw_s,max(v_s,v_(s+1))/4), where raw_s
  is that regression's mean squared residual. Do not subtract injected
  replay-noise variance, use noise metadata, or tune these precisions.
  The prior is derived once per problem/configuration using pilots only.
- Blocking observation: the parent completed all 50 certified updates but
  returned seven payload errors and syndrome 188. Its channel fit is
  independent by received row. Exact hard-QPSK profiling collapses to a
  row-reweighted fixed-C0 score, so it cannot use consistency across OFDM
  symbols to distinguish channel correction from a changed bit assignment.
- Diagnostic evidence: authenticated endpoint execution005, report SHA-256
  b5aed86a480c8ee285f40856831683685c7202f2dca7f1337897856ae31f30af,
  compares the already
  durable parity-infeasible returned vector and the true codeword after
  separate exact parent-objective channel fits. Returned-minus-truth is
  -72.063546. At those unchanged fits, the pilot-only temporal term adds
  +54.211825 to that difference, whereas historical frequency smoothness
  adds only +1.091617. The temporal term therefore removes about 75.23% of
  the adverse rescore gap, but does not reverse it. This is not a new
  conditional channel solve, a comparison of two valid codewords, or proof
  of a decoding benefit. Temporal gradients are much larger than frequency
  gradients; normalized localization is stronger for frequency, so the
  evidence is directional rather than conclusive.
- Information boundary: the old precision used exact injected noise. Its
  min/max are 3.9642666424926025/4.524721403639216 on this case; the new
  pilot-only values are 3.9348993272943456/4.488124623098905. Every floor is
  inactive. The candidate must use the latter derivation without access to
  transmitted bits, payload errors, CRC truth, or the diagnostic cache.
- Predicted diagnostic change: the conditional channel solve couples
  adjacent-symbol coefficients, reduces T relative to the independent fit,
  and changes the following bit updates while retaining all numerical
  certificates. The testable receiver target remains <=1 payload error and
  syndrome zero; failure closes this candidate without coefficient/budget
  tuning. A change in cost alone cannot pass the performance gate.
- Executable channel operator: use the frozen temporal module's checked
  coupled normal equations with all observation weights exactly one,
  delta=Inf, and frequency-smoothness weight zero. Those settings are an
  assembly reuse, not a robust objective. Solve by checked sparse Cholesky,
  certify the residual before mutation, reset the complete stored C to C0,
  and write solved active coefficients. This preserves the literal full-array
  padding anchor. No iterative inner channel budget or approximate solve.
- Protocol fingerprint: original authenticated p05/s30/Red1/H1/frame23,
  actual old-DARIA reference one payload error and syndrome zero, two fresh
  deterministic repeats, unchanged graph/seeds/waveforms/acquisition,
  hard channel-LLR initialization, 50 outer updates, no early stop, pinned
  Julia/frozen environment, one Julia/BLAS/FFTW/OpenMP thread and exclusive
  Route-3 lock. No truth-containing diagnostic artifact is a receiver input.
- Correctness gates: independent dense quadratic normal equations, complex
  finite differences for T, equality with historical zero-noise derivation,
  zero-weight reduction to all parent tests, full padding reset, unchanged
  bit operator/replicas/duals, deterministic repeated solves, exact C relative
  KKT <=1e-10, bit majorant/descent certificates at relative tolerance 1e-10,
  valid fixed bits, finite state, and zero external decoder/fallback calls.
  Bit KKT remains diagnostic only, as in the parent operator registration.
- Budgets: exactly 50 outer updates; warmed solve <60 seconds and allocation
  <6 GiB. The compatibility bit-KKT/sweep fields remain 1e-8/50 but do not
  govern the one-step majorized bit operator.
- Stop rule: on a primary failure, retain artifacts and close this ID before
  another separately evidenced mechanism. No temporal-strength/gain/noise
  correction sweep, extra outer updates, or silent robust/frequency addition.
  On pass, run the unchanged screen5 and then the complete 9,024-case H1
  campaign with the all-returned-payload criteria in SEARCH_PLAN.md.

Implementation may expose temporal_weight=0 for exact parent regression tests;
the only registered receiver value is 1. All other coefficients are unchanged.
