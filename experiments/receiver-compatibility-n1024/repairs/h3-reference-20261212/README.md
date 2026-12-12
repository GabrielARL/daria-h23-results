# H3 reference-repair continuation

The original H3 attempt stopped after 5,284 completed cases because the stored
replay identity for `p05-snr00-red4-h3-f21` differed from reconstruction. The failed
attempt, its failure record, all original receipts, and all state files are retained.

The repair reconstructs all 752 `p05` / Red 4 reference rows with the unchanged
reference generator and checks them against a separate reconstruction of frame 21.
Registration requires exactly 16 changed rows: frame 21 at SNR 0:2:30 dB. Only replay,
noise, received, and corrected waveform hashes may change. No completed case may
have its reference identity changed. The cause of the original generation discrepancy
has not been established; the regenerated identities are reproducible locally.

`runner.jl` includes the original scientific runner from commit
`4306aedf00411711f4ca651c4e34071bb1176308`. It authenticates the original source closure,
all 5,284 completed receipts and serialized states, and the explicit repair registration.
It loads a separate corrected reference table; the existing input comparison gates
remain active. Before new solves it checks all 16 corrected identities and reproduces
frame 20's complete scientific decoder state and trace against the preserved state.

The continuation runs only canonical population positions 5,285–6,000 (716 new cases).
It retains the original solver settings: 50 forced updates, one numerical worker,
unchanged configuration and numerical gates, and state persistence before payload
scoring. New receipts and states have their own run hash and attempt identifier.
The first newly persisted state is read back through the original resume auditor.
Any failure stops the continuation and preserves its evidence.

Published snapshots identify the original and continuation run separately and combine
only disjoint, validated case IDs. Reaching 6,000 is a user-requested partial target,
not completion of the full 9,024-case population. The locally derived scaffold has
not been cross-authenticated against an external CORAL/DARIA identity table.

The desktop launcher runs entirely from the installed offline Julia runtime, package
depot, and recordings. At 6,000 cases it exports locally and publishes to `main` as
GabrielARL; if network publication fails, it retains the snapshot and retries.
