# Acer R14 H3 preparation handoff

The R14 preparation code now has an Acer-only Windows byte-lock adapter. It
does not create, replace or delete Acer's numerical lock; it acquires one byte
with `msvcrt.locking` and refuses a missing, empty, symlinked or already-held
lock. The host check requires `DESKTOP-S3CP09N`, so this cannot be run on BIIA.

On Acer, pull this commit and use a fresh LF checkout. Complete the normal
source-closure, geometry and 24-case sample gates first. Then run the full
export with Acer's existing byte-lock path:

```powershell
$Tools = 'C:\path\to\daria-h23-results\experiments\receiver-compatibility-n2048\dispatch\rate14-20261217\preparation-20261217-001'
$AcerLock = 'C:\path\to\Acer\existing\n2048-receiver.lock'
python -B "$Tools\r14_inputs.py" generate `
  --preparation $Prep\preparation.json --preparation-sha256 $PreparationSHA `
  --hydrophone 3 --mode full --output C:\DARIA_R14_INPUTS_H3_20261218_001 `
  --sample-output C:\DARIA_R14_SAMPLE_H3_20261218_001 `
  --sample-verification-sha256 $SamplePins.verification_sha256 `
  --julia $Julia --depot $Depot --lock $AcerLock
```

Run the independent full verifier and register the resulting completion,
provenance, reference, preparation, source-inventory and exporter pins before
using the R14 controller. The generated H3 bundle must be complete (9,024
cases), rate `1/4`, hydrophone `3`, and receiver-independent; do not substitute
the older R12 rate-`1/2` H3 release.
