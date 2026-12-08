# Majorized 50-update operator trajectory analysis

Date: 2026-12-01

Attempt: `R3-LS-EV-SCALED-ANCHOR-MAJOR-RED-H1-001`

Case: `p05-snr30-red1-h1-f23`

Scope: offline analysis of the two authenticated stored traces. The analysis
did not reconstruct a channel, invoke a receiver or decoder, profile an
endpoint, or update any candidate state.

## Artifact identity

The top-level completion receipt authenticates both input traces and both
posterior files. The two deserialized scientific update vectors are exactly
equal and contain 50 complete, numerically passed updates. The posterior
vectors are also exactly equal.

The analysis artifacts are:

- `diagnostics/operator_trajectory.jl`, SHA-256
  `852021ec66c535df9a3a86f401ff75a92cdf203c4f63db54ef1ad2b12b1a7266`;
- `audit/majorized_trajectory.toml`, SHA-256
  `f82bcddd06a9ada41c7205fbf2fb1e342abc8c008df882e3f59896a9cd000300`;
- `audit/majorized_trajectory.csv`, SHA-256
  `ac99707cf441d506e7e6e1548991870f02e88225179d32c5c5cf7c445682fa88`.

The CSV contains one row per update and the TOML contains definitions,
aggregate summaries, four time windows, selected checkpoints, artifact
hashes, and interpretation boundaries.

## Main result

The stored operator is a valid descent step, but it is not a conditional bit
solve. All 50 surrogate, majorization, actual-descent, and channel
stationarity certificates pass. Only update 1 satisfies the diagnostic
`1e-8` projected-KKT threshold; the other 49 deliberately continue because
`bit_kkt_gate=false`.

Across all 50 updates:

| Quantity | Result |
|---|---:|
| Sum of actual bit-block decrease | 3724.9512706486626 |
| Sum of predicted surrogate decrease | 3355.518634544999 |
| Predicted share of actual decrease | 0.900822155979686 |
| Sum of surrogate majorant gap | 369.43263610366375 |
| Majorant-gap share of actual decrease | 0.09917784402031407 |
| Median actual/predicted decrease ratio | 1.1594357307595118 |
| Median final maximum projected residual | 0.7166526684568543 |
| Median maximum-residual contraction | 0.720056128009678 |
| Median projected-residual RMS contraction | 0.1595777127255395 |
| Median raw maximum-KKT-violation contraction | 0.285649129631169 |
| Median changed free coordinates | 2350 of 9690 |

The first update has a `-9.28e-11` signed majorant gap, which is numerical
roundoff inside its registered `3.36e-7` tolerance. The other 49 gaps are
nonnegative. Thus the surrogate is reasonably tight in objective value on
this trace: cumulatively it predicts about 90.1% of the realized bit decrease.
The evidence does not support describing the failure simply as an excessively
loose majorant.

At the same time, one simultaneous step leaves a large worst-coordinate KKT
residual. At update 50 the maximum projected residual falls only from
`0.9904568997431646` to `0.6490031549637283`; the projected-residual RMS falls
from `0.1244076252607666` to `0.022382462076257704`; and the raw maximum KKT
violation falls from `5.737606133656077` to `2.229391942149944`. The average
residual therefore contracts substantially while a worst coordinate remains
far from stationarity. Update 50 still changes 2254 free coordinates, or
23.26%. This is an active, intentionally under-solved bit trajectory rather
than a numerically stalled block.

## Feasibility and integrality trajectory

The thresholded syndrome drops from 2859 after update 1 to 188 after update
50. It decreases on 47 transitions and increases on two. The consensus primal
RMS drops from `0.09676583971699172` to `0.021225887865239042`; dual RMS drops
from `0.5908727720583398` to `0.2303220615112972`, after an early peak of
`1.152582368915288`.

Integrality is not monotone. Its RMS rises from `0.03192504283528475` to a
maximum of `0.11982849972380949` at update 5, then ends at
`0.054413822051795346`; it decreases on 41 transitions and increases on eight.
The maximum endpoint distance remains essentially one half and ends at
`0.49962762143057327`. At the stored endpoint, among 9690 free coordinates,
3860 are exactly zero, 3682 exactly one, and 2148 remain interior beyond
`64eps`; 7884 lie within 0.01 of an endpoint.

The frozen trace stores changed-coordinate counts but not clipped-coordinate
counts. The implementation computes `clipped_coordinates` internally, but the
trace schema omits it. Terminal endpoint occupancy is reported above and must
not be relabeled as per-update clipping.

## Term-scale and channel-block notes

The exact conditional channel solve passes stationarity on every update. Its
total recorded decrease is `1707.4175644988773`, of which
`1102.3041969685091` occurs on update 1. In the later windows, bit updates
account for approximately 80--83% of the combined within-block decrease:

- updates 11--25: 82.64%;
- updates 26--40: 81.13%;
- updates 41--50: 79.69%.

This says that, within the current objective and schedule, the late numerical
work is dominated by the bit block rather than by failure of the exact current
channel solve. It does not test whether an omitted frequency or temporal prior
would change the channel trajectory.

The stored `after_b` consensus contribution grows from
`668.1907511379968` at update 1 to `9009.199352145963` at update 50 and is
larger than the physical, anchor, expected-variance, and binary terms. This is
not evidence that one scientific objective increases across updates: the
replicas and scaled duals change between outer iterations, and the trace omits
the scaled-dual constant. Only the frozen-`C,z,u` before/after bit comparisons
and frozen-`b,z,u` channel comparisons are certified descent statements.

## Interpretation boundary

The exact conclusion is:

> The majorized step is certified and fairly tight in objective value, but one
> step per outer iteration does not make the conditional bit block stationary;
> substantial bit motion and parity infeasibility remain at update 50.

This separates descent certification from stationarity. It does not by itself
choose between frequency coupling, temporal coupling, or robust residuals,
and it does not establish that extra bit steps would recover the transmitted
valid word. Those objective mechanisms require the separately registered
static coupled-prior diagnostics before any conditional-refit intervention is
considered.
