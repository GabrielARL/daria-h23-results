# H2 remaining receiver launch work

The input bundle is complete and verified. Registration:
`b51e2e2626c63569b1aa1c77f4cf378e30bb88bb`,
[input evidence](../../dispatch/rate12-20261214/acknowledgements/h2/inputs-001/README.md).
All 9,024 H2 cases are available at
`C:\DARIA_N2048_INPUTS_H2_20261214_001` on `DESKTOP-BIIAJA2`.
No additional H2 input generation or external delivery is needed on this host.

The remaining deliverables are:

1. An authenticated N2048 input consumer that checks the externally registered
   completion, provenance and reference pins, verifies case/object hashes and
   geometry, and loads the saved received arrays for acquisition. Both receivers
   must consume the same physical bytes. Reject N1024 bundles and changed pins.
2. A tested, committed N2048 worker/controller with unique output directories,
   an exclusive host lock, offline Julia 1.12.6, one numerical worker/thread,
   bounded case/storage limits and a 10 GiB reserve. Save full states and their
   hashes before scoring, authenticate completed records on resume, and retain
   failures without automatic retry. Run DARIA first, then IRIS after successful
   predecessor completion.
3. Local validation using the registered inputs: geometry and pilot mapping,
   applicable native/optimized equivalence checks, and two real receiver
   preflight cases with lossless saved-state readback. Measure peak RSS and
   retained-state bytes to determine the execution budget. The completed
   six-case input-generation test is not receiver preflight.
4. A readiness/host ACK pinning the exact implementation commit, configuration
   and input hashes, output roots, offline environment, released prior locks and
   measured budget. Publish a launch receipt only once the worker is observed
   running.

Preserve the frozen DARIA normalized `2*log(1+E/2)` objective and 50-update
schedule, and IRIS legacy likelihood, eight BP iterations per call, maximum
four calls and strict early stopping. No receiver tuning is requested.

H2 jobs remain `DARIA-S2LOG-R12-N2048-H2-001` and
`IRIS-BP-R12-N2048-H2-001`. Physical arrays are local; the Git handoff contains
their manifest/checksums and source/receipt evidence. This H2 registration does
not deliver H3 inputs or change the existing N1024 takeover assignment.
