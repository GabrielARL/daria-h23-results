# DARIA H1/H2/H3 results

Curated, authenticated outputs from the Linux H1 campaign
`DARIA-SIMP-NORMALIZED-ERROR-001` and the portable Windows H2/H3 campaign
`DARIA_H23_WINDOWS_4CORE_001`. All three use the same frozen candidate source,
SHA-256
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.

This repository intentionally excludes the portable runtimes, Julia depot,
received-data inputs, old-DARIA source captures, and per-case binary traces.
It contains the experiment orchestration/harness code needed to interpret the
results, plus compact result sets as completed hydrophone runs are published.

## Result layout

- `results/h1/` — authenticated H1 aggregate.
- `results/h2/` — authenticated H2 aggregate after H2 completes.
- `results/h3/` — authenticated H3 aggregate after H3 completes.
- `ber_vs_snr.csv` — BER aggregated over pilots and captures at each SNR.
- `ber_vs_snr_by_cell.csv` — BER by pilot, capture, and SNR.
- `frames.csv` and `cells.csv` — frozen experiment's native aggregate tables.
- `SHA256SUMS.txt` — hashes of every exported artifact for that hydrophone.

H1 also includes `full-score.json`, `full-outcome.txt`, and
`suite-completion.txt`. These record the preregistered simplification gate.
The native `completion.json` retains the older aggregate diagnostic gate, so
the two outcomes are reported separately rather than conflated.

The BER denominator follows the authenticated payload size for each pilot
ratio: 2,284 bits at 2.5% pilots, 2,024 bits at 5% pilots, and 1,004 bits at
15% pilots. Ineligible and missing outputs are not silently converted to
zero-error frames; their counts remain explicit.

## Publication policy

Each hydrophone is committed directly to `main` only after its campaign
validator accepts a terminal aggregate. H1 additionally publishes the
registered selection receipts described above. The publisher records the
aggregate completion hash and Git commit in the local run receipt.
