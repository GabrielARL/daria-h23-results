# N2048 physical input producer

This generates a new registered experiment from the frozen runtime at
`d6f9d89390480658a077822fb8cd6b2b34f8322c`. It requires no archived N2048
reference rows. The producer runs before receiver decoding; both DARIA and
IRIS must later load the same externally pinned physical arrays.

The generation path follows the frozen `reconstruct_frame` and prior canonical
exporter. For each pilot, Red capture and frame it constructs the seeded payload,
modulates it with the frozen Jade modem, wraps the two LFM chirps/guards, resamples
to the capture rate, applies the measured H2 channel at the scheduled snapshot,
then resamples to the modem rate. A separately seeded ComplexF64 Gaussian noise
vector is scaled to each SNR using the mean power of the full noiseless replay.
No receiver acquisition, solve, BER scoring or cost-function adjustment occurs.

Payload seed: `4 + 100000*capture + frame`.
Noise seed: `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
The same unit noise is reused across SNRs, as in the frozen replay.
Geometry is N2048, LDPC n12240/k6120, three symbols, and
p025/p05/p15 payloads 5804/5492/4268.

Run with the existing local Julia 1.12.6 installation and offline depot:

```powershell
python -B bundle.py generate --hydrophone 2 --sample --output C:\DARIA_N2048_SAMPLE
python -B bundle.py generate --hydrophone 2 --output C:\DARIA_N2048_INPUTS_H2
```

Use fresh output directories. The sample contains indices 1,2,3009,3010,6017,6018
(two cases from each pilot); it is not full population coverage. Generation
refuses to overwrite evidence, stops on errors, and preserves a 10 GiB reserve.
An output `STOP` file stops generation. No automatic retry is provided.

For installations with a separate existing Julia/depot, supply `--julia` and
`--depot` along with `--package`. The launcher validates those paths before
creating output, snapshots the scaffold campaign metadata and records the actual
runtime paths/binary hash. It uses one numerical thread with compiled modules
disabled and never installs packages. Use `--hydrophone 3` for H3. On Acer, the
user explicitly authorized local generation on 2026-12-14; use a new isolated
package and restore exact missing frozen sources there, keeping old runs intact.

The wrapper verifies all 196 installed frozen runtime files, exact configs and
the four capture hashes, and snapshots source bytes before starting Julia.
It checks those sources again after generation. `provenance.json` records the
source commit, actual source hashes, producer platform and selected population.
`objects/<sha256>.bin` holds deduplicated UInt8 payloads and little-endian
ComplexF64 signals. Receipts in `cases/` record dimensions, seeds, snapshots,
graph/config/capture hashes and all five array hashes. `reference.toml` provides
a consumer index; `completion.toml` pins all receipts.

The Python/NumPy verifier checks external completion/provenance pins, exact
coverage, all object hashes and dimensions, finite arrays, binary payloads,
received = replayed + noise, reference/noise power and shared noise across SNRs.
It uses no Julia decoding code. Pin `pins.json` in a Git handoff before decoding;
an untrusted bundle's self-reported hashes alone do not establish authenticity.
Consumers can verify offline:

```powershell
python -B bundle.py verify --output C:\DARIA_N2048_INPUTS_H2 --completion-sha HASH --provenance-sha HASH
```

These are newly generated physical inputs, not a claim of matching absent
archived results or bit-identical replay across operating systems. Cross-host
comparisons use the saved bytes. Input-generation success does not replace the
separate two-case receiver state/RSS preflight required before the campaign.
