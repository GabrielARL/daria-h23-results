# DARIA objective-simplification comparison

Registered on 2026-12-01 before any simplification run. Gabriel asked for a
few simpler DARIA objectives and accepts up to five percent more bit errors in
the decoded payload. The comparison therefore asks one narrow question: which
is the simplest registered objective whose aggregate number of bit errors
remains within that tolerance?

These are user-requested ablations of the frozen Route-3 receiver, not new
receiver methods or names. The suite cannot start until the active 9,024-case
baseline has a terminal authenticated aggregation and releases
`/tmp/jadejcade-r3-exclusive.lock`.

## Fixed implementation and comparison basis

- Candidate source SHA-256:
  `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
- The optimized state remains the banded complex channel `C`, one scalar per
  coded bit `b`, check-local parity-polytope replicas `z`, and scaled dual
  variables. Fixed pilot bits are imposed directly.
- Every variant keeps the same parity-polytope projections, consensus
  constraint, and ADMM updates. `rho=3` is the ADMM augmentation coefficient;
  it is not counted as a term in the non-augmented scientific objective.
- `lambda=4`, 50 outer updates, tolerances, schedule, Julia version, and all
  thread limits remain fixed. There is no BP, min-sum, external decoder, list,
  oracle, CRC rescue, or fallback.
- Cases are paired by pilot ratio, recording, hydrophone, SNR, frame, graph,
  payload seed, and the random seed used for the noise realization. The
  payload, transmitted-waveform, replay, noise, received-sample, and
  corrected-sample hashes must agree before errors are compared.
- The current baseline has `beta=0.8`, `expected_variance_weight=1`,
  `temporal_weight=1`, `delta=0.926`, `frequency_weight=0.2`, and
  `noise_subtraction=1`.

When `delta` is omitted, the pinned source uses its existing default
`delta=Inf`, which gives an ordinary least-squares fit to the received samples.
The frozen wrappers accept only finite explicit configuration values, so quadratic
variants deliberately omit the `delta` key rather than supplying `Inf` on the
command line. The source hash pins that default.

## Registered variants and fixed simplicity order

| Order | Attempt ID | beta | expected variance | temporal | delta | frequency | noise subtraction | Non-augmented objective description |
| ---: | --- | ---: | ---: | ---: | --- | ---: | ---: | --- |
| 1 | `DARIA-SIMP-TWO-TERM-001` | 0 | 0 | 0 | source default `Inf` | 0 | 0 | least-squares term + quadratic penalty relative to `C^0` |
| 2 | `DARIA-SIMP-BETA-ONLY-001` | 0.8 | 0 | 0 | source default `Inf` | 0 | 0 | order 1 + the `b_i(1-b_i)` penalty function |
| 3 | `DARIA-SIMP-TEMPORAL-ONLY-001` | 0 | 0 | 1 | source default `Inf` | 0 | 1 | order 1 + a penalty based on temporal correlation between adjacent channel estimates |
| 4 | `DARIA-SIMP-QUADRATIC-CORE-001` | 0.8 | 0 | 1 | source default `Inf` | 0 | 1 | order 1 + both preceding terms |
| 5 | `DARIA-SIMP-FREQ-EV-001` | 0.8 | 0 | 1 | 0.926 | 0 | 1 | order 4 with `delta=0.926` |
| 6 | `DARIA-SIMP-FREQ-001` | 0.8 | 1 | 1 | 0.926 | 0 | 1 | baseline without the penalty on neighboring channel-coefficient differences in frequency |
| 7 | `DARIA-SIMP-EV-001` | 0.8 | 0 | 1 | 0.926 | 0.2 | 1 | baseline without the `Var[X]` correction |

For order 1, the implemented non-augmented objective is exactly

```text
sum_s [ ||C_s x_s(b) - y_s||^2_Ks
        + 4 ||C_s - C_s^0||^2_F ] / v_s .
```

Both terms are divided by the pilot-derived factor `v_s`. This differs from a
paper equation that leaves the quadratic penalty relative to `C^0` unscaled.
Parity and fixed pilots remain constraints; the ADMM quadratic penalty for the
consensus constraint is only a solver term.

The two three-term variants are required bridges. If the two-term target fails
and the four-term quadratic core passes, the bridge results distinguish whether
the `b_i(1-b_i)` penalty function, the quadratic penalty based on temporal
correlation, or both are
needed. Order 2 precedes order 3 because the `b_i(1-b_i)` expression is the
shorter reader-visible addition. Orders 6 and 7 are partially ordered; order 6
comes first because it removes a complete outer objective term.

## Attempt records

### `DARIA-SIMP-TWO-TERM-001`

```text
classification: explicitly reopened composite simplification target
closest retained attempt: frozen Route-3 baseline
causal changes: remove the Var[X] correction, the b_i(1-b_i) penalty function,
                the quadratic penalty based on temporal correlation, the penalty
                on neighboring channel-coefficient differences, and delta=0.926
