# Three-machine queue for the remaining fresh baseline work

The user requested this redistribution on 24 December 2026 and approved
QUEUE-PUB-05 publication of the compact queue, source and configuration
handoff. No recording arrays or saved receiver states are published, and
publication does not launch work.

This queue supersedes the **unstarted remainder only** of
`payload-pilot-fill-20261223-002`. Completed results stay with their original
run and source hashes. The original sealed missing-point queue and its
5,687 conditional receiver evaluations remain unchanged and held. No
previously completed or conditional case is assigned for duplicate work.

## Allocation

The source population has 23,688 physical inputs and 47,376 receiver
evaluations. Each assigned input retains both Standard OFDM and Partial
FFT evaluations, with an eight-iteration BP limit. A host is an execution
owner, not a hydrophone: all hosts receive work from the outstanding
configurations and SNRs.

| Owner | Remaining inputs | Receiver evaluations |
| --- | ---: | ---: |
| gabiel-ThinkPad-L440 | 4,510 | 9,020 |
| DESKTOP-BIIAJA2 | 4,509 | 9,018 |
| DESKTOP-S3CP09N (Acer) | 4,509 | 9,018 |
| Total | 13,528 | 27,056 |

The completed checkpoint contains 10,160 inputs / 20,320 evaluations.
The nearest-equal split differs by one paired input because the remainder
is not divisible by three. Configuration/code-rate and SNR coverage are
balanced, and three-SNR groups sharing one generated frame stay together
where possible. Counts are assigned work, not new measurements or a
promise of equal wall-clock runtime on different hardware.

The exact original case IDs and scientific coordinates are authoritative
in each host's case list. The checkpoint excludes every already-complete
input, including the original preflight cases. The generator and its tests
verify complete coverage, no overlap, unchanged coordinates and counts.

## Handoff boundary and old runner

The ThinkPad full-range runner was stopped after its current bounded
batch closed. A temporary write-permission fence on only its attempts
directory prevented admission of another batch. Existing cases and the
current attempt could finish normally. The original directory mode was
restored after the controller exited; every completed input, saved-state
byte hash, receipt and closed attempt was then authenticated.

`evidence/checkpoint.json` records this intentional boundary and the
released numerical lock. The expected next-attempt permission error is a
handoff control event, not a receiver failure. The old frozen source and
scientific artifacts were not changed.

**Do not restart the original full-range campaign or pass one shard to its
unchanged controller.** It still targets all 23,688 inputs. After this
redistribution, only the owner-scoped assignments below are current for
the unstarted remainder.

## Queue verification and host preparation

Pull this published revision into a clean results checkout, then use
Python 3.11 or later to verify `queue.py` and run `test_queue.py` in this
directory. These commands inspect compact files only and run no receiver:

```sh
python3.11 -B queue.py verify
python3.11 -B -m unittest -v test_queue.py
```

On Windows, use the installed Python 3.11+ command in place of
`python3.11`. Source-capsule verification and its exact inventory are
documented in `CAPSULE.md`.
The local `.gitattributes` preserves sealed file bytes rather than
converting line endings during a Windows checkout.

All three assignments are **queued, not launched**. Their initial status
is `queued_pending_portable_consumer_and_host_gates`; executable readiness
and automatic launch are false. The frozen parent is Linux-only and
full-range. Its absolute paths, POSIX lock/durability code and LDPC ELF
tools are not a native Windows shard runner.

Each owner must:

1. Acknowledge its exact assignment/hash without changing older queue
   ownership or interrupting other approved campaigns.
2. Prepare a separately frozen, host-bound shard controller and worker
   guard that reject cases outside that assignment before numerical work.
   Preserve the parent source/configuration bytes and reference hashes;
   record any platform adapter as new source, not as the old commit.
3. Rebind local paths and verify the four original recording hashes,
   source closure, configurations and code graphs. The recordings and
   saved states are not in this publication.
4. Pass native-versus-SPEED-01 checks, durable saved-state readback and
   comparison against the pinned ThinkPad input witnesses. A remote
   self-equivalence check alone does not establish cross-host sample
   identity. Any mismatch is a hold, not permission to relax the gate.
5. Verify one numerical worker/thread, the existing host-wide numerical
   lock, bounded memory and a measured disk projection retaining at least
   10 GiB free. Retain start/checkpoint/terminal receipts; no automatic
   retry or replay of an already-attempted case.
6. Obtain launch authorization after the actual-host preparation and
   gates pass. Queue publication is not a launch authorization.

Historical archived-grid sample identity remains unverified. New results
may enter the paper only after a complete, authenticated 12-condition /
564-frame point is available; missing work is never assigned zero errors.
