# s2-log H2 code-rate 1/2 tail partial results

This snapshot publishes **2,987 of the 3,024 cases in canonical range
6,001–9,024**. It is a fixed tail prefix, not a finished BER curve.

- Scope: N=1024, code rate 1/2; p025/p05/p15; Red captures 1–4; SNR 0:2:30 dB; frames 1–47.
- Source commit: `e45394774fbe3a056ca328d6b6b0b4746c3a7850`; attempt: `DARIA-S2LOG-R12-FULLCURVES-20261212-001`.
- Last included case: `p15-snr30-red4-h2-f10`.
- Outcomes: 769,125 errors in 10,632,118 payload bits.
- The exporter verified every included receipt, marker, saved-state SHA-256, source hash, configuration, input identity, and score binding.

`cells.csv` reports available frames per cell; incomplete cells must not be presented as finished curves.
Full solver states remain in the local execution root named in `snapshot.json`.
`SHA256.json` authenticates all snapshot files except itself.
The controller stopped after reaching its 10 GiB disk-safety reserve; the exported prefix remains case-authenticated.
