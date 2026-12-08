# Retained DARIA mechanisms and the next-candidate boundary

Date: 2026-12-01

Scope: read-only mechanism, evidence, and anti-circularity audit for the
minimal DARIA search. This note does not register a new attempt, change a
receiver or harness, or authorize a run. Source hashes below are the values
observed at audit time.

## Decision in one paragraph

The registered current-LS + beta + expected-symbol-variance candidate is the
smallest causal successor to finish. It directly charges the uncertainty of a
fractional QPSK symbol and adds a diagonal to the otherwise underdetermined
per-row channel fit. Do not register or launch another candidate until that
attempt is terminal. If it fails, the next minimal candidate should retain
beta and expected variance and change only the existing channel anchor from
the current unscaled form to a per-symbol variance-scaled form. That change is
warranted before frequency smoothness or temporal coupling, but the measured
variances show that the present anchor is only 1.35x--2.24x weaker than the old
one, not almost free. Restoring smoothness, pseudo-Huber fitting, and temporal
coupling together would reproduce old DARIA rather than discover a minimal
near-current form.

## Comparable mechanism fingerprints

| Mechanism | Route and retained state | Scientific objective difference | Channel block | Bit/parity block | Status and closest attempt |
|---|---|---|---|---|---|
| Current simplified LS | Route 3; full `C` of size `3 x 1024 x 5`, one shared `b_i`, one check-local `z_e` and persistent scaled dual `u_e` per Tanner edge | Weighted squared residual plus unscaled full-array `4||C-C0||_F^2` | Independent exact ridge solve for every received row | Exact cyclic bounded coordinate block, exact parity-polytope projection, scaled-dual update | Measured baseline; closest to every minimal successor |
| LS + beta | Same | Add only `0.8 sum b_i(1-b_i)` over unfixed bits | Same | Exact bounded nonconvex coordinate minimizer; same parity state | Terminal rejected; closest to the registered EV candidate |
| LS + beta + EV | Same | Add expected-symbol variance with weight 1; retain the unscaled full-array anchor | Exact diagonal-plus-rank-one row solve | Same schedule and persistent parity state | Registered and implementation-tested; performance not yet measured at this audit point |
| Reserved normalized-anchor successor | Same | EV + beta, but scale the existing anchor by `1/v_s`; no smoothness, robust fit, or temporal term | Still row-separable | Unchanged | Not registered; permitted only after an EV terminal failure |
| Old quadratic Route-3 objective (`RED-001`) | Same Route-3 `C,b,z,u` family | Quadratic physical fit + EV 1 + variance-scaled active-coefficient anchor 4 + correction smoothness 0.2 + beta 0.8 | Exact sparse conditional solve within each OFDM symbol | Exact cyclic scalar bit block and parity-polytope ADMM, `rho=3` | Terminal objective-ranking failure on its p075 case; closest historical objective to the reserved normalized-anchor candidate |
| Old robust-temporal DARIA | Same Route-3 parity state | Old quadratic terms, pseudo-Huber scale 0.926, and a pilot-derived adjacent-symbol channel prior | Coupled five-symbol sparse channel solve | Final retained receiver uses a Gershgorin-majorized bit block and exact parity projection | Retained high-performance reference; not a minimal successor |
| `FIX-FAST-FULLC-01` | Route 2; full `C` plus persistent directed normalized-min-sum messages; no `b,z,u` parity-polytope state | Robust-temporal channel model used only to refresh message likelihoods | Two coupled full-`C` solves | Three plus three persistent NMS sweeps, `alpha=0.8` | One-error anchor match, but wrong route for the requested near-current DARIA search |

The augmented consensus penalty belongs to the Route-3 solver. It is not an
additional received-signal model term. All Route-3 candidates above keep
fixed pilot bits fixed and use exact local parity-polytope projections.

## 1. Current simplified LS: measured reference

### Full fingerprint

- Attempt lineage: `R3-LS-PARITY-ADMM-RED-H1-REPEAT-001`.
- State: one full stored band array `C` (`3 x 1024 x 5`, including padding),
  one scalar `b_i` per coded bit, and persistent local parity replicas and
  scaled duals on Tanner edges.
- Objective:

  ```text
  J_LS(C,b) = sum_s ||C_s x_s(b)-y_s||^2_K / v_s
              + 4 ||C-C0||_F^2.
  ```

  There is no expected-symbol-variance term, binary-attraction term,
  frequency smoothness, robust fit, or cross-symbol prior.
