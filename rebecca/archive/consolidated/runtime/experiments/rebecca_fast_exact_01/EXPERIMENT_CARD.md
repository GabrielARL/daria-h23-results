# R3-REBECCA-EXACT-COORD-SPEED-001

Status: implementation and paired speed comparison authorized by the user's
request to implement the faster REBECCA formulation.

## Classification

This is an implementation-only solver change inside the existing pure
temperature-one REBECCA objective.  It is not a new receiver route, objective,
channel model, feasible set, initialization, stopping certificate, or BER
claim.  The retained Newton--PCG belief block is the baseline.  The candidate
replaces its pattern-table/global-linear-solve arithmetic by the exact signed
sum-product check kernel and cyclic exact maximization over all multipliers
incident on one bit.

The fixed-budget one-sweep and normalized-min-sum approximations discussed in
the paper are outside this attempt.  They may not be reported as the exact
candidate.

## Mechanism fingerprint

- Objective: joint independent-QPSK expected physical likelihood plus the
  temperature-one constrained Bethe entropy, with `penalty_beta = 0`.
- State: bit and conditioned even-parity check beliefs, persistent edge
  multipliers, and the centre/adjacent-diagonal complex channel tensor.
- Feasible set: normalized nonnegative local beliefs with matching bit/check
  marginals and support only on the conditioned parity set.
- Outer solver: unchanged CCCP touching bound followed by the unchanged
  analytical channel descent and Armijo backtracking.
- Baseline inner solver: retained centered-dual Newton--PCG, at most 80 Newton
  steps and 200 PCG products per Newton step.
- Candidate inner solver: stable signed check messages computed without pattern
  enumeration; one cyclic bit block sets all incident edge derivatives to zero;
  the scalar quadratic-response root is solved to floating-point accuracy.
- Acceptance: unchanged `1e-7` marginal-consistency, probability,
  normalization, touching-bound, and original-objective decrease guards.
- Initialization: identical uniform free-bit beliefs, zero multipliers, and
  pilot-derived `C0`; multipliers persist after accepted outer updates.
- Stop: identical certified hard word, numerical failure, outer limit, or
  wall-clock safety limit.  No BP, min-sum, fallback decoder, decoder
  derivative, truth-dependent selection, or multiplier reset is permitted.

The causal difference is only the numerical method used to solve each convex
CCCP belief bound.  A candidate that fails the retained feasibility/decrease
guards is not an exact REBECCA result.

## Correctness gates

1. For both residual parity signs, analytic check marginals agree with direct
   pattern enumeration on random and concentrated fields.
2. On small fixed and quadratic tangent problems, the coordinate solver never
   raises the retained convex dual, reaches the registered marginal tolerance,
   and agrees with Newton--PCG in dual value and bit means.
3. Existing AWGN, centered-dual, coupled-channel, physical-channel, receiver,
   and anchor preflight tests remain passing for the retained solver.
4. The exact candidate reports zero BP and min-sum calls and every accepted
   outer block passes the original feasibility and decrease guards.

## Paired benchmark

Primary case: the archived `RUN-REBECCA-RED-ANCHOR-01` input,
`n1024-p05`, Red 1, hydrophone 1, 10 dB, frame 36.  Both arms receive the same
serialized corrected waveform and reconstructed modem/code object.  Both use
`beta=0`, temperature one, centered dual arithmetic, the same outer/channel
updates, tolerances, initialization, hard-word certificate, and 120 s safety
limit.  Each arm is warmed before measurement.  Execution order alternates
between arms and truth is read only after both outputs are persisted.

Record end-to-end time, solve-loop time, allocated bytes, GC time, accepted
outer updates, Newton/PCG or coordinate/root work, terminal objective,
consistency residual, hard word, syndrome, fixed-bit validity, CRC validity,
and payload errors.  The speed result is the paired median old/candidate ratio;
the historical 75.6125 s measurement is context only, not the paired
denominator.

If an unrelated production worker remains active, bind the benchmark to one
logical CPU and disclose the contention.  Do not present such a result as an
idle-machine latency measurement.

## Stop rule and claim boundary

Any source, input-identity, numerical, feasibility, decrease, no-fallback, or
artifact-integrity failure stops the comparison and preserves its artifacts.
Do not tune on payload errors.  A passing one-case benchmark establishes
implementation equivalence on that case and a measured runtime ratio; it does
not establish a BER curve, population accuracy equivalence, or a Red-channel
performance gain.
