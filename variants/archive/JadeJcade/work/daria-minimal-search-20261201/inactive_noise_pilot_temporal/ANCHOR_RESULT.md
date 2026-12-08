# Inactive-bin noise candidate: repeated anchor passed

Attempt `R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001`,
execution 001, 2026-12-01 (19:13 to 19:15 +08).

Both fresh-state repeats of p05/s30/Red1/H1/frame23 returned one payload
error and zero syndrome, with valid fixed bits and invalid CRC. These are the
old DARIA's metrics on this frame; they are not a correct-payload or
strict-packet-success result. The scientific outputs of the two repeats are
identical and all 50 registered updates completed in each.

The warmed solve took 4.616474284 s and allocated 3,503,487,376 bytes (limits
60 s and 6 GiB). Source, scaffold and input identities were verified before
and after the run, and truth was scored only after the returned artifacts
were durable. All 18 artifact hashes in the completion were recomputed with
no mismatch.

- Candidate source SHA-256:
  `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
- Anchor completion SHA-256:
  `772a7c7c71ed934d921653fb05692bd0f4b87cf3b3228366d77a67315a24eea2`.
- Case receipt SHA-256:
  `3cf5545671ff10f0672b4ae4fbb9d75b7ae1002d95a52543750353429db4aa36`.
- Artifact root:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/anchor/`.

An anchor pass is one frame. It authorized only the unchanged screen.
