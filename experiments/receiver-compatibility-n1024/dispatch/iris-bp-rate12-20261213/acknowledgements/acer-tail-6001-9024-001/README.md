# Acer IRIS H3 remaining cases

The user queued the rest of N=1024, rate 1/2, H3. Case 6000 already belongs to the active output, so this adds **6001–9024: 3024 cases**, with no duplicates or gaps.

| Order | Job | Cases | Current prerequisite |
| --- | --- | --- | --- |
| 1 | IRIS-R12-H3-002 | 6001–8272 (2272) | Canonical physical-array export and new immutable bundle/adapter pins |
| 2 | IRIS-R12-H3-003 | 8273–9024 (752) | Independent p15/Red4 references, canonical arrays and new immutable pins |

The active IRIS output is `C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\iris-r12-h3-execution-003` with run SHA `572af9c7dea5a9f3129dd352ece8e811e400abe35d9a79e60283bcc3179a3919`. It continues unchanged through case 6000. Each follow-up uses a separate output and starts only after its predecessor completes and releases its locks. The existing 6000-case input bundle is not extended or rewritten.

**This queue is blocked, not executable or offline-ready yet.** The only published canonical-array release covers cases 1–6000. The pinned loader at `4605e5f283b317c1ab4cb9000f0466257a290995` explicitly admits only that bundle. New tail arrays and loader/reference pins must be separately registered; dropping another folder into place cannot satisfy the current loader.

For the canonical producer: `requests/cases-6001-8272/canonical-input-request.toml` contains the existing independent five-field expectations and seed/snapshot/configuration records. Export input arrays only on the pinned canonical host; do not run a receiver or replace expected hashes to match an export. Deliver immutable completion, request and provenance hashes, case metadata, array bytes and an archive checksum. The final 752 case IDs are listed separately because the archived independent references are missing. Obtain and register those references with independent provenance before producing/validating their array bundle.

Receiver likelihood, native stopping and BP budgets remain unchanged: legacy likelihood, at most four calls, eight iterations per call, one worker/thread. Native tests, a two-case preflight, complete raw/BP equality, state round trips and measured storage checks gate each launch. Preserve unsuccessful decode outcomes and all states; no automatic retry of a failed execution. Keep at least 10 GiB free plus the remaining-state estimate and 50% margin. Full-population completion may be claimed only after the disjoint three ranges together authenticate all 9024 cases.

Automatic follow-up in this chat checks for the missing delivery and prepares a separately registered offline runner when it becomes available. The queue and scientific state remain local while internet is unavailable. Numerical execution will not require internet once inputs and the runner are staged. This registration does not claim that the tail has launched.
