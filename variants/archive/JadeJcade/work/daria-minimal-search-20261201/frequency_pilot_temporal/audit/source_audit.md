# Frequency pilot-temporal source audit

Date: 2026-12-01

## Scope and identities

- Candidate:
  `frequency_pilot_temporal_parity_admm.jl`
- Audited SHA-256:
  `8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314`
- Immediate parent SHA-256:
  `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`
- Experiment-card SHA-256:
  `b721856047f9e94f1dd03d5ab2838d0865c3c458c4d1a1f41983aa012e9fd331`

The complete source diff from the immediate parent is confined to the
registered correction-frequency mechanism, its configuration, and trace
metadata. No parity representation, bit operator, temporal-prior derivation,
robust-weight schedule, consensus operation, initialization, or stopping rule
changes in the diff.

## Frequency objective

`frequency_term` implements the historical term exactly:

```text
sum_s frequency_weight/v_s * sum_(left_slot,right_slot in smooth_edges)
    sum_(response slot valid at both endpoint carriers)
    |(C-C0)[slot,right,s]-(C-C0)[slot,left,s]|^2.
```

- `smooth_edges` indices are mapped through each local problem's `active`
  vector; arbitrary adjacent stored columns are not introduced.
- A response slot contributes only when both historical `neighbor_idx`
  entries are nonzero.
- The coefficient is divided by the symbol variance.
- The correction `C-C0`, not raw `C`, is smoothed.
- The term is independent of the pseudo-Huber observation weights.
- Configuration accepts only zero for parent regression or the registered
  historical weight `0.2`.

The objective includes the frequency value once. The finite-delta tangent
surrogate adds it once and unweighted. It is constant during the bit block, so
the majorized bit model and update are unchanged. The post-consensus objective
reconstruction likewise includes it once.

## Channel equations and padding

The candidate passes `frequency_weight` only as the frozen coordinate
assembly's `channel_smoothness_weight`. That retained assembly adds the
Hermitian edge Laplacian with coefficient `0.2/v_s` and right-hand-side terms

```text
rhs_left  -= (0.2/v_s) * (C0_right-C0_left)
rhs_right += (0.2/v_s) * (C0_right-C0_left),
```

which are the normal equations of the stated correction penalty. Observation
and expected-symbol-variance rows remain robust-weighted; anchor, frequency,
and temporal-prior rows remain unweighted. The coupled solve certifies its
normal-equation residual before mutating the state, then resets the complete
stored channel to `C0` before writing only active solved coefficients. Invalid
response slots and stored padding therefore retain the full-array anchor
minimizer.

With `frequency_weight=0`, the objective preserves the parent's arithmetic
branch, the rowwise/coupled channel dispatch is unchanged, and the added trace
fields do not alter the scientific state. Direct parent-regression and
independent dense-equation tests remain required before replay.

## Route and trace boundary

The candidate retains Route-3 state `C,b,z,u`, shared soft bits, exact
check-local parity-polytope projection, persistent scaled duals, one
Gershgorin-majorized bit update, two robust-weight refreshes per completed
outer update, and the same consensus update. The trace exposes the effective
frequency weight, correction target, unweighted status, and channel
smoothness configuration.

One nonblocking metadata corner remains: an unregistered fixture with
`frequency_weight=0.2` and `delta=Inf` receives the robust-frequency algorithm
label even though its observation fit is quadratic. The production protocol
pins `delta=0.926`, so this does not change receiver mechanics or any
registered claim.

## Verdict

Static source audit: **pass**, subject to the separately required independent
test receipt. The source is a faithful isolated historical
frequency-objective transfer/repeat; it is not a new route, a new likelihood,
or an exact old-DARIA reproduction.
