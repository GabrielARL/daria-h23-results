# R2-PHYSICAL-POINT-NMS-2PASS-P15-001 terminal result

## Outcome

The registered speed target passed on the single authenticated
`p15-snr10-red1-h1-f36` anchor:

- median complete-call time: `0.061940988` s for 1,004 payload bits;
- median normalized time: `0.061694211155378494` s per 1,000 payload bits;
- registered limit: `0.1004` s/frame, or `0.1` s per 1,000 payload bits;
- five-call range: `0.059695274` to `0.065613504` s/frame;
- median solve time: `0.058236122131347656` s;
- measured-call allocation: 1,353,032 to 1,353,096 bytes and 247
  allocations per call, with zero measured GC or compilation time.

Relative to the retained exact physical-Gaussian/sum-product p15 result, the
complete receiver call is `65.994` times faster and its wall time is `98.485%`
lower.  The speed target has `38.306%` margin on the normalized-time scale.

## Accuracy cost and claim boundary

All five calls returned the same hard word.  It had:

- 17 errors among 1,004 payload bits, an observed one-frame error fraction of
  `0.01693227091633466`;
- syndrome weight 221;
- valid fixed coordinates;
- invalid CRC and invalid combined certificate.

The retained exact p15 result had 9/1,004 payload errors, syndrome weight 1,
and an invalid CRC.  The fast approximation therefore added eight payload
errors, increased the observed error fraction by `0.007968127490039839`
(0.797 percentage points), and moved farther from a parity-valid word.

This result establishes the requested speed on one frame.  It does **not**
establish successful decoding, a population BER, a BER curve, or permission to
launch a campaign.  The machine-readable `scientific_gate_passed=true` means
that the preregistered speed, numerical, integrity, reporting, and determinism
gates passed; it is separate from the false decoding certificate.

## Mechanism tested

The speed-biased diagnostic performs:

1. one 12-complex-variable physical-basis point-MAP channel update;
2. one point-channel likelihood update;
3. three normalized-min-sum sweeps;
4. one code-extrinsic 12-variable point-MAP refit;
5. one point-channel likelihood refresh with retained Tanner messages; and
6. three more normalized-min-sum sweeps.

It omits covariance propagation into the likelihood, exact sum-product check
products, and 78 of the prior 80 channel/likelihood refreshes.  The full test
suite passed 244/244 checks, including an explicit 12-path reference,
schedule/audit counts, deterministic reset, and dynamic-state scrubbing.

## Timing boundary

The prepared geometry/compilation step was measured separately: `6.036302114`
s, of which `5.900838427` s was compilation, with 334,638,768 allocated bytes.
It is a one-time plan construction cost and is not included in the warmed
per-frame timing.  Every measured receiver call still recomputed the FFTs,
pilot statistics, scaled physical atoms, both channel fits, both likelihood
vectors, all Tanner messages, decisions, CRC, and certificate from the supplied
waveform.

## Evidence

The authoritative terminal package is
`results/terminal_20261125T033541Z/`.  Its principal SHA-256 values are:

- `result.toml`: `6112e91c619155bfc7fec42e7a3e0d4f761b7704cd17ecc66bde0c4c9461406c`;
- `manifest.toml`: `d0be94ebe4fae7c62f45ff3a135cd1fefd14741df95dc949a4f2220ddb4372ed`;
- `completion.toml`: `232f6641f98a5e92b35b14acdf0f7d5577245d6baf0744e9c5e2794b78652a28`.

The archived source closure was unchanged, all raw timing/output receipts were
made durable before truth scoring, and the continuing A2 campaign was not
stopped or modified.
