# Generate the N2048 rate-1/2 H2 test signals

Generate and register the physical arrays once. DARIA s2-log and IRIS-BP then
read the registered received samples, so the receiver comparison does not
depend on separate waveform or noise reconstruction inside either receiver.

This document is instructions only. It does not implement an exporter, generate
arrays, launch a receiver, or remove H2's
[launch hold](../../dispatch/rate12-20261214/acknowledgements/h2/launch-hold-20261214-001/README.md).
The user requested an explanation without generation. Publishing this guide
does not authorize generation. This is a new experiment, not a reconstruction
claimed to reproduce archived N2048 reference hashes.

## Available producer and commands

While this guide was being published, H2 added the
[N2048 producer and verifier](../../inputs/README.md) at
`97d36b24227e9c69e947edbeb8c0d5867ba9a624`. A new exporter therefore no longer
needs to be written from the N1024 template. Use the published N2048 entry
point below, after freezing its source and confirming generation authorization.
These are instructions for H2's Windows installation, not commands executed
by this publication. Run from `experiments/receiver-compatibility-n2048/inputs`:

```powershell
# Six physical input cases: two from each pilot, not receiver preflight.
python -B bundle.py generate --hydrophone 2 --sample --output C:\DARIA_N2048_SAMPLE

# The full 9,024-case H2 population, in a separate fresh directory.
python -B bundle.py generate --hydrophone 2 --output C:\DARIA_N2048_INPUTS_H2
```

The default package directory is `C:\DARIA_H23`; use the wrapper's `--package`
option if needed. Do not invoke the Julia file directly to bypass source and
capture checks. After generation, publish the pins from `pins.json` separately
from the bundle. Verify a delivered copy against those external pins:

```powershell
python -B bundle.py verify --output C:\DARIA_N2048_INPUTS_H2 --completion-sha HASH --provenance-sha HASH
```

Replace `HASH` with the externally registered completion and provenance
values. The sections below explain what the producer must construct and save.

## 1. Register the source, configurations and case population

Use frozen runtime source `d6f9d89390480658a077822fb8cd6b2b34f8322c` and the
three schema-2 files in [configs](../../configs). Pin the exporter implementation
and all executed source files before generation. Record the Julia version,
package environment, numerical-library versions and hashes of the Red capture
files. Use the original Red data; an N1024 input bundle is not a substitute.

Required geometry: N=2048, cyclic prefix 512, LDPC k=6120/n=12240 and three
OFDM symbols. Payload lengths are 5804, 5492 and 4268 bits for p025, p05 and
p15. The graph SHA256 is
`8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39`.

Enumerate exactly 9,024 cases in this order: pilots p025/p05/p15, Red captures
1-4, SNR 0:2:30, frames 1:47, with hydrophone 2. An example ID is
`p025-snr00-red1-h2-f01`. The enclosing manifest must explicitly identify
N2048, rate 1/2 and this experiment; the case ID alone does not identify N.

## 2. Construct each physical case without running a receiver

Use `CompatibleN2048Fixtures.configuration_context(runtime, pilot)` from
[fixtures.jl](../../fixtures.jl) to build the N2048 modem, graph and LFM
geometry. Set `record["population"]["hydrophone"] = 2` before calling the frozen
worker's `capture_context(...)`. That function selects the capture and computes
the 47 snapshot positions using the waveform length derived from this geometry.
Do not reuse N1024 snapshot positions or copied array-length assumptions.

Follow the physical construction in
[`reconstruct_rate12`](../../../receiver-compatibility-n1024/fixtures.jl):

```text
payload bits -> encoding and OFDM modulation -> LFM wrapping
             -> channel_input -> apply_capture at the registered snapshot
             -> modem_output -> add noise -> received samples
```

Use the frozen `gate_payload_seed` and `gate_noise_seed` functions. For the
configured seed 4, capture c and frame f, their H2 values are:

```julia
payload_seed = 4 + 100000*c + f
noise_seed   = 4 + 10000000 + 100000*c + 2000 + f
bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
# Obtain transmitted and replayed through the frozen modulation/replay calls.
unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
reference_power = mean(abs2, replayed)
noise_power = reference_power / 10.0^(Float64(snr_db) / 10.0)
noise = sqrt(noise_power) .* unit_noise
received = replayed + noise
```

These are construction fragments, not a runnable exporter. The seed does not
include SNR: scale the same unit-noise sequence across the SNR values. Retain
all five arrays explicitly. The legacy fixture's return value keeps the payload
and acquired waveform but does not retain all five upstream arrays.

The N2048 `authenticated_fixture` entry point deliberately refuses unregistered
reconstruction. Do not call the legacy `authenticated_fixture` as an N2048
shortcut: its configuration and payload guards are N1024-specific.

## 3. Export the arrays and their provenance

Save payload, transmitted, replayed, noise and received for every case. The
existing bundle convention uses `objects/<sha256>.bin`: UInt8 binary payload
bits and little-endian ComplexF64 signal bytes. Record shape, element count,
byte count and storage order. Identical objects may share one stored file.

Write `cases/<id>.toml` with the five array hashes and locations, seeds,
snapshot, sample rate, reference/noise powers, and configuration/capture/graph
identities. Write source provenance and a completion manifest that pins every
case metadata file. Hash the final archive and register its download location.
Record zero production receiver solves. If acquisition is checked during
validation, keep the corrected-waveform hash separate from the five upstream
array hashes.

The published N1024 H3 exporter is a storage/provenance template only. It
hardcodes N1024 configurations, H3 selection and a +3000 noise-seed offset,
plus historical expected hashes and case ranges. A new reviewed N2048/H2
exporter must replace those bindings; changing a filename is insufficient.
The newly published N2048 producer is the intended entry point, not that old
H3 script.

## 4. Verify and freeze the delivery before decoding

Validate exact coverage, source pins, saved-byte hashes, dimensions, finite
signals and binary payloads. Check the frozen modulation/replay construction,
snapshot selection, noise generation and `received == replayed + noise`.
Reading a hash supplied by a bundle does not by itself establish that the
bundle was produced by the registered source. Review the producer's source
closure and validate construction separately from the receiver consumers.

Because this is a new experiment, the initial reference hashes come from the
registered producer. Publish and freeze the reference manifest before either
receiver runs; neither receiver may replace those hashes with hashes of its own
reconstructed arrays. Both receivers must verify and read the registered
payload/transmitted/replayed/noise/received bytes.

Only after delivery and consumer/controller registration should H2 perform its
two-case receiver preflight, measure peak RSS and retained-state storage, and
set a bounded budget preserving at least 10 GiB free. Then run one worker and
one numerical thread: DARIA first, followed by IRIS. This guide does not claim
that any of these generation or receiver steps have been executed.
