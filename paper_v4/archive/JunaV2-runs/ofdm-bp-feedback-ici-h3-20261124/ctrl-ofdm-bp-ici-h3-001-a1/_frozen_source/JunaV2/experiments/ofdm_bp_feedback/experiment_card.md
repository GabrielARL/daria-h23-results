# CTRL-OFDM-BP-CE-001-R2 experiment card

Status: R2 protocol frozen before any receiver outcome was decoded. The first pre-decoding attempt stopped at the historical byte-hash gate and is preserved at `/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-20261123/anchor-red1-h2-p05-s16`.

## Pre-outcome portability amendment

The stopped attempt compared 282 historical hashes and found 192 byte differences. The payload hashes matched on all 47 frames. The transmitted, replayed, received, and corrected waveforms differed on every frame. The scaled-noise waveform differed on frames 7, 8, 41, and 42. The historical run used Julia 1.12.6 on Windows `x86_64-w64-mingw32`, while R2 uses Julia 1.12.6 on Linux. Running the historical commit `d48370c` on Linux reproduced R2's frame-1 transmitted hash exactly. The LDPC matrices and permutations, pilot layout, payload seeds and hashes, snapshot starts, Red-1 input, replay equations, and normalized two-LFM source also match. The mismatch is therefore treated as cross-platform floating-point byte drift, not as evidence that the experiment inputs changed.

R2 keeps the same mechanism, parameters, 47 frames, seeds, path, and nominal 16 dB sample SNR. Each finite random noise draw is scaled to the target noise power without normalizing its realized power. The realized sample SNR ranges from 15.81670548283107 to 16.13174169565234 dB, with mean 16.000498414094206 dB. R2 reruns all three arms from one shared Linux sample context. Exact hashes must agree between the fresh arms. Historical waveform hashes and historical Standard outcomes remain archived diagnostics, but neither selects nor rejects the fresh paired comparison. This amendment was made before Standard BP8, Standard BP32, or feedback BER was decoded.

## Mechanism

- **Attempt ID:** `CTRL-OFDM-BP-CE-001-R2`
- **Route:** causal control extension, not a new receiver family.
- **Mechanism fingerprint:** Standard OFDM first sums the segment FFTs, obtains the pilot-only one-tap response \(H_0\), forms channel log-likelihood ratios, and runs cold-start normalized min-sum. A later round subtracts the applied channel information from the decoder's a-posteriori information. It damps and clips the resulting extrinsic information, converts it to soft QPSK means, and uses those means to fit a target-excluded smooth correction to \(H_0\). The updated one-tap response produces new channel information for another cold-start decoder call. There are at most three feedback updates after round 0.
- **Closest retained attempts:** retired JUNA-Lite at commit `17557c45430e`; Partial-FFT decoded-tone feedback at commit `425c7f850cbe`; JADE receiver-6 belief-propagation feedback; and the Standard arm of `R3-CAJODE-OFDM-FEC-S18-002`.
- **Duplicate-audit result:** JUNA-Lite starts from Partial-FFT and refits its combiner. The decoded-tone control also changes the Partial-FFT combiner, while JADE fits a banded ICI response and relaxed coded bits. This attempt starts from the summed-FFT Standard receiver and can revise only its one-tap response. The distinction is narrow but causal, so the attempt is allowed only as this control.
- **Mechanism dimensions:** the fitted state is one complex coefficient per carrier; decoder extrinsic information supplies temporary soft QPSK sources; and the local objective is a reliability-weighted response residual plus a zero-correction anchor. The update operator is a target-excluded closed-form local fit followed by channel damping. Normalized min-sum is cold-started after each fit, so Tanner-graph messages are not persistent.
- **Complete causal difference from Standard BP8:** decoder extrinsic information may revise Standard's one-tap channel response. The loop also permits three additional cold decoder calls and selects the earliest strict output. The waveform, acquisition, pilot geometry, code, fixed-bit clamps, decoder rule, and payload decision rule remain unchanged. This control has no Partial-FFT combiner, banded ICI matrix, joint bit/channel objective, or persistent Tanner-graph messages.
- **Blocking observation addressed:** existing results do not isolate this complete Standard-OFDM feedback loop from Partial-FFT combining, banded ICI modelling, or joint optimization. Standard BP32 controls for the larger decoder-iteration budget, but it does not control for cold restarts or strict round selection.
- **Predicted diagnostic change:** at 5 percent pilots near the Standard waterfall, at least one feedback update changes the target-excluded response and channel information. A useful change should reduce payload errors or increase exact-frame recovery. The transmitted payload cannot select a round.

