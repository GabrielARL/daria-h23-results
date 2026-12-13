# H3 N=1024, rate 1/2 — requested target complete: 6000/6000

All 6000 completed states, scored receipts, and completion markers were SHA-256 verified before publication. The archive contains every original receipt and completion marker; cases.csv exposes per-case results and input hashes. The full serialized state files remain on the Windows runner and are indexed by state-manifest.json.

All eight worker assignments completed, covering the contiguous canonical prefix of 6000 cases. This completes the requested 6000-case target. The full 9024-case H3 population remains incomplete.

The immutable snapshot set was captured between 2026-12-13T14:17:33.466478+00:00 and 2026-12-13T14:17:33.714561+00:00. All eight workers finished their 750-case assignments and checkpoint readback audits, then stopped. The completion record and per-worker terminal audit results are included; their totals agree with every scored receipt. Exporting these results neither changes completed artifacts nor interferes with the separate queued IRIS handoff.

The Windows status-file error was fixed in the separately registered resume-002 supervision adapter, using immutable status journals and a nonfatal locked status mirror. All 4005 pre-resume cases, including the original 1098 published cases, remain byte-for-byte unchanged, and a fresh 64-comparison parallel gate passed before resuming. This publication includes the resume registration and verification.

The input archive was previously verified for all 6000 requested cases. This export rechecked all five canonical input hashes for each completed case and rehashed their distinct input objects, every completed state, and the frozen source files. The four serial smoke cases and 64 exact parallel comparisons passed before production. Fixed 50 updates and Float64/ComplexF64 precision were retained; corrected-waveform comparison is reported separately. No new Julia deserialization or solve was performed for this export.

The frozen run metadata and controller status samples at capture and export end are included for provenance. All captured cases and terminal completion counts equal 6000.
