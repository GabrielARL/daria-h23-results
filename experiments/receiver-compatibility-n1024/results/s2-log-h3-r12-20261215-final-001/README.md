# H3 DARIA s2-log: N=1024, code rate 1/2

All 9,024 planned cases are complete. The tables include every executed case,
including unsuccessful decodes. There are 192 complete cells of 47 frames and
48 bit-error-rate aggregates of 188 frames. No completed case was rerun to
produce this export.

`frames.csv` contains the individual results. `cells.csv` groups them by pilot
fraction, capture and SNR; `ber_vs_snr.csv` combines the four captures at each
pilot fraction and SNR. Each rate is the total erroneous payload bits divided
by the total payload bits, not an average of frame rates.

The results preserve three intervals: the published 6,000-case Windows prefix,
2,272 further cases, and the final 752 cases. The first 8,272 cases use the
historical input records. The final 752 use newly registered payload,
transmitted, replayed, noise and received arrays, frozen before receiver
execution. These are not recovered historical input records. The tables retain
this distinction, including the number of newly registered cases in each
aggregate.

The audit verified all 9,024 receipt/marker pairs and the five physical-array
hashes. It freshly hashed the 3,024 locally retained states; the original
publisher's audit supplies the 6,000 prefix-state hashes. The compatibility
record verifies 46 scientific-kernel hashes across the intervals, while
preserving their distinct source commits and execution records.

Raw arrays and serialized numerical states remain outside Git. Their hashes,
source records, native validation evidence, failed-startup records and completed
resume audit are retained in this package. See `snapshot.json`,
`validation.json`, `scientific-kernel-compatibility.json` and `SHA256.json`.

The next runnable assignment is IRIS-BP H3 cases 8,273–9,024. It will process
the registered payload and waveform arrays used for DARIA's final 752 cases,
after its own native-equivalence and resource checks. The existing 8,272 IRIS
results are preserved. N=2048 H1 remains subsequent work for this machine.
