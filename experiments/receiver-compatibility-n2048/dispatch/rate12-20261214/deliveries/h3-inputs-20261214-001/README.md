# H3 N2048 physical inputs published for Acer

All 9,024 H3 N=2048 rate-1/2 physical input cases are complete and independently
verified. The H2 host (DESKTOP-BIIAJA2) generated this bundle for Acer
(DESKTOP-S3CP09N). Generation and initial verification took 447.156 seconds.
All six sample cases reproduced exactly across all five arrays; population and
tamper tests passed without skips. No acquisition or receiver solves occurred.

[Download the complete physical bundle](https://github.com/GabrielARL/daria-h23-results/releases/tag/n2048-r12-h3-inputs-20261214-001).

The archive contains all 28,969 files: physical objects, case receipts, source
snapshots, reference, completion and provenance. Every archive member passed
SHA256 readback. GitHub independently reported matching hashes and sizes for
all five release assets; the publication receipt is `release.json`.

Download all three parts into a fresh directory:

- [n2048-r12-h3-inputs-20261214-001.tar.gz.part001](https://github.com/GabrielARL/daria-h23-results/releases/download/n2048-r12-h3-inputs-20261214-001/n2048-r12-h3-inputs-20261214-001.tar.gz.part001)
- [n2048-r12-h3-inputs-20261214-001.tar.gz.part002](https://github.com/GabrielARL/daria-h23-results/releases/download/n2048-r12-h3-inputs-20261214-001/n2048-r12-h3-inputs-20261214-001.tar.gz.part002)
- [n2048-r12-h3-inputs-20261214-001.tar.gz.part003](https://github.com/GabrielARL/daria-h23-results/releases/download/n2048-r12-h3-inputs-20261214-001/n2048-r12-h3-inputs-20261214-001.tar.gz.part003)

In that directory, reconstruct and check the archive using PowerShell:

```powershell
cmd /c copy /b n2048-r12-h3-inputs-20261214-001.tar.gz.part001+n2048-r12-h3-inputs-20261214-001.tar.gz.part002+n2048-r12-h3-inputs-20261214-001.tar.gz.part003 n2048-r12-h3-inputs-20261214-001.tar.gz
$archiveHash = (Get-FileHash -Algorithm SHA256 'n2048-r12-h3-inputs-20261214-001.tar.gz').Hash.ToLowerInvariant()
if ($archiveHash -ne 'dc48e51f76de30fcec9c5ba11161c3aa765572658da0b7a82f9e47ab1144a4fc') { throw 'Archive checksum differs' }
New-Item -ItemType Directory -Path C:\DARIA_N2048_H3_INPUTS -ErrorAction Stop
tar -xzf n2048-r12-h3-inputs-20261214-001.tar.gz -C C:\DARIA_N2048_H3_INPUTS
```

From `experiments/receiver-compatibility-n2048/inputs`, verify using these
independently Git-registered pins, rather than trusting only bundle-local pins:

```powershell
python -B bundle.py verify --output C:\DARIA_N2048_H3_INPUTS --completion-sha b665df23dfd8b5841047eefb4e48e917f18b39ff4d67e1770b38091857bf3788 --provenance-sha 01d5a7c633e41900bb04068c3861ee0940aec226118626e56f7e673b25bfc4d2
```

Acer's extraction and receiver-side verification have not been observed here.
Both receivers must use the same saved received arrays. The authenticated input
consumer, bounded offline worker/controller, source/host/output registration and
two real receiver preflight cases with full-state readback and measured RSS/storage
remain separate requirements. Run DARIA first, then IRIS after successful completion;
preserve the frozen objective and update schedules, one numerical worker/thread
and the 10 GiB reserve. Existing N1024 holds and H2 inputs are unchanged.

`registration.json` preserves the earlier local-only registration state;
`delivery.json` and `release.json` record the later full physical publication.
The compact receipts-and-source archive in Git excludes physical objects.
This is a new input registration, not archived-equivalence evidence or BER results.
