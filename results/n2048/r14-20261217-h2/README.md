# N=2048 rate-1/4 H2 R14 results

This directory publishes the compact scored output from the completed local
campaign `C:\DARIA_R14_WORK_H2_20261217_011`.

- Geometry: N=2048, code rate 1/4, hydrophone H2.
- Receivers: DARIA and IRIS.
- Coverage: 9,024/9,024 cases per receiver; 0 failed or incomplete attempts.
- Cells: pilots p025, p05 and p15; Red captures 1–4; SNR 0–30 dB in 2 dB steps; 47 frames per cell.
- `results.csv` contains the scored BER and decode-time rows.
- The JSON/TOML files record completion, readiness, registration, geometry and source-migration provenance.

Large per-case Julia state files and attempt logs remain on the execution host
and are intentionally not committed.
