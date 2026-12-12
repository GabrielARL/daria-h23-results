# H3 rate-1/4 execution bundle: 6,000 recorded cases

This archives the complete retained execution for **N=1024, code rate 1/4,
hydrophone 3, fixed 50-update S2-log**. The requested 6,000-case target was
reached. It remains a partial population of 6,000/9,024, not a full BER curve.

The bundle includes every serialized decoder state and full trace, all 6,000
receipts and completion markers, source snapshots, configuration and Julia
environment files, both input reference tables, the original failure, repair
registration and validation, the Windows Julia 1.12.6 runtime, its offline
dependencies, embedded Python, and all four Red recordings. No results from
the unfinished rate-1/2 preparation are included.

The 5,284 original cases and 716 separately registered repair cases retain
their original bytes and run hashes. The repair changed only the 16 input
reference rows for p05 / Red 4 / frame 21, none already completed. Its cause
remains unresolved. This locally derived scaffold has **not** demonstrated
external ThinkPad waveform equality. See the original evidence for details.

All 6,000 states were deserialized and audited again before packaging,
including receipt/state SHA-256 binding and all 50 numerical update gates.
`scientific-audit.toml`, `summary.json`, and `cases.csv` contain the audit
and case index. `restoration-validation.json` records clean extraction and
two exact offline replays, one original case and one repaired case.

## Obtain and verify

Download **every asset** from the [execution-bundle release](https://github.com/GabrielARL/daria-h23-results/releases/tag/h3-r025-execution-6000-20261212)
into one folder. The archives are independent ZIP files; extract them all
into the same destination. `bundle-manifest.json` binds every archived file
and ZIP to its byte length and SHA-256; `SHA256SUMS` lists the ZIP checksums.
There is no Git LFS dependency. Large states are release assets, while the
manifest, metadata archive, tools and audit are committed on `main`.
Use a short extraction path on Windows, such as `$env:USERPROFILE\h3-r025`,
because the preserved scientific source tree has deeply nested directories.

With Python 3.11 or newer:

```powershell
python .\verify_h3_quarter_bundle.py --archives . --extract .\restored
```

If Python is not installed, first use Windows to extract the runtime, then
use its included Python to verify and extract everything else:

```powershell
Expand-Archive .\offline-windows-runtime.zip -DestinationPath .\restored
.\restored\outputs\daria-windows\runtime\python\python.exe .\verify_h3_quarter_bundle.py --archives . --extract .\restored
```

After download and extraction, auditing and replay require no internet:

```powershell
.\restored\work\use_h3_quarter_bundle.ps1 -Mode audit
.\restored\work\use_h3_quarter_bundle.ps1 -Mode replay -Case p05-snr00-red4-h3-f20
.\restored\work\use_h3_quarter_bundle.ps1 -Mode replay -Case p05-snr00-red4-h3-f21
```

The original manifests preserve their historical absolute paths. The portable
audit/replay helpers resolve files within the extracted bundle without
rewriting those records. Replay verifies the original waveform, decoder input,
configuration, and full state/trace; it fails if a different machine generates
different bytes. A replay is verification and never adds production cases.

Raw recordings originate from the [UWA channel collection](https://uwa-channels.github.io/channels/).
Third-party runtime and source notices are retained with their files.
Git credentials, unrelated campaigns, Julia usage logs, and rebuildable
compiled caches are excluded.
