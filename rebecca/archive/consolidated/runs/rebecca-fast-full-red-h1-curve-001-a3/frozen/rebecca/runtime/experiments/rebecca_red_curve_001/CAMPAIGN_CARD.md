# REBECCA-RED-CURVE-001

Status: harness prepared; no receiver cases launched.

## Classification

This is a descriptive population transfer of the selected REBECCA
implementation.  It is not a new receiver route, objective, solver, or name.
The decoder attempt ID, entrypoint, complete source closure, speed receipt, and
environment are selected and frozen only when `prepare_campaign.jl` is run.

The closest retained attempts are `RUN-REBECCA-RED-ANCHOR-01`,
`R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001`, and
`R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002`.  The last of these was exact but
missed the launch-speed gate, so it does not authorize this campaign.  A new
speed receipt must show either less than 2.0 seconds per authenticated frame or
less than 1.0 second per 1,000 payload bits, and its complete recorded source
closure must match the source being frozen.

## Mechanism fingerprint

The mechanism is intentionally unresolved in this harness.  Preparation binds
these fields before any case can run:

- decoder attempt ID;
- decoder source file, module, and entrypoint symbol;
- warm-up symbol and receiver-call time limit;
- complete runtime source hashes and Julia environment;
- maximum permitted BP, normalized-min-sum, and decoder-derivative counters;
- the selected speed receipt and the receipt's source hashes.

The speed receipt must include every live runtime `src/**/*.jl` file.  This
prevents an anchor timed against an incomplete package-source closure from
authorizing a different frozen campaign implementation.

The worker calls the selected entrypoint with a fresh modem object for every
case.  No truth bits are passed to the receiver.  The returned payload and
trace are made durable before truth is used for scoring.  A timed-out,
numerically invalid, malformed, or audit-failing output is retained but is not
silently inserted into a completed BER cell.  A usable full-length word enters
BER even when its parity, known-bit, or CRC certificate fails; certificate
validity and strict packet acceptance remain separate reported metrics.

## Protocol fingerprint

- Configurations: `n1024-p025`, `n1024-p05`, and `n1024-p15`.
- Pilot fractions: 2.5, 5, and 15 percent.
- Captures: Red 1 through Red 4.
- Hydrophone: 1.
- SNR: `0:2:30` dB.
- Frames: `1:47`.
- Population: `3 * 4 * 16 * 47 = 9,024` candidate cases.
- Payload seed: `seed + 100000 * capture + frame`.
- Noise seed: `seed + 10000000 + 100000 * capture + 1000 * hydrophone + frame`.
- Replay and two-arrival acquisition: the frozen `run_paper_graph.jl`
  conventions and frozen Sonique support commit.
- One Julia thread and one thread for every supported BLAS, FFTW, OpenMP, MKL,
  BLIS, Accelerate, and NumExpr backend per worker; dynamic OpenMP/MKL teams
  are disabled.
- Each worker performs one generated clean full-receiver call before measured
  cases; its trace and timing are retained as compilation-warm-up evidence and
  never enter the BER tables.
- Each case is written to a private staging directory and atomically renamed
  only after its completion receipt is durable.

## Apples-to-apples identity gate

The historical CORAL and DARIA/CAJODE tables cover all 9,024 requested
coordinates.  Before preparation, `build_reference_index.py` requires exactly
one CORAL row and one DARIA row per coordinate and requires equality of:

- snapshot, payload seed, noise seed, and payload-bit count;
- payload, transmitted-waveform, replayed-waveform, added-noise,
  raw-received, and corrected-sample SHA-256 values.

The worker reconstructs every case and checks every one of those values before
calling REBECCA.  A mismatch is an input-identity failure, not a decoder
result.  The four retained DARIA frame tables are pinned at SHA-256 values:

- Red 1: `6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`;
- Red 2: `257cdede8b78235f60b81b24b7eb953326d5d262c57e17af28a80a6fb4c70c4a`;
- Red 3: `75da3b4ba4a1246e500a29a29bddc227a235a076a99e673bd5716ac61a912500`;
- Red 4: `03da6aae54b43dd4ae3ea47996215f1681c11ec395dc6f9a0682727f7d737eaf`.

## Integrity, aggregation, and stop rules

- Preparation refuses an existing output directory and makes the frozen tree
  read-only.
- Every worker validates the complete frozen-source hash lock before and after
  its shard.
- Resume skips only case directories with a valid completion receipt and
  matching artifact hashes.
- Aggregation reports all failures and emits BER only for a cell containing 47
  eligible cases.  It never changes the denominator or substitutes an older
  result.
- A complete campaign requires 9,024 valid per-case completion receipts and a
  still-valid frozen-source lock.
- No case may run until the speed receipt and source-identity gate pass.
- No scientific case was run while constructing this harness.

