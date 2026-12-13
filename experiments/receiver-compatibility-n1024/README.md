# Common N=1024, rate-1/4 receiver adapters

This experiment adapts archived DARIA, REBECCA, IRIS-BP and standalone decoder variants
to the majority comparison geometry: N=1024, a 10,200-bit LDPC word with
2,550 information bits, and pilot ratios 2.5%, 5% and 15%. The registered
payloads contain 2,284, 2,024 and 1,004 bits respectively.

The adapters preserve each source objective, coefficients and native update
policy. Known pilot bits become exact shared constraints for terminal solvers.
IRIS retains its native BP decisions and reports pilot validity in its certificate.
The standalone decoders receive the same channel LLRs, clipped at ±20 as in
the archived smooth-decoder input runners. DARIA retains its raw likelihood
initialization and original joint objective. Payload truth is held separately
and is used only after decoding to score errors.

## Implementations and optimization scope

| Adapter | Configurations | Optimization |
| --- | ---: | --- |
| `daria_adapter.jl` | 34 | Typed solves and symbol/objective buffers for paper DARIA/S1/S2; cached patterns for S1/S2; converted channel matrices for normalized error |
| `rebecca_adapter.jl` | 14 | Compact parity graph and retained message buffers for fast-full and point NMS; fast-full also reuses the DARIA channel buffers |
| `iris_adapter.jl` | 2 aliases | Reuse fit buffers and curvature while soft symbols are fixed; store contributing received rows for each carrier likelihood |
| `decoder_adapter.jl` | 28 default entries | Remove temporary sorting allocations; replace parity projection bisections with exact breakpoint arithmetic and a numerical fallback |

These counts describe selectable configurations, including named aliases and
ablation settings; they are not a count of distinct mathematical algorithms.
All three receiver adapters select `optimized=true` by default. Explicit
`optimized=false` selects the retained reference implementation. Other archived
DARIA and REBECCA variants retain their registered numerical implementation.
S3 retains its 10/50-update SNR policy; LS/parity retains its registered 50 updates; the
REBECCA variants retain their own stopping and time limits. S4 is a projection
kernel, so it is not presented as an independent receiver. Historical failed
or rejected variants remain labeled in the source audit; a runnable adapter
does not establish BER quality or campaign acceptance.

## Offline execution

Use the installed Julia 1.12.6 environment, dependency depot and original local
recordings. The runner never downloads packages or recordings. Source caches
are generated from the repository's own pinned Git objects, avoiding new
archival source copies. Run once after checkout with Python 3.11+:

```sh
python prepare_sources.py --repo /path/to/daria-h23-results
python prepare_sources.py --check
```

The supplied `run_julia.sh` uses the existing Windows/WSL installation
under `/mnt/c/DARIA_H23` when present. Otherwise it uses this checkout's
`code/app/scaffolds`, the prepared source cache and the local `Project.toml` /
`Manifest.toml` with Julia on `PATH`. Its pinned dependencies must already be
installed in the local Julia depot. Other installations can set `DARIA_PACKAGE_ROOT`,
`DARIA_DATA_ROOT`, `JULIA_BIN`, `DARIA_JULIA_PROJECT`, `JULIA_DEPOT_PATH` and
`DARIA_REPO_ROOT`. H1 also needs `DARIA_N1024_H1_SCAFFOLD` pointing to its frozen
reference scaffold; H2/H3 use the packaged scaffolds.

```sh
bash run_julia.sh benchmark.jl --family daria --variant normalized --pilot p05 --hydrophone 2 --snr 18 --frame 1
bash run_julia.sh benchmark.jl --family rebecca --variant rebecca_fast_full --pilot p05 --hydrophone 2 --snr 18 --frame 1
bash run_julia.sh benchmark.jl --family iris --variant iris_bp --pilot p05 --hydrophone 2 --snr 18 --frame 1
```

The runner authenticates waveform reconstruction against the original reference
index, warms both implementations, alternates their execution order and saves
a TOML receipt after each completed decode. Returned words must agree between
the original and optimized arms. It records allocation, GC time, input hashes,
payload errors, syndrome and CRC. Codeword equality on one frame is validation,
not a population speed ranking or a new BER curve.

The complete timing boundary includes per-frame setup and decoding after the
shared acquisition step. Solver-only times are separate fields. REBECCA uses
its own frontend; its boundary excludes the unused DARIA frontend. Immutable
geometry and module loading are prepared before measurement. Thread counts
are one for reproducibility. IRIS uses its native Standard-OFDM frontend on the
corrected waveform, then runs its unchanged BP and feedback schedule. Run heavy
tests and timings sequentially.

## Validation

The [IRIS-BP rate-1/2 campaign](IRIS_CAMPAIGN.md) has separate source-pinned
H1/H2/H3 assignments. Its population worker retains native IRIS-BP stopping,
checks physical-input hashes against the archived half-rate references, and
supports Acer's verified canonical-array bundle. A queued assignment is not
reported as a remote launch.

The [13 December Julia optimization report](validation/IRIS_JULIA_SPEED_20261213.md)
separates implementation speed/allocation measurements from BER evidence.

The separate [s2-log implementation and handoff](S2_LOG.md) documents its
focused regression and source-pinned full H1/H2/H3 campaign runner. It does
not change the existing adapters' defaults.

