# R3-CAJODE-RED1-H2-BER-001

Approval: `APP-RED1H2-BER-01`. The user directly requested and approved the
missing Red 1/hydrophone 2 runs on 19 October 2026. This is a new measured
attempt and never reuses scientific rows from the completed Red 1/hydrophone 1
campaign.

## Registered experiment

- Receiver: the unchanged frozen cached Route-3 temporal parity-polytope
  CAJODE implementation pinned by the repository manifest.
- Scientific path: Red 1, hydrophone 2 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR 0:2:30 dB and frames 1:47, giving 752 cases per pilot and
  3,760 scientific cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with the unchanged
  strict CRC, parity, and known-coordinate early stop; no wall-clock cutoff.
- Payload seed: `4 + 100000*capture + frame`.
- Noise seed: `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Concurrency: the five pilot shards run serially with one Julia, BLAS, and
  FFTW thread under `/tmp/jadejcade-r3-exclusive.lock`.

## Gates and provenance

The completed Red 1/hydrophone 1 attempt
`R3-CAJODE-P0-SLIDE-009-003` remains immutable and is authenticated before
this attempt can execute. A generated-only preflight must cover all five
layouts without opening Red samples. The retained p075 Red 1/hydrophone 1,
frame 2, 18 dB, 200-update anchor remains a solver-reproduction gate only and
is excluded from the hydrophone-2 scientific aggregate. The corresponding
p075 Red 1/hydrophone 2, frame 2, 18 dB case is independently executed with
the 50-update scientific budget.

Each case has an immutable started receipt and exactly one terminal receipt.
A started-only case, terminal harness failure, failed preflight, failed
anchor, or integrity failure stops this attempt; it is never silently rerun
under the same ID. Aggregation requires all five shard completions and all
3,760 unique hydrophone-2 rows.

## Claim boundary

The completed aggregate may report CAJODE payload BER conditional on a
returned hard word, exact-payload share over all 47 attempts in each cell,
strict packet outcomes, coverage, and runtime. It is a single-capture,
single-hydrophone descriptive result and does not by itself establish receiver
superiority, causal gain, population performance, speed, or complexity.
