# Execution card: DARIA-OBJECTIVE-CARRY-03-EXEC-002

parent scientific attempt: `DARIA-OBJECTIVE-CARRY-03`

classification: Harness-only successor to
`DARIA-OBJECTIVE-CARRY-03-EXEC-001`. This execution ID does not change the
candidate, objective, schedule, numerical operations, synthetic gate,
Stage-1 thresholds, canaries, BER population, or scientific claim.

blocking observation addressed: EXEC-001 passed its locked 635-check focused
gate, then Julia 1.12.6 rejected the synthetic harness's direct call to a
fixture method that had been loaded dynamically inside an older world. The
failure occurred before allocation profiling, before Stage 1, and before any
Red reconstruction. Its terminal synthetic failure receipt is SHA-256
`7ac51f9d071b4c8263fdbe8530c9f293b0d16ecc52b9f19effce88cfd551120a`.

only harness difference: Separate dynamic module inclusion from loaded-stack
validation, and invoke both validation and the unchanged synthetic gate
through `Base.invokelatest` so Julia enters the world containing the newly
loaded fixture and receiver methods. Do not change the synthetic fixture,
profile filters, 49/0/1 allocation targets, 20-pair allocation gate, candidate
source, focused tests, scientific arithmetic, or any later gate.

execution isolation: Use detached harness worktree
`/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/daria-objective-carry-03-exec-002-20261130`
at base `4e259ef976861e923352660d055139db12f08963`, with an independent
vendor/CAJODE worktree at
`486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af`. Use fresh run root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-objective-carry-03-exec-002`.
Every receipt must retain attempt ID `DARIA-OBJECTIVE-CARRY-03` and execution
ID `DARIA-OBJECTIVE-CARRY-03-EXEC-002`.

receipt chain: Freeze a new dependency lock, then publish terminal receipts in
this order only: `focused-tests`, `synthetic-zero-box-001`, `stage-1-001`,
`canaries-001`, and `curve-001`. Each child must authenticate every preceding
terminal receipt required by its stage. Exact registered child names and
caller-frozen receipt SHA-256 values are mandatory.

immutability boundary: Keep the parent scientific card and this execution
card byte-identical after the new lock is created. Preserve EXEC-001 and all
retained BER artifacts byte-for-byte. Record results only in authenticated
EXEC-002 receipts, the append-only route ledger, or a separate result file.

stop rule: Stop EXEC-002 at its first failed lock, focused, synthetic, Stage-1,
canary, or curve gate. A further harness-only repair, if ever required, needs
a new execution ID, worktree, run root, dependency lock, focused receipt, and
synthetic receipt.
