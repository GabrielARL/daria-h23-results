# R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001

Status before implementation: user-authorized descriptive population transfer;
no case launched under this attempt ID.

This is an internal campaign ID, not a reader-visible receiver name.  It is a
geometry-generalized replication of
`R2-PHYSICAL-POINT-NMS-2PASS-P15-001`, whose one-frame speed gate passed but
whose returned word was not parity-valid.  It is not exact Gaussian
sum-product, Bethe/CCCP REBECCA, a new receiver route, or evidence that every
update descends one common objective.

## Experiment card

**attempt ID:** `R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001`

**mechanism fingerprint:** 12 shared complex delay--Doppler channel
coefficients with prior `CN(0,10I)`; one pilot/fixed-coordinate point-MAP
channel fit; one point-channel conditional-LLR pass; one persistent Tanner-edge
state; three normalized-min-sum sweeps with alpha 0.8; one code-extrinsic
12-variable point-MAP refit; one point-likelihood refresh with check-to-variable
messages retained at one; then three further normalized-min-sum sweeps.  The
channel covariance may exist as factorization scratch but is not propagated
into the likelihood.  There is no exact sum-product check update, channel
gradient, CCCP, D-root update, external decoder, decoder derivative, fallback
word, truth-dependent selection, or early exit.

Residual CFO is fixed to zero for every case, exactly as in the measured fast
anchor.  On that anchor zero was the best of the retained pilot-scored CFO
candidates, but that observation does not establish zero CFO for the full Red
population.  This campaign deliberately measures that anchor simplification;
adding pilot-screened multi-CFO selection would be a different algorithmic
attempt and is not permitted here.

One prepared plan is permitted per pilot configuration and worker.  Only static
configuration geometry, unscaled physical atoms, graph/layout mappings, and
empty workspaces may persist.  Every frame must recompute FFT observations,
pilot statistics/scales, scaled atoms, both channel fits, both likelihoods, all
Tanner messages, decisions, CRC, and certificate from the supplied waveform.
Dynamic state must be scrubbed after every call.

**protocol fingerprint:** reuse the frozen `REBECCA-RED-CURVE-001`
apples-to-apples identity population:

- configurations `n1024-p025`, `n1024-p05`, and `n1024-p15`;
- pilot fractions 2.5%, 5%, and 15%;
- Red recordings 1 through 4, hydrophone 1;
- SNR `0:2:30` dB and frames `1:47`;
- 9,024 candidate cases in total;
- the existing payload/noise seed rules, two-arrival acquisition, graph, and
  corrected-sample identities;
- exact comparison against the immutable 9,024-row CORAL/DARIA reference
  index, including payload, transmitted, replayed, noise, received, and
  corrected-waveform SHA-256 values;
- one Julia/BLAS/FFTW/OpenMP thread per worker; worker 2 starts on logical CPU
  2 while the existing A2 worker remains untouched on logical CPU 0, and
  worker 1 may start on logical CPU 0 only after that A2 service is inactive;
- atomic per-case receipts, source locking, durable decoder output before
  truth scoring, resumability only under the same frozen source; and
- aggregation only when every one of the 47 cases in a cell is eligible.

The already-recorded Standard OFDM+FEC, Partial FFT+FEC, CORAL, DARIA, and IRIS
curves are comparison data.  They are not rerun, resampled, or used to select
candidate output.

**closest retained attempts:**

- `R2-PHYSICAL-POINT-NMS-2PASS-P15-001`, the exact source mechanism and p15
  speed anchor;
- `REBECCA-RED-CURVE-001` / the active A2 campaign, which supplies the frozen
  apples-to-apples harness but runs a different D-root single-sweep
  approximation;
- Standard OFDM+FEC, which would be approached if the decoder-informed refit
  were removed; and
- IRIS-BP, which uses a different three-diagonal feedback fit and continuation
  schedule.

