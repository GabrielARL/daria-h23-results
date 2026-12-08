# Route-3 minimal-search audit

Date: 2026-12-01

Scope: read-only mechanism and source audit. No receiver source, harness source,
campaign, or production run was changed by this audit.

## Measured blocker and corrected channel-scale diagnosis

The closed beta-only attempt improved the authenticated
`p05-snr30-red1-h1-f23` anchor from 56 payload errors / syndrome 1185 to
22 errors / syndrome 587, but did not form a parity-valid word. Its first
channel block reduced the weighted physical term from 1523.8446 to 349.7724
while increasing the unscaled anchor from 0 to 374.0106. At update 50 the
unscaled anchor was 472.0038, so `sum(abs2,C-C0)=118.0010`.

A read-only reconstruction of that exact authenticated problem gave

```text
v_s = [0.7409976517, 0.6506123646, 0.6145986064,
       0.5121893764, 0.4472042769]
4 v_s = [2.9639906067, 2.6024494586, 2.4583944254,
         2.0487575054, 1.7888171075]
```

For the current unscaled anchor, the row solve therefore sees an effective
ridge `lambda*v_s`, whereas the old variance-scaled anchor gives ridge
`lambda=4` after multiplying the row objective by `v_s`. The current ridge is
1.35x to 2.24x weaker, not orders of magnitude weaker. `sum(abs2,C0)=5100`,
so the beta endpoint's channel movement is 15.21 percent of the `C0`
Frobenius norm. The same endpoint would have a scaled-anchor term between
637 and 1055, but the exact value requires per-symbol channel movement, which
the retained beta trace did not store.

The structural degeneracy is still real: each received row supplies one
complex observation for up to three complex response coefficients. The anchor
and, when enabled, the expected-symbol-variance diagonal make the conditional
row fit unique. It is more precise to call the current row fit weakly
regularized relative to old DARIA than to call it mathematically free.

## Causal order

1. Finish the registered current-LS + beta + expected-variance candidate.
   Expected variance is the first term that directly charges a fractional
   soft symbol and adds a channel-normal-matrix diagonal proportional to that
   uncertainty. It addresses both the fractional-state observation and the
   compensating channel fit.
2. If that anchor fails, add only variance scaling to the existing anchor,
   retaining beta and expected variance and keeping smoothness, robust loss,
   and temporal coupling absent. This removes the unintended `lambda*v_s`
   dependence while preserving row separability and the current update
   architecture.
3. Add within-symbol frequency smoothness only if the normalized-anchor
   candidate still fails through row-local channel absorption or nonzero
   syndrome. It couples rows and is a larger implementation departure.
4. Add pseudo-Huber fitting only after evidence of a hard-word ranking or
   residual-outlier defect. It repaired a retained truth-versus-wrong ordering
   defect in old Route-3 evidence, but does not directly fix the presently
   observed fractional row-fit mechanism.
5. Add the pilot-derived temporal prior only after a cross-symbol or transfer
   diagnostic. Restoring robust, smooth, and temporal terms together is old
   DARIA restoration, not a minimal discovery.

If the expected-variance candidate passes the old-DARIA anchor, stop the
objective search and run the registered screen; no additional term is
justified merely because old DARIA contained it.

## Anti-circularity classification

- Current LS + beta + expected variance + unscaled full-array anchor is a
  distinct Route-3 objective ablation. It is not the retained old quadratic
  receiver, which also used a variance-scaled active-coefficient anchor and
  within-symbol frequency smoothness.
- The proposed normalized-anchor successor without smoothness is also distinct
  from `R3-PARITY-ADMM-RED-001`, although it shares that attempt's anchor
  scaling and expected-variance/beta terms.
- Persistent normalized-min-sum state would cross to Route 2 and must not be
  presented as a near-current DARIA form.
- A coefficient sweep, extra updates, early-stop change, or renamed solver is
  not a causal successor.

## Source and small-test audit

The expected-variance source implements the correct diagonal-plus-rank-one
conditional channel solve for

```text
|x^T c-y|^2/v + sum_j d_j |c_j|^2/v + lambda ||c-c0||^2,
d_j = expected_variance_weight * Var(x_j).
```

Its bit workspace adds the corresponding concave expected-variance term, and
the independent tests cover literal objective terms, finite-difference bit
gradient/curvature, unequal per-symbol variances, a dense channel-solve oracle,
pilot/fixed-symbol zero variance, block descent, KKT residuals, and reduction
to the frozen LS implementation when beta and expected variance are zero.

For a normalized-anchor successor, the frozen
`CAJODE.CoordinateADMM.Config(expected_variance_weight=1,
channel_anchor_weight=4, channel_smoothness_weight=0, beta=0.8, rho=3)` is an
independent small-fixture oracle. The current implementation anchors the full
stored array whereas the frozen core anchors active coefficients, but their
executable trajectories should agree when invalid padding is initialized and
kept exactly at `C0`; test that invariant explicitly.

The generic harness should retain either `terminal-channel.bin` or
`problem.variances` plus per-symbol `sum(abs2,C_s-C0_s)`. Otherwise an
expected-variance failure cannot be evaluated exactly under the next
normalized-anchor counterfactual without rerunning the receiver.
