# H3 N=1024, rate 1/2 — partial results: 1098/6000

All 1098 completed states, scored receipts, and completion markers were SHA-256 verified before publication. The archive contains every original receipt and completion marker; cases.csv exposes per-case results and input hashes. The full serialized state files remain on the Windows runner and are indexed by state-manifest.json.

Coverage is interleaved across eight worker assignments: the contiguous canonical prefix is 1040 cases. This is an incomplete subset of the requested 6000 of 9024 cases, not a complete performance curve.

The controller stopped at 2026-12-13 11:10:14 Singapore time after a PermissionError reading lane-8/status.toml. Its last progress sample counted 1089; the final completion markers prove 1098 saved cases. All eight workers subsequently recorded a stopped state. The failure evidence is preserved. No resume or solver change is part of this publication.

The input archive was previously verified for all 6000 requested cases. This export rechecked all five canonical input hashes for each completed case and rehashed their distinct input objects, every completed state, and the frozen source files. The four serial smoke cases and 64 exact parallel comparisons passed before production. Fixed 50 updates and Float64/ComplexF64 precision were retained; corrected-waveform comparison is reported separately. No new Julia deserialization or solve was performed for this export.

The frozen run metadata and original controller status are included for provenance. Controller phase/campaign_launched fields describe the last phase reached; failure.json and worker statuses establish that execution has stopped.
