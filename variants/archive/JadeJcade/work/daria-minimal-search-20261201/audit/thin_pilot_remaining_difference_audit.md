# Thin-pilot old/current difference and anti-circularity audit

Date: 2026-12-01  
Case: `p025-snr12-red1-h1-f42`  
Closed candidate: `R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001`  
Scope: read-only source/result audit and design of discriminating diagnostics;
no receiver change, receiver rerun, coefficient sweep, or successor selection.

## 1. Authenticated failure class

The candidate completed its one registered screen repeat with zero payload
errors and valid CRC, but thresholded syndrome weight eight. The authenticated
old-DARIA result on the same case has zero payload errors, valid CRC, and zero
syndrome after the same 50-update budget:

- current receipt: `.../screen5/cases/p025-snr12-red1-h1-f42/receipt.toml`
  lines 1--23;
- embedded old reference and matching physical hashes: the same file, lines
  36--57;
- independently retained old case row:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/`
  `r3-cajode-p0-slide-009-003-20261018/results/cajode-slide09-003/`
  `shards/p025-red1-h1/cases/p025-snr12-red1-h1-f42.toml`, lines 10--71.

The current trace is SHA-256
`524486c1bf706d571c93e009b66b38fa3570042472608f935bcde4aea1f0f415`.
It records all 50 updates as numerically complete. Its syndrome tail is
`26,24,17,15,8,8`; final integrality RMS is `0.009094931512872842`, primal RMS
is `0.004960733505832758`, and dual RMS is `0.052622975768016444`.
`first_accepted_iteration=nothing` and `acceptance_checks=0` because this
candidate intentionally did not early-stop. Old DARIA first satisfied its
strict acceptance rule only at update 50, so stopping policy cannot explain a
different pre-terminal trajectory. The current endpoint is fractional and its
hard vector is parity-infeasible; it is not a wrong codeword.

## 2. Exact scientific-objective differences

The retained old configuration fixes pseudo-Huber scale `0.926`, expected
variance one, variance-scaled anchor four, frequency-correction weight `0.2`,
`beta=0.8`, `rho=3`, and 50 updates
(`config/p0_slide_09.toml`, lines 25--36). The closed candidate has the same
robust scale, EV, scaled anchor, beta, rho, temporal coefficient and budget, but
sets frequency smoothness to zero and derives temporal precision with zero
noise subtraction (`robust_pilot_temporal_parity_admm.jl`, lines 470--577 and
1959--1968). Therefore the two objective-level differences are exactly the
following.

### 2.1 Historical frequency correction

For every historical `smooth_edges` carrier pair, and for each response slot
whose `neighbor_idx` is nonzero at both carriers, old DARIA adds

```text
F(C) = sum_s (0.2/v_s) sum_(left,right),slot
       |(C-C0)[slot,right,s]-(C-C0)[slot,left,s]|^2.
```

The exact objective loop is in frozen
`joint_cbz_coordinate_admm.jl`, lines 123--180, and its normal-equation entries
are at lines 572--603. This term couples adjacent received-carrier rows within
one symbol. It regularizes the *revision* `C-C0`, not raw `C`. Current frequency
weight is exactly zero (`robust_pilot_temporal_parity_admm.jl`, lines 564--577
and 1959--1960).

Frequency `0.2` is not a new mechanism: RED-001 already used it with the same
quadratic/EV/anchor/beta/rho objective, and old robust/temporal DARIA retained
it. A future isolated use would be a labelled retained-objective transfer or
repeat. Restoring it is not automatically justified by this one screen failure.

### 2.2 Historical replay-noise subtraction in temporal precision

The historical prior uses

```text
pilot_noise_s = N * exact_replay_noise_power / scale_s^2
noise_s       = pilot_noise_(s+1) + |a_s|^2 pilot_noise_s
p_s           = 1/max(raw_s-noise_s, max(v_s,v_(s+1))/4).
```

See frozen `joint_cbz_temporal_admm.jl`, lines 83--158. The candidate instead
passes a zero pilot-noise vector and uses

```text
p_s = 1/max(raw_s, max(v_s,v_(s+1))/4),
```

with no replay-noise argument or metadata use
(`robust_pilot_temporal_parity_admm.jl`, lines 479--525).

An authenticated read-only reconstruction of this exact case, followed by the
frozen historical `pilot_noise_variance` and `derive_prior` routines, produced:

```text
scales = [41.19845677786103, 42.653424503385935,
          44.23393754027719, 47.1472351995085,
          42.86373457444489]

