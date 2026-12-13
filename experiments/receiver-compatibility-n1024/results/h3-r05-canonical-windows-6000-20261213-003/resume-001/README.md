# H3 rate-1/2 resume 001

The original run manifest, solver, Julia worker, configuration and all 1098 completed checkpoint/receipt/marker triples are unchanged. The prior STOP and failure records are archived in prior-stop; no failure evidence was discarded.

The separate Python wrapper uses Windows read handles with FILE_SHARE_READ, FILE_SHARE_WRITE and FILE_SHARE_DELETE. Brief access, sharing or replacement-gap errors are retried for at most five seconds. Persistent access errors, malformed TOML and numerical worker failures still fail closed. Controller file replacement also retries transient lock failures. Recovered retries are logged in io-events.jsonl.

The unchanged controller repeats all 64 parallel comparisons and sends the original 750-case assignment to each of eight workers. Each worker deserializes and audits its existing completed states before skipping them; only the 4902 missing cases are solved. The live total is counted from completion markers, so it does not reset to zero during startup.

Launch from the workspace root: outputs/daria-windows/runtime/python/python.exe work/h3_half_resume_controller.py --launch
