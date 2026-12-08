# R2-PHYSICAL-GAUSSIAN-SP-SPEED-002

Status: **preregistered mechanical implementation-speed repair**

This attempt may change only how Julia stores and evaluates the calculation.
It may not change what the receiver computes. It is not a new receiver,
channel model, solver, decoding schedule, or scientific attempt.

## Registered question and claim boundary

Can the exact `R2-PHYSICAL-GAUSSIAN-SP-001` calculation be made faster by
removing avoidable heap allocation, reusing workspaces, and using fixed-size
stack-like storage for small temporaries, while preserving every computed
state bit for bit?

This optimization cannot repair the retained receiver's decoding failure.
The source attempt ended after 80 sweeps with syndrome weight 3,072 and an
invalid CRC. A faster reproduction of that same invalid output is only an
execution result; it is not decoding evidence and cannot authorize a BER
curve.

```text
attempt ID: R2-PHYSICAL-GAUSSIAN-SP-SPEED-002
classification: exact mechanical implementation optimization of R2-PHYSICAL-GAUSSIAN-SP-001
closest retained attempt: R2-PHYSICAL-GAUSSIAN-SP-001
retained blocker: 7.258344006 seconds, 43,124,072 allocated bytes, 80 sweeps, syndrome weight 3,072, invalid CRC
only causal difference: type-stable preallocated Julia storage and allocation-free or allocation-reduced kernels that preserve the original operation order and Float64 results bit for bit
predicted diagnostic change: fewer allocated bytes and lower complete-call time, with exactly the same posterior, directed messages, channel mean, channel covariance, trace, and hard word
```

## Frozen scientific calculation

The following are inherited unchanged from
`R2-PHYSICAL-GAUSSIAN-SP-001` and are not tuning variables:

- the four-delay by three-Doppler basis and all twelve proper-complex Gaussian
  channel variables;
- the prior, full `12 x 12` covariance, natural-parameter equations,
  conditional-Gaussian channel LLR, and exact sum-product check update;
- the coded-message and channel damping, LLR clipping, precision jitter,
  Cholesky retry rule, initialization, rebase operation, certificate, and
  stopping rule;
- exactly 80 complete Gaussian-channel plus Tanner-graph sum-product sweeps;
- all carrier, OFDM, LDPC, fixed-coordinate, payload-reconstruction, and CRC
  conventions; and
- the authenticated input `p05-snr10-red1-h1-f36`: n1024-p05, Red 1,
  hydrophone 1, frame 36, specified SNR 10 dB, and 2,024 payload bits.

The candidate must use the same source input bytes and the same receiver
options as the retained terminal call. No basis, prior, tolerance, damping,
iteration, acquisition, or frame option may be changed after profiling.

## Permitted implementation changes

The retained implementation is first profiled after a full warm-up. Changes
must target allocation sites observed in that profile. Permitted mechanical
changes include:

- replacing temporary vectors, matrices, views, tuples, generators, closures,
  and comprehensions with concrete reusable workspaces;
- changing non-mutating helper calls to mutating kernels with caller-owned
  output buffers;
- hoisting loop-invariant dimensions, indices, conjugates, and basis metadata;
- using concrete field types and fixed-size stack-like storage for genuinely
  small local temporaries when escape analysis permits it; and
- traversing existing arrays directly when the scalar operation sequence and
  IEEE-754 result remain unchanged.

The candidate may not use `@fastmath`, reduced precision, altered reduction
order, a diagonal or approximate covariance, a point channel, fewer
observations, fewer checks, fewer sweeps, early exit, batching that changes
rounding, additional threads, a GPU, normalized min-sum, an external decoder,
truth selection, a list, an oracle, or a fallback word. Garbage-collection
suppression is not an algorithmic speed repair and is not an accepted causal
change.

## Bit-for-bit equivalence gate

Equivalence is tested before any candidate timing is retained. The frozen
reference and optimized candidate must start from independently initialized
copies of the same fixtures and archived Red input. Raw IEEE-754 storage, not
only numerical tolerances, must agree for:

1. every coded-bit posterior LLR after every sweep;
2. every directed variable-to-check and check-to-variable message after every
   sweep;
3. the Gaussian precision and information state, channel mean, and full
   channel covariance after every sweep;
4. the conditional channel LLR vector and all retained scalar trace values;
5. completed-sweep count, terminal status, syndrome, fixed-coordinate result,
   CRC result, audit counters, and reconstructed hard word.

The same comparison is required in the deterministic unit tests and on the
authenticated 80-sweep Red anchor. Any differing Float64 bit pattern, NaN,
audit count, message, posterior, channel state, or hard bit is a failed exact
optimization. The candidate is then retained as a failed implementation
attempt and is not timed.

## Allocation and timing protocol

After the equivalence gate passes:

1. run one complete untimed candidate warm-up;
2. force garbage collection outside the timed region;
3. run exactly one complete 80-sweep candidate call in the current contended
   host environment, pinned to one disclosed logical CPU with one Julia,
   BLAS, FFTW, and OMP thread; and
4. retain complete-call elapsed time, solver time, allocated bytes,
   allocation count when available, garbage-collection time, CPU affinity,
   active competing jobs, source hashes, and profile summaries.

The historical 7.258344006-second result was itself a single contended call.
It is context, not an uncontended performance limit or a formal paired speed
ratio. The primary mechanical gate is a strict reduction from 43,124,072
allocated bytes. A speed success additionally requires the one warmed
candidate diagnostic to be below 7.258344006 seconds, with the contention
limitation stated beside the result. Neither result may be described as the
time of a successful decoder because the frozen hard output is invalid.

## Stop rule

Stop after the first terminal equivalence or timing artifact. Do not change
the equations or receiver options to recover decoding, and do not run another
frame, SNR, pilot fraction, capture, hydrophone, basis, prior, damping value,
or iteration budget under this attempt ID. There is **no curve launch** from
this speed-only attempt, even if the allocation and timing gates pass.
