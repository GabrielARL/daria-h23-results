# Acer R14 H1 transfer hold

The authenticated H1 handoff metadata is published, but Acer cannot launch
until the physical subset is transferred to this host.

- Expected path: `C:\DARIA_R14_ACER_H1_HANDOFF_20261218_001\subset`
- Scope: N=2048, rate 1/4, hydrophone 1, global ranges 1505-3008,
  4513-6016 and 7521-9024 (4,512 cases)
- Objects: 9,870 deduplicated physical objects, 1,531,655,616 bytes
- Transfer archive: `n2048-r14-h1-acer-inputs-20261218-001.tar.gz`, 1,466,895,307 bytes
- Transfer archive SHA-256: `0922ad61a5a4287fe6e68a3bdbac4155621b9eb98986d25b2c754d643c899cd9`

## Acer download procedure

The two parts are published on the GitHub Release
`n2048-r14-h1-acer-inputs-20261218-001`. Acer should download both assets into
a fresh directory; `curl.exe` supports retries and resume if the connection
drops:

- [part001](https://github.com/GabrielARL/daria-h23-results/releases/download/n2048-r14-h1-acer-inputs-20261218-001/n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part001)
- [part002](https://github.com/GabrielARL/daria-h23-results/releases/download/n2048-r14-h1-acer-inputs-20261218-001/n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part002)

```powershell
$base = 'https://github.com/GabrielARL/daria-h23-results/releases/download/n2048-r14-h1-acer-inputs-20261218-001'
curl.exe -L --fail --retry 8 --retry-all-errors -C - -o n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part001 "$base/n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part001"
curl.exe -L --fail --retry 8 --retry-all-errors -C - -o n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part002 "$base/n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part002"
if ((Get-FileHash -Algorithm SHA256 .\n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part001).Hash.ToLower() -ne 'c2cbd12ee7f999c7e31950000b784947d0415b763691b865644ac7964bc85c27') { throw 'part001 checksum differs' }
if ((Get-FileHash -Algorithm SHA256 .\n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part002).Hash.ToLower() -ne 'db214fd8f0756c5513b407064690a2cb133f8e0882ad1dc02c7b925f857dd11d') { throw 'part002 checksum differs' }
cmd /c copy /b n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part001+n2048-r14-h1-acer-inputs-20261218-001.tar.gz.part002 n2048-r14-h1-acer-inputs-20261218-001.tar.gz
if ((Get-FileHash -Algorithm SHA256 .\n2048-r14-h1-acer-inputs-20261218-001.tar.gz).Hash.ToLower() -ne '0922ad61a5a4287fe6e68a3bdbac4155621b9eb98986d25b2c754d643c899cd9') { throw 'archive checksum differs' }
New-Item -ItemType Directory -Path C:\DARIA_R14_ACER_H1_HANDOFF_20261218_001 -ErrorAction Stop
tar -xzf n2048-r14-h1-acer-inputs-20261218-001.tar.gz -C C:\DARIA_R14_ACER_H1_HANDOFF_20261218_001
```

The archive expands to `C:\DARIA_R14_ACER_H1_HANDOFF_20261218_001\subset`.
After extraction, Acer must run the published verifier with the independently
registered completion, provenance, reference, preparation, source-inventory,
exporter and source-commit pins. GitHub's server-reported sizes and SHA-256
digests are recorded in `release.json`. Remote extraction, verifier execution
and receiver launch are still pending Acer's acknowledgement.

After transfer, run the published Acer handoff verifier, then perform two real
preflight cases for DARIA and IRIS, record the memory/storage budget and host
ACK, and run DARIA before IRIS. Do not regenerate or reseed the subset and do
not launch before the physical objects are authenticated.
