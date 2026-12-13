# H3 N=1024, rate 1/2 — partial results: 5819/6000

All 5819 completed states, scored receipts, and completion markers were SHA-256 verified before publication. The archive contains every original receipt and completion marker; cases.csv exposes per-case results and input hashes. The full serialized state files remain on the Windows runner and are indexed by state-manifest.json.

Coverage is interleaved across eight worker assignments: the contiguous canonical prefix is 4552 cases. This is an incomplete subset of the requested 6000 of 9024 cases, not a complete performance curve.

The immutable snapshot set was captured between 2026-12-13T12:45:30.881886+00:00 and 2026-12-13T12:45:30.953745+00:00. Only cases with complete hash-bound markers at capture are included. Production was neither paused nor modified; cases completed after the capture are reserved for the next snapshot. The controller reported 5828 total cases at export end.

The Windows status-file error was fixed in the separately registered resume-002 supervision adapter, using immutable status journals and a nonfatal locked status mirror. All 4005 pre-resume cases, including the original 1098 published cases, remain byte-for-byte unchanged, and a fresh 64-comparison parallel gate passed before resuming. This publication includes the resume registration and verification.

The input archive was previously verified for all 6000 requested cases. This export rechecked all five canonical input hashes for each completed case and rehashed their distinct input objects, every completed state, and the frozen source files. The four serial smoke cases and 64 exact parallel comparisons passed before production. Fixed 50 updates and Float64/ComplexF64 precision were retained; corrected-waveform comparison is reported separately. No new Julia deserialization or solve was performed for this export.

The frozen run metadata and controller status samples at capture and export end are included for provenance. Those status counts can differ from the captured-case count because production continues.
