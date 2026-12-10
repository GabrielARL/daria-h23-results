# H1–H3 plots

The figures use integer error counts and scored payload lengths.
PNG previews and vector PDF versions contain the same curves.

## Complete N=1024 populations

![H1–H3 overview](h1_h2_h3_overview.png)

| Figure | PNG | PDF |
| --- | --- | --- |
| H1–H3 overview | [PNG](h1_h2_h3_overview.png) | [PDF](h1_h2_h3_overview.pdf) |
| H1, three pilot ratios | [PNG](h1_by_pilot.png) | [PDF](h1_by_pilot.pdf) |
| H2, three pilot ratios | [PNG](h2_by_pilot.png) | [PDF](h2_by_pilot.pdf) |
| H3, three pilot ratios | [PNG](h3_by_pilot.png) | [PDF](h3_by_pilot.pdf) |

Each overview curve uses 9,024 frames and 15,978,496 payload bits. Each pilot
panel uses 188 frames per SNR: 47 from each of Red 1–4. The later full-objective
curve is available on H1 only. Normalized-error H1 uses the original candidate;
H2/H3 use the optimized candidate. The legend groups their objective family;
the repository README links exact code versions.

Historical Partial FFT H2/H3 use different received samples and carry an
asterisk. Zero observed errors appear as downward triangles at the lower
log-axis boundary; the saved data retains the exact zero.

## Historical additional curves

Each line covers 47 frames per SNR. Attempt and capture identities remain
separate; coverage differs from the full Red 1–4 population above.

| Figure | PNG | PDF |
| --- | --- | --- |
| N=2048 H1 | [PNG](supplemental_n2048_h1.png) | [PDF](supplemental_n2048_h1.pdf) |
| N=2048 H2 | [PNG](supplemental_n2048_h2.png) | [PDF](supplemental_n2048_h2.pdf) |
| N=2048 H3 | [PNG](supplemental_n2048_h3.png) | [PDF](supplemental_n2048_h3.pdf) |
| N=1024, 20% pilots | [PNG](supplemental_n1024_p20.png) | [PDF](supplemental_n1024_p20.pdf) |

[Source-linked data](data/supplemental_curves.csv) contains all 32 complete
historical curves across attempts 003, 004 and 005.

## Normalized-error N=2048 progress

![N=2048 coverage](n2048_partial_coverage.png)

[PDF](n2048_partial_coverage.pdf). Published snapshot: 2026-12-08 06:04 UTC.
H1 has 415 returned cases, 406 scored and nine ineligible, out of 9,024 planned.
H2/H3 have no published results in this snapshot. Missing points remain empty;
the second row shows scored coverage at each SNR. Partial observations are
separate from the complete N=1024 comparisons and historical N=2048 curves.

These checked-in images and tables are the historical snapshot dated above;
they are not live campaign status. Their input hashes remain in
[data/provenance.json](data/provenance.json). The repository reorganization did
not regenerate or relabel these figures.

New N=2048 figures follow the `active_attempt` in
[current.json](../experiments/normalized-error-n2048/current.json). For each
hydrophone the generator reads that attempt's `results/hN/final` when a
completion receipt is present, otherwise `results/hN/partial`. Results from
different attempts are never combined. The output filenames
`n2048_partial.csv` and `n2048_partial_coverage.*` are retained for compatibility;
their contents and plot labels distinguish partial coverage from a complete
final result.

## Reproduce

```sh
python3 -B plots/build_plots.py --check
python3 -B plots/build_plots.py --output /tmp/daria-plots-rebuilt
```

Requirements: Python 3.10+, Matplotlib for figures, and `tomli` on Python 3.10.
`--check` needs no Matplotlib. The output directory must be new.
`--check` compares the current selected inputs with the saved plotting snapshot.
After a new publication or an attempt change, a snapshot mismatch is expected;
use `--output` to produce a separate, current set of figures and provenance.

The verifier authenticates original aggregate records, checks every complete
candidate's configuration grid and eligibility, cross-checks archived DARIA
per-condition error totals, and verifies historical curve hashes. It compares
regenerated tables byte for byte. Text line-ending restoration is permitted
only when it produces the original recorded hash.

BER is `sum(bit_errors) / sum(total_bits)`. Exact-payload counts use zero
payload errors, independently of CRC/parity acceptance. See [data/](data/)
for plotted values and source digests. Separate paper reproduction remains
available in [paper_v4](../paper_v4/README.md).
