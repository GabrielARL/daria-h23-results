# Experiment card: FIX-FAST-FULLC-01

attempt ID: `FIX-FAST-FULLC-01`

classification: Causal Route-2 variant. This is neither a new receiver name nor
an exact REBECCA/Bethe solver. It is a persistent-edge normalized-min-sum
decoder whose physical block is borrowed, unchanged, from the retained DARIA
SPEED-S2 implementation.

mechanism fingerprint: The channel state is the full (K=1) banded response
`C[3,1024,5]`, initialized at the pilot estimate `C0`. The code state is one
directed variable-to-check and check-to-variable normalized-min-sum value on
every Tanner edge; this state is initialized once and retained across the
channel refresh. Parity is represented only by the LDPC hard factors. There is
no parity-polytope copy, ADMM dual, CCCP update, external decoder call, list,
oracle, or fallback. The physical surrogate is DARIA's pseudo-Huber expected
residual with expected-QPSK variance weight 1, `C0` anchor 4, within-symbol
frequency smoothness 0.2, scale 0.926, and the pilot-derived adjacent-symbol
temporal prior. The frozen schedule is one exact cached channel solve, three
normalized-min-sum sweeps, one coded-cavity refresh and second exact cached
channel solve, one likelihood rebase, then three further sweeps. A valid
syndrome/fixed-coordinate/CRC certificate may stop after a sweep; otherwise the
budget is exactly six sweeps and two channel solves.

protocol fingerprint: One authenticated `n1024-p05` Red capture 1,
hydrophone 1 anchor at 30 dB, frame 23, with 2,024 payload bits, snapshot 2147,
payload seed 100027, and noise seed 10101027. Input identities are imported
from the frozen point-receiver reference index: capture
`09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45`,
payload `49067158e98f209b27ff6329bb28d609ccb6e91fd1ad966d95e1ba709c12a4c4`,
transmitted `452d61d8679810bc7f815554e8fa3f5f821070a493bf24d528b0816f828b6475`,
replayed `dac11d901cdd1cef65834b2cd94499105bb27c481b8426a7f3272dbf805e346f`,
noise `f17d78bfd8f5a841116da1b940682621970316ce6ef9185382caf8f5c72d521c`,
received `6bca189915dcaf477b3bc990205fcc5a1e51d189d2ca444bccb62aeeae803ce7`, and corrected
`867b5bf6630687f701a65272a46c1ea296308d036edbe58bcdd2c2e0afbf2e80`.
Julia, BLAS, FFTW, and OMP use one thread. Compilation and plan construction
are excluded from warmed decode timing; all per-frame reconstruction, prior
derivation, channel solves, message updates, certificates, and output assembly
are included.

closest retained attempts:

- `R2-PERSIST-NMS-001`: the same full-(C), persistent directed-message
  skeleton, but a quadratic expected residual and local gradient channel step,
  with no pseudo-Huber weighting or adjacent-symbol temporal coupling;
- `R3-PARITY-ADMM-TEMPORAL-SPEED-S2-001`: the same robust temporal exact
  channel solve, but a parity-polytope ADMM bit block rather than normalized
  min-sum; and
- `R2-PHYSICAL-POINT-NMS-2PASS-RED-CURVE-001`: the same three-plus-three
  message schedule, but only 12 shared complex channel coefficients.

only causal difference: Relative to retained full-(C) persistent NMS, replace
the quadratic, diagonally preconditioned gradient channel step with DARIA's
pseudo-Huber-weighted, frequency-smoothed, temporally coupled exact sparse
channel solve. Relative to the current fast receiver, restore all active
carrier-dependent (K=1) channel coefficients instead of compressing them to
12 shared basis coefficients. No normalized-min-sum parameter is tuned.

blocking observation addressed: Extra message sweeps do not repair the current
fast receiver's catastrophic frames; the 12-coefficient likelihood remains
wrong while the syndrome stays large. The missing carrier-dependent channel
shape, not the six-sweep decoder budget, is therefore the registered blocker.

