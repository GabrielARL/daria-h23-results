# s2-log H2 partial result snapshot

This directory is an authenticated partial snapshot of the serial H2
`s2-log` campaign. It was captured while the worker was still running and is
not a complete curve.

- Scope: N=1024, rate 1/4, H2; pilot ratios p025/p05/p15; red captures 1--4;
  SNR 0:2:30 dB; frames 1--47.
- Completed at snapshot: 233 of 9,024 cases.
- Snapshot current case: `p025-snr08-red1-h2-f46`.
- Source commit: `d6a6858588a32c48cd00f7139af1e37de1f62a5c`.
- Attempt: `DARIA-S2LOG-FULLCURVES-20261211-001`.
- Execution: `C:\DARIA_S2LOG_H2_20261211-execution003`.
- Status timestamp: `2026-12-11T10:45:33.254887+00:00`.

`receipts.tar.gz` contains the 233 immutable case receipts and their
completion markers. The JSON/TOML files preserve the controller launch,
campaign plan, run registration, progress, and status at the same snapshot;
`worker.log` provides the case-level audit trail.

The large Julia `.jls` scientific states are intentionally retained in the
local execution root while the campaign is incomplete and are not included in
this GitHub partial-result bundle. The implementation used for this run is
the committed `s2_log_campaign.jl`, `s2_log_controller.py`, and associated
S2-log backend/card files at the source commit above.
