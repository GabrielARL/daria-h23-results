# Development archive inventory

Each entry below links an existing experiment directory and its original recorded outcomes. An outcome such as `failed` is preserved exactly. Tests and incomplete runs remain separate from the complete BER populations.

The [source index](SOURCE_INDEX.json) records every stored byte sequence, its original name and SHA-256. Larger text tables use lossless gzip compression. Historical paths describe the original execution environment.

## Experiment directories

| Existing directory | Files | Recorded outcomes |
| --- | ---: | --- |
| [daria-channel-pcg-01](archive/JadeJcade-runs/daria-channel-pcg-01/) | 3 | `complete` (1), `failed` (1) |
| [daria-full-objective-red-h123-queue-001](archive/JadeJcade-runs/daria-full-objective-red-h123-queue-001/) | 42 | Source/configuration records |
| [daria-n2048-r14-3pilot-speed02-001](archive/JadeJcade-runs/daria-n2048-r14-3pilot-speed02-001/) | 2 | Source/configuration records |
| [daria-n2048-r14-3pilot-speed02-002](archive/JadeJcade-runs/daria-n2048-r14-3pilot-speed02-002/) | 13 | `complete` (2) |
| [daria-objective-carry-01](archive/JadeJcade-runs/daria-objective-carry-01/) | 2 | `complete` (1), `failed` (1) |
| [daria-objective-carry-02](archive/JadeJcade-runs/daria-objective-carry-02/) | 2 | `complete` (1) |
| [daria-objective-carry-02-exec-002](archive/JadeJcade-runs/daria-objective-carry-02-exec-002/) | 3 | `complete` (1), `failed` (1) |
| [daria-objective-carry-03-exec-001](archive/JadeJcade-runs/daria-objective-carry-03-exec-001/) | 4 | `complete` (1), `failed` (1) |
| [daria-objective-carry-03-exec-002](archive/JadeJcade-runs/daria-objective-carry-03-exec-002/) | 4 | `complete` (1), `failed` (1), `passed` (1) |
| [daria-schedule-01](archive/JadeJcade-runs/daria-schedule-01/) | 17 | `failed_gate` (1), `passed` (1) |
| [daria-simp-freq-ev-only-001](archive/JadeJcade-runs/daria-simp-freq-ev-only-001/) | 1055 | `True` (2), `complete_rejected` (2) |
| [daria-simp-normalized-error-001](archive/JadeJcade-runs/daria-simp-normalized-error-001/) | 1582 | `True` (5), `complete_failed` (1), `complete_rejected` (3) |
| [daria-simp-normalized-error-red-h23-queue-001](archive/JadeJcade-runs/daria-simp-normalized-error-red-h23-queue-001/) | 20 | Source/configuration records |
| [daria-simplification-ablation-001](archive/JadeJcade-runs/daria-simplification-ablation-001/) | 30 | Source/configuration records |
| [daria-speed-01](archive/JadeJcade-runs/daria-speed-01/) | 2 | `passed` (1) |
| [daria-speed-02](archive/JadeJcade-runs/daria-speed-02/) | 2 | `complete` (1) |
| [daria-terminal-c-elision-01](archive/JadeJcade-runs/daria-terminal-c-elision-01/) | 2 | `complete` (1), `failed` (1) |
| [r3-cajode-paper-fill-001](archive/JadeJcade-runs/r3-cajode-paper-fill-001/) | 634 | `complete` (134), `passed` (3) |
| [r3-ls-beta-ev-parity-admm-red-h1-001](archive/JadeJcade-runs/r3-ls-beta-ev-parity-admm-red-h1-001/) | 10 | `complete_rejected` (1) |
| [r3-ls-beta-ev-scaled-anchor-red-h1-001](archive/JadeJcade-runs/r3-ls-beta-ev-scaled-anchor-red-h1-001/) | 13 | `complete_rejected` (1) |
| [r3-ls-beta-parity-admm-red-h1-001](archive/JadeJcade-runs/r3-ls-beta-parity-admm-red-h1-001/) | 7 | `complete` (2) |
| [r3-ls-ev-pilot-temporal-major-red-h1-001](archive/JadeJcade-runs/r3-ls-ev-pilot-temporal-major-red-h1-001/) | 11 | `complete_rejected` (1) |
| [r3-ls-ev-scaled-anchor-major-red-h1-001](archive/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/) | 17 | `complete_rejected` (1) |
| [r3-ls-ev-unscaled-anchor-major-red-h1-ablation-001](archive/JadeJcade-runs/r3-ls-ev-unscaled-anchor-major-red-h1-ablation-001/) | 38 | Source/configuration records |
| [r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001](archive/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/) | 79 | `complete_failed` (1), `complete_passed` (2) |
| [r3-pilot-temporal-robust-frequency-major-red-h1-001](archive/JadeJcade-runs/r3-pilot-temporal-robust-frequency-major-red-h1-001/) | 31 | `complete_passed` (1), `complete_rejected` (1), `complete_valid` (2) |
| [r3-pilot-temporal-robust-major-red-h1-001](archive/JadeJcade-runs/r3-pilot-temporal-robust-major-red-h1-001/) | 29 | `complete_passed` (1), `complete_rejected` (1) |
| [daria-minimal-search-20261201](archive/JadeJcade/work/daria-minimal-search-20261201/) | 240 | Source/configuration records |
| [src](archive/CAJODE-worktrees/daria-speed-01-20261129/src/) | 16 | Source/configuration records |
| [test](archive/CAJODE-worktrees/daria-speed-01-20261129/test/) | 10 | Source/configuration records |
| [experiments](archive/CAJODE-worktrees/daria-speed-01-20261129/experiments/) | 12 | Source/configuration records |

