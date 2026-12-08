# REBECCA: implementation variants and recorded results

The complete H1–H3 BER campaigns use **REBECCA (fast-full)**. This package
links those results to their frozen implementation and preserves the earlier
CCCP implementations, anchor experiments, timing comparisons and development
variants separately.

![REBECCA H1–H3 BER](figures/h1_h2_h3_overview.png)

[H1 by pilot ratio](figures/h1_by_pilot.png) ·
[H2 by pilot ratio](figures/h2_by_pilot.png) ·
[H3 by pilot ratio](figures/h3_by_pilot.png) ·
[vector figures](figures/) · [summary data](data/summary.csv)

## Which implementation produced which evidence?

| Implementation | Executed source and evidence | Coverage |
| --- | --- | --- |
| REBECCA (fast-full), `FIX-FAST-FULLC-01` | [Decoder](archive/consolidated/runtime/experiments/fix_fast_fullc_01/fullc_nms_2pass.jl), [campaign harness](archive/consolidated/runtime/experiments/rebecca_fast_full_red_curve_001/), [frozen H1 source](archive/consolidated/runs/rebecca-fast-full-red-h1-curve-001-a3/frozen/) | Complete H1, H2 and H3: 9,024 cases each. |
| Earlier REBECCA, double-loop CCCP | [Original v4 anchor source](archive/anchors/rebecca-red-anchor-01-v4-20261124/source/), [anchor records](archive/anchors/rebecca-red-anchor-01-v4-20261124/) | Anchor and numerical tests. |
| Analytic-Newton CCCP implementation, `decode_rebecca_fast` | [Executed old/fast snapshots](archive/consolidated/runtime/experiments/rebecca_fast_exact_01/results/red_anchor_analytic_structured_paired6_20261124T143600Z/source/), [paired measurements](archive/consolidated/runtime/experiments/rebecca_fast_exact_01/results/red_anchor_analytic_structured_paired6_20261124T143600Z/runs.csv), [original report](archive/consolidated/runtime/experiments/rebecca_fast_exact_01/RESULT.md) | Six timing pairs on one Red anchor. |
| Physical-point normalized-min-sum, two passes | [Frozen campaign](archive/consolidated/runs/r2-physical-point-nms-2pass-red-curve-001-a1/) | Complete H1: 9,024 eligible cases. |
| D-root single-sweep approximation | [Frozen campaign](archive/consolidated/runs/r3-rebecca-droot-single-sweep-approx-red-curve-001-a2/) | H1: 9,024 completed, 9,023 BER-eligible cases; 191/192 complete cells. |
| LS/parity-ADMM comparison | [Original campaign](archive/consolidated/runs/ls-parity-admm-red-h1-curve-001/) | Partial comparison: 1,823 cases; 32/192 complete cells. |
| Other implementation and solver variants | [Full development inventory](INVENTORY.md) | Original source, experiment cards, tests and retained results, including failed and interrupted attempts. |

Fast-full performs a full channel update, up to three normalized-min-sum
message-passing iterations, a coded-cavity channel update, then three further
message-passing iterations at most. Passing the recorded parity/known-bit/CRC
checks can shorten either message block; both channel updates are retained.
The channel block comes from DARIA's robust
temporal implementation; the bit updates use persistent normalized-min-sum
messages. Its [frozen configuration](archive/consolidated/runs/rebecca-fast-full-red-h1-curve-001-a3/campaign.toml)
records this schedule, the source hash and the numerical settings. The earlier
CCCP experiments have their own source snapshots and evidence in the table.

## Complete H1–H3 campaigns

All three campaigns cover Red 1–4, N=1024, pilot ratios 2.5%, 5% and 15%,
SNR 0:2:30 dB, and 47 frames per condition. Every campaign has 192 complete
conditions and 15,978,496 scored payload bits.

