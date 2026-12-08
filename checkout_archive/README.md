# Additional checkout files

We preserve the implementation and experiment records from
`JunaV2-publish-n1024r5-h1` at commit
`e3b2406a8f37543041f04b412051a0a6978167cf`.
The [source record](JunaV2-publish-n1024r5-h1/SOURCE.json) identifies the clean
checkout and the existing archive on which this export depends.

We retain files already present in [the run archive](../run_archive/README.md)
by their SHA-256 hashes. The [added files](JunaV2-publish-n1024r5-h1/added/)
supply missing experiment records, original figures, execution scripts and
checksum lists. We preserve all original bytes, including Windows line endings.

## Contents

| Original directory | Included material |
| --- | --- |
| `JunaCore/` | Receiver implementation, dependencies and original notices |
| `JunaTest/`, `JunaCoreExplorer/` | Tests and source browser |
| `experiments/n1024r5/` | Configuration, runner, saved results and completion records |
| Other `experiments/` directories | Earlier implementations, comparisons, diagnostic results and saved figures |
| `paper/` data and figures | Supporting tables and figures; the N1024R5 result report is also retained |
| ZIP packages | Included members under `.contents/`, with the same file restrictions |

The [file index](JunaV2-publish-n1024r5-h1/FILES.csv) records every tracked path
and every examined ZIP member. Each entry identifies its hash, byte count,
storage location or exclusion reason. ZIP packages themselves, raw recordings,
receiver-state binaries, caches, manuscripts and reference papers are excluded.
The original result labels and failed or partial attempts remain unchanged.

## N1024R5 coverage in this checkout

This historical snapshot contains 41 of the campaign's 60 planned jobs.
Each completed job contains five receivers, 47 frames at each of 11
signal-to-noise ratios, with N=1024 and code rate 1/4.

| Hydrophone | Completed jobs | Frames per receiver | Payload bits per receiver |
| --- | ---: | ---: | ---: |
| H1 | 13/20 | 6,721 | 37,312,924 |
| H2 | 18/20 | 9,306 | 46,000,592 |
| H3 | 10/20 | 5,170 | 30,230,024 |

The available captures at each nominal pilot fraction are:

| Hydrophone | 2.5% | 5% | 7.5% | 12% | 15% |
| --- | --- | --- | --- | --- | --- |
| H1 | Red 1, 2, 3, 4 | Red 1, 2, 3, 4 | Red 1, 2, 3, 4 | Red 1 | Unavailable |
| H2 | Red 1, 2, 3, 4 | Red 1, 2, 3, 4 | Red 1, 2, 3, 4 | Red 1, 2, 3, 4 | Red 1, 2 |
| H3 | Red 1, 2, 3, 4 | Red 1, 2, 3, 4 | Red 1, 2 | Unavailable | Unavailable |

![Historical N1024R5 job coverage](plots/coverage.png)

These counts describe this checkout at its recorded commit. Later results
remain in their own archives. The plots below use each original completed job
once; archived ZIP copies are excluded from the aggregation.

## Historical receiver results

The five receiver labels follow the original N1024R5 report. Each table column
uses the available jobs and payload-bit denominator shown above.

| Receiver | H1 payload-bit errors | H2 payload-bit errors | H3 payload-bit errors |
| --- | ---: | ---: | ---: |
| Standard | 7,762,540 | 7,853,874 | 4,820,736 |
| Partial FFT | 7,640,387 | 7,708,500 | 4,671,066 |
| Receiver 3 | 7,335,329 | 7,227,773 | 4,649,403 |
| Receiver 4 | 7,288,025 | 7,157,686 | 4,609,678 |
| Receiver 5 | 7,372,853 | 7,280,304 | 4,682,909 |

![Historical N1024R5 H1–H3 overview](plots/h1_h2_h3_overview.png)

