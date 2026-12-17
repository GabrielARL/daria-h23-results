# N=2048, rate-1/4: active queue and H1 reassignment

Campaign: `DARIA-IRIS-R14-N2048-20261217-001`.

`ACTIVE_QUEUE.json` selects the current queue. The user approved moving both
unstarted H1 quarter-rate receivers off the ThinkPad and onto the other two
machines. Each runs its own quarter-rate hydrophone first, then its H1 share.
All rate-1/2 assignments and results remain unchanged.

For the current Windows preparation and completion-verification blockers, see
[Unblocking the two Windows machines](UNBLOCKING_20261217.md). That handoff does
not arm this queue or change its assignments.

| Machine | Quarter-rate work order | H1 share | H1 cases per receiver |
|---|---|---|---:|
| `gabiel-ThinkPad-L440` | None; its rate-1/2 H1 work stays here | None | 0 |
| `DESKTOP-BIIAJA2` | H2 DARIA → H2 IRIS → H1-share DARIA → H1-share IRIS | Red1–2, all pilots/SNRs/frames | 4,512 |
| Acer / `DESKTOP-S3CP09N` | H3 DARIA → H3 IRIS → H1-share DARIA → H1-share IRIS | Red3–4, all pilots/SNRs/frames | 4,512 |

Total: 54,144 receiver cases, sharing 27,072 physical input cases between the
two receivers. There are now eight execution jobs: four unchanged H2/H3 jobs
and four replacement H1 jobs. Each complete hydrophone/receiver population
still covers p025/p05/p15, Red1–Red4, SNR 0:2:30 dB and 47 frames.

## H1 ranges and cancellation of the original assignment

Canonical order is pilot, Red recording, SNR, frame. Red1–2 are global ranges
1–1504, 3009–4512 and 6017–7520. Red3–4 are 1505–3008, 4513–6016 and
7521–9024. Do not use contiguous 1–4512/4513–9024 halves, renumber cases inside
a share, or use the owner's H2/H3 waveform identity for these H1 cases.

`redistribution-h1-20261217-001/redistribution.json` supersedes the two original
ThinkPad H1 quarter-rate job IDs with four explicit replacement IDs. The original
`queue.json` and ThinkPad ACK are immutable historical registrations, not the
current H1 assignment. The redistribution's `thinkpad-withdrawal.json` records cancellation before
launch, not completion. Never launch the superseded IDs or accept an old queue
hash alone as authority. New owner ACKs must bind the active-plan hash and new IDs.

BIIAJA2 is assigned to register one full 9,024-case quarter-rate H1 canonical
input manifest and deliver Acer's Red3–4 subset with hashes linked to it. Both
receivers on both machines must use those same physical arrays and source,
config and graph identities. No independent per-host reconstruction or reseeding.
No input generation is performed by this queue update.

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

1. Finish and authenticate both existing N=2048 rate-1/2 jobs for the owner's
   primary hydrophone (H2 on BIIAJA2, H3 on Acer), then both own quarter-rate jobs
   before its H1 share. ThinkPad's rate-1/2 H1 is not a cross-host gate.
   A stopped/failed process or a storage hold is not completion. Preserve and
   explicitly review failed attempts; do not automatically retry or skip them.
2. Pull this queue into a publication/preparation checkout, then run:

   ```sh
   python3.11 -B redistribution-h1-20261217-001/validate_redistribution.py
   python3.11 -B -m unittest discover -s redistribution-h1-20261217-001 -p 'test_*.py' -v
   ```

   On Windows use the installed Python 3.11 executable. Run from this dispatch
   directory. These are queue tests, not receiver runs or launch permission.
   The original validator/tests remain available to verify the historical parent.
3. Prepare a new quarter-rate source/output registration. Publish the actual
   hostname and the assigned current job IDs under a new
   `acknowledgements/<host>/<attempt>/` directory, with the active-plan SHA-256,
   exact source commit, config/input hashes, absolute paths and predecessor proof.
   Never overwrite old ACKs, failed attempts or results.
4. Validate all pilot mappings and the quarter-rate LDPC graph. Pass full native
   versus optimized equivalence for both receivers, including all state, BP
   scratch, decisions and stopping behavior. Preserve the s2-log objective and
   fixed 50-update schedule; do not tune receiver parameters against BER.
   Test that the worker selects the original H1 global ordinals and rejects
   out-of-share cases or the owner's H2/H3 input identity.
5. Independently register canonical quarter-rate inputs before decoding. Both
   receivers on one hydrophone must consume the same physical arrays. Record
   whether historical physical-input identity was actually verified; payload
   identity alone does not establish that identity.
6. Pass two real-input preflight cases per receiver, inside the assigned ranges
   and counted only once, with lossless full-state
   persistence/readback before scoring. Measure RSS, retained-state bytes and
   temporary-write space. Register a bounded budget leaving at least 10 GiB free
   plus the measured write reserve. Do not copy rate-1/2 storage estimates.
7. Publish a separate launch receipt only after all gates pass. Use one worker,
   one numerical thread and the host-wide exclusive lock. Run each DARIA then IRIS,
   without overlap or automatic failed-execution retries.

Before execution, inventory existing quarter-rate results and reuse only fully
authenticated matches of receiver, source/objective/schedule, graph and physical
inputs. Earlier N2048 quadratic/pseudo-Huber and SPEED02 variants are not s2-log;
do not import them under this receiver's name. Keep all executed failures in the
denominator and distinguish partial coverage from complete published results.

Combine H1 only after both shares authenticate exact, disjoint 1–9024 coverage
per receiver under consistent input/source/graph pins. Keep missing/failed cases
visible; do not call a superseded job complete. This update does not change
rate-1/2 predecessors, authorize disk cleanup, install a consumer, or launch jobs.
