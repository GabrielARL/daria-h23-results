# Acer IRIS H3: canonical inputs for cases 6001–8272

This is a separate input-only delivery for N=1024, code rate 1/2, H3. It covers
2,272 cases, beginning with `p05-snr30-red4-h3-f32` and ending with
`p15-snr30-red3-h3-f47`. It does not replace the completed 1–6000 execution or
its input bundle. Cases 8273–9024 are not included.

The request SHA-256 is
`cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f`.
All five array hashes were supplied in that existing independent request,
before this export. No receiver solve or BER measurement is part of delivery.

## Verify offline before use

Download the archive and `SHA256SUMS.txt` from the release. Compare the archive
digest before extracting it. The immutable release tag is
`h3-r05-canonical-tail-6001-8272-20261214-001`.

```powershell
Get-FileHash .\daria-h3-r05-canonical-tail-6001-8272-20261214-001.tar.gz -Algorithm SHA256
tar -xzf .\daria-h3-r05-canonical-tail-6001-8272-20261214-001.tar.gz
cd .\h3-r05-canonical-tail-6001-8272-20261214-001
py -3.11 helpers/verify_canonical_tail.py helpers/canonical-input-request.toml inputs --output input-validation.json
```

The verifier requires Python 3.11 or later and no external Python package.
It checks exact coverage, all five object hashes, per-case metadata, capture
and graph identities, dimensions, finite signal values, completion bindings,
and source/runtime provenance. Its last admission gate is the unchanged
original canonical-input verifier. Producer paths in provenance are labels;
the consumer does not open those paths.

`inputs/objects/<sha256>.bin` stores content-addressed lossless bytes. Payloads
are UInt8 values 0 or 1. Signals are little-endian ComplexF64, interleaved
Float64 real/imaginary components in column-major order. Each case records
the actual dimensions; replayed, noise, and received lengths agree within
that case and are not assumed identical across cases. No samples are padded,
rounded, truncated, or substituted.

The five fields are payload, transmitted, noiseless replayed, added noise,
and received. Receiver-specific corrected waveforms must be recomputed
locally; they are not canonical input fields. Original Red recording files
and receiver result states are not included.

## Registration and launch on Acer

Source `4605e5f283b317c1ab4cb9000f0466257a290995` admits only the original
6,000-case bundle. Copying this directory alone does not authorize its loader.
Use the delivery's request, completion, provenance and archive pins to register
a separate tail loader/reference configuration and test that scoped update.
Keep the original reference expectations unchanged. Preserve the receiver
algorithms, legacy likelihood, native strict stopping and maximum four BP
calls of eight iterations each.

After registration, authenticate the completed predecessor and released
locks. Stage the runner offline, pass native tests and a two-case full raw/BP
equivalence and lossless-state preflight, then run only 6001–8272 in a new
output, reusing the preflight cases. Start with one worker/thread and maintain
the 10 GiB disk reserve plus measured output margin. Retain every rejection
in the denominator and preserve failed executions without silent retry.

Input verification does not certify a receiver preflight or claim that any
tail receiver job has launched. The final 752 cases need a separate delivery
after their independent reference records have been recovered.
