# Finish the outstanding N=2048 H3 and H1 work

The two outstanding items need different actions. H3 at rate 1/2 already has
9,024 DARIA s2-log and 9,024 IRIS-BP case receipts. It needs the remaining
evidence for finalization, not another decoding campaign. H1 at rate 1/4 has
registered physical inputs but no published receiver results for its two
reassigned shares. It needs execution that respects those shares.

FINISH-PUB-01 authorizes publication of tested preparation fixes and these
completion requests. Publication does not itself launch a job, interrupt an
existing job, install a queue consumer, or change ownership. The existing
source, input, native-equivalence, saved-state and resource requirements remain
in force. Never mark a job complete merely because this handoff was published.

## Owners and order

| Owner | Next work | Work that must not overlap |
|---|---|---|
| DESKTOP-BIIAJA2 | Prepare and execute H1 rate-1/4 share 1, DARIA then IRIS | Any existing numerical job on that host |
| Acer / DESKTOP-S3CP09N | Preserve and finish the current H3 rate-1/4 IRIS job; then complete the H3 rate-1/2 evidence audit; then prepare H1 share 2, DARIA then IRIS | The current H3 job and either evidence audit or H1 execution |
| ThinkPad | Review and integrate returned evidence | No H1 rate-1/4 takeover or duplicate receiver execution |

BIIA's published H2 rate-1/4 checkpoint records both receivers complete. Acer's
23 December, 10:02 Shanghai checkpoint records H3 rate-1/4 DARIA at 9,024 and
IRIS at 1,173 cases; this is a published snapshot, not a live process check.
Each owner must inspect its current processes, locks and terminal evidence.
Neither a stopped process nor an old count satisfies a predecessor by itself.

## H3 rate 1/2: retain the original gate's identity

The existing strict recovery remains at
[`rate12-20261214/recovery-20261217-001`](rate12-20261214/recovery-20261217-001/README.md).
Its public metadata audit covers every receipt/marker pair and all five
recorded physical-array identities. It does not contain the full saved states.

The original DARIA `p05` report, omitted from the final metadata archive, was
found in an earlier published archive. It belongs to the original imported
run, not the final run. The new preparation at
[`rate12-20261214/recovery-20261223-001`](rate12-20261214/recovery-20261223-001/README.md)
examines that origin explicitly. Its output is a metadata proposal, **not a
completion proof**. Do not copy or relabel an old-run report to satisfy the
current-run gate check.

Acer must retain the original registration, gate report, gate state and source
snapshots. The final case-state audit still needs the actual 18,048 saved-state
files, recorded as 42,224,506,524 compressed bytes, and the required native gate
states. It must run with the existing exclusive locks and no concurrent Julia
worker. Preserve the earlier startup failure and write new audit evidence
outside the original results. Missing or changed bytes remain an evidence hold.

Return the new proposal, original gate paths and hashes, and any finalization
proof that passes the applicable reviewed gate rules. A metadata-only clone
cannot perform the saved-state audit or claim that this task has finished.

## H1 rate 1/4: execute only the assigned original indices

[`rate14-20261217/ACTIVE_QUEUE.json`](rate14-20261217/ACTIVE_QUEUE.json) selects
the approved redistribution. Its original ThinkPad jobs were withdrawn before
launch. The current assignments are:

| Owner | Red recordings | Original global case ranges | Cases per receiver |
|---|---|---|---:|
| DESKTOP-BIIAJA2, share 1 | Red1–2 | 1–1504; 3009–4512; 6017–7520 | 4,512 |
| Acer, share 2 | Red3–4 | 1505–3008; 4513–6016; 7521–9024 | 4,512 |

These are not contiguous halves. Keep hydrophone 1, the original indices and
registered payload, transmitted, replayed, noise and received-array hashes.
Do not generate new arrays or substitute the owner's H2/H3 data. The full H1
input registration and Acer's subset intake already exist; early null fields
in the historical queue are not a reason to recreate those inputs.

The old full-population controller uses preflight indices outside Acer's share
and schedules through case 9,024. **Do not use it directly for either H1 share.**
The separate preparation at
[`rate14-20261217/preparation/shards-20261223-001`](rate14-20261217/preparation/shards-20261223-001/README.md)
adds assignment checks without changing the scientific decoder. It requires a
new source/run registration and new host-specific checks; it does not make old
receipts belong to the new run.

For BIIA, the preparation can review the exact published H2 rate-1/2 and
rate-1/4 completion packets. This is explicitly historical publication evidence,
not a fresh audit of remote saved states. It does not accept a completion count
alone and does not extend this exception to Acer's unresolved H3 proof. Follow
the preparation README for the current host ACK and execution commands.

Before execution, the owner must authenticate its current assignment, canonical
input intake, predecessor evidence, frozen source closure and native/readback
preflight inside its share. Measure the retained-state and temporary-write
budget and retain at least 10 GiB free. A failed or incomplete attempt requires
review; do not automatically retry it. Run one worker and one numerical thread,
DARIA before IRIS, under the host's existing exclusive lock.

Return a new host ACK and the preparation, preflight, launch and terminal
receipts with their hashes. Combine H1 only after both shares provide exact,
disjoint 1–9024 coverage per receiver under the registered input/configuration
and graph identities. Keep missing cases and failed attempts visible.

## Publication boundary

This handoff and its tests are preparation evidence. They are not new receiver
results, a Windows native-equivalence run, a remote launch receipt or a complete
saved-state backup. Do not add the separate `pilot-grid-20261221` CSV to these
campaign totals: that runner selects `speed_s2` and has a different experiment
matrix and evidence boundary.
