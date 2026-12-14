# Canonical input delivery needed for Acer N2048 H3

For jobs `DARIA-S2LOG-R12-N2048-H3-001` and `IRIS-BP-R12-N2048-H3-001`,
publish a new receiver-independent N2048 rate-1/2 H3 manifest and physical-array
bundle. Launch is user-authorized; input authentication and real preflight are
still pending. The pinned archived index contains no N2048 rate-1/2 cases, so
this must be explicitly registered as new experiment provenance.

Use frozen runtime source revision `d6f9d89390480658a077822fb8cd6b2b34f8322c`
and the exact three schema-2 configuration files copied in `../../configs`.
Their SHA256 pins are recorded in `../../fixtures.jl` and the dispatch queue.
Required geometry: N=2048, CP=512, n=12240/k=6120, three OFDM symbols,
payload bits p025=5804, p05=5492, p15=4268; known message pilot bits
300/612/1836. The graph digest measured here is
`8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39`.

Cover exactly 9024 cases in pilot/capture/SNR/frame order: pilots p025,p05,p15;
Red captures1-4; SNR0:2:30; frames1:47; hydrophone3. Existing case ID syntax is
`p025-snr00-red1-h3-f01`, but the enclosing registration must unambiguously
bind N2048, rate1/2 and the new experiment ID. Never reuse an N1024 registration.

Required published artifacts:

1. A manifest with all 9024 case IDs and five physical-array SHA256 values
   per case: payload, transmitted, replayed, noise and received. Include exact
   configuration/capture/graph identities, payload/noise seeds, capture snapshot,
   sample rate, reference power and noise power. Record any corrected waveform
   hash separately; both receivers will acquire the same physical received array.
2. The actual payload and signal bytes. The existing bundle convention is
   suitable: content-addressed `objects/<sha256>.bin`, binary UInt8 payload bits,
   little-endian ComplexF64 signals, one-dimensional column-major shape, explicit
   element and byte counts, and `cases/<id>.toml` metadata pinned by a completion
   manifest. Deduplicate identical objects without changing their bytes.
3. Exporter source commit and source closure, exact configuration and capture
   hashes, Julia/package/FFT provenance, case metadata hashes, and a statement
   that the exporter made zero production receiver solves. Publish independent
   manifest/completion/provenance pins and an archive hash in the Git handoff,
   along with downloadable release assets (split assets if necessary).
4. Offline validation evidence of exact coverage, object hashes, shapes, finite
   signals, binary payloads, correct noise/received construction and source pins.
   Do not derive expected hashes from an Acer reconstruction or certify the
   bundle only against hashes supplied inside that same unauthenticated bundle.

DARIA and IRIS on Acer will consume the identical pinned delivery. The existing
N1024 releases are not substitutes. Partial deliveries, if necessary, must name
their exact interval and must not be described as the complete 9024-case input
population. No Red production cases have been run by this N2048 preparation.

After delivery, Acer will complete the input consumer/controller registration,
authenticate two canonical preflight cases and their full lossless saved states,
measure N2048 memory and disk costs, and launch DARIA then IRIS under the
dispatch's one-worker/one-thread policy and 10 GiB disk reserve.
