# DARIA H2/H3 results

Curated, authenticated outputs from `DARIA_H23_WINDOWS_4CORE_001`.

This repository intentionally excludes the portable runtimes, Julia depot,
received-data inputs, old-DARIA source captures, and per-case binary traces.
It contains the experiment orchestration/harness code needed to interpret the
results, plus one compact result set for each completed hydrophone run.

## Result layout

- `results/h2/` — authenticated H2 aggregate after H2 completes.
- `results/h3/` — authenticated H3 aggregate after H3 completes.
- `ber_vs_snr.csv` — BER aggregated over pilots and captures at each SNR.
- `ber_vs_snr_by_cell.csv` — BER by pilot, capture, and SNR.
- `frames.csv` and `cells.csv` — frozen experiment's native aggregate tables.
- `SHA256SUMS.txt` — hashes of every exported artifact for that hydrophone.

The BER denominator is 2,284 payload bits per scored frame, matching the
authenticated reference population. Ineligible and missing outputs are not
silently converted to zero-error frames; their counts remain explicit.

## Publication policy

Each hydrophone is committed directly to `main` only after the package's own
aggregate validator accepts a terminal result. The publisher records the
aggregate completion hash and Git commit in the local run receipt.