## Source recovery boundaries

Receipt-pinned sources are verified by their recorded hashes. The older revisions below were not recovered; their current versions and the original receipts are both retained. These gaps concern development diagnostics and experiment-card revisions; the code pinned by the complete H1–H3 populations is present.

| Receipt | Unrecovered historical file | Expected SHA-256 |
| --- | --- | --- |
| [record](archive/JadeJcade-runs/daria-channel-pcg-01/focused-tests/completion.toml) | `CAJODE-worktrees/daria-speed-01-20261129/experiments/DARIA-CHANNEL-PCG-01.md` | `2e148e0bb53af2fe2718ea108250bc67a3b72d47d383c0b4fa39ac370fefc518` |
| [record](archive/JadeJcade-runs/daria-objective-carry-01/focused-tests/completion.toml) | `CAJODE-worktrees/daria-speed-01-20261129/experiments/DARIA-OBJECTIVE-CARRY-01.md` | `495760d99f502cb6395fbf37b7a407802f0a949d20703e6af40257df083c7dd0` |
| [record](archive/JadeJcade-runs/daria-objective-carry-02-exec-002/focused-tests/completion.toml) | `CAJODE-worktrees/daria-speed-01-20261129/experiments/DARIA-OBJECTIVE-CARRY-02-EXEC-002.md` | `ee5596f602a541378efe4d1b9f3b2d563e16c86822e4252295c43af0a7ffd39d` |
| [record](archive/JadeJcade-runs/daria-terminal-c-elision-01/focused-tests/completion.toml) | `CAJODE-worktrees/daria-speed-01-20261129/experiments/DARIA-TERMINAL-C-ELISION-01.md` | `a2d89e45fe284e0d730d18cad6e0dab20e1a9d8a3ddb027cb4c06efda1535a04` |
| [record](archive/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/diagnostics/majorized-endpoint-execution-003.toml) | `JadeJcade/work/daria-minimal-search-20261201/diagnostics/majorized_endpoint.jl` | `900cbae8f792c2d98c7c679d5edc0a4133aa59c05f9a542d573fea5a1a7138a3` |
| [record](archive/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/diagnostics/majorized-endpoint-execution-003.toml) | `JadeJcade/work/daria-minimal-search-20261201/diagnostics/EXPERIMENT_CARD.md` | `62476cda7d5b58672933b89d4c53f716479688c700feb1f51d24f0f18659854f` |
| [record](archive/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/diagnostics/majorized-endpoint-execution-004.toml) | `JadeJcade/work/daria-minimal-search-20261201/diagnostics/majorized_endpoint.jl` | `7549452a8ec1ee6471f23d62376fd19dc7a936532bad16a4055e127b47f1d025` |
| [record](archive/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/diagnostics/majorized-endpoint-execution-004.toml) | `JadeJcade/work/daria-minimal-search-20261201/diagnostics/EXPERIMENT_CARD.md` | `8ab91b259f29c5e459a392cdb08f67b15280eb7e2c35b759229a76dc737d844a` |

## Included and excluded material

Included: source variants, numerical tests, configurations, launch/aggregation code, frame tables, diagnostic results, completion records, original failed outcomes and interrupted-run records. The paper and later published H2/H3 campaigns are indexed separately in the repository README.

Excluded: raw recordings, binary receiver state, per-case traces, large campaign case directories, process logs, quarantined attempts, duplicate baseline packet exports, runtime binaries, package depots and Git metadata. Historical receipts can refer to these excluded artifacts. Archive verification checks the exported files; it does not rerun every historical case or certify excluded binaries.