| Hydrophone | Completed / eligible cases | Payload-bit errors | Zero-error payloads | Native records |
| --- | ---: | ---: | ---: | --- |
| H1 | 9,024 / 9,024 | 674,922 | 5,685 | [Run a3](archive/consolidated/runs/rebecca-fast-full-red-h1-curve-001-a3/) |
| H2 | 9,024 / 9,024 | 410,049 | 6,530 | [Run a1](archive/consolidated/runs/rebecca-fast-full-red-h2-curve-001-a1/) |
| H3 | 9,024 / 9,024 | 320,494 | 7,228 | [Run a1](archive/consolidated/runs/rebecca-fast-full-red-h3-curve-001-a1/) |

BER is the total payload-bit errors divided by the total scored payload bits.
Aggregation across pilot ratios uses the payload lengths 2,284, 2,024 and
1,004 bits. Zero-error payload counts and CRC/parity acceptance are separate
columns in the [derived tables](data/) and original frame records.

The verifier checks each frame's payload, transmitted, replayed, noise,
received and corrected sample hashes against its campaign's frozen reference
index. It also recomputes every native aggregate from the frame records.
The [validation report](VALIDATION.json) records the counts and source checks.
The other campaign populations remain separate from these complete curves.

Plots show measured BER. An open downward triangle marks zero observed
errors at a plotting location of one error divided by the scored bits;
the CSV retains the measured value zero.

## Verify, rebuild and extract

Python 3.10+ is sufficient for verification; Python 3.10 also needs `tomli`.
Plot generation additionally needs Matplotlib. Run from the repository root:

```sh
python3 -B rebecca/reproduce.py --check
python3 -B -m unittest discover -s rebecca -p 'test_*.py' -v
python3 -B rebecca/reproduce.py --output /tmp/rebecca-plots-rebuilt
```

Choose a new output directory. These commands authenticate saved records and
regenerate tables and figures. Receiver campaigns are run separately.

Large text tables are stored as deterministic gzip files. Their original
bytes, lengths and SHA-256 hashes are in [SOURCE_INDEX.json](SOURCE_INDEX.json).
To obtain a campaign's original directory layout, including its source and
decompressed tables:

```sh
python3 -B rebecca/reproduce.py \
  --extract rebecca-fast-full-red-h1-curve-001-a3 \
  --output /tmp/rebecca-h1-source-and-results
```

Use the corresponding H2/H3 run name for those campaigns. The extracted
`campaign.toml`, `frozen_sha256.csv`, Julia project/manifest and campaign
README specify the original setup. Fresh replay requires the external Red
recordings, decoder support inputs and Julia dependencies; historical absolute
paths must be mapped to the local installation. Preserve the sibling frozen
`rebecca`, `daria` and `sonique` directories used by source includes.

## Provenance and publication scope

The archive preserves original source/result bytes and third-party notices.
The public release contains code, configurations, numerical records and
derived results. Raw Red recordings, per-case input/truth arrays, receiver-state
binaries, compiled executables, package depots and process logs remain external.
No new blanket license is assigned.

All text sources in the nine frozen campaign locks are included. The locks
also name three compiled LDPC utilities and one binary random-number support
file per campaign; these external inputs retain their original hashes in the
index. The associated C source and original copyright notice are preserved.

The two historical runtime locks contain 98 entries: 82 match the exported
path, 11 are recovered in another archived snapshot, four are excluded binary
inputs, and one historical revision of `test_bethe_cccp_coupled.jl` is missing.
The index maps each recovered entry to its exact snapshot. The missing item
is a test revision; the executed CCCP benchmark sources and complete fast-full
campaign sources are included. Historical READMEs describe their original
export date; use this page and the index to navigate the combined release.

The independent [release hash list](SHA256SUMS) covers the complete REBECCA
file inventory, including the documentation, verification code and figures.
The source exporter [export_local.py](export_local.py) records the local
selection rules and can rebuild the archive from the original workspace.
