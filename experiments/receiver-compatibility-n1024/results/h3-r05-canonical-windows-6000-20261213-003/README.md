# H3 N=1024, code rate 1/2: canonical-input execution

Target: the first 6,000 cases of the 9,024-case canonical ordering, from
`p025-snr00-red1-h3-f01` through `p05-snr30-red4-h3-f31`. This prefix contains
p025 and p05 cases; it does not complete the p15 population.

`status.json` is the live controller record. `campaign_launched` remains false
until the input, serial smoke, and eight-worker reproducibility gates pass.
`completion.json` is created only after all 6,000 persisted states pass readback
audits. A receipt alone is not proof that the whole target has finished.

## Scientific inputs and checks

The input release is
https://github.com/GabrielARL/daria-h23-results/releases/tag/h3-r05-canonical-inputs-6000-20261213-001.
The local archive and every extracted file were checked against the published
SHA-256 manifest. `../input-validation.json` records the independent consumer
verification of all 6,000 cases and all 13,128 distinct objects.

The runner rechecks the exact payload, transmitted, replayed, noise, and received
bytes for each case. It recomputes acquisition and decoder initialization from
the canonical received samples on Windows. Corrected waveform hashes are saved
as separate diagnostics. No previous receiver result is imported.

The frozen decoder source checkout remains at
`4306aedf00411711f4ca651c4e34071bb1176308`. New orchestration and array loading
live in `work/h3_half_canonical_*`; `work/h3_half_adapter.jl` provides the
previously checked half-rate geometry and decoder setup. The scientific schedule
remains 50 s2-log updates, without early termination. Float64/ComplexF64 sample
precision and all numerical gates are retained.

Before production, four serial smoke cases compare native, optimized, repeated,
and deserialized full states and traces. Eight workers then each perform eight
solves against those serial states (64 exact full-state/trace comparisons).
The validated source closure is copied into `source_snapshot/` and bound by
`run.toml` before the first production command.

## Offline execution and status

All inputs, the Julia 1.12.6 runtime, Python, packages, and numerical libraries
are local. Production makes no GitHub or download calls. The eight Julia workers
each have one numerical thread and a distinct logical CPU affinity. A 768 MB
Julia heap hint encourages collection; it is not a hard process-memory limit.
The controller records actual working sets, CPU time, and available physical
memory. A physical-memory reserve below 1 GiB stops the job.

From the original workspace root, launch the controller with:

```powershell
& outputs/daria-windows/runtime/python/python.exe work/h3_half_canonical_controller.py
```

Keep the launching process alive. A controller lock rejects simultaneous
launches. No internet connection is needed after the input files are present.

To request a graceful pause, create an empty file named `STOP` in this execution
directory. Workers finish their current case and save its state before exiting.
Before resuming, review and preserve any failure or incomplete artifacts. The
controller deliberately refuses an unresolved `STOP` or `failure.json`; it does
not silently erase failed evidence or change reference hashes. Completed cases
are audited before reuse. Resuming repeats the eight-worker comparison check.

Each new result has a serialized full state in `states/`, a scored receipt in
`cases/`, and a hash-bound completion marker in `case_completion/`. State writing
precedes payload truth scoring. The production target is divided into eight
disjoint assignments of 750 cases.

## Preflight corrections

Execution 001 passed all four numerical smoke cases and state readbacks, then stopped on a command-result dictionary typing error before production. That reporting bug was fixed and regression tested. Execution 002 stopped at full-state comparison; investigation found its copied first smoke checkpoint no longer matched the original SHA-256. One stored parity projection-input value differed, while the validated original remained intact. The cause of the byte change is undetermined; the changed copy and both failures are preserved.

Execution 003 copies only the authenticated original smoke states, verifies every destination after copying, checks all checkpoint hashes before starting workers, and hashes the exact bytes before deserializing each checkpoint. Checkpoint files are included in the frozen run source manifest. No numerical tolerance, reference hash, input sample, or solver equation was changed. A fresh eight-worker comparison gate still precedes production.
