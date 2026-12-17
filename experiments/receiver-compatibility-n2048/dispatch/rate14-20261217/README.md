# N=2048, rate-1/4: three-machine queue

Campaign: `DARIA-IRIS-R14-N2048-20261217-001`.

This registers six future jobs. Each machine keeps its existing hydrophone and
finishes both N=2048 rate-1/2 receivers before this queue. No running campaign,
ownership, result, input, frozen source or automatic trigger is changed.

| Machine | Hydrophone | Queue order | Cases per receiver |
|---|---:|---|---:|
| `gabiel-ThinkPad-L440` | H1 | rate-1/2 DARIA → rate-1/2 IRIS → rate-1/4 DARIA s2-log → rate-1/4 IRIS-BP | 9,024 |
| `DESKTOP-BIIAJA2` | H2 | rate-1/2 DARIA → rate-1/2 IRIS → rate-1/4 DARIA s2-log → rate-1/4 IRIS-BP | 9,024 |
| Acer / `DESKTOP-S3CP09N` | H3 | rate-1/2 DARIA → rate-1/2 IRIS → rate-1/4 DARIA s2-log → rate-1/4 IRIS-BP | 9,024 |

Total: 54,144 receiver cases, sharing 27,072 physical input cases between the
two receivers. Each job covers p025/p05/p15, Red1–Red4, SNR 0:2:30 dB and 47 frames.

## Queued, not armed

Git transports this handoff; no generic automatic queue consumer is installed.
The host agent/operator must pull, validate and acknowledge its assignment.
Remote ACKs and launches are not inferred from publication. There is no new
watcher, timer, input generation, receiver run or launch authorization here.

The current `receiver-compatibility-n2048` code enforces rate 1/2. Its fixture,
adapters, producer, input consumer, tests and worker need a separately tested
rate-1/4 preparation before these jobs are runnable. Do not edit an active or
frozen rate-1/2 source checkout, replace its config labels, or reuse its input
bundle under this queue. The null implementation/input pins are deliberate holds.

The three exact schema-2 quarter-rate configuration files are retained in
`configs/` and pinned in `queue.json`. They match frozen runtime revision
`d6f9d89390480658a077822fb8cd6b2b34f8322c` and its 196-file source manifest.
They specify LDPC n=12,240/k=3,060, three OFDM symbols, and payloads
2,744/2,432/1,208 bits. Their presence does not prove the quarter-rate runner ready.

## Handoff procedure on each machine

1. Finish and authenticate both existing N=2048 rate-1/2 jobs for this host.
   A stopped/failed process or a storage hold is not completion. Preserve and
   explicitly review failed attempts; do not automatically retry or skip them.
2. Pull this queue into a publication/preparation checkout, then run:

   ```sh
   python3.11 -B validate_queue.py queue.json
   python3.11 -B -m unittest -v test_validate_queue.py
   ```

   On Windows use the installed Python 3.11 executable. Run from this dispatch
   directory. These are queue tests, not receiver runs or launch permission.
3. Prepare a new quarter-rate source/output registration. Publish the actual
   hostname and the two assigned job IDs under a new
   `acknowledgements/<host>/<attempt>/` directory, with the queue SHA-256,
   exact source commit, config/input hashes, absolute paths and predecessor proof.
   Never overwrite old ACKs, failed attempts or results.
4. Validate all pilot mappings and the quarter-rate LDPC graph. Pass full native
   versus optimized equivalence for both receivers, including all state, BP
   scratch, decisions and stopping behavior. Preserve the s2-log objective and
   fixed 50-update schedule; do not tune receiver parameters against BER.
5. Independently register canonical quarter-rate inputs before decoding. Both
   receivers on one hydrophone must consume the same physical arrays. Record
   whether historical physical-input identity was actually verified; payload
   identity alone does not establish that identity.
6. Pass two real-input preflight cases per receiver with lossless full-state
   persistence/readback before scoring. Measure RSS, retained-state bytes and
   temporary-write space. Register a bounded budget leaving at least 10 GiB free
   plus the measured write reserve. Do not copy rate-1/2 storage estimates.
7. Publish a separate launch receipt only after all gates pass. Use one worker,
   one numerical thread and the host-wide exclusive lock. Run DARIA then IRIS,
   without overlap or automatic failed-execution retries.

Before execution, inventory existing quarter-rate results and reuse only fully
authenticated matches of receiver, source/objective/schedule, graph and physical
inputs. Earlier N2048 quadratic/pseudo-Huber and SPEED02 variants are not s2-log;
do not import them under this receiver's name. Keep all executed failures in the
denominator and distinguish partial coverage from complete published results.

The initial H1 ACK records unfinished rate-1/2 predecessors, including a retained
storage failure. This queue does not change those predecessors or authorize
disk cleanup.
