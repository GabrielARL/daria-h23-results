# DARIA and REBECCA: receiver variants, code and H1–H3 results

This repository brings together the DARIA paper implementation, subsequent
objective and implementation variants, their recorded results, and reproducible
plots for hydrophones H1, H2 and H3. [REBECCA implementations and results](../rebecca/README.md)
include the complete fast-full H1–H3 campaigns and earlier CCCP experiments.
Start with the complete N=1024 comparisons
below; the development archive and N=2048 results have their own coverage records.

The [additional run archive](../run_archive/README.md) preserves the remaining
`JunaV2-runs` and `bp-gd-runs` variants, including rate-1/2 and N=2048 receiver
evaluations, AWGN decoder studies, diagnostic traces and failed attempts.
Its run and source indexes distinguish recorded coverage from implementation
availability.

The [additional checkout files](../checkout_archive/README.md) preserve the
implementation and historical results from `JunaV2-publish-n1024r5-h1`,
`CAJODE_simulations` and `JadeJcade-results`, including missing experiment
records, saved figures, the pinned CAJODE implementation and decoder diagnostics.

[EXP-04: the paper-DARIA extension](../paper_grid/README.md) prepares N=1024/rate
1/2 and N=2048/rates 1/4 and 1/2 on H1–H3. It records the pinned implementation,
108-curve plan and resource benchmarks separately from completed BER grids.

![H1–H3 BER overview](../plots/h1_h2_h3_overview.png)

**Plots:** [H1 by pilot ratio](../plots/h1_by_pilot.png) ·
[H2 by pilot ratio](../plots/h2_by_pilot.png) ·
[H3 by pilot ratio](../plots/h3_by_pilot.png) ·
[all plots, PDFs and data](../plots/README.md).

**REBECCA plots:** [H1–H3 overview](../rebecca/figures/h1_h2_h3_overview.png) ·
[H1](../rebecca/figures/h1_by_pilot.png) · [H2](../rebecca/figures/h2_by_pilot.png) ·
[H3](../rebecca/figures/h3_by_pilot.png).

## Which code produced which results?

