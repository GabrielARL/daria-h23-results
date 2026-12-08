# Conditional temporal-only implementation design audit

Date: 2026-12-01

Status: design review only. The authenticated endpoint diagnostic subsequently
selected this as the strongest single causal direction; candidate registration
is owned separately. This note neither registers nor implements a candidate.

## Proposed scientific delta

Keep the current four scientific terms and current majorized parity-polytope
operator unchanged. Add only

```text
T(C) = sum_s p_s sum_(slot,k shared and valid)
       |C[slot,k,s+1] - a_s C[slot,k,s]|^2,

a_s = sum_p conj(C0[diag,p,s]) C0[diag,p,s+1]
      / sum_p |C0[diag,p,s]|^2,

p_s = 1 / max(raw_s, max(v_s,v_(s+1))/lambda).
```

The precision multiplier is exactly one. `raw_s` is the mean squared pilot
regression residual. No injected replay-noise power, robust likelihood, or
frequency correction appears. The prior is derived once from `C0`, the
problem variances, and `lambda`; it does not depend on bits, truth, or the
received payload.

The frozen scaffold exposes `CAJODE.TemporalObjective` and
`CAJODE.CoordinateADMM` from the same type universe (`CAJODE.jl` lines 12--24).
The candidate must assert
`CAJODE.TemporalObjective.JC === Coordinate` and
`CAJODE.TemporalObjective.Core === Core` before reusing any frozen helper.

The proposed prior is exactly the frozen `derive_prior` at
`pilot_noise=zeros(S)`: the historical routine computes gain and raw residual
at lines 126--145 of `joint_cbz_temporal_admm.jl`, so zero subtraction gives
`max(raw,floor)`. Calling it with an explicit zero vector is acceptable only if
the resulting trace records this rule and asserts every recorded pilot-noise
entry is zero. No `noise_power` argument should enter the candidate API.

## Exact normal equations

At unit observation weights, pseudo-Huber `delta=Inf`, frequency smoothness
zero, expected-variance weight one, and active anchor `lambda/v_s`, the frozen
`TemporalObjective.coupled_system` (lines 220--279) assembles the exact active
normal equations for the proposed objective. The temporal contribution per
coupled coefficient is

```text
[ p|a|^2   -p conj(a) ]
[ -p a      p         ].
```

The frozen assembly is therefore a valid numerical oracle. The current
full-array anchor differs only on inactive padding. The proposed channel update
must first set the complete stored array to `C0`, write solutions only to valid
active coefficients, and verify padding remains bitwise equal to `C0`. Under
that invariant, the active-only frozen normal equations and the literal
full-array current objective are identical.

## Global frozen solve versus carrier-block solve

### Reuse the frozen global system

This is the smallest textual implementation:

1. construct the frozen coordinate config with EV one, anchor `lambda`,
   smoothness zero, beta and rho unchanged;
2. wrap it in `RobustConfig(delta=Inf)` and a `TemporalConfig` containing the
   no-noise prior;
3. pass an all-ones observation-weight vector to `coupled_system`;
4. solve its Hermitian positive-definite system and write active entries after
   resetting the full array to `C0`.

Advantages are direct reuse of a retained, tested equation assembly and its
symbol-block KKT convention. The retained global solver has already run within
the applicable 60-second/6-GiB envelope even with frequency coupling. Without
frequency coupling its factorization graph decomposes into the same small
carrier components described below, so global matrix dimension alone is not
evidence of unsafe memory or runtime. The remaining risks are semantic:
padding handling is implicit and the API is expressed through robust
configuration types. Calling the historical `step!` or receiver is not
acceptable because that would also import its robust weighting, frequency
term, schedule, and trace semantics. Even the historical `channel_update!`
should be wrapped rather than called blindly, because it does not reset
inactive padding or evaluate the current full-array objective.

### Exact carrier-block solve

With frequency smoothness exactly zero, no normal-equation entry connects two
different received carriers. The data/EV/anchor block couples response slots
within one carrier and one symbol; the temporal term couples the same slot and
carrier across adjacent symbols. A permutation of the global system is thus a
direct sum of one block per received carrier, each with at most
`number_of_symbols * response_count = 5*3 = 15` complex variables.

For each carrier, assemble a small dense Hermitian block in this order:

- per-symbol data outer product, expected-variance diagonal, anchor diagonal,
  and anchor right-hand side, all scaled by `1/v_s`;
- the four temporal matrix entries above for every valid adjacent-symbol
  coefficient pair;
- no frequency entries and no robust row weights.

Solve each block by checked dense Cholesky. Accumulate the normal residual and
right-hand-side norms back into per-symbol buckets so the maximum relative KKT
certificate has the same meaning as the frozen global solve. Reset all of `C`
to `C0` before writing block solutions.

