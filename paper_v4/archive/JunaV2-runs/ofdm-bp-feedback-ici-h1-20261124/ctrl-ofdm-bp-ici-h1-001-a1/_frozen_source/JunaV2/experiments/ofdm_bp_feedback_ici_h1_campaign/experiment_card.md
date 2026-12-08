# IRIS-BP hydrophone-1 campaign

IRIS-BP is the approved project name for the ICI-aware Receiver with Iterative Soft-decision feedback and BP decoding. This campaign repeats its existing mechanism after the registered anchor failed its benefit gate.

- **attempt ID:** `CTRL-OFDM-BP-ICI-H1-001-A1`
- **mechanism fingerprint:** Round zero uses summed-FFT orthogonal frequency-division multiplexing, pilot-only one-tap equalization, and at most eight normalized min-sum iterations. We retain the decoder messages across at most three continuations and fit three diagonals of the frequency-domain channel matrix from decoder a-posteriori information. We then use extrinsic information for target-excluded soft interference cancellation. Three held-out carrier groups exclude each target carrier from its own channel fit.
- **protocol fingerprint:** We use Red recordings 1 to 4, hydrophone 1, the rate-one-quarter frame code, and 2.5, 5, and 15 percent pilots. Each curve includes all 47 frames and SNR from 0 to 30 dB in 2 dB steps. Standard OFDM with eight and 32 decoder iterations and IRIS-BP process the same corrected samples in each fresh context.
- **closest retained attempt:** `CTRL-OFDM-BP-ICI-001-A1`.
- **only causal difference:** None. The receiver mechanism and its limits are unchanged; the user explicitly reopened a descriptive repeat over the hydrophone-1 plotting matrix.
- **blocking observation addressed:** None. The retained anchor passed its integrity and round-zero gates but failed the benefit gate against the earlier one-tap decoder-feedback result.
- **predicted diagnostic change:** We make no gain prediction. The wider matrix measures whether the negative anchor result depends on recording or pilot fraction.
- **anchor case and matched baseline:** We import Red-2, hydrophone-1, 5-percent-pilot results at 16 and 30 dB only after their package hashes and all 94 context keys agree. The remaining 8,930 contexts execute Standard BP8, Standard BP32, and IRIS-BP together.
- **iteration and runtime budgets:** Standard BP8 uses at most eight decoder iterations, Standard BP32 uses at most 32, and IRIS-BP uses at most four decoder calls and 32 total iterations. We use one Julia process, one Julia thread, and one BLAS thread.
- **correctness, parity, and consistency gates:** We require exact round-zero agreement with Standard BP8 and equal sample hashes across the three arms. We also require fixed source and input hashes, complete receiver rows, valid decoder budgets, and independent curve and campaign validation.
- **stop rule after failure:** We preserve an interrupted curve and repeat only that curve from its beginning. We do not publish an aggregate until all 9,024 contexts and 27,072 receiver rows pass validation, and this descriptive result does not authorize a paper claim.

The campaign runs the 5-percent-pilot row first, followed by 15 and 2.5 percent. This order changes when results become available but does not change the registered matrix.