The [H3 selective-rerun decision](H3_CANONICAL_RERUN_20261212.md) explains why
the paper retains 3,033 canonical results and computes only the 5,991 missing
cases. It distinguishes failure of the exact received-sample comparison from
a claim that Acer's BER measurements are incorrect; original artifacts remain
preserved, and full H3 admission is still conditional on validation.

The current changes to the existing runners are described in
[validation/EXISTING_OFDM_SPEED.md](validation/EXISTING_OFDM_SPEED.md), including
the bounded timing receipts and exact numerical comparisons. These changes
were implemented on a new main-derived branch without merging the separate
single-carrier feature branch.

The fixed-objective S1/S2/S5/S6 experiment has a dedicated
[comparison protocol and offline controller](SPEED_COMPARISON.md). It uses all
12 recorded channels, three pilot ratios, balanced repeated timings and full
state-equivalence checks. S5/S6 reproduce the archived S4 projector in an
isolated module stack; its source hashes and focused correctness receipt are
retained with this experiment.

The latest [completed run007 comparison](results/paper-speed-007/README.md)
validated all 36 cases for the current S1/S2 Julia workspace implementations,
S5 and repaired S6. **S2 with Julia workspace reuse was the unique winner.**
The geometric means of per-case median complete-adapter times were:

| Implementation measured in run007 | Seconds |
| --- | ---: |
| S2 (Julia workspace reuse) | 1.654810 |
| S6 / SPEED-02 (workspace ownership fix) | 1.957914 |
| S5 / SPEED-01 | 2.255521 |
| S1 (Julia workspace reuse) | 2.947315 |

Within run007, S2's speedup over repaired S6 was 1.18317×, with a family-wise
95% confidence interval of 1.13217–1.22424×. All 576 measured decodes and
144 warmups passed their recorded bitwise full-state checks. Every variant
made 5,382 payload errors across 63,744 bits, counted once per distinct input.
All 36 waveform, decoder-input and decoded-word fingerprints, scores and
effective costs match run006. The [independent audit](validation/speed_comparison_run007_audit.json)
passed 78 checks, including 317 snapshot source pins, five external dependencies
and the 13 S1/S2 workspace helper files.

These results use the same paper-DARIA cost function and 50 updates, with early
exit disabled. They measure isolated warm decode latency: pretrial full GC and
allocator trimming are excluded and reported separately. They do not measure
continuous campaign throughput or a full BER curve. The measured source snapshot
is commit `c3e7480fc1c473150ba1f5ba452f5319c52cd4c0`; implementation sources remained
stable throughout the run.

A host-latency episode affected case 31; every slow sample remains included.
The exact host cause is not established. Heap-limit-triggered GC sweeps stayed
at zero, and measured pretrial CHOLMOD retention stayed at four allocation
blocks / 1,222,408 bytes, with no accumulating native-workspace leak. These
counters describe retained memory, not peak memory.

The historical [run006 comparison](results/paper-speed-006/README.md), at commit
`cbe9cca6e3b332db7c528a19857be54916d1987d`, ranked the earlier S1/S2 implementations
and found repaired S6 fastest. Its [audit](validation/speed_comparison_run006_audit.json)
and complete results remain separate. The newer S1/S2 revisions are now tested
by run007; elapsed times from the two runs are not pooled or treated as paired
cross-run speedups. The [run005 snapshot](results/paper-speed-005/README.md)
predates the [S6 native-memory repair](validation/S6_NATIVE_MEMORY.md) and remains
diagnostic evidence. The archived implementations remain unchanged.

The ownership repair also passed [40 native regression assertions](validation/speed_s6_owned_native.toml),
including 1,024 repeated solves with no native byte/block growth and cleanup on
an injected error, and a [249-assertion focused decoder contract](validation/daria_speed_owned_contract.toml).
The earlier 240-assertion speed contract and 65-assertion six-variant test remain
historical evidence. These synthetic checks overlap and their interpreter
timings are not performance measurements.

The broader adapter suite remains an **experimental implementation checkpoint**.
Validation receipts and their limitations are recorded
in [validation/status.json](validation/status.json). The
[unfinished-variant checklist](OPEN_WORK.md) retains the original 76-configuration inventory:
four pinned implementations completed this representative screen, while the other
72 configurations remain outside it. New IRIS aliases, archived methods without
adapters, and profiles still to register are tracked separately. The recorded REBECCA
fixture matched numerical outputs, but one call crossed its unchanged five-second
deadline under background load. That status mismatch is retained as a limitation.
Mixed-degree terminal decoders and the full archived objective/speed matrix
require additional integration validation; source availability is not a pass.
Run the synthetic and recorded-frame checks with:

```sh
bash run_julia.sh test_decoder_adapter.jl
bash run_julia.sh --compile=min -O0 test_decoder_focused.jl
bash run_julia.sh test_daria_adapter.jl
bash run_julia.sh test_rebecca_adapter.jl
bash run_julia.sh test_rebecca_fixture.jl
bash run_julia.sh --depwarn=error test_daria_speed_runners.jl
bash run_julia.sh --depwarn=error test_rebecca_speed.jl --quick
bash run_julia.sh --depwarn=error iris_speed_test_kernels.jl
bash run_julia.sh --depwarn=error iris_speed_test_receiver.jl
```

The adapter work does not replace or relaunch the active N=2048 campaign.
Full H1–H3 BER sweeps and rankings of the broader configuration inventory require
separate campaign runs; archived timing values with different frame sizes, stopping
rules or measurement boundaries must not be pooled.
