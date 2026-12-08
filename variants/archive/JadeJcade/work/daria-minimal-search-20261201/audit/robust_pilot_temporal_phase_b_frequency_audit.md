# Robust pilot-temporal Phase-B frequency diagnostic audit

Date: 2026-12-01

## Authenticated execution

The completed diagnostic is
`DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-ENDPOINT-DIAGNOSTIC-001`, Phase-B
execution 002, on `p025-snr12-red1-h1-f42`.

- Frozen Phase-B source SHA-256:
  `75614ca094f23ee9b806b9a3b3a02ea445a0235475215746c7e7c3b64a398a75`.
- Candidate source SHA-256:
  `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`.
- Diagnostic card SHA-256:
  `98f2611d89b18393d8b044a5fde15f3e3564c8fc63199b9538d3b92e7521ef6c`.
- Independent bit-check helper SHA-256:
  `f279ea9efb80824b2523f5936748ee0620591a70814e4fcdeb642a5026993d08`.
- Authenticated Phase-A completion, pretruth-manifest, and truth-cache hashes:
  `cf53550d6d4cca2be0f8bf4dbfca3f3c25be632c096f25516893ec04d0d1510f`,
  `d5878a1ec14061dcc5554889f00b6ff6ca2e820189d08252e9fba5eddbbc1a90`,
  and `b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c`.
- Phase-B report SHA-256:
  `3174a3f64153bdb1fd878019e4d0bff15297137a7cc2ed08e7275035b7585f61`.
- Phase-B completion SHA-256:
  `abd367f2b0d18a9b791ffdb092b955c3cd1864c69443eaf0328e5b827d7f6d5c`.

The completion says `complete_valid`, all required checks passed, and the
diagnostic executed zero receiver solves, zero outer updates, and zero bit,
replica, or dual updates. The clean preflight also authenticated the loaded
frozen coordinate module and `ReceiverCore` identity. All hashes in the
completion rechecked exactly. The six Phase-B outputs were subsequently frozen
at mode `0444` without changing their authenticated bytes.

## Numerical result

The paired channel solves used one common frozen robust-weight vector and the
same terminal relaxed bit vector. They compare the current control objective
`J0` with `JF=J0+F`, where the historical correction-frequency term is

```text
F(C) = sum_s (0.2/v_s) sum_(left,right),slot
       |(C-C0)[slot,right,s]-(C-C0)[slot,left,s]|^2.
```

The authenticated two-by-two true-objective table is:

| Evaluation | Control channel | Frequency channel |
|---|---:|---:|
| `J0` | 4906.848736754321 | 4909.973237261303 |
| `JF` | 4949.614623532570 | 4945.683503856021 |

Thus the frequency solve decreases its own true objective by
`3.931119676549`; it is not required to decrease `J0`. The frequency energy
falls from `42.765886778249` to `35.710266594718`, and the relative channel
movement is `0.006307222551`. Control and frequency relative channel KKT
residuals are `2.6004e-16` and `4.1556e-16`; the independent residuals are
`2.4212e-15` and `5.4913e-15`. Both independently rebuilt cached systems match
exactly in structure, values, right-hand side, solution, and objective.

For the registered local direction statistic

```text
A_i = -(g_i^F-g_i^0)(b_i^truth-b_i^terminal),
```

all eight authenticated terminal mismatches have positive `A_i`. Their
minimum, median, maximum, and sum are `0.005931523`, `0.066581588`,
`0.152983961`, and `0.578337343`. The mismatch absolute mass is 85.5143% of
the entire 9,950-free-bit absolute mass (`0.676304725`), even though the set
contains only eight bits. The 32 truth-blind controls have 7 positive and 25
negative values, with net sum `0.024177925`. Independent centered or boundary-
aware finite differences pass, and the candidate and independent gradients
agree to about `2.13e-14` on free coordinates.

This is unusually concentrated local evidence: the historical frequency
channel shift weakens the current robust data-gradient pressure holding each
of the eight wrong redundancy decisions. It is not a receiver result because
parity and scaled-dual forces are absent from `A_i`.

## Objective and topology limitations

The current five-term nonlinear profiles still favor the returned hard slice
over truth by `-11.659343697` after giving each slice its own stationary
channel. The returned slice has syndrome eight and is not a parity-valid wrong
codeword. Consequently this comparison cannot establish valid-codeword
ranking, and Phase B did not profile the frequency-augmented objective for the
two hard slices.

All eight wrong hard decisions are redundancy bits, each is the sole mismatch
incident to one of the eight unsatisfied checks, and the payload/CRC are
already correct. This explains the observed syndrome topology; it does not
prove that a receiver containing `F` will reach syndrome zero.

The historical exact replay-noise subtraction remains oracle-only. Its
diagnostic comparison can explain an old/current difference but cannot be a
successor input. No coefficient sweep, extra iteration budget, or frequency
receiver execution occurred here.

## Anti-circularity verdict

The positive, localized Phase-B result supports one falsifiable successor
hypothesis: add only the historical frequency-correction term at its fixed
weight `0.2` to the closed robust pilot-temporal majorized parent, while
retaining the deployable pilot-only temporal precision, `delta=0.926`, all
other coefficients, the bit operator, and the registered schedule.

This must be called a **retained historical frequency-objective
transfer/repeat**. It is not a new likelihood or a new receiver route.
`R3-PARITY-ADMM-RED-001` already used the same term, and old robust-temporal
DARIA retained it. The proposed isolated transfer is not an exact old-DARIA
reproduction because it must not restore replay-noise subtraction.

The contradictory retained evidence remains part of the claim boundary:

- RED-001's separately profiled parity-valid case favored the retained wrong
  word by `-0.983833149`; changing the bit operator cannot repair an unchanged
  objective ranking.
- The historical robust transfer still had a separately profiled valid
  competitor below truth by `-0.082091747` on its transfer case.
- This Phase-B result is one stored parity-infeasible endpoint and supplies no
  BER, cross-capture, or global-identifiability evidence.

Therefore the diagnostic makes a single pre-registered `F=0.2` transfer
scientifically admissible, but it does not select that successor by itself and
does not relax the existing anchor, screen, or full-performance gates.
