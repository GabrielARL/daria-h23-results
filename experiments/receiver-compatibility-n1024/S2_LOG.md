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

## Integrate before launching a full campaign

This commit supplies the verified backend API and tests. It does not register
a `s2-log` option in `daria_adapter.jl` or provide a full-curve campaign CLI.
The local `log_error_tuned_compare.jl` diagnostic is intentionally not packaged:
it repeats exactly 36 archived cases and requires machine-local historical
states and receipts. It cannot produce the full curves below.

A campaign adapter must load the pinned native SPEED-S2 module and use:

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
Freeze the integrated adapter, source hashes, configuration, case list, and
output root under a new, explicitly identified s2-log campaign. Do not modify
or relabel the existing plain normalized-error campaign.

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
remote acknowledgement or running jobs. The campaign integration described
above is still required. No full-curve job has been launched by this handoff.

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
current numerical evidence. This handoff does not itself launch any campaign.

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
measurement boundaries. Its raw result roots remain local; this commit does
not publish those raw states or full h1/h2/h3 results.
