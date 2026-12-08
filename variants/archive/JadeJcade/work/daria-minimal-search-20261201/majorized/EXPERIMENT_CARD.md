# R3-LS-EV-SCALED-ANCHOR-MAJOR-RED-H1-001

Registered 2026-12-01 after both EV and normalized-anchor candidates failed
the unchanged finite cyclic-bit stationarity gate. No implementation precedes
this card. User authority remains continued search and full campaign if the
registered anchor and fixed screen succeed.

- Mechanism fingerprint: same full C, shared b, exact local parity-polytope z
  and persistent scaled dual u; same weighted quadratic residual, expected
  QPSK variance weight1, full-array per-symbol anchor 4/v_s, beta0.8, rho3,
  exact diagonal-plus-rank-one C solve and exact parity projection.
- Closest attempts: failed R3-LS-BETA-EV-SCALED-ANCHOR-RED-H1-001 and the
  retained R3-PARITY-ADMM-TEMPORAL-RECEIVER-001 bit-operator repair. This is a
  transfer of that retained operator to the simplified objective, not a new
  optimizer or Route-2 decoder.
- Only causal difference: replace the cyclic inner bit minimization with
  exactly one simultaneous Gershgorin-majorized closed-form bit update per
  outer update. The source objective and channel solve remain unchanged.
- Blocking observation: 50 cyclic sweeps could not meet 1e-8 stationarity at
  EV attempt30 (2.12e-6) and normalized attempt15 (1.25e-4). Neither completed
  the registered schedule. The retained bit operator was designed for this
  same finite-inner-solve failure and does not require a stationary bit block.
- Predicted diagnostic: complete a bounded, certified bit operator on each of
  the fixed 50 outer updates; lower errors and parity violations are measured
  outcomes, not promised consequences of the operator certificate.
- Bit certificate: finite separable majorant; majorant after <= before;
  actual frozen-dual objective after <= majorant after and <= before, each
  with relative tolerance 1e-10. Record projected KKT only as a diagnostic.
  Explicitly set conditional_bit_minimization=false and bit_kkt_gate=false.
  This is a different operator/certificate, not relaxation of the rejected
  cyclic solver's 1e-8 tolerance. No line search, extra sweeps or decoder.
- Protocol: authenticated p05/s30/Red1/H1/frame23, actual old-DARIA reference
  one error and syndrome0, two fresh-state deterministic repeats, hard
  channel-LLR initialization, 50 outer updates, no early stop, one thread,
  pinned Julia/frozen environment and exclusive Route-3 lock.
- Channel certificate: unchanged exact C minimization, relative KKT1e-10 and
  frozen-dual objective nonincrease. No descent claim across dual updates.
- Tests: retain all normalized objective/channel tests; compare majorizer and
  bit result with the frozen retained operator; dense majorant PSD check;
  finite-difference gradient; fixed bits and untouched z/u in the bit step;
  exact one-step schedule; demonstrate certified update need not reach bit
  KKT1e-8; deterministic results and unchanged channel solve; failure guards.
- Primary gate: all 50 updates certified, <=1 payload error and syndrome0 in
  both repeats, warmed solve<60s and allocation<6GiB. Preserve raw output
  before truth scoring; no truth-dependent selection or fallback.
- Stop rule: close this ID on failure, no operator damping/budget/coefficient
  sweep. Only a separately evidenced causal successor may follow. On pass,
  use unchanged screen5 and complete-campaign criteria from SEARCH_PLAN.md.
