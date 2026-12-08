# FIX-FAST-FULLC-ZERO-CELL-S10-01

## Classification

This is a one-cell protocol transfer of the frozen `FIX-FAST-FULLC-01`
receiver. It is not a new receiver, a parameter search, or a BER campaign.
The receiver source remains
`../fix_fast_fullc_01/fullc_nms_2pass.jl` without modification.

- Closest retained mechanism: `FIX-FAST-FULLC-01`.
- Closest retained protocol transfer: `FIX-FAST-FULLC-ZERO-CELL-01`,
  which tested the same Red-4/H1/p15 population at 30 dB.
- Causal mechanism difference: none. Only the authenticated evaluation
  protocol changes from the matched 30-dB Red-4 cell to its 10-dB cell.
- Frozen receiver-source SHA-256:
  `037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990`.

## Question

On the authenticated Red-4/H1 p15 cell at the lower 10-dB SNR, where the
matched DARIA control has zero payload-bit errors, does the unchanged FIX
receiver also produce zero payload-bit errors, and what is its warmed
per-frame decoding time?

The target-cell FIX outcome is unknown. The completed 30-dB transfer returned
zero errors and 47/47 strict successes on the otherwise matched population;
the original p05 Red-1 anchor returned one wrong payload bit with zero syndrome
and a false CRC. Neither result establishes the unchanged receiver's outcome
at 10 dB.

The preregistered diagnostic prediction is: if the prior failure was primarily
due to insufficient channel information, the p15/10-dB cell should reduce the
payload error count and may reach zero; if the unchanged two-fit/six-sweep
schedule is the limiting mechanism, errors or invalid packet certificates will
remain despite the easier control cell.

## Frozen cell

| Field | Frozen value |
| --- | --- |
| Recording | Red 4 |
| Hydrophone | 1 |
| Pilot configuration | `p15` (15%, 153 pilots per OFDM symbol) |
| SNR | 10 dB |
| Frames | 1 through 47, exactly once each |
| Payload bits per frame | 1,004 |
| Coded bits per frame | 10,200 |
| Fixed pilot coordinates | 1,530 |
| OFDM symbols | 5 |
| ICI half-width | 1 |
| Channel shape | `(3, 1024, 5)` |

The DARIA source table must contain exactly these 47 scored frames, zero
payload-bit errors, zero coded-bit errors, and 47/47 codeword-exact,
syndrome-valid, CRC-valid, and strict-success outcomes. Every physical-identity
field in that table must match the corresponding row in the frozen 9,024-case
reference index.

## Frozen provenance

- Frozen replay lock SHA-256:
  `9cac486b73496d8f34b3360203747bfd66d0084a60c82531a7386fd9cf08a5b2`
- Frozen reference index SHA-256:
  `535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19`
- Red-4 DARIA `frames.csv` SHA-256:
  `03da6aae54b43dd4ae3ea47996215f1681c11ec395dc6f9a0682727f7d737eaf`
- Red-4 capture SHA-256:
  `115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa`

The runner verifies all frozen-lock entries and records a broad current-source
closure before and after the transfer.

## Unchanged receiver mechanism

The transfer must retain the `FIX-FAST-FULLC-01` fingerprint:

- two cached robust temporal full-`C`, `K=1` channel solves;
- one persistent normalized-min-sum message state;
- three message sweeps before and at most three after the cavity refit, with no
  more than six normalized-min-sum sweeps in total;
- no more than two full-`C` channel solves per frame;
- normalized-min-sum factor `0.8`;
- one message rebase with retention `1.0`;
- no DARIA bit update, parity-polytope update, external decoder, fallback, or
  truth-dependent selection.

No receiver constants, schedule, initialization, pilot layout, or channel
regularization may be changed for this transfer.

## Execution protocol

1. Verify the frozen lock, reference index, DARIA table, capture, configuration,
   and complete 47-case roster before calling the receiver.
