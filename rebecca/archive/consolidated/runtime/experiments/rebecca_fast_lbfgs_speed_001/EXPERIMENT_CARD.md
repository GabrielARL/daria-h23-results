# R3-REBECCA-FAST-LBFGS-SPEED-001

Status: registered exact speed attempt; this card and its runner do not launch
the Red population campaign.

## Authority and classification

The user requested continued algorithmic and Julia-level speed work until the
new REBECCA is below either 2 seconds per frame or 1 second per 1,000 payload
bits.  This attempt changes only the numerical solver for an unchanged convex
CCCP belief bound.  It is an exact Route-3 REBECCA attempt, not a new receiver
route, objective, feasible set, channel model, approximation, or name.

## Mechanism fingerprint

- **State:** the retained channel state, normalized bit/check beliefs,
  persistent bit-check multipliers, and temporary L-BFGS history.
- **Parity:** exact conditioned even/odd parity support.
- **Coupling:** one exact bit-check marginal equality per Tanner edge.
- **Objective:** the pure temperature-one joint Bethe objective with
  `penalty_beta=0` and the retained CCCP touching bound.
- **Inner solver:** one exact coordinate warm-start sweep followed by
  history-ten L-BFGS on exact safe-product parity moments.  An Armijo line
  search accepts only finite decreasing dual steps.  The retained pattern
  evaluator remains the final marginal-feasibility and objective authority.
- **Channel step:** the existing independent-QPSK joint-channel update is
  unchanged.
- **Forbidden work:** no BP decoder, normalized min-sum decoder, decoder
  derivative, fallback word, list, or truth-assisted selection.

## Causal hypothesis

Structured Newton reduced parity-factor work but still paid for Hessian and
PCG products.  Anderson used cheap exact maps but did not reduce the marginal
residual sufficiently within 80 maps on the authenticated anchor.  This
attempt instead reuses ten curvature pairs and exact fast parity moments, so
one inner iteration needs only a small number of linear Tanner-edge passes and
no Hessian product or linear solve.

The falsifiable hypothesis is end-to-end time below either 2.000 seconds for
the authenticated frame or 1.000 second per 1,000 payload bits, while
retaining the exact objective, the `1e-7` marginal-feasibility gate, monotone
accepted outer updates, and the same certified zero-error payload.

## Closest retained attempts

- `RUN-REBECCA-RED-ANCHOR-01`: pure exact REBECCA, 75.61 seconds.
- `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001`: exact structured Newton,
  52.16-second median.
- `R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002`: exact coordinate-warm Newton,
  22.40 seconds and 11.07 seconds per 1,000 bits.
- `R3-REBECCA-KKT-AA-SPEED-001`: exact Anderson KKT attempt; its full warm-up
  was rejected at the first outer step after 80 maps because the exact
  marginal residual remained `1.4611e-4`.

Single-loop persistent sum-product/min-sum schedules remain a distinct
Route-2 family and are not evidence for this exact REBECCA attempt.

## Authenticated anchor

Use the retained `p05-snr10-red1-h1-f36` evidence:

- configuration `n1024-p05`;
- Red capture 1, hydrophone 1, 10 dB, frame 36;
- 2,024 payload bits;
- the pinned configuration, conditioned graph, acquired waveform, truth, and
  payload hashes enforced by the paired-anchor evidence loader.

The runner copies the input evidence before decoding and runs the decoder from
an archived experiment-source tree.  It hashes every live `src/**/*.jl` file,
all directly included solver/receiver sources, the relevant tests, this card,
and the runner before and after execution.  The live package is accepted only
if that complete source set and every digest remain unchanged.

## Timing protocol

1. Require Julia 1.12.6, one Julia thread, one BLAS thread, one FFTW thread,
   `OMP_NUM_THREADS=1`, and affinity to exactly one logical CPU.
2. Run the small solver warm-up, then one complete receiver warm-up on the
   authenticated frame.
3. Run one measured complete receiver call on the identical immutable input.
4. Serialize the trace and payload and write raw timing/telemetry immediately
   after each returned outcome, before certificate or truth checks.
5. Deserialize truth only after both returned payloads and traces are durable.

Unrelated machine contention must be disclosed in the manifest.  The measured
time includes complete decoder acquisition, problem construction, belief and
channel updates, and payload reconstruction; replay generation is outside the
decoder call, matching the retained anchor protocol.

## Correctness and launch gates

Both full receiver calls must:

- report attempt `R3-REBECCA-FAST-LBFGS-SPEED-001` and inner solver
  `fast_lbfgs`;
- retain `penalty_beta=0`, temperature one, centered duals, persistent
  multipliers, and one coordinate warm sweep per bound;
- finish through `certified_exit` with zero syndrome and valid known bits and
  CRC;
- keep every retained outer update feasible and nonincreasing;
- keep every exact marginal residual at most `1e-7` and invoke the pattern
  oracle for every accepted belief block;
- report zero BP, min-sum, decoder-derivative, decoder-audit, and fallback
  work.

After the measured artifacts are durable, both outputs must match the pinned
truth with zero payload errors and must agree with one another.  A passing
correctness run is launch-eligible only if its measured call is below either:

- 2.000 seconds per frame, or
- 1.000 second per 1,000 payload bits.

A passing anchor authorizes only the registered low-SNR/outer-budget canary
and campaign preparation.  It does not by itself run or complete the 9,024-case
Red campaign.