- Operators: exact cyclic bounded bit-coordinate block; exact independent
  per-row ridge channel block; exact local parity-polytope projection and
  scaled-dual update.
- Schedule and protocol: `b -> C -> (z,u)`, `rho=3`, hard
  conditional-channel-LLR initialization, `C=C0`, zero parity duals, 50
  complete updates, no accepted-word early stop, and no BP, NMS, list,
  oracle, CRC rescue, or external decoder.
- Source:
  `usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/campaign/frozen/rebecca/runtime/experiments/ls_parity_admm_red_h1_curve_001/least_squares_parity_admm.jl`
- Source SHA-256:
  `05aa8b5dd44428f3a101f76555de65eec52f38911519b1057fee6c47db5fe4f7`.

### Measured evidence

Across the 1,823 authenticated traces presently available in the transferred
population:

- no trace recorded a syndrome-zero intermediate (`acceptance_checks=0`);
- terminal syndrome weight had minimum/median/maximum
  `558 / 2524 / 3121`;
- median final primal consensus RMS was `0.0034937`;
- median integrality RMS moved from `0.151444` at update 1 to `0.226455` at
  update 50;
- integrality RMS worsened from update 1 to update 50 in `1823/1823` traces;
- median terminal maximum distance from a binary endpoint was about
  `0.499933`.

Thus the parity copies and shared bits can reach close consensus at a
fractional state. More updates, a different early-stop rule, or an adjacent
`rho`/anchor sweep is not the causal first repair.

On the authenticated `p05-snr30-red1-h1-f23` anchor, the current receiver
returned 56 payload errors, syndrome weight 1185, and final integrality RMS
`0.20286037914096364`. The retained old-DARIA row for the identical physical
case returned one payload error, syndrome zero, valid fixed bits, and an
invalid CRC.

Transferred preflight evidence is under
`usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/campaign/preflight/p05/`.

## 2. Beta-only ablation: useful diagnostic, closed candidate

### Full fingerprint and closest attempt

`R3-LS-BETA-PARITY-ADMM-RED-H1-001` is byte-for-mechanism identical to the
current simplified LS receiver except for

```text
+ 0.8 sum_{i not fixed} b_i(1-b_i).
```

It retains the unscaled full-array anchor, independent row channel solve,
initialization, `rho=3`, 50 updates, cyclic coordinate schedule, persistent
parity state, and output rule. The coordinate update uses the exact bounded
minimum of the resulting nonconvex scalar quadratic. Its closest attempt is
the current simplified LS baseline on the same authenticated anchor.

- Source: `work/r3-ls-beta-parity-admm-red-h1-001/least_squares_beta_parity_admm.jl`
- Source SHA-256:
  `1acfe500bff3b96871577eeb0f07f0aead79b55254eb57a57e08e288828966b8`
