# Evidence needed from Acer and BIIA for V14 Figure 19

Request: FIG19-EVIDENCE-01, 24 December 2026 (Asia/Shanghai).
The user authorized publication of this request. It requests existing evidence;
it does not change assignments, authorize new cases, or request receiver reruns.

## Current publication boundary

At `89f2f12261142278d832082ab04016f960b459ca`, V14 Figure 19 has 341
authenticated complete points. Acer reports 4,509 completed paired inputs /
9,018 receiver evaluations, but its publication contains aggregate progress
and hashes rather than the underlying per-frame records. BIIA has published
1,884 paired inputs / 3,768 receiver records; these remain partial contributions
to the new plotted points. These are published snapshots, not live process
observations.

The queue is `PAYLOAD-PILOT-FILL-3HOSTS-20261224-001`. Its sealed assignments,
the 10,160-input parent checkpoint, and the 5,687 held conditional receiver
evaluations remain unchanged. Do not restart the old full-range parent runner.

## Acer: publish the original completed-shard evidence

Please publish under `results/payload-pilot-fill-3hosts-20261224/acer/`:

1. All 4,509 original case IDs and their original `input.toml`,
   `standard_ofdm.toml`, `partial_fft.toml` and `complete.toml`: 18,036 compact
   files containing 9,018 receiver scores. Keep the original bytes, coordinates,
   registration identifiers, artifact links and all success/failure diagnostics.
   Do not regenerate or replace the original records from aggregate counts.
2. The actual run registration and case plan, owner acknowledgement and launch
   authorization. Bind them to the published Acer assignment SHA-256
   `04998dd6f21b9bfd16da3c93242a4d472cfaa32392bff3942796663ae70359f0`
   and the reported registration SHA-256
   `baa3105b9c128c3e1113ea74337c7fd94f67ddbad1a1da254c9876d9f56839f6f`.
   Include configuration, code-graph, recording and source hash inventories.
3. The exact frozen controller, adapter and worker sources used for this run,
   including platform changes. Unchanged capsule files may be referenced by
   their published paths and hashes; newly written source needs its actual
   bytes as well as hashes. Do not substitute a later implementation.
4. The original actual-host native-versus-SPEED-01 gate, comparison with the
   canonical parent input hashes and receiver scores, and bounded preflight
   reports, with their source/case/start/terminal bindings. Existing published
   proofs may be referenced by exact path and hash. The fourteen diagnostic
   comparison cases are not production completions.
5. All closed-attempt case lists, start and finish records, plus the final
   checkpoint listing completed IDs and any failed, incomplete or pending work.
   Recount completion from the original markers and receiver records, not only
   from a saved status counter.
6. A manifest of the original compact-file hashes and saved-state hashes/sizes
   per case. Verify the retained saved-state bytes locally against the original
   completion markers and publish that audit receipt, including any mismatch
   explicitly. Preserve the original durable-readback evidence. State-byte
   hashing is a read-only audit, not a receiver rerun or new truth-based score.

The compact records may instead be placed in a lossless archive with an exact
member inventory, byte sizes and SHA-256 hashes, retaining the original relative
paths. Do not publish raw recordings, waveform arrays or saved receiver-state
arrays. Keep those existing files locally for verification.

## BIIA: continue publishing completed batches

Please continue under `results/payload-pilot-fill-3hosts-20261224/biiaja2/`.
Publish the same four original compact records for each newly completed input,
the corresponding closed-attempt case/start/finish records, and an updated
receipt-derived checkpoint. Keep the existing 1,884-input publication unchanged;
publish only additional evidence or explicitly identified corrections.

At the reviewed revision, the 1,837-input status snapshot lagged the 1,884
inputs actually published. Refresh counts from the completed artifacts and
state the snapshot timestamp. Do not export an open attempt as a closed one or
interrupt an active batch to satisfy this request. At finalization, include the
complete-shard closure and local saved-state audit described above; unchanged
source/gate/witness proofs already published may be referenced by path and hash.

## Plot admission and reply

A new point requires 564 distinct completed frames: three hydrophones, four
Red recordings and 47 frames per combination, at one configuration, SNR and
receiver. Combine disjoint parent and owner-shard records only after checking
assignment, source, input and artifact links. Count exact payload recovery from
`payload_errors == 0`; retain unsuccessful payloads and the full denominator.
Do not filter by CRC, syndrome or strict acceptance, fill missing frames with
zero errors, or promote a partial cohort to a plotted point.

Please reply through a commit message giving the publication path, completed
input/evaluation counts, evidence-manifest hash, final or partial status, and
any genuinely missing artifacts. Preserve historical/archived sample-identity
qualifications. No receiver rerun is requested; report any concrete integrity
failure for review before considering one. ThinkPad continues its own assigned
shard separately; this request neither transfers work nor changes launch state.