This is more new assembly and numerical code, so it is not the smallest safe
first delta. It should be retained as a later equivalence-preserving
optimization only if measured runtime or memory requires it. Such an
optimization would need fresh source identity and repeat validation; it must
not be substituted between the anchor and campaign under one frozen attempt.

## Recommended integration boundary

For the separately registered temporal-only candidate, derive a new source
from the current majorized module and change only these parts:

1. Bind and identity-check the scaffold's frozen `TemporalObjective`.
2. Extend the candidate configuration with an explicit
   `temporal_precision_multiplier=1.0` field and reject every other value. This
   makes the fixed coefficient visible to the harness without creating a tune
   axis.
3. Derive and cache the no-noise prior once per problem/configuration. Record
   gain, raw innovation, floor, floor-active flag, and precision in the trace.
4. Add `temporal` to the scientific and frozen-dual augmented objective. Do not
   add it to the bit curvature: it is constant at frozen `C`.
5. Replace only the exact rowwise channel update with a thin wrapper around
   the frozen global `coupled_system` and checked sparse Cholesky. Preserve the
   current full-array padding reset, KKT threshold, and channel-objective
   nonincrease certificate.
6. Leave the current majorizer construction, simultaneous bit update,
   parity-polytope projection, dual update, initialization, 50-update schedule,
   tolerances, and stopping/reporting policy unchanged.

Do not reuse the old temporal receiver `step!`, IRLS weights, robust surrogate,
frequency-smooth channel assembly, injected-noise correction, or speed-cache
receiver. The result remains Route 3 and is an isolated retained-prior transfer.

## Exact wrapper field and API checklist

The implementation card should freeze these calls and assertions before code
execution. Names below refer to the current candidate and the scaffold's
`CAJODE.TemporalObjective`.

### Module and configuration identity

- Bind `TemporalObjective = Main.CAJODE.TemporalObjective` and
  `RobustObjective = TemporalObjective.JR`; assert
  `TemporalObjective.JC === Coordinate`, `RobustObjective.JC === Coordinate`,
  and `TemporalObjective.Core === Core`.
- Retain current `Config.lambda`, `beta`, `expected_variance_weight`, and `rho`.
  Add `temporal_precision_multiplier=1.0`, require it to be finite and exactly
  one, and expose it in the terminal trace so the existing adapter's effective
  configuration audit covers it.
- Construct a separate channel-only frozen config:

  ```text
  Coordinate.Config(
      expected_variance_weight = config.expected_variance_weight,
      channel_anchor_weight = config.lambda,
      channel_smoothness_weight = 0.0,
      beta = config.beta,
      rho = config.rho)
  RobustObjective.RobustConfig(coordinate_config, Inf)
  TemporalObjective.TemporalConfig(robust_config, prior)
  ```

  Assert `delta == Inf`, smoothness is exactly zero, and every observation
  weight is exactly one before assembly. Keep the current `_coordinate_config`
  used by the bit/consensus blocks separate; its anchor placeholder does not
  define the channel solve.

### Prior and workspace

- Extend the solve-local workspace with an all-ones vector of length
  `RobustObjective.rows_count(problem)` and a cached temporal runtime containing
  prior, derivation records, frozen channel config, and a snapshot of every
  scientific coefficient used to build it.
- Build that runtime once through
  `TemporalObjective.derive_prior(problem; anchor_weight=config.lambda,
  pilot_noise=zeros(length(problem.locals)))`. Assert all returned
  `pilot_noise_this`, `pilot_noise_next`, and `noise` fields are exactly zero,
  and construct the final precision as the derived precision multiplied by the
  fixed multiplier one.
- Reject reuse of a workspace from another problem or with a changed config.
  Do not accept `noise_power` in `prepare_workspace`, `step!`, `solve`, or the
  prior helper.

### Objective hooks

- In current `_objective_validated` (currently lines 302--364), call
  `TemporalObjective.temporal_term(problem, state.C, prior)` and add its
  `.value` once to `loss` and `terms.temporal`. Preserve the full-array anchor
  loop exactly.
- The current majorized bit block calls `_objective_validated` before and after
  its unchanged bit update (currently lines 830--875). Because `C` is frozen,
  the temporal value must be exactly identical on both sides and requires no
  change to gradient, majorizer, or surrogate change.
- Update `_with_current_consensus` (currently lines 1069--1075) to include
  `terms.temporal`; otherwise the reported post-consensus objective would drop
  the new term even though consensus leaves `C` unchanged.

### Coupled channel wrapper

