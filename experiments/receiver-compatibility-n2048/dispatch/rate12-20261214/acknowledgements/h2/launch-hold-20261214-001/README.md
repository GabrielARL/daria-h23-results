# H2 N=2048 launch hold

Host: `DESKTOP-BIIAJA2`  
Campaign: `DARIA-IRIS-R12-N2048-20261214-001`  
Jobs: `DARIA-S2LOG-R12-N2048-H2-001`, then `IRIS-BP-R12-N2048-H2-001`

This is a launch-hold record, not an execution receipt. The H2 jobs remain
`queued_pending_n2048_preflight`; no decoder was started.

Before launch, register and verify all of the following:

1. An exact 40-character commit containing the tested N=2048 fixture,
   controller and worker. It must use `nc=2048`, LDPC `(k,n)=(6120,12240)`,
   three OFDM symbols and the frozen schema-2 rate-1/2 runtime configs.
2. One receiver-independent H2 canonical input manifest and physical-array
   bundle for all 9,024 cases, with payload/transmitted/replayed/noise/received
   hashes, capture/config/graph provenance and archive checksums. DARIA and
   IRIS must consume these same registered inputs; no N=1024 or self-certified
   reconstruction may substitute for them.
3. Geometry and pilot-mapping tests, explicit rejection of N=1024 artifacts,
   and complete native-versus-optimized IRIS array/scratch/decision
   equivalence.
4. A host ACK with the source/config/input hashes, unique output root, free
   locks, offline Julia environment and one-worker/one-thread settings.
5. A lossless two-case preflight recording peak RSS and retained-state bytes,
   with a bounded budget preserving at least 10 GiB free. Launch DARIA first;
   launch IRIS only after the DARIA job completes, reading the registered
   received-sample bytes specified in the frozen manifest.

Current storage is sufficient for preflight, but these readiness artifacts are
not yet registered. Do not launch by relabelling the N=1024 scripts.

The [H2 input-generation instructions](../../../../../requests/h2-n2048-r12-001/GENERATION.md)
describe the required new dataset and point to the N2048 producer published
at `97d36b24227e9c69e947edbeb8c0d5867ba9a624`. The guide is instructions only;
it supplies no generated inputs or production preflight, and this launch hold
remains in force.
