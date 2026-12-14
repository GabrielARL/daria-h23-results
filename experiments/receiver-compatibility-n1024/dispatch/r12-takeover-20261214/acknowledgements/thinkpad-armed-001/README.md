# ThinkPad H3 takeover queue: arming archive

This archive records the existing N1024 rate-1/2 H3 DARIA queue. It is armed
to wait for the authenticated completion of local H1, then process only H3
cases 6001-8272. It is not an N2048 runner or an input-generation delivery.

The original [accepted transfer](../../queue.json) remains unchanged. This
separate acknowledgement records implementation and arming, not new receiver
results. `arming-verified.json` is the immutable historical arming check;
`status-snapshot.json` records the later publication-time check. Read their
timestamps rather than treating either file as live status.

## Execution boundary

The queue requires all 9,024 local H1 cases to complete successfully and the
machine numerical lock to be released. It then runs two new H3 cases, verifies
their receipt/marker/state hashes, canonical physical-array identities and
lossless state readback before payload scoring, and measures peak RSS and
retained-state bytes. Only a passed preflight can start the remaining 2,270
cases. The first two cases are retained, not recomputed.

The scientific source remains `6840bb2a8076d50f799940da3f5107b42b555b0c`.
The unchanged canonical loader is from
`047ce5e2afce1acbc4822b0ef711ca55f68e41fb`. The published 6,000-case H3 prefix
remains bound to `b7588551f73219ac85679e9b059bb5e8c017e881`; the local prefix
proof checks its case/physical identities but does not claim to rehash its
21 GiB of saved states on this machine.

No H3 numerical preflight had run at the recorded arming/publication checks.
The 30 Python tests are static or mocked controller tests, not receiver trials.
The earlier Julia syntax and non-numerical self-test checks are recorded in the
arming receipt. No completion, BER curve or production memory measurement is
claimed by this archive.

The queue preserves a 10 GiB reserve, uses one numerical worker/thread and
does not automatically retry failures. It neither interrupts H1 nor restarts
remote N1024 work. N2048 ownership is unchanged. The 2,293 transferred cases
without independent input references remain pending; no arrays were generated
to fill that gap.

## Archived files and immutable support references

`implementation/` contains byte-identical copies of the active queue, wrapper,
tests, authorization, configuration and predecessor proof. The original
execution directory is
`/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-takeover-20261214-001`.

These are ThinkPad-specific execution files, not a portable launcher. Their
absolute paths and prerequisite H1 service are intentional. Do not run the
archived queue from this checkout or change an active source/configuration to
make the archive executable. The service unit is an evidence copy, not an
installation request. No lock file, raw capture, canonical signal object,
receiver state or partial result is included.

Seven unchanged support blobs already exist in Git. Rather than duplicate
1.5 MB of existing content, `support-references.json` gives their exact commit,
repository path, SHA256, size and original local path. Each was read from the
immutable Git object and checked against the active configuration. The source
closure therefore includes these references; the support tree is not physically
duplicated under `implementation/`. Recreate those exact relative paths from
the listed immutable blobs in a separate review directory before running
`test_h3_tail_static.py` there. This does not require input generation or a
receiver launch.

Run `python3.11 -B verify_publication.py` in this directory to verify the local
publication inventory, configuration pins and immutable support blobs. The
validator is read-only and does not start Julia or a campaign. The mocked queue
tests can also run in `implementation/` with
`python3.11 -B -m unittest -q test_queue.py`.
