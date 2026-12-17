# Unblocking the two Windows machines

The next work is preparation and completion verification, not a fresh sweep of
already decoded cases. The findings below use public main
`cf03bd305d368401165524ba6f8807018e7e8e93`; they are published snapshots, not a
live inspection of either Windows machine.

| Machine | What the repository establishes | What must happen next |
|---|---|---|
| H2 / `DESKTOP-BIIAJA2` | Both N=2048, rate-1/2 receivers report 9,024 complete cases and zero failed/incomplete cases in `94839d3`. | Prepare and validate a separate quarter-rate input producer. Register the physical inputs before any quarter-rate receiver launch. |
| Acer / `DESKTOP-S3CP09N` | The latest rate-1/2 archive reports 9,024 cases per receiver, but its IRIS status also contains a startup timeout. Counts alone do not establish final completion. | Verify the existing receipt/marker population and retained states in a new finalization-only attempt. Preserve the timeout and do not launch another decode merely to finish bookkeeping. |

## 1. Finish Acer's rate-1/2 verification without repeating decodes

The published controller starts a 900-second startup timer when it spawns Julia.
The worker loads the runtime and audits all retained states before it emits the
next per-case event. A completed population can therefore spend that startup
budget revalidating old states even though no new decode remains. The timeout
does not, by itself, identify a missing or failed decode.

The recovery must authenticate the original registration, source snapshots,
canonical input identities, receipt/marker pairs and state hashes. It must also
check all three native-equivalence report/state pairs for each receiver. Only a complete, consistent
population may produce a separate completion proof. Missing or inconsistent
evidence remains a hold; it is not permission to skip a case or to rerun the
whole population. Preserve the original status journal, timeout, failed attempt
and all result files.

Use the tested [no-decode recovery instructions](../rate12-20261214/recovery-20261217-001/README.md).
The new archive audit verifies all 18,048 receipt/marker pairs and matching
five-hash inputs across receivers. Fresh hashing of Acer's saved states still
has to happen on Acer. The public archive lacks the DARIA `p05` native gate;
the recovery notes identify the current and imported-run lookup locations.
If the current-run evidence cannot be authenticated, retain an evidence hold
rather than copying an old gate or rerunning the whole sweep.

## 2. Prepare the quarter-rate input path on BIIA

Use a separate LF preparation checkout. The scoped `.gitattributes` now keeps
the pinned quarter-rate configuration, JSON and script bytes in LF form even
when Windows Git has `core.autocrlf=true`; binary objects and compressed files
remain binary. The existing queue/configuration hashes are unchanged. This
does not repair an old CRLF checkout in place: keep any local changes and active
runtime intact, and prepare a fresh checkout rather than resetting it.

The runtime smoke test establishes that the pinned configurations load with LDPC
dimensions `(12240, 3060)`. It does not establish that the existing rate-1/2
producer, input consumer or receiver worker supports rate 1/4. Those paths still
contain rate-1/2 geometry and registration checks.

Use a new preparation directory and the frozen runtime's direct configuration
path. Read the pinned quarter-rate configuration, build its modem/code, obtain
the graph evidence and form the three-symbol frame plan. Do not route N=2048
through the generic Rebecca quarter-rate fixture, which selects N=1024 payload
assumptions. Do not modify an active or frozen rate-1/2 checkout.

The input producer must retain the established payload/noise seeds and replay
operations. Its output consists of the five actual arrays—payload, transmitted,
replayed, noise and received—plus their hashes and source/configuration/graph
bindings. Independent verification must establish the original global case
order, signal construction and exact coverage. An input-only sample is a
preparation test, not a complete input registration or a BER result.

The [separate input-preparation tools](preparation-20261217-001/README.md)
provide checked source freezing, a geometry/type-only test, a 24-case physical
sample, full input export, and independent verification. Follow their commands
in that order on the assigned producer. Only the geometry/type test was run on
this ThinkPad; the sample and full physical export must still be validated on
the producer. Preparing inputs does not implement or validate a quarter-rate
receiver worker.

This producer supports BIIA's H1/H2 work only. Acer uses a different Windows
byte-lock protocol; its H3 physical-input exporter still needs a separately
validated lock/process-lifetime adapter. The preparation fails closed there.
Do not use BIIA's exclusive-create lock path on Acer or treat the H1 intake
checker as an H3 exporter.

## 3. Deliver Acer's H1 share from one registered population

BIIA remains the producer of the complete 9,024-case quarter-rate H1 manifest.
Acer receives the Red3–4 objects and case records for global ranges
`[1505,3008]`, `[4513,6016]` and `[7521,9024]`. Its 4,512 cases remain bound to
the same full manifest used by BIIA. Do not renumber the subset, substitute H3
arrays, reconstruct the subset independently or use a rate-1/2 bundle.

Authenticate the complete manifest, its provenance/reference hashes and the
subset's actual object bytes before the two receivers consume them. Both
receivers must use the same registered arrays. A successful intake check is not
a receiver launch authorization.

The [Acer intake checker](handoff/acer/README.md) verifies the complete metadata
population, the exact Red3–4 physical-object union, the 196-file runtime source
closure and externally supplied provenance/source pins. Run it only after
BIIA delivers the real registered population; its unit-test fixtures are not
scientific input data.

## 4. Keep the remaining launch gates explicit

The immutable queue and redistribution remain queued, not armed. Preparation
tools do not change their readiness flags. Before any quarter-rate receiver
launch, each owner still needs the separate registered source, native/optimized
full-state equivalence, two real-input preflight cases per receiver, measured
memory/state/temporary-write budgets, at least 10 GiB free plus the write
reserve, its current host ACK and explicit launch approval. One worker and one
numerical thread remain required; no automatic failed-execution retries.

The order is unchanged: finish both own rate-1/2 receivers, run the owner's own
quarter-rate DARIA then IRIS, and then its H1-share DARIA then IRIS. ThinkPad's
rate-1/2 H1 job is not a cross-host predecessor for these shares.

## Evidence

- H2 completion: `../rate12-20261214/acknowledgements/h2/receiver-complete-20261217-001/`.
- Acer's latest published receipt archive: `../rate12-20261214/partial-20261217-001/`.
- Quarter-rate geometry only: `validation/preflight-20261217/rate14-runtime-smoke.json`.
- Tested fixes: [validation summary](validation/unblock-20261217/verification.json)
  and [real Julia geometry receipt](validation/unblock-20261217/geometry.toml).
  The 104 Python tests pass, including synthetic physical-object checks under
  Python 3.10 with NumPy. The real geometry test generated no physical inputs.
- Current assignments and H1 input owner: `ACTIVE_QUEUE.json` and
  `redistribution-h1-20261217-001/redistribution.json`.

No physical input arrays or receiver results are generated by this handoff.
