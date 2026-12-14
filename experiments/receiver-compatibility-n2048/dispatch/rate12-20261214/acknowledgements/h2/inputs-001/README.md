# H2 N2048 inputs generated and verified

The H2 input-generation hold is resolved for the full 9,024-case population.
This host generated the new dataset under the H2 chat's prior launch requests.
No receiver campaign has launched, and these are not BER results.

Producer: `97d36b24227e9c69e947edbeb8c0d5867ba9a624` on `DESKTOP-BIIAJA2`,
using 196 verified runtime files pinned to
`d6f9d89390480658a077822fb8cd6b2b34f8322c`, the exact schema-2 configs,
and the four hash-verified Red captures. Actual source bytes are preserved in
the source snapshot and provenance. Julia 1.12.6, one numerical thread,
offline mode. Geometry N2048, LDPC n12240/k6120, three OFDM symbols.

The local physical bundle is `C:\DARIA_N2048_INPUTS_H2_20261214_001`.
It contains all five physical arrays for every case, deduplicated into
19,740 objects totaling 3,067,173,888 bytes (2.86 GiB). Both receivers must
consume these same saved arrays using the externally published `pins.json`.
The physical objects are retained locally; they have not been uploaded to Git.

All 9,024 cases passed independent Python/NumPy coverage, hash, shape,
finite-array, binary-payload, signal-addition, reference-power, noise-power
and cross-SNR noise checks. All six repeated sample cases across three pilots
matched byte-for-byte. Tampered objects, foreign geometry and wrong external
completion pins were rejected in tests. The registration helper independently
reverified the complete bundle before packaging this handoff.

Generation and the initial full verification took 613 seconds. The producer
performed zero acquisition/receiver solves. This is a new experiment input
registration, with no archived-equivalence claim and no cost-function changes.

`completion.toml.gz` pins every case receipt; `reference.toml.gz` is the
receiver-independent input index. Decompress without text conversion to obtain
the exact hashes in `pins.json`. `receipts-and-source.tar.gz` contains all case
receipts and source snapshots; `registration.json` pins these publication files.

Remaining before receiver launch: finish and freeze the authenticated input
consumer and bounded worker/controller; register host/source/config/input/output
bindings; run the two-case receiver preflight with full state readback, measure
RSS and state storage, and set a budget preserving 10 GiB free. Then run DARIA
s2-log followed by IRIS-BP. The initial queue JSON remains a historical queue-only
registration; this separate receipt records the completed input preparation.