question: can this implemented two-term objective stay within the accepted error tolerance?
prediction: the cleanest formula may lose some finite-iteration decoding performance
```

### `DARIA-SIMP-BETA-ONLY-001`

```text
classification: one-term bridge from DARIA-SIMP-TWO-TERM-001
only causal difference: beta changes from 0 to 0.8
question: is the b_i(1-b_i) penalty function alone sufficient to recover the lost performance?
prediction: improved hard-decision behavior without a penalty based on channel correlation
```

### `DARIA-SIMP-TEMPORAL-ONLY-001`

```text
classification: one-term bridge from DARIA-SIMP-TWO-TERM-001
only causal difference: temporal_weight changes from 0 to 1; noise_subtraction=1
                        is the registered subordinate variance-estimation switch
question: is the pilot-derived quadratic penalty based on temporal correlation alone sufficient?
prediction: improved channel stability without the b_i(1-b_i) penalty function
```

### `DARIA-SIMP-QUADRATIC-CORE-001`

```text
classification: registered interaction target for the two bridge terms
closest attempts: DARIA-SIMP-BETA-ONLY-001 and DARIA-SIMP-TEMPORAL-ONLY-001
causal change: retain both bridge terms while keeping the least-squares term
question: are both simple additions needed before delta=0.926 is restored?
prediction: fewer errors than either bridge, with an ordinary least-squares term
```

### `DARIA-SIMP-FREQ-EV-001`

```text
classification: one-change ablation from DARIA-SIMP-QUADRATIC-CORE-001
only causal difference: source-default delta=Inf changes to delta=0.926
question: is the expression selected by delta=0.926 required after the Var[X]
          correction and the penalty on neighboring channel-coefficient
          differences are removed?
prediction: reduced influence from large received-signal residuals
```

### `DARIA-SIMP-FREQ-001`

```text
classification: one-change ablation from the frozen Route-3 baseline
only causal difference: frequency_weight changes from 0.2 to 0
question: can the penalty on neighboring channel-coefficient differences be removed?
prediction: a comparable aggregate number of bit errors with a shorter objective
```

### `DARIA-SIMP-EV-001`

```text
classification: one-change ablation from the frozen Route-3 baseline
only causal difference: expected_variance_weight changes from 1 to 0
question: is the Var[X] correction needed?
prediction: no more than five percent additional aggregate bit errors
```

All attempts use the same anchor case, profiles, 50-update budget, 60-second
per-case limit, and frozen resource controls. No coefficient sweep, adjacent
value, extra iteration budget, rescue term, or result-dependent variant is
allowed.

## Staged execution

1. **Integrity anchor:** two fresh deterministic repeats of
   `p05-snr30-red1-h1-f23`. Authentication, numerical validity, fixed-bit
   validity, durable output, schedule completion, and deterministic decoder
   output are required. The number of bit errors in the decoded payload and the
   syndrome are recorded only as diagnostics.
2. **Integrity screen:** five frozen cases spanning pilot ratios and Red
   recordings. All cases must return authenticated, numerically valid, durable
   outputs with valid fixed bits. The number of bit errors in the decoded
   payload and the syndrome are diagnostics.
3. **Population slab:** frozen ordinals 1--376: 2.5-percent pilots, Red 1,
   hydrophone 1, all 47 frames at 0, 2, ..., 14 dB. Every one of the seven
   variants receives this slab independently. Its diagnostic threshold is
   `100 * candidate_total_errors <= 105 * reference_total_errors` against both
   the authenticated current baseline and old DARIA. Passing this subset
   threshold is not required for a full-population campaign, because a variant
   can be more than five percent worse in this corner while remaining within
   five percent over all 9,024 cases.

Per-SNR errors, packet success counts, and zero-syndrome counts are retained
and reported as diagnostics. They are not zero-margin rejection rules. This
prevents one additional error in a low-count cell from overriding the approved
aggregate five-percent tolerance.

## Full-population selection

After the anchor and screen integrity checks and a complete authenticated slab,
all seven variants are eligible for the unchanged 9,024-case campaign,
regardless of the slab's diagnostic threshold. They run in the fixed order
shown in the table until the first variant satisfies the full aggregate
five-percent test against both references. Thus “best” means the simplest
registered objective meeting Gabriel's tolerance, not necessarily the variant
with the fewest errors.

The candidate and reference campaigns must contain the same 9,024 case IDs and
192 cells, and the raw identity fields and aggregation hashes must verify. Cell
errors, packet success counts, and syndrome counts remain diagnostics. If a
variant fails the aggregate full-population gate, the next eligible
variant runs without tuning. If none passes, the frozen baseline is retained.

The inherited frozen aggregator still evaluates its older per-cell and packet
criteria. It may therefore label an otherwise complete candidate aggregation
`complete_failed`. That label is diagnostic for this comparison. The
authenticated paired scorer and the aggregate total-error rule above determine
the simplification result.
