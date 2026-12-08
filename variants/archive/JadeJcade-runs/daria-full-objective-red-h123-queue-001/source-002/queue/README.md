# Full-objective DARIA H1/H2/H3 queue

This queue is an orchestration layer. It does not reuse H2/H3 results from the
older REBECCA campaign. Its order is fixed:

1. wait for and authenticate the terminal 9,024-case H1 campaign;
2. run and authenticate a fresh H2 anchor and five-case screen;
3. prepare, run/resume and authenticate all 9,024 H2 cases;
4. repeat the fresh gates and full campaign for H3;
5. re-enable and start `daria-exact-ev-unscaled-h1-001.path`.

The queue accepts `complete_passed` and `complete_failed` as terminal scientific
measurements only when the frozen controller authenticates 9,024 cases, 48
chunks, all aggregate hashes and a complete scored population. Thus a failed
performance comparison is retained as a valid result; an incomplete or corrupt
campaign stops the queue.

The queue is restart safe. Existing artifacts are authenticated and skipped,
partial full campaigns resume through their frozen controller, and no output is
deleted or overwritten. A failure creates `queue-failure.json` and requires
operator review. Exit status 2 prevents the systemd unit from repeatedly
retrying a declared scientific or integrity failure. A resumable controller or
operating-system failure exits 75 without a failure receipt, so systemd retries
after 60 seconds. An operator stop pauses cleanly with exit status 0.

The H2/H3 manifests and controllers pin one worker; their second-worker
promotion threshold is 65,536 MiB, above the host's physical memory.

Before installation, seal `PINNED_SOURCE_SHA256` and the externally reviewed
queue-runner hash in `deploy_queue.py`. Then create the immutable snapshot and
run validation from that snapshot:

```text
/usr/bin/python3.11 -B deploy_queue.py
SNAP=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-full-objective-red-h123-queue-001/source-002
/usr/bin/python3.11 -B "$SNAP/queue/run_h123_queue.py" preflight
/usr/bin/python3.11 -B -m unittest -v "$SNAP/queue/test_h123_queue.py"
systemd-analyze --user verify "$SNAP/queue/daria-full-objective-red-h123-queue-001.service"
```

Launching is deliberately separate. The existing ablation path must be
inactive and not enabled, while its service and evidence remain untouched. A
linked-but-inactive unit definition is accepted because it is not armed.
Install the reviewed unit under `~/.config/systemd/user/`, reload the user
manager, then enable and start the queue. The queue restores the ablation path
only after H2 and H3 reach authenticated terminal populations.
