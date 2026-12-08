# REBECCA-FAST-FULL-RED-CURVE-001

Reader-visible label approved by the user: **REBECCA (fast-full)**.

This is a user-authorized population transfer of the byte-identical
`FIX-FAST-FULLC-01` receiver source (SHA-256
`037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990`).
The name is a plot label; it does not turn this Route-2 persistent
normalized-min-sum approximation into exact Bethe/CCCP REBECCA.

## Mechanism

Each frame uses a full `3 x 1024 x 5` complex K=1 channel state, two cached
coupled SPEED-S2 robust temporal channel solves, three persistent
normalized-min-sum sweeps with alpha 0.8, one coded-cavity refit and retained
message rebase, then up to three more sweeps.  The worker prepares one static
plan per pilot layout and reuses it; every dynamic frame field is scrubbed
after each call.  DARIA's bit/parity updates, external decoders, decoder
derivatives, fallback words, and truth-dependent selection are forbidden.

## Apples-to-apples population

- `n1024-p025`, `n1024-p05`, and `n1024-p15`;
- Red recordings 1--4, hydrophone 1;
- SNR `0:2:30` dB;
- frames 1--47;
- 9,024 cases and 192 complete 47-frame cells;
- immutable reference-index SHA-256
  `535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19`.

Payload, transmitted, replayed, noise, received, and corrected-waveform hashes
must match before decoding.  The exact replay `noise_power` used to construct
each noisy waveform is passed into the full-C temporal prior.  Invalid parity
or CRC words remain in the BER numerator and denominator when the returned
payload is otherwise complete, numerical, and mechanism-audited.  A cell is
plottable only after all 47 receipts are eligible.

## Evidence boundary

The original Red-1/H1/p05/30-dB/frame-23 anchor remains a negative boundary:
the receiver returned one error, a parity-valid word, and false CRC, matching
DARIA's error count but failing the original combined certificate.  Later
unchanged-receiver full cells at Red-4/H1/p15 at 30 dB and 10 dB both recorded
zero errors over 47,188 payload bits.  Those cells motivate this explicit
population run but do not predict the remaining 190 cells.

Before launch, a frozen-source preflight must reconstruct one authenticated
case for each pilot layout, decode each case twice with the same persistent
plan, reproduce the returned numerical state, pass the nested mechanism/KKT
audit, and meet either 2 seconds per frame or 1 second per 1,000 payload bits.
The preflight does not score truth and is not a BER sample.

No parameter, sweep-count, channel prior, seed, frame, SNR, pilot fraction,
graph, or acquisition change is permitted under this attempt ID.  Failures are
retained atomically; only byte-identical frozen resumes may skip valid receipts.

