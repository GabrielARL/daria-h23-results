# Offline H3 N2048 sequential execution

`controller.py` runs DARIA first, audits its full completion, then starts IRIS.
Each receiver uses one numerical worker and one Julia/BLAS/FFTW thread. Both
consume the same saved N2048 rate 1/2 H3 physical arrays. The 9,024 locally
generated case identities match the independent H2-host H3 publication.

`register.py init` freezes source snapshots, runtime paths, published input
pins, exclusive lock, output directories and two real preflight indices (1,706).
Run `controller.py --registration FILE --sha SHA --phase preflight`, then
`register.py budget --output OUTPUT`. The budget uses measured peak RSS and
full retained-state sizes, with headroom and a 10 GiB free-space reserve.
Start production with `controller.py --registration FILE --sha SHA --phase
campaign --budget FILE --budget-sha SHA`. Embedded Python needs this directory
on `sys.path`. Julia and all packages must already exist locally; execution
sets offline mode and does not download dependencies.

Preflight cases remain completed production cases. Resume revalidates source,
metadata, receipts, completion markers and full lossless states. The first case
of each pilot compares complete native/optimized numerical results (including
IRIS BP scratch). Full states are persisted and read back before payload scoring.
Failures preserve evidence and stop the sequence; numerical failures are never
automatically retried. STOP finishes the current case. A controller failure,
stale worker lock or STOP requires explicit inspection before resuming.

`test_controller.py` checks exclusive locking, order and failure behavior.
`test_consumer.jl` checks real canonical bytes and geometry/hash/path rejection.
These tests are not substitutes for the two real receiver preflight cases.
