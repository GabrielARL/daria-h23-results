# Normalized-error DARIA, N=2048

LDPC rate 1/4; H1–H3; nominal pilot ratios 2.5%, 5% and 15%; 9,024 cases
per hydrophone. The [settings](experiment.json) and [active-attempt pointer](current.json)
describe the current campaign. The cost function is unchanged for the implementations listed below; execution profiles and attempts remain separate.

| Attempt | Implementation | Published results |
| --- | --- | --- |
| `active-set-005` — current optimized solver | [Candidate](attempts/active-set-005/implementation/candidate.jl) · [source manifest](attempts/active-set-005/manifest.json) | [H1 final](attempts/active-set-005/results/h1/final/) · [H2 final](attempts/active-set-005/results/h2/final/) · [H3 partial](attempts/active-set-005/results/h3/partial/) |
| `windows-speed-v6-010` — complete Windows campaign | [Source manifest](attempts/windows-speed-v6-010/manifest.json) · [validation](attempts/windows-speed-v6-010/validation/FAST-FRONTEND-VALIDATION.json) | [H1 final](attempts/windows-speed-v6-010/results/h1/final/) · [H2 final](attempts/windows-speed-v6-010/results/h2/final/) · [H3 final](attempts/windows-speed-v6-010/results/h3/final/): 27,072 cases |
| `windows-speed-v5-009` — native Windows, paused | [Candidate](attempts/windows-speed-v5-009/implementation/candidate.jl) · [source manifest](attempts/windows-speed-v5-009/manifest.json) | [H1 partial: 2,256 cases](attempts/windows-speed-v5-009/results/h1/partial/); H2/H3 queued |
| `optgc-003` — earlier solver | [Candidate](attempts/optgc-003/implementation/candidate.jl) · [source manifest](attempts/optgc-003/manifest.json) | [H1 final: 9,024 cases](attempts/optgc-003/results/h1/final/) · [H2 partial: 3,110 cases](attempts/optgc-003/results/h2/partial/) |

The shared [harness](harness/) is stored once. Attempt manifests map original
source filenames to repository paths and hashes. Each result's `campaign.toml`
and completion receipt identify the attempt that produced it.

`partial/ber_vs_snr.csv` covers only the cases in its `snapshot.json`.
`final/ber_vs_snr.csv` covers the complete population recorded by `summary.json`.
Do not combine rows from different attempts. Full per-case receiver binaries
remain on the compute machine and are excluded from this export.

## Execution and publication

[Scripts](scripts/) contain the launcher, Windows supervisors, validator and
publisher. They are deployment tools for the existing Windows/WSL installation;
this repository does not bundle the recordings, frozen Julia environment, or
runtime. Computation uses the local environment in offline mode. The separate
publisher retries when GitHub becomes reachable.

Future exports use `attempts/<active-attempt>/results/hN/{partial,final}`.
The publisher never restores the retired `code/n2048` or `results/n2048` paths.
Verify this experiment and its result receipts from the repository root with:

```sh
python -B tools/verify_repository.py
```

Earlier H1 partial checkpoints from `optgc-003` are superseded by its complete
H1 result and remain available in Git history. [Migration details](../../docs/REORGANIZATION.json).