The five receivers share the same test cases within each panel. Their payload,
transmitted, received, corrected, noise and replayed sample hashes agree for
every corresponding case. Coverage differs across hydrophones; the figures
describe the available historical populations. DARIA and REBECCA use the
separate populations documented in the [root README](../README.md).

### Results by pilot fraction

Each panel identifies its available Red captures. Missing combinations are
marked unavailable.

![Historical H1 by pilot fraction](plots/h1_by_pilot.png)
![Historical H2 by pilot fraction](plots/h2_by_pilot.png)
![Historical H3 by pilot fraction](plots/h3_by_pilot.png)

[Summary](plots/summary.csv) · [Individual conditions](plots/by_condition.csv) ·
[BER by SNR](plots/ber_vs_snr.csv) ·
[BER by pilot fraction](plots/ber_vs_snr_by_pilot.csv) ·
[Coverage](plots/coverage.csv) · [PDF figures](plots/) ·
[Original per-capture N1024R5 report](JunaV2-publish-n1024r5-h1/added/paper/n1024r5/N1024R5.pdf).

### Plot definitions

The saved configuration uses N=1024, code rate 1/4 (7,140/28,560), a
384-sample cyclic prefix and 14 OFDM symbols per frame. The frame duration
is 2.253333 s. SNR spans 0–20 dB in 2 dB steps, with 47 frames per condition.
The pilot fraction counts known pilot bits relative to the 28,560 coded bits:

| Configuration | Nominal pilot fraction | Actual pilot fraction | Payload bits per frame |
| --- | ---: | ---: | ---: |
| `p025` | 2.5% | 2.450980% | 6,424 |
| `p05` | 5% | 5.000000% | 5,696 |
| `p075` | 7.5% | 7.450980% | 4,996 |
| `p12` | 12% | 11.960784% | 3,708 |
| `p15` | 15% | 15.000000% | 2,840 |

BER is the sum of payload-bit errors divided by the sum of decoded payload
bits. All 105,985 frame/receiver records have fully scored payloads. The
overview pools available capture/pilot jobs at each SNR; the pilot panels
pool only the named captures at that pilot fraction. CSV files retain exact
zero BER. On logarithmic plots, any zero-error point uses an open marker at
0.5 divided by its bit count solely for display. Missing data produce no BER
point. `exact_frames` counts zero payload errors.

## Verify and restore

Run these commands from the repository root using Python 3.10 or later:

```sh
python3 -B checkout_archive/snapshot.py
python3 -B checkout_archive/build_plots.py --check
python3 -B -m unittest discover -s checkout_archive -p 'test_*.py' -v
python3 -B checkout_archive/build_plots.py --output /tmp/n1024r5-plots-rebuilt
python3 -B checkout_archive/snapshot.py --list --prefix JunaCore/
python3 -B checkout_archive/snapshot.py --extract /tmp/junav2-checkout-restored
```

Choose a new extraction directory. Restoration verifies every file against
its recorded byte count and SHA-256 before writing, and refuses to overwrite
an existing destination. Archived Git control files are stored with an
`.original` suffix and regain their original names only in the restored copy.

The verifier also checks all 41 N1024R5 completion records against their
aggregate, frame and manifest hashes, and checks the recorded row counts.
These are checks of saved files; no receiver experiment is rerun.
The plot verifier authenticates the 41 jobs, recomputes all 2,255 aggregate
rows from frame records, checks the six sample-identity hashes across
receivers, and verifies the saved CSVs, figure hashes and README summary tables.
The [plot provenance record](plots/PROVENANCE.json) contains the input and
output checksums. Generating figures also requires Matplotlib; the read-only
`--check` command uses the Python standard library.
The [validation record](VALIDATION.json) reports the file checks, restoration
checks and archive tests.
Fresh execution requires the original environments, external recordings,
machine-local path adjustments and executable permissions for helper programs.

The original copyright and license notices remain in the restored source.
This package assigns no new license. The source repository's recorded
redistribution restrictions continue to apply. This check-in is prepared
locally; public publication is a separate decision.