## Frozen protocol

- **Protocol fingerprint:** Red 1, hydrophone 2, \(N=1024\), rate \(1/4\), 5 percent coded-bit pilots, 2,024 payload bits, all 47 frozen frame positions, and a nominal 16 dB sample SNR. All arms receive the same payload, transmitted waveform, replay, scaled added-noise waveform, received waveform, and corrected samples for each frame.
- **SNR definition:** The nominal sample SNR divides the mean sample power of the noiseless replay by the target mean sample power of the added complex AWGN. The finite random draw is not power-normalized. Across the 47 frames, the realized sample SNR ranges from 15.81670548283107 to 16.13174169565234 dB, with mean 16.000498414094206 dB. It is not \(E_b/N_0\).
- **Frozen identities:** base source commit `623428a3a9e0437c7e3db04f1ab3a27f34660aaf`; implementation SHA-256 `6f19ff9b810bb80e587c3e0b67dce9e303bbcf1cafa2aa9fe36a3439fa42efb4`; configuration SHA-256 `d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba`; historical-frame SHA-256 `c8e8918a7859d028963949937725094eca13d1def7b81e1d9765e57610d93337`; and Red-1 SHA-256 `09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45`. The run manifest must also archive the exact harness, include, and test-source hashes.
- **Code and seeds:** the frame code has \(k=2550\), \(n=10200\), message-column degree 14, method `frame_sparse`, and graph seed 169616412. The recorded no-four-cycle request is not enforced by this builder. Frame \(f\) uses payload seed \(100004+f\) and noise seed \(10102004+f\).
- **Timing and acquisition:** the receiver uses the recorded known-frame-start convention and the LF-normalized two-LFM source from commit `d48370c`. Its SHA-256 is `d0a6ab51affe5c35731eeffc2a32dab46436f36597d94c9c1ab0f60d6d15d522`; the archived Windows file uses CRLF bytes, but the executable lines are unchanged.
- **Arms:** Standard OFDM+FEC with at most 8 normalized-min-sum iterations; Standard OFDM+FEC with at most 32 iterations; and `CTRL-OFDM-BP-CE-001-R2` with at most four cold decoder calls of at most 8 iterations each.
- **Feedback schedule:** round 0 is exact Standard BP8. The loop permits three feedback updates. Both extrinsic and channel damping are 0.5, the active-tone smoothing radius is 16, the zero-correction anchor weight is 1, and the data-information caps are 0.25, 0.5, and 1.0. Extrinsic information is clipped to magnitude 20. These values cannot change after the measured data are inspected.
- **Likelihood scale:** for this legacy Standard configuration, each OFDM symbol freezes \(\beta_s=\max(\operatorname{MSE}_{\mathrm{pilot},s},0.02)\) from round 0. Later rounds revise the one-tap response but keep this scale fixed.
- **Measured anchor:** all 47 Red-1/hydrophone-2 frames at a nominal 16 dB sample SNR. A smaller synthetic or replay preflight may check wiring, but it cannot qualify the mechanism.
- **Historical diagnostic:** the frozen Windows Standard result at this anchor contains 643 payload-bit errors in 95,128 bits and 28 exact frames. R2 reruns Standard on Linux and reports any per-frame difference. The historical rows are not a substituted comparison arm or a gate on the fresh paired result.
- **Iteration budget:** Standard BP8 has one call and at most 8 iterations; Standard BP32 has one call and at most 32 iterations; feedback has at most four calls and 32 total iterations. Actual calls and iterations are recorded per frame.
- **Runtime budget:** one local worker and one library thread. The 47-frame, one-SNR anchor is the only measured replay authorized before the benefit gate.

