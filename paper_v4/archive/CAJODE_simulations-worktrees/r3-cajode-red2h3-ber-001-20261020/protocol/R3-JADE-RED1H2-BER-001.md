# R3-JADE-RED1H2-BER-001

## Authorization and purpose

Approval `APP-RED1H2-BER-01` is the user's 2026-10-19 instruction to start the
missing Red 1, hydrophone 2 evaluations needed for the five pilot-ratio
BER-versus-SNR panels. This attempt measures a new, complete JADE control on
the same frozen packet and received-signal identities used by the Standard,
Partial FFT, and separately executed CAJODE evaluations.

## Frozen scope

- Receiver: the frozen `jade_bp` reporting control.
- Channel: Red 1, hydrophone 2.
- FFT length and code rate: 1024 and 1/4.
- Pilot ratios: 2.5%, 5%, 7.5%, 12%, and 15%.
- Specified SNR: 0, 2, ..., 30 dB. It is replayed-signal sample power divided
  by expected added-noise power, not Eb/N0.
- Frames: all 47 one-second frames at every pilot-ratio/SNR point.
- Total receiver evaluations: 5 x 16 x 47 = 3,760.
- No BER-based early stopping, frame subsampling, or case replacement.

## Input and implementation identity

Each case is reconstructed by `scripts/run_cajode.jl` from the payload seed,
Red 1 capture snapshot, replay, hydrophone-2 noise seed, and acquisition path
bound by the frozen Standard `frames.csv` for that pilot ratio. Before JADE is
called, reconstruction checks the payload, transmitted waveform, replay,
added noise, and raw received-signal hashes against the corresponding Standard
row. The resulting corrected waveform hash is recorded and the decoder input
is checked for mutation.

This attempt does not read or wait for CAJODE result receipts. The JADE and
CAJODE campaigns therefore can be executed independently. Their completed
case records must be paired afterward by case ID and compared at least through
the frozen raw-input hashes; corrected-sample hashes are also compared when
both receivers used the same reconstruction and acquisition implementation.

The only decode call is the frozen reporting control:

```julia
degree_decode("jade_bp", context.jade, payload, copy(corrected), settings)
```

The runner, protocol, clean Git commit, Julia version, frozen baseline file
hashes, reconstruction runner, and environment manifest are bound into the
execution identity. The run uses Julia 1.12.6 with startup files disabled and
one Julia, BLAS, and FFTW thread. Cases are evaluated serially because the
receiver context is mutable.

## Durable output and stopping rule

Results are written outside the source checkout under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red1h2-ber-001`.
Every completed case has an atomic TOML receipt. On restart, an authenticated
completion is skipped; a missing case is run. An invalid receipt, frozen-input
difference, acquisition failure, changed decoder input, nonfinite decoder
output, or unexpected exception stops the run without inventing a BER value.

The aggregate is admissible only after all 3,760 receipts authenticate and
each pilot/SNR cell contains exactly 47 decoded payloads. Information BER is
the sum of payload-bit errors divided by the sum of decoded payload bits in
the cell. A zero-error cell remains numerically zero; any logarithmic display
position is identified separately and is not a measured nonzero BER.
