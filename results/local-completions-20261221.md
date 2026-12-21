# Completed local results published on 21 December 2026

These packages publish four completed receiver result sets. They preserve the
original execution identities, fixed configurations, receipts and provenance;
no receiver was rerun or tuned for this publication.

| Block length | Code rate | Channel | Receiver | Complete cases | Package |
|---:|---:|---|---|---:|---|
| 1024 | 1/2 | H1 | DARIA s2-log | 9,024 | [H1 package](n1024/r12-20261221-h1/README.md) |
| 1024 | 1/2 | H1 | IRIS-BP | 9,024 | [H1 package](n1024/r12-20261221-h1/README.md) |
| 2048 | 1/2 | H1 | DARIA s2-log | 9,024 | [H1 package](n2048/r12-20261221-h1-daria/README.md) |
| 1024 | 1/4 | H3 | DARIA s2-log | 9,024 | [Canonical H3 package](n1024/r14-20261221-h3-canonical/README.md) |

The N=1024 H1 package retains DARIA's original 188-case prefix and 8,836-case
continuation as separate executions. Its recorded payload, transmitted,
replayed, noise and received-array hashes agree between the two receivers and
with the frozen canonical reference for every corresponding case.

The N=2048 H1 package uses a reviewed, newly registered input population. It
does not establish identity with historical archived waveforms; the original
cross-host transmitter differences and admission review are preserved. It
must not be silently combined with historical alternative-receiver results.

The H3 package joins the canonical 6,000-case prefix with the exact 3,024-case
tail previously published in `cc8abd3`. It excludes the old Acer prefix whose
physical sample identity did not agree with the canonical reference.

Each package documents its verification scope, supplies compact evidence and
recomputed BER data, and includes a standalone verifier and regression tests.
Historical state-hash attestations, fresh state hashes and current presence
checks are distinguished explicitly. Full saved states and physical arrays
remain local: **these packages are not full-state/input backups and do not
authorize deleting their campaign folders**. No manuscript or campaign queue
is changed by this publication.
