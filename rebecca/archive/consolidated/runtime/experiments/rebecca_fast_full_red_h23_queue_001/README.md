# REBECCA fast-full H2 then H3 queue

This package only orchestrates two separately prepared, frozen campaigns:

1. `/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h2-curve-001-a1`
2. `/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h3-curve-001-a1`

It runs H2 on logical CPUs `0,2`, requires the frozen validator and the
hash-authenticated `campaign_completion.toml` to report a complete 9,024-case,
192-cell BER campaign, and only then starts H3 on the same two CPUs.

The queue is receipt-safe across a normal stop or reboot. A signal pauses it
without creating a failure receipt; the enabled user service can resume the
remaining atomic cases at the next start. A scientific, source-integrity, or
orchestration failure writes `queue_failure.toml` with
`automatic_retry_authorized = false`, blocks H3, and prevents an automatic
retry until that receipt is reviewed. The service intentionally uses
`Restart=no`.

Queue state is written under
`/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h23-queue-001`.
`queue_state.toml`, `queue-events.log`, validation logs, launcher logs, and the
terminal queue receipt are written with a temporary-file, fsync, and atomic
rename protocol.

Preparation and the truth-free preflight of both campaigns are prerequisites.
This package never prepares, edits, deletes, or repairs scientific artifacts.
The included service file is a deployment template; creating this package does
not install, enable, or start it.

Run the non-scientific unit tests with:

```sh
cd /home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runtime/experiments/rebecca_fast_full_red_h23_queue_001
python3 -B -m unittest -v test_queue.py
```
