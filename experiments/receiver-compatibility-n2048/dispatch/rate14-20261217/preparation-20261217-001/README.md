# Quarter-rate inputs: prepare the source, test a sample, then export

These tools prepare receiver-independent N=2048, rate-1/4 inputs on the
registered producer for H1, H2 or H3. They do not implement or launch a
receiver, register a campaign, change assignments, or arm the queue. H1 has
one complete 9,024-case population, produced on BIIA; Acer receives its
existing Red3–4 share from that population.

The direct frozen configuration path uses LDPC `(n,k)=(12240,3060)`, three
OFDM symbols, and the pinned quarter-rate graph. It avoids the generic Rebecca
quarter-rate fixture, whose payload assumptions are for N=1024. The derived
exporter retains the original payload/noise seeds, modulation and replay
calculations. All configurations, graph and runtime type checks precede the
first physical array.

## Scope of the tests

The publication includes metadata/guard tests and synthetic saved-byte tests.
The separate geometry command checks the real Julia runtime and known-pilot
coordinates without generating a payload, waveform or receiver result. Neither
test establishes physical-sample success, full-input registration, receiver
equivalence or BER performance. The 24-case sample and the full export below
still have to be validated on the assigned producer.

**Acer H3 generation uses a separate Windows byte-lock adapter.** Run the
generation only on the registered `DESKTOP-S3CP09N` host, against Acer's
pre-existing non-empty numerical lock file. The adapter acquires one byte with
`msvcrt.locking`, never replaces or deletes the lock, and rejects a held or
symlinked file. Do not substitute BIIA's exclusive-create marker and do not
run H3 generation on BIIA.

On Acer, after the source/sample gates pass, invoke the same `generate` command
with `--hydrophone 3 --lock <Acer's existing byte-lock path>`. The generated
bundle must still pass the independent sample/full verification and external
pin registration before any receiver preflight.

## Before running on BIIA

Use a fresh LF publication checkout containing this exact committed tooling.
Keep the old active/frozen receiver checkout unchanged. Set the following
PowerShell variables from the existing authenticated rate-1/2 installation:

- `$Tools`: this directory in the new publication checkout.
- `$Frozen`: the original frozen source root containing the pinned N1024
  fixtures/runtime manifest and N2048 fixtures/exporter.
- `$Package`, `$Julia`, `$Depot`: the existing runtime package, Julia 1.12.6
  executable and offline depot. The script verifies all 196 runtime files.
- `$Python`: Python with NumPy and `tomllib` (or Python 3.10 with `tomli`).
- `$Prep`, `$Geometry`, `$Sample`, `$Full`: four new output paths whose parents
  exist. Never reuse a failed or partially written directory.

The existing BIIA lock is exactly `C:\DARIA_H23\n2048-receiver.lock`. Wait for
all numerical work to finish. The helper creates its own O_EXCL marker and
removes only that authenticated marker after its child exits; it does not clear
a pre-existing marker. Keep at least 10 GiB free plus the 512 MiB temporary
reserve and the measured input budget. One numerical thread, offline package
mode and a 2 GiB producer RSS limit are enforced. No automatic retry follows a
failed export. Inspect and preserve its logs, partial files and lock evidence.

These are manual input-preparation commands for the assigned producer when
input generation is authorized. Publication of these tools starts nothing.

## 1. Freeze and check the separate source closure

```powershell
& $Python -B -m unittest discover -s $Tools -p test_r14_inputs.py
if ($LASTEXITCODE -ne 0) { throw 'Preparation tests failed' }
& $Python -B "$Tools\r14_inputs.py" prepare --source-root $Frozen --package $Package --output $Prep
if ($LASTEXITCODE -ne 0) { throw 'Source preparation failed' }
```

Record the printed `preparation_sha256` independently as `$PreparationSHA`.
The output includes a separate closure, source snapshots and `preparation.json`.
The original half-rate source is not edited. Then check and test that closure:

```powershell
& $Python -B "$Tools\r14_inputs.py" check --preparation "$Prep\preparation.json" --preparation-sha256 $PreparationSHA
if ($LASTEXITCODE -ne 0) { throw 'Source closure changed' }
& $Python -B "$Tools\r14_inputs.py" geometry `
  --preparation "$Prep\preparation.json" --preparation-sha256 $PreparationSHA `
  --output $Geometry --julia $Julia --depot $Depot --lock 'C:\DARIA_H23\n2048-receiver.lock'
if ($LASTEXITCODE -ne 0) { throw 'Geometry/type hold; preserve logs' }
```

`--allow-unpublished-preparation` is for geometry-only development on an
unpublished checkout. Such a closure is deliberately forbidden from exporting
physical inputs. Do not change its flag manually; prepare again from the
published tooling.

## 2. Export and independently verify the 24-case sample

Set `$Hydrophone` to 1 for the shared H1 population or 2 for BIIA's own H2.
The sample covers every pilot ratio and capture at SNR 0 and 30 dB, frame 1.

```powershell
& $Python -B "$Tools\r14_inputs.py" generate `
  --preparation "$Prep\preparation.json" --preparation-sha256 $PreparationSHA `
  --hydrophone $Hydrophone --mode sample --output $Sample `
  --julia $Julia --depot $Depot --lock 'C:\DARIA_H23\n2048-receiver.lock'
if ($LASTEXITCODE -ne 0) { throw 'Physical sample hold; no automatic retry' }
$SamplePins = Get-Content -Raw "$Sample\pins.json" | ConvertFrom-Json
```

The verifier checks actual payload, transmitted, replayed, noise and received
bytes; the exact received=replay+noise construction; replay power and the
SNR-dependent noise scale;
cross-SNR noise scaling; case order; source snapshots; configurations and graph.
This is new quarter-rate input evidence, not archived sample-equivalence or a
receiver result. Preserve the source, sample, logs, verification and pins.

## 3. Export the full population only after that exact sample passes

```powershell
& $Python -B "$Tools\r14_inputs.py" generate `
  --preparation "$Prep\preparation.json" --preparation-sha256 $PreparationSHA `
  --hydrophone $Hydrophone --mode full --output $Full `
  --sample-output $Sample --sample-verification-sha256 $SamplePins.verification_sha256 `
  --julia $Julia --depot $Depot --lock 'C:\DARIA_H23\n2048-receiver.lock'
if ($LASTEXITCODE -ne 0) { throw 'Full-input hold; preserve the partial attempt' }
$FullPins = Get-Content -Raw "$Full\pins.json" | ConvertFrom-Json
& $Python -B "$Tools\r14_inputs.py" verify --output $Full `
  --completion-sha256 $FullPins.completion_sha256 --provenance-sha256 $FullPins.provenance_sha256
if ($LASTEXITCODE -ne 0) { throw 'Independent full-input verification failed' }
```

Full export requires the verified sample from the same preparation, hydrophone
and producer, and budgets storage from its measured bytes. Keep the complete
9,024-case manifest even when delivering only Acer's 4,512-case object union.
Exchange its expected completion, provenance, reference, preparation, source
inventory, exporter and full source-commit pins through an authenticated
handoff. Do not rename, renumber or independently reconstruct Acer's share.

## What this does not finish

Registered quarter-rate receiver source/consumer support, native/optimized
full-state equivalence, two real-input preflight cases per receiver, measured
receiver/state/temporary-write budgets, host ACK and explicit receiver-launch
approval remain required. The queue readiness flags remain false. Follow
[the unblock handoff](../UNBLOCKING_20261217.md) for both hosts' remaining gates.
