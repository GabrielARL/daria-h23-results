# Acer H3 half-rate: finalize saved results without decoding again

This recovery is only for the registered N=2048, rate-1/2, H3 run below. It does
not launch a receiver, generate inputs, change a queue, clear a STOP/lock file,
or rewrite any existing status, failure, receipt or completion file.

## What is already verified

The pinned `partial-20261217-001/partial-results.tar.gz` contains complete
receipt/marker coverage: 9,024 DARIA cases and 9,024 IRIS cases. Every case has
the same five recorded physical-input hashes across the two receivers. All
payloads, including failed decodes, remain in the denominators.

| Receiver | Payload errors | Payload bits |
| --- | ---: | ---: |
| DARIA s2-log | 4,772,674 | 46,816,512 |
| IRIS-BP | 7,757,040 | 46,816,512 |

`archive-audit-final.json` records the final metadata-only check. The archive
does not contain the full saved states. Its receipts attest the original
lossless readback; this audit does not freshly inspect those remote states.
`archive-audit.json` is the preserved earlier audit, with its original helper
hash.

## Why another normal campaign launch can time out

The existing controller's 900-second startup budget applies while the worker's
latest event has no case ID. The worker emits `loading`, imports its runtime,
then audits all retained states before reaching the per-case skip logic. The
published receipts account for 42,224,506,524 bytes of compressed saved states.
A startup timeout during this path does not establish that a decode is missing.
The published IRIS failure says `Startup time budget exceeded; evidence
retained`; available metadata does not establish how its time was divided
between runtime loading and the saved-state audit.

Do not retry `controller.py --phase campaign` to perform finalization. The new
helper uses Python hashing and metadata checks only, with no Julia import or
child-process launch.

## Evidence that must still exist on Acer

The helper requires the original 18,048 case states and **all three native gate
report/state pairs for each receiver**. Reports must belong to the current run,
declare full native/optimized result equality, BP scratch equality and unchanged
input, and authenticate the exact saved gate bytes. Missing or mismatched
evidence produces `status: evidence_hold`, exit code 2 and no completion proof.
Validation inventories are checked before the large case-state hashing pass.

The public archive contains DARIA `p025` and `p15` native gate reports, but no
DARIA `p05` report. First check the current Acer directory:

```text
C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-repaired-sequence-20261216-005\daria\validation\p05.toml
C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-repaired-sequence-20261216-005\daria\validation\p05.jls.gz
```

If absent, the registration identifies a 7,148-case DARIA import from source
`6bf9fef090bb9831b7eab712056aa713afc8e7fa`, original run SHA
`c9e91a315bb551ba7eaae06bc12f602a13d6b6671f604d4a36b2da9af89545fc`.
Its published original registration locates its output at:

```text
C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-receivers-20261215-001\daria
```

Look there for `validation\p05.toml`, its `.jls.gz`, the original `run.toml`,
and corresponding import/first-gate receipt evidence. Preserve and report their
paths and hashes for review. **Do not copy, edit or relabel an old-run gate as
a current-run gate.** The strict helper deliberately rejects a foreign run SHA;
an authenticated import mapping, if needed, must be reviewed separately. The
all-pilot synthetic assertions from commit `819c32f` do not replace this saved
physical-case gate. No missing gate is recreated by this recovery.

## Run on Acer only

Use a current publication/preparation checkout for these new files; do not
modify the frozen receiver checkout `work\fix-n2048-results`. Stop/wait for
other Julia activity first. The helper must acquire both the existing global
numerical lock and the original controller lock, and it refuses any running
Julia process. It never creates or clears those locks.

Example PowerShell, replacing `$Recovery` with this directory in that checkout:

```powershell
$Recovery = 'C:\path\to\publication-checkout\experiments\receiver-compatibility-n2048\dispatch\rate12-20261214\recovery-20261217-001'
$Python = 'C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\daria-windows\runtime\python\python.exe'
$Registration = 'C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-repaired-sequence-20261216-005\registration.toml'
$ProofDirectory = 'C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-finalization-20261217-001'
& $Python -B -m unittest discover -s $Recovery -p test_finalize_saved.py
if ($LASTEXITCODE -ne 0) { throw 'Recovery tests failed' }
New-Item -ItemType Directory -Path $ProofDirectory -ErrorAction Stop
& $Python -B "$Recovery\finalize_saved.py" finalize-local --registration $Registration --proof "$ProofDirectory\completion-proof.json"
if ($LASTEXITCODE -ne 0) { throw 'Evidence hold: preserve the report; do not rerun receivers' }
```

The proof path must be new and outside the original results, inputs, frozen
source and runtime. The helper checks 629 registered source records against
both live bytes and immutable snapshots, the four canonical registry pins,
all receipts/markers, all six native gate states and all 18,048 compressed case
states. It preserves a before/after inventory of current failures, statuses,
`status.json.journal` directories, sequence evidence and controller logs.
Source and registry checks are repeated after the saved-state pass.

A successful proof establishes fresh **compressed-state hashes** and the
preserved original readback attestations. It explicitly does not repeat native
state deserialization, receiver decoding, or physical-array object hashing.
Publish the new proof plus preserved failure/journal evidence for final review;
do not overwrite the old failure or claim its original process exited normally.
This does not automatically arm or start any rate-1/4 job.

## Reproduce the published archive audit (any Python 3.11+ host)

```text
python -B finalize_saved.py audit-archive --archive ../partial-20261217-001/partial-results.tar.gz
```

Optional `--proof` writes a new file exclusively. No archive extraction occurs.