## Feedback equations

Let \(m\) be the Standard channel metric. At the decoder boundary, \(L_{\mathrm{ch}}=-m\), after the exact fixed-bit clamps. The decoder output obeys \(L_{\mathrm{post}}=-m_{\mathrm{post}}\), so the returned information is

\[
L_{\mathrm{ext}}=L_{\mathrm{post}}-L_{\mathrm{ch}}.
\]

The damped and clipped extrinsic information forms the soft QPSK mean

\[
\mu_k=\frac{\tanh(L_{I,k}/2)+j\tanh(L_{Q,k}/2)}{\sqrt{2}},
\qquad \nu_k=1-|\mu_k|^2.
\]

For target tone \(k\), the local fit excludes tone \(k\) itself. A source tone \(\ell\) contributes residual \(y_\ell-H_{0,\ell}\mu_\ell\), weighted by its smoothing kernel and by \((|H_{0,\ell}|^2\beta_s+|H_{\ell}|^2\nu_\ell)^{-1}\). This converts the legacy likelihood scale back to raw-carrier units. The predeclared cap limits total data information relative to local pilot information. A zero-correction anchor regularizes the fit, and channel damping combines the fitted response with the preceding response.

## Gates

The implementation gate requires all of the following:

1. Round 0 matches Standard BP8 exactly in pre-clamp channel metrics, decoder input after the fixed-bit clamps, decoder output, syndrome, payload decisions, and cyclic-redundancy-check result.
2. Applied-channel and a-posteriori sign conventions reproduce the decoder extrinsic information after the exact fixed-bit clamps.
3. A target never contributes its own soft decision to its channel update, and a zero data-information cap leaves the pilot-only response unchanged.
4. Every variance, response, and channel metric is finite; variance is positive.
5. The feedback arm makes at most four decoder calls and at most 32 normalized-min-sum iterations.
6. Round selection uses only received observations, parity checks, fixed known coordinates, and the cyclic redundancy check. It never uses transmitted payload bits.
7. With every data-information cap set to zero, every later response, channel metric, decoder output, and selected output equals round 0.

The paired-data gate requires equality of these six hashes between the fresh arms for every frame: payload, transmitted waveform, replayed waveform, scaled added-noise waveform, received waveform, and corrected samples. Portable identities must also agree with the historical run: payload hashes and seeds, LDPC matrices and permutations, pilot layout, snapshot starts, input-capture hash, replay equations, and normalized frontend source. Each replayed reference power must be within two binary64 units in the last place of its historical value. Historical floating-point waveform hashes and historical Standard error outcomes are recorded separately as cross-platform diagnostics. The gate also requires 47 decoded rows per arm and no acquisition or decoding error.

The comparison records payload errors, exact frames, decoder calls and iterations, syndrome weight, decoder validity, fixed-coordinate validity, cyclic-redundancy-check validity, and strict acceptance for every arm. These diagnostics separate a smaller error count from a parity-consistent accepted output.

## Selection and stop rule

The reported guarded output is the earliest feedback round that satisfies the parity checks, the fixed known coordinates, and the cyclic redundancy check. If no later round satisfies all three, the guarded output is exactly round 0. The terminal raw round is also retained for diagnosis. Neither output is chosen using payload truth.

Stop before accepting the measured anchor if round 0 differs from fresh Standard BP8, any within-run paired-input gate fails, or the feedback mechanism produces no nonzero target-excluded channel or channel-information change. Preserve the anchor as a terminal null result if it does not pass the benefit gate.

Only the guarded output can unlock the SNR extension. It must have strictly fewer total payload-bit errors than both Standard BP8 and Standard BP32. It must also have at least as many exact frames as each control, and at least one later round must pass strict acceptance. These integer conditions replace an informal claim of improvement.

If the anchor passes, retain its authenticated nominal 16 dB rows. Run only the other points of the frozen nominal 0:2:30 dB grid on the same 47 frame identities, then combine them without recomputing the anchor.
