# Final 752 H3 reference audit

Status: `missing_independent_reference_not_export_failure`.

The audited local and published archives do not contain qualifying independent reference records for H3, N=1024, code rate 1/2, cases **8273–9024**. These are the 752 p15/Red4 cases: SNR 0:2:30 dB, frames 1–47, from `p15-snr00-red4-h3-f01` through `p15-snr30-red4-h3-f47`. The accompanying JSON lists every missing case ID.

This audit was performed on 2026-12-14 at 02:44:03 UTC (10:44:03 Asia/Shanghai). It generated no references or input arrays and ran no receiver.

## Evidence

- The request is `dispatch/iris-bp-rate12-20261213/acknowledgements/acer-tail-6001-9024-001/requests/cases-8273-9024/independent-reference-request.json`, under `experiments/receiver-compatibility-n1024`. Its SHA-256 is `c00a77523a072d7d253c548df023d554a4d0d89f6884c99350e7e42960d08a87`.
- At repository commit `66a6f39e2ba531aab14de11fd2aa6f5c1995e97a`, `paper_grid/results/frames.csv.gz` has SHA-256 `e9232464e35e70fbd721a376d8d434a0c26809300dba1c07c33d73d612d1de6b`. Its 29,328 rows include 8,272 N=1024 rate-1/2 H3 rows and **zero** rows for `n1024-r05-p15-red4-h3`. The only published p15/Red4 curve is H1.
- The registered `references/h3.toml` has 8,272 cases, ending at case 8272; SHA-256 `70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d`.
- Original EXP-04 was user-paused at 29,601/81,216 committed cases. The pause record identifies 39 complete curves and 273 committed cases in `n1024-r05-p15-red4-h2`. H3 had not started. The incomplete `f18_s2` directory is excluded. This is documented in `/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-exp04-paper-grid-001/execution-003/PAUSED-20261210T151658Z.md` (SHA-256 `07fdb2e38b9f255d3578c8b8aeaee59d084a72066b7e17e192997b275ed25a1a`) and its `status.json` (SHA-256 `f718eb01d3f2e2693d56edbb639710ef92552e031bc0f9f9d9e32ec25dfb75b3`).
- The exact curve-directory search under `JadeJcade-runs` returned zero matches. The locally reachable Git history has no commits for `paper_grid/results/curves/n1024-r05-p15-red4-h3.tar.gz`.
- Older p15/Red4/H3 JADE/Jcade archives cannot fill this gap. Their quarter-rate configuration uses `ldpc_k=2550`, payload 1004; the requested half-rate configuration uses `ldpc_k=5100`, payload 3554. Consequently, the physical inputs are not interchangeable.

The JSON records absolute evidence paths, configuration pins, all 752 case IDs and the limited search scope. Uninspected remote-machine files may still contain an independent archive; this audit does not assert global nonexistence.

## Handoff consequence

Deliver **6001–8272** as its own verified 2,272-case bundle. Keep **8273–9024** blocked for missing independent references, not marked as an exporter failure. Each missing case needs independently archived payload, transmitted, noiseless replayed, noise and received SHA-256 values, plus configuration, graph, capture, source and runtime provenance. Newly exported arrays must not certify themselves. No quarter-rate references were reused, no existing campaign output was changed, and no receiver was run.
