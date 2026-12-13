# H3 half-rate resume 002

The user authorized repair after Windows denied replacement of status.json for more than the previous five-second retry window. The failure affected progress publication. All 4005 saved state/receipt/completion-marker triples were authenticated before restart, including exact agreement with the original 1098 published cases. The prior STOP, failure and status are preserved in prior-stop. The original run.toml, scientific source closure, Julia worker, inputs, stopping rules and numerical configuration are unchanged.

The new supervision adapter first fsyncs an immutable progress snapshot with an embedded SHA-256 digest, then attempts to replace the conventional status.json mirror. Only an access/sharing error replacing this mirror is deferred. Other I/O failures, invalid JSON/digests, checkpoints, input gates, command publication, receiver failures and numerical validation remain strict. Readers use h3_status_journal.latest(path), which selects and authenticates the newest complete immutable snapshot. Files ending in .tmp are never selected. Monitoring reads close their Windows shared-delete handles before displaying results.

Seven regression tests cover a real independent process holding a Windows read handle, an exclusive Windows handle, continued progress and terminal-state visibility under those locks, recovery after unlock, restart with an unfinished snapshot, snapshot corruption, disk failure, strict checkpoint behavior and malformed JSON. This does not change the numerical execution.

The separate controller resumes with eight CPU-pinned single-thread Julia workers. Before production it authenticates the serial smoke and repeats 64 exact full-state/trace comparisons. Each unchanged worker hashes and deserializes its saved states before skipping their solves. The saved total starts at 4005, leaving 1995 cases. resume-verification.json is written only after every lane has saved an authenticated new production case, all 4005 prior receipt/marker hashes remain identical and all eight workers are CPU-active.

IRIS remains queued behind S2. The registered iris_h3_handoff_v2.py and iris_h3_windows_controller_v2.py adapters use the same durable telemetry without modifying pinned receiver source or original queue files. The watcher still requires authenticated 6000-case S2 completion, all eight prior workers stopped, both predecessor locks released, native tests, and successful two-case IRIS preflight before continuing the same IRIS output. No failed receiver is automatically retried.

Local commands from the workspace root:

    outputs/daria-windows/runtime/python/python.exe work/h3_half_resume002_controller.py
    outputs/daria-windows/runtime/python/python.exe work/iris_h3_handoff_v2.py

These are already running when this evidence is published. The S2 wrapper refuses an unreviewed second launch. Source hashes and preservation evidence are registered in registration.json. Keep old receipts and failure records; use the campaign STOP file for a graceful pause.
