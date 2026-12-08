# Inactive-bin noise candidate: five-case screen passed

Attempt `R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001`,
execution 001, 2026-12-01 (19:15 to 19:18 +08). The unchanged `screen5`
profile ran all five registered cases, one repeat each, after an unscored
compilation warm-up; no case was skipped.

| Case | Payload errors | Syndrome | CRC | Solve (s) | Old DARIA (errors, syndrome, strict) |
|---|---|---|---|---|---|
| p025/s12/Red1/H1/f42 | 0 | 0 | valid | 4.60 | 0, 0, yes |
| p025/s16/Red2/H1/f10 | 0 | 0 | valid | 4.44 | 0, 0, yes |
| p05/s08/Red3/H1/f04 | 0 | 0 | valid | 4.66 | 0, 0, yes |
| p05/s06/Red4/H1/f23 | 0 | 0 | valid | 3.64 | 0, 0, yes |
| p15/s02/Red4/H1/f25 | 0 | 0 | valid | 3.64 | 0, 0, yes |

Each case allocated about 3.27 GiB. All 50 updates completed in every case.
The first case is the frame on which the two preceding candidates returned
the correct payload with syndrome eight; with the estimated noise subtracted
in the temporal precision the syndrome is zero, as the card predicted.

Source, scaffold and input identities were verified before and after the
run; truth was scored only after durable output; all 59 artifact hashes in
the completion were recomputed with no mismatch.

- Screen completion SHA-256:
  `faf15937c618c7695368a4df144d30bbf7149e4592b70618b9c22f27180f7a89`.
- Artifact root:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/screen5/`.

What this does not show: five frames are not a population. Whether the
candidate matches the old DARIA's error-rate curves is decided only by the
registered 9,024-case campaign, which this pass makes eligible.
