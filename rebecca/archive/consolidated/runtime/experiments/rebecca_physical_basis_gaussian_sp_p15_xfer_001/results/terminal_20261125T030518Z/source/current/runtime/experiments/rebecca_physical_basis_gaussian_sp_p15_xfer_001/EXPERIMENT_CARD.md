# R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001

Status: **preregistered one-case protocol transfer; not launched**

This attempt is an explicit user-requested transfer of the unchanged
`R2-PHYSICAL-GAUSSIAN-SP-SPEED-002` implementation from five-percent to
fifteen-percent pilots. It is not a new receiver, accuracy repair, parameter
tuning exercise, or campaign authorization.

```text
attempt ID: R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001
mechanism fingerprint: unchanged 12-complex-variable delay-Doppler Gaussian channel belief, covariance-aware conditional likelihoods, and one persistent exact sum-product Tanner sweep per joint sweep
protocol fingerprint: n1024-p15 with 1,530 fixed coded-bit coordinates, equivalently 765 known QPSK pilot symbols or 153 per OFDM symbol; Red 1; hydrophone 1; frame 36; 10 dB; 1,004 payload bits; one Julia/BLAS/FFTW/OpenMP thread; CPU pinned
closest retained attempt: R2-PHYSICAL-GAUSSIAN-SP-SPEED-002
receiver-mechanism difference: none; the sole protocol change is the explicit transfer from p05 to p15, with the corresponding fixed-coordinate and payload-count changes
blocking observation addressed: none; the p05 invalid-word blocker is not addressed, so this is a noncausal protocol transfer requested explicitly by the user
predicted diagnostic change: more fixed coordinates and fewer unknown payload coordinates may change BER, syndrome, stopping time, and likelihood work; channel dimension remains twelve
anchor case and authenticated identity reference: p15-snr10-red1-h1-f36 from the frozen 9,024-case index; no receiver baseline or performance comparison is run
iteration and runtime budgets: at most 80 complete Gaussian/sum-product sweeps; 120 seconds per call; one untimed full warm-up followed by exactly one timed call
correctness, parity, and consistency gates: authenticated input hashes; finite complete output; unchanged mechanism audit; output durable before truth scoring; report raw BER even when parity or CRC is invalid
stop rule after failure: retain the terminal artifact and stop; no adjacent pilot, SNR, frame, basis, prior, damping, or iteration sweep
```

The strict scientific gate is one exact payload together with zero syndrome,
valid fixed coordinates, valid CRC, and a valid combined certificate. The
runner records `scientific_gate_passed = strict_accepted` and
`stop_required = !strict_accepted`. Execution status `completed` means only
that the authenticated call and scoring finished; it is not a scientific
pass.

## Frozen calculation

The runner must load the current retained speed implementation without
modifying it. The delay grid `[0, 2.5, 7, 10]`, Doppler grid
`[-0.5, 0, 0.5]`, full `12 x 12` proper-complex Gaussian covariance,
sum-product rule, damping, clipping, prior, precision jitter, initialization,
early certificate, and 80-sweep ceiling are unchanged.

The physical input must reproduce the exact frozen reference row:

- case `p15-snr10-red1-h1-f36`;
- snapshot 3415;
- payload seed 100040 and noise seed 10101040;
- configuration SHA-256
  `b9723183717cf0de4fb0ea54b9b3c2318fcdc87c9fd00072534e031e2dc995ef`;
- Red-1 capture SHA-256
  `09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45`;
- payload SHA-256
  `1d5555f0c3ae4fdff03aa7b46524c182302ebc688a3412d9995ecd556146022e`;
- corrected-waveform SHA-256
  `4308b0010089797c3badfb0e880e3a9b675fa4d53edbd2440fa70f638389b1e8`.

All registered intermediate physical hashes must also match before the
receiver is called.

## Timing and truth boundary

The runner performs one complete untimed call on the authenticated target
waveform to compile the full path. It then forces garbage collection outside
the measurement and performs exactly one complete timed call. The measured
return is first checked only for input-waveform immutability. The raw return,
trace, payload, and `@timed` record are then flushed to durable artifacts before
the outcome schema is validated or compared with the warm-up result. A
normalized validated snapshot is additional. Only after those steps is the
transmitted payload consulted to score the output.

The run records the single allowed logical CPU, its Linux `core_id`, physical
package, and `thread_siblings_list`. It also saves a process table and reports
processes whose instantaneous `PSR` lies on either hardware thread of that
physical core. This is a contention receipt at the measurement boundary, not
historical scheduler accounting.

The terminal report contains payload errors out of 1,004, BER, end-to-end and
solver time, seconds per 1,000 payload bits, allocations, garbage-collection
and compilation time, completed sweeps, syndrome weight, fixed-coordinate
validity, CRC validity, and the combined certificate. A numerically usable but
invalid word remains BER-eligible; packet certificates do not filter the BER.

## Claim boundary

This one frame is a transfer diagnostic, not a BER estimate for a population,
not a curve, and not evidence that more pilots repaired the receiver. No
waterfall or apples-to-apples campaign is authorized by this card.
