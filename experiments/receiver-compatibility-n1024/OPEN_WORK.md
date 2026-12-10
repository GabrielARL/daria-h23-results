# Unfinished apples-to-apples comparisons

Status of the compatibility work introduced in commit `93840da`. The target is
N=1024, rate 1/4, with pilot ratios 2.5%, 5% and 15%, the same registered code
graph and recorded inputs, and an explicitly matched timing boundary.
Existing historical campaigns remain separate evidence. See
[validation/status.json](validation/status.json) for the published test limits.

The 2026-12-10 [existing-runner update](validation/EXISTING_OFDM_SPEED.md) adds
IRIS-BP under the aliases `iris_bp` and `ofdm_bp_feedback_ici`, and validates the
new DARIA and full/point REBECCA workspaces. Its bounded checks and timings are
recorded separately from this original 76-configuration inventory. Full recorded
populations and the remaining archived variants still require their own comparisons.

## Completed four-variant screen

The latest [run007 comparison](results/paper-speed-007/README.md) completed all
36 authenticated N=1024 cases for current Julia-workspace `speed_s1`/`speed_s2`,
`speed_s5`, and `speed_s6` with the native-workspace ownership fix.
All 576 measured decodes and 144 warmups passed their recorded bitwise
full-state checks; the [independent audit](validation/speed_comparison_run007_audit.json)
passed 78 checks. **S2 with Julia workspace reuse was the unique winner** among
these four pinned implementations under the same cost function and fixed
50-update budget. The measurement is isolated
warm decode latency, with pretrial GC/trim excluded, rather than continuous
campaign throughput. It is a representative screen, not a full BER campaign.

Run007 applies to commit `c3e7480fc1c473150ba1f5ba452f5319c52cd4c0` and its saved
source hashes. All 36 waveform/input/decoded-word fingerprints, scores and
effective costs match the historical [run006 screen](results/paper-speed-006/README.md),
which ranked earlier S1/S2 revisions and found repaired S6 fastest. Current
S1/S2 workspace revisions are no longer awaiting this representative comparison.
The two runs' elapsed times are kept separate. All samples from run007's case-31
host-latency episode remain included; its source hashes and native retained
memory stayed stable, and no heap-limit-triggered sweeps occurred.

## Original adapter inventory and remaining comparisons

Of the original **76 selectable configurations**, four pinned implementations
completed the screen above; **72 remain outside that comparison**: 30 DARIA,
14 REBECCA and 28 terminal-decoder configurations. All retain broader population
work, including full BER sweeps. These are configuration counts, including
ablations and aliases, rather than 76 distinct mathematical algorithms.

| Group | Count | Variants |
| --- | ---: | --- |
| DARIA foundational | 5 | `projected_gradient`, `coordinate`, `robust`, `temporal_coordinate`, `paper_daria` |
| DARIA objectives | 11 | `ls_parity`, `ls_beta`, `ls_ev`, `scaled_anchor`, `majorized`, `exact_ev`, `pilot_temporal`, `robust_pilot_temporal`, `frequency_pilot_temporal`, `full`, `normalized` |
| DARIA coefficient ablations | 7 | `coef_two_term`, `coef_beta_only`, `coef_temporal_only`, `coef_quadratic_core`, `coef_freq_ev`, `coef_freq`, `coef_ev` |
| DARIA speed implementations with completed representative screen | 4 | `speed_s1`, `speed_s2` (Julia workspace reuse), `speed_s5`, `speed_s6` (workspace ownership fix); latest pinned run007 revisions, with run006 retained historically |
| Other DARIA speed variants | 7 | `speed_s3`, `schedule_01`, `channel_pcg_01`, `terminal_c_elision_01`, `objective_carry_01`, `objective_carry_02`, `objective_carry_03` |
| REBECCA two-pass receivers | 2 | `rebecca_fast_full`, `rebecca_point_nms2pass` |
| Other REBECCA/Bethe receivers | 12 | `rebecca_cccp`, `rebecca_analytic_dense`, `rebecca_analytic_structured`, `rebecca_warmstart`, `rebecca_coordinate`, `rebecca_anderson`, `rebecca_fast_lbfgs`, `rebecca_fast_moment`, `rebecca_droot`, `rebecca_physical_gaussian`, `rebecca_physical_gaussian_speed002`, `bethe_cccp_penalized` |
| Factorial decoder | 8 | `factorial-000`, `factorial-001`, `factorial-010`, `factorial-011`, `factorial-100`, `factorial-101`, `factorial-110`, `factorial-111` |
| Persistence decoder | 3 | `persistence-Z0L0`, `persistence-Z0L1`, `persistence-Z1L1` |
| Smooth-product decoder | 4 | `smooth-product-1000`, `smooth-product-1010`, `smooth-product-1100`, `smooth-product-1110` |
| Smooth-exact decoder | 4 | `smooth-exact-1001`, `smooth-exact-1011`, `smooth-exact-1101`, `smooth-exact-1111` |
| Smooth-metric decoder | 4 | `smooth-metric-EE`, `smooth-metric-NE`, `smooth-metric-EN`, `smooth-metric-NN` |
| Other terminal decoders | 5 | `predictor-corrector`, `terminal-nms8`, `parity-admm`, `affine-hard`, `affine-nms` |

