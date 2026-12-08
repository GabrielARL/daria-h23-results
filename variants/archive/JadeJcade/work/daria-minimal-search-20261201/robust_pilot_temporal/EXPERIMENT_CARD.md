# R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001

Registered 2026-12-01 before implementation, after the pilot-only temporal
candidate was closed. Gabriel authorized continued causal tests and the whole
H1 campaign after the unchanged anchor and screen gates. No paper, receiver
name, old result or baseline is changed.

## Mechanism and only causal difference

Retain Route-3 state C,b,z,u, exact parity-polytope projections and persistent
scaled duals, fixed pilot bits, hard channel-LLR initialization, one simultaneous
Gershgorin-majorized bit update, and 50 outer updates without early stopping.
The pilot-only temporal gains/precisions, variance-scaled full-array anchor 4,
expected-QPSK-variance coefficient 1, beta 0.8 and rho 3 are unchanged.

Only replace the current quadratic expected observation energy by the retained
pseudo-Huber fit at its historical delta=0.926:

```text
E_sk = (|sum_j C_skj x_sj(b)-y_sk|^2
        + sum_j |C_skj|^2 Var(x_sj(b))) / v_s,
H_delta(E) = 2E / (1 + sqrt(1 + E/delta^2)),
J = sum_sk H_delta(E_sk)
    + 4 sum_s ||C_s-C0_s||_F^2/v_s
    + 0.8 sum_unfixed b_i(1-b_i) + T_pilot(C).
```

Frequency-correction smoothness remains zero. No injected replay-noise value,
truth, diagnostic cache, external decoder, word selector or fallback enters
the receiver. This is an isolated retained robust-mechanism transfer, not a
new route, novel likelihood, or restoration of the complete old receiver.

Closest retained attempts are the rejected
R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001, historical
R3-PARITY-ADMM-ROBUST-001/ROBUST-XFER-001, and the retained majorized temporal
receiver. Historical robust cyclic-bit certification failure and the Red-2
valid-neighbour ranking gap -0.0821 remain limitations, not erased evidence.
The current bit operator is the already validated retained majorized operator;
it does not repeat the closed cyclic solver under another ID.

## Blocking observation and falsifiable prediction

The immediate parent completed all 50 certified updates but returned two
payload errors and syndrome 11, versus old DARIA's one error and syndrome zero.
The previous row-separable parent had seven errors and syndrome 188. The
temporal intervention improves every post-first-channel syndrome measurement
and removes independent rowwise channel fitting, but leaves a localized
residual/parity conflict.

The authenticated offline report has SHA-256
f4de93008f282f6ce8c9842c666c6c2f066b9f7ad51baa772d0badee4be8907a.
All three current coupled profiles pass independent channel equations, and
the soft profile exactly reproduces the stored channel. At that channel,
8/5100 and 33/5100 rows account for 50% and 90% of the absolute returned-versus-
truth residual difference. The fixed historical robust fit reduces the adverse
truth-minus-returned gap from 42.0233541 to 23.4004766 (44.3155%). At their own
current coupled profiles it reduces 10.6282851 to approximately 8.5412602.
Neither comparison reverses. Adding the frozen frequency term instead changes
the latter gap by +0.0803379, an adverse direction.

These are comparisons with a parity-infeasible returned vector, not two valid
codewords, and fixed-state rescoring is not a robust conditional profile or a
receiver result. The earlier robust-priority advisory addressed the independent
rowwise collapse of the four-term parent. This successor instead tests bounded
influence in the now-coupled alternating trajectory; it makes no ranking-repair
claim. A full ranking reversal is not imposed post hoc as a surrogate for BER.
The actual performance gates below remain unchanged.

Prediction: reducing the influence of large observation energies while keeping
the parity forces and channel priors fixed changes the coupled trajectory and
allows the same 50-update budget to reach <=1 payload error and zero syndrome.
The hypothesis is rejected if that result is not achieved in both repeats.
No delta tuning, extra updates or automatic frequency addition follows failure.

## Pinned provenance

Provenance-only addendum before the first replay; no mechanism or gate changes.
All hashes are SHA-256, rechecked against the retained files on 2026-12-01.

