# Finish the approved H1 quarter-rate shares

This preparation fixes the missing connection between the approved assignment
and the receiver controller. The old controller runs contiguous ordinals through
9,024. These entry points run only the owner's three assigned ranges, keep the
original H1 ordinals, and require that share's DARIA completion before IRIS.
They leave the numerical receiver code and frozen executions unchanged.

**Status: tested preparation, not an armed campaign.** Local metadata and
pure-stdlib tests do not establish Windows bootstrap, native/optimized
equivalence or physical state readback. Nothing here launches automatically,
reassigns work, or creates host approval. Use a new committed source checkout
and a fresh output root; never relabel an existing execution.

| Host | Share | Global H1 ordinals | Cases per receiver |
|---|---:|---|---:|
| DESKTOP-BIIAJA2 | 1 | 1–1504; 3009–4512; 6017–7520 | 4,512 |
| DESKTOP-S3CP09N / Acer | 2 | 1505–3008; 4513–6016; 7521–9024 | 4,512 |

`ACTIVE_QUEUE.json` and redistribution SHA-256 `8324ec1c42b5838f8b18ecf75613fd57a2ec7c3ec7be16b08f277a98c5ab9285`
remain authoritative. The ThinkPad has no H1 quarter-rate share. Each host first
finishes both of its own H2/H3 receivers at rates 1/2 and 1/4. Acer's published
H3 quarter-rate IRIS checkpoint is still partial; its H1 share must wait.

## 1. Test without running a receiver

Run from the repository root, using Python 3.11 and Julia 1.12.6:

```sh
python3.11 -B -m unittest discover -s experiments/receiver-compatibility-n2048/dispatch/rate14-20261217/preparation/shards-20261223-001 -p test_shards.py -v
julia --startup-file=no --threads=1 experiments/receiver-compatibility-n2048/dispatch/rate14-20261217/preparation/shards-20261223-001/test_shard_guard.jl
```

The tests use authentic published metadata and tiny synthetic bookkeeping
fixtures. They do not load physical arrays or numerical saved states. The
Python suite covers ownership, noncontiguous ranges, resumption, four real-case
preflight ordinals per receiver, one-time preflight reuse, input hashes, scores,
the fixed 50-update DARIA schedule, disk reserve, ACK rejection and the exact
historical H2 packets. The Julia suite tests the guard before numerical code.

## 2. Review the existing H2 predecessor packets

`review_predecessors.py` accepts only the exact two published H2 packets pinned
in `predecessor_packets.json`. It checks both 9,024-case receiver counts,
all 192 aggregate cells per receiver, source/run/input bindings and the
registered preflight/migration evidence. Its output explicitly says
`historical_published_controller_completion_not_fresh_state_audit` and
`fresh_state_audit: false`. This does not create a new state audit, repair an
old run, or extend the exception to Acer's incomplete finalization proof.

On Windows, extract exact Git blob bytes into fresh packet directories first.
Ordinary checkout may convert the old quarter-rate packet's LF endings to
CRLF; do not hash those converted bytes or use PowerShell `>` for extraction.
Save the following snippet as a local operator script outside frozen runs, set
its three paths, then execute it with the installed Python 3.11:

```python
import hashlib, json, pathlib, subprocess
repository = pathlib.Path(r"C:\path\to\publication-checkout")
preparation = repository / "experiments/receiver-compatibility-n2048/dispatch/rate14-20261217/preparation/shards-20261223-001"
destination = pathlib.Path(r"C:\NEW_H2_PREDECESSOR_PACKET_REVIEW")
catalog = json.loads((preparation / "predecessor_packets.json").read_text())
destination.mkdir()  # Must be a fresh directory; preserve failures.
for code in ("R12", "R14"):
    packet = catalog[code]
    output = destination / code
    output.mkdir()
    for name, expected in packet["files"].items():
        ref = catalog["publication_commit"] + ":" + packet["relative_path"] + "/" + name
        data = subprocess.check_output(["git", "-C", str(repository), "cat-file", "blob", ref])
        if hashlib.sha256(data).hexdigest() != expected:
            raise RuntimeError("Published packet bytes differ: " + ref)
        with (output / name).open("xb") as stream:
            stream.write(data)
```

Review each receiver/rate combination into a separate NEW report. For example,
in PowerShell after setting `$Python`, `$Preparation` and `$Packets`:

```powershell
& $Python -B "$Preparation\review_predecessors.py" --packet-dir "$Packets\R12" --rate-code R12 --receiver daria --report C:\NEW_h2_r12_daria_review.json
if ($LASTEXITCODE -ne 0) { throw 'Predecessor review failed; preserve evidence' }
```

