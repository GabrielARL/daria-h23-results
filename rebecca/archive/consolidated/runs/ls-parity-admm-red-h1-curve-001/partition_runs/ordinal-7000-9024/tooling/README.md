# LS parity-ADMM ordinal partition dispatcher

This execution-only dispatcher runs an inclusive range of the canonical
9,024-case campaign. It leaves `campaign/frozen/` and `campaign.toml`
unchanged and calls the locked reconstruction, receiver, mechanism audit, and
atomic case writer directly.

The canonical ordinal is

`(((configuration - 1) * 4 + capture - 1) * 16 + snr_index - 1) * 47 + frame`.

Worker assignment remains `mod(ordinal - 1, 2) + 1`, with worker 1 on CPU 0
and worker 2 on CPU 2. The guard records the preexisting valid cases and their
artifact inventory, rejects additions outside the range, and verifies exact
target coverage after both workers finish.

This is an execution partition of attempt
`R3-LS-PARITY-ADMM-RED-H1-REPEAT-001`, not a receiver variant. Do not aggregate
a partial shard. Merge only atomically valid, non-overlapping case directories,
then run the full validator and aggregator on the combined 9,024-case result.
