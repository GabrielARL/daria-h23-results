# R3-REBECCA-FAST-MOMENT-RECEIVER-001

Status: authenticated exact integration gate; no campaign launch is authorized
by this card or runner.

## Mechanism

This is the unchanged pure temperature-one, zero-penalty REBECCA receiver with
conditioned exact parity beliefs, persistent edge multipliers, the retained
CCCP touching bound, independent-QPSK physical likelihood, analytical channel
step and hard certificate. Only the convex-bound implementation changes:

- exact fast parity moments are reused by direct flat Hessian assembly;
- Newton--PCG uses the fixed positive additive-Schwarz ratio bit:check = 8:1;
- one exact coordinate warm sweep is retained per bound; and
- the original Armijo, marginal-feasibility, touching-bound, objective and
  enumerated-pattern acceptance rules remain authoritative.

No BP, min-sum, decoder derivative, fallback word, list or truth-assisted
selection is permitted.

## Frozen anchor and timing

- `p05-snr10-red1-h1-f36`, 2,024 payload bits;
- the retained configuration, graph, corrected waveform and truth identities;
- Julia 1.12.6; one Julia, BLAS, FFTW and OpenMP thread; one pinned logical CPU;
- one complete non-measured receiver warmup with no truth deserialization;
- then up to three measured calls in the same process;
- stop after the first measured call taking at least 5 seconds, otherwise
  complete three calls; and
- serialize each returned payload, trace, multiplier vector and raw timing
  before validation or truth deserialization.

Truth may be opened only after every selected measured call is durable.
Unrelated production contention must be recorded.

## Gates

Every retained call must certify syndrome, fixed bits and CRC; return the same
payload and terminal objective as the retained exact receipt within tolerance;
keep every outer update feasible and nonincreasing; keep marginal residual at
most `1e-7`; use the pattern oracle; retain multiplier state across accepted
outer updates; and report zero forbidden decoder work.

The speed gate is evaluated only when three measured calls complete. It passes
if their median is strictly below either 2.0 seconds per frame or 1.0 second
per 1,000 payload bits. A gate pass authorizes the parent workflow to launch
the separately registered apples-to-apples campaign; this runner itself must
not launch it.

