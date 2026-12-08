# R3-JADE-RED1H3-BER-001

## Authorization and start prerequisite

Approval `APP-RED1H3-BER-01` records the user's 2026-10-19 instruction to
start all Red 1, hydrophone 3 receiver evaluations after hydrophone 2 is
complete. This is the first JADE hydrophone-3 attempt; it has no failed JADE
predecessor contract.

No hydrophone-3 Red capture is opened until the completed hydrophone-2 CAJODE
and JADE aggregate receipts authenticate by their registered SHA-256 digests.
The same prerequisite is checked again after acquiring the shared nonblocking
Route-3 lock and before every JADE hydrophone-3 shard begins.

## Historical evidence and Linux replay boundary

The five historical hydrophone-3 baseline jobs ran with Julia 1.12.6 on
Windows. Their saved configurations, Red 1 capture identity, hydrophone,
snapshot schedule, payload and noise seeds, payload lengths, pilot layouts,
LDPC code, and SNR grid define the registered cases. The historical Standard
rows contain exactly 752 cases per pilot ratio and provide the expected
payload and acquisition identities.

Platform-dependent floating-point calculations do not require byte equality
between historical Windows waveforms and new Linux waveforms. Historical
waveform hashes remain audit fields. Before any JADE case receipt is written,
the gate under the JADE result root invokes the frozen shared hydrophone-3
reconstruction path and independently reconstructs frame 1 at 0 dB for every
pilot ratio on Linux. It checks the registered payload, transmitted waveform,
replayed signal, noise, received signal, corrected samples, snapshot,
acquisition result, and reference power. The gate rejects missing pilots,
duplicate pilot identifiers, extra or missing fields, and any changed value.

The JADE gate writes only under the JADE result root. It consumes no
hydrophone-3 CAJODE result artifact and does not read or wait for any
hydrophone-3 CAJODE gate, anchor, case, shard, or aggregate receipt. It binds
the frozen shared reconstruction runner's source hash and invokes that code
directly. The only completed CAJODE result it authenticates is the
hydrophone-2 start prerequisite named above. JADE and CAJODE therefore
establish their hydrophone-3 input gates independently from the shared frozen
case definition and registered Linux canary values.

All capture verification, capture loading, waveform reconstruction, and
decoder execution occur while `/tmp/jadejcade-r3-exclusive.lock` is held.
Opening Red data without that lock is a terminal integrity error.

## Frozen receiver scope

- Receiver: the frozen `jade_bp` reporting control.
- Channel: Red 1, hydrophone 3.
- FFT length and code rate: 1024 and 1/4.
- Pilot ratios: 2.5%, 5%, 7.5%, 12%, and 15%.
- Specified SNR: 0, 2, ..., 30 dB. It is replayed-signal sample power divided
  by expected added-noise power, not Eb/N0.
- Frames: all 47 one-second frames at every pilot-ratio/SNR point.
- Total receiver evaluations: 5 x 16 x 47 = 3,760.
- No BER-based early stopping, frame subsampling, or case replacement.

The only decoder call is the frozen reporting control:

```julia
degree_decode("jade_bp", context.jade, payload, copy(corrected), settings)
```

The run uses Julia 1.12.6 with startup files disabled and one Julia, BLAS, and
FFTW thread. Cases are serial because the receiver context is mutable.

## Durable output and stopping rule

Results are written outside the source checkout under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red1h3-ber-001`.
Every completed case has an atomic TOML receipt. On restart, an authenticated
completion is skipped; a missing case is run. An invalid receipt, provenance
difference, canary difference, acquisition failure, changed decoder input,
nonfinite decoder output, or unexpected exception stops the run without
inventing a BER value.

The aggregate is admissible only after all 3,760 receipts authenticate and
each pilot/SNR cell contains exactly 47 decoded payloads. Information BER is
the sum of payload-bit errors divided by the sum of decoded payload bits in the
cell. A zero-error cell remains numerically zero; any logarithmic display
position is identified separately and is not a measured nonzero BER.
