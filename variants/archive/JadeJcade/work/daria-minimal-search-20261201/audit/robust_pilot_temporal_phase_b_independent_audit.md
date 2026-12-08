# Independent audit of the robust pilot-temporal Phase-B diagnostic

Date: 2026-12-01

## Verdict

Phase B is `complete_valid`. A read-only Python 3.11 audit made 140 independent
assertions over the frozen TOML, CSV, source, and upstream Phase-A artifacts;
all passed. No Julia receiver or channel reconstruction was run during this
audit.

The result makes one separately registered historical frequency-objective
transfer at the fixed coefficient `0.2` scientifically admissible. It does not
authorize a direct five-case screen, a campaign, coefficient tuning, extra
updates, or replay-noise input. The transfer must first pass its own frozen
anchor. It is a retained historical transfer/repeat, not a new receiver route.

## Authenticated boundary

- Phase-B source SHA-256:
  `75614ca094f23ee9b806b9a3b3a02ea445a0235475215746c7e7c3b64a398a75`.
- Independent bit-check helper SHA-256:
  `f279ea9efb80824b2523f5936748ee0620591a70814e4fcdeb642a5026993d08`.
- Diagnostic card SHA-256:
  `98f2611d89b18393d8b044a5fde15f3e3564c8fc63199b9538d3b92e7521ef6c`.
- Candidate source SHA-256:
  `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`.
- Phase-A completion, pretruth manifest, and truth-cache SHA-256 values:
  `cf53550d6d4cca2be0f8bf4dbfca3f3c25be632c096f25516893ec04d0d1510f`,
  `d5878a1ec14061dcc5554889f00b6ff6ca2e820189d08252e9fba5eddbbc1a90`,
  and `b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c`.
- Phase-B report and completion SHA-256 values:
  `3174a3f64153bdb1fd878019e4d0bff15297137a7cc2ed08e7275035b7585f61`
  and `abd367f2b0d18a9b791ffdb092b955c3cd1864c69443eaf0328e5b827d7f6d5c`.

Every output hash in the completion rechecked. The six Phase-B outputs are
mode `0444`, and their bytes still match the recorded hashes. The source
contains the allowed offline `channel_update!` calls but no receiver `solve`
or `step!` call. The completion and source both record zero receiver solves,
zero outer updates, and zero bit, replica, or dual updates.

## Mandatory numerical certificates

All six nonlinear channel profiles converged from both `C0` and the stored
terminal channel. Across 97 refreshes:

- every touching, majorization, frozen-surrogate descent, true-objective
  nonincrease, padding, and candidate-versus-independent objective check
  passed;
- the maximum final true relative KKT residual was
  `1.7139764495208668e-13` against the registered `1e-10` tolerance;
- the largest terminal relative channel change was
  `3.6268923144262715e-14`, and the largest terminal weight change was
  `8.177902799388903e-13`, both below `1e-12`;
- the two starts agreed within `7.815399263669502e-15` relative channel
  distance and had identical reported objectives; and
- all hard-symbol expected-variance roundoff bounds passed.

The independently profiled current objective gives

```text
J(returned parity-infeasible hard slice)
- J(authenticated truth hard slice)
= -11.659343696568612.
```

The sign is certified far outside its propagated numerical error. This is
evidence of current-objective pressure on this hard slice, not a comparison
between two valid codewords and not a global-minimum claim.

For the one frozen-weight frequency counterfactual, both fresh and cached
assemblies agreed exactly. The control and frequency relative KKT residuals
were `2.600356096956829e-16` and `4.155611560054015e-16`; the independent
residuals were `2.4211941795751663e-15` and
`5.491326565531072e-15`. The required paired values were

| Objective | Control channel | Frequency channel |
|---|---:|---:|
| `J0` | 4906.848736754321 | 4909.973237261303 |
| `JF=J0+F` | 4949.614623532570 | 4945.683503856021 |

Thus the frequency solve decreases its own objective, while its increase in
`J0` is permitted by the card. Frequency energy decreased from
`42.76588677824875` to `35.71026659471815`, with relative channel movement
`0.006307222550949323`.

Independent finite differences and the candidate-versus-independent bit
gradient comparison passed. All eight authenticated mismatch coordinates had
positive

```text
A_i = -(g_i^F-g_i^0)(b_i^truth-b_i^terminal),
```

with minimum `0.005931522949899113`, maximum `0.15298396109576817`, and
sum `0.5783373432192144`. Their absolute mass is `85.5143135%` of the
9,950-free-bit absolute mass. The all-free signed sum is
`0.4864855473534653`. This is concentrated, case-specific data-gradient
direction evidence. It excludes the parity, binary, replica, and scaled-dual
forces, so it does not predict that a receiver update will close the eight
checks.

The topology audit independently reproduced eight wrong redundancy
coordinates and eight unsatisfied checks. The returned vector is
parity-infeasible; calling it a wrong codeword remains prohibited. The
historical exact-noise temporal precisions also reproduced, with every floor
inactive, but exact replay noise remains oracle-only and inadmissible as
receiver input.

## Transfer boundary

The diagnostic addresses the closed screen's exact blocking observation: the
fixed historical frequency-channel shift moves the true robust data gradient
toward truth at all eight failed redundancy coordinates. That makes the
single-factor `F=0.2` hypothesis causal enough for one pre-registered anchor.
It does not erase the retained valid-word ranking failures of earlier DARIA
attempts, prove parity closure, or establish population performance. A screen
is eligible only after that new candidate passes its anchor without changing
the coefficient, schedule, stopping rule, or other objective terms.
