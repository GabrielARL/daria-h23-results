# Receiver-observable trailing-zero noise estimator audit

Date: 2026-12-01

## Verdict

**Ruled out at the current receiver boundary.** Samples 7681:9600 in the
waveform supplied to DARIA are not received trailing-zero observations. They
are zeros allocated by the two-LFM correction routine after the raw received
packet has already been sampled. Their power is identically zero by
construction, so neither the full tail nor a cyclic-prefix-excluded subwindow
can estimate noise. No receiver or diagnostic implementation is justified.

## Exact N=1024 geometry

All three registered N=1024 pilot configurations use `fs=9600`, `nc=1024`,
`np=512`, five OFDM symbols, a one-second frame, `sync=false`, and 480-sample
front/rear LFM chirps with 480-sample guards. The frame modulator first creates
a 9600-sample zero vector and writes five `1024+512` OFDM blocks into samples
1:7680. Therefore samples 7681:9600 are zero in this intermediate modem
waveform (`common.jl`, lines 692--700 and 751--775; source SHA-256
`a0de5b17af781f6f46102c93c15d07201baf355cd9666930d29b14af1b33df75`).

Those 1920 zeros are not sent. `TwoLFM.wrap` first verifies that they are zero,
then constructs a different 9600-sample physical packet:

```text
1:480       front chirp
481:960     front guard
961:8640    five OFDM blocks
8641:9120   rear guard
9121:9600   rear chirp
```

Only modem samples 1:7680 are copied into the packet's OFDM region. The
intermediate samples 7681:9600 are discarded (`frontend.jl`, lines 16--46;
SHA-256
`8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49`).

The wrapped packet is rate-converted from 9.6 to 19.2 kHz, passed through the
768-tap measured replay, converted back, and has complex AWGN added before
two-LFM acquisition (`red_replay_support.jl`, lines 283--297; `replay.jl`,
lines 282--408; fast-full `run_worker.jl`, lines 212--283). Thus the raw
received buffer does contain received chirp, guard, OFDM and channel-tail
samples.

However, `TwoLFM.correct` allocates a new 9600-sample zero vector and writes
only 7680 sinc-sampled, frequency-corrected OFDM samples into indices 1:7680.
It never copies a guard or tail observation into 7681:9600 (`frontend.jl`,
lines 105--112). The fast-full reconstruction passes precisely this
`acquired.waveform` to the candidate, and the adapter materializes its five
OFDM observations from that vector (`run_worker.jl`, lines 238--283;
`receiver_adapter.jl`, lines 178--204). Therefore the candidate-visible tail
is synthetic padding.

## Why cyclic-prefix exclusion does not repair it

Discarding the first 512 candidate-tail samples and averaging the remainder
would average 1408 synthetic zeros. It cannot remove channel leakage because
no received channel output was copied into that region in the first place.
Any positive estimate would have to come from a fallback, metadata, or another
observation source and would no longer be the proposed estimator.

At the raw prefrontend boundary, each actual guard is only 480 modem samples,
shorter than the proposed 512-sample exclusion. The measured replay has 768
capture-rate taps, nominally 384 modem-sample periods, before also accounting
for both rate conversions, delay time-warping and sinc correction. A smaller
raw-guard window might exist, but it is not presently proved signal-free and
is not exposed to the candidate. It is a separate front-end measurement
problem, not a correction to this tail proposal.

## Anti-circularity and duplicate boundary

- The ruled-out candidate-tail statistic is not the earlier rejected
  pilot-variance proxy: it names a different observation source. But that
  distinction gives it no validity when its source is synthetic zero padding.
- Falling back to pilot prediction errors would reopen the rejected
  pilot-noise-proxy family. Feeding the recorded injected `noise_power` would
  restore an oracle parameter and remains inadmissible.
- A future raw-guard estimator would be receiver-observable in principle, but
  it materially extends the frozen two-LFM front end and the information
  passed into the Route-3 objective. It must not be presented as a small
  in-module normalization. Route state could remain `C,b,z,u`, but the
  front-end/objective boundary would need a new causal card.
- Exact replay noise could only evaluate a completely frozen estimator after
  durable output. It must not select the guard, leakage exclusion, scale,
  clipping rule or temporal-precision coefficient.

Before any raw-guard successor could be considered, a separate truth-blind
front-end diagnostic would have to establish a fixed nonempty support after
the LFM chirps, 768-tap convolution, rate-conversion filters and time warp;
derive the variance-domain conversion used by the historical temporal prior;
and show that the statistic is not merely signal-tail energy. None of those
conditions is currently established. The proposal is therefore parked with
no code, candidate ID, parameter sweep or receiver run.

## Source identities

- `frontend.jl`:
  `8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49`
- `red_replay_support.jl`:
  `a3f73b944f68edc46eab0dfdb8226c7c59319cd0d7e28ac0cc3b2459b6f08905`
- `replay.jl`:
  `bc5e3fc597031c02897f9eba5a7be981b98042d12a778638d8fef77e73747690`
- fast-full `run_worker.jl`:
  `5e631e5a58001c40673da3453eb5055764775e9ab43f6a1a3c384fde83c6e80c`
- frozen candidate adapter:
  `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`
