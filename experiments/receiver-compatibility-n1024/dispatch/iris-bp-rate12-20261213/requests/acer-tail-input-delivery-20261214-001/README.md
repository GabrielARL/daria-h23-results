# Canonical delivery needed for Acer IRIS H3

Acer completed H3 N=1024, code rate 1/2, cases 1-6000. Preserve that execution
and its states (run SHA 572af9c7dea5a9f3129dd352ece8e811e400abe35d9a79e60283bcc3179a3919). The user requested launching the remaining
3024 cases and explicitly asked that these requirements be pushed in the
commit message. Case 6000 must not run twice. No tail cases have launched.

NEEDED FIRST: IRIS-R12-H3-002, cases 6001-8272 (2272 cases).
On the pinned canonical producer, export the payload, transmitted, noiseless
replayed, added-noise and received arrays against the EXISTING independent
five-field expectations. Produce inputs only; no receiver solve is requested.
The exact IDs, seeds, snapshots, configuration hashes and five expected hashes
are already committed at:
experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests/cases-6001-8272/canonical-input-request.toml
Request SHA-256: cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f
Current independent H3 reference export SHA-256: 70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d
Publish this delivery first if the final 752 references need more time.

NEEDED NEXT: IRIS-R12-H3-003, cases 8273-9024 (752 cases).
These are p15/Red4/H3, SNR 0:2:30, frames 1:47. The archived independent
reference rows are missing. Obtain and register those five-field reference
hashes with independent configuration/graph/capture/source/runtime provenance,
then export and verify their canonical physical arrays. Do not certify an
export against reference hashes generated from that same export. Missing IDs:
experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests/cases-8273-9024/independent-reference-request.json
Request SHA-256: c00a77523a072d7d253c548df023d554a4d0d89f6884c99350e7e42960d08a87

DELIVER: a separate immutable input-only bundle for each range, with lossless
object bytes, per-case metadata, completion.toml, source-provenance.toml,
request/completion/provenance SHA-256 pins, archive checksum, exact coverage
and five-hash verification receipt, and offline verification instructions.
Use UInt8 binary payload and little-endian ComplexF64 signal arrays, preserving
actual dimensions and column-major storage. Corrected receiver waveforms are
reacquired locally; do not substitute them for the five canonical fields.
Publish downloadable GitHub release assets plus their exact immutable pins
and commit the handoff. Keep the original 6000-case bundle unchanged.

The current source 4605e5f283b317c1ab4cb9000f0466257a290995 input adapter hard-pins the 6000-case bundle.
An extra directory alone cannot be admitted. Supply the new independent
reference/input pins and provenance so Acer can implement and test a separate
immutable loader/reference registration, or provide that scoped source update.
Preserve receiver algorithms, legacy likelihood, native strict stopping and
at most four BP calls of eight iterations; do not replace expected hashes to
make a Windows-generated waveform pass.

After delivery Acer will verify the artifacts, authenticate the completed
predecessor and released locks, stage an offline runner, pass native tests
and a two-case full raw/BP equivalence and lossless-state preflight, then
launch each queued range in its own output, reusing its preflight cases.
One worker/thread initially, 10 GiB disk reserve plus measured output margin,
all rejection outcomes retained, and no silent failed-execution retry.
This commit requests prerequisites; it does not claim a tail launch.

Existing exact request files: https://github.com/GabrielARL/daria-h23-results/tree/235207ee49731fc5996e2cafacc7797c83a5cce3/experiments/receiver-compatibility-n1024/dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests
