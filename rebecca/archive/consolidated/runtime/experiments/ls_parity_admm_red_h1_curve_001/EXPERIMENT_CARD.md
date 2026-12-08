# R3-LS-PARITY-ADMM-RED-H1-REPEAT-001

## Classification

This is an explicit user-requested apples-to-apples repeat/transfer of the
existing Route-3 parity-polytope mechanism.  It is not a new receiver route.
The reader-visible plot label remains unapproved; campaign records use only
this stable internal attempt ID.

## Mechanism fingerprint

- representation: one shared probability coordinate per coded bit, a
  check-local replica for every parity-check edge, scaled dual variables, and
  a full banded `K=1` frequency-domain channel array;
- objective: noise-weighted received-signal least squares plus
  `lambda * ||C-C0||_F^2`, with the LDPC constraints in the feasible set;
- coefficients: `lambda=4.0`, `rho=3.0`;
- schedule: conditionally exact bit block, row-wise closed-form channel block,
  then parity-polytope replica and scaled-dual update (`b -> C -> (z,u)`);
- initialization: the same pilot-initialized channel `C0` and the same native
  DARIA candidate initialization used by the matched population;
- schedule: 50 complete outer updates for every numerically passed case,
  with accepted-word early stopping disabled; CRC is consulted only after a
  zero-syndrome hard word with valid fixed coordinates, and a numerical
  failure is registered as ineligible rather than replaced; no external
  decoder, BP, min-sum, decoder derivative, fallback word, or truth-dependent
  choice;
- implementation source SHA-256:
  `05aa8b5dd44428f3a101f76555de65eec52f38911519b1057fee6c47db5fe4f7`.

## Protocol fingerprint

- `N=1024`, rate `1/4`, Red recordings 1--4, hydrophone 1;
- pilot layouts `p025`, `p05`, and `p15`;
- SNR `0:2:30` dB, 47 frames per point;
- 192 complete points and 9,024 candidate cases;
- reference-index SHA-256:
  `535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19`;
- every case must match payload, transmitted, replayed, noise, received, and
  corrected-waveform hashes before the receiver is called;
- every complete numerical output of the requested payload length remains in
  the BER numerator and denominator, including parity- or CRC-invalid words;
- each plotted point requires all 47 eligible frame receipts.

## Closest retained attempt and causal difference

The closest retained attempt is `R3-PARITY-ADMM-RED-001`, with the later
SPEED-S2 implementation as its execution reference.  The only intended
scientific difference is the objective ablation: remove the robust loss,
expected-symbol-variance term, channel smoothness, and temporal terms, leaving
ordinary noise-weighted least squares and the global channel anchor.  The new
workspace implementation changes allocation behavior only and is not itself a
scientific mechanism change.

This repeat does not claim to repair the retained Route-3 ranking defect.  It
answers the narrower requested question: what curve the simplified objective
produces on exactly the Figure-13 samples.

## Pre-registered anchor gate

Primary anchor: `p05-snr30-red1-h1-f23`, matched to the existing DARIA case.
DARIA recorded one payload-bit error, zero syndrome, false CRC, and 50 updates;
that outcome is context, not a required performance target.

The full 9,024-case run is authorized only if the anchor:

1. matches all six reference hashes and leaves the authenticated waveform
   unchanged;
2. produces byte-identical returned words and consistent numerical trace
   fields in two repeated calls from fresh solve state;
3. completes at least one full `b -> C -> (z,u)` update with finite values,
   passes the registered bit and channel KKT/monotonicity checks, and returns a
   full-length word whose fixed-coordinate, syndrome, and CRC diagnostics
   independently agree with the returned bits;
4. records zero calls to BP, min-sum, external decoders, decoder derivatives,
   fallback output, and truth-dependent selection;
5. finishes within 60 seconds after compilation and allocates no more than
   6 GiB for the measured call.

The three-layout preflight additionally repeats one authenticated case for
each pilot layout.  A numerical, identity, determinism, mechanism, or resource
gate failure stops the campaign before any waterfall run.  Anchor BER does not
gate launch and may not be used to retune `lambda`, `rho`, update count, or
other parameters under this attempt ID.

## Execution budget and terminal rule

Use two single-thread workers pinned to logical CPUs 0 and 2.  Preserve atomic
per-case receipts and resume only from a byte-identical frozen source tree.
Stop after the fixed 9,024 cases; do not extend to hydrophones 2 or 3 under
this attempt ID.  Report the result as a requested Route-3 objective repeat,
not as evidence for a new receiver route.
