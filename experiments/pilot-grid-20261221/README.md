# Pilot-grid campaign request (2026-12-21)

Requested comparison:

- nominal pilot ratios: 7%, 10%, 12%, 18%, 20%, 22%;
- SNR: 10, 20 and 30 dB;
- N: 1024 and 2048;
- code rates: 1/2 and 1/4;
- receivers: DARIA and IRIS;
- hydrophones: H1 and H2;
- every Red capture (1–4) and all 47 frames.

The resulting full matrix is 54,144 receiver/frame solves before retries.
Pilot insertion is integer-valued. The generated configurations therefore use
the nearest common coded-bit fractions across N=1024 and N=2048. The exact
realized fraction and pilot-tone count for every nominal percentage are in
`configs/manifest.json`; no cost function or decoder objective is changed.

This directory contains geometry/configuration preparation only. A receiver
campaign must not launch until receiver-independent input bundles for all 24
configurations and both hydrophones pass the existing provenance and geometry
gates. Large per-case states must be streamed/removed between lanes because
the current C: volume has about 17 GB free, which is not enough for the full
multi-lane state population at once.
