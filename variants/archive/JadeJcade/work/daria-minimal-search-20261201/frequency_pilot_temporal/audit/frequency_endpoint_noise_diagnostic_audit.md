# Frequency-endpoint/noise diagnostic audit

Date: 2026-12-01

## Frozen execution and truth boundary

Execution 001 of `DARIA-FREQUENCY-ENDPOINT-NOISE-DIAGNOSTIC-001` is
`complete_valid`. The four outputs are mode `0444`, and their independently
recomputed SHA-256 values are:

- completion:
  `e05b9c8930c6221b3fa42a3998eeff7a7f6ca992a89a56fa3d79c1f8b5f44dbc`;
- precomparison:
  `e623e1e6784e7113cf8eb8baa08ba0c2490fe8c0137980e613747ac80f437aa5`;
- precomparison completion:
  `5f83bfa05c2a9561ce1223100cee8fbf582cf152dac2739272f8a2ca5ed48361`;
- final summary:
  `20fd77fb446f96a8a6f3861fe3cd427252d28f9390560fcc690acf26bcfec82e`.

The completion reauthenticates source
`207479301f8216d978115cbcb1d693311e04a6b33a1d9304c38b6852ff2c33d4`,
card `1043ab439105897330df8d813b3350de926bebc9ae20158e1eda0c0c5b7f2666`,
Part-A helper
`00290addde4e1a6700b2a2ca07f1d34bbb40e665efe97904b9f2f29c47868334`,
Part-B helper
`4637082cb6b425b1ac0aac60ffc89b8af74cbbf2a69aae6e257bac604c68ac21`,
candidate source
`8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314`,
and cache
`b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c`.
The receiver-observable precomparison and its completion were durable before
truth or exact replay noise was read. Exact noise was then used only for the
registered offline calibration. No receiver solve, channel solve, outer,
consensus or dual update was executed.

## Part A: numerical match, strict storage gate failure

On the authenticated initial common state, the historical and candidate bit
operators agree numerically through the final clipped proposal and resulting
`b,x` to maximum normalized error `1.7763568394002505e-15`. On the terminal-C,
terminal-b state with fresh common parity state, the maximum is
`3.552713678800501e-15`. All exact mask, fixed-bit, configuration and
side-effect checks pass on both states.

The preregistered **strict** Part-A equivalence gate nevertheless fails. The
sparse `K` matrices do not have identical CSC storage: their nonzero counts
are `6178` versus `6184` initially and `83714` versus `83724` at the terminal
state, with unequal column-pointer/row-index patterns. Their logical matrix
values still differ by only `1.7763568394002505e-15` and
`3.552713678800501e-15`, respectively, and all downstream arrays/proposals
pass the registered `1e-12` numerical tolerance. This localizes the observed
failure to sparse storage identity, rather than establishing a consequential
numerical bit-operator difference. The original gate remains failed; it is not
redefined or rerun after seeing this result.

## Part B: preregistered estimator rejected

The fixed estimator used all four inactive bins in each of five symbols, for
20 bins total. Independent direct summation gives per-symbol energies
`[66.52363994579157, 384.028748810521, 100.19335240055715,
150.9716981768231, 240.7569340424005]`, total energy
`942.4743733760934`, `vhat_FFT=47.12371866880467`, and time-domain variance
`47.12371866880467/1024 = 0.04601925651250456`. The exact replay variance is
`0.10965974908998315`, so

`R = 0.04601925651250456 / 0.10965974908998315 = 0.4196549499191603`.

Every estimated/exact per-symbol pilot-noise ratio equals that same `R` within
the registered tolerance, and none of the four estimated temporal-prior
records is floor-active. The floor clause therefore passes, but the required
`R in [0.5,2.0]` clause fails. The conjunction and Part-B gate fail.

## Closure

The inactive-bin pooled-mean estimator is rejected and closed for this
blocking observation. The registered estimator is not replaced by adjacent
windows, edge removal, a median, another threshold or a coefficient sweep.
No receiver candidate, replay-noise input or campaign is authorized. Part A
provides strong numerical evidence that the two tested bit operators produce
the same update on the two registered common states, while preserving the
fact that its stricter exact-CSC-identity gate failed.
