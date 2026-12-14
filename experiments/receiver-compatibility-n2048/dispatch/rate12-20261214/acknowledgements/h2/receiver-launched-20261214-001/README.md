# H2 DARIA running; IRIS follows offline

Observed 2026-12-14T10:25:40.655422+00:00: DARIA production has 24 verified complete
cases. The local controller automatically starts IRIS after the full 9,024-case
DARIA interval completes. Both jobs use N=2048, rate 1/2 and identical registered
H2 physical input bytes. No internet, Git operation, package download or chat
action is needed for the transition. One numerical worker/thread runs at a time.

All 345 geometry, IRIS native/optimized and input-rejection checks passed. Four
real cases per receiver (p025/p15, 0/30 dB, capture 1 frame 1) passed complete
native/optimized equality and lossless state readback. Peak Julia RSS was
1.10 GiB. The compression helper is a separate small Python
process. Full states are serialized and stored with lossless XZ level 3 before
BER scoring. No objective, likelihood, stopping, update count or precision changed.

Output: `C:\DARIA_N2048_RECEIVER_H2_20261214_004`.
Code: `C:\Users\ARL\.codex\worktrees\n2048-h2-receiver\daria-h23-results`,
frozen at `d2caf077f0e0f6b8451b376a26d20eb9d31877bf`. Keep the active source checkout frozen;
use `C:\DARIA_H23_PUBLISH` for Git synchronization and publication.

Per-case receipts and complete states are retained locally. `results.csv` and
`summary.json` here are an observed partial snapshot; production updates the
local summary after each bounded worker batch. Failed/incomplete attempts remain
reported separately. These production counts exclude the preflight cases.

The storage guard preserves 10 GiB free. Approximately 5.5 GiB of redundant H3
archive/part files was reclaimed after verifying their hashes and completed
GitHub delivery; all original H3 input objects remain local. The four-case
storage projection still suggests another 5-7 GB may be needed for both complete
populations. The controller pauses for storage instead of discarding states.
Numerical failures are preserved without automatic retry. A local `STOP` file
at the execution root requests a stop after the current case.
