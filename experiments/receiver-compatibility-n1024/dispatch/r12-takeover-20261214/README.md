# Accepted N=1024 rate-1/2 takeover

The user confirmed TAKEOVER02: DESKTOP-BIIAJA2 and Acer will keep their
unfinished N=1024 work stopped while the ThinkPad takes over. This is a
**user-confirmed hold**, not a new live inspection of either remote host or a
claim that their local controls were changed. Their N=2048 assignments remain
unchanged.

[queue.json](queue.json) accepts five disjoint receiver/range assignments:

| Receiver | Hydrophone | Inclusive cases | Cases | Next action |
|---|---:|---|---:|---|
| DARIA s2-log | H2 | 8988–9024 | 37 | Pending independent input references |
| DARIA s2-log | H3 | 6001–8272 | 2272 | Prepare bounded runner; wait for local H1 |
| DARIA s2-log | H3 | 8273–9024 | 752 | Pending references and physical arrays |
| IRIS-BP | H2 | 8273–9024 | 752 | Pending independent input references |
| IRIS-BP | H3 | 8273–9024 | 752 | Pending references and physical arrays |

The transfer covers **4,565 receiver cases**: 2,272 with existing registered
input coverage, plus 2,293 pending references. This is not a count of newly
executed or completed cases. Completed H2/H3 cases are not reassigned for
recomputation. Local H1 keeps its existing output, source and running service.

## Run H1 first, then prepare H3 execution

The H3 DARIA interval is `preparing_bounded_runner_waiting_h1`. Its ownership
is accepted, but this manifest does not arm a watcher or start a receiver.
Prepare and test its bounded runner while local H1 continues. Before arming,
register the new runner source and verify its binding to the unchanged
scientific core at `6840bb2a8076d50f799940da3f5107b42b555b0c` and canonical
input-loader revision `047ce5e2afce1acbc4822b0ef711ca55f68e41fb`.

Use the existing H3 canonical 6001–8272 inputs, not a regenerated Windows
waveform or replacement expected hashes. The queue pins their completion,
request, provenance and independent reference export. Checking those four
small metadata files is **not** a full input-object audit. The runner must
authenticate every selected metadata/object and its five input-reference
hashes before processing it.

After H1 completes, authenticate its completion and acquire the released
machine numerical lock. Use a fresh H3 range-specific output; pass two-case
lossless-state preflight, measure peak memory and retained-state storage, and
set an explicit bounded budget leaving at least 10 GiB free. Publish separate
readiness, arming and launch evidence. Do not edit an active source worktree,
interrupt H1, restart a remote job, or retry a failed run automatically.

## Why H2's last 37 cases remain pending

The canonical independent reference coverage stops at case 8272. Although an
alternative baseline has later rows and matching payload hashes, its
transmitted, replayed and received hashes differ in all ten checked overlap
cases. It therefore fails the canonical five-field identity check and cannot certify the missing
canonical inputs. Keep DARIA H2 cases 8988–9024 pending; do not infer zero BER,
borrow unmatched hashes or certify reconstruction against its own output.

The same missing-reference boundary keeps both final IRIS intervals pending.
H3's final 752 also lack registered canonical physical arrays. The user's
earlier instruction, “No archive known; keep 752 pending,” remains in force.

## Preserve and validate

Preserve every previous run registration, source closure, state, receipt,
completion marker and failure. Never move completed receipts under a different
run hash. Final assembly must authenticate disjoint case identities and
original run/source/input bindings, sum integer errors and tested bits, and
report any incomplete coverage. Keep executed failures in the denominator.

From this directory:

```sh
python3.11 -B -m unittest -v test_validate_queue.py
python3.11 -B validate_queue.py
python3.11 -B validate_queue.py --verify-local-pins
```

The last command checks the four locally available metadata pins only. None
of these commands starts or stops a worker, arms the takeover, modifies an
output or verifies a remote machine's current process state.
