# H3 input diagnostics: Acer exports and population hash audit

N=1024, rate 1/4, hydrophone 3, fixed 50-update S2-log. This is an additive
diagnostic publication; no production receiver was rerun, rescored or retuned.
The completed execution checkout remains at `4306aedf00411711f4ca651c4e34071bb1176308`.

## Findings

All 9,024 receipt/marker/run bindings were checked: 6,000 Acer prefix cases
and 3,024 ThinkPad tail cases, with no missing or overlapping IDs. Each
receipt matches its own host's reference. This check does not deserialize
the entire population again; the prior Acer state audit remains separate.

All 9,024 rows of the corrected Acer reference and published ThinkPad
reference were compared. Payload hashes, capture hashes, seeds, snapshots,
geometry identifiers and other non-waveform fields match. Transmitted,
replayed, received and corrected hashes differ in **9,024/9,024** rows;
noise hashes differ in **918/9,024**. The first recorded cross-host
difference is the transmitted waveform. The Acer reference's unexecuted
tail is a reference comparison, not an additional production result.

`external_thinkpad_waveform_identity_verified` and
`scientific_union_authenticated` remain **false**. These hashes cannot
establish whether differences are harmless roundoff or substantive input
changes. No approximate-equivalence criterion has been accepted, and the
two hosts' results must remain separately identified.

## Byte-preserving exports

`h3-input-arrays.zip` contains 20 Acer cases, each with transmitted,
replayed, noise, received and corrected arrays, plus saved initial `b0`
and `C0`: **140 arrays**. Cases include:

- `p05-snr00-red4-h3-f20` (original run).
- `p05-snr00-red4-h3-f21` and all other frame-21 SNRs 2:2:30 (repair run).
- `p025-snr00-red1-h3-f01`, `p05-snr00-red2-h3-f01`, and
  `p05-snr00-red4-h3-f01` (additional original-run controls).

The five waveform arrays were reconstructed through the frozen function
with only an additional return field exposing its local arrays. Every
original identity gate remains active. Each exported byte stream hashes
exactly to the original executed receipt. Initial `b0/C0` were taken
directly from the saved serialized state after verifying its SHA-256;
fresh initialization was also required to be exactly equal. The original
reconstruction was invoked independently before the exposed version, and
the full decoder-input digest also matches the saved state and receipt.

Per-case metadata records dtype, endianness, dimensions, column-major
storage, complex layout, sampling/carrier rates, settings, pilot counts,
graph, seeds, source/run/receipt/marker/state bindings and every array hash.
Runtime evidence includes Julia 1.12.6, FFTW 3.3.11, package versions,
CPU target, one numerical thread per process and loaded library digests.
`ComplexF64` files contain interleaved real and imaginary Float64 values;
`Float64` files contain real values. No text rounding or conversion to a
smaller dtype was used.

A second fresh Julia process exported frames 20 and 21 at SNR 0 again.
All **14 repeated arrays are byte-identical**, with maximum absolute
difference and relative L2 difference both zero. This establishes local
repeatability for those cases only, not Acer–ThinkPad equivalence.

## The 16 repaired rows

The original and corrected reference bytes, repair registration, original
failure and builder are retained in `h3-reference-evidence.zip`.
Exactly 16 rows changed: p05 / Red 4 / frame 21 / SNR 0:2:30. The first
changed recorded field is `replayed_sha256`; transmitted and payload
hashes, recording, seeds and snapshot did not change. Noise, received and
corrected hashes then change downstream. None of the 5,284 already
completed original cases was affected.

This local repair discrepancy is distinct from the cross-host discrepancy,
which already starts at transmission. The local repair's root cause remains
**unresolved**: original pre-repair waveform arrays were not retained, so
their hashes cannot yield numerical error magnitudes or distinguish capture
replay arithmetic from resampling differences. The registered corrected
inputs are reproduced here without rewriting either reference or any run.

## Verify and compare offline

Download this directory, retaining both ZIP files and all sidecars. Python
3.11+ is sufficient; no third-party Python packages or internet are needed.

```text
python verify_h3_diagnostics.py --extract restored-diagnostics
python compare_h3_arrays.py restored-diagnostics/acer
python compare_h3_arrays.py restored-diagnostics/acer restored-diagnostics/acer-repeat --cases p05-snr00-red4-h3-f20 p05-snr00-red4-h3-f21 --output local-repeat.json
python test_h3_array_comparator.py
```

The verifier checks the ZIPs, every member and all manifest-listed sidecars.
The comparator independently checks shapes, dtypes, finite values, array
digests, runtime and receipt/marker bindings. It reports exact byte and
numeric equality, maximum absolute difference, relative L2 norm against
the right-hand reference, first differing numeric element and first
differing waveform stage. A nonzero difference never becomes an accepted
equivalence automatically. The test suite covers known complex error norms,
zero reference norms, endian conversion, corrupted bytes, invalid shapes
and path traversal.

To reproduce exports using the prior restored execution bundle, place
`export_h3_diagnostics.jl` and `run_h3_diagnostics.ps1` in its `work/` folder
and run the PowerShell wrapper. It uses only the bundled offline Julia
environment. The output location must be fresh; existing case artifacts
are deliberately not overwritten. The frozen execution bundle is at:
[H3 rate-1/4 execution release](https://github.com/GabrielARL/daria-h23-results/releases/tag/h3-r025-execution-6000-20261212).

## Remaining ThinkPad comparison

At source commit `dd71a8b177950b57f9d435515a5985f089423de1`, the published
H3 validation identifies raw arrays as missing. The checked release
inventory contains only the Acer execution bundle. Matching ThinkPad raw
arrays were unavailable here, so cross-host maximum absolute and relative
errors are **not measured**, rather than zero. `cross-host-comparison.json`
records this blocked status explicitly.

The next host should export the same seven arrays and metadata schema,
bound to its own receipts and states, especially the two named cases, then
run `compare_h3_arrays.py` with Acer on the left and ThinkPad on the right.
If it exports a subset, select those IDs explicitly with `--cases`.
Any numerical-equivalence criterion requires explicit agreement before
acceptance. Representative comparisons diagnose the cause only; a complete
population reconciliation is still required before treating the H3 union
as sample-matched or comparing it as such against canonical alternatives.

`population-hash-comparison.csv` and `population-receipt-bindings.csv`
provide the complete per-case reconciliation record. `evidence-provenance.json`
pins the original source commit and exact reference/archive bytes.
H2 and rate-1/2 work are outside this publication.
