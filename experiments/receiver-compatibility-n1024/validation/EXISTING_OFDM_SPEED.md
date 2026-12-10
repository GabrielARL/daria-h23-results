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

## Authenticated recorded frame

The final sequential replay exited with code zero. It reconstructed p05,
hydrophone 2, Red1, 18 dB, frame 1 against the original reference-index hashes.
Each route used two warmed alternating pairs at the complete adapter boundary,
including its per-frame frontend after common acquisition. All returned words,
statuses, update counts and exposed numerical states agree between the arms.
IRIS also compares every returned native candidate field and history.
Payload errors are zero and CRC/pilot checks pass in all 20 measured decodes.

| Recorded route | Reference ms | Optimized ms | Reference / optimized allocated MB |
| --- | ---: | ---: | ---: |
| [speed_s2](ofdm_replay_daria_speed_s2.toml) | 4250.21 | 2295.25 | 997.65 / 279.59 |
| [normalized](ofdm_replay_daria_normalized.toml) | 6817.18 | 2374.83 | 3500.92 / 302.77 |
| [rebecca_fast_full](ofdm_replay_rebecca_rebecca_fast_full.toml) | 526.31 | 106.56 | 113.74 / 60.34 |
| [rebecca_point_nms2pass](ofdm_replay_rebecca_rebecca_point_nms2pass.toml) | 58.64 | 48.58 | 1.54 / 1.39 |
| [iris_bp](ofdm_replay_iris_iris_bp.toml) | 25.80 | 25.59 | 4.64 / 4.64 |

Normalized DARIA retains syndrome weight 5 in both arms; the other four routes
return syndrome zero. The IRIS frame accepts before any feedback update, so its
small latency difference does not measure the channel-fit optimization. These
two-pair timings describe this frame and do not establish a population ranking.

The [machine-readable replay summary](ofdm_runner_replay_summary.json),
[raw transcript](ofdm_runner_replay.log) and exit-code file retain the final run.
