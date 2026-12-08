# Plain normalized-error DARIA H2/H3 queue

This restart-safe queue extends the frozen H1 normalized-error receiver to H2
and H3 in that order. It never acquires the shared Route-3 lock while waiting
for H1. The systemd unit requires and is ordered after the H1 oneshot, and every executable
H2/H3 stage separately acquires the same lock.

Before H2 starts, the queue authenticates the H1 9,024-case aggregation,
`full-score-normalized_error.json`, `full-outcome-normalized_error.txt`, and
`suite-completion.txt`. This authentication is required even if the H1 suite
retained its baseline after a valid failed score.

Each hydrophone receives a fresh deterministic anchor and five-case screen.
They are integrity gates only: old-DARIA payload errors, syndrome, CRC, and
strict success are diagnostics and cannot prevent the full campaign. A valid
H2 full campaign with status `complete_failed` is retained and H3 still runs.
An `integrity_failed` or incomplete H2 terminal stops the queue and cannot be
reclassified as a scientific miss.

The H2/H3 full diagnostic has no matched full-objective baseline. Its only
provisional performance gate is aggregate payload errors within 5% of
authenticated old DARIA. The queue labels that comparison boundary in every
manifest and terminal summary.

## Immutable snapshot

After reviewing and sealing the runner hash in `deploy_queue.py`:

```bash
/usr/bin/python3.11 -B deploy_queue.py
SNAP=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-simp-normalized-error-red-h23-queue-001/source-001
/usr/bin/python3.11 -B "$SNAP/queue/run_h123_queue.py" preflight
/usr/bin/python3.11 -B -m unittest discover \
  -s "$SNAP/queue" -p 'test_*.py' -v
systemd-analyze --user verify \
  "$SNAP/queue/daria-simp-normalized-error-red-h23-queue-001.service"
```

Snapshot creation is deliberately separate from service installation and
launch. The deployment script refuses to replace an existing snapshot.
