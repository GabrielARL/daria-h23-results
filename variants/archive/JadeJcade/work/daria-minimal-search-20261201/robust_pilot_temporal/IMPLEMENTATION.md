# Robust pilot-temporal implementation notes

This file documents the implementation of the preregistered
`R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001` mechanism.  The experiment card,
harness, tests, immediate parent, and replay artifacts are not modified by the
implementation task.

## Parent and isolated delta

- Immediate parent:
  `pilot_temporal/least_squares_pilot_temporal_parity_admm.jl`
- Parent SHA-256:
  `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`
- New source:
  `robust_pilot_temporal/robust_pilot_temporal_parity_admm.jl`
- The module and generic receiver API remain `LeastSquaresParityADMM`.
- `Config.delta=Inf` is the exact parent-regression path.  The only accepted
  finite value is the registered `0.926`.

The new source was created as a distinct-inode mechanical copy of the parent.
The only scientific change is replacing each quadratic expected observation
energy by its pseudo-Huber fit.  The pilot-only temporal prior, scaled full
array anchor, expected-QPSK-variance coefficient, binary coefficient, ADMM
coefficient, simultaneous majorized bit operator, parity projection, and
50-update schedule are unchanged.

## Executable schedule

Each attempted outer update executes

1. recompute eliminated observation weights from the current `C,b` state;
2. perform one simultaneous Gershgorin-majorized bit update with those weights;
3. recompute observation weights from the new `b` state;
4. solve the frozen-weight coupled channel normal equations;
5. reset the complete stored channel array to `C0`, write only certified active
   coefficients, then update parity replicas and scaled duals.

The row weight multiplies the physical observation rank-one term, its right
hand side, and the expected-symbol-variance diagonal.  It does not multiply
the channel anchor or pilot-temporal prior.  Frequency smoothness remains
zero.  No replay-noise metadata, truth, decoder, selector, or fallback is
used.

## Objective and certificates

The reported objective contains the robust observation fit exactly once.
Quadratic physical and expected-variance values remain diagnostic terms and
are not added to a finite-delta total.

For each block, the implementation retains the frozen weights while evaluating
both ends of the same tangent half-quadratic surrogate.  It checks touching,
surrogate descent, half-quadratic majorization, and actual robust-objective
descent at unchanged duals with relative tolerance `1e-10`.  The bit block
also checks the nested Gershgorin majorant.  The channel residual is checked
before mutation.  Its KKT certificate is explicitly scoped to the
frozen-weight quadratic surrogate; finite-delta channel minimization is not
reported as exact minimization of the nonlinear robust conditional problem.
Bit KKT remains diagnostic only, and no descent claim is made across the ADMM
dual update.

## Local pre-handoff checks

- The source parses and loads in the frozen Julia 1.12.6 environment with the
  frozen CAJODE type universe.
- The immediate parent's complete 226-check suite passes through source
  substitution at `delta=Inf`.
- A three-update finite-`delta` pilot-temporal smoke solve completes with six
  weight refreshes and all nested bit/channel certificates passing.

These are implementation checks, not replay evidence.  No receiver replay or
performance run was launched while writing this source.
