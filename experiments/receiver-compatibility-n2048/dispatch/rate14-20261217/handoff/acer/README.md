# Acer H1 quarter-rate handoff status

Status: **not ready for execution**.

This receipt records the queue and redistribution preflight only. No canonical
quarter-rate H1 input manifest, physical arrays, or numerical results are being
claimed or handed off to Acer.

The required handoff is:

- hydrophone 1, N=2048, rate 1/4;
- one complete 9,024-case manifest covering the three pinned pilot ratios,
  four captures, 16 SNR points, and 47 frames;
- authenticated object hashes bound to the pinned source, configuration, and
  LDPC graph;
- Acer's Red3-4 subset: global ranges `[1505,3008]`, `[4513,6016]`, and
  `[7521,9024]` (4,512 cases per receiver).

The active queue currently has `canonical_input_manifest_sha256`, source, and
graph pins unset and `registered=false`. Existing local input bundles are
rate-1/2 and are not compatible with this handoff. Do not launch or reconstruct
the shard independently until the complete manifest and subset hashes are
registered.

## Check a delivered population without launching a receiver

`verify_handoff.py` is an intake checker, not an exporter or runner. Supply all
9,024 metadata records and source snapshots in `$Metadata`; `$Subset` must
contain the exact union of physical objects needed for Acer's 4,512 cases.
The two directories may coincide only when their `objects` directory contains
that exact subset, not the full population's extra objects.

Use Python with NumPy installed. Obtain the expected hashes and full source
commit from BIIA's authenticated registration/handoff, independently of the
files being checked. Do not simply hash an untrusted delivery and use those
values as its expected pins.

```powershell
& $Python -B -m unittest discover -s $Handoff -p test_verify_handoff.py
if ($LASTEXITCODE -ne 0) { throw 'Intake tests failed' }
& $Python -B "$Handoff\verify_handoff.py" `
  --full-manifest-dir $Metadata --subset-dir $Subset `
  --completion-sha256 $CompletionSHA --provenance-sha256 $ProvenanceSHA `
  --reference-sha256 $ReferenceSHA --preparation-sha256 $PreparationSHA `
  --source-inventory-sha256 $SourceInventorySHA --exporter-sha256 $ExporterSHA `
  --source-commit $SourceCommit --report $NewReportPath
if ($LASTEXITCODE -ne 0) { throw 'Intake hold; preserve evidence and do not launch' }
```

Set `$Handoff` to this directory in a current publication checkout. Use a new
report path outside the delivered evidence. The checker performs no Julia
call, reconstruction, receiver execution, queue edit or registration. A passing
intake report alone does not make any queued job ready for execution.

See [the Windows unblock handoff](../../UNBLOCKING_20261217.md) for the source,
native-equivalence, preflight and launch gates that remain.