The remaining validation differs by family:

- DARIA: the completed four-variant screen is supported by a
  [249-assertion focused contract](validation/daria_speed_owned_contract.toml)
  on the N16/n84/k21 fixture and [40 native ownership assertions](validation/speed_s6_owned_native.toml),
  including 1,024 repeated solves without native memory growth and cleanup
  after an injected error. The earlier 240-assertion speed contract and
  65-assertion six-configuration test are retained as historical, overlapping
  evidence. The latter left 28 configurations unexercised in that particular
  run; it is not a current whole-suite coverage count. The other 30 DARIA
  configurations still need their own common-input comparisons. Interpreter
  timings are not speed evidence.
- REBECCA: full/point numerical outputs matched on one authenticated p05/H2
  frame. The integration test passed 25 of 26 assertions; one invocation crossed
  the unchanged five-second deadline. The other receiver paths need integration
  tests. No complete-boundary speedup has been established.
- Terminal decoders: 16 focused assertions passed for two-update mixed-degree
  1/4 factorial111 and parity-ADMM tests, fixed pilots and graph-cache mutation.
  The exact canonical graph has check degrees 1 through 15; its full schedules
  and authenticated-frame behavior remain pending.

## Archived methods without a common adapter

1. JADE hard-codeword Lagrangian consensus.
2. JADE soft-Lagrangian, including Receiver6/joint-CWZ physical-model options.
3. Joint-CZ soft-minsum Lagrangian, Option B.
4. Projected-parity decoder with fixed schedule.
5. Projected-parity decoder with trained schedules/restarts.
6. Persistent-edge RED-SP sum-product.
7. Persistent-edge fractional-Bethe counting.
8. Persistent-edge normalized-min-sum R2-V1 control.

## Archived configurations and revisions still to register

- Eight retuned factorial arms, `000` through `111`, with their archived selected
  schedules. Generic schedule scaling exists; named historical profiles remain
  to be wired into the runner.
- Eighteen terminal ADMM settings: 8/16/32/64 iterations at alpha
  0/0.6/1.2/1.45, and 128 iterations at alpha 0/0.6, all with rho=3.
  Generic parameter support exists; profile registration and comparison remain.
- Legacy Juna V/G/Q fitting ablations, variance methods, Receiver3/4/5 handoff
  variants (`current_z_bp8`, `no_parity_z_bp8`, `likelihood_bp8/16`,
  `extrinsic_2x8`), min-sum/sum-product settings and iteration-window variants.
  Missing common-runner wiring alone does not establish incompatibility.
- Four implementation revisions: paper memory overlay, N2048 OPTGC
  deadline-003, active-set-005 and Windows speed-v3. Their explicit common-target
  selections and matched comparisons remain pending. OPTGC-002 is represented
  by `normalized` with `optimized=true`.

## Scope and counting

BP8, BP32, IRIS-BP and Partial FFT have completed original N=1024 campaigns.
Their historical results are not reclassified as unfinished by this checklist.
TrainedParityADMM's retained learned-schedule inference overlaps `factorial-111`;
CAJODE paper aliases DARIA paper, and SPEED-01/02 alias S5/S6. RED-SP's
`R2-PERSIST-SP-001` and `RED-SP-PAPERGRAPH-XFER-001` names identify one method.
Projection-only S4 and internal REBECCA kernels are excluded from receiver
counts. Known-channel Bethe-CCCP requires a separately labeled comparison scope.
