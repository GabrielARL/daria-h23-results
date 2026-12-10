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

The [published run005 snapshot](results/paper-speed-005/README.md) preserves
partial timings from before the [S6 native-memory repair](validation/S6_NATIVE_MEMORY.md),
with its source-pinned plan and compressed raw receipts. It is diagnostic
evidence, not a speed winner. The [completed repaired-S6 comparison](results/paper-speed-006/README.md)
validated all 36 cases, with 576 measured decodes and 144 warmups. All 720
full-state comparisons were bitwise equal; the [independent receipt audit](validation/speed_comparison_run006_audit.json)
records the validation gates. Every variant made 5,382 payload errors across
63,744 bits, counted once per distinct input rather than once per timing repeat.

S6 / SPEED-02 **with the workspace ownership fix** was the unique speed winner
among these four source-pinned implementations. The geometric means of per-case
median complete-adapter times were:

| Implementation measured in run006 | Seconds |
| --- | ---: |
| S6 / SPEED-02 (workspace ownership fix) | 1.901474 |
| S5 / SPEED-01 | 2.163317 |
| S2 | 2.452866 |
| S1 | 3.402455 |

These results use the same paper-DARIA cost function and 50 updates, with early
exit disabled. They measure isolated warm decode latency: pretrial full GC and
allocator trimming are excluded and reported separately. They do not measure
continuous campaign throughput or a full BER curve. The measured source snapshot
is commit `cbe9cca6e3b332db7c528a19857be54916d1987d`. The later S1/S2 OFDM workspace
revisions from `bf3d036`, merged after measurement, are **not ranked by run006**.
The archived implementations remain unchanged.

The [run007 comparison](results/paper-speed-007/README.md) tests those newer
S1/S2 workspace implementations against S5 and repaired S6 on the same 36
inputs and protocol. Its report records completion status and validation gates
separately; measurements from the two source revisions are not pooled.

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
