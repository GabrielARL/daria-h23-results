# s2-log H3 completed subrange 6001–9024

This publishes **3,024/3,024 registered range cases**, not a complete H3 population.
Canonical whole-population positions are 6001–9024 of 9,024.
`range_complete=true`; `population_complete=false`. No cross-host union or whole-H BER curve is included.
Source commit: `4867be4e222543df385a754991873d30fcca891b`. Completion: `2026-12-12T06:00:47.041` UTC.
Origins: 3,020 new solves and 4 authenticated original imports.

`frames.csv` retains every range case and canonical index. `cells.csv` lists all 192 pilot/capture/SNR cells;
BER there is errors/bits for included frames only. A partial cell is not a complete 47-frame cell.
Missing positions must be supplied by independently authenticated, nonoverlapping results before
claiming a complete H3 population. No speed comparison is claimed.

The exporter authenticated terminal completion/summary/controller bindings, recomputed all terminal
totals and the exact receipt hash map, checked every receipt/marker/run/canonical-index binding,
and hashed every saved solver state. Fixed numerical configuration and prior-array hashes were checked.
Every recorded field in the frozen hydrophone reference index was compared with each input identity.
Original import receipts, state hashes, input/configuration/word identity, pinned-summary scores and source pins were checked.
It did not deserialize states, reconstruct decoder-input digests, rerun a receiver, or repeat scoring.
Any included first-case audit retains its recorded first-case scope, not an all-case readback claim.

`receipts.tar.gz` includes receipts, completion markers and original import receipts.
`source_snapshot.tar.gz` includes deduplicated frozen source/configuration/reference blobs named as
registered in `run.toml`; raw reference `.jls` states are deliberately excluded and listed in `snapshot.json`.
All solver states remain in the local execution root named there. No raw `.jls` states are published.
`SHA256.json` lists every published file except itself and SHA-256 hashes for every archive member.
The frozen execution source worktree was not changed by export.
