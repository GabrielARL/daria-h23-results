# R3-REBECCA-EXACT-OUTER-SCHEDULE-DIAGNOSTIC-001

## Purpose

Determine whether an exact channel-block minimizer, safeguarded acceleration
of the outer CCCP map, or another exact CCCP schedule can plausibly reduce the
authenticated REBECCA anchor from 12 accepted outer updates to the launch gate
of less than 2 seconds per frame or less than 1 second per 1,000 payload bits.

## Mechanism fingerprint

- **Route and state:** Route 3; bit beliefs, even-parity check beliefs, one
  marginal-consistency multiplier per Tanner-graph edge, and the three-band
  complex channel response.
- **Objective and feasible set:** the unchanged temperature-one, zero-penalty
  Bethe objective plus the independent-QPSK expected physical likelihood,
  over normalized nonnegative local beliefs with exact bit/check marginal
  consistency.
- **Constraint enforcement:** each CCCP tangent is solved to the retained
  `1e-7` marginal-residual gate and independently checked with the original
  pattern-probability oracle.
- **Schedule:** one exact CCCP belief-bound solve followed by one accepted
  channel descent step; persistent multipliers; stop only on the registered
  syndrome, known-bit and CRC certificate or the existing budget.
- **Initialization and persistence:** uniform beliefs, the pilot-derived
  channel, zero multipliers initialized once, and no multiplier resets.

## Protocol fingerprint

- Read only the durable trace, profile, cards and source from the authenticated
  `p05-snr10-red1-h1-f36` anchor and its exact speed diagnostics.
- Do not execute a Red frame, open transmitted payload truth, change shared
  receiver source, or launch a campaign.
- Use the authenticated unprofiled 22.404596455-second receipt for end-to-end
  timing and the sampled profile only for component shares.
- Include the separately registered exact fused fast-moment Newton kernel in
  the extrapolation, but do not treat its synthetic timing as an end-to-end
  result.

## Candidate gate

A schedule candidate is credible only if it:

1. preserves the displayed objective, feasible set, marginal tolerance,
   touching-bound and fixed-objective decrease checks, and hard certificate;
2. is not an already retained persistent BP/min-sum schedule or an inexact
   one-sweep inner update under a new name;
3. has a causal mechanism capable of changing the observed 12-update hard-word
   sequence; and
4. has a measured or conservative trace-based extrapolation below either
   launch threshold.

If no candidate meets all four conditions, retain a terminal no-go diagnostic
instead of implementing or timing a noncausal variant.

## Closest retained attempts

- `R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002`
- `R3-REBECCA-EXACT-PROFILE-001`
- `R3-REBECCA-FAST-MOMENT-NEWTON-001`
- `R3-REBECCA-KKT-AA-SPEED-001`
- `R3-REBECCA-CYCLIC-NGMRES-DIAGNOSTIC-001`

No new receiver name is introduced. Persistent one-sweep sum-product or
normalized-min-sum remains Route 2 and must not be called exact REBECCA.
