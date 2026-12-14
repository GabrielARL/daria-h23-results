Canonical input delivery for Acer **IRIS-R12-H3-002**, N=1024, code rate 1/2,
H3, global cases **6001–8272 (2,272 cases)**. This is input data, not receiver
results. The completed cases 1–6000 and their original bundle are unchanged.

The archive contains lossless payload, transmitted, noiseless replayed,
added-noise and received arrays. All five fields are checked against the
existing independently archived expectations. The immutable request SHA-256 is
`cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f`.
Original Red recording files and receiver-specific corrected waveforms are not
included. No production receiver was solved to produce these inputs.

1. Verify the archive against `SHA256SUMS.txt` and extract it.
2. Follow `HANDOFF.md` to run the complete offline Python verifier.
3. Use `tail-input-registration.json` for exact request, completion,
   provenance, archive, source and reference pins.

Source `4605e5f` accepts only the old 6,000-case input bundle. Acer must register
and test a separate tail loader/reference binding; copying another directory
alone is insufficient. Preserve the receiver algorithms, legacy likelihood,
native stopping and maximum four BP calls of eight iterations. After native
tests and a two-case raw/BP equivalence and lossless-state preflight, launch
only 6001–8272 in a separate output, initially with one worker/thread and a
10 GiB disk reserve plus measured output margin. Reuse the preflight cases.

Cases **8273–9024 (752 cases)** remain pending by explicit user instruction:
no independent archived reference records are known. Their audit is attached;
no replacement expectations were fabricated, no arrays were exported for
them, and no receiver job for that range is claimed.

Input verification does not claim that Acer's receiver preflight or tail
execution has already run.
