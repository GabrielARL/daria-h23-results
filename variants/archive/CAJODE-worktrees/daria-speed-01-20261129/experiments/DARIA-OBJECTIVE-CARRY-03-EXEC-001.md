# Execution card: DARIA-OBJECTIVE-CARRY-03-EXEC-001

parent scientific attempt: `DARIA-OBJECTIVE-CARRY-03`

classification: First frozen execution of the approved typed-extraction
repair. This execution ID records harness and dependency provenance; it is not
a second optimization or independent BER experiment.

execution isolation: Use detached harness worktree
`/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/daria-objective-carry-03-exec-001-20261130`
at base `4e259ef976861e923352660d055139db12f08963`, with an
independent vendor/CAJODE worktree at
`486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af`. Use fresh run root
`/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-objective-carry-03-exec-001`.
Every receipt must retain attempt ID `DARIA-OBJECTIVE-CARRY-03` and execution
ID `DARIA-OBJECTIVE-CARRY-03-EXEC-001`.

inherited scientific protocol: The mechanism, only causal difference,
synthetic zero-box gate, Stage-1 thresholds, four canaries, 752-case
population, exact BER-retention requirements, dependency-lock boundary, and
first-failure stop rule are exactly those frozen in
`DARIA-OBJECTIVE-CARRY-03.md`.

receipt chain: Freeze a new dependency lock, then publish terminal receipts in
this order only: `focused-tests`, `synthetic-zero-box-001`, `stage-1-001`,
`canaries-001`, and `curve-001`. Each child must authenticate every preceding
terminal receipt required by its stage. A later stage may not use a pending,
failed, differently identified, differently locked, or post-edited receipt.

immutability boundary: Keep both `-03` cards byte-identical after the lock is
created. Record terminal results only in authenticated receipts, the append-
only route ledger, or a separate result file that is not part of the frozen
lock.

claim boundary: A passing execution may support only the parent card's claim.
A harness-only repair, if ever needed, requires a new execution ID, worktree,
run root, dependency lock, focused receipt, and synthetic receipt.
