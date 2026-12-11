# Native Windows DARIA: complete v6 campaign

**27,072 / 27,072 cases complete**, finished 11 December 2026 at **07:56:59 Singapore time**.
All three hydrophones passed final integrity checks, with zero missing, invalid or numerically ineligible cases.
The full grid covers N=2048, LDPC rate 1/4, Red1-4, H1-3, nominal 2.5%/5%/15% pilots,
SNR 0:2:30 dB and 47 frames per condition.

| Hydrophone | Scored cases | Payload bit errors / scored bits | Aggregate BER | Results |
| --- | ---: | ---: | ---: | --- |
| H1 | 9,024 / 9,024 | 818,257 / 19,203,072 | 0.042610734 | [Final data](results/h1/final/) |
| H2 | 9,024 / 9,024 | 653,208 / 19,203,072 | 0.034015807 | [Final data](results/h2/final/) |
| H3 | 9,024 / 9,024 | 548,383 / 19,203,072 | 0.028557045 | [Final data](results/h3/final/) |

The BER above pools the complete registered grid for each hydrophone. The final directories contain
BER-vs-SNR curves, per-cell and per-frame tables, original aggregate completion receipts, campaign
manifests, publication checksums, and compressed exact input/result/completion text for every case.
All eight original binary/text artifact hashes per case were rechecked before this publication.
Numerical eligibility does not mean error-free recovery; CRC/parity acceptance remains a separate field.

The launcher ran for 16.52 hours, including compilation, reconstruction, decoding, I/O and verification.
It retained the 188 verified v6 smoke cases byte for byte and computed 26,884 additional cases.
The earlier v5 attempt retains its own 2,256-case snapshot. These attempts are not pooled or relabeled.
The superseded v6 smoke-only export remains in Git history; its validation evidence and import provenance remain here.

This is the **normalized-error Windows v6 attempt**, not the updated paper-DARIA S2 implementation
requested in `paper_v6/S2_RUN_REQUEST.md`. The repository's active-attempt pointer is unchanged.

The [source manifest](manifest.json) maps canonical files to their runtime/workspace locations.
[Current completion](status.json), [fresh final verification](validation/final-verification.json), and
[smoke import provenance](provenance/imported-smoke.json) retain the source and result identities.

The [prelaunch validation](validation/FAST-FRONTEND-VALIDATION.json) measured 3.01x faster reconstruction
with 93.26% fewer allocated bytes, using QR/LAPACK work buffers, independent threaded frequency searches,
parallel replay rows, bounded Int16 indices and cached replay data across SNR levels. This is a
reconstruction measurement, not a measured whole-campaign speedup. Signal arithmetic remains ComplexF64/Float64.
The original [optimization notes](validation/OPTIMIZATION-V6.txt) describe the paused prelaunch state at the time they were written.

Validation included 120 exact reconstruction comparisons, 14 QR edge cases, and 188/188 smoke cases
with 752 exact decoded-output comparisons against v5. All eight compute threads were observed doing work
during the full campaign; compilation, GC and I/O cause utilization to vary.

Restore `runtime_files` under the existing offline bundle and `workspace_files` under its parent workspace.
`DARIA-FAST.cmd status` displays local progress. The source/results repository excludes the raw recordings,
Julia/Python executables, package depot and receiver-state binaries. Computation requires no network.
