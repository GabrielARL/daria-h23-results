# R2-PHYSICAL-POINT-NMS-2PASS-P15-001

Status before implementation: preregistered single-frame speed diagnostic.

This is an internal diagnostic ID, not a proposed reader-visible receiver
name.  It is a speed-biased Route-2 control derived from
`R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001`; it is not exact Gaussian sum-product,
Bethe/CCCP REBECCA, a new receiver route, or a BER-curve result.

## Blocker and target

The authenticated retained p15 result used 80 full-covariance Gaussian / exact
sum-product sweeps and measured:

- 1,004 payload bits;
- 4.087736025 s for the complete receiver call;
- 3.662312984 s in the joint solve;
- 4.071450224 s per 1,000 payload bits;
- 9 payload errors, syndrome weight 1, and invalid CRC.

The requested hard speed target is at most 0.1 s per 1,000 payload bits.  On
this frame the equivalent complete-call limit is 0.1004 s.  Payload BER is
allowed to worsen, but it must be measured and reported without suppression.

## Duplicate gate

Closest retained mechanisms are:

- Standard OFDM+FEC / `CTRL-OFDM-BP-ICI-001-A1`: one pilot-only channel
  estimate, one fixed likelihood vector, and a cold normalized-min-sum decode;
- IRIS-BP: centre-plus-two-adjacent-diagonal target-excluded feedback fits,
  retained decoder messages, and up to three continuations;
- `R2-PERSIST-NMS-001`: a deterministic banded response updated continuously
  by analytical channel-gradient steps inside an up-to-80-sweep persistent
  normalized-min-sum loop; and
- `R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001`: the same 12-variable physical basis,
  full covariance propagation, covariance-aware likelihoods, and 80 exact
  sum-product sweeps.

The frozen candidate is distinct only because it retains both the 12-complex
delay--Doppler physical fit and exactly one decoder-informed refit:

```
12-variable pilot/fixed-coordinate point MAP
-> 3 normalized-min-sum sweeps
-> one code-extrinsic 12-variable point-MAP refit
-> one point-channel likelihood refresh with retained messages
-> 3 normalized-min-sum sweeps
```

Removing the refit would collapse the experiment toward Standard OFDM+FEC.
Replacing the 12-variable fit with the existing three-diagonal feedback
operator would collapse it toward IRIS-BP.  Neither change is permitted inside
this attempt.

## Frozen mechanism

1. Use the same four delays `(0, 2.5, 7, 10)` samples and three Dopplers
   `(-0.5, 0, 0.5)` bins: 12 shared complex channel coefficients and prior
   `CN(0, 10 I)`.
2. Use only residual CFO zero.  This is an anchor-scoped speed condition: the
   retained eleven-candidate acquisition selected zero on this frame by pilot
   score.  It is not evidence for a general zero-CFO receiver.
3. First channel update: fixed/pilot coordinates have their exact bipolar
   means; all free coordinates have zero mean and unit second moment.  Compute
   one 12-variable natural-parameter/MAP update.
4. Propagate only the resulting channel mean.  The 12 by 12 covariance may be
   computed as factorization scratch but is not used in the channel
   likelihood.  No covariance-aware conditional likelihood is evaluated.
5. Form the three point responses per active observation and one conditional
   point-channel LLR vector.  Use uncertainty weight one for uncancelled QPSK
   neighbours and clip applied LLRs at 50.
6. Initialize one persistent Tanner-edge state.  Run exactly three normalized
   min-sum sweeps with alpha 0.8, damping 1, and ordinary factor counting.
7. Build code-extrinsic LLRs as posterior minus the current channel LLR.  Map
   them through `tanh(L/2)`; fixed coordinates remain exact.  Perform exactly
   one more 12-variable MAP update.
8. Recompute the point responses and point-channel LLRs once.  Rebase the
   existing Tanner-edge state with check-to-variable retention one; do not
   cold-restart the decoder.