Repeat for R12/IRIS, R14/DARIA and R14/IRIS with distinct report paths. Do not
write these review records by hand. Acer still needs its separate, reviewed
H3 finalization proof; a count-only checkpoint is not accepted.

## 3. Authenticate physical inputs on the actual owner

All hosts need the full pinned H1 completion/reference/provenance metadata and
9,024 case receipts. Only the assigned physical objects are required locally.
For Acer, use the already registered Red3–4 delivery; do not regenerate it.
For BIIA, `--object-scope full` permits its original complete object directory.
Use `subset` only for the exact assigned object's union.

```powershell
& $Python -B "$Preparation\shard_intake.py" --inputs $Inputs --shard $Shard --host $Owner --object-scope $ObjectScope --report $NewIntakeReport
if ($LASTEXITCODE -ne 0) { throw 'Intake failed; do not prepare or launch' }
```

Both receivers consume the registered payload, transmitted-waveform, replay,
noise and received-sample hashes. Intake performs no receiver solve. It verifies
the selected objects again on their actual destination host.

## 4. Register a new source, run native preflight, then seek host approval

The actual hostname must be the approved owner. `$HostLock` must be the existing
host-wide numerical lock used by the predecessor jobs, not a new independent
lock. Set `$Package` to the installed offline receiver package. After committing
the preparation, use a new source checkout and output directory:

```powershell
& $Python -B "$Preparation\shard_controller.py" prepare --output $NewOutput --inputs $Inputs --package $Package --shard $Shard --host $Owner --lock $HostLock --intake-report $NewIntakeReport --intake-report-sha256 $IntakeSHA
if ($LASTEXITCODE -ne 0) { throw 'Preparation failed; preserve the output directory' }
& $Python -B "$Preparation\shard_controller.py" preflight --output $NewOutput --shard $Shard --host $Owner --lock $HostLock --julia $Julia --depot $Depot
if ($LASTEXITCODE -ne 0) { throw 'Native preflight failed; no automatic retry' }
```

Every new Python/Julia source, the predecessor catalog and original worker are
included in the new run's file hashes and source snapshots. No legacy run/source
import is accepted. Preflight retains full native/optimized equivalence and
lossless readback for four assigned cases per receiver: share 1 uses
`1,706,6017,6722`; share 2 uses `1505,2210,7521,8226`. The full geometry check
also remains required.

Campaign start imports those four same-run preflight cases per receiver
verbatim, including attempt, receipt, marker and saved-state bytes. The import
record counts them once: 4 reused plus 4,508 remaining cases per receiver.
There is no relabeling. Budgets use 4,512 cases, one worker/thread and at least
10 GiB free plus the write reserve. An unfinished attempt blocks automatic retry.

The NEW owner ACK must include these fields, copied from the actual run and
readiness records, and explicitly reviewed by the owner/operator:

```text
schema_version = 1
status = "authorized"; launch_authorized = true
actual_hostname, owner, shard, job_ids
assignment_plan_sha256, active_queue_sha256
run_sha256, source_commit, readiness_sha256
numerical_lock_path; same_lock_as_predecessors_verified = true
current_worker_count = 0; threads = 1
authorization_reference = the actual approval reference
predecessor_proofs = four {job_id, path, sha256} records
```

This is a schema description, not an authorization. Each predecessor report
must identify its exact own-hydrophone receiver/rate job. BIIA may use the four
generated historical reviews above. Acer's strict reviewed-finalization
interface remains a HOLD until its native/state finalization has an actual
reviewed producer; do not fabricate `passed` flags. No automatic consumer is
installed, and this publication does not supply a completed host ACK.

Only after the real ACK and all preceding gates pass, an authorized owner can
invoke:

```powershell
& $Python -B "$Preparation\shard_controller.py" campaign --output $NewOutput --shard $Shard --host $Owner --lock $HostLock --julia $Julia --depot $Depot --host-ack $HostAck --host-ack-sha256 $HostAckSHA
if ($LASTEXITCODE -ne 0) { throw 'Campaign held or failed; inspect retained evidence before retry' }
```

Completion means only that share's 4,512 cases per receiver. Combining H1 into
9,024-case curves still requires authenticated, disjoint completion from both
owners under the pinned full H1 population.

## Byte preservation

The parent dispatch `.gitattributes` enforces LF for these `.py`, `.jl`, `.json`
and `.md` files. Keep that behavior on Windows. Runtime source bytes must equal
their committed Git blobs; no line-ending tolerance is applied to source hashes.
Do not change old predecessor packet attributes: use the exact-byte extraction
above. Git publication contains no physical input arrays or solver states.
