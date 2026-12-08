# DARIA variants

The variants differ in the objective, its numerical implementation, or the
execution schedule. A reproducible version is specified by both the source
hash and the recorded configuration. Several experiments use the same source
file with different coefficients.

[Complete inventory](INVENTORY.md) · [completion index](completion_index.csv) ·
[code-version index](code_index.csv) · [source/hash manifest](SOURCE_INDEX.json) ·
[validation](VALIDATION.md).

## Complete later full-objective H1 run

The complete run is
`R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001`,
`execution-001/campaign-exec-002`.

- [Frozen candidate and harness](archive/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/campaign-exec-002/source-snapshot/).
- [Campaign configuration](archive/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/campaign-exec-002/campaign.toml).
- [Native final results](archive/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/campaign-exec-002/aggregation/final/).

Its 9,024 eligible H1 cases contain 838,840 payload-bit errors. The recorded
development outcome is `complete_failed`: the full population was scored,
while some condition-level requirements failed. H2/H3 launch/configuration
sources are preserved in the [full-objective queue archive](archive/JadeJcade-runs/daria-full-objective-red-h123-queue-001/).
That queue has no completed H2/H3 population here.

This candidate and the original normalized-error candidate have the same
source hash, `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
The full-objective run sets `delta=0.926`; the normalized-error run uses the
source default `delta=Inf`. Both retain the symbol-variance contribution.
The optimized H2/H3 candidate has hash
`d002fbfaba61e469dd0a8098fcffaaa827f0284fc96677843e0f6b511660c28a`.
The [paper receiver](../paper_v4/README.md) is a separate archived implementation.

## Objective variants

The [minimal-search source collection](archive/JadeJcade/work/daria-minimal-search-20261201/)
contains original candidates, tests, wrappers and experiment cards.
Directory names below preserve the development names.

| Source/configuration variant | Code | Recorded results |
| --- | --- | --- |
| Initial least-squares candidate | [source collection](archive/JadeJcade/work/daria-minimal-search-20261201/) | [LS/beta experiment](archive/JadeJcade-runs/r3-ls-beta-parity-admm-red-h1-001/) |
| `ev` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/ev/) | [records](archive/JadeJcade-runs/r3-ls-beta-ev-parity-admm-red-h1-001/) |
| `scaled_anchor` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/scaled_anchor/) | [records](archive/JadeJcade-runs/r3-ls-beta-ev-scaled-anchor-red-h1-001/) |
| `majorized` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/majorized/) | [records](archive/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/) |
| `exact_ev_unscaled_anchor` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/exact_ev_unscaled_anchor/) | [records](archive/JadeJcade-runs/r3-ls-ev-unscaled-anchor-major-red-h1-ablation-001/) |
| `pilot_temporal` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/pilot_temporal/) | [records](archive/JadeJcade-runs/r3-ls-ev-pilot-temporal-major-red-h1-001/) |
| `robust_pilot_temporal` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/robust_pilot_temporal/) | [records](archive/JadeJcade-runs/r3-pilot-temporal-robust-major-red-h1-001/) |
| `frequency_pilot_temporal` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/frequency_pilot_temporal/) | [records](archive/JadeJcade-runs/r3-pilot-temporal-robust-frequency-major-red-h1-001/) |
| `inactive_noise_pilot_temporal` | [code](archive/JadeJcade/work/daria-minimal-search-20261201/inactive_noise_pilot_temporal/) | Complete later full-objective H1 run above. |
| `plain_normalized_error` | [configuration and scripts](archive/JadeJcade/work/daria-minimal-search-20261201/plain_normalized_error/) | [H1](../results/h1/), [optimized H2](../results/h2/), [optimized H3](../results/h3/). |

The first eight rows have diagnostic or short-test records, rather than
complete H1–H3 populations. Original outcome files specify evaluated cases.

The [simplification experiment card](archive/JadeJcade-runs/daria-simplification-ablation-001/queued-source-003/EXPERIMENT_CARD.md)
also defines seven coefficient variants: `TWO-TERM`, `BETA-ONLY`,
`TEMPORAL-ONLY`, `QUADRATIC-CORE`, `FREQ-EV`, `FREQ` and `EV`.
The configurations and all available execution records are retained.
The separate [FREQ-EV execution](archive/JadeJcade-runs/daria-simp-freq-ev-only-001/)
has anchor/screen results and interrupted slab records; no complete full-grid
curve is plotted for it. Planned variants without completed data remain listed
as configurations, with no invented BER results.

## Implementation variants

The [numerical source collection](archive/CAJODE-worktrees/daria-speed-01-20261129/src/),
[tests](archive/CAJODE-worktrees/daria-speed-01-20261129/test/) and
[experiment cards](archive/CAJODE-worktrees/daria-speed-01-20261129/experiments/)
include speed implementations, channel-PCG, terminal-channel elision, and
objective-carry revisions. Receipt-pinned frozen sources are also retained
under the corresponding simulation worktrees in the archive.

| Experiment | Recorded outcome files |
| --- | --- |
| `DARIA-SPEED-01` | [records](archive/JadeJcade-runs/daria-speed-01/) |
| `DARIA-SPEED-02` | [records](archive/JadeJcade-runs/daria-speed-02/) |
| `DARIA-SCHEDULE-01` | [records](archive/JadeJcade-runs/daria-schedule-01/) |
| `DARIA-CHANNEL-PCG-01` | [records](archive/JadeJcade-runs/daria-channel-pcg-01/) |
| `DARIA-TERMINAL-C-ELISION-01` | [records](archive/JadeJcade-runs/daria-terminal-c-elision-01/) |
| `DARIA-OBJECTIVE-CARRY-01` | [records](archive/JadeJcade-runs/daria-objective-carry-01/) |
| `DARIA-OBJECTIVE-CARRY-02` | [initial records](archive/JadeJcade-runs/daria-objective-carry-02/), [execution 002](archive/JadeJcade-runs/daria-objective-carry-02-exec-002/) |
| `DARIA-OBJECTIVE-CARRY-03` | [execution 001](archive/JadeJcade-runs/daria-objective-carry-03-exec-001/), [execution 002](archive/JadeJcade-runs/daria-objective-carry-03-exec-002/) |

Each numerical or timing test has its recorded cases and iteration counts.
It supplies no additional full-grid BER curve. Failed stages are preserved
alongside passes.

## Historical additional curves

The [paper-fill experiment archive](archive/JadeJcade-runs/r3-cajode-paper-fill-001/)
contains 32 complete curves across attempts 003, 004 and 005. Each curve has
47 frames at each of 16 SNRs, a completion record and a hash-pinned frame table.
Configurations cover N=2048 with several pilot ratios and N=1024 with 20%
pilots. Coverage varies by capture and hydrophone; the [plot data](../plots/data/supplemental_curves.csv)
identifies each attempt separately. Repeated attempts are never pooled as
additional independent frames.

The [SPEED02 N=2048 experiments](archive/JadeJcade-runs/daria-n2048-r14-3pilot-speed02-002/)
retain their preflight and execution records. The interrupted SPEED02 campaign
has no authenticated complete curve here. It is distinct from both historical
complete curves and the [later normalized-error N=2048 snapshot](../results/n2048/h1/partial/).

## Archive use

```sh
python3 -B variants/archive.py
```

This reads each indexed file, decompresses it if needed, and verifies its
original byte count and SHA-256. Recovered sources are also checked against
their receipt pins. Eight historical-revision gaps are identified explicitly;
these do not affect the complete plotted populations.

Original absolute paths remain in historical launchers and provenance records.
Fresh execution requires external recordings, recorded Julia environments
and local path setup. The archive can regenerate the published tables and
plots without the recordings. No campaign was launched for this release.
