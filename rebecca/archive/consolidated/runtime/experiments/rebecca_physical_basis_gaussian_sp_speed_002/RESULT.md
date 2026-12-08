# R2-PHYSICAL-GAUSSIAN-SP-SPEED-002 result

Status: **exact mechanical speed repair passed; decoded word still invalid**

The storage-optimized receiver reproduced the retained
`R2-PHYSICAL-GAUSSIAN-SP-001` calculation bit for bit on the authenticated
Red anchor. All posterior LLRs, directed Tanner-edge messages, conditional
channel LLRs, Gaussian natural parameters, mean, full covariance, scalar
diagnostics, CRC result and hard word matched after every one of 80 sweeps.

## What changed

The equations, 12-variable physical channel, observations, iteration count,
damping, check rule, certificate and stopping rule are unchanged. The Julia
implementation now:

- keeps old natural parameters, Cholesky storage and matrix-difference storage
  in one reusable workspace;
- uses `cholesky!` and `ldiv!` on caller-owned `12 x 12` buffers;
- performs Hermitian averaging and fixed-coordinate validation in place;
- checks CRC through a reusable framed-metric buffer rather than allocating a
  negated codeword and several temporary vectors on every sweep;
- computes each bit's bipolar `tanh` once per sweep and reuses unconditional
  QPSK symbol moments; and
- computes each incoming check-edge `tanh` once per check while preserving the
  reference product order for every outgoing exact sum-product message.

The small scalar temporaries remain compiler stack/register values. Dense
state that must survive kernel calls remains on the heap, but it is allocated
once per receiver call and reused rather than rebuilt in every sweep. A
`StaticArrays` rewrite was deliberately avoided for the 144-complex-entry
covariance because it would create register pressure without removing the
large, persistent receiver state.

## Validation

- The retained source suite passed 936/936 checks.
- The speed-specific suite passed 175/175 checks: 34 authenticated-geometry
  CRC comparisons, 109 raw per-sweep comparisons and 32 raw terminal-state
  comparisons.
- A forced multi-jitter Cholesky path matched the retained precision,
  information, mean, covariance and diagnostics bit for bit.
- On the full Red geometry, 80/80 sweeps passed the raw IEEE-754 comparison,
  including all 61,120 conditional likelihood evaluations per sweep.
- The complete retained and optimized receiver wrappers returned identical
  payload, posterior, messages, channel state and audit histories.

A three-pair, same-process microprofile measured zero heap bytes in the
optimized complete sweep versus 29,632 bytes in the retained sweep. Its
contention-robust median paired time improvement was 3.77%; the individual
phase timings were noisy and are not used as a standalone kernel-speed claim.

## Authenticated terminal timing

Case: `p05-snr10-red1-h1-f36`, 2,024 payload bits, 80 sweeps, Julia/BLAS/
FFTW/OpenMP each restricted to one thread, pinned to logical CPU 1.

| Measurement | Retained | Optimized | Change |
| --- | ---: | ---: | ---: |
| Complete receiver call | 7.258344006 s | 6.347369416 s | 12.55% lower |
| Joint solve | 7.038888931 s | 6.234036922 s | 11.43% lower |
| Per 1,000 payload bits | 3.586138343 s | 3.136052083 s | 12.55% lower |
| Allocated bytes | 43,124,072 | 32,397,888 | 24.87% lower |
| GC time | 0 s | 0 s | unchanged |

The optimized complete call is 1.1435 times as fast as the retained contended
diagnostic and saves 10,726,184 allocated bytes. This is a single diagnostic,
not a formal paired frame-time distribution. A2 was active on the selected
CPU's physical-core sibling and CAJODE occupied the other physical core during
the measurement.

## Scientific outcome and stop

The exact output is unchanged: status `iteration_limit`, syndrome weight
3,072, fixed coordinates valid, CRC false. Therefore 6.347 seconds is not the
time of a successful decoder. It also misses the prior execution gates of two
seconds per frame and one second per 1,000 payload bits. No BER curve or
campaign is authorized from this speed-only attempt.

The terminal evidence is under
`results/terminal_20261125T021354Z/`; `measurement.toml` contains the timing
and allocation receipt, and `equivalence/raw_per_sweep.toml` contains the
80-sweep comparison record. Two earlier runner-only failures are retained at
`results/terminal_20261125T020441Z/` and
`results/terminal_20261125T021116Z/`. They stopped before the timed call due to
an evidence-dictionary type and then a dynamic-module world-age lookup; neither
is a receiver result or timing sample.
