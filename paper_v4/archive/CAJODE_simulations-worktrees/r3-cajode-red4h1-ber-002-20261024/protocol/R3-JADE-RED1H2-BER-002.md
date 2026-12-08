# R3-JADE-RED1H2-BER-002

## Authorization and predecessor

Approval `APP-RED1H2-BER-01` is the user's 2026-10-19 instruction to start
the missing Red 1, hydrophone 2 evaluations needed for the five pilot-ratio
BER-versus-SNR panels.

Attempt `R3-JADE-RED1H2-BER-001` completed only its static preflight and wrote
one manifest. It wrote no measured case receipt. Its frozen manifest has SHA-256
`4cb0d5040dd75b8b54240ff55e2d92d891f6fc22c4543fdf7974e58c41348a94`
and records source commit
`62ee4c20bbb06ea55af0ded0c447fdf0c08ab291`. That attempt required Linux
floating-point waveform hashes to equal hashes produced by the historical
Windows baseline jobs. The first CAJODE reconstruction exposed that this byte
identity does not hold: the payload hash agrees, but the transmitted-waveform
hash differs before channel replay. Attempt 001 is therefore preserved as a
preflight-only predecessor and is not continued or used as BER evidence.

## Cross-platform replay boundary

The historical hydrophone-2 baseline jobs ran with Julia 1.12.6 on Windows.
Their five saved configurations, Red 1 capture, capture snapshot, payload seed,
noise seed, payload bits, pilot layout, and LDPC code identity remain the
scientific case definition. The saved configuration files use Windows line
endings; after line-ending normalization, each file equals its frozen Git blob.
The archived source hashes likewise equal the Windows-line-ending projections
of the frozen source blobs. The transmitter and replay calculations have the
same source and configuration semantics on Linux, but platform-dependent
floating-point results make their byte hashes different.

Before any measured case receipt is written, attempt 002 must authenticate:

- the complete, manifest-only result tree of JADE attempt 001;
- all five historical `frames.csv` files and their 752 Standard rows;
- the per-pilot configuration identities and their normalized Git blobs;
- the source-blob and historical line-ending projections;
- the Red 1 capture SHA-256, hydrophone number, snapshot schedule, payload and
  noise seed rules, payload hashes, pilot layouts, and LDPC code identity; and
- one frozen Linux reconstruction canary at frame 1 and 0 dB for each pilot
  ratio, including payload, transmitted-waveform, replayed-signal, added-noise,
  received-signal, and corrected-sample hashes.

The historical Windows waveform hashes remain in every case record as
`historical_baseline_*` audit metadata. They are not asserted equal to the new
Linux hashes. A JADE-owned input gate recomputes and asserts the exact live
hashes for the five registered canary cases. Every measured case binds that
gate receipt and records its own live hashes. JADE does not read or wait for a
CAJODE result receipt; the two receivers independently authenticate the frozen
case definition and Linux canary set.

The five pilot ratios require five configuration files because their payload
lengths and fixed pilot coordinates differ. Hydrophone 2 does not require a
separate implementation: it selects receiver channel 2 from the same Red 1
capture and changes the registered noise seed.

## Frozen receiver scope

- Receiver: the frozen `jade_bp` reporting control.
- Channel: Red 1, hydrophone 2.
- FFT length and code rate: 1024 and 1/4.
- Pilot ratios: 2.5%, 5%, 7.5%, 12%, and 15%.
- Specified SNR: 0, 2, ..., 30 dB. It is replayed-signal sample power divided
  by expected added-noise power, not Eb/N0.
- Frames: all 47 one-second frames at every pilot-ratio/SNR point.
- Total receiver evaluations: 5 x 16 x 47 = 3,760.
- No BER-based early stopping, frame subsampling, or case replacement.

The only decode call is the frozen reporting control:

```julia
degree_decode("jade_bp", context.jade, payload, copy(corrected), settings)
```

The run uses Julia 1.12.6 with startup files disabled and one Julia, BLAS, and
FFTW thread. Cases are evaluated serially because the receiver context is
mutable.

## Durable output and stopping rule

Results are written outside the source checkout under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red1h2-ber-002`.
Every completed case has an atomic TOML receipt. On restart, an authenticated
completion is skipped; a missing case is run. An invalid receipt, provenance
difference, canary difference, acquisition failure, changed decoder input,
nonfinite decoder output, or unexpected exception stops the run without
inventing a BER value.

The JADE input gate runs before the attempt manifest is created and before any
decoder call or measured case receipt. It records that all five Red 1,
hydrophone 2 canaries were reconstructed while decoder calls were forbidden.

The aggregate is admissible only after all 3,760 receipts authenticate and
each pilot/SNR cell contains exactly 47 decoded payloads. Information BER is
the sum of payload-bit errors divided by the sum of decoded payload bits in the
cell. A zero-error cell remains numerically zero; any logarithmic display
position is identified separately and is not a measured nonzero BER.