9. Run exactly three further normalized-min-sum sweeps with the same settings.
   A certificate is measured after every sweep but does not shorten this
   six-sweep diagnostic.
10. No exact sum-product sweep, covariance-aware LLR, channel gradient, CCCP,
    D-root update, external decoder call, fallback word, or truth-dependent
    selection is permitted.

The causal speed hypothesis is that deleting covariance propagation and 78 of
80 channel/likelihood refreshes, replacing exact check products with the
two-minimum normalized-min-sum rule, and preparing static geometry will reduce
the complete-call time by at least 40.7 times.  Any BER change is a measured
cost, not a claimed benefit.

## Prepared geometry and dynamic-state boundary

An immutable/preallocated receiver plan may be constructed once outside the
per-frame timing boundary.  It may retain only configuration-dependent state:

- a private receiver configuration with the single zero-CFO choice;
- code graph and OFDM layouts;
- unscaled delay--Doppler atoms, carrier/bit mappings, and sample offsets; and
- reusable numeric workspaces.

Every timed call must recompute from its supplied waveform:

- partial/full FFT observations;
- pilot response, pilot score, normalization scales, and noise variances;
- normalized observations and the per-frame scaled atoms;
- both channel estimates, both likelihood vectors, all Tanner messages,
  posterior values, hard decisions, CRC, and certificate.

Waveform-derived FFTs, selected state, channel means, LLRs, messages, or hard
decisions may not survive between calls.  Plan construction time and bytes are
reported separately and are not represented as per-frame decode time.

## Authenticated anchor and protocol

The only authorized input is `p15-snr10-red1-h1-f36`:

- Red recording 1, hydrophone 1, frame 36, 10 dB;
- 15% pilot configuration, five OFDM symbols, 765 pilot carrier symbols;
- 1,004 payload bits, 10,200 coded coordinates, 1,530 fixed coordinates;
- 5,100 active observations, 7,650 checks, and 43,350 Tanner edges;
- corrected waveform SHA-256
  `4308b0010089797c3badfb0e880e3a9b675fa4d53edbd2440fa70f638389b1e8`;
- graph SHA-256
  `fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7`.

Protocol:

1. authenticate the frozen source and input closure;
2. construct the static plan once and record its time/allocation separately;
3. perform two unscored full calls using the exact same call specialization as
   the measured calls; require deterministic discrete output;
4. pin one Julia/BLAS/FFTW/OpenMP thread to logical CPU 2 and disclose active
   contention, including the continuing A2 worker on the other physical core;
5. run five complete target calls, resetting all dynamic state each time and
   placing `GC.gc(true)` outside each timing boundary;
6. fsync raw outcome, trace, payload, timing, and allocation receipts before
   opening payload truth; and
7. report each call and the five-call median.

The complete-call boundary starts with the prepared receiver entry on corrected
samples and includes observation FFTs, zero-CFO materialization, per-frame
pilot statistics and scaling, both physical-basis MAP updates, both likelihood
passes, all six normalized-min-sum sweeps, certificate evaluation, and payload
reconstruction.

## Gates and stopping rule

- Speed gate: median complete-call time <= 0.1004 s, equivalently median
  <= 0.1 s per 1,000 payload bits.
- Numerical gate: all output, channel, likelihood, and posterior values finite.
- Integrity gate: authenticated input unchanged; exactly two channel updates,
  two point-likelihood passes, one message initialization, one retained rebase,
  and six normalized-min-sum sweeps; no forbidden operation.
- Scientific outcome: always report payload errors/1,004, BER, syndrome, fixed
  coordinate validity, CRC, and certificate separately.  Zero errors are not
  required by this speed-biased request.

Stop after the first terminal five-call result.  Do not tune alpha, sweep
counts, LLR scale, channel prior, basis, or refit schedule on this anchor.
`campaign_launch_authorized=false` regardless of outcome.