**only causal difference:** none is claimed.  This is the user's explicit
reopening for a population transfer of the already-measured speed-biased
mechanism.  The only implementation change allowed before launch is replacing
p15-only geometry constants by values derived from each of the three frozen
configurations.  On p15 that generalization must reproduce the retained hard
output and audit exactly.

**blocking observation addressed:** the p15 anchor established speed but not
the BER behavior of this approximation over the plotted Red population.  This
campaign measures that missing population behavior.  It does not repair the
anchor's invalid syndrome or assert a competitive curve in advance.

**predicted diagnostic change:** warmed complete receiver calls remain below
0.1 seconds per 1,000 payload bits on the p15 regression anchor; population BER
is expected to be worse than the exact physical-Gaussian approximation and may
be worse than the plotted receivers, especially where the transferred zero-CFO
restriction is inaccurate.  Invalid parity/CRC outputs remain in the
BER numerator and denominator when they are otherwise complete and numerical;
certificate and strict-packet metrics are reported separately.

**anchor case and matched baseline:** before campaign preparation, rerun the
generalized source on the authenticated Red-1/hydrophone-1/frame-36/10-dB/p15
anchor.  Require the retained input identities, identical 1,004-bit hard
output, 17 payload errors, syndrome 221, valid fixed coordinates, false CRC,
false certificate, and median no greater than 0.1 seconds per 1,000 payload
bits.  Compare timing descriptively with
`R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001` only on that same anchor.

**iteration and runtime budgets:** exactly two channel/likelihood updates and
six normalized-min-sum sweeps per case; no parameter tuning.  Each case has a
5-second receiver limit.  Two ordinal-partitioned workers traverse the 9,024
frozen cases: worker 2 begins on the otherwise unused physical core, and worker
1 begins only after the existing A2 service releases CPU 0.  Each worker builds
one plan per configuration on first use.  A generated clean p05 full-receiver
warm-up is archived by each campaign worker; the separately archived
prelaunch integration suite exercises clean p025, p05, and p15 decodes.

**correctness, parity, and consistency gates:**

1. the geometry-generalized unit/integration suite must pass for p025, p05,
   and p15, including explicit 12-path response sums, exact operation counts,
   deterministic reset, and complete dynamic-state scrubbing;
2. the authenticated p15 regression/speed gate above must pass and its source
   closure must exactly match the campaign source;
3. one generated clean full-receiver warm-up per configuration must return a
   finite complete payload with zero syndrome, valid fixed coordinates, valid
   CRC, and the registered trace counts;
4. every scientific case must match the immutable reference identity before
   decoding and must record two channel updates, two point-likelihood passes,
   one message initialization, one retained rebase, six normalized-min-sum
   sweeps, zero external decoder/derivative/fallback calls, finite output, and
   unchanged waveform;
5. BER eligibility requires a complete numerical payload and a passing trace
   audit, not a valid certificate; syndrome, fixed-coordinate validity, CRC,
   certificate, and strict acceptance are separate outputs; and
6. a plotted cell requires 47 eligible receipts.  No denominator repair,
   substituted case, adjacent tuning, or censored invalid word is permitted.

**stop rule after failure:** if the generalized p15 regression, speed receipt,
source closure, any generated clean warm-up, or prelaunch validation fails,
stop before scientific cases.  Once scientific work begins, retain every
failure and stop on an input-identity, source-lock, audit, or numerical-systemic
failure; repair only launch/receipt plumbing if no scientific output was
produced.  Resume only the identical frozen campaign and skip only
cryptographically valid atomic receipts.  Do not change alpha, LLR clipping,
prior, basis, sweep count, refit schedule, time limit, seeds, graph, frames,
SNRs, or pilot fractions under this attempt ID.

## Reader-visible boundary

Run and aggregate under the internal attempt ID.  Do not label the resulting
curve simply `REBECCA`: the implementation is the point-MAP/normalized-min-sum
speed approximation, not the exact Bethe/CCCP formulation.  A final legend
label is an editorial decision to be approved after the result exists.
