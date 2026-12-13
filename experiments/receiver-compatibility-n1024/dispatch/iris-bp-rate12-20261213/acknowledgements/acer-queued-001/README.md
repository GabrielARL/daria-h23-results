# Queued IRIS-R12-H3-001 on Acer

User authorized an automatic handoff after the existing H3 S2-log campaign finishes. The offline watcher waits for the original run SHA, authenticated 6000-case completion, all eight workers stopped, and release of both prior controller locks. It holds those locks through the handoff to prevent overlap and independently rehashes all 6000 predecessor states, receipts and markers. It never stops the current campaign or changes its checkpoints.

Next: native Windows Python/Julia tests, canonical-bundle tests, a fresh two-case IRIS preflight, full-state hash/native-equivalence/work-count/storage verification, then the same source/output with the remaining cases. The first two cases are authenticated and reused. The source stays pinned at 4605e5f283b317c1ab4cb9000f0466257a290995. The assigned first range is H3, N=1024, rate 1/2, cases 1-6000. The queue specifies one numerical worker initially, legacy likelihood and unchanged native IRIS stopping and budgets.

Staging passed 37 Python controller tests; the POSIX-only lock regression was skipped on Windows. Seven separate handoff tests include the equivalent real Windows cross-process lock check. These Python tests use synthetic receipt fixtures; they are not receiver solves. Native Julia tests remain gated on predecessor completion.

All inputs, references, source-cache bytes, Python, Julia 1.12.6 and packages are local. No network call is made by the handoff or numerical controller. Local host ACK, preflight, launch and completion receipts are authoritative; remote status publication can follow when connected. This queue receipt does not claim an IRIS launch.

Retain at least 10 GiB free. Julia receives a 1000M heap hint; a 3.5 GiB working-set threshold requests a graceful stop. This is not an OS hard memory cap. The measured two-case compressed-state sizes must leave the disk reserve plus 50% margin for remaining output. Windows-safe progress reads and bounded I/O retries do not change numerical behavior.

Create CANCEL in this queue directory to cancel while waiting. After receiver execution starts, use the IRIS output STOP file for a graceful stop. Any failed test, preflight, state check or receiver execution is preserved and blocks an automatic retry. A watcher may be restarted only while waiting, with no IRIS output or queue failure; its exclusive lock prevents duplicates.
