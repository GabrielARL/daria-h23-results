# Frontend noise-transfer diagnostic audit

Date: 2026-12-01. Written by the Claude session that continued the search
after the Codex session that ran execution 001 stopped at its usage limit
(18:25 +08) before auditing it. The execution itself was not repeated.

## Frozen execution and truth boundary

Execution 001 of `DARIA-FRONTEND-NOISE-TRANSFER-DIAGNOSTIC-001` is
`complete_valid`. Its four outputs are mode `0444`; their independently
recomputed SHA-256 values are:

- completion:
  `916536bd508851f137a7deae0aea7bb482d4829c47afea2fd3d294cd664724aa`;
- precomparison:
  `a542d4bda28f7450bfc376501e1c35c52f4be94600fa3a5ccd17c3f399c1307a`;
- precomparison completion:
  `f9ef6fea87bff00a69881a3526aba237efd1418474c525198dd88c197f133493`;
- final summary:
  `f419583447d3229cf6feb333ce51dc208500d3d0041174232f31759ad0520a86`.

The completion's recorded hashes of those three files match. The frozen
driver (`ef4b3ca4e1863d207ba63c50c448de601b552cde313cd7e1a00d851eeb5e7dc1`),
transfer helper
(`d00a9b3d53a8ad063c72b852d4e2eaa51e6c570d728a8f5eabfd9cc01fa62993`) and
card (`071f5c973062a6fdf6ae363c764cc6e52d0070551d7b014e08e38ffba1042105`)
are mode `0444` and rehash to the recorded values. The precomparison and its
completion have earlier modification times (10:26:14.103 and .114 UTC) than
the summary (.683) and completion (.696), consistent with the registered
order: receiver-observable output durable first, exact noise read second.
The run executed zero receiver, channel, bit, consensus, dual and outer
updates. Wall time 41.06 s, peak resident memory 601 MB, exit status 0. The
log's six Julia 1.12 world-age warnings concern harness bindings of the
preceding driver; they are warnings, not errors, and no value depends on them.

## Implementation checks

All four registered groups passed:

1. interpolation coefficients against the frozen `_sinc_sample` at the four
   registered locations: coefficient errors exactly zero, action errors at
   most `2.2e-16`;
2. the twenty analytic rows against the frozen `TwoLFM.correct` followed by
   the frozen CP removal, FFT and residual-CFO path on four fixed-seed
   inputs: largest normalized error `1.84e-13` (tolerance `1e-12`);
3. integer-timing, unit-scale, zero-CFO limit: every row gain equals
   `N=1024` exactly;
4. correlated-row Monte Carlo (1,024 replications): observed pooled energy
   `10646.1278` against `G=10545.3475`, `1.103` standard errors (limit 5).

Limit of check 2: this frame's selected residual CFO is exactly zero, so the
helper's residual-CFO phase was exercised only at the value where it equals
one. Its convention, `cis(-2*pi*cfo*i/N)` with `i` the corrected sample
index, does match the frozen `_joint_cz_full_fft` by reading
(`joint_cz_projected_gradient.jl`, lines 915--923), but a receiver that uses
the transfer on frames with nonzero residual CFO must test that path.

## Independent recomputation

A separate NumPy implementation, written from the frozen `correct`,
`_sinc_sample` and `_joint_cz_full_fft` definitions and sharing no code with
the helper, reproduces from the recorded frontend parameters
(`timing_samples=11.058642131150556`, `time_scale=0.9999065639854493`,
`frequency_offset_hz=2.336118641382834`, residual CFO 0, input length 10024,
payload start 960):

- all twenty row gains to relative error `2.8e-15`, and
  `G=10545.347492461486`;
- the unchanged 20-bin numerator `942.4743733760934`;
- `noise_input_estimate=0.0893734771708411`;
- the five pilot-noise values `N*estimate/scale_s^2` to `8.4e-16`;
- the estimated, exact-noise and zero-subtraction temporal precisions from
  the recorded `raw`, `gain` and `floor` of each pair.

## Calibration result

`R_corrected = 0.0893734771708411 / 0.10965974908998315 = 0.8150071280712502`,
inside the unchanged interval `[0.5, 2.0]`. All five per-symbol
estimated/exact pilot-noise ratios equal `R_corrected` within `2.8e-14`, and
no estimated prior record is floor-active. The registered conjunctive gate
therefore passes.

Temporal precision of the four adjacent-symbol pairs on this frame:

| pair | zero subtraction (closed candidate) | frontend-normalized estimate | exact replay noise (old DARIA, offline) |
|---|---|---|---|
| 1 | 5.1201 | 9.8770 | 12.5165 |
| 2 | 2.8460 | 3.6910 | 3.9578 |
| 3 | 4.3035 | 6.5387 | 7.4126 |
| 4 | 3.8921 | 5.7483 | 6.4460 |

The estimate recovers 64, 76, 72 and 73 percent of the gap between the
zero-subtraction and exact-noise precisions.

## What the pass does and does not establish

- It establishes that, on this one frame, dividing the unchanged 20-bin
  inactive energy by the deterministic frontend row gain removes most of the
  downward bias of the closed pooled-mean estimator (0.4197 to 0.8150).
- It is a confirmation, not a blind prediction: the pooled gain 0.5149 and
  this frame's exact noise were known before the card (the card and the
  exploratory folder disclose this). One frame cannot measure the estimator's
  spread; its analytic noise-only relative standard deviation on this frame
  is 0.1428/0.5149 = 27.7 percent.
- The gains are conditional on receiver-estimated acquisition parameters.
  Signal leakage and intercarrier interference in the four inactive bins are
  not excluded. Bin 1 has unit gain and two active neighbours, so leakage
  can bias the estimate upward when the noise is small; at such SNRs the
  subtracted quantity is itself small against the regression residual.
- It does not establish parity recovery, any receiver result, or that
  temporal precision is the cause of the closed candidate's syndrome eight.
  It authorizes no receiver input by itself.

## Closure

The diagnostic is closed as `complete_valid`, calibration gate passed. The
strict CSC-storage gate and the pooled-mean estimator of the preceding
diagnostic remain closed and were not rerun. A receiver that uses this
estimate needs its own causal card, implementation tests that include a
nonzero residual CFO, and the unchanged two-repeat anchor, five-case screen
and full-campaign gates.
