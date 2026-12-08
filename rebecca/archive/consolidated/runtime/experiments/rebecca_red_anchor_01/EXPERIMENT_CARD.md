# RUN-REBECCA-RED-ANCHOR-01

Status: approved for numerical preflight and one frozen anchor only.

## Classification and purpose

This is a descriptive Route 3 reopening of `R3-BETHE-CCCP-RED-001` and
`R3-BETHE-CCCP-RED-CENTERED-001`.  It evaluates the pure temperature-one
Bethe objective by changing the registered binary encouragement coefficient
from `beta = 0.8` to `beta = 0`.  This is a noncausal variant, not a new
mechanism and not a claimed repair: the removed term is zero at both binary
vertices involved in the earlier wrong-word ordering.

The sole question is whether the pure objective can complete one exact input
from the published twelve-panel Red campaign with valid numerics and what hard
word it returns.  This run cannot support a BER curve or a performance claim.

## Mechanism fingerprint

- State: bit and even-parity check beliefs with persistent equality
  multipliers, plus the three-diagonal complex channel tensor `C`.
- Objective: the joint independent-QPSK expected physical likelihood plus
  temperature-one Bethe entropy, with `beta = 0` and no scalar parity or
  binary penalty.
- Feasible set: locally consistent bit/check beliefs supported only on each
  conditioned even-parity check; fixed pilot/code coordinates remain fixed.
- Bit solver: double-loop CCCP with analytical Newton/PCG inner solves and
  centered dual arithmetic.
- Channel solver: analytical diagonally preconditioned descent with Armijo
  backtracking on the same physical term.
- Schedule: alternating belief and channel blocks; at most 80 accepted outer
  attempts, 80 Newton steps per belief block, and 200 PCG steps per Newton
  solve.
- Initialization: uniform free-bit beliefs, zero equality multipliers, and the
  pilot-derived `C0`; residual-frequency selection uses pilot score before
  optimization.
- Stop: a parity-valid, fixed-bit-valid, CRC-valid hard word, a numerical
  failure, or the 120 s wall-clock budget.
- Forbidden operations: BP, normalized min-sum, decoder derivatives, truth in
  candidate selection, truth-dependent initialization, fallback decoding, or
  multiplier reset between outer iterations.

## Frozen protocol fingerprint

- Case: `n1024-p05`, Red capture 1, hydrophone 1, SNR 10 dB, frame 36.
- Payload length: 2024 bits.
- Payload seed: `100040`.
- Unit-noise seed: `10101040`.
- Capture snapshot: `3415`.
- Configuration SHA-256:
  `fb7ebac0ec3c8dc4824538c03e0fe64ad7af4bdb6c7fc8588658bc9d290323cf`.
- Red-1 capture SHA-256:
  `09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45`.
- LDPC parity SHA-256:
  `fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7`.
- Payload SHA-256:
  `dd58f66736bebb7a90e008615b64a0cbff46e85b0896811b45f5b947543e5075`.
- Transmitted waveform SHA-256:
  `bfd6a62112267524ca0dc433c399f4796ed0f87eb3b9e809043d0ec93ab22eb1`.
- Replayed waveform SHA-256:
  `9bb2d682c3bd9f42d170d1ba8762d10b704f228ac632d1c4d20d976fcf5e7eec`.
- Added-noise SHA-256:
  `becc070b215230ef95a0fd7f6eb663680142184fe44b6c3b873cc5727c16e57a`.
- Received waveform SHA-256:
  `5c63b2308120a0b637343cd4808287ba1c33009ef7aa87df77b74d99b14dbfe2`.
- Two-arrival corrected waveform SHA-256 shared by the historical CORAL and
  DARIA arms:
  `b3edd5cb78f7ce4f9d69fdd1bcb0e3bfd527b26cecc5aa7a704819d3b7951217`.

The six reconstructed payload/waveform hashes are hard gates.  REBECCA is not
called unless all six match.  The historical Standard OFDM+FEC arm used a
different single-arrival corrected waveform and is therefore not the input
identity reference for this joint receiver.

## Comparator boundary

The four historical plotted receivers all returned zero payload errors on this
case.  Their outputs are retained as pinned comparator evidence; they are not
rerun.  The REBECCA call receives only the authenticated corrected waveform,
the modem/code configuration, and its registered solver budget.  Truth is used
only after the call to score the returned payload.

## Gates and stop rule

1. The numerical preflight must pass objective representation, analytical
   derivatives, CCCP touching/global bounds, centered-dual equivalence,
   channel descent, pure-`beta=0` identity, and no-fallback checks.
2. The exact case identity and all provenance hashes must pass.
3. Run exactly one candidate call.
4. Retain all artifacts regardless of outcome.
5. Do not expand to another frame, SNR, hydrophone, capture, pilot ratio, or
   full BER curve.  Any failure closes this run without tuning, budget changes,
   anchor replacement, or hidden fallback.

