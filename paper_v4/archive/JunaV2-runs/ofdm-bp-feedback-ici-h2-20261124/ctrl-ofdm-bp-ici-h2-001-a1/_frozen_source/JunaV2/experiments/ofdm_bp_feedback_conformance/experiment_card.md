# CTRL-OFDM-BP-CE-002 experiment card

## Aim

We test whether decoder feedback can improve Standard orthogonal frequency-division multiplexing with forward error correction when the receiver retains one channel coefficient per carrier. We repair the acquisition and feedback operations that prevented the earlier control from testing this question as specified.

We treat the changes below as one receiver implementation. Consequently, the experiment can measure the performance of the complete implementation, but it cannot attribute a measured change to one repair.

## Prior-attempt check

The closest attempt is `CTRL-OFDM-BP-CE-001-X12P5-001-R4`. It has the same Standard receiver, measured recordings, code, pilot fractions, signal-to-noise ratios, frame positions, and maximum decoder budget.

However, R4 uses one Red-1 acquisition implementation for every recording. It also uses decoder extrinsic information and starts the normalized min-sum decoder again after each channel update.

R4 retains the round-0 likelihood scale and disables data feedback where a local window has no pilot. It returns round 0 unless a later round passes every acceptance test.

The JUNA-Lite receiver is another related implementation. It starts from Partial-FFT observations and refits the Partial-FFT combiner, whereas this control starts from the summed fast Fourier transform and updates only a one-tap channel response.

The persistent-edge JADE attempt retains messages on Tanner-graph edges. It solves a different joint channel and decoding problem with a banded channel matrix, while this control retains the Standard one-tap channel model.

Receiver 6 is also a close attempt. It maps damped decoder extrinsic information to soft symbols, includes symbol uncertainty in its likelihoods, and ranks candidates by syndrome weight and received-data evidence.

However, Receiver 6 fits a banded joint-CZ response and starts belief propagation again after each fit. This control retains one coefficient per carrier and retains the decoder messages between channel updates.

We therefore classify `CTRL-OFDM-BP-CE-002` as a combined specification-conformance reopening, not a new receiver route or a new component mechanism. We retain every earlier source and result as historical evidence.

## Mechanism fingerprint

Round 0 sums the segment fast Fourier transforms, interpolates a pilot-only one-tap channel response, forms channel log-likelihood ratios (LLRs), and runs at most eight normalized min-sum message-passing iterations.

Each later round converts the decoder a posteriori LLRs to soft quadrature phase-shift keying symbols. Their conditional means contribute to the channel fit, while their conditional variances contribute to the residual variance.

For each target carrier, the channel update excludes that carrier from its own fit. The data contribution is limited relative to the combined pilot and round-0 anchor information, which permits bounded updates when a local window contains no pilot.

The receiver re-estimates the likelihood scale after every channel update from the received samples, the current one-tap response, the soft-symbol means, and the soft-symbol variances. It then injects the change in channel log-likelihood ratio into the retained variable-to-check messages and continues normalized min-sum without clearing the check-to-variable messages.

The receiver executes at most three feedback updates and at most 32 message-passing iterations in total. It returns the earliest round that passes parity, the fixed known coordinates, and the cyclic redundancy check; otherwise, it returns the earliest round with the minimum syndrome weight.

This control does not estimate off-diagonal intercarrier interference. It therefore tests decoder feedback within the Standard one-tap channel model, not the banded channel model used by DARIA.

## Protocol fingerprint

The anchor and campaign use the existing (N=1024), rate-(1/4), frame-wide low-density parity-check code with quadrature phase-shift keying. The maximum decoder budget is 32 normalized min-sum iterations for both the feedback receiver and the Standard 32-iteration control.

Red 1 uses the archived single-arrival two-linear-frequency-modulation acquisition implementation that reproduced its published Standard results. Red 2 through Red 4 use the shared-arrival implementation that prevents an arrival switch between the two synchronization signals from appearing as Doppler.

The complete campaign contains four recordings, three hydrophones, five pilot fractions, 16 signal-to-noise ratios from 0 dB to 30 dB, and 47 frame positions. Cases are paired by recording, hydrophone, pilot fraction, signal-to-noise ratio, and frame; all receiver arms process the payload bits and corrected samples recorded for that case.

The three arms are Standard with at most eight iterations, Standard with at most 32 iterations, and the repaired decoder-feedback receiver with four calls of at most eight iterations. The payload, waveform, replay, added noise, received samples, acquisition result, code, and pilot layout are fixed within each case.

## Active hypothesis

We use Red 2, hydrophone 1, and 5% pilots for the anchor. We expect the repaired decoder-feedback receiver to produce fewer pooled payload-bit errors than both Standard controls.

The 32-iteration control has the same maximum decoder budget as the feedback receiver. It is therefore part of the release threshold.

## Anchor and release gate

We first run all 47 frames for Red 2, hydrophone 1, and 5% pilots. The 30 dB cases test acquisition provenance, while the 16 dB and 30 dB cases test the feedback mechanism.

The anchor passes only if all of the following conditions hold:

1. The source, capture, configuration, payload, transmitted-waveform, replay, noise, received-sample, and corrected-sample hashes are complete and internally consistent.
2. The 30 dB corrected-sample hashes and Standard outcomes reproduce the authenticated shared-arrival reference for all 47 cases. The Standard arm must have 5,960 payload-bit errors and 16 exact payloads.
3. Round 0 equals the independent Standard eight-iteration arm in channel metrics, decoder output, syndrome weight, cyclic redundancy check, and payload bits.
4. A decoder continuation with unchanged channel metrics agrees exactly with one 32-iteration normalized min-sum run when neither path stops early.
5. No receiver output selection uses transmitted payload bits or measured bit errors.
6. Across both anchor signal-to-noise ratios, the feedback arm has no more payload-bit errors and no fewer exact payloads than either Standard control. It must strictly improve at least one of these four comparisons.

If conditions 1 through 5 fail, we stop and repair the implementation. If condition 6 fails, we record a valid negative result and do not launch the complete campaign.

## Complete campaign

After a passing anchor, `CTRL-OFDM-BP-CE-002-X12P5-001` runs the complete 12-path, five-pilot-fraction, 16-point, 47-frame matrix. We create a new result root and never overwrite or import a scientific row from R4.

We reuse the authenticated Red-1 Standard 8-iteration and Standard 32-iteration control rows after their source digests pass. We reacquire every Red-1 case for the feedback arm and require its six hashes and round-0 result to equal the imported control row.

We do not import any R4 decoder-feedback result. Red 2 through Red 4 are reacquired with the shared-arrival implementation, and all three receiver arms are evaluated from those corrected samples.

## Stop rules

We stop before the complete campaign if the anchor fails its release gate. During the complete campaign, a source-hash change, capture-hash change, pairing mismatch, round-0 mismatch, unrecorded acquisition failure, or validator error stops the queue at the current job boundary.

Poor bit-error-rate performance is a scientific result, not an execution failure. Once the complete campaign has passed the anchor gate, poor performance does not authorize parameter changes or a silent restart.
