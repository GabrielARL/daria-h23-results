# s2-log: implementation and full-curve handoff

The approved name `s2-log` denotes the existing S2 receiver with the fixed
observation loss `g(E) = 2log1p(E/2)` and weight `w(E) = 2/(2+E)`.
It uses the existing normalized energy `E = (M+U)/v`; the same weight applies
to both terms. The constant 2 matches the slope and curvature at zero of
`2(sqrt(1+E)-1)`; it was not selected by tuning bit error rate (BER).
No new loss scale, smoothing constant, floor, cap, or decoder is introduced.

Use `LogErrorTunedBackend` for subsequent evaluation. Its cleanup removes
temporary validation arrays and unused logarithm evaluations in the private
weight calculation. It retains the original loss, arithmetic order, public
statistics, and error behavior. The original `LogErrorBackend` remains here
for source authentication and regression tests, not as a second campaign arm.
Neither implementation changes existing adapter defaults.

## Check the committed implementation

Follow [the offline environment setup](README.md#offline-execution), including
the pinned Julia 1.12.6 runtime, dependencies, and native source cache. Then run
from this directory:

```sh
python3.11 prepare_sources.py --repo ../..
python3.11 prepare_sources.py --check
bash run_julia.sh log_error_tuned_test.jl
```

The focused regression uses generated small problems, not the recordings. It
checks scalar identities, derivatives, invalid-value handling, source isolation,
and complete native/original/tuned results over 50 updates. The verified run
passed 355 assertions. Keep all six `log_error_{backend,test,card}` and
`log_error_tuned_{backend,test,card}` files together: the preparation checks
authenticate the original files as well as the tuned files. The cards are
frozen historical records; their absolute output/control paths describe the
development experiments and are not new campaign destinations.

## Full-curve campaign runner

The separate `s2_log_campaign.jl` now connects the authenticated fixtures to
the frozen backend without changing `daria_adapter.jl` or its defaults.
`s2_log_controller.py` supervises one worker, saves launch and progress records,
and stops without automatic retries if the worker fails. It requires Python
3.11 or later. Both the Julia runner and Python controller have focused tests:

```sh
bash run_julia.sh s2_log_campaign.jl --self-test
python3.11 -m unittest test_s2_log_controller.py
```

After preparing the offline environment and checking which hydrophone is
claimed, run from this directory, replacing the output path with a new absolute
path. H2/H3 hosts must substitute their own assigned hydrophone:

```sh
s2log_source_commit=$(git rev-parse HEAD)
python3.11 s2_log_controller.py --hydrophone 1 \
  --output /absolute/path/to/new-s2log-h1-run \
  --source-commit "$s2log_source_commit" --runner-dir "$PWD"
```

The original allocation assigned this host H1. On 12 December, the user also
authorized only H3 cases 6001–9024 here; see the [H3 work split](S2_LOG_H3_SPLIT.md).
This does not authorize other H3 cases or a new campaign. H1 also requires the frozen
`DARIA_N1024_H1_SCAFFOLD` described in the offline setup. Use one numerical
worker and the registered memory limits; do not launch other campaigns in
parallel here. A retained `STOP` file in the output directory requests a stop.
The controller authenticates completion and summary hashes rather than
treating a progress count or process exit alone as completion.

When the authenticated original s2-log screen is available locally, set
`DARIA_S2LOG_REFERENCE_ROOT` to that preserved run root before launching.
The runner binds its run, summary, audit, and twelve assigned-hydrophone
states; performs one unscored full-state equality check against a saved anchor;
and imports those completed cases after checking their reconstructed inputs,
configuration, state, word, and scores. Imported cases are not recomputed and
are excluded from new timing measurements. The remaining cases use fresh
solver state. This local H1 launch uses that reference check and reuse path.
The reference root is frozen into the run registration and cannot change on
resume.

All new returned states and traces are saved before scoring. Each completed
case has a receipt, state hash, and completion marker. Resume authenticates
these artifacts and the immutable source registration; incomplete or foreign
artifacts stop the run rather than being overwritten. Keep all full states
local while incomplete. The approximately 19 GB state-storage estimate is for
one complete hydrophone population, with an additional 10 GiB free-space guard.

The local `log_error_tuned_compare.jl` diagnostic is intentionally not packaged:
it repeats exactly 36 archived cases and requires machine-local historical
states and receipts. It cannot produce the full curves below.

The new runner loads the pinned native SPEED-S2 module and uses this backend
API:

```julia
include("log_error_tuned_backend.jl")
prepared = LogErrorTunedBackend.prepare!(base_speed_s2)
config = LogErrorTunedBackend.make_config(prepared, native_temporal_config)
raw = Base.invokelatest(LogErrorTunedBackend.solve,
    prepared, problem, C0, b0;
    plan, config, owned=true,
    iterations=50, early_stop_on_accepted=false,
    channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10)
```

The variables in this example are the existing adapter's native problem,
initialization, plan, and configuration; it is not a standalone run command.
`make_config` preserves the original coordinate configuration and prior objects.
The campaign card is `s2_log_campaign_card.toml`. The source commit, full source
snapshot (including native LDPC tools), configuration, case list, and output
root are frozen into a new s2-log run. Do not modify or relabel the existing
plain normalized-error campaign.

## What should be run

First check for authenticated completed s2-log results and resume verified
cases rather than recomputing them. Evaluate the tuned implementation once on
the complete existing N=1024, rate-1/4 population:

| Axis | Values |
| --- | --- |
| Hydrophone | H1, H2, H3 |
| Pilot ratio | 2.5%, 5%, 15% (`p025`, `p05`, `p15`) |
| Red capture | 1, 2, 3, 4 |
| Signal-to-noise ratio (SNR) | 0:2:30 dB |
| Frame | 1:47 |

This is 9,024 cases and 192 capture/pilot/SNR cells per hydrophone:
27,072 cases total. All cells contain 47 frames.

### Machine allocation

User request, 11 December 2026:

- H1 is claimed by this machine, `gabiel-ThinkPad-L440`.
- One of the other two machines should take H2 only.
- The remaining machine should take H3 only.

Each lane contains 9,024 cases. The remote hosts must claim different lanes
and record their hostname, exact source commit, and output root before
launching. Do not duplicate H1, a completed authenticated case, or a case
already owned by an active compatible run. Work independently; no hydrophone
lane needs to wait for another lane's results.

These are a local ownership claim and remote work requests, not evidence of
remote acknowledgement or running jobs. Inspect the live controller, worker,
locks, and case receipts before reporting a launch or completion. Repository
publication does not start a job on another machine.

The user-approved [12 December H3 split](S2_LOG_H3_SPLIT.md) supersedes the
original H3 allocation: Acer owns cases 1–6000 and this host owns 6001–9024.
Use the explicit range arguments and a new output root for the latter.

Keep 50 forced outer updates with early stopping disabled, one native S2 bit
update per outer iteration, and channel/nonincrease tolerances `1e-10`.
There is no separate bit tolerance or inner-sweep count in this S2 update;
the earlier instruction about `1e-8` and 50 bit sweeps was incorrect. This is
a correction to the handoff, not a change to the verified backend.
Preserve `beta=0.8`, `rho=3`, anchor weight `4`, frequency smoothness
weight `0.2`, expected-variance weight `1`, the existing normalization, and the
native pilot-derived prior. Authenticate these settings against the frozen
configuration rather than reconstructing them from this summary.

Use the same payload, transmitted waveform, received samples, noise
realization, code, and initialization as the corresponding authenticated
baseline case, and verify the existing identity hashes. Score every returned
case, including wrong or rejected words. Report payload errors and BER,
CRC, syndrome, strict success, false accepts, allocation, and elapsed time.
Retain complete states, traces, numerical certificates, input/source hashes,
and completion receipts. Stop and preserve the first numerical or integrity
failure; do not report a successful subset as a complete curve.

Existing S2 curves do not substitute for this evaluation because s2-log changes
the loss. Existing baseline and alternative-receiver results can be reused
when their received samples, code, configuration, and identity hashes agree.
There is no need to run both original and tuned s2-log. Larger N and other
code rates require separate validation and are not covered by this package's
current numerical evidence.

## Published campaign results

The [complete H1 results](results/s2-log-h1-20261212-final-001/README.md)
contain all 9,024 registered cases: 192 cells with 47 frames each. The run
finished on 12 December 2026 at 04:19 China time, using the unchanged source
commit `d6a6858`. The export includes per-case records, cell totals, and
48 BER-versus-SNR rows, each combining all four captures at one pilot ratio
and SNR. It contains 9,012 new solves and 12 authenticated imports; the new
solve count includes the one completed preflight case.

The [completed H3 range 6001–9024](results/s2-log-h3-tail-6001-9024-20261212-001/README.md)
contains all 3,024 cases assigned to the ThinkPad. It finished on 12 December
2026 at 14:00:47 China time, using source commit `4867be4e`. It contains 3,020
new solves, including the preflight case, and four authenticated imports.
The export includes the terminal receipts, per-case records, all 192 cell
positions, and the frozen source files other than binary solver states.
Every local saved-state hash was checked; the states themselves remain local.

This completes the assigned range, not H3. Its coverage is 64 complete p15
cells and 16 frames of the last p05 cell. Acer's
[5,284-case snapshot](results/s2-log-h3-snapshots/20261212T074446494870Z.json),
published at `6b21471`, records a stop at case 5285 after a replayed-sample
identity check failed. That snapshot and this range have no overlapping case
IDs, but cases 5285–6000 are absent from their combined published coverage.
Neither the failed case nor those missing cases were rerun for this export.
The records remain separate; no complete H3 curve or cross-host speed
comparison is claimed.

Historical partial snapshots remain available:

- [H1: the earlier 1,342-case snapshot](results/s2-log-h1-20261211-partial-001/README.md).
- [H2: the 233-case snapshot from DESKTOP-BIIAJA2](results/s2-log-h2-20261211-partial-0226/README.md).

Each partial snapshot records its own time and case count; it is not live
remote status or a complete BER curve. H1 completion does not establish H2
or H3 completion. Full solver states remain on the execution hosts. Do not
combine incomplete cells into a finished performance comparison.

The H1 export is reproducible with Python 3.11 from the repository root:

```sh
python3.11 tools/export_s2_log_partial.py --complete \
  --root /absolute/path/to/existing-s2log-run \
  --destination /absolute/path/to/new-final-snapshot
```

Complete mode requires authenticated completion and summary records for the
entire population. Omit `--complete` when exporting a partial prefix. Both
modes verify all included local state hashes and write only to a new
destination. Neither alters the source or execution root, deserializes solver
states, or repeats scoring. The
[independent release audit](validation/s2_log_h1_final_publication_001.json)
separately checks the exported records and three prespecified saved states.

The completed-range export uses a separate command:

```sh
python3.11 tools/export_s2_log_range.py \
  --root /absolute/path/to/existing-completed-range \
  --destination /absolute/path/to/new-range-snapshot
```

It requires authenticated terminal completion of the registered range and
keeps `population_complete=false`. It does not emit a full-H3 BER table,
modify the run registration, or repeat receiver computation or scoring.
The [range publication audit](validation/s2_log_h3_tail_publication_001.json)
records the independent archive checks, state-hash coverage, tests, and the
remaining gap in the separately published Acer snapshot.

## Verified evidence and its scope

The completed development screen contains 36 cases: 12 per hydrophone,
SNRs 0/18/30 dB, and frame 1 only. Its s2-log result is 5,452 payload errors
in 63,744 bits, 19 exact payloads, 18 strict correct successes, and zero false
accepts. It is not a full BER curve or a guarantee of performance elsewhere.

The subsequent original-versus-tuned comparison used the same 36 cases with
three measured repetitions per arm: 216 measured solves, not 216 distinct BER
cases. All complete scientific states, traces, configurations, and words
matched the archived original s2-log results exactly. Thus the quality figures
were inherited by numerical equivalence, not obtained through new scoring.
Mean decode time was 1.511253 s versus 1.488525 s (1.504% lower); mean allocated
bytes fell by only 8,007 bytes per decode. Allocation is cumulative traffic,
not peak RAM. The separate one-case process-memory probes include startup and
JIT and do not establish a general decoder-memory reduction.

[The preserved independent audit](validation/s2_log_independent_postrun_audit.toml)
records source/result hashes, all 226 saved states and 11,300 updates across
timing and memory checks, the preserved pre-solver setup failure, and the
measurement boundaries. Its raw development-result roots remain local;
campaign exports are listed separately above.
