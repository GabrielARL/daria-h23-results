# Execution card: DARIA-OBJECTIVE-CARRY-02-EXEC-002

parent scientific attempt: `DARIA-OBJECTIVE-CARRY-02`

classification: Harness-only execution successor for the unchanged
allocation-neutral objective-carry candidate. This is not a new algorithm,
objective, feasible set, schedule, solver, approximation, BER curve, or
reader-visible receiver.

preserved predecessor: The first frozen execution remains at
`JadeJcade-runs/daria-objective-carry-02`. Its 217-entry dependency lock has
SHA-256
`9e72c38ddf1f734465fd2d73fa6f5f4ca0435a85c8062765c852fb936381a8cf`,
and its successful 635/635 focused receipt has SHA-256
`3409a4a2186ee1a4010bb82634c7f74c889a18a80186dc5edcc99fdd14686466`.
The attempted Stage 1 stopped before creating a Stage-1 output directory and
before either timed receiver solve. Julia 1.12 rejected the provenance check's
direct lookup of the dynamically loaded `JunaCore` binding as too new for the
compiled world. No canary or 752-case curve was launched, and no retained BER
artifact was modified.

only harness repair: Resolve `JunaCore` through the existing
`B.latest(module, name)` helper, which calls
`Base.invokelatest(getproperty, module, name)`, before applying the same
`pathof` and locked-root equality check. Both pre- and post-benchmark anchor
checks use this repaired function. Do not wrap the receiver, timing region, or
scientific computation in a new dispatch boundary.

execution isolation: Preserve the predecessor's locked harness sources
byte-for-byte. Use execution-isolated copies of the harness files in the
`EXEC-002` worktree and the fresh sibling run root
`JadeJcade-runs/daria-objective-carry-02-exec-002`. Freeze a new complete
dependency lock, rerun the counted bounds-checked focused gate, and authorize
Stage 1 only with that new terminal receipt. Children may write only pending
receipts; the outer verifier alone may publish `completion.toml` after child
exit, a match between child success and the pending gate result, and an
unchanged lifetime snapshot.

inherited scientific protocol: The candidate source, focused test, retained
`DARIA-SPEED-02` reference, registered Red-1 frame/SNR anchor, 11 balanced
Stage-1 pairs, timing threshold, no-allocation-increase threshold, four
canaries, 752-case population, exact state/trace comparisons, exact BER and
per-case identity gates, counter formulas, and first-failure stop rule are
exactly those frozen in `DARIA-OBJECTIVE-CARRY-02.md` at SHA-256
`93bf28e913f056ffd5170eb14abc4b1745f331fd76731aab1be48d2a9b2a8683`.

claim boundary: A passing execution may support only the parent card's claim.
This execution ID records provenance of the harness repair and must not be
counted as an additional optimization or independent BER experiment.

terminal execution result (2026-11-29): The fresh 218-entry dependency lock
verified at SHA-256
`1b5f829b035be9c3fc1a80c223f0bb9a9e632675a3dc68bd1ebcaf753ac96c0f`,
and the locked focused gate passed 635/635 with terminal-receipt SHA-256
`8348287fce214e10b3589510e778f5773b9abfed0f6aeba26308c80956fee35f`.
On the registered Stage-1 anchor, the anchor, exact-state/common-trace,
49-carry, frozen-counter, unchanged-channel/consensus, and elapsed-time gates
passed across 11 balanced paired repetitions. Candidate median time was
1.722288311 s versus 1.833368523 s for SPEED-02, a ratio of
0.9394119564034862 against the maximum 0.98.

terminal gate and verdict: Candidate mean Julia allocation was
511,607,512.727 bytes versus 511,606,872.727 bytes for SPEED-02: 640
additional bytes per solve and a ratio of 1.000001250960521 against the
maximum 1.0. The preregistered allocation gate therefore failed. Reject the
parent scientific attempt at Stage 1 without weakening the threshold or
tuning the candidate.

BER boundary: The first-failure stop rule was followed. Neither the four
canaries nor the 752-case candidate replay was launched, so candidate BER
retention is unmeasured and must not be claimed. Retain `DARIA-SPEED-02`.
The existing retained `frames.csv` remains SHA-256
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`,
and its completion remains SHA-256
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.

terminal evidence: The failed Stage-1 completion is
`JadeJcade-runs/daria-objective-carry-02-exec-002/stage-1-001/completion.toml`
at SHA-256
`56f7e3d7b891f9052ea03fe12ccf882101ecd108d07ee8a874cdb011621c4bee`.
It authenticates candidate-source SHA-256
`857e4ad2a8d790853d8ee85d3375999d2e621a14e56225b5494b3f26eb207350`
and records `existing_ber_artifacts_overwritten = false`.

post-terminal allocation diagnosis: A warmed six-bit synthetic control with
20 paired 50-update solves reproduced the excess without Red data: reference
mean allocation was 415,260 bytes and candidate mean allocation was 416,020
bytes. Allocation profiling found 49 candidate-only boxed `Float64` values at
the carry assignment, one for each eligible transition. The success and
failure trace shapes make `update` abstract at that extraction point, so
dynamic `getproperty(update, :after_update)` boxes the scalar. This diagnosis
does not reopen the failed gate. A typed scalar-extraction function barrier
must use a new attempt ID, first prove zero candidate-only boxes on the
synthetic control, and then repeat the frozen Stage-1 protocol before any BER
work.