2. Reconstruct and hash-check all 47 corrected waveforms before the first
   receiver call.
3. Prepare one reusable p15 receiver plan.
4. Run one unscored compilation warm-up on a copy of frame 1. The warm-up is
   excluded from BER and timing aggregates.
5. Decode each authenticated frame once with one Julia thread, one BLAS thread,
   and one FFTW thread. Use the replay-derived noise power for that frame.
6. For every frame, durably write the raw outcome, trace, returned payload, and
   timing before comparing the returned payload with transmitted bits.
7. Keep BER eligibility separate from parity, known-coordinate, CRC, and strict
   packet certificates.

Per-case output is committed by an atomic staging-directory rename. A complete
cell requires 47 atomic, identity-matched, numerically valid, mechanism-valid,
BER-eligible cases.

## Preregistered outputs

- total payload errors and BER over `47 * 1004 = 47,188` payload bits;
- exact-payload frame count;
- zero-syndrome, CRC-valid, certificate-valid, and strict-packet counts;
- warmed mean, median, 95th-percentile, minimum, and maximum decode time;
- mean and median allocated bytes;
- source and frozen-input post-run integrity gates.

The former warmed runtime budget of 0.3 seconds per frame is retained as a
separate diagnostic. Accuracy on the complete cell is primary; exceeding the
timing budget does not change the payload-error measurement.

The accuracy comparison passes only if all 47 cases are eligible and the FIX
total is zero errors, matching the frozen DARIA zero-error control. A nonzero
FIX result is still a valid terminal scientific result; it does not authorize
tuning or an adjacent-cell run.

## Stop rule

Run this one frozen cell only. Do not alter the receiver or automatically run
another pilot ratio, SNR, recording, hydrophone, frame subset, or schedule.

## Terminal result (2026-11-25)

Status: the unchanged receiver passed the primary accuracy, strict-packet,
identity, numerical, and mechanism gates on the 10-dB cell. It returned zero
payload errors over all 47,188 bits. All 47 frames were BER-eligible,
payload-exact, zero-syndrome, fixed-coordinate-valid, CRC-valid,
certificate-valid, and strict packet successes, matching the authenticated
DARIA zero-error control.

The 47 warmed one-thread calls took 0.100759276--0.306016903 seconds per
frame, with mean 0.12243538014893617, median 0.114254053, and 95th percentile
0.1560235571 seconds. Frame 32 took 0.306016903 seconds with zero compilation,
recompilation, and garbage-collection time, so the preregistered requirement
that every frame be at most 0.3 seconds failed narrowly even though the
accuracy result remained valid. Mean normalized time was
0.12194758978977706 seconds per 1,000 payload bits, which also exceeds the
earlier aspirational 0.1-second/kbit target. Mean allocation was
113,357,571.0638298 bytes per frame.

Every frame performed two full-C channel solves, with one pattern build, one
symbolic analysis, two numeric factorizations, two linear solves, and one
numeric refill. Eighteen frames reached a valid certificate after two
normalized-min-sum sweeps and 29 after three; every frame remained valid after
the second channel solve and likelihood rebase, so no second-block message
sweep was needed. The largest relative stationarity residual across all 94
channel solves was 5.118593868574209e-16. DARIA bit/parity steps, external
decoder calls, fallbacks, truth-dependent selection, and parameter tuning were
all zero.

Authoritative artifacts are under
`results/cell_20261125T093820487Z/`. `aggregate.toml` SHA-256 is
`40a065ccbb917b453e02c00de726b9614b5da5afe1bc58b8a1fe4f24031700a5`;
`summary.toml` SHA-256 is
`ed6fe4f57afd8f4b77d096d32a5caebf8db0214a3fdf6d873e5c0db5de547c3b`;
and the unchanged receiver source SHA-256 remains
`037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990`.
No 12-dB or adjacent cell, tuning attempt, or wider campaign was launched.