predicted diagnostic change: On the hard anchor, the full-channel likelihood
should sharply reduce both payload errors and terminal syndrome. Both exact
channel blocks must pass a relative normal-equation residual of at most
`1e-10`; the cache must report one pattern build, one symbolic analysis, two
numeric factorizations and solves, one numeric refill, and no fallback or
poisoning.

anchor case and matched baseline: `p05-snr30-red1-h1-f23`. Compare against the
hash-matched recorded 12-coefficient result and the hash-matched DARIA result
when available. The primary target is DARIA's payload-error count on this exact
case, not a nearby aggregate point.

iteration and runtime budgets: At most six normalized-min-sum sweeps and two
exact full-channel blocks. The warmed target is at most 0.3 s per frame on one
thread; report seconds per 1,000 payload bits and Julia allocation traffic.
No curve or parameter sweep is authorized by this card.

correctness, parity, and consistency gates:

1. Exact input hashes and frozen `n1024-p05`, (K=1), five-symbol geometry.
2. Finite state, exact fixed coordinates, valid LLR sign convention, and no
   modification of the supplied waveform.
3. One message initialization, at most one likelihood rebase, at most six
   normalized-min-sum sweeps, zero external decoder calls, zero DARIA
   bit/parity workspace builds, and zero fallback calls.
4. Cached SPEED-S2 channel solve agrees with the uncached retained DARIA solve
   on an identical state to `1e-10`, and every executed channel block passes
   its stationarity gate.
5. Primary anchor gate: payload errors no greater than matched DARIA, zero
   syndrome, valid fixed coordinates and CRC, and a valid terminal certificate.
6. Performance gate: warmed decode time no greater than 0.3 s per frame.

stop rule after failure: Retain the source, trace, hashes, and timing. On any
integrity, numerical, primary-accuracy, or runtime failure, do not change
alpha, clipping, robust scale, regularization, schedule, or iteration budget;
do not launch a waterfall. A different schedule or parameter set requires a
separately approved experiment ID. If all gates pass, request approval before
launching the plotted-grid campaign.

## Terminal result (2026-11-25)

status: Stopped at the preregistered anchor. The mechanism, numerical, matched
payload-error, runtime, repeatability, input-identity, source-integrity, and
cache gates passed. The CRC/certificate gate failed, so the overall anchor
failed and no plotted-grid campaign was launched.

authenticated outcome: On `p05-snr30-red1-h1-f23`, the 12-coefficient fast
baseline had 1,081 payload errors and syndrome weight 3,296. The candidate had
1 payload error, syndrome weight 0, valid fixed coordinates, false CRC, and a
false combined certificate. Thus it matched the hash-identical historical
DARIA outcome in both payload errors (1) and syndrome weight (0), but did not
recover the exact transmitted payload. The syndrome history was
`[1553, 607, 65, 0, 0, 0]`.

mechanism evidence: The candidate used a `3 x 1024 x 5` channel array with
15,280 active complex coefficients. It performed six normalized-min-sum
sweeps, two full-channel likelihood passes, one message initialization, and one
message rebase. The full-channel cache recorded one pattern build, one symbolic
analysis, two numeric factorizations, two linear solves, and one numeric
refill. It recorded zero DARIA bit-workspace builds, parity projections,
parity updates, external decoder calls, and fallbacks. The two exact channel
blocks had maximum relative normal-equation residuals
`3.735555265433321e-16` and `5.181801824377352e-16`.

timing: The warmed one-thread call took `0.161889107` seconds per frame,
`0.07998473666007905` seconds per 1,000 payload bits, and allocated
113,704,816 bytes. This passed the 0.3-second frame gate. The active population
worker was pinned to logical CPU 0; this anchor was pinned to logical CPU 2 on
the other physical core.

evidence: Authoritative artifacts are under
`results/anchor_20261125T090712749Z/`. `summary.toml` SHA-256 is
`4f4a434f918a474a0febd92a40570805e88435f401c3e26641eb8156157a6322`;
the raw completion receipt is
`20cef3c59dbced5e9ffd55b0fa0fd41743cbe3ed68aab473a52ce7b5db6423ce`.
Two earlier invocations stopped before decoding—first on a transcribed hash
guard, then on the wrong Julia project/world-age harness path—and remain as
non-authoritative failure artifacts.
