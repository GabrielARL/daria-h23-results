# H3 IRIS-BP: N=1024, code rate 1/2

All 9,024 planned cases are complete. The tables include every executed case,
including unsuccessful decodes: 192 complete cells of 47 frames and 48
bit-error-rate aggregates of 188 frames. No receiver was rerun for this export.

`frames.csv` contains the individual results. `cells.csv` groups them by pilot
fraction, capture and SNR; `ber_vs_snr.csv` combines the four captures at each
pilot fraction and SNR. BER is total erroneous payload bits divided by total
payload bits, not an average of frame BERs.

The first 8,272 cases retain their published historical-input results. The
final 752 use the prospectively registered physical arrays used for DARIA's
final 752 cases. These are not recovered historical input records. The tables
retain this distinction, including the prospective-input count in each
aggregate. All five physical-array hashes agree between the final IRIS and
DARIA cases.

The package contains 3,024 raw receipt/marker pairs: 2,272 already published
pairs and 752 local pairs. The first 6,000 results instead retain the original
publisher's audited metrics and checkpoint-hash inventory; their raw receipts
are not present here. Their CSV input-hash fields come from the pinned
historical reference, not a fresh inspection of those receipts.

The export freshly hashed all 752 local saved states. The original publisher's
audits supply the 8,272 earlier state checks. Native receiver parameters and
strict early stopping are unchanged. Captured scientific-kernel hashes match
across the intervals; distinct source commits and input-loader records remain
visible. No cross-platform state equality or speed ranking is claimed.

Waveforms and serialized numerical states remain outside Git. Their hashes,
native validation record, prior stopped attempt, numerical-lock repair and
successful completion evidence are retained. See `snapshot.json`,
`validation.json`, `scientific-kernel-compatibility.json` and `SHA256.json`.
Run `python3.11 -B verify_package.py` in this directory for the portable audit.
