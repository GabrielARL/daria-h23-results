# R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001

This is an internal Route-3 approximation experiment.  It is not exact
REBECCA, not RED-SP, and not a proposed reader-visible receiver name.

```text
attempt ID: R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001
mechanism fingerprint: conditioned bit and signed-parity check beliefs; one persistent multiplier per retained marginal equality; the pure temperature-one CCCP tangent field with its previous-belief degree term and independent-QPSK banded physical majorizer; exactly one cyclic D-root coordinate sweep followed by one channel update
protocol fingerprint: generated signed-check unit problems and a deterministic 9,492-bit, 7,452-check, 36,012-edge synthetic structure; no measured waveform, payload truth, decoder result, or Red input is opened
closest retained attempt: R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002; R3-REBECCA-RED-SP-EQUIVALENCE-AUDIT-001; R3-BETHE-KKT-SP-AWGN-001
only causal difference: persist the equality multipliers after exactly one D-root sweep instead of using that sweep only as a warm start and then restoring each convex tangent to 1e-7 marginal consistency
blocking observation addressed: the exact 12-tangent schedule, rather than the channel step or Julia allocation, is the measured whole-frame speed blocker
predicted diagnostic change: one outer update costs one Tanner-edge sweep plus one banded channel pass, while the exact-tangent residual is generally nonzero and the Bethe/CCCP bound need not decrease
anchor case and matched baseline: future authenticated p05, Red-1, hydrophone-1, frame-36, 10-dB anchor against the retained exact output and certificate; this card does not authorize or execute that anchor
iteration and runtime budgets: future anchor uses max_outer=80, exactly one D-root sweep and one analytical channel step per outer update, a 120-second hard call limit, one Julia/BLAS/FFTW/OMP thread, and must be strictly below 2 s/frame or below 1 s/1,000 payload bits
correctness, parity, and consistency gates: source and input hashes frozen; conditioned graph 9,492/7,452/36,012; finite output; zero BP, normalized-min-sum, decoder-derivative, fallback, and truth-selection calls; hard syndrome, known-bit and CRC certificate required; the synthetic diagnostic records exact-tangent residual, but the timed authenticated anchor performs no post-sweep residual pass
stop rule after failure: if the future authenticated anchor misses either speed, certificate, or zero-error gate, retain it and do not launch a waterfall or tune adjacent damping, scale, sweep count, or iteration budget under this attempt
```

## Update equations

Let `m_i^t` and `B_i^t = log(b_i^t(+1)/b_i^t(-1))` be the previous
bit mean and belief LLR, `d_i` the degree in the **conditioned** graph,
`theta_ci = -2 lambda_ci` the persistent equality-multiplier coordinate, and
`D_ii = sum_j |K_ij|` the diagonal of the banded physical majorizer.  The
fixed-noise independent-QPSK physical tangent supplies

```text
L_i^t = -2 q_i - 2 (K m^t)_i .
```

For each bit in a fixed cyclic order, form the exact signed check message

```text
R_ci = 2 atanh(s_c product_{j in c minus i} tanh(theta_cj/2))
```

using the retained zero-safe box-plus arithmetic.  Solve the monotone scalar
equation

```text
(1+d_i) B_i + 2 D_ii (tanh(B_i/2)-m_i^t)
    = L_i^t + d_i B_i^t + sum_{c containing i} R_ci,
```

then write

```text
m_i^(t+1) = tanh(B_i/2),
theta_ci  = B_i - R_ci,
lambda_ci = -theta_ci/2.
```

The sweep is Gauss--Seidel in `theta`: later bits see earlier edge updates.
There is no global message damping.  In particular, the degree field and the
`D_ii` root make this different from the standard BP variable update
`B_i=L_i+sum_c R_ci`.  The channel field is recomputed from the expected
squared-error model with the registered, fixed noise variance; it does not use
belief-dependent LLR variance inflation.

## Deliberate approximation boundary

One coordinate block exactly improves the current convex tangent while it is
visited, but one complete sweep normally leaves unequal bit and check
marginals after later Gauss--Seidel writes.  This experiment therefore drops:

- the `1e-7` exact inner-consistency gate;
- transactional rollback to a fully solved tangent; and
- the monotone touching-bound and original-objective acceptance guarantees.

The implementation must not be described as exact REBECCA or as finite-step
Bethe minimization.  Its retained state and D-root equation also prevent it
from being substituted for the existing RED-SP Route-2 implementation.

## Frozen authenticated-anchor schedule

Before any measured input is opened, the receiver cap is fixed at 80 outer
updates.  Each update performs exactly one D-root sweep, commits its persistent
multiplier state without a post-sweep residual/check pass, and then performs
exactly one registered analytical channel step.  It exits early only when a
nonuniform hard word simultaneously has zero syndrome, valid known bits and a
valid CRC.  There is no objective, residual, iteration-count, or timing-based
early exit inside the receiver.  The anchor harness may stop after one measured
call only when that call takes at least the conservatively frozen 5 seconds;
otherwise it completes three measured calls, including calls near the user
threshold, before eligibility is decided.

