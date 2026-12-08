# R3-CAJODE-RED4-H3-BER-002

Scientific approval: `APP-RED4H3-BER-01`. Controller-only recovery approval:
`APP-RED4H3-BER-RECOVERY-03`. This successor measures CAJODE on Red 4,
hydrophone 3 for the same five approved pilot ratios. It does not alter, patch,
or reuse any scientific output from predecessor attempt
`R3-CAJODE-RED4-H3-BER-001`.

## Predecessor and reason for succession

Attempt 001 passed generated preflight, the five-pilot Linux input gate, and
the excluded Red 1/hydrophone 1 solver anchor. It then completed 52 ordinary
50-update Red4/H3 cases and wrote the immutable started receipt for
`p025-snr02-red4-h3-f06` before its session-backed controller process
disappeared. It wrote no case or stage failure receipt and no aggregate
completion. The started-only receipt terminates attempt 001 under its frozen
protocol; the case cannot be rerun under that attempt identity.

The exact 120-file predecessor result tree is frozen at SHA-256
`3b78f15ab49e879922b4d996eb02878c7dbf106b24d138514bf77183931f405d`.
It contains 52 completed cases, 53 started receipts, and exactly one
started-only case. Attempt 002 authenticates that full tree, the predecessor
source commit, runner, protocol, three completed gates, and sole unresolved
receipt. It excludes every attempt-001 artifact from the new result root.

## Registered experiment

- Receiver: the unchanged frozen cached Route-3 temporal parity-polytope
  CAJODE implementation pinned by the manifest and submodule.
- Scientific path: Red 4, hydrophone 3 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR 0:2:30 dB and frames 1:47, for 752 cases per pilot and 3,760 cases
  in total. All 3,760 cases are newly measured under attempt 002.
- Budget: at most 50 CAJODE updates per scientific case, with strict CRC,
  parity, and known-coordinate early stop and no wall-clock cutoff.
- Payload seed: `4 + 100000*capture + frame`.
- Noise seed: `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Concurrency: one Julia, BLAS, and FFTW thread; pilot shards execute serially
  under `/tmp/jadejcade-r3-exclusive.lock`.

## Required execution order and stop rules

1. `preflight` authenticates clean source, the entire frozen attempt-001 tree,
   canonical Red4/H3 jobs, frozen Standard rows, module stack, and all five
   generated pilot layouts without opening a Red capture.
2. `run-input-gate` authenticates the Red4/H2 controller and receiver
   completions, acquires the Route-3 lock, and recomputes the five Red4/H3
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes all five Red4/H3 shards from a pristine attempt-002 root
   at the 50-update limit and aggregates only after all 3,760 immutable
   attempt-002 completions exist.

A started-only case, terminal harness failure, failed gate, failed anchor, or
integrity difference terminates attempt 002. No failed stage or case may be
deleted, patched, or rerun under this attempt ID.

## Claim boundary

A complete aggregate may report CAJODE information BER from the receiver's
returned hard decisions, the fraction of the 47 attempts at each SNR for which
the returned information bits equal the transmitted information bits, strict
acceptance counts, coverage, and runtime. This single capture/hydrophone result
does not by itself establish receiver superiority, causal gain, population
performance, speed, or complexity.
