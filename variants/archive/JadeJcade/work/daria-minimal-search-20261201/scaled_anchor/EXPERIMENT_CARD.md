# R3-LS-BETA-EV-SCALED-ANCHOR-RED-H1-001

Registered 2026-12-01 before coding, after the EV-only successor was closed.
User authority: continue finding a working form and run the whole campaign
after success. Population and complete-campaign comparison remain in
`../SEARCH_PLAN.md`.

- Mechanism fingerprint: current Route-3 full banded C, shared b, exact local
  parity-polytope z, persistent scaled dual u; current cyclic coordinate bit
  minimization; diagonal-plus-rank-one conditional channel solve; hard
  channel-LLR initialization and 50 b -> C -> (z,u) updates with no early stop.
- Closest retained attempt: R3-LS-BETA-EV-PARITY-ADMM-RED-H1-001, rejected at
  update 30's finite-budget bit KKT gate, with 30 errors and syndrome 599.
- Only causal difference: replace the unscaled full-array channel anchor
  `4 sum_s ||C_s-C0_s||^2` by `sum_s 4||C_s-C0_s||^2/v_s`.
  Keep beta=0.8, expected variance=1, rho=3, quadratic residual, and no
  frequency smoothness, robust loss or cross-symbol prior.
- Blocking observation addressed: the current channel movement grew from
  beta-only's 15.21% to EV's 19.185% relative to C0. Its effective row ridge
  is 4*v_s, between 1.7888 and 2.9640 on the anchor, versus normalized ridge
  4. The measured EV endpoint costs 750.8619 under current scaling and
  1336.1375 after normalization. Normalization removes this symbol-dependent
  weakening without adding another coefficient or coupling rows/symbols.
- Predicted diagnostic change: less compensating channel movement and a
  different subsequent bit trajectory, fewer hard errors/violated checks,
  and completion of the unchanged numerical gates. This is falsifiable;
  anchor scaling does not algebraically fix a failed bit block at fixed C.
- Protocol fingerprint: identical authenticated p05/s30/Red1/H1/frame23;
  actual old-DARIA reference one payload error, syndrome zero; two fresh-state
  repeats; pinned Julia/frozen environment; one thread and Route-3 lock.
- Budgets: 50 complete outer updates, bit KKT tolerance 1e-8 and at most 50
  sweeps per block, channel relative KKT 1e-10, warmed solve below 60 seconds,
  allocation below 6 GiB. No deadline-based partial-output selection.
- Correctness gates: manual objective, finite-difference bit checks,
  independent dense C normal equations for unequal v_s, unchanged fixed bits,
  padding exactly C0, zero external decoder/fallback, source/input hashes,
  raw output durable before truth scoring, exact deterministic repeats.
- Primary anchor gate: all 50 updates pass numerical checks, at most one
  payload error and zero syndrome in both repeats. Then the already registered
  screen5 must pass before a fresh full campaign.
- Stop rule: close this ID on first numerical or scientific failure. Do not
  retune lambda, relax tolerance, increase sweeps or broaden its screen after
  rejection. Diagnose a separately authorized causal successor.

Classification: a causal normalization ablation, not the retained old
quadratic receiver (which also included frequency smoothness), not old robust
temporal DARIA, and not a different receiver route.
