# R3-JADE-RED2H2-BER-001

## Authorization and continuation gate

Approval `APP-RED2H2-BER-01` records the user's 2026-10-19 instruction to
prepare and queue the Red 2, hydrophone 2 receiver evaluations after both Red
2, hydrophone 1 campaigns complete. This is the first current `jade_bp`
Red2/H2 attempt. It has no earlier JADE Red2/H2 result tree that may be reused.

No production preflight, input gate, manifest, case, or aggregate receipt may
be written until the completed Red2/H1 CAJODE and JADE aggregate receipts
authenticate by registered SHA-256 digests. Both digest constants are
deliberately `UNREGISTERED` while H1 is active. The common predecessor check
therefore fails before the JADE result root is created. After registration,
the same check runs before acquiring the shared Route-3 lock, again while the
lock is held, and before every JADE shard begins.

In this protocol, CAJODE, JADE, Route-3, `no-Red`, and `canary` are
project-defined software and experiment-control labels; they are not names
adopted from the communication literature.

## Canonical evidence and Linux reconstruction gate

The five historical Red2/H2 Standard jobs ran with Julia 1.12.6 on
`x86_64-w64-mingw32`. Their saved configurations, Red 2 capture identity,
hydrophone, snapshot schedule, payload and noise seeds, payload lengths, pilot
layouts, LDPC code, and SNR grid define the registered cases. The frozen
Standard rows contain exactly 752 cases per pilot ratio and provide the
expected payload, seed, snapshot, and acquisition-schedule identities.

Before any JADE case receipt is written, the input gate under the JADE result
root invokes the frozen shared Red2/H2 reconstruction path and independently
reconstructs frame 1 at 0 dB for every pilot ratio. It checks the registered
payload, transmitted waveform, replayed signal, noise, received signal,
the `corrected` signal field that would be passed to the decoder, snapshot,
acquisition result, and reference power. The gate rejects missing pilots,
duplicate pilot identifiers, extra or missing fields, and any changed value.
No decoder is called by this gate.

The JADE gate writes only under the JADE result root. It consumes no Red2/H2
CAJODE result artifact and does not read or wait for any Red2/H2 CAJODE gate,
anchor, case, shard, aggregate, or completion receipt. It binds the frozen
shared reconstruction runner's source hash and invokes that source directly.
The only earlier CAJODE result authenticated by this JADE control is the
Red2/H1 completion prerequisite. JADE and CAJODE therefore establish their
Red2/H2 input gates independently from the shared frozen case definition and
registered Linux canary values.

All capture verification, capture loading, waveform reconstruction, and
decoder execution occur while `/tmp/jadejcade-r3-exclusive.lock` is held.
Opening Red data without that lock is a terminal integrity error.

## Frozen receiver scope

- Receiver: the frozen `jade_bp` reporting control.
- Channel: Red 2, hydrophone 2.
- FFT length and code rate: 1024 and 1/4.
- Pilot ratios: 2.5%, 5%, 7.5%, 12%, and 15%.
- Specified SNR: 0, 2, ..., 30 dB. It is the mean sample power of the replayed
  signal divided by the noise power, not Eb/N0.
- Frames: all 47 frames (one second per frame) at every pilot-ratio/SNR point.
- Total receiver evaluations: 5 x 16 x 47 = 3,760.
- The run does not stop after observing the current BER, no frame is omitted,
  and no case is replaced.

The only decoder call is the frozen reporting control:

```julia
degree_decode("jade_bp", context.jade, payload, copy(corrected), settings)
```

The run uses Julia 1.12.6 with startup files disabled and one Julia, BLAS, and
FFTW thread. Cases are serial because the receiver context is mutable.

## Durable output and stopping rule

Results are isolated outside the source checkout under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red2h2-ber-001`.
Every completed case has an atomic TOML receipt. On restart, an authenticated
completion is skipped and a missing case is run. An invalid receipt,
provenance difference, canary difference, acquisition failure, changed decoder
input, nonfinite decoder output, or unexpected exception stops the run without
inventing a BER value.

The aggregate is admissible only after all 3,760 receipts authenticate and
each pilot/SNR cell contains exactly 47 decoded payloads. Information BER is
the sum of bit errors in the information bits divided by the total decoded
information bits in the cell. A zero-error cell remains numerically zero; any
logarithmic display position is identified separately and is not a measured
nonzero BER.