- Registration: `work/r3-ls-beta-parity-admm-red-h1-001/EXPERIMENT_CARD.md`
- Terminal record: `work/r3-ls-beta-parity-admm-red-h1-001/TERMINAL_RESULT.md`
- Receipt:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-beta-parity-admm-red-h1-001/anchor-p05-s30-red1-h1-f23/receipt.toml`
- Receipt SHA-256:
  `3c3074fbfaac12383c5f2635f5992bbd7fd0590d5050ec85f542e904d7352669`

### Terminal numerical result

Both deterministic repeats returned:

- 22 payload errors;
- syndrome weight 587;
- final integrality RMS `0.13292475255080158`;
- final maximum distance to binary `0.4995867151591469`;
- valid fixed coordinates and invalid CRC.

The warmed solve took `1.681901462 s` and allocated `22,853,816` bytes. This
is a real improvement over 56 errors / syndrome 1185, but it failed the
registered at-most-one-error and zero-syndrome gate. The candidate is closed;
there is no beta sweep.

The retained scientific trace also exposes the channel-compensation
mechanism:

| Point | Weighted physical term | Unscaled anchor term |
|---|---:|---:|
| Update 1, before `C` | 1523.84459338602 | 0 |
| Update 1, after `C` | 349.7724072282837 | 374.0105826159212 |
| Update 50 endpoint | 470.5856226749076 | 472.0037924563633 |

The first channel block therefore buys `1174.0722` units of physical fit
while paying `374.0106` units of anchor cost. At the endpoint,
`sum(abs2,C-C0)=118.0010` because the anchor coefficient is four.

## 3. Registered EV ablation: finish before proposing another candidate

### Full fingerprint and closest attempt

`R3-LS-BETA-EV-PARITY-ADMM-RED-H1-001` retains the beta-only state, schedule,
unscaled full-array anchor, coefficients (`lambda=4`, `beta=0.8`, `rho=3`),
protocol, and exact parity layer. Its only causal change from the rejected
beta-only attempt is the historical weight-one expected-symbol-variance term:

```text
sum_{s,k,r} |C[r,k,s]|^2 Var(x_neighbor(b)) / v_s,
Var(x)=1-|x|^2 for an unfixed QPSK data symbol,
Var(x)=0 for a fixed symbol.
```

This term addresses the observed defect more directly than a blanket anchor
increase: a fractional soft symbol is no longer scored only at its mean, and
the conditional channel normal matrix receives the corresponding uncertainty
diagonal. The exact per-row channel solve becomes diagonal plus rank one; the
Route-3 identity and row separability are unchanged.

- Registration: `work/daria-minimal-search-20261201/SEARCH_PLAN.md`
- Source: `work/daria-minimal-search-20261201/ev/least_squares_beta_ev_parity_admm.jl`
- Audit-time source SHA-256:
  `6ffaa56c30f98bbb6f4ca45473933f7cc259175c12aa0a92d3daf076b02f54b2`
- Validation: `work/daria-minimal-search-20261201/ev/VALIDATION.md`
- Focused implementation result: `52/52` tests passed, including literal
  objective terms, finite-difference bit derivatives and curvature, unequal
  variances, an independently constructed dense row-solve oracle, pilot zero
  variance, block descent, KKT residuals, and exact reduction to the frozen LS
  source when EV and beta are zero.

These checks establish implementation consistency, not receiver performance.
The registered two-repeat anchor is still the first performance measurement:
at most one payload error and zero syndrome in each repeat, with 50 updates.
No next candidate should be registered until this one is terminal. If it
passes, stop the objective search and proceed to its preregistered transfer
screen rather than adding historical terms.

## 4. Reserved one-factor successor after an EV failure

The smallest next causal change would be to keep the EV candidate unchanged
and replace only

```text
4 sum_s ||C_s-C0_s||_F^2
```

with

```text
4 sum_s ||C_s-C0_s||_F^2 / v_s.
```

The current full-array convention should be retained. Invalid padding must be
initialized and remain exactly at `C0`; under that invariant, the numerical
trajectory agrees with an active-coefficient implementation. Frequency
smoothness, robust fitting, and temporal coupling remain exactly zero.

This candidate has no attempt ID, source, or result. It must not be described
as tested or as the next launch while the EV candidate is nonterminal.

### Exact scale diagnostic on the authenticated anchor

A read-only reconstruction, without solving a receiver, gave

```text
v_s   = [0.7409976516741481,
         0.6506123646454970,
         0.6145986063610313,
         0.5121893763565335,
         0.4472042768842989]

4 v_s = [2.9639906066965924,
         2.6024494585819880,
         2.4583944254441250,
         2.0487575054261340,
         1.7888171075371957]
