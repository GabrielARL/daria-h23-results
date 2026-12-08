# DIAG-REBECCA-ANALYTIC-WARMSTART-PROFILE-001

Status: preregistered implementation diagnostic. This is not a receiver
variant, correctness result, speed-gate attempt, or campaign launch.

## Mechanism and protocol held fixed

- Pure temperature-one, zero-penalty REBECCA/Bethe CCCP.
- Exact analytic sum-product moments, Newton--PCG inner solves, and one exact
  coordinate warm-start sweep per convex bound.
- Persistent edge multipliers, the existing independent-QPSK channel
  likelihood, the existing touching-bound/objective guards, and the existing
  valid-word stopping certificate are unchanged.
- Authenticated case `p05-snr10-red1-h1-f36`: Red 1, hydrophone 1, 10 dB,
  frame 36, and 2,024 payload bits, using the frozen terminal evidence and
  graph identities already checked by the exact-anchor runner.
- Julia, BLAS, FFTW, and OMP use one thread. The diagnostic process is pinned
  to one logical CPU and unrelated machine load is disclosed, not stopped.

## Diagnostic procedure

1. Archive the exact source closure and evidence identities before execution.
2. Compile the generic exact solver on its toy warm-up, without a Red frame.
3. Run exactly one complete sampled-profile call on the frozen waveform and
   retain its actual first-bound state for isolated kernel measurements. Save
   its trace, payload, raw profile, flat/tree reports, and phase timings before
   reading the transmitted payload.
4. Only after those output artifacts are durable, read truth and report the
   payload-error count.
5. After that sole full-frame call, measure time and allocation on the retained
   first-bound state for the
   coordinate warm sweep, analytic dual evaluation, analytic Hessian build,
   Hessian product, block preconditioner, complete PCG vector solve, physical
   likelihood, channel step, bit-quadratic rebuild, objective/acceptance
   oracle, legacy pattern oracle, and acquisition/problem construction.

## Claim boundary and stop rule

Sample counts diagnose this one authenticated call under disclosed contention;
they are not population runtimes. Isolated kernel measurements are causal
profiling evidence, not a replacement for the end-to-end speed gate. No Red
curve is launched by this diagnostic. The next optimization must target the
measured dominant exact operation rather than renaming or approximating the
receiver.
