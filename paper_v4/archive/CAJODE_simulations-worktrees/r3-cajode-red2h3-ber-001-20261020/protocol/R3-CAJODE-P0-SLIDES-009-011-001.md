# R3-CAJODE-P0-SLIDES-009-011-001

Registration state: the protocol was frozen before any measured campaign
packet was launched. Execution status is recorded separately under
`results/cajode/` and is never inferred from this card.

## Purpose and claim boundary

Run only the frozen CAJODE receiver needed to add a fifth column to the three
rate-1/4, `N=1024` panels used by `p0.tex` slides 9–11. Reuse the existing
Standard, Partial FFT, JADE, and JADE-P histogram table without rerunning those
receivers.

This is a descriptive evaluation of an existing receiver. It introduces no
new architecture, objective, solver, tuning, reduced-pilot claim, or
performance threshold. Every packet outcome is retained, including acquisition
failure, numerical failure, an invalid word, and budget exhaustion.

The closest prior attempt, `R3-EMERAL-OFDM-FEC-CURVE-001`, is terminal after a
preflight defect and performed zero measured packet reconstructions. This new
ID expands the design from one pilot layout, four selected frames, and SNR
`0:2:18` to the complete slide grid. It does not reopen or rerun the closed ID.

## Frozen design

- Five pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%; exact known-coordinate
  counts and payload sizes are in `config/p0_slides_09_11.toml`.
- SNR: `0:2:30` dB under the campaign's nominal variance-parameter definition;
  it is not Eb/N0.
- Physical cases: Red 1–4, hydrophones 1–3, frames 1–47.
- Total attempts: `5 * 16 * 4 * 3 * 47 = 45,120`.
- Ordering within a shard: SNR, then frame. The 60 shards are the Cartesian
  product of pilot configuration, capture, and hydrophone.
- Payload seed: `4 + 100000*capture + frame`.
- Noise seed: `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
  One unit-variance complex Gaussian draw is reused across SNR values for each
  physical path/frame tuple and only its scale changes.
- QPSK, five OFDM symbols, LDPC `(K,N)=(2550,10200)`, nominal rate 1/4,
  `frame_sparse`, `npc=14`, graph seed `169616412`, and CRC-16.

CAJODE retains the frozen pseudo-Huber scale, pilot-only temporal prior,
cached channel factorization, update budget, tolerances, initialization, and
strict acceptance predicate listed in the campaign manifest. No decoder may
feed back into the CAJODE channel or bit updates.

## Gates

Before measured work, the runner must verify:

1. the campaign manifest and the five configuration digests;
2. the CAJODE submodule commit and frozen numerical-core digest;
3. the JadeJcade, Sonique, environment, and four capture identities;
4. all 45,120 unique case IDs, seed rules, and 60 disjoint shards;
5. generated-only construction and short-solve tests for every pilot layout;
6. the retained 7.5%-pilot Red-1/hydrophone-1/frame-2/18-dB anchor before the
   grid is expanded; and
7. a regression test covering ignored files in any source-lock inventory.

The runner is resumable only at completed packet boundaries. An existing row
may be skipped only after its case identity and stored digest validate; it may
never be silently recomputed or overwritten.

## Outputs

Each attempt has one case row with input identities, payload denominator,
returned-word status, payload/coded errors when available, CRC/parity/fixed-bit
status, numerical status, updates, and diagnostic time. Unavailable BER is not
replaced by an error count.

Aggregation produces:

- `results/cajode/frames.csv`: one row per attempted CAJODE packet;
- `results/cajode/receiver_frame_errors.csv`: scored-error histogram used by
  the plotter;
- `results/cajode/coverage.csv`: attempted, scored, and unscored counts for
  every pilot/SNR cell; and
- hashes and a completion record proving complete 45,120-case coverage.

The renderer must refuse to create the final PDFs unless every CAJODE
pilot/SNR cell has exactly 564 attempts and the histogram plus unscored count
accounts for all of them. The lower exact-payload share uses all attempts as
its denominator. The four cached baselines retain their original coverage and
are not represented as newly paired CAJODE controls.