- Immediate parent `pilot_temporal/least_squares_pilot_temporal_parity_admm.jl`:
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`.
- Parent `execution-001/anchor/completion.toml`:
  `df71942f39eefe94c50468740a360d95ae44c2974a93a84ceabf336c97fd8573`.
- Parent `cases/p05-snr30-red1-h1-f23/receipt.toml`:
  `cb100271654762f7baeed4b8245531180c530ed640a614c7371b05664022d521`.
- Retained Red-1 worktree `vendor/CAJODE/src/current_routemap/joint_cbz_robust_admm.jl`:
  `14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0`.
- Its historical `config/p0_slide_09.toml`:
  `75fcf1169b21436abc49fad4765db626371c1acc55ddff8a978c3e6f421f85d7`.
- Unchanged `harness/cases.toml`:
  `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`.

## Executable update and certificate

For each block recompute w_sk=1/sqrt(1+E_sk/delta^2). The schedule is
w_b -> one majorized b update -> fresh w_C -> coupled C solve -> z,u.
Weights are eliminated observation auxiliaries, not persistent graph state.

Multiply physical K/q terms and expected-variance curvature by w_sk/v_s in
the bit quadratic. Recompute its Gershgorin majorizer; retain the identical
clipped simultaneous formula, beta/rho, fixed-bit handling and parity updates.
In the coupled channel equations weight only the observation rank-one term,
observation RHS and EV diagonal. Do not weight the anchor or temporal prior.
Use checked sparse Cholesky, check its residual before mutation, reset the
complete stored C to C0 and write solved active coefficients.

Use the tangent half-quadratic surrogate
Q_w(E)=H_delta(E0)+w(E0)*(E-E0), plus unchanged priors and augmentation.
Require touching, majorization, surrogate descent and actual-objective descent
at frozen duals for each block at relative tolerance 1e-10. The bit step also
retains its nested Gershgorin majorization certificate. Channel KKT <=1e-10
certifies only the frozen-weight quadratic surrogate. Report
conditional_surrogate_exact and label the KKT scope accordingly; do not claim
an exact nonlinear conditional minimizer. Bit KKT remains diagnostic only.
No descent claim applies across ADMM dual updates.

Config may expose delta=Inf only for exact parent regression; the only finite
registered delta is 0.926. No strength/scale sweep is authorized. All objective
totals must use the robust data fit exactly once; quadratic physical and EV
components, if reported, are diagnostics and must not be added again.

## Protocol and gates

- Same authenticated p05/s30/Red1/H1/frame23, two fresh deterministic repeats;
  actual old-DARIA reference is one payload error, syndrome zero, CRC invalid.
  Retain waveform/acquisition/graph/seeds/source authentication and durable
  output before truth scoring. One Julia/BLAS/FFTW/OpenMP thread and the
  exclusive Route-3 lock; frozen Julia 1.12.6 environment.
- Exactly 50 updates, no early accepted-word stop; warmed solve <60 seconds,
  allocated bytes <6 GiB. Compatibility bit fields remain 1e-8/50 but do not
  add cyclic sweeps or a bit-stationarity gate.
- Before replay: independent scalar H/w derivative and tangent checks,
  multirow complex objective, weighted bit gradients/dense Hessian/majorizer,
  independent dense weighted coupled channel equations, unchanged unweighted
  priors, nested block certificates, twice-refreshed weights, exact Inf
  parent reduction, fixed bits/full padding, finite guards and deterministic
  repeated short solves. Independently audit all trace meanings.
- Anchor passes only with all numerical/source/input/resource gates, both
  repeats <=1 payload error and syndrome zero, and zero external decoder or
  fallback calls. Then run the unchanged five-case screen in cases.toml.
- Only after both pass, freeze and launch all 9024 H1 cases in SEARCH_PLAN.md.
  Score every returned payload. Require total errors <=857567, strict successes
  >=4070 and all192 cell gates 100*candidate_errors<=105*old_errors, with every
  old zero-error cell still zero. A screen pass is not a population claim.
- On any primary failure retain the artifacts and close this ID before another
  independently motivated change. No coefficient/iteration/tolerance sweep or
  silent restoration of old DARIA's remaining objective bundle.