| Version or comparison receiver | Code and configuration | Results and coverage |
| --- | --- | --- |
| DARIA used in the v4 paper | [Archived implementation and settings](../paper_v4/README.md) | Complete H1, H2 and H3; 9,024 frames per hydrophone. |
| Paper DARIA, EXP-04 extension | [Implementation, plan and benchmarks](../paper_grid/README.md) | N=1024/rate 1/2 and N=2048/rates 1/4 and 1/2; 81,216 planned evaluations. [Published coverage, tables and H1–H3 plots](../paper_grid/results/README.md). |
| REBECCA (fast-full) | [Implementation, frozen campaigns and plots](../rebecca/README.md) | Complete H1, H2 and H3; 9,024 cases per hydrophone. |
| Earlier REBECCA CCCP and development variants | [Source and evidence inventory](../rebecca/INVENTORY.md) | Anchor tests, paired timing results, alternative implementations and partial campaigns. |
| Later full-objective DARIA | [Frozen source and configuration](../variants/README.md#complete-later-full-objective-h1-run) | Complete H1; 9,024 frames. H2/H3 have no completed population in this archive. |
| Normalized-error DARIA, original implementation | [Candidate](../code/app/harness/candidate.jl), [H1 configuration](../results/h1/campaign.toml) | [Complete H1](../results/h1/). |
| Normalized-error DARIA, optimized implementation | [Candidate](../code/optimized/candidate.jl), [implementation record](../code/optimized/OPTIMIZATION.json) | [Complete H2](../results/h2/) and [H3](../results/h3/); each has 9,024 frames. |
| Standard OFDM+FEC, Partial FFT+FEC, IRIS-BP | [Paper source archives and provenance](../paper_v4/README.md#what-is-included) | H1–H3; original frame records, environments, comparison tables and figures. |
| Other objective variants and simplifications | [Variant guide](../variants/README.md#objective-variants) | Existing code, configurations, anchors, screens and partial results; unrun variants are identified. |
| Speed, schedule and solver experiments | [Implementation variants](../variants/README.md#implementation-variants) | Original numerical tests, timing records and passed/failed outcomes. |
| Historical N=2048 and 20%-pilot curves | [Original experiment records](../variants/README.md#historical-additional-curves) | 32 complete configuration/capture/hydrophone curves across separate attempts; [plots](../plots/README.md#historical-additional-curves). |
| Additional JunaV2 receiver variants | [Source and run archive](../run_archive/README.md) | [N, rate, hydrophone and completion inventory](../run_archive/juna_runs.csv); includes rate-1/2 and N=2048 evaluations. |
| Historical N1024R5: Standard, Partial FFT, Receivers 3–5 | [Checkout implementation and saved records](../checkout_archive/README.md) | N=1024, rate 1/4; 41/60 planned jobs across H1–H3. [Coverage and curves](#historical-n1024r5-results). |
| Historical CAJODE simulation workflow | [Pinned implementation, runner and baseline tables](../checkout_archive/README.md#cajode-simulation-workflow) | Cached four-receiver baseline data; the CAJODE launch failed before measurement. |
| JadeJcade decoder diagnostics | [Results, recovered sources and source gaps](../checkout_archive/README.md#jadejcade-decoder-diagnostics) | Four reports and 21 trials on one H1 frame at 6 dB; two earlier runner revisions remain unrecovered. |
| BP–GD decoder experiments | [Source and run archive](../run_archive/README.md) | AWGN comparisons, tuning, diagnostic and failed-continuation records; separate from the OFDM populations. |
| Normalized-error N=2048 | [Experiment and attempt index](../experiments/normalized-error-n2048/README.md) | Earlier attempt: H1 complete, H2 partial. Optimized attempt: H1 in progress; consult attempt receipts for current published coverage. |

The [development inventory](../variants/INVENTORY.md) links 31 source/experiment
directories and 4,022 additional files. [Source hashes and receipt checks](../variants/SOURCE_INDEX.json)
distinguish recovered sources from eight unrecovered historical diagnostic or
experiment-card revisions. That export is supplemented by the broader
[source-recovery index](../run_archive/source_index.csv),
including the exact historical SPEED-S3 revision. Historical failure records
retain their original outcomes.

## Complete N=1024 results

Every populated entry below covers the same configuration grid: Red 1–4,
2.5%, 5% and 15% pilots, SNR 0:2:30 dB, and 47 frames per condition.
Each hydrophone contributes 15,978,496 scored payload bits per receiver.

| Receiver/version | H1 payload-bit errors | H2 payload-bit errors | H3 payload-bit errors |
| --- | ---: | ---: | ---: |
| REBECCA (fast-full) | 674,922 | 410,049 | 320,494 |
| DARIA — paper | 857,567 | 546,477 | 417,467 |
| DARIA — later full objective | 838,840 | Not run to completion | Not run to completion |
| DARIA — normalized error | 847,118 | 529,869 | 402,605 |
| IRIS-BP | 2,469,407 | 1,813,301 | 1,472,830 |
| OFDM+FEC, BP8 | 2,592,537 | 1,952,841 | 1,562,580 |
| OFDM+FEC, BP32 | 2,529,381 | 1,870,689 | 1,511,651 |

[Machine-readable summary](../plots/data/summary.csv) ·
[BER by SNR](../plots/data/ber_vs_snr.csv) ·
[BER by pilot ratio](../plots/data/ber_vs_snr_by_pilot.csv) ·
[individual conditions](../plots/data/by_condition.csv).
REBECCA has its own [summary](../rebecca/data/summary.csv) and
[condition records](../rebecca/data/by_condition.csv).

BER is the sum of payload-bit errors divided by the sum of scored payload
bits. The N=1024 payload lengths are 2,284, 2,024 and 1,004 bits for the three
pilot ratios. `exact_frames` counts zero payload errors. CRC/parity acceptance
is recorded separately in the native results.

Comparison conditions:

- REBECCA's complete campaigns use the fast-full implementation. The verifier
  checks all six sample-identity hashes against each frozen reference index.
  The earlier CCCP implementation has separate anchor and timing evidence.
- The later DARIA campaigns record identity checks against the archived DARIA
  cases. The plotting verifier checks every condition's archived error count,
  case coverage and eligibility.
- Paper DARIA, IRIS-BP and the Standard OFDM controls use the same received
  samples. Their complete receiver processing can produce different corrected
  samples; the paper archive records these identities.
- Historical Partial FFT uses the same received samples on H1 and different
  received samples on H2/H3. Its H2/H3 curves carry an asterisk and are excluded
  from the paper's paired summary.
- `complete_failed` in a native completion record means the population is
  complete but a development gate failed. H1 normalized-error selection has
  its own recorded aggregate gate and [selection receipts](../results/h1/full-score.json).

## Historical N1024R5 results

The archived `JunaV2-publish-n1024r5-h1` checkout preserves the implementation
and saved N1024R5 results for five receivers at commit `e3b2406a`.
This study uses N=1024, rate 1/4, a 384-sample cyclic prefix and 14 OFDM symbols
per frame. Each available capture/pilot job contains 47 frames at each SNR
from 0 to 20 dB in 2 dB steps. Pilot fractions are nominally 2.5%, 5%, 7.5%,
12% and 15%; the [configuration details](../checkout_archive/README.md#plot-definitions)
give the exact fractions and payload lengths.

| Hydrophone | Completed jobs | Frames per receiver | Payload bits per receiver |
| --- | ---: | ---: | ---: |
| H1 | 13/20 | 6,721 | 37,312,924 |
| H2 | 18/20 | 9,306 | 46,000,592 |
| H3 | 10/20 | 5,170 | 30,230,024 |

![Historical N1024R5 job coverage](../checkout_archive/plots/coverage.png)

The following totals and curves use all available jobs in each hydrophone.
The five receivers within each hydrophone use the same cases and payload-bit
denominator; six recorded sample hashes agree for every corresponding case.
The hydrophones cover different capture/pilot combinations, as shown above.
These historical populations are reported separately from the complete DARIA
and REBECCA comparison.

| Receiver | H1 payload-bit errors | H2 payload-bit errors | H3 payload-bit errors |
| --- | ---: | ---: | ---: |
| Standard | 7,762,540 | 7,853,874 | 4,820,736 |
| Partial FFT | 7,640,387 | 7,708,500 | 4,671,066 |
| Receiver 3 | 7,335,329 | 7,227,773 | 4,649,403 |
| Receiver 4 | 7,288,025 | 7,157,686 | 4,609,678 |
| Receiver 5 | 7,372,853 | 7,280,304 | 4,682,909 |

![Historical N1024R5 H1–H3 BER overview](../checkout_archive/plots/h1_h2_h3_overview.png)

**By nominal pilot fraction:** [H1](../checkout_archive/plots/h1_by_pilot.png) ·
[H2](../checkout_archive/plots/h2_by_pilot.png) ·
[H3](../checkout_archive/plots/h3_by_pilot.png).
[Summary CSV](../checkout_archive/plots/summary.csv) ·
[BER by SNR](../checkout_archive/plots/ber_vs_snr.csv) ·
[All figures, PDF copies and data](../checkout_archive/plots/) ·
[Source and output checksums](../checkout_archive/plots/PROVENANCE.json).

## Verify and regenerate

Python 3.10+; install Matplotlib for plots and `tomli` when using Python 3.10.

```sh
python3 -B paper_v4/reproduce.py --check
python3 -B variants/archive.py
python3 -B variants/verify_release.py
python3 -B plots/build_plots.py --check
python3 -B -m unittest discover -s plots -p 'test_*.py' -v
python3 -B -m unittest discover -s variants -p 'test_*.py' -v
python3 -B rebecca/reproduce.py --check
python3 -B -m unittest discover -s rebecca -p 'test_*.py' -v
python3 -B run_archive/verify_release.py
python3 -B run_archive/archive.py
python3 -B checkout_archive/build_plots.py --check
python3 -B checkout_archive/supplement.py --check
python3 -B checkout_archive/snapshot.py --snapshot checkout_archive/CAJODE_simulations
python3 -B checkout_archive/snapshot.py --snapshot checkout_archive/JadeJcade-results
python3 -B -m unittest discover -s checkout_archive -p 'test_*.py' -v
python3 -B plots/build_plots.py --output /tmp/daria-plots-rebuilt
python3 -B rebecca/reproduce.py --output /tmp/rebecca-plots-rebuilt
python3 -B checkout_archive/build_plots.py --output /tmp/n1024r5-plots-rebuilt
```

Choose a new output directory. These commands verify saved records and rebuild
figures; they do not launch receiver campaigns. See [validation](../variants/VALIDATION.md)
for byte-level checks, historical CSV line-ending restoration and source gaps.

## Archive and publication scope

The public package includes source, configurations and derived experiment
results under PUB-01 and the subsequent requests to include the variants,
REBECCA, and all variants/results from `JunaV2-runs` and `bp-gd-runs`.
The owner also approved the three-folder checkout export under
[PUB-03](../checkout_archive/PUBLICATION.md), including its updated README plots.
Original notices are retained; no new blanket license is assigned.
Raw Red recordings, receiver-state binaries, Julia binaries and package depots
are excluded. Fresh receiver replay requires those external inputs and the
recorded environment setup. [Publication details](../paper_v4/PUBLICATION.md).

The automated campaign publisher owns `results/h1`, `results/h2`, `results/h3`
and the attempt results in `experiments/normalized-error-n2048`. Static figures record the data used when generated; rebuild
them after publishing new results. N=2048 progress remains separate from the
complete N=1024 comparison.
