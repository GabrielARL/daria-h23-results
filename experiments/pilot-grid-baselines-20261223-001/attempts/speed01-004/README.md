# Additional pilot ratios: completed points from a running campaign

This partial campaign export provides the completed 7%, 10% and 12% pilot results
for Standard OFDM and Partial FFT at N=1024, code rate 1/4 and SNR 10, 20 and
30 dB. Each receiver/SNR/pilot point contains all 564 scheduled frames:
three hydrophones, four Red recordings and 47 frames per recording. The two
receivers use the existing BP decoder with an eight-iteration limit; their
actual iteration counts remain in the receipts.

Only complete 564-frame points appear in
[pooled.csv](results/pooled/partial/pooled.csv). The export contains 5,076
distinct received-frame cases and 10,152 receiver rows, giving 18 completed
receiver/SNR/pilot points. The other pilot settings remain unfinished at this
publication boundary. Coverage counts describe their progress but do not
provide partial performance estimates.
Coverage refers to the recorded snapshot, not live campaign progress.

## What is counted

The reported correct payload bits per transmitted second are the sum of each
frame's payload length when its payload-error count is zero, divided by the
full transmitted duration of every evaluated frame. A frame with any payload
error contributes zero to the numerator and still contributes its full
duration to the denominator. The registered frame has 9,600 samples at
9,600 samples/s, so every complete pooled point has a 564-second denominator.
Receiver computation time is not the denominator.

The bit-error rate is the total payload-error count divided by the total
payload-bit count. The native CRC, parity and strict-acceptance diagnostics are
retained separately; they do not replace the zero-payload-error test used to
count correct payload bits.

## Inputs and execution identities

For each case, Standard OFDM and Partial FFT process the same corrected sample
vector. Their two receipts refer to one input receipt, which records the
payload, transmitted-waveform, channel-replay, noise, received-sample and
corrected-sample hashes. Case coordinates include the pilot setting, SNR,
hydrophone, recording and frame.

The published subset contains 1,233 cases from native-acquisition execution
003 and 3,843 from the SPEED-01 continuation 004. Original run hashes and
receipt bytes are preserved. The continuation's ten-case check required exact
corrected samples, full acquisition diagnostics, decoded words, LLRs and
receiver traces before it was adopted. The numerical source commits are
`c052bf93053dabe3c0f2665d7217a78059461298` and
`8a5c37ac8bdaf074098afed2b2981cd6ce61671f`, both retained in this repository's
history.

The physical arrays were reconstructed from the pinned pilot-grid source.
The historical S2 pilot-grid archive does not provide its original physical
array hashes. These new baseline records therefore do not establish
byte-identical received samples against that historical S2 archive.

## Compact verification

The result directory retains the original input and receiver receipts,
completion markers, registrations, import lineage, state hashes, and
SPEED-01 check evidence. `frames.csv` keeps one row per receiver and case;
`cells.csv` and `pooled.csv` aggregate only complete published groups.
`SHA256.json` seals the compact export.

The original Julia state files and Red recordings stay on the compute
machine and are not included in Git. Before export, the local validator
checks all four artifacts bound by each selected completion marker,
including the Julia state file. The public compact verifier checks the
published receipt bytes, their hash links and the recomputed aggregates; it
does not repeat numerical decoding or rehash the omitted Julia states.

```sh
python3.11 -B experiments/pilot-grid-baselines-20261223-001/export_completed.py \
  --verify experiments/pilot-grid-baselines-20261223-001/attempts/speed01-004/results/pooled/partial
```

The campaign continues locally for the other pilot settings. This export
does not mark the full 10,152-input campaign complete and does not change a
manuscript or plot.