pilot_noise = [0.06615844784989844, 0.06172191534027631,
               0.057389970797018255, 0.050516673473354326,
               0.06111772647731944]

current zero-subtraction precision =
    [5.120118442580201, 2.8460312324946155,
     4.303541748244652, 3.892095714740077]

historical oracle-corrected precision =
    [12.51646964889731, 3.9577752547379865,
     7.412554585173118, 6.446041214704495]
```

The exact replay noise power is `0.10965974908998315`; the input record and its
physical hashes are at `input.toml`, lines 1--31. The historical full vector's
minimum and maximum independently reproduce the retained old case row, lines
51--53. Pairwise old/current precision ratios are approximately
`2.4446,1.3906,1.7224,1.6562`. Both derivations apply the anchor floor, but it is
inactive for all four pairs in this case. Thus replay-noise subtraction is
materially active here; it is not hidden by the floor.

The exact injected noise is simulation-oracle provenance. It may be used only
to explain the old/current difference. It must never enter a successor receiver
or be described as a deployable pilot-only quantity. Any deployable correction
would first require an independently specified receiver-observable estimator,
not a value selected to reproduce this endpoint.

## 3. Remaining implementation differences are mechanics, not established causes

The old and current receivers use the same Route-3 state `C,b,z,u`, hard
channel-LLR initialization, exact parity-polytope projection, persistent scaled
duals, fresh pseudo-Huber weights before `b` and `C`, one simultaneous
Gershgorin-majorized bit proposal, coupled channel solve, then `z,u`. The old
operator and schedule are explicit in frozen `joint_cbz_temporal_receiver.jl`,
lines 1--37 and 217--283; the current schedule is at
`robust_pilot_temporal_parity_admm.jl`, lines 1669--1719.

There are three mechanical differences worth excluding, but none is evidence
for a new objective mechanism:

1. Current code constructs its bit `K,q`, majorizer and proposal in a new
   preallocated implementation, although formulas match the frozen receiver.
2. Old production uses SPEED-S1's cached sparse pattern and numeric
   refactorization; current code freshly assembles `FrozenTemporal.coupled_system`
   and factors it. SPEED-S1 states that only solve mechanics change
   (`joint_cbz_temporal_speed_s1.jl`, lines 1--11), and its audit compares matrix,
   RHS, indices and permutation at lines 571--603.
3. Current code resets the full stored array to `C0` before writing active
   coefficients, while the old solver leaves inactive padding untouched from
   its initial `C0`. Both give exactly zero padding revision, so the current
   full-array anchor adds no padding force or cost.

The current extra certificate checks all passed. The `bit_max_sweeps=50` input
field does not mean 50 cyclic bit sweeps: the registered operator performs one
majorized bit update per outer iteration. These facts make objective differences
the leading hypotheses, but only a same-objective comparison can rule out
implementation drift.

## 4. Minimal one-step same-objective operator-equivalence diagnostic

This is a diagnostic, not another receiver attempt.

1. Reconstruct the authenticated problem and hard channel-LLR initialization.
   Initialize two independent states through the same frozen Coordinate module,
   and require exact equality of `C,b,x,z,u`, fixed coordinates and parity-plan
   edge order.
2. Give the frozen old temporal receiver and the current candidate one common
   objective: pseudo-Huber `0.926`, EV one, anchor four, beta `0.8`, rho `3`,
   frequency zero, and the same zero-subtraction temporal prior. This is the
   current scientific objective; no oracle value is used.
3. Before mutation compare active observation energies and bit weights; then
   compare `K`, `q`, `Kx`, variance-concavity vector, `D`, `h`, signal gradient,
   unclipped proposals, clipping mask, and resulting `b,x`.
4. Recompute and compare channel weights at the common post-bit state. Compare
   coupled-system global indices, offsets, sparse pattern, numerical matrix,
   RHS, factor permutation, solution, residual, and resulting active `C`.
   Separately require inactive padding to equal `C0` in both states.
5. Apply the same consensus projection and compare `z,u`, primal/dual residuals,
   hard vector and syndrome. Compare each objective/surrogate term before and
   after every block.

Use exact equality for discrete layouts/masks and a preregistered relative
floating tolerance (at most `1e-10`, preferably `1e-12` for directly assembled
arrays). A pass excludes a gross one-step operator mismatch but does not prove
50-step bitwise trajectory equivalence. A failure must be localized before any
objective term is blamed. No parameter may be changed in response.

## 5. Legitimate next causal observations

The registered screen-endpoint diagnostic should discriminate, without choosing
a successor:

- **Current-objective pressure versus trajectory:** independently profile the
  current nonlinear robust channel for terminal relaxed, returned hard, and
  truth bit vectors from both registered starts. If the returned parity-
  infeasible hard vector remains cheaper, that is current-objective pressure;
  if truth is cheaper while the stored state remains elsewhere, that is only
  evidence of a relaxed alternating-trajectory limitation. Neither result
  licenses extra iterations.
- **Frequency direction:** at the stored relaxed state and one common frozen
  robust-weight vector, solve the control and historical-`0.2` systems once.
  Report the two-by-two table `J0(C_control)`, `J0(C_F)`, `JF(C_control)`,
  `JF(C_F)`, where `JF=J0+F`. The frequency solve must descend its own frozen
  `JF` surrogate; it need not decrease `J0`. Report channel movement and bit
  data-gradient directional effect only. Positive localized alignment is a
  case-specific mechanism observation, not permission to restore `F`.
- **Temporal-strength provenance:** compare the zero-subtraction and historical
  oracle precisions, energies and channel gradients at the same fixed channels.
  Localized oracle-gradient alignment can explain why old DARIA differs, but it
  cannot define a deployable successor and the channel must not be refit with
  oracle precision.
- **Operator drift:** run the one-step common-objective check above if the
  objective diagnostics do not explain the discrepancy or before attributing
  the gap to a missing term.

For the frequency term, iterate `smooth_edges` and include a response slot only
when both historical `neighbor_idx` entries are nonzero. With
`d_i=b_i^truth-b_i^terminal`, the proposed statistic

```text
A_i = -(g_i^F-g_i^0)d_i
```

has the correct sign: `A_i>0` means the frequency-induced channel change makes
the first-order data-objective derivative in the truth direction more
negative. It excludes the unchanged binary term and cannot include unavailable
parity/dual forces, so it cannot predict the next ADMM update.

## 6. Anti-circularity verdict

- Restoring frequency `0.2` and the historical exact-noise temporal precision
  together would reconstruct the distinguishing old-DARIA objective bundle. It
  is an old-DARIA reproduction/control, not a minimal new DARIA form.
- Frequency alone would be a retained-objective transfer/repeat and must retain
  the previously recorded RED-001 ranking limitation. It is not automatic after
  this failure.
- Exact replay-noise subtraction is oracle-only and inadmissible in a successor.
- Robust `delta=0.926` is already present in the closed candidate; changing it,
  adding iterations, or sweeping coefficients would reuse the failed case as a
  tuning target.
- All admissible work remains Route 3 because state is still `C,b,z,u`; no
  persistent directed check-to-variable/variable-to-check message state may be
  imported from Route 2.

The initial diagnostic card SHA-256 reviewed here was
`7543c584c81ad098b71b772e920910fe31107e37b1cd45634d115fa4ae6e18c8`.
The corrected card is
`98f2611d89b18393d8b044a5fde15f3e3564c8fc63199b9538d3b92e7521ef6c`.
It now distinguishes the previously rejected floored pilot-variance proxy from
the actual historical oracle derivation, requires a separate per-pair floor
flag, applies the exact valid-neighbor-slot guard, and requires the two-by-two
`Q0/QF` counterfactual table with the correct target-objective descent tests.
Its gradient sign, nonlinear-profile convergence criteria, frequency-edge
definition, truth boundary and anti-circularity exclusions are mathematically
consistent with the frozen sources. No remaining card-level blocker was found.
