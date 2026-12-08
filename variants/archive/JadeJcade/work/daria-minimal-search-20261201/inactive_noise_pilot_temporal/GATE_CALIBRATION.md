# Offline calibration on the six gate frames (after the gates)

Written 2026-12-01 after the anchor and the screen had completed. It reads the
durable traces of execution 001 only; no receiver ran and nothing in the
receiver, the estimator or the campaign depends on it. Script:
`diagnostics/gate_calibration.jl` (reads `trace.bin` of repeat 1 of each case).

`R` is the receiver's estimate divided by the injected noise power. "Bin 1" and
"bins 512 to 514" are the pooled energy over the pooled row gain of those bins
alone, so each is an estimate of the same noise power.

| Frame | Injected | Estimate | R | Bin 1 only | Bins 512–514 only |
|---|---|---|---|---|---|
| p05/s30/Red1/f23 (anchor) | 0.00101 | 0.00950 | 9.36 | 0.01916 | 0.00302 |
| p025/s12/Red1/f42 | 0.10966 | 0.08937 | 0.82 | 0.11922 | 0.06120 |
| p025/s16/Red2/f10 | 0.02080 | 0.04786 | 2.30 | 0.09259 | 0.01725 |
| p05/s08/Red3/f04 | 0.12512 | 0.12923 | 1.03 | 0.07144 | 0.14999 |
| p05/s06/Red4/f23 | 0.26021 | 0.49002 | 1.88 | 0.54496 | 0.26829 |
| p15/s02/Red4/f25 | 0.53954 | 0.52477 | 0.97 | 0.42581 | 0.57607 |

Temporal precision of the four symbol pairs under zero subtraction (the closed
parent), the estimate (this candidate) and the injected noise (old DARIA):

| Frame | Zero | Estimate | Injected |
|---|---|---|---|
| anchor | 3.95, 4.07, 3.93, 4.49 | 4.20, 4.37, 4.23, 4.86 | 3.97, 4.10, 3.96, 4.53 |
| p025/s12/Red1 | 5.12, 2.85, 4.30, 3.89 | 9.88, 3.69, 6.54, 5.75 | 12.52, 3.96, 7.41, 6.45 |
| p025/s16/Red2 | 3.42, 7.61, 6.64, 4.88 | 7.15, 12.14, 15.73, 9.51 | 4.42, 12.14, 8.99, 6.19 |
| p05/s08/Red3 | 1.84, 2.19, 1.57, 2.47 | 3.59, 5.78, 3.18, 4.31 | 3.48, 5.49, 3.08, 4.31 |
| p05/s06/Red4 | 1.91, 2.58, 2.21, 2.15 | 9.97, 9.97, 10.74, 8.41 | 4.08, 9.97, 7.41, 8.41 |
| p15/s02/Red4 | 1.20, 1.39, 1.32, 1.18 | 3.06, 5.23, 5.73, 5.20 | 3.20, 5.67, 6.32, 5.75 |

What the six frames show, and no more:

- On three frames the estimate is within 20 percent of the injected noise. On
  the other three it is too large, by factors 1.9, 2.3 and 9.4.
- In all three the excess comes from bin 1, the only inactive bin with active
  neighbours on both sides: its own estimate is 2 to 19 times the injected
  noise there, while the three band-edge bins stay within a factor 3 (within
  20 percent on the two frames below 20 dB). This is the leakage the card
  listed as a weakness.
- An estimate that is too large raises the precision towards the anchor's cap
  (the floor is active on all four pairs of p05/s06/Red4). At 30 dB the
  subtraction is small against the regression residual, so a factor 9 moves
  the precision by 6 to 8 percent only.
- All six frames passed their gates with this estimate. Whether the excess
  costs anything over the population is for the campaign to say.

Every trace records one prior derivation, 50 completed updates with all nested
certificates passed, no decoder call and no use of noise metadata. The
selected residual CFO is zero on all six frames.

This table is not a basis for changing the estimator. The card closes every
estimator variant under this mechanism; if the campaign fails, the diagnosis
comes first.
