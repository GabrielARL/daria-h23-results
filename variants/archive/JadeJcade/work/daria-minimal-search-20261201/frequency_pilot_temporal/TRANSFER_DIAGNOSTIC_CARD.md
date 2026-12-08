# DARIA-FRONTEND-NOISE-TRANSFER-DIAGNOSTIC-001

Registered 2026-12-01 after the preceding diagnostic was closed (attempt-ledger
SHA-256 192f6c46432215426c1c423b4cd1e167253914790607e9ad45def65d4cc2eb24).
This is an offline causal diagnostic, not a receiver candidate or campaign.

## Evidence and classification

The closed all-inactive-bin mean assumed that each unnormalized FFT bin has
noise variance N times the variance injected before the frontend. Its measured
ratio to that reference was 0.4196549499191603, failing [0.5,2]. Three of the
four inactive bins are at or adjacent to Nyquist. The authenticated frontend
uses a normalized 32-tap Lanczos fractional resampler, which is not unitary.
Its parameters are estimated from the received packet and are retained in
lfm_trace.bin; the subsequent CP removal and FFT are also known.

A read-only exploratory calculation, performed before this card, predicts
pooled normalized noise gain approximately 0.5149095 for this frame (individual
bin means approximately 1.000079, 0.353042, 0.352604, 0.353912). Thus the gain
calculation and this frame's exact-noise value are already known. This is a
confirmation and implementation-validation diagnostic, not a blind prediction
or independent performance measurement. Preserve the exploratory calculation
separately. No coefficient is fitted to its measured calibration ratio.

The only proposed operation is replacement of the incorrect deterministic
gain denominator. The same 20 bins, energy numerator and pooling are retained.
This is distinct from changing windows, trimming, using a different statistic,
or multiplying by a factor selected to match this case. The prior estimator
and the strict CSC-storage gate remain closed and are not rerun or redefined.

## Pinned evidence

- Previous diagnostic driver: 207479301f8216d978115cbcb1d693311e04a6b33a1d9304c38b6852ff2c33d4.
- Previous precomparison: e623e1e6784e7113cf8eb8baa08ba0c2490fe8c0137980e613747ac80f437aa5.
- Previous completion: e05b9c8930c6221b3fa42a3998eeff7a7f6ca992a89a56fa3d79c1f8b5f44dbc.
- Candidate7 screen receipt: a4c0cb0019d87f090df07f2d0b2239dbcce4cdce89b1e139f5a87ff7a298ee55.
- Case lfm_trace.bin: fde39d6e6628acbba8a7f1a5dd90bf383399fc05fb21796b60af3f1464040200.
- Case receiver trace: 06bfa3f10336322691b583591788dba6a7dde8aa2adbe0052d195f3267630491.
- Reconstructed problem cache: b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c.
- Frozen frontend.jl: 8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49.
- Frozen tracking.jl: 40423742c02400d924d77e0a3adde41e3899bfa362ed486a155028b3cb751a01.
- Frozen joint_cz_projected_gradient.jl: 8349fec77101292ef19d88f085358672bab8002bf9a3ca2f022a7f79875578ab.
- Complete frozen scaffold lock: 74d71d8996ad1cd9188d0f545b847c57ca24b97ce145148ef9827ae3043e1c1e.

Reauthenticate the same p025/s12/Red1/H1/frame42 identities and the historical
prior source through the preceding driver's pinned authentication utilities.
Its guarded main must not be called. Include no receiver solve or bit helper.
The immutable execution copies of all new code and this card must be hashed.

## One fixed calculation

Let r_(s,k) be the complex row mapping the original modem-rate received vector
to full_fft_s[k], conditional on the recorded receiver-estimated parameters.
Construct it directly from the exact normalized Lanczos weights, their
zero-boundary rule, frontend phase rotation, CP removal, unnormalized FFT,
and selected residual-CFO rotation. Include every 1-based inactive bin
[1,512,513,514] for each of the five symbols. N=1024, CP=512, fs=9600;
geometry and extraction offsets must also be checked against frozen sources.

    g_(s,k) = sum_j |r_(s,k)[j]|^2,
    G = sum_(s,k inactive) g_(s,k),
    noise_input_estimate = sum_(s,k inactive) |full_fft_s[k]|^2 / G,
    pilot_noise_s = N * noise_input_estimate / scales_s^2.

No clipping, fitted multiplier, gain floor, gain-dependent bin selection or
alternative estimator is allowed. Require all g and G finite and positive.
The last expression retains the historical input-noise-to-prior convention;
it is not a claim that noise after resampling is spectrally white. Compute
the unchanged historical derive_prior with anchor_weight=4 and this vector.
No channel, bit, replica, dual, or complete receiver update is allowed.

## Independent implementation checks

1. Compare interpolation coefficients with the frozen _sinc_sample operation
   at integer, fractional and input-boundary locations, including its weight
   normalization when input samples lie outside the array.
2. Compare all 20 analytic rows acting on fixed-seed complex test inputs with
   the frozen TwoLFM.correct followed by the exact recorded CP/FFT/CFO path;
   normalized maximum discrepancy must be <=1e-12. Use four independent input
   vectors, with no parameter re-estimation on these synthetic vectors.
3. In the integer-timing, unit-scale, zero-CFO interior limit, every row gain
   must equal N within 1e-12 relative error; the estimator reduces algebraically
   to the preceding mean divided by N.
4. Fixed-seed (0x5a17c0de), unit-variance complex-Gaussian Monte Carlo with 1024
   independent replications must agree with G within five standard errors.
   Account for correlated rows: if H has the 20 rows and Q=H*H', the standard
   error of the pooled-energy sample mean is sqrt(sum(abs2,Q)/1024), not an
   assumption of 20 independent bin energies. Batching is permitted.

These validate the deterministic conditional transform. Because frontend and
CFO parameters were selected using the received packet, they do not establish
unconditional unbiasedness. Signal leakage and ICI can still bias the estimate.

## Publication boundary, gate and stop

Atomically publish and hash a read-only precomparison plus completion BEFORE
accessing exact noise or truth fields in this execution. Record the explicit
field allowlist, parameter values, all row gains, G, numerator, estimate,
pilot-noise vector, prior records and all implementation checks. The existing
cache is truth-bearing, so this is a field-access boundary, not process secrecy
or a claim that its reference value has never previously been seen.

Only after that publication, compare the estimate with the authenticated exact
injected noise as offline calibration. The unchanged necessary gate is
R_corrected in [0.5,2.0] and !all(estimated_prior.records.floor_active).
Every per-symbol estimated/exact pilot-noise ratio must equal R_corrected
within rounding tolerance. No adjustment follows failure. Passing establishes
neither parity recovery nor performance; any receiver candidate needs a fresh
card and the unchanged two-repeat anchor, five-case screen and full gates.

Use one Julia/BLAS/FFTW/OMP thread and the exclusive Route-3 lock. Freeze inputs
before running, authenticate them again afterward, and preserve invalid runs
separately from scientific rejections. No paper/plot changes or campaign are
authorized by this diagnostic.