```

After multiplying a current row objective by `v_s`, its effective anchor
ridge is `4 v_s`; the old variance-scaled anchor gives four for every symbol.
The current ridge is therefore 1.35x--2.24x weaker than the old ridge. This
supports a normalized-anchor ablation if EV fails, but disproves the stronger
description that the current anchor is nearly free.

For scale, `sum(abs2,C0)=5100`. The beta endpoint movement
`sum(abs2,C-C0)=118.0010` is a 15.21% relative Frobenius displacement. If the
same endpoint were evaluated with the scaled anchor, that term would lie
between about 637 and 1055; the exact value cannot be reconstructed from the
retained trace because per-symbol movement was not stored.

The frozen quadratic core can be a small-fixture oracle for this reserved
successor with

```text
expected_variance_weight=1,
channel_anchor_weight=4,
channel_smoothness_weight=0,
beta=0.8,
rho=3.
```

The oracle comparison must additionally assert that every invalid padding
coefficient stays exactly at `C0`.

## 5. Old quadratic Route-3 objective: close precedent, not an identical attempt

### Full fingerprint

- Attempt: `R3-PARITY-ADMM-RED-001`.
- State and constraints: full banded `C`, shared `b_i`, exact local
  parity-polytope replicas, and persistent scaled duals; no BP or NMS.
- Coefficients: expected-symbol variance 1, channel anchor 4, frequency
  smoothness 0.2 on the correction `C-C0`, beta 0.8, and `rho=3`.
- Normalization: physical fit, expected variance, anchor, and smoothness are
  all scaled by `1/v_s`; beta remains on its registered per-bit scale.
- Blocks: exact cyclic scalar `b` updates, exact sparse conditional channel
  solve, exact local parity projection, and scaled-dual update.
- Source:
  `usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/campaign/frozen/daria/runtime/src/current_routemap/joint_cbz_coordinate_admm.jl`
- Source SHA-256:
  `23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84`
- Canonical ledger:
  `/home/gabiel/.codex/skills/jadejcade-route2-milestone/references/attempt-ledger.md`, section `R3-PARITY-ADMM-RED-001`.

### Terminal numerical evidence and boundary

On its Red-1/hydrophone-1/frame-1/p075/18-dB objective-ranking case, each
parity-valid word received its own exact conditional channel fit:

| Term | Transmitted word | Retained wrong word |
|---|---:|---:|
| Total | 2352.3072162897183 | 2351.3233831407170 |
| Physical | 1386.2836333494843 | 1385.5797864315643 |
| Anchor | 902.3030925997590 | 902.2164003017194 |
| Smoothness | 63.72049034047287 | 63.527196407431056 |

`wrong_minus_truth_loss = -0.9838331490013843`; the wrong parity-valid word
ranked below truth, so the attempt stopped before any receiver anchor. This is
an objective-level identifiability failure on that one case, not a solver
failure.

The reserved normalized-anchor successor is not a duplicate of RED-001:
it omits frequency smoothness, retains the current full-array convention, and
is tested on a different authenticated anchor after a separately measured EV
ablation. RED-001 nevertheless warns that EV + beta + scaled anchor need not
globally discriminate the transmitted word once each word can refit `C`.
Therefore a normalized-anchor anchor pass would still require the registered
cross-capture screen and complete campaign; it cannot inherit old-DARIA
performance by analogy.

## 6. Robust and temporal old DARIA: retained fallback mechanisms

### Robust objective fingerprint

`R3-PARITY-ADMM-ROBUST-001` changes only RED-001's observation fit to

```text
2 delta^2 (sqrt(1 + E_k/delta^2) - 1),  delta=0.926,
```

where `E_k` is standardized expected residual energy. It retains EV 1,
variance-scaled anchor 4, smoothness 0.2, beta 0.8, `rho=3`, the same state,
and the parity layer. Its half-quadratic operator recomputes one weight per
observation before the exact weighted bit and channel blocks. At
`delta=Inf`, it reduces exactly to RED-001.

- Source:
  `usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/campaign/frozen/daria/runtime/src/current_routemap/joint_cbz_robust_admm.jl`
- SHA-256:
  `14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0`

It reversed the retained Red-1 ranking from `-0.984` to `+3.095` in truth's
favor, but its receiver stopped at update 32 when the bit block missed its
registered projected-KKT tolerance. The returned state then had 1 payload
error but nonzero syndrome. On the objective-blind Red-2 transfer, one of
1,850 profiled competitors still won by `-0.08209174678859199`. Robust fitting
therefore has evidence for a residual/outlier ranking defect, not for the
current fractional-row-fit defect. It should be restored only after such a
diagnostic, not as the next generic term.

### Temporal objective and receiver fingerprint

The temporal objective retains the robust terms and adds, for each adjacent
symbol pair,

```text
p_s sum |C[slot,k,s+1] - a_s C[slot,k,s]|^2,
```

with complex gain `a_s` derived from shared pilots. A subsequent source audit
confirmed that `p_s` also subtracts the exact injected replay-noise power,
converted to pilot-estimate variance; the historical prior is therefore not
strictly pilot-only. See `majorized_operator_and_post50_diagnostic.md` for
the exact runner provenance and zero-noise-subtraction counterfactual. This
oracle parameter must not silently enter a new deployment-oriented candidate.
The prior couples all five OFDM-symbol channel blocks. The
final retained receiver replaces the failed cyclic robust bit block with a
Gershgorin-majorized closed-form bit update, then performs the coupled channel
solve and the same exact parity-polytope consensus update. Its state remains
Route 3 `C,b,z,u`; CRC is an exit check, not an objective term.

- Objective source:
  `usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/campaign/frozen/daria/runtime/src/current_routemap/joint_cbz_temporal_admm.jl`
- Objective SHA-256:
  `10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8`
- Receiver source:
  `usb_transfer/R3-LS-PARITY-ADMM-RED-H1-REPEAT-001/campaign/frozen/daria/runtime/src/current_routemap/joint_cbz_temporal_receiver.jl`
- Receiver SHA-256:
  `47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c`

On the seen Red-2 diagnostic it reversed the robust competitor gap from
`-0.0821` to `+0.4998893`. The receiver reached the transmitted Red-2 word in
47 certified updates, and the later fixed registered replay evaluation
decoded `48/48` cases exactly. Those are bounded retained results, not a BER
population guarantee. They show why old DARIA is a legitimate performance
reference, but also why adding temporal coupling now is a materially larger
mechanism change than normalizing the existing anchor.

Restoring pseudo-Huber fitting, frequency smoothness, and temporal coupling
together should be labeled an old-DARIA reproduction/control, not a new
minimal DARIA form.

## 7. Route-2 exclusion: do not import the fast receiver's success

`FIX-FAST-FULLC-01` has a full `3 x 1024 x 5` channel and the robust-temporal
channel block, but its decoding state is persistent directed normalized-min-
sum messages. It has no shared `b`, parity-polytope replicas `z`, or scaled
duals `u`. Its schedule is two channel refreshes around three plus three NMS
sweeps. On the authenticated p05 anchor it returned one payload error and
syndrome zero, matching the historical DARIA row, but its CRC was invalid.

That is useful evidence that the full robust-temporal channel model can repair
the fast receiver, not evidence that the current Route-3 parity-polytope
implementation has been repaired. Importing persistent NMS state would cross
from Route 3 to Route 2 and would violate the user's requirement to remain
near the current implementation.

The canonical ledger section is `FIX-FAST-FULLC-01`; its frozen receiver
source SHA-256 is
`037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990`.

## 8. Required causal and performance gates

1. **Finish EV first.** Preserve the registered ID, exact source hash,
   two-repeat authenticated anchor, 50-update budget, and failure artifacts.
   Do not add anchor scaling while this candidate is live.
2. **Stop on an EV pass.** Run the preregistered screen; do not add old terms
   merely because they existed historically.
3. **If EV fails, change anchor normalization only.** Keep EV 1, beta 0.8,
   unmodified Route-3 state and schedule, and smooth/robust/temporal weights
   at zero. Give it a new ID only after the EV terminal record exists.
4. **Require source-level equivalence tests.** Compare the normalized-anchor
   small fixture to the frozen quadratic core with smoothness zero, and assert
   that invalid padding remains at `C0`.
5. **Retain exact diagnostics.** Store `problem.variances` and either the
   terminal channel or per-symbol `sum(abs2,C_s-C0_s)`. Otherwise an anchor
   normalization counterfactual cannot be evaluated exactly from the trace.
6. **Add frequency smoothness only on evidence.** The evidence must show
   continued row-local channel absorption or a failure attributable to
   uncoupled neighboring coefficients after the normalized-anchor attempt.
7. **Add pseudo-Huber only on evidence.** Require a parity-valid wrong-word
   ranking or residual-outlier diagnostic. Do not introduce a new arbitrary
   robust `phi` or tune the old scale as a generic search.
8. **Add temporal coupling only on evidence.** Require a cross-symbol or
   cross-capture failure that a pilot-derived adjacent-symbol prior directly
   addresses.
9. **Keep the Route boundary.** No persistent NMS/BP messages or Route-2
   likelihood rebasing in a candidate claimed to be near-current DARIA.
10. **Keep the scientific performance gate.** Anchor: at most one payload
    error and syndrome zero in each deterministic repeat. A screen pass is
    only authorization for the complete campaign. The final comparison must
    use all 9,024 authenticated cases, without CRC selection: aggregate
    payload errors no greater than old DARIA, strict packet successes no
    fewer, every nonzero old cell within 5%, and every old zero-error cell
    still zero.

This ladder records the original causal sequence, not current execution
status. The later EV and normalized-anchor trials both failed their finite
cyclic-bit stationarity gate. The separately registered majorized operator
completed all 50 certified updates but returned seven payload errors and
syndrome 188, so it also failed. Their immutable terminal records are in
`../ev`, `../scaled_anchor`, and `../majorized`; the endpoint diagnostics in
`../diagnostics` now guide the next separately registered change. No candidate
has yet passed, and no full campaign has been launched by this search.
