# Plain normalized-error DARIA H2/H3 transfer package

This is a launch-ready but not deployed package for the sequential H2 and H3
transfer of `DARIA-SIMP-NORMALIZED-ERROR-001`. The receiver is unchanged from
H1. The only scientific variable changed is the hydrophone.

The candidate SHA-256 is
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
Its configuration omits `delta`, selecting the source default `Inf` and the
plain normalized expected squared-error objective. Retained settings are beta
0.8, expected-variance weight 1.0, frequency weight 0.2, lambda 4.0, noise
subtraction 1.0, rho 3.0, and temporal weight 1.0. The schedule is 50 outer
updates, a 60-second post-return classification limit, bit KKT tolerance 1e-8,
50 bit sweeps, and channel KKT tolerance 1e-10.

The exact mechanism, transfer protocol, comparison boundary, and stop rules
are preregistered in `EXPERIMENT_CARD.md`.

## Authenticated populations

`generated/cases-h2.toml` and `generated/cases-h3.toml` authenticate 9,024
cases and 192 cells each against the corresponding frozen reconstruction
scaffolds and receipt-pinned old-DARIA frame tables.

| Hydrophone | Cases | Old-DARIA payload errors | Old-DARIA strict successes |
|---|---:|---:|---:|
| H2 | 9,024 | 546,477 | 4,546 |
| H3 | 9,024 | 417,467 | 5,637 |

There is no matched H2/H3 full-objective baseline. The only provisional
performance gate is aggregate candidate payload errors no greater than 105%
of old DARIA. Anchor and screen stages are integrity-only; their per-case
old-DARIA comparisons are diagnostics.

## Queue order

The queue:

1. waits without the Route-3 lock for the H1 normalized-error campaign,
   paired score, and suite receipt, then authenticates all three;
2. runs a fresh H2 integrity anchor and five-case integrity screen;
3. runs and authenticates all 9,024 H2 cases;
4. repeats the same frozen sequence for H3, even when integrity-clean H2
   evidence has status `complete_failed`; `integrity_failed` never advances;
5. stops after terminal H3 evidence.

The user unit requires and orders itself after
`daria-simp-normalized-error-001.service`.
The queue also polls H1 evidence, and acquires the shared Route-3 lock only
when it is ready to run an H2/H3 stage.

## Dry-run launcher

The hydrophone launcher prints its exact command unless `--execute` is added:

```bash
ROOT=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-simp-normalized-error-red-h2-001/execution-001
python3.11 harness/hydrophone_launcher.py anchor --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py screen --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py prepare --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py run --hydrophone 2 --execution-root "$ROOT"
```

H2 uses attempt ID `DARIA-SIMP-NORMALIZED-ERROR-RED-H2-001`; H3 uses
`DARIA-SIMP-NORMALIZED-ERROR-RED-H3-001`.

## Validation and immutable preparation

```bash
python3.11 -m compileall -q harness queue
python3.11 -m unittest discover -s harness/tests -v
python3.11 -m unittest discover -s queue -p 'test_*.py' -v
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia \
  --startup-file=no -e \
  'for p in ARGS; Meta.parseall(read(p, String)); println("parsed ", p); end' \
  harness/run_profile.jl harness/run_campaign_worker.jl \
  harness/receiver_adapter.jl harness/candidate.jl
systemd-analyze --user verify \
  queue/daria-simp-normalized-error-red-h23-queue-001.service
```

After review, seal the queue-runner hash in `queue/deploy_queue.py` and run it
to create `JadeJcade-runs/daria-simp-normalized-error-red-h23-queue-001/source-001`.
Snapshot creation does not install, enable, or start the service.
