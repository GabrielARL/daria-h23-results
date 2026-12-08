# DARIA H1/H2/H3 results

## DARIA v4 paper implementation and results

[`paper_v4/`](paper_v4/README.md) preserves the archived implementations,
configurations, result records and figure/table generation used by DARIA v4.
It includes the original DARIA receiver, IRIS-BP and Standard OFDM controls,
and the historical Partial FFT records and source versions. Verify the paper
results with `python3 -B paper_v4/reproduce.py --check`.

The paper's main results use the archived transformed-error objective at
N=1024. The later normalized-error campaigns below and the N=2048 campaign
are separate experiments. Their outputs do not replace the paper's records.

## Later normalized-error campaigns

Curated, authenticated outputs from the Linux H1 campaign
`DARIA-SIMP-NORMALIZED-ERROR-001` and subsequent H2/H3 campaigns.
The original candidate in `code/app/harness/candidate.jl` has SHA-256
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
The optimized candidate used by the published H2/H3 results is retained in
`code/optimized/candidate.jl`, with SHA-256
`d002fbfaba61e469dd0a8098fcffaaa827f0284fc96677843e0f6b511660c28a`.
Each run's publication metadata records its provenance.

This repository intentionally excludes the portable runtimes, Julia depot,
received-data inputs and per-case binary traces. Archived source captures
needed for the paper are included separately under `paper_v4/`.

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

## Campaign publication policy

Each hydrophone is committed directly to `main` only after its campaign
validator accepts a terminal aggregate. H1 additionally publishes the
registered selection receipts described above. The publisher records the
aggregate completion hash and Git commit in the local run receipt.