- Call
  `TemporalObjective.coupled_system(problem, state, unit_weights;
  config=temporal_config)` (frozen lines 230--279), form
  `Hermitian(system.normal)`, and use checked sparse Cholesky.
- Compute the residual before mutating `state.C` and use
  `TemporalObjective.block_residuals` (frozen lines 326--343) for the same
  per-symbol and whole-system KKT convention. Refuse a failed factorization,
  nonfinite solution, or KKT miss.
- After a successful solve, `copyto!(state.C, problem.C0)` and then write only
  `system.global_indices`. This makes every inactive/padding entry exactly
  `C0`; report `full_array_anchor=true` and verify the invariant in tests.
- In current `_step_validated!` (lines 1141--1213), retain the order and use the
  new objective both for `before_C` and `after_C`. The existing channel
  nonincrease and stationarity gates remain mandatory.

### Trace fields

- Replace `channel_solver=:rowwise_closed_form_ridge` with a specific coupled
  sparse-solve label and retain `conditional_channel_minimization=true`.
- Record the fixed precision rule, multiplier, gains, raw values, floors,
  floor-active flags, precisions, coupled-entry count, unit-weight assertion,
  `robust_fit=false`, `pseudo_huber_delta=Inf` as a reduction marker only,
  `channel_smoothness_weight=0.0`, and
  `exact_replay_noise_power_used_by_objective=false`.
- Keep current bit-operator, parity-state, schedule, acceptance, and decoder
  audit fields unchanged. Do not advertise the internal `RobustConfig` wrapper
  as a robust likelihood.

## Required tests before an anchor

### Prior and information boundary

- Hand-check gain, raw residual, floor, and precision on a synthetic problem.
- Compare the proposed prior with frozen `derive_prior` supplied an explicit
  zero vector; require equal gains and precisions.
- Demonstrate both raw-active and floor-active cases.
- Reject nonunit precision multiplier and nonfinite values.
- Assert the solver has no exact replay-noise input and the trace states
  `exact_replay_noise_power_used_by_objective=false`.

### Objective and padding

- Compare the temporal term with frozen `temporal_term` coefficient by
  coefficient and by adjacent-symbol pair.
- At zero precision, reproduce the current four-term objective, bit update,
  channel update, and complete one-step trace.
- Perturb inactive padding deliberately: verify the literal full-array anchor
  sees the perturbation, and the channel update restores padding exactly to
  `C0`.
- Verify the temporal term never includes an invalid or inactive coefficient.

### Channel solver

- On generated edge cases, assemble an independent dense normal matrix and
  right-hand side directly from the mathematical data/EV/anchor/temporal
  formulas. Compare its solution, objective and residual with the frozen
  `coupled_system(weights=ones, delta=Inf, smoothness=0)` wrapper. This dense
  construction must not call the frozen assembler.
- On one authenticated reconstructed problem, compare the wrapper's system and
  solution with independently assembled per-carrier dense subblocks after a
  common permutation. This is a test oracle only; it is not the production
  update.
- Compare objective, temporal pair terms, maximum per-symbol relative KKT, and
  whole-system residual. Use the registered `1e-10` KKT gate; do not require
  bitwise equality across different factorization orders.
- Check direct finite-difference/Wirtinger gradients of data, EV, anchor, and
  temporal contributions.
- Exercise edge carriers, missing response slots, a symbol with no solved row,
  nonfinite input, non-positive-definite/factorization failure, and a failed KKT
  certificate.
- Require exact channel-objective nonincrease at frozen bits and no mutation of
  bits, replicas, or duals.

### Unchanged bit and schedule

- From identical `C,b,z,u`, require the new and current candidates to produce
  the same bit majorizer, gradient, curvature, clipped coordinates, and updated
  bits. Since `T` is channel-only, its before/after value across the bit block
  must be identical.
- Require all existing current-candidate tests to pass unchanged.
- Verify the update order remains majorized bit, exact coupled channel,
  parity projection, dual update; no IRLS or decoder call occurs.
- Run deterministic repeated small solves and require identical terminal word,
  posterior, channel, and trace fields.

### Provenance

- Freeze hashes for the candidate and the scaffold's `CAJODE.jl`, temporal,
  robust, and coordinate sources because the frozen coupled system is the
  numerical oracle and the prior helpers are runtime dependencies.
- Record that the historical exact-noise rule is not used and that the
  diagnostic selected this one factor before source registration.

## Recommendation

The supportive endpoint diagnostic now permits the first isolated candidate;
use the smallest tested global sparse wrapper. Validate it against an
independently assembled dense/per-carrier reference, reset and verify full-array
padding explicitly, and leave the current bit operator unchanged. Implement a
carrier-block production solver only later if measured resource evidence makes
it necessary. This design conclusion does not itself authorize execution.
