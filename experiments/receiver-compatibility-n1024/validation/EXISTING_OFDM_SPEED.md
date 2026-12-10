# Existing OFDM runner changes, 2026-12-10

The existing N=1024 compatibility runners now select the optimized DARIA,
REBECCA and IRIS-BP paths by default. Explicit `optimized=false` preserves the
native reference. These changes were developed from main, using the earlier
single-carrier branch as implementation guidance.

DARIA reuses sparse patterns, converted channel matrices, solution buffers and
symbol moments. Paper DARIA retains a fresh channel factorization for every
update; S1/S2 retain their own symbolic-factorization policy. Normalized error
reuses only the channel conversion and solve buffers in its existing optimized
implementation. The retained S6 memory repair is unchanged.

REBECCA fast-full and point NMS store graph indices compactly and retain
per-decode message buffers. Fast-full also uses DARIA's channel buffers. Both
retain their native clipping, damping, stopping decisions and five-second
deadline. Other archived REBECCA variants retain their numerical implementations.

IRIS-BP reuses channel-fit buffers and the curvature while the soft symbols are
fixed. For each carrier it stores the received rows contributing to its
likelihood, preserving their original summation order. Its native BP,
continuation, feedback schedule, selection and returned histories are unchanged.

## Validation

- DARIA: 1,578 focused checks, plus 249 existing contracts and 40 S6 ownership
  checks. All numerical result, state, trace and counter fields agree exactly.
  See [test log](daria_existing_runners.log),
  [contracts](daria_existing_runners_contracts.log) and
  [paired receipt](daria_existing_runners.toml).
- REBECCA: 622 strict checks covering p025/p05/p15, coded and arbitrary
  waveforms, full and point receivers. All returned numerical fields agree
  exactly; elapsed-time fields are excluded. Graph-width and existing guard
  tests also pass. See [test log](rebecca_runner_speed.log) and
  [12-case receipt](rebecca_runner_speed.toml).
- IRIS-BP: 2,426 strict checks covering both likelihood models, both tested
  frame sizes, half-width zero/one, all candidate fields and native BP scratch.
  See [validation summary](iris_speed_validation.json) and
  [full-adapter timing receipt](iris_speed_benchmark.toml).
- Offline preparation verifies 293 original source/support files against
  their pinned Git blobs. The controller's six checks verify scheduling,
  provenance and refusal to resume a plan after helper changes.

## Bounded timings

Julia 1.12.6, one Julia/BLAS thread, warmed alternating pairs on a shared
workstation. The DARIA table uses four pairs, five fixed updates, FFT size
1024 and a 10,200-bit word. It includes complete `decode_variant` setup and
provenance, after waveform materialization. The normalized row compares its
immediate existing optimized implementation with the new channel buffers and
includes numerical setup plus solve; provenance is excluded for both arms.
Allocation figures are cumulative Julia bytes allocated per call, in decimal
MB, rather than resident memory.

| DARIA variant | Reference ms | Optimized ms | Reference / optimized allocated MB |
| --- | ---: | ---: | ---: |
| Paper DARIA | 719.84 | 486.90 | 492.02 / 326.36 |
| S1 | 389.50 | 299.12 | 299.42 / 206.76 |
| S2 | 404.39 | 233.69 | 195.51 / 91.37 |
| Normalized, channel revision | 367.45 | 279.21 | 199.89 / 108.60 |

IRIS uses eight pairs at the complete corrected-waveform adapter boundary,
including the native OFDM frontend, feedback, BP, histories and payload
extraction. The three-update cases execute 45 channel fits, 360 accepted
gradient steps and 32 BP iterations in both arms. Those stress cases reject
in both arms. Early acceptance returns zero payload errors in both arms and
takes approximately the same time.

| IRIS case | Reference ms | Optimized ms | Reference / optimized allocated MB |
| --- | ---: | ---: | ---: |
| Three updates, legacy likelihood | 551.25 | 234.89 | 117.16 / 12.15 |
| Three updates, pilot variance | 362.60 | 152.57 | 118.76 / 13.75 |
| Early acceptance, legacy likelihood | 10.50 | 10.24 | 3.04 / 3.04 |
| Early acceptance, pilot variance | 11.31 | 11.34 | 4.64 / 4.64 |

These measurements describe the fixed waveform and schedules in each linked
receipt. A full recorded-population speed comparison and BER evaluation require
separate runs.
